// swift-tools-version: 6.2
// Built by scripts/render-view inside its cache, where Packages/ and Sources/RenderView/App are synced from the checkout.
import PackageDescription

let package = Package(
    name: "RenderView",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "Packages/SaturnCore"),
        .package(path: "Packages/SaturnUI"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.18.0"),
    ],
    targets: [
        .executableTarget(
            name: "render-view",
            dependencies: [
                .product(name: "SaturnCore", package: "SaturnCore"),
                .product(name: "SaturnUI", package: "SaturnUI"),
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            path: "Sources/RenderView",
            exclude: ["Tool/RealExplorer"]
        ),
    ]
)
