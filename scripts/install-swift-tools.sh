#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo_root/.swift-tools.env"
tool_bin="$repo_root/.tools/bin"
tool_cache="$repo_root/.tools/cache"
mkdir -p "$tool_bin" "$tool_cache"

swift_command="$(command -v swift || true)"
if [[ -z "$swift_command" ]]; then
    echo "Swift $SWIFT_VERSION が必要です。macOS では Xcode、Ubuntu 24.04 では swift:${SWIFT_VERSION}-noble コンテナを使用してください。" >&2
    exit 1
fi
swift_version="$("$swift_command" --version | sed -n 's/.*Swift version \([^ ]*\).*/\1/p' | head -n 1)"
if [[ "$swift_version" != "$SWIFT_VERSION" ]]; then
    echo "Swift $SWIFT_VERSION が必要です。検出値: ${swift_version:-取得できません}" >&2
    exit 1
fi

format_command="$(command -v swift-format || true)"
if [[ -z "$format_command" ]] && command -v xcrun >/dev/null 2>&1; then
    format_command="$(xcrun --find swift-format 2>/dev/null || true)"
fi
if [[ -n "$format_command" ]] && "$format_command" --version | grep -Fq "$SWIFT_FORMAT_VERSION"; then
    ln -sf "$format_command" "$tool_bin/swift-format"
else
    format_source="$tool_cache/swift-format-$SWIFT_FORMAT_TAG"
    if [[ ! -d "$format_source/.git" || ! -f "$format_source/Package.swift" ]]; then
        rm -rf "$format_source"
        git clone --depth 1 --branch "$SWIFT_FORMAT_TAG" https://github.com/swiftlang/swift-format.git "$format_source"
    fi
    swift build \
        -c release \
        --product swift-format \
        --cache-path "$tool_cache/swift-build" \
        --manifest-cache local \
        --disable-sandbox \
        --package-path "$format_source"
    built_format="$format_source/.build/release/swift-format"
    if ! "$built_format" --version | grep -Fq "$SWIFT_FORMAT_VERSION"; then
        echo "swift-format のビルド結果が固定バージョン $SWIFT_FORMAT_VERSION と一致しません。" >&2
        exit 1
    fi
    cp "$built_format" "$tool_bin/swift-format"
fi

case "$(uname -s):$(uname -m)" in
    Darwin:*) swiftlint_asset="portable_swiftlint.zip" ;;
    Linux:x86_64) swiftlint_asset="swiftlint_linux_amd64.zip" ;;
    Linux:aarch64|Linux:arm64) swiftlint_asset="swiftlint_linux_arm64.zip" ;;
    *)
        echo "SwiftLint の固定版バイナリがない環境です: $(uname -s) $(uname -m)" >&2
        exit 1
        ;;
esac

if [[ ! -x "$tool_bin/swiftlint" ]] || ! "$tool_bin/swiftlint" version | grep -Fq "$SWIFTLINT_VERSION"; then
    swiftlint_archive="$tool_cache/$swiftlint_asset"
    swiftlint_url="https://github.com/realm/SwiftLint/releases/download/$SWIFTLINT_VERSION/$swiftlint_asset"
    curl --fail --location --silent --show-error "$swiftlint_url" --output "$swiftlint_archive"
    swiftlint_extract="$tool_cache/swiftlint-$SWIFTLINT_VERSION"
    rm -rf "$swiftlint_extract"
    mkdir -p "$swiftlint_extract"
    unzip -q "$swiftlint_archive" -d "$swiftlint_extract"
    swiftlint_binary="$(find "$swiftlint_extract" -type f -name swiftlint -print -quit)"
    if [[ -z "$swiftlint_binary" ]]; then
        echo "SwiftLint アーカイブに実行ファイルがありません。" >&2
        exit 1
    fi
    cp "$swiftlint_binary" "$tool_bin/swiftlint"
    chmod +x "$tool_bin/swiftlint"
fi

"$tool_bin/swift-format" --version
"$tool_bin/swiftlint" version
