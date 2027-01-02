import Foundation

public enum PathConverter {
    /// A local directory name alone cannot identify the server behind a UNC path.
    public static func needsServerMount(_ result: ConversionResult, mountedVolumes: [MountedNetworkVolume]) -> Bool {
        guard let target = result.smbURL, let host = target.host, let volume = result.detectedVolume else {
            return false
        }
        let prefix = "\\\\\(host)" + target.path.replacingOccurrences(of: "/", with: "\\")
        return !mountedVolumes.contains {
            $0.mountPoint.caseInsensitiveCompare("/Volumes/\(volume)") == .orderedSame &&
            $0.uncPrefix.caseInsensitiveCompare(prefix) == .orderedSame
        }
    }

    /// Detects whether the input looks like a macOS path or a Windows path.
    public static func detectDirection(for rawInput: String) -> ConversionDirection {
        let cleaned = stripSurroundingQuotes(rawInput.trimmingCharacters(in: .whitespacesAndNewlines))
        if cleaned.hasPrefix("\\\\") {
            return .windowsToMac
        }
        if cleaned.count >= 2 {
            let chars = Array(cleaned)
            if chars[0].isLetter && chars[1] == ":" {
                if chars.count == 2 || chars[2] == "\\" || chars[2] == "/" {
                    return .windowsToMac
                }
            }
        }
        return .macToWindows
    }

    /// Automatically detects direction and converts the path (or multiple newline-separated paths).
    public static func convert(
        _ rawInput: String,
        settings: ConversionSettings,
        mountedVolumes: [MountedNetworkVolume] = [],
        forcedDirection: ConversionDirection? = nil
    ) -> ConversionResult {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ConversionResult(
                input: rawInput,
                output: "",
                direction: forcedDirection ?? .macToWindows,
                ruleDescription: ""
            )
        }

        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let context = PreparedContext(settings: settings, mountedVolumes: mountedVolumes)

        if lines.count > 1 {
            let lineResults = lines.map {
                convertSingleLine($0, context: context, forcedDirection: forcedDirection)
            }
            let outputs = lineResults.map(\.output).filter { !$0.isEmpty }
            let uniqueVolumes = Set(lineResults.compactMap(\.detectedVolume))
            var seenWarnings = Set<String>()
            var warnings: [String] = []
            for warning in lineResults.flatMap(\.warnings) {
                if seenWarnings.insert(warning).inserted {
                    warnings.append(warning)
                }
            }
            return ConversionResult(
                input: rawInput,
                output: outputs.joined(separator: "\n"),
                direction: lineResults.first?.direction ?? forcedDirection ?? .macToWindows,
                detectedVolume: uniqueVolumes.count == 1 ? uniqueVolumes.first : nil,
                ruleDescription: "Converted \(lineResults.count) paths",
                warnings: warnings
            )
        }

