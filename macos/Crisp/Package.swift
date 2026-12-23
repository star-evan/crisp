// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Crisp",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "Crisp", targets: ["Crisp"])
    ],
    targets: [
        .target(
            name: "CCrispCore",
            path: "Sources/Bridge",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "Crisp",
            dependencies: ["CCrispCore"],
            path: "Sources",
            exclude: ["Bridge"],
            linkerSettings: [
                .unsafeFlags(["-L../../target/release", "-lcrisp_core"]),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("Carbon"),
                .linkedFramework("ImageIO"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
