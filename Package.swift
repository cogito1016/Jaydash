// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Jaydash",
    platforms: [.macOS(.v13)],
    dependencies: [
        // Real terminal emulator (zsh, vim, ssh, colors, Tab completion, etc. all work)
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", .upToNextMinor(from: "1.18.0")),
    ],
    targets: [
        .executableTarget(
            name: "Jaydash",
            dependencies: ["SwiftTerm"],
            path: "Sources"
        ),
    ]
)
