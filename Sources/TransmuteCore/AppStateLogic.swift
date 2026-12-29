import Foundation

public extension ConversionSettings {
    func hasMapping(for volumeName: String) -> Bool {
        mappings.contains {
            $0.volumeName.caseInsensitiveCompare(volumeName) == .orderedSame
        }
    }

    mutating func upsertMapping(_ mapping: VolumeMapping) {
        if let idx = mappings.firstIndex(where: { $0.id == mapping.id }) {
            mappings[idx] = mapping
            mappings.removeAll {
                $0.id != mapping.id &&
                $0.volumeName.caseInsensitiveCompare(mapping.volumeName) == .orderedSame
            }
        } else if let idx = mappings.firstIndex(where: {
            $0.volumeName.caseInsensitiveCompare(mapping.volumeName) == .orderedSame
        }) {
            var updated = mapping
            updated.id = mappings[idx].id
            mappings[idx] = updated
        } else {
            mappings.append(mapping)
        }
    }

    mutating func deleteMapping(id: UUID) {
        mappings.removeAll { $0.id == id }
    }
}

public enum HistoryList {
    public static let defaultMaxCount = 30

    public static func record(
        input: String,
        output: String,
        direction: ConversionDirection,
        in history: [HistoryItem],
        maxCount: Int = defaultMaxCount,
        id: UUID = UUID(),
        timestamp: Date = Date()
    ) -> [HistoryItem] {
        let trimmedIn = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIn.isEmpty, !output.isEmpty, maxCount > 0 else {
            return history
        }
        var updated = history
        updated.removeAll { $0.input == trimmedIn && $0.output == output }
        updated.insert(
            HistoryItem(id: id, timestamp: timestamp, input: trimmedIn, output: output, direction: direction),
            at: 0
        )
        if updated.count > maxCount {
            updated = Array(updated.prefix(maxCount))
        }
        return updated
    }
}

public enum LegacyDefaultsMigrator {
    public static let legacyBundleID = "com.local.PathBridge"

    public static func migrateIfNeeded(
        currentBundleID: String?,
        legacyBundleID: String = legacyBundleID,
        source: UserDefaults?,
        destination: UserDefaults,
        keys: [String]
    ) {
        guard currentBundleID != legacyBundleID, let source else {
            return
        }
        for key in keys {
            if destination.data(forKey: key) == nil,
               let legacyData = source.data(forKey: key) {
                destination.set(legacyData, forKey: key)
            }
        }
    }
}
