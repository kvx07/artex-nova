// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ARTEXNova",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ARTEXNova", targets: ["NovaApp"]),
        .executable(name: "nova", targets: ["NovaCLI"]),
        .library(name: "NovaCore", targets: ["NovaCore"]),
    ],
    targets: [
        .target(
            name: "CSQLite",
            path: "Sources/CSQLite",
            exclude: ["include/CSQLite.h", "include/sqlite3.h"],
            cSettings: [
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_THREADSAFE", to: "1"),
                .define("SQLITE_OMIT_LOAD_EXTENSION"),
                .define("SQLITE_DQS", to: "0"),
            ]
        ),
        .target(
            name: "NovaCore",
            dependencies: ["CSQLite"],
            path: "Sources/NovaCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "NovaUI",
            dependencies: ["NovaCore"],
            path: "Sources/NovaUI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "NovaApp",
            dependencies: ["NovaUI", "NovaCore"],
            path: "Sources/NovaApp",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "NovaCLI",
            dependencies: ["NovaCore"],
            path: "Sources/NovaCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "NovaSelfTest",
            dependencies: ["NovaCore"],
            path: "Sources/NovaSelfTest",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
