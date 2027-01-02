// swift-tools-version: 6.2
import PackageDescription

#if os(Linux)
let core: [Target] = [
    .systemLibrary(name: "MemoCoreFFI", path: "Linux/MemoCoreFFI"),
    .systemLibrary(name: "SQLite3", path: "Linux/SQLite3"),
]
let kitDependencies: [Target.Dependency] = ["MemoCore", "SQLite3", .product(name: "Crypto", package: "swift-crypto")]
let packages: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", from: "4.2.0")]
#else
let core: [Target] = [.binaryTarget(name: "MemoCoreFFI", path: "MemoCoreFFI.xcframework")]
let kitDependencies: [Target.Dependency] = ["MemoCore"]
let packages: [Package.Dependency] = []
#endif

let package = Package(
    name: "MemoKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "MemoKit", targets: ["MemoKit", "MemoCore"])],
    dependencies: packages,
    targets: core + [
        .target(name: "MemoCore", dependencies: ["MemoCoreFFI"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "MemoKit", dependencies: kitDependencies, resources: [.process("Words")]),
        .testTarget(name: "MemoKitTests", dependencies: ["MemoKit"], resources: [.copy("Fixtures")]),
    ]
)
