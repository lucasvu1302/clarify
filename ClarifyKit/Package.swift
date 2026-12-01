// swift-tools-version: 6.4
import PackageDescription

// Xcode 27's "Approachable Concurrency" defaults, the same in every module and in the app target, and no warnings.
let concurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .treatAllWarnings(as: .error),
]

// Code that draws or drives the interface runs on the main actor unless it says otherwise.
let mainActorByDefault: [SwiftSetting] = concurrency + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "ClarifyKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ClarifyDomain", targets: ["ClarifyDomain"]),
        .library(name: "ClarifyData", targets: ["ClarifyData"]),
        .library(name: "ClarifyPresentation", targets: ["ClarifyPresentation"]),
        .library(name: "ClarifyComposition", targets: ["ClarifyComposition"]),
        .library(name: "ClarifyHelperInterface", targets: ["ClarifyHelperInterface"]),
    ],
    targets: [
        // Entities, the ports the outer layers implement, and the use cases. Foundation only.
        .target(name: "ClarifyDomain", swiftSettings: concurrency),
        // The XPC contract, mutual code-signing requirements and root staging rules shared by ClarifyData and ClarifyHelper.
        .target(name: "ClarifyHelperInterface", dependencies: ["ClarifyDomain"], swiftSettings: concurrency),
        // macOS adapters behind the Domain ports: scanners, maintenance commands, telemetry, settings, permission probes.
        .target(
            name: "ClarifyData",
            dependencies: ["ClarifyDomain", "ClarifyHelperInterface"],
            swiftSettings: concurrency
        ),
        // SwiftUI and AppKit screens. Depends on ClarifyDomain only, never on ClarifyData.
        .target(name: "ClarifyPresentation", dependencies: ["ClarifyDomain"], swiftSettings: mainActorByDefault),
        // The composition root: the only module that wires ClarifyData adapters into ClarifyPresentation.
        .target(
            name: "ClarifyComposition",
            dependencies: ["ClarifyDomain", "ClarifyData", "ClarifyPresentation"],
            swiftSettings: mainActorByDefault
        ),
        // Development tool behind `make snapshots`: draws the screens to PNG files. Never part of the app.
        .executableTarget(
            name: "ClarifySnapshots",
            dependencies: ["ClarifyDomain", "ClarifyPresentation", "ClarifyComposition", "ClarifyTestSupport"],
            swiftSettings: mainActorByDefault
        ),
        // Fakes of the Domain ports, shared by the test targets.
        .target(
            name: "ClarifyTestSupport",
            dependencies: ["ClarifyDomain"],
            path: "Tests/ClarifyTestSupport",
            swiftSettings: concurrency
        ),
        .testTarget(
            name: "ClarifyDomainTests",
            dependencies: ["ClarifyDomain", "ClarifyTestSupport"],
            swiftSettings: concurrency
        ),
        .testTarget(
            name: "ClarifyDataTests",
            dependencies: ["ClarifyData", "ClarifyHelperInterface", "ClarifyDomain"],
            swiftSettings: concurrency
        ),
        .testTarget(
            name: "ClarifyPresentationTests",
            dependencies: ["ClarifyPresentation", "ClarifyDomain", "ClarifyTestSupport"],
            swiftSettings: mainActorByDefault
        ),
    ]
)
