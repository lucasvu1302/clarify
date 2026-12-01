import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// The prototype's screens each created their engine in `private let engine = Engine()`, so every time the
/// shell built a screen, that screen got a new engine. The shell keeps that by calling a factory per screen.
@Suite("MainShellView")
@MainActor
struct MainShellViewTests {
    final class Counter {
        var calls: [String: Int] = [:]

        func count(_ name: String) {
            calls[name, default: 0] += 1
        }
    }

    private func dependencies(_ counter: Counter) -> ClarifyDependencies {
        ClarifyDependencies(
            makeCheckup: {
                counter.count("checkup")
                return CheckupUseCase(
                    junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
                    fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                    applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: []),
                    sounds: RecordingSoundFeedback())
            },
            makeJunkScanner: {
                counter.count("junk"); return FakeJunkScanner()
            },
            makePersistenceScanner: {
                counter.count("persistence"); return FakePersistenceScanner()
            },
            makePerformanceMaintainer: {
                counter.count("performance"); return FakePerformanceMaintainer()
            },
            makePrivilegedRunner: {
                counter.count("runner"); return FakeCommandRunner()
            },
            makeApplicationsManager: {
                counter.count("applications"); return FakeApplicationsManager()
            },
            makeFileReviewScanner: {
                counter.count("fileReview"); return FakeFileReviewScanner()
            },
            makeStorageMapScanner: {
                counter.count("storageMap"); return FakeStorageMapScanner()
            },
            makePrivacyScanner: {
                counter.count("privacy"); return FakePrivacyScanner()
            },
            makeTelemetry: {
                counter.count("telemetry"); return FakeTelemetry()
            },
            cloudFiles: FakeCloudFiles(),
            fileSystem: FakeFileSystem(),
            appQuitter: FakeAppQuitter(),
            settings: FakeSettings(enabledNodes: []),
            permissions: FakePermissionProbe(),
            languages: FakeInterfaceLanguages(),
            relauncher: FakeRelauncher()
        )
    }

    @Test func everyBuildOfTheShellMakesFreshEngines() {
        let counter = Counter()
        let shell = MainShellView(dependencies: dependencies(counter))

        _ = shell.body
        let once = counter.calls
        _ = shell.body

        #expect(
            once == [
                "checkup": 1, "junk": 1, "persistence": 1, "performance": 1, "runner": 1, "applications": 1,
                "fileReview": 1, "storageMap": 1, "telemetry": 1,
            ])
        #expect(counter.calls.values.allSatisfy { $0 == 2 })
        #expect(counter.calls["privacy"] == nil)
    }
}
