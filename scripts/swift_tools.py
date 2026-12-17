#!/usr/bin/env python3
"""Run pinned Swift formatter and linter versions over authored Swift files."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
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
    swiftlint = resolve_tool("swiftlint", root)
    if not swift_format or not verify_version("swift-format", swift_format, versions["SWIFT_FORMAT_VERSION"]):
        return 1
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
    parser.add_argument("mode", choices=("format", "format-check", "lint"))
    parser.add_argument("--root", type=Path, default=Path.cwd())
    args = parser.parse_args()
    return run(args.mode, args.root.resolve())


if __name__ == "__main__":
    raise SystemExit(main())
