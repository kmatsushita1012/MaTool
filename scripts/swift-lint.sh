#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
python3 scripts/swift_architecture_lint.py
python3 -m unittest discover -s scripts/tests -v
python3 scripts/swift_tools.py lint
