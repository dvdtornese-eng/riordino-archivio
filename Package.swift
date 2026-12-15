// swift-tools-version:5.9
// Riordino Backup — motore senza interfaccia (MotoreRiordino) e comando di riga «riordino».
// Il motore usa solo Foundation e la zlib del sistema: compila e gira anche su Linux,
// dove girano le prove automatiche (i minuti macOS costano 10 volte).
import PackageDescription

let package = Package(
    name: "RiordinoBackup",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MotoreRiordino", targets: ["MotoreRiordino"]),
        .executable(name: "riordino", targets: ["riordino"]),
    ],
    targets: [
        .systemLibrary(
            name: "CZlib",
            path: "Sources/CZlib",
            providers: [.apt(["zlib1g-dev"])]
        ),
        .target(
            name: "MotoreRiordino",
            dependencies: ["CZlib"]
        ),
        .executableTarget(
            name: "riordino",
            dependencies: ["MotoreRiordino"]
        ),
        .testTarget(
            name: "MotoreRiordinoTests",
            dependencies: ["MotoreRiordino", "CZlib"]
        ),
    ]
)
