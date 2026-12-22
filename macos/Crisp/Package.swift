// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Crisp",
    platforms: [
        .macOS(.v14)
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
                .linkedFramework("Vision"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("Carbon"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
