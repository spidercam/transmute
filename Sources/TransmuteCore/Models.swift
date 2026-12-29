import Foundation

public enum OutputStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case unc
    case driveLetter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .unc:
            return "UNC Network (\\\\server\\share)"
        case .driveLetter:
            return "Mapped Drive (Z:\\)"
        }
    }

    public var shortName: String {
        switch self {
        case .unc: return "UNC"
        case .driveLetter: return "Drive"
        }
    }
}

public enum ConversionDirection: String, Codable, Sendable {
    case macToWindows
    case windowsToMac

    public var label: String {
        switch self {
        case .macToWindows: return "macOS → Windows"
        case .windowsToMac: return "Windows → macOS"
        }
    }
}

public struct VolumeMapping: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var volumeName: String
    public var style: OutputStyle
    public var uncPrefix: String
    public var driveLetter: String
    public var includeVolumeInDrivePath: Bool

    public init(
        id: UUID = UUID(),
        volumeName: String,
        style: OutputStyle = .unc,
        uncPrefix: String = "",
        driveLetter: String = "Z",
        includeVolumeInDrivePath: Bool = false
    ) {
        self.id = id
        self.volumeName = volumeName
        self.style = style
        self.uncPrefix = uncPrefix
        self.driveLetter = driveLetter
        self.includeVolumeInDrivePath = includeVolumeInDrivePath
    }

    public var previewTarget: String {
        switch style {
        case .unc:
            let cleaned = uncPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "\\\\\(volumeName)" : cleaned
        case .driveLetter:
            let letter = Self.normalizedDriveLetter(driveLetter)
            if includeVolumeInDrivePath {
                return "\(letter):\\\(volumeName)"
            }
            return "\(letter):\\"
        }
    }

    public static func normalizedDriveLetter(_ raw: String) -> String {
        let filtered = raw.uppercased().filter { $0.isLetter }
        if let first = filtered.first {
            return String(first)
        }
        return "Z"
    }
}

public struct ConversionSettings: Codable, Equatable, Sendable {
    public var defaultStyle: OutputStyle
    public var defaultServerHost: String
    public var defaultDriveLetter: String
    public var defaultIncludeVolumeInDrivePath: Bool
    public var quoteIfContainsSpaces: Bool
    public var autoCopyOnDrop: Bool
    public var useMountedVolumeAutoDetect: Bool
    public var mappings: [VolumeMapping]

    public init(
        defaultStyle: OutputStyle = .unc,
        defaultServerHost: String = "",
        defaultDriveLetter: String = "Z",
        defaultIncludeVolumeInDrivePath: Bool = false,
        quoteIfContainsSpaces: Bool = false,
        autoCopyOnDrop: Bool = true,
        useMountedVolumeAutoDetect: Bool = true,
        mappings: [VolumeMapping] = []
    ) {
        self.defaultStyle = defaultStyle
        self.defaultServerHost = defaultServerHost
        self.defaultDriveLetter = defaultDriveLetter
        self.defaultIncludeVolumeInDrivePath = defaultIncludeVolumeInDrivePath
        self.quoteIfContainsSpaces = quoteIfContainsSpaces
        self.autoCopyOnDrop = autoCopyOnDrop
        self.useMountedVolumeAutoDetect = useMountedVolumeAutoDetect
        self.mappings = mappings
    }
}

public struct MountedNetworkVolume: Identifiable, Equatable, Sendable {
    public var id: String { mountPoint }
    public var volumeName: String
    public var mountPoint: String
    public var serverHost: String
    public var shareName: String
    public var fileSystemType: String

    public init(
        volumeName: String,
        mountPoint: String,
        serverHost: String,
        shareName: String,
        fileSystemType: String
    ) {
        self.volumeName = volumeName
        self.mountPoint = mountPoint
        self.serverHost = serverHost
        self.shareName = shareName
        self.fileSystemType = fileSystemType
    }

    public var uncPrefix: String {
        let rawShare = shareName.isEmpty ? volumeName : shareName
        let normalizedShare = rawShare
            .replacingOccurrences(of: "/", with: "\\")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\\"))
        return "\\\\\(serverHost)\\\(normalizedShare)"
    }
}

public struct ConversionResult: Equatable, Sendable {
    public var input: String
    public var output: String
    public var direction: ConversionDirection
    public var detectedVolume: String?
    public var ruleDescription: String
    public var warnings: [String]
    public var smbURL: URL?

    public init(
        input: String,
        output: String,
        direction: ConversionDirection,
        detectedVolume: String? = nil,
        ruleDescription: String = "",
        warnings: [String] = [],
        smbURL: URL? = nil
    ) {
        self.input = input
        self.output = output
        self.direction = direction
        self.detectedVolume = detectedVolume
        self.ruleDescription = ruleDescription
        self.warnings = warnings
        self.smbURL = smbURL
    }
}

public struct HistoryItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var input: String
    public var output: String
    public var direction: ConversionDirection

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        input: String,
        output: String,
        direction: ConversionDirection
    ) {
        self.id = id
        self.timestamp = timestamp
        self.input = input
        self.output = output
        self.direction = direction
    }
}
