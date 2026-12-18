#!/usr/bin/env python3
"""Run pinned Swift formatter and linter versions over authored Swift files."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def load_versions(root: Path) -> dict[str, str]:
    versions: dict[str, str] = {}
    for line in (root / ".swift-tools.env").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        versions[key] = value
    return versions


def target_files(root: Path) -> list[Path]:
    roots = [
        root / "Backend/Sources",
        root / "Backend/Tests",
        root / "Shared/Sources",
        root / "Shared/Tests",
        root / "iOSApp/Sources",
        root / "iOSApp/Tests",
    ]
    files: set[Path] = set()
    for source_root in roots:
        if source_root.exists():
            files.update(path for path in source_root.rglob("*.swift") if path.is_file())
    for manifest in root.rglob("Package.swift"):
        relative = manifest.relative_to(root)
        if relative.parts[0] in {"Backend", "Shared", "iOSApp"}:
            files.add(manifest)
    return sorted(path.relative_to(root) for path in files)


def is_authored_swift_file(path: str) -> bool:
    if path.endswith("/Package.swift") and path.split("/", 1)[0] in {"Backend", "Shared", "iOSApp"}:
        return True
    roots = (
        "Backend/Sources/",
        "Backend/Tests/",
        "Shared/Sources/",
        "Shared/Tests/",
        "iOSApp/Sources/",
        "iOSApp/Tests/",
    )
    return path.endswith(".swift") and path.startswith(roots)


def staged_swift_files(root: Path) -> list[str]:
    result = subprocess.run(
        ["git", "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z"],
        cwd=root,
        check=True,
        capture_output=True,
    )
    return sorted(
        path
        for path in (os.fsdecode(value) for value in result.stdout.split(b"\0") if value)
        if is_authored_swift_file(path)
    )


def staged_file_modes(root: Path) -> dict[str, bytes]:
    result = subprocess.run(
        ["git", "ls-files", "--stage", "-z"], cwd=root, check=True, capture_output=True
    )
    modes: dict[str, bytes] = {}
    for entry in result.stdout.split(b"\0"):
        if not entry:
            continue
        metadata, encoded_path = entry.split(b"\t", 1)
        mode, _object_id, stage = metadata.split()
        if stage == b"0":
            modes[os.fsdecode(encoded_path)] = mode
    return modes


def format_staged(root: Path, swift_format: str) -> int:
    paths = staged_swift_files(root)
    if not paths:
        return 0

    modes = staged_file_modes(root)
    config = str(root / ".swift-format")
    index_updates: list[tuple[bytes, bytes, str]] = []
    worktree_updates: list[tuple[Path, bytes]] = []
    with tempfile.TemporaryDirectory(prefix="matool-swift-format-") as temporary:
        temporary_root = Path(temporary)
        formatter_inputs: list[Path] = []
        staged_inputs: dict[str, Path] = {}
        worktree_inputs: dict[str, Path] = {}

        for index, relative_path in enumerate(paths):
            staged_result = subprocess.run(
                ["git", "show", f":0:{relative_path}"],
                cwd=root,
                check=True,
                capture_output=True,
            )
            staged_input = temporary_root / f"staged-{index}.swift"
            staged_input.write_bytes(staged_result.stdout)
            formatter_inputs.append(staged_input)
            staged_inputs[relative_path] = staged_input

            worktree_path = root / relative_path
            if worktree_path.is_file():
                worktree_input = temporary_root / f"worktree-{index}.swift"
                worktree_input.write_bytes(worktree_path.read_bytes())
                formatter_inputs.append(worktree_input)
                worktree_inputs[relative_path] = worktree_input

        result = subprocess.run(
            [
                swift_format,
                "format",
                "--in-place",
                "--configuration",
                config,
                *map(str, formatter_inputs),
            ],
            cwd=root,
        )
        if result.returncode != 0:
            return result.returncode

        for relative_path in paths:
            mode = modes.get(relative_path)
            if mode is None:
                raise RuntimeError(f"ステージ済みファイルの mode を取得できません: {relative_path}")
            formatted_staged = staged_inputs[relative_path].read_bytes()
            object_result = subprocess.run(
                ["git", "hash-object", "-w", "--stdin"],
                cwd=root,
                input=formatted_staged,
                check=True,
                capture_output=True,
            )
            index_updates.append((mode, object_result.stdout.strip(), relative_path))

            worktree_input = worktree_inputs.get(relative_path)
            if worktree_input is not None:
                worktree_updates.append((root / relative_path, worktree_input.read_bytes()))

    for path, content in worktree_updates:
        path.write_bytes(content)

    index_info = b"".join(
        mode + b" " + object_id + b"\t" + os.fsencode(path) + b"\0"
        for mode, object_id, path in index_updates
    )
    subprocess.run(
        ["git", "update-index", "-z", "--index-info"],
        cwd=root,
        input=index_info,
        check=True,
    )
    print(f"{len(paths)} 件のステージ済み Swift ファイルを自動整形しました。")
    return 0


def resolve_tool(name: str, root: Path) -> str | None:
    configured_bin = os.environ.get("SWIFT_TOOL_BIN")
    candidates = []
    if configured_bin:
        candidates.append(Path(configured_bin) / name)
    candidates.append(root / ".tools/bin" / name)
    for candidate in candidates:
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    found = shutil.which(name)
    if found:
        return found
    if name == "swift-format" and shutil.which("xcrun"):
        result = subprocess.run(["xcrun", "--find", "swift-format"], capture_output=True, text=True)
        if result.returncode == 0 and result.stdout.strip():
            return result.stdout.strip()
    return None


def verify_version(name: str, executable: str, expected: str) -> bool:
    result = subprocess.run([executable, "--version"], capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if result.returncode != 0 or expected not in output:
        print(
            f"{name} {expected} が必要です。検出値: {output or '取得できません'}\n"
            "導入コマンド: ./scripts/install-swift-tools.sh",
            file=sys.stderr,
        )
        return False
    return True


def run(mode: str, root: Path) -> int:
    versions = load_versions(root)
    swift_format = resolve_tool("swift-format", root)
    if not swift_format or not verify_version("swift-format", swift_format, versions["SWIFT_FORMAT_VERSION"]):
        return 1
    if mode == "format-staged":
        return format_staged(root, swift_format)

    swiftlint = resolve_tool("swiftlint", root)
    files = target_files(root)
    if not files:
        print("対象の Swift ファイルがありません。", file=sys.stderr)
        return 1
    config = str(root / ".swift-format")
    if mode == "format":
        result = subprocess.run(
            [swift_format, "format", "--in-place", "--configuration", config, *map(str, files)],
            cwd=root,
        )
        return result.returncode
    if mode == "format-check":
        result = subprocess.run(
            [swift_format, "lint", "--strict", "--configuration", config, *map(str, files)],
            cwd=root,
        )
        return result.returncode

    if not swiftlint or not verify_version("SwiftLint", swiftlint, versions["SWIFTLINT_VERSION"]):
        return 1
    result = subprocess.run(
        [
            swiftlint,
            "lint",
            "--quiet",
            "--no-cache",
            "--strict",
            "--config",
            str(root / ".swiftlint.yml"),
            *map(str, files),
        ],
        cwd=root,
    )
    return result.returncode


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("format", "format-staged", "format-check", "lint"))
    parser.add_argument("--root", type=Path, default=Path.cwd())
    args = parser.parse_args()
    return run(args.mode, args.root.resolve())


if __name__ == "__main__":
    raise SystemExit(main())
