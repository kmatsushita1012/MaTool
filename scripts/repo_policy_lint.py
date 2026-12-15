#!/usr/bin/env python3
"""Check staged or PR-diff repository policies without reading .env contents."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True, order=True)
class Diagnostic:
    path: str
    line: int
    rule: str
    reason: str

    def __str__(self) -> str:
        return f"{self.path}:{self.line}: {self.rule}: {self.reason}"


def git(root: Path, *args: str) -> bytes:
    result = subprocess.run(["git", *args], cwd=root, capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.decode(errors="replace").strip())
    return result.stdout


def changed_paths(root: Path, mode: str, base: str | None) -> list[str]:
    if mode == "staged":
        output = git(root, "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z")
    elif mode == "diff-base":
        if not base:
            raise ValueError("--diff-base requires a base ref")
        output = git(root, "diff", base + "...HEAD", "--name-only", "--diff-filter=ACMR", "-z")
    else:
        tracked = git(root, "diff", "HEAD", "--name-only", "--diff-filter=ACMR", "-z")
        untracked = git(root, "ls-files", "--others", "--exclude-standard", "-z")
        output = tracked + untracked
    return sorted({item.decode(errors="replace") for item in output.split(b"\0") if item})


def diff_text(root: Path, mode: str, base: str | None, path: str) -> str:
    if mode == "staged":
        args = ["diff", "--cached", "--unified=0", "--", path]
    elif mode == "diff-base":
        args = ["diff", "--unified=0", f"{base}...HEAD", "--", path]
    else:
        args = ["diff", "HEAD", "--unified=0", "--", path]
    text = git(root, *args).decode(errors="replace")
    if mode == "working-tree" and not text and not is_secret_env_path(path) and (root / path).is_file():
        tracked = subprocess.run(
            ["git", "ls-files", "--error-unmatch", "--", path],
            cwd=root,
            capture_output=True,
        )
        if tracked.returncode:
            content = (root / path).read_text(encoding="utf-8", errors="replace")
            return "".join(f"+{line}\n" for line in content.splitlines())
    return text


def added_lines(diff: str) -> list[tuple[int, str]]:
    new_line = 0
    added: list[tuple[int, str]] = []
    for line in diff.splitlines():
        if line.startswith("@@"):
            match = re.search(r"\+(\d+)(?:,(\d+))?", line)
            if match:
                new_line = int(match.group(1))
            continue
        if line.startswith("+++"):
            continue
        if line.startswith("+"):
            added.append((new_line, line[1:]))
            new_line += 1
        elif line.startswith(" "):
            new_line += 1
    return added


def is_secret_env_path(path: str) -> bool:
    name = Path(path).name
    if name == ".env":
        return True
    if not name.startswith(".env."):
        return False
    return name not in {".env.example", ".env.template"}


def package_manifest_for_lock(path: str) -> str | None:
    if path == "Backend/Package.resolved":
        return "Backend/Package.swift"
    if path == "Shared/Package.resolved":
        return "Shared/Package.swift"
    if path.endswith("/Package.resolved") and path.startswith("MaTool.xcworkspace/"):
        return "MaTool.xcodeproj/project.pbxproj"
    return None


def has_dependency_addition(path: str, lines: list[tuple[int, str]]) -> bool:
    if path.endswith("project.pbxproj"):
        return any(
            "XCRemoteSwiftPackageReference" in line or "packageProductDependencies" in line
            for _, line in lines
        )
    return any(".package(" in line for _, line in lines)


def is_test_or_example_path(path: str) -> bool:
    parts = Path(path).parts
    return (
        any(part.lower() == "tests" for part in parts)
        or path.endswith((".example", ".sample", ".template"))
        or path.startswith(("docs/", ".github/"))
    )


def find_dev_api_urls(lines: list[tuple[int, str]]) -> list[tuple[int, str]]:
    pattern = re.compile(r"https?://[^\s\"')>]*?dev-[a-z0-9-]+", re.IGNORECASE)
    return [(number, line) for number, line in lines if pattern.search(line)]


def collect_diagnostics(root: Path, mode: str, base: str | None = None) -> list[Diagnostic]:
    paths = changed_paths(root, mode, base)
    diffs = {path: diff_text(root, mode, base, path) for path in paths}
    lines = {path: added_lines(diff) for path, diff in diffs.items()}
    diagnostics: list[Diagnostic] = []

    for path in paths:
        if is_secret_env_path(path):
            diagnostics.append(Diagnostic(path, 1, "secret-env-file", "実際の .env ファイルはコミットできません"))

        if path.endswith("Package.resolved"):
            manifest = package_manifest_for_lock(path)
            manifest_lines = lines.get(manifest, []) if manifest else []
            if not manifest or not has_dependency_addition(manifest, manifest_lines):
                diagnostics.append(
                    Diagnostic(
                        path,
                        1,
                        "package-resolved-change",
                        "Package.resolved の変更には同じパッケージの新規依存追加が必要です",
                    )
                )

        if is_test_or_example_path(path):
            continue
        for line_number, _ in find_dev_api_urls(lines[path]):
            diagnostics.append(
                Diagnostic(
                    path,
                    line_number,
                    "temporary-dev-api-url",
                    "一時的な dev-XXX API URL はコミットできません",
                )
            )

    return sorted(diagnostics)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--staged", action="store_true")
    group.add_argument("--working-tree", action="store_true")
    group.add_argument("--diff-base", metavar="REF")
    args = parser.parse_args()
    mode = "staged" if args.staged else "diff-base" if args.diff_base else "working-tree"
    try:
        diagnostics = collect_diagnostics(Path.cwd(), mode, args.diff_base)
    except (RuntimeError, ValueError) as error:
        print(f"Repository policy lint: {error}", file=sys.stderr)
        return 2
    for diagnostic in diagnostics:
        print(diagnostic)
    if diagnostics:
        print(f"Repository policy lint found {len(diagnostics)} violation(s).", file=sys.stderr)
        return 1
    print("Repository policy lint passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
