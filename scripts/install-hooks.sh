#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
current_hooks_path="$(git -C "$repo_root" config --local --get core.hooksPath || true)"
if [[ -n "$current_hooks_path" && "$current_hooks_path" != ".githooks" ]]; then
    echo "既存の core.hooksPath=$current_hooks_path を保持しました。.githooks と併用できるよう手動で設定してください。" >&2
    exit 1
fi

git -C "$repo_root" config --local core.hooksPath .githooks
echo "Git hook を .githooks に設定しました。"