        return convertSingleLine(
            lines.first ?? trimmed,
            context: context,
            forcedDirection: forcedDirection,
            originalInput: rawInput
        )
    }

    private struct PreparedContext {
        struct NormalizedUNCMapping {
            let mapping: VolumeMapping
            let prefix: String
            let prefixWithSlash: String
            let smbURL: URL?
        }

        struct NormalizedMount {
            let mounted: MountedNetworkVolume
            let prefix: String
            let prefixWithSlash: String
            let smbURL: URL?
        }

        let settings: ConversionSettings
        let defaultHost: String
        let mappingsByVolume: [String: VolumeMapping]
        let uncMappings: [NormalizedUNCMapping]
        let driveMappings: [String: VolumeMapping]
        let sortedMounts: [NormalizedMount]
        let mountsByVolume: [String: MountedNetworkVolume]
        let knownHosts: Set<String>

        init(settings: ConversionSettings, mountedVolumes: [MountedNetworkVolume]) {
            self.settings = settings
            self.defaultHost = settings.defaultServerHost
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\\/"))

            var byVol: [String: VolumeMapping] = [:]
            var unc: [NormalizedUNCMapping] = []
            var drives: [String: VolumeMapping] = [:]
            for mapping in settings.mappings {
                let volKey = mapping.volumeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if byVol[volKey] == nil {
                    byVol[volKey] = mapping
                }
                switch mapping.style {
                case .unc:
                    let prefix = PathConverter.normalizeUNCPrefix(mapping.uncPrefix)
                    if !prefix.isEmpty {
                        unc.append(NormalizedUNCMapping(
                            mapping: mapping,
                            prefix: prefix,
                            prefixWithSlash: prefix + "\\",
                            smbURL: PathConverter.makeSMBURL(fromUNCPrefix: prefix)
                        ))
                    }
                case .driveLetter:
                    let letter = VolumeMapping.normalizedDriveLetter(mapping.driveLetter)
                    if drives[letter] == nil {
                        drives[letter] = mapping
                    }
                }
            }
            self.mappingsByVolume = byVol
            self.uncMappings = unc.sorted { $0.prefix.count > $1.prefix.count }
            self.driveMappings = drives

            var mounts: [NormalizedMount] = []
            var mountByVol: [String: MountedNetworkVolume] = [:]
            var hosts = Set<String>()
            if !self.defaultHost.isEmpty {
                hosts.insert(self.defaultHost.lowercased())
            }
            for mounted in mountedVolumes {
                let volKey = mounted.volumeName.lowercased()
                if mountByVol[volKey] == nil {
                    mountByVol[volKey] = mounted
                }
                if !mounted.serverHost.isEmpty {
                    hosts.insert(mounted.serverHost.lowercased())
                }
                let prefix = PathConverter.normalizeUNCPrefix(mounted.uncPrefix)
                if !prefix.isEmpty {
                    let effectiveShare = (mounted.shareName.isEmpty ? mounted.volumeName : mounted.shareName)
                        .replacingOccurrences(of: "\\", with: "/")
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    mounts.append(NormalizedMount(
                        mounted: mounted,
                        prefix: prefix,
                        prefixWithSlash: prefix + "\\",
                        smbURL: PathConverter.makeSMBURL(host: mounted.serverHost, share: effectiveShare)
                    ))
                }
            }
            self.sortedMounts = mounts.sorted { $0.prefix.count > $1.prefix.count }
            self.mountsByVolume = mountByVol
            self.knownHosts = hosts
        }
    }

    private static func convertSingleLine(
        _ trimmed: String,
        context: PreparedContext,
        forcedDirection: ConversionDirection?,
        originalInput: String? = nil
    ) -> ConversionResult {
        let direction = forcedDirection ?? detectDirection(for: trimmed)
        var result: ConversionResult
        switch direction {
        case .macToWindows:
            result = convertMacToWindows(trimmed, context: context)
        case .windowsToMac:
            result = convertWindowsToMac(trimmed, context: context)
        }
        if let originalInput {
            result.input = originalInput
        }
        return result
    }

    /// Converts a macOS path (e.g. `/Volumes/Shared/...`, `smb://host/Shared/...`, `file:///Volumes/Shared/...`)
    /// into a Windows UNC or mapped-drive path.
    public static func convertMacToWindows(
        _ rawInput: String,
        settings: ConversionSettings,
        mountedVolumes: [MountedNetworkVolume] = []
    ) -> ConversionResult {
        convertMacToWindows(rawInput, context: PreparedContext(settings: settings, mountedVolumes: mountedVolumes))
    }

    private static func convertMacToWindows(
        _ rawInput: String,
        context: PreparedContext
    ) -> ConversionResult {
        let settings = context.settings
        let normalized = normalizeMacInput(rawInput)
        let path = normalized.path
        var warnings: [String] = []

        // Parse /Volumes/<volume>/<subpath...>
        if let parsed = extractVolumeComponents(from: path) {
            let volumeName = parsed.volume
            let subpath = parsed.subpath
            let volumeKey = volumeName.lowercased()

            let windowsPath: String
            let ruleDescription: String

            if let mapping = context.mappingsByVolume[volumeKey] {
                windowsPath = applyMapping(mapping, volumeName: volumeName, subpath: subpath)
                ruleDescription = "Custom mapping for \"\(mapping.volumeName)\""
            } else if let smbHost = normalized.smbHost, !smbHost.isEmpty {
                windowsPath = buildUNCPath(prefix: "\\\\\(smbHost)\\\(volumeName)", subpath: subpath)
                ruleDescription = "From SMB URL host (\(smbHost))"
            } else if settings.useMountedVolumeAutoDetect,
                      settings.defaultStyle == .unc,
                      let mounted = context.mountsByVolume[volumeKey] {
                windowsPath = buildUNCPath(prefix: mounted.uncPrefix, subpath: subpath)
                ruleDescription = "Auto-detected mount (\(mounted.serverHost))"
            } else {
                switch settings.defaultStyle {
                case .unc:
                    let host = context.defaultHost
                    if host.isEmpty {
                        windowsPath = buildUNCPath(prefix: "\\\\\(volumeName)", subpath: subpath)
                        ruleDescription = "UNC path (no server host set)"
                    } else {
                        windowsPath = buildUNCPath(prefix: "\\\\\(host)\\\(volumeName)", subpath: subpath)
                        ruleDescription = "Default UNC server (\(host))"
                    }
                case .driveLetter:
                    let letter = VolumeMapping.normalizedDriveLetter(settings.defaultDriveLetter)
                    if settings.defaultIncludeVolumeInDrivePath {
                        windowsPath = buildDrivePath(letter: letter, components: [volumeName] + subpath)
                    } else {
                        windowsPath = buildDrivePath(letter: letter, components: subpath)
                    }
                    ruleDescription = "Default drive (\(letter):\\)"
                }
            }

            let finalOutput = applyQuotingIfNeeded(windowsPath, enabled: settings.quoteIfContainsSpaces)
            return ConversionResult(
                input: rawInput,
                output: finalOutput,
                direction: .macToWindows,
                detectedVolume: volumeName,
                ruleDescription: ruleDescription,
                warnings: warnings
            )
        }

        // Fallback for non-/Volumes/ macOS paths
        let trimmedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let converted = trimmedPath.replacingOccurrences(of: "/", with: "\\")
        let fallbackOutput = applyQuotingIfNeeded(converted, enabled: settings.quoteIfContainsSpaces)
        warnings.append("Path does not start with /Volumes/ — converted slashes only.")

        return ConversionResult(
            input: rawInput,
            output: fallbackOutput,
            direction: .macToWindows,
            detectedVolume: nil,
            ruleDescription: "Slash conversion",
            warnings: warnings
        )
    }

    /// Converts a Windows UNC (`\\server\Shared\...`) or drive (`Z:\...`) path back to macOS `/Volumes/...`.
    public static func convertWindowsToMac(
        _ rawInput: String,
        settings: ConversionSettings,
        mountedVolumes: [MountedNetworkVolume] = []
    ) -> ConversionResult {
        convertWindowsToMac(rawInput, context: PreparedContext(settings: settings, mountedVolumes: mountedVolumes))
    }

    private static func convertWindowsToMac(
        _ rawInput: String,
        context: PreparedContext
    ) -> ConversionResult {
        let settings = context.settings
        let cleaned = stripSurroundingQuotes(rawInput.trimmingCharacters(in: .whitespacesAndNewlines))
        var warnings: [String] = []

        // UNC path: \\server\share\rest or \\share\rest
        if cleaned.hasPrefix("\\\\") {
            let normalizedClean = cleaned.replacingOccurrences(of: "/", with: "\\")
            let withoutLeading = String(normalizedClean.dropFirst(2))
            let parts = withoutLeading.split(separator: "\\", omittingEmptySubsequences: true).map(String.init)

            // Check custom UNC prefix mappings first (longest normalized prefix wins)
            for entry in context.uncMappings {
                let mapping = entry.mapping
                if normalizedClean.caseInsensitiveCompare(entry.prefix) == .orderedSame {
                    return ConversionResult(
                        input: rawInput,
                        output: "/Volumes/\(mapping.volumeName)",
                        direction: .windowsToMac,
                        detectedVolume: mapping.volumeName,
                        ruleDescription: "Matched mapping \"\(mapping.volumeName)\"",
                        smbURL: entry.smbURL
                    )
                }
                if let range = normalizedClean.range(of: entry.prefixWithSlash, options: [.caseInsensitive, .anchored]) {
                    let rest = String(normalizedClean[range.upperBound...])
                    let posixRest = rest.replacingOccurrences(of: "\\", with: "/")
                    return ConversionResult(
                        input: rawInput,
                        output: "/Volumes/\(mapping.volumeName)/\(posixRest)",
                        direction: .windowsToMac,
                        detectedVolume: mapping.volumeName,
                        ruleDescription: "Matched mapping \"\(mapping.volumeName)\"",
                        smbURL: entry.smbURL
                    )
                }
            }

            if parts.count >= 2 {
                let first = parts[0]
                let second = parts[1]

                // Match against currently mounted network volumes (handles share/mount name differences
                // and multi-segment subfolder shares, with longest prefix match winning)
                if settings.useMountedVolumeAutoDetect {
                    for entry in context.sortedMounts {
                        let mounted = entry.mounted
                        if normalizedClean.caseInsensitiveCompare(entry.prefix) == .orderedSame {
                            return ConversionResult(
                                input: rawInput,
                                output: "/Volumes/\(mounted.volumeName)",
                                direction: .windowsToMac,
                                detectedVolume: mounted.volumeName,
                                ruleDescription: "Auto-detected mount (\(mounted.serverHost)) → /Volumes/\(mounted.volumeName)",
                                smbURL: entry.smbURL
                            )
                        }
                        if let range = normalizedClean.range(of: entry.prefixWithSlash, options: [.caseInsensitive, .anchored]) {
                            let rest = String(normalizedClean[range.upperBound...])
                            let posixRest = rest.replacingOccurrences(of: "\\", with: "/")
                                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                            let output = posixRest.isEmpty
                                ? "/Volumes/\(mounted.volumeName)"
                                : "/Volumes/\(mounted.volumeName)/\(posixRest)"
                            return ConversionResult(
                                input: rawInput,
                                output: output,
                                direction: .windowsToMac,
                                detectedVolume: mounted.volumeName,
                                ruleDescription: "Auto-detected mount (\(mounted.serverHost)) → /Volumes/\(mounted.volumeName)",
                                smbURL: entry.smbURL
                            )
                        }
                    }
                }

                // Handle hostless UNC paths (e.g. \\Shared\Design\...) round-tripped when no server host was set
                if settings.useMountedVolumeAutoDetect {
                    let matchesKnownHost = context.knownHosts.contains(first.lowercased())

                    if !matchesKnownHost,
                       let mountedByVolume = context.mountsByVolume[first.lowercased()] {
                        let rest = Array(parts.dropFirst(1))
                        let output = (["", "Volumes", mountedByVolume.volumeName] + rest).joined(separator: "/")
                        let share = (mountedByVolume.shareName.isEmpty ? mountedByVolume.volumeName : mountedByVolume.shareName)
                            .replacingOccurrences(of: "\\", with: "/")
                            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        return ConversionResult(
                            input: rawInput,
                            output: output,
                            direction: .windowsToMac,
                            detectedVolume: mountedByVolume.volumeName,
                            ruleDescription: "Hostless UNC → /Volumes/\(mountedByVolume.volumeName)",
                            smbURL: makeSMBURL(host: mountedByVolume.serverHost, share: share)
                        )
                    }
                }

                // Standard Windows UNC: \\server\share\path
                let rest = Array(parts.dropFirst(2))
                let output = (["", "Volumes", second] + rest).joined(separator: "/")
                return ConversionResult(
                    input: rawInput,
                    output: output,
                    direction: .windowsToMac,
                    detectedVolume: second,
                    ruleDescription: "UNC \\\\\(first)\\\(second) → /Volumes/\(second)",
                    smbURL: makeSMBURL(host: first, share: second)
                )
            } else if parts.count == 1 {
                return ConversionResult(
                    input: rawInput,
                    output: "/Volumes/\(parts[0])",
                    direction: .windowsToMac,
                    detectedVolume: parts[0],
                    ruleDescription: "UNC share → /Volumes/\(parts[0])"
                )
            }
        }

        // Drive letter path: Z:\General\...
        if cleaned.count >= 2 {
            let chars = Array(cleaned)
            if chars[0].isLetter && chars[1] == ":" {
                let driveLetter = String(chars[0]).uppercased()
                let remainder = String(cleaned.dropFirst(2))
                    .replacingOccurrences(of: "\\", with: "/")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

                if let mapping = context.driveMappings[driveLetter] {
                    var rest = remainder
                    if mapping.includeVolumeInDrivePath {
                        let volPrefix = mapping.volumeName + "/"
                        if let range = rest.range(of: volPrefix, options: [.caseInsensitive, .anchored]) {
                            rest = String(rest[range.upperBound...])
                        } else if rest.caseInsensitiveCompare(mapping.volumeName) == .orderedSame {
                            rest = ""
                        }
                    }
                    let output = rest.isEmpty
                        ? "/Volumes/\(mapping.volumeName)"
                        : "/Volumes/\(mapping.volumeName)/\(rest)"
                    return ConversionResult(
                        input: rawInput,
                        output: output,
                        direction: .windowsToMac,
                        detectedVolume: mapping.volumeName,
                        ruleDescription: "Matched drive \(driveLetter): → \(mapping.volumeName)"
                    )
                }

                warnings.append("No volume mapping found for drive \(driveLetter): — add a mapping in Advanced → Volume Mappings to map it to /Volumes/<Name>.")
                let output = remainder.isEmpty ? "/Volumes" : "/Volumes/\(remainder)"
                return ConversionResult(
                    input: rawInput,
                    output: output,
                    direction: .windowsToMac,
                    detectedVolume: nil,
                    ruleDescription: "Unmapped drive \(driveLetter):",
                    warnings: warnings
                )
            }
        }

        let fallback = cleaned.replacingOccurrences(of: "\\", with: "/")
        return ConversionResult(
            input: rawInput,
            output: fallback,
            direction: .windowsToMac,
            ruleDescription: "Slash conversion",
            warnings: warnings
        )
    }

    // MARK: - Helpers

    public static func normalizeMacInput(_ raw: String) -> (path: String, smbHost: String?) {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        working = stripSurroundingQuotes(working)

        // Parse authority and path before decoding so escaped separators in
        // user information cannot change which server or share we use.
        let urlComponents = URLComponents(string: working)
            ?? URLComponents(string: working.replacingOccurrences(of: " ", with: "%20"))
        if let url = urlComponents,
           let scheme = url.scheme?.lowercased(),
           working.lowercased().hasPrefix(scheme + "://") {
            let host = url.host ?? ""
            if scheme == "file" && (host.isEmpty || host.lowercased() == "localhost") {
                return (collapseSlashes(url.path), nil)
            }
            if ["smb", "cifs", "afp", "file"].contains(scheme), !host.isEmpty,
               url.path.contains(where: { $0 != "/" }) {
                let path = url.path.drop(while: { $0 == "/" })
                return (collapseSlashes("/Volumes/" + path), host)
            }
        }

        // Unescape shell-escaped characters (e.g. `\ `, `\(`, `\)`, `\&`, `\'`)
        working = unescapeShellPath(working)
        working = collapseSlashes(working)

        return (working, nil)
    }

    private static func stripSurroundingQuotes(_ text: String) -> String {
        guard text.count >= 2 else { return text }
        if (text.hasPrefix("\"") && text.hasSuffix("\"")) ||
           (text.hasPrefix("'") && text.hasSuffix("'")) {
            return String(text.dropFirst().dropLast())
        }
        return text
    }

    private static func unescapeShellPath(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var iterator = text.makeIterator()
        while let ch = iterator.next() {
            if ch == "\\" {
                if let next = iterator.next() {
                    result.append(next)
                } else {
                    result.append(ch)
                }
            } else {
                result.append(ch)
            }
        }
        return result
    }

    private static func collapseSlashes(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var previousWasSlash = false
        for ch in text {
            if ch == "/" {
                if !previousWasSlash {
                    result.append(ch)
                }
                previousWasSlash = true
            } else {
                result.append(ch)
                previousWasSlash = false
            }
        }
        // Remove trailing slash unless path is just "/"
        if result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func extractVolumeComponents(from path: String) -> (volume: String, subpath: [String])? {
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count >= 2,
              components[0].caseInsensitiveCompare("Volumes") == .orderedSame else {
            return nil
        }
        let volume = components[1]
        let subpath = Array(components.dropFirst(2))
        return (volume, subpath)
    }

    private static func findMapping(forVolume volume: String, in mappings: [VolumeMapping]) -> VolumeMapping? {
        mappings.first {
            $0.volumeName.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(volume) == .orderedSame
        }
    }

    private static func applyMapping(_ mapping: VolumeMapping, volumeName: String, subpath: [String]) -> String {
        switch mapping.style {
        case .unc:
            let cleanedPrefix = normalizeUNCPrefix(mapping.uncPrefix)
            let prefix = cleanedPrefix.isEmpty ? "\\\\\(volumeName)" : cleanedPrefix
            return buildUNCPath(prefix: prefix, subpath: subpath)
        case .driveLetter:
            let letter = VolumeMapping.normalizedDriveLetter(mapping.driveLetter)
            if mapping.includeVolumeInDrivePath {
                return buildDrivePath(letter: letter, components: [volumeName] + subpath)
            }
            return buildDrivePath(letter: letter, components: subpath)
        }
    }

    private static func normalizeUNCPrefix(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "/", with: "\\")
        while cleaned.hasSuffix("\\") {
            cleaned.removeLast()
        }
        if cleaned.isEmpty { return "" }
        while cleaned.hasPrefix("\\") {
            cleaned.removeFirst()
        }
        return "\\\\\(cleaned)"
    }

    private static func buildUNCPath(prefix: String, subpath: [String]) -> String {
        let normalizedPrefix = normalizeUNCPrefix(prefix)
        if subpath.isEmpty {
            return normalizedPrefix
        }
        return normalizedPrefix + "\\" + subpath.joined(separator: "\\")
    }

    private static func buildDrivePath(letter: String, components: [String]) -> String {
        if components.isEmpty {
            return "\(letter):\\"
        }
        return "\(letter):\\" + components.joined(separator: "\\")
    }

    private static func applyQuotingIfNeeded(_ path: String, enabled: Bool) -> String {
        guard enabled, path.contains(" ") else { return path }
        return "\"\(path)\""
    }

    private static func makeSMBURL(fromUNCPrefix prefix: String) -> URL? {
        let stripped = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "\\/"))
        let parts = stripped.split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }
        return makeSMBURL(host: parts[0], share: parts[1])
    }

    private static func makeSMBURL(host: String, share: String) -> URL? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedShare = share.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, !trimmedShare.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "smb"
        components.host = trimmedHost
        components.path = "/\(trimmedShare)"
        return components.url
    }
}
