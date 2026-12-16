#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
policy_mode=""
if [[ $# -gt 0 ]]; then
    policy_mode="$1"
fi
if [[ -z "$policy_mode" ]]; then
    policy_mode="--working-tree"
fi

if [[ "$policy_mode" == "--staged" ]]; then
    python3 scripts/repo_policy_lint.py --staged
    temp_root="$(mktemp -d /tmp/matool-staged-check.XXXXXX)"
    trap 'rm -rf "$temp_root"' EXIT
    index_tree="$(git write-tree)"
    mkdir -p "$temp_root/repo"
    git archive "$index_tree" | tar -x -C "$temp_root/repo"
    SWIFT_TOOL_BIN="$repo_root/.tools/bin" "$temp_root/repo/scripts/swift-check.sh" --snapshot
    exit $?
fi

if [[ "$policy_mode" == "--snapshot" ]]; then
    tool_bin="$repo_root/.tools/bin"
    if printenv SWIFT_TOOL_BIN >/dev/null 2>&1; then
        tool_bin="$(printenv SWIFT_TOOL_BIN)"
    fi
    python3 "$repo_root/scripts/swift_architecture_lint.py" --root "$repo_root"
    (cd "$repo_root" && python3 -m unittest discover -s scripts/tests -v)
    SWIFT_TOOL_BIN="$tool_bin" python3 "$repo_root/scripts/swift_tools.py" lint --root "$repo_root"
    SWIFT_TOOL_BIN="$tool_bin" python3 "$repo_root/scripts/swift_tools.py" format-check --root "$repo_root"
    exit 0
fi

if [[ "$policy_mode" == "--diff-base" ]]; then
    if [[ $# -lt 2 ]]; then
        echo "usage: scripts/swift-check.sh --diff-base REF" >&2
        exit 2
    fi
    base_ref="$2"
    python3 scripts/repo_policy_lint.py --diff-base "$base_ref"
elif [[ "$policy_mode" == "--working-tree" ]]; then
    python3 scripts/repo_policy_lint.py --working-tree
else
    echo "usage: scripts/swift-check.sh [--working-tree|--diff-base REF|--staged]" >&2
    exit 2
fi

python3 scripts/swift_architecture_lint.py
python3 -m unittest discover -s scripts/tests -v
python3 scripts/swift_tools.py lint
python3 scripts/swift_tools.py format-check
