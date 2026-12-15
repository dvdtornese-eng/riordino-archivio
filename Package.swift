// swift-tools-version:5.9
// Riordino Backup — motore senza interfaccia (MotoreRiordino), comando di riga «riordino», la guida della finestra
// (GuidaRiordino: i passi e i testi, senza interfaccia) e il programma per il Mac (RiordinoBackupApp, SwiftUI).
// Motore e guida usano solo Foundation e la zlib del sistema: compilano e girano anche su Linux, dove girano le prove
// automatiche (i minuti macOS costano 10 volte). Il programma con la finestra esiste solo su macOS: su Linux
// `swift build` e `swift test` non lo vedono nemmeno (si aggiunge in fondo, dentro `#if os(macOS)`).
import PackageDescription

let package = Package(
    name: "RiordinoBackup",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MotoreRiordino", targets: ["MotoreRiordino"]),
        .library(name: "GuidaRiordino", targets: ["GuidaRiordino"]),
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
        .target(
            name: "GuidaRiordino",
            dependencies: ["MotoreRiordino"]
        ),
        .testTarget(
            name: "MotoreRiordinoTests",
            dependencies: ["MotoreRiordino", "CZlib"]
        ),
        .testTarget(
            name: "GuidaRiordinoTests",
            dependencies: ["GuidaRiordino", "MotoreRiordino"]
        ),
    ]
)

#if os(macOS)
// Il programma con la finestra (SwiftUI, macOS 13 o più recente). Si impacchetta in «Riordino Backup.app» con
// scripts/crea-app.sh e nel DMG con scripts/crea-dmg.sh.
package.products.append(.executable(name: "RiordinoBackupApp", targets: ["RiordinoBackupApp"]))
package.targets.append(
    .executableTarget(
        name: "RiordinoBackupApp",
        dependencies: ["GuidaRiordino", "MotoreRiordino"],
        path: "Sources/RiordinoBackupApp"
    )
)
#endif
