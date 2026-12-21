// swift-tools-version: 5.9
import PackageDescription

// Pure-Swift logic: the shared PondCore and, on top of it, one target per mini app.
// No UIKit/SwiftUI here so the whole package builds and tests on Linux as well as in Xcode.
//
// The only dependency allowed is "a mini app's Core imports PondCore". No Core target imports
// another mini app's Core: that is what keeps one mini app from reaching into another's data.

// Complete concurrency checking for PondCore and its tests: a possible data race is a warning.
// On Linux, where scripts/check.sh runs, a warning in these two targets is an error, so the
// free gate fails on one. Xcode keeps them as warnings: a warning that only Apple's SDK
// produces must not stop the app from building.
let strict: [SwiftSetting] = {
    var settings: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]
    #if os(Linux)
    settings.append(.unsafeFlags(["-warnings-as-errors"]))
    #endif
    return settings
}()

let package = Package(
    name: "PondKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PondCore", targets: ["PondCore"]),
        .library(name: "InstaDuckCore", targets: ["InstaDuckCore"]),
        .library(name: "DailyCore", targets: ["DailyCore"]),
        .library(name: "QuestionsCore", targets: ["QuestionsCore"]),
        .library(name: "LiftCore", targets: ["LiftCore"]),
        .library(name: "GroceryCore", targets: ["GroceryCore"]),
    ],
    targets: [
        // The README beside the records sources is for people; it is not part of the build.
        .target(name: "PondCore", path: "Sources/PondCore", exclude: ["Records/README.md"], swiftSettings: strict),
        .target(name: "InstaDuckCore", dependencies: ["PondCore"], path: "Sources/InstaDuckCore"),
        .target(name: "DailyCore", dependencies: ["PondCore"], path: "Sources/DailyCore"),
        .target(
            name: "QuestionsCore",
            dependencies: ["PondCore"],
            path: "Sources/QuestionsCore",
            resources: [.process("Resources")]
        ),
        .target(
            name: "LiftCore",
            dependencies: ["PondCore"],
            path: "Sources/LiftCore",
            resources: [.process("Resources")]
        ),
        .target(name: "GroceryCore", dependencies: ["PondCore"], path: "Sources/GroceryCore"),
        .testTarget(name: "PondCoreTests", dependencies: ["PondCore"], path: "Tests/PondCoreTests", swiftSettings: strict),
        // These tests import PondCore themselves, so it is named here and not only reached through InstaDuckCore.
        .testTarget(
            name: "InstaDuckCoreTests",
            dependencies: ["InstaDuckCore", "PondCore"],
            path: "Tests/InstaDuckCoreTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "DailyCoreTests", dependencies: ["DailyCore", "PondCore"], path: "Tests/DailyCoreTests"),
        .testTarget(name: "QuestionsCoreTests", dependencies: ["QuestionsCore"], path: "Tests/QuestionsCoreTests"),
        .testTarget(
            name: "LiftCoreTests",
            dependencies: ["LiftCore"],
            path: "Tests/LiftCoreTests",
            resources: [.copy("Fixtures")]
        ),
        // The worked example of the extension guide. Its tests make their phones with PondCore's PondWorld.
        .testTarget(name: "GroceryCoreTests", dependencies: ["GroceryCore", "PondCore"], path: "Tests/GroceryCoreTests"),
    ]
)
