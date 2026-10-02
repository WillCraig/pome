// swift-tools-version: 6.0
import PackageDescription
import Foundation

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "AppleWorkflowBridge",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "macpc", targets: ["macpc"])],
    targets: [
        .target(name: "MacpcCore", path: "Sources/MacpcCore"),
        .target(name: "NotesBridge", path: "Sources/NotesBridge"),
        .target(name: "AppleBridge", path: "Sources/AppleBridge"),
        .executableTarget(
            name: "macpc",
            dependencies: ["MacpcCore", "NotesBridge", "AppleBridge"],
            path: "Sources/macpc",
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", "\(packageRoot)/native/Info.plist"
            ])]
        ),
        .testTarget(name: "MacpcCoreTests", dependencies: ["MacpcCore"], path: "Tests/MacpcCoreTests"),
        .testTarget(name: "NotesBridgeTests", dependencies: ["NotesBridge"], path: "Tests/NotesBridgeTests")
    ],
    swiftLanguageModes: [.v5]
)
