// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "sidecar120",
    platforms: [.macOS(.v14)],
    targets: [
        // Объявления приватных классов и ObjC-обёртка, которая ловит NSException (Swift этого не умеет).
        .target(
            name: "SidecarPrivate",
            linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("Foundation")]
        ),
        .executableTarget(
            name: "sidecar120",
            dependencies: ["SidecarPrivate"],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("QuartzCore")]
        ),
    ]
)
