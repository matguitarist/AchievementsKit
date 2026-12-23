// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AchievementsKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        // The RetroAchievements account, sign-in, ROM hashes, and a game's achievements with the
        // player's unlocks. No SwiftUI.
        .library(name: "AchievementsKit", targets: ["AchievementsKit"]),
        // The sign-in section for Settings. Re-exports AchievementsKit.
        .library(name: "AchievementsKitUI", targets: ["AchievementsKitUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/matguitarist/FileKit", from: "0.5.0"),
    ],
    targets: [
        .target(name: "AchievementsKit", dependencies: ["FileKit"]),
        .target(name: "AchievementsKitUI", dependencies: ["AchievementsKit"], resources: [.process("Resources")]),
        .testTarget(name: "AchievementsKitTests", dependencies: ["AchievementsKit", "AchievementsKitUI"]),
    ]
)
