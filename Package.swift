// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PasteSlip",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PasteSlipCore"),
        .executableTarget(name: "PasteSlip", dependencies: ["PasteSlipCore"]),
        .testTarget(name: "PasteSlipCoreTests", dependencies: ["PasteSlipCore"]),
    ]
)
