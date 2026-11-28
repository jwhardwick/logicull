// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Logicull",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "LogicullCore", path: "Sources/LogicullCore"),
        .executableTarget(name: "Logicull", dependencies: ["LogicullCore"], path: "Sources/Logicull"),
        .testTarget(name: "LogicullCoreTests", dependencies: ["LogicullCore"], path: "Tests/LogicullCoreTests"),
    ]
)
