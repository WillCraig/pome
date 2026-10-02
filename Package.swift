// swift-tools-version: 6.0
import PackageDescription
import Foundation

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "Pome",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "pm", targets: ["pm"])],
    targets: [
        .target(name: "PomeCore", path: "Sources/PomeCore"),
        .target(name: "NotesBridge", dependencies: ["PomeCore"], path: "Sources/NotesBridge"),
        .target(name: "AppleBridge", path: "Sources/AppleBridge"),
        .executableTarget(
            name: "pm",
            dependencies: ["PomeCore", "NotesBridge", "AppleBridge"],
            path: "Sources/pm",
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", "\(packageRoot)/native/Info.plist"
            ])]
        ),
        .testTarget(name: "PomeCoreTests", dependencies: ["PomeCore"], path: "tests/PomeCoreTests"),
        .testTarget(name: "NotesBridgeTests", dependencies: ["NotesBridge"], path: "tests/NotesBridgeTests")
    ],
    swiftLanguageModes: [.v5]
)
