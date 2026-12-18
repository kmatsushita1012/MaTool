// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "matool-backend",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Backend", targets: ["Backend"])
    ],
    dependencies: [
        .package(path: "../Shared"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.2"),
        .package(url: "https://github.com/awslabs/aws-sdk-swift.git", from: "1.8.51"),
        .package(url: "https://github.com/apple/app-store-server-library-swift.git", .upToNextMinor(from: "6.0.0")),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.15.1"),
        .package(url: "https://github.com/awslabs/swift-aws-lambda-runtime.git", from: "3.0.5"),
        .package(url: "https://github.com/swift-server/swift-aws-lambda-events.git", from: "1.5.0"),
        .package(url: "https://github.com/pointfreeco/swift-case-paths.git", from: "1.11.1")
    ],
    targets: [
        .executableTarget(
            name: "Backend",
            dependencies: [
                "Shared",
                .product(name: "AWSDynamoDB", package: "aws-sdk-swift"),
                .product(name: "AWSS3", package: "aws-sdk-swift"),
                .product(name: "AWSSNS", package: "aws-sdk-swift"),
                .product(name: "AWSCognitoIdentityProvider", package: "aws-sdk-swift"),
                .product(name: "AppStoreServerLibrary", package: "app-store-server-library-swift"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "AWSLambdaRuntime", package: "swift-aws-lambda-runtime"),
                .product(name: "AWSLambdaEvents", package: "swift-aws-lambda-events"),
            ],
            path: "Sources"
        ),
        .testTarget(
            name: "BackendTests",
            dependencies: [
                "Backend",
                .product(name: "CasePaths", package: "swift-case-paths"),
                .product(name: "DependenciesTestSupport", package: "swift-dependencies"),
                .product(name: "AWSCognitoIdentityProvider", package: "aws-sdk-swift"),
                .product(name: "AWSDynamoDB", package: "aws-sdk-swift")
            ],
            path: "Tests"
        ),
        // 初期データ注入　マイグレーション等を実行
        .testTarget(
            name: "BackendBootstrap",
            dependencies: ["Backend"],
            path: "Bootstrap"
        )
    ]
)
