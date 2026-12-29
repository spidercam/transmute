import Foundation
import Testing
@testable import TransmuteCore

@Suite("AppStateLogic")
struct AppStateLogicTests {
    @Test("hasMapping matches volume names case-insensitively")
    func hasMappingCaseInsensitive() {
        let settings = ConversionSettings(mappings: [
            VolumeMapping(volumeName: "Shared", style: .unc, uncPrefix: #"\\nas\Shared"#)
        ])

        #expect(settings.hasMapping(for: "Shared"))
        #expect(settings.hasMapping(for: "shared"))
        #expect(settings.hasMapping(for: "SHARED"))
        #expect(!settings.hasMapping(for: "Archive"))
    }

    @Test("upsertMapping appends new volume mappings")
    func upsertMappingAppendsNew() {
        var settings = ConversionSettings()
        let first = VolumeMapping(volumeName: "Shared", style: .unc, uncPrefix: #"\\nas\Shared"#)
        let second = VolumeMapping(volumeName: "Archive", style: .driveLetter, driveLetter: "A")

        settings.upsertMapping(first)
        settings.upsertMapping(second)

        #expect(settings.mappings == [first, second])
    }

    @Test("upsertMapping updates existing mapping by case-insensitive volume name and preserves ID")
    func upsertMappingUpdatesByVolumeNamePreservingID() {
        let existingID = UUID()
        let existing = VolumeMapping(
            id: existingID,
            volumeName: "Shared",
            style: .unc,
            uncPrefix: #"\\old\Shared"#
        )
        var settings = ConversionSettings(mappings: [existing])

        let replacement = VolumeMapping(
            id: UUID(),
            volumeName: "shared",
            style: .driveLetter,
            driveLetter: "S"
        )
        settings.upsertMapping(replacement)

        #expect(settings.mappings.count == 1)
        #expect(settings.mappings[0].id == existingID)
        #expect(settings.mappings[0].volumeName == "shared")
        #expect(settings.mappings[0].style == .driveLetter)
        #expect(settings.mappings[0].driveLetter == "S")
    }

    @Test("upsertMapping updates by ID and deduplicates colliding volume names")
    func upsertMappingUpdatesByIDAndDeduplicates() {
        let firstID = UUID()
        let secondID = UUID()
        let thirdID = UUID()
        var settings = ConversionSettings(mappings: [
            VolumeMapping(id: firstID, volumeName: "Design", style: .unc, uncPrefix: #"\\nas\Design"#),
            VolumeMapping(id: secondID, volumeName: "Shared", style: .unc, uncPrefix: #"\\nas\Shared"#),
            VolumeMapping(id: thirdID, volumeName: "Archive", style: .unc, uncPrefix: #"\\nas\Archive"#),
        ])

        // Rename first mapping to collide case-insensitively with the second mapping
        let renamed = VolumeMapping(
            id: firstID,
            volumeName: "SHARED",
            style: .driveLetter,
            driveLetter: "S"
        )
        settings.upsertMapping(renamed)

        #expect(settings.mappings.count == 2)
        #expect(settings.mappings.map(\.id) == [firstID, thirdID])
        #expect(settings.mappings[0] == renamed)
    }

    @Test("deleteMapping removes only the matching ID")
    func deleteMappingByID() {
        let first = VolumeMapping(volumeName: "Design", style: .unc, uncPrefix: #"\\nas\Design"#)
        let second = VolumeMapping(volumeName: "Shared", style: .unc, uncPrefix: #"\\nas\Shared"#)
        var settings = ConversionSettings(mappings: [first, second])

        settings.deleteMapping(id: first.id)
        #expect(settings.mappings == [second])

        settings.deleteMapping(id: UUID())
        #expect(settings.mappings == [second])
    }

    @Test("HistoryList ignores blank inputs or outputs and trims input whitespace")
    func historyListTrimsAndIgnoresEmpty() {
        let existing = [
            HistoryItem(input: "/Volumes/A", output: #"\\srv\A"#, direction: .macToWindows)
        ]

        #expect(HistoryList.record(input: "   \n\t ", output: #"\\srv\B"#, direction: .macToWindows, in: existing) == existing)
        #expect(HistoryList.record(input: "/Volumes/B", output: "", direction: .macToWindows, in: existing) == existing)

        let updated = HistoryList.record(
            input: "  /Volumes/B  \n",
            output: #"\\srv\B"#,
            direction: .macToWindows,
            in: existing
        )
        #expect(updated.count == 2)
        #expect(updated[0].input == "/Volumes/B")
        #expect(updated[0].output == #"\\srv\B"#)
        #expect(updated[1] == existing[0])
    }

    @Test("HistoryList deduplicates identical input/output pairs and promotes them to front")
    func historyListDeduplicatesAndPromotes() {
        let first = HistoryItem(input: "/Volumes/A", output: #"\\srv\A"#, direction: .macToWindows)
        let second = HistoryItem(input: "/Volumes/B", output: #"\\srv\B"#, direction: .macToWindows)
        let sameInputDifferentOutput = HistoryItem(input: "/Volumes/A", output: #"Z:\A"#, direction: .macToWindows)

        let history = [second, first, sameInputDifferentOutput]
        let newID = UUID()
        let updated = HistoryList.record(
            input: " /Volumes/A ",
            output: #"\\srv\A"#,
            direction: .macToWindows,
            in: history,
            id: newID
        )

        #expect(updated.count == 3)
        #expect(updated[0].id == newID)
        #expect(updated[0].input == "/Volumes/A")
        #expect(updated[0].output == #"\\srv\A"#)
        #expect(updated[1] == second)
        #expect(updated[2] == sameInputDifferentOutput)
    }

    @Test("HistoryList truncates to maxCount")
    func historyListTruncatesToMaxCount() {
        var history: [HistoryItem] = []
        for i in 1...35 {
            history = HistoryList.record(
                input: "/Volumes/Share/\(i)",
                output: #"\\srv\Share\\#(i)"#,
                direction: .macToWindows,
                in: history
            )
        }

        #expect(history.count == HistoryList.defaultMaxCount)
        #expect(history.first?.input == "/Volumes/Share/35")
        #expect(history.last?.input == "/Volumes/Share/6")
    }

    @Test("LegacyDefaultsMigrator copies missing keys without overwriting existing destination data")
    func legacyDefaultsMigrationCopiesMissingOnly() {
        let sourceSuite = "com.transmute.tests.legacy.\(UUID().uuidString)"
        let destSuite = "com.transmute.tests.dest.\(UUID().uuidString)"
        let source = UserDefaults(suiteName: sourceSuite)!
        let destination = UserDefaults(suiteName: destSuite)!
        defer {
            source.removePersistentDomain(forName: sourceSuite)
            destination.removePersistentDomain(forName: destSuite)
        }

        let settingsKey = "PathBridge.ConversionSettings.v1"
        let historyKey = "PathBridge.History.v1"
        let legacySettings = Data("legacy-settings".utf8)
        let legacyHistory = Data("legacy-history".utf8)
        let existingHistory = Data("current-history".utf8)

        source.set(legacySettings, forKey: settingsKey)
        source.set(legacyHistory, forKey: historyKey)
        destination.set(existingHistory, forKey: historyKey)

        LegacyDefaultsMigrator.migrateIfNeeded(
            currentBundleID: "com.local.Transmute",
            source: source,
            destination: destination,
            keys: [settingsKey, historyKey]
        )

        #expect(destination.data(forKey: settingsKey) == legacySettings)
        #expect(destination.data(forKey: historyKey) == existingHistory)
    }

    @Test("LegacyDefaultsMigrator skips migration when already running under legacy bundle ID")
    func legacyDefaultsMigrationSkipsLegacyBundleID() {
        let sourceSuite = "com.transmute.tests.legacy.\(UUID().uuidString)"
        let destSuite = "com.transmute.tests.dest.\(UUID().uuidString)"
        let source = UserDefaults(suiteName: sourceSuite)!
        let destination = UserDefaults(suiteName: destSuite)!
        defer {
            source.removePersistentDomain(forName: sourceSuite)
            destination.removePersistentDomain(forName: destSuite)
        }

        let settingsKey = "PathBridge.ConversionSettings.v1"
        source.set(Data("legacy-settings".utf8), forKey: settingsKey)

        LegacyDefaultsMigrator.migrateIfNeeded(
            currentBundleID: LegacyDefaultsMigrator.legacyBundleID,
            source: source,
            destination: destination,
            keys: [settingsKey]
        )

        #expect(destination.data(forKey: settingsKey) == nil)
    }

    @Test("ServiceInputConverter.extractInput prefers file URLs over plain text and handles empty inputs")
    func serviceExtractInput() {
        let urls = [
            URL(fileURLWithPath: "/Volumes/Shared/Logo.ai"),
            URL(fileURLWithPath: "/Volumes/Shared/Brand Guide.pdf"),
        ]

        #expect(
            ServiceInputConverter.extractInput(fileURLs: urls, string: "ignored")
                == "/Volumes/Shared/Logo.ai\n/Volumes/Shared/Brand Guide.pdf"
        )
        #expect(
            ServiceInputConverter.extractInput(fileURLs: [], string: #"\\nas\Shared\Logo.ai"#)
                == #"\\nas\Shared\Logo.ai"#
        )
        #expect(ServiceInputConverter.extractInput(fileURLs: nil, string: "") == nil)
        #expect(ServiceInputConverter.extractInput(fileURLs: nil, string: nil) == nil)
    }

    @Test("ServiceInputConverter.convert trims input, converts path, and updates history")
    func serviceConvertValidInput() {
        let settings = ConversionSettings(
            mappings: [
                VolumeMapping(volumeName: "Shared", style: .unc, uncPrefix: #"\\nas\Shared"#)
            ]
        )
        let existing = [
            HistoryItem(input: "/Volumes/Other/File.txt", output: #"\\nas\Other\File.txt"#, direction: .macToWindows)
        ]
        let itemID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)

        let outcome = ServiceInputConverter.convert(
            "  /Volumes/Shared/Design/Logo.ai \n",
            settings: settings,
            history: existing,
            historyItemID: itemID,
            timestamp: timestamp
        )

        #expect(outcome != nil)
        #expect(outcome?.trimmedInput == "/Volumes/Shared/Design/Logo.ai")
        #expect(outcome?.conversion.output == #"\\nas\Shared\Design\Logo.ai"#)
        #expect(outcome?.conversion.direction == .macToWindows)
        #expect(outcome?.updatedHistory.count == 2)
        #expect(outcome?.updatedHistory[0].id == itemID)
        #expect(outcome?.updatedHistory[0].input == "/Volumes/Shared/Design/Logo.ai")
        #expect(outcome?.updatedHistory[0].output == #"\\nas\Shared\Design\Logo.ai"#)
        #expect(outcome?.updatedHistory[1] == existing[0])
    }

    @Test("ServiceInputConverter.convert returns nil for blank input")
    func serviceConvertBlankInput() {
        let settings = ConversionSettings()
        #expect(ServiceInputConverter.convert("   \n\t  ", settings: settings) == nil)
        #expect(ServiceInputConverter.convert("", settings: settings) == nil)
    }
}
