// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "HeadLink",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "HeadLinkCore", targets: ["HeadLinkCore"]),
        .executable(name: "headlink", targets: ["headlink"]),
        .executable(name: "HeadLinkMenu", targets: ["HeadLinkMenu"]),
    ],
    targets: [
        // C API over Karabiner's C++ VirtualHIDDevice client (headers vendored in Vendor/karabiner).
        .target(
            name: "VirtualHIDBridge",
            cxxSettings: [
                .headerSearchPath("../../Vendor/karabiner/include"),
                .define("ASIO_STANDALONE"),
            ]
        ),
        // Shared logic: reused later by the menu bar app.
        .target(name: "HeadLinkCore", dependencies: ["VirtualHIDBridge"]),
        // CLI for the probe test and for tuning settings.
        .executableTarget(name: "headlink", dependencies: ["HeadLinkCore"]),
        // Menu bar app (user session): UI, hotkeys, HOTAS buttons, profiles. Bundled by install.sh.
        .executableTarget(name: "HeadLinkMenu", dependencies: ["HeadLinkCore"]),
        .testTarget(name: "HeadLinkCoreTests", dependencies: ["HeadLinkCore"]),
    ],
    cxxLanguageStandard: .gnucxx2b
)
