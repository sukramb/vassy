// swift-tools-version:6.0
// PROTOTYPE, throwaway: three designs for a Vassy notch extension. Not part of the app.
// Run: swift run --package-path prototypes/notch
import PackageDescription

let package = Package(
    name: "NotchPrototype",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "NotchPrototype", path: "Sources", swiftSettings: [.swiftLanguageMode(.v5)])]
)
