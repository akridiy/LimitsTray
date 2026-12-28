// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LimitsTray",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "LimitsTrayCore", targets: ["LimitsTrayCore"]),
        .executable(name: "LimitsTray", targets: ["LimitsTray"])
    ],
    targets: [
        .target(
            name: "CLibProc",
            path: "Sources/CLibProc",
            publicHeadersPath: "include"
        ),
        .target(
            name: "LimitsTrayCore",
            dependencies: ["CLibProc"],
            path: "Sources/LimitsTrayCore"
        ),
        .executableTarget(
            name: "LimitsTray",
            dependencies: ["LimitsTrayCore"],
            path: "Sources/LimitsTray"
        ),
        .testTarget(
            name: "LimitsTrayTests",
            dependencies: ["LimitsTrayCore"],
            path: "Tests/LimitsTrayTests"
        )
    ]
)
