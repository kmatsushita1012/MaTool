# ============================
# Stage 1: Build Swift Lambda binary (AL2023)
# ============================
FROM swift:6.4.4-amazonlinux2023@sha256:b253a10eacfb53fd9edc8a029b8dae0afa5f18d896aac1f83c30ffbe6087942c AS dependencies

# 必要なツールとライブラリをインストール
RUN dnf update -y && \
    dnf install -y \
        gcc \
        make \
        tar \
        gzip \
        git \
        openssl-devel \
        libxml2-devel \
        libcurl-devel \
        binutils \
    && dnf clean all

WORKDIR /workspace

# 依存定義だけを先にコピーし、ソース変更で依存解決レイヤーを無効化しない。
COPY Shared/Package.swift Shared/Package.resolved ./Shared/
COPY Backend/Package.swift Backend/Package.resolved ./Backend/

WORKDIR /workspace/Backend

# Swift Package の依存解決
RUN swift package resolve

WORKDIR /workspace

# Backendの実装変更時にAWS SDK等を再コンパイルしないよう、依存を先にビルドする。
COPY Shared/Sources ./Shared/Sources
RUN mkdir -p Backend/Sources Backend/Tests Backend/Bootstrap && \
    touch Backend/.env && \
    printf '%s\n' \
        'import Shared' \
        'import AWSDynamoDB' \
        'import AWSS3' \
        'import AWSCognitoIdentityProvider' \
        'import Dependencies' \
        'import AWSLambdaRuntime' \
        'import AWSLambdaEvents' \
        '@main struct DependencyPrebuild { static func main() {} }' \
        > Backend/Sources/__DependencyPrebuild.swift

WORKDIR /workspace/Backend
# Package.swiftが宣言する依存一式を、変更頻度の低いDockerレイヤーで事前ビルド。
RUN swift build --jobs 2 -c release --static-swift-stdlib

# キャッシュには依存のビルドまでを保存し、頻繁に変わるBackend本体は含めない。
FROM dependencies AS build

# Backendのソース変更ではここから先だけが無効化される。
WORKDIR /workspace
COPY Backend/Sources ./Backend/Sources
COPY Backend/scripts/bootstrap ./Backend/scripts/bootstrap
WORKDIR /workspace/Backend
RUN rm Sources/__DependencyPrebuild.swift && \
    swift build --jobs 2 -c release --static-swift-stdlib

RUN ls -lh .build/release/Backend
# デバッグシンボルを削除してサイズ圧縮
RUN strip .build/release/Backend

RUN ls -lh .build/release/Backend

# Lambda zip 配布用にバイナリと依存共有ライブラリを同梱
RUN mkdir -p /workspace/lambda/lib && \
    cp .build/release/Backend /workspace/lambda/MaToolAPI && \
    cp scripts/bootstrap /workspace/lambda/bootstrap && \
    chmod +x /workspace/lambda/bootstrap /workspace/lambda/MaToolAPI && \
    ldd .build/release/Backend | awk '/=> \// { print $3 } /^\// { print $1 }' | sort -u | \
      xargs -I '{}' cp '{}' /workspace/lambda/lib/

# ============================
# Stage 2: Lambda Runtime (AL2023)
# ============================
FROM public.ecr.aws/lambda/provided:al2023@sha256:fd2a64e55aae942494611d77d7517aa56688ce069da1bcd66c502422a733706d

# Lambda 配布物一式をコピー
COPY --from=build /workspace/lambda /var/task

RUN chmod +x /var/task/bootstrap /var/task/MaToolAPI

ENTRYPOINT ["/var/task/bootstrap"]
