// swift-tools-version: 5.9
// The native iOS library. It lives in native/ios; this manifest is at the
// repository root because Swift Package Manager only resolves a git
// dependency whose Package.swift is at the root.
import PackageDescription

let package = Package(
    name: "LocationIntegrity",
    platforms: [
        .iOS(.v14),
        // macOS only so the platform-independent core can be tested with `swift test`.
        .macOS(.v12),
    ],
    products: [
        .library(name: "LocationIntegrity", targets: ["LocationIntegrity"]),
    ],
    targets: [
        .target(
            name: "LocationIntegrity",
            path: "native/ios/Sources/LocationIntegrity",
            resources: [.process("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "LocationIntegrityTests",
            dependencies: ["LocationIntegrity"],
            path: "native/ios/Tests/LocationIntegrityTests"
        ),
    ]
)
