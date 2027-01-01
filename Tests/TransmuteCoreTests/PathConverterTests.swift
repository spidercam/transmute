import Testing
@testable import TransmuteCore

@Suite("PathConverter")
struct PathConverterTests {
    @Test("Network URLs keep authority, path and query separate")
    func networkURLComponents() {
        for input in [
            "smb://dept%2Falex@office/Team/Report%20Q1.pdf?x=1#page",
            "cifs://user@office:445/Team/Report%20Q1.pdf",
            "afp://office/Team/Report%20Q1.pdf",
            "file://office/Team/Report%20Q1.pdf",
        ] {
            #expect(PathConverter.convert(input, settings: ConversionSettings()).output
                == #"\\office\Team\Report Q1.pdf"#)
        }
    }

    let samplePath = "/Volumes/Shared/Design/Logos/Brand Logos - PRINT"

    @Test("Default UNC without server host")
    func defaultUNCWithoutServerHost() {
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "")
        let result = PathConverter.convert(samplePath, settings: settings)

        #expect(result.direction == .macToWindows)
        #expect(result.detectedVolume == "Shared")
        #expect(result.output == #"\\Shared\Design\Logos\Brand Logos - PRINT"#)
    }

    @Test("Default UNC with server host")
    func defaultUNCWithServerHost() {
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "fileserver")
        let result = PathConverter.convert(samplePath, settings: settings)

        #expect(result.output == #"\\fileserver\Shared\Design\Logos\Brand Logos - PRINT"#)
    }

    @Test("Default drive letter without volume name")
    func defaultDriveLetterWithoutVolumeName() {
        let settings = ConversionSettings(
            defaultStyle: .driveLetter,
            defaultDriveLetter: "S",
            defaultIncludeVolumeInDrivePath: false
        )
        let result = PathConverter.convert(samplePath, settings: settings)

        #expect(result.output == #"S:\Design\Logos\Brand Logos - PRINT"#)
    }

    @Test("Default drive letter with volume name")
    func defaultDriveLetterWithVolumeName() {
        let settings = ConversionSettings(
            defaultStyle: .driveLetter,
            defaultDriveLetter: "Z",
            defaultIncludeVolumeInDrivePath: true
        )
        let result = PathConverter.convert(samplePath, settings: settings)

        #expect(result.output == #"Z:\Shared\Design\Logos\Brand Logos - PRINT"#)
    }

    @Test("Custom volume mapping overrides default")
    func customVolumeMappingOverridesDefault() {
        let mapping = VolumeMapping(
            volumeName: "shared",
            style: .unc,
            uncPrefix: #"\\192.168.1.50\Shared"#
        )
        let settings = ConversionSettings(
            defaultStyle: .driveLetter,
            defaultDriveLetter: "Z",
            mappings: [mapping]
        )
        let result = PathConverter.convert(samplePath, settings: settings)

        #expect(result.output == #"\\192.168.1.50\Shared\Design\Logos\Brand Logos - PRINT"#)
    }

    @Test("Auto-detected mounted SMB volume")
    func autoDetectedMountedSMBVolume() {
        let mounted = [
            MountedNetworkVolume(
                volumeName: "Shared",
                mountPoint: "/Volumes/Shared",
                serverHost: "nas.office.local",
                shareName: "Shared",
                fileSystemType: "smbfs"
            )
        ]
        let settings = ConversionSettings(
            defaultStyle: .unc,
            defaultServerHost: "",
            useMountedVolumeAutoDetect: true
        )
        let result = PathConverter.convert(samplePath, settings: settings, mountedVolumes: mounted)

        #expect(result.output == #"\\nas.office.local\Shared\Design\Logos\Brand Logos - PRINT"#)
    }

    @Test("Shell-escaped and quoted inputs")
    func shellEscapedAndQuotedInput() {
        let escaped = #"/Volumes/Shared/Design/Logos/Brand\ Logos\ -\ PRINT"#
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "srv01")
        let result = PathConverter.convert(escaped, settings: settings)

        #expect(result.output == #"\\srv01\Shared\Design\Logos\Brand Logos - PRINT"#)

        let quoted = "'/Volumes/Shared/Design/Brand Logos - PRINT/'"
        let quotedResult = PathConverter.convert(quoted, settings: settings)
        #expect(quotedResult.output == #"\\srv01\Shared\Design\Brand Logos - PRINT"#)
    }

    @Test("SMB and file URLs")
    func smbAndFileURLs() {
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "")

        let smb = "smb://alice@fileserver.local/Shared/Design/Brand%20Logos%20-%20PRINT"
        let smbResult = PathConverter.convert(smb, settings: settings)
        #expect(smbResult.output == #"\\fileserver.local\Shared\Design\Brand Logos - PRINT"#)

        let fileURL = "file:///Volumes/Shared/Design/Brand%20Logos%20-%20PRINT"
        let fileResult = PathConverter.convert(fileURL, settings: settings)
        #expect(fileResult.output == #"\\Shared\Design\Brand Logos - PRINT"#)
    }

    @Test("Quote output when containing spaces")
    func quoteIfContainsSpaces() {
        let settings = ConversionSettings(
            defaultStyle: .unc,
            defaultServerHost: "srv",
            quoteIfContainsSpaces: true
        )
        let result = PathConverter.convert(samplePath, settings: settings)
        #expect(result.output == #""\\srv\Shared\Design\Logos\Brand Logos - PRINT""#)

        let noSpaceResult = PathConverter.convert("/Volumes/Shared/Design/Logos", settings: settings)
        #expect(noSpaceResult.output == #"\\srv\Shared\Design\Logos"#)
    }

    @Test("Windows to macOS reverse conversion")
    func windowsToMacReverseConversion() {
        let mapping = VolumeMapping(
            volumeName: "Shared",
            style: .driveLetter,
            driveLetter: "S",
            includeVolumeInDrivePath: false
        )
        let settings = ConversionSettings(mappings: [mapping])

        let uncInput = #"\\fileserver\Shared\Design\Logos\Brand Logos - PRINT"#
        let uncResult = PathConverter.convert(uncInput, settings: settings)
        #expect(uncResult.direction == .windowsToMac)
        #expect(uncResult.output == samplePath)

        let driveInput = #"S:\Design\Logos\Brand Logos - PRINT"#
        let driveResult = PathConverter.convert(driveInput, settings: settings)
        #expect(driveResult.direction == .windowsToMac)
        #expect(driveResult.output == samplePath)
    }

    @Test("Mixed-slash Windows UNC path")
    func mixedSlashWindowsUNCPath() {
        let settings = ConversionSettings()
        let mixed = #"\\fileserver/Shared/Design/Brand Logos - PRINT"#
        let result = PathConverter.convert(mixed, settings: settings)

        #expect(result.direction == .windowsToMac)
        #expect(result.detectedVolume == "Shared")
        #expect(result.output == "/Volumes/Shared/Design/Brand Logos - PRINT")
        #expect(result.smbURL?.absoluteString == "smb://fileserver/Shared")
    }

    @Test("Windows UNC reverse lookup via mounted volume with different mount name")
    func windowsUNCReverseLookupViaMountedVolume() {
        let mounted = [
            MountedNetworkVolume(
                volumeName: "Shared-1",
                mountPoint: "/Volumes/Shared-1",
                serverHost: "fileserver",
                shareName: "Shared",
                fileSystemType: "smbfs"
            )
        ]
        let settings = ConversionSettings(useMountedVolumeAutoDetect: true)
        let result = PathConverter.convert(
            #"\\fileserver\Shared\Design\Logos"#,
            settings: settings,
            mountedVolumes: mounted
        )

        #expect(result.output == "/Volumes/Shared-1/Design/Logos")
        #expect(result.detectedVolume == "Shared-1")
        #expect(result.smbURL?.absoluteString == "smb://fileserver/Shared")
    }

    @Test("Same-name shares must match the requested server and mount point")
    func sameNameShares() {
        for type in ["smbfs", "nfs"] {
            let a = MountedNetworkVolume(volumeName: "Shared", mountPoint: "/Volumes/Shared",
                                         serverHost: "serverA", shareName: "Shared", fileSystemType: type)
            var b = a
            b.serverHost = "serverB"
            b.volumeName = "Shared-1"
            b.mountPoint = "/Volumes/Shared-1"
            let input = #"\\serverB\Shared\file"#
            let settings = ConversionSettings(useMountedVolumeAutoDetect: true)
            let fallback = PathConverter.convert(input, settings: settings, mountedVolumes: [a])
            #expect(PathConverter.needsServerMount(fallback, mountedVolumes: [a]))
            #expect(PathConverter.needsServerMount(fallback, mountedVolumes: [a, b]))
            let matched = PathConverter.convert(input, settings: settings, mountedVolumes: [a, b])
            #expect(matched.output == "/Volumes/Shared-1/file")
            #expect(!PathConverter.needsServerMount(matched, mountedVolumes: [a, b]))
            b.shareName = "Other"
            #expect(PathConverter.needsServerMount(matched, mountedVolumes: [a, b]))
        }
    }

    @Test("Hostless UNC round-trip uses mounted volume name")
    func hostlessUNCRoundTrip() {
        let mounted = [
            MountedNetworkVolume(
                volumeName: "Shared",
                mountPoint: "/Volumes/Shared",
                serverHost: "nas.local",
                shareName: "Shared",
                fileSystemType: "smbfs"
            )
        ]
        let settings = ConversionSettings(defaultServerHost: "", useMountedVolumeAutoDetect: true)
        let result = PathConverter.convert(
            #"\\Shared\Design\Logos"#,
            settings: settings,
            mountedVolumes: mounted
        )

        #expect(result.output == "/Volumes/Shared/Design/Logos")
        #expect(result.detectedVolume == "Shared")
        #expect(result.smbURL?.absoluteString == "smb://nas.local/Shared")
    }

    @Test("Multi-line batch conversion")
    func multiLineBatchConversion() {
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "srv01")
        let batch = """
        /Volumes/Shared/Design/A
        /Volumes/Shared/Design/B
        """
        let result = PathConverter.convert(batch, settings: settings)

        #expect(result.direction == .macToWindows)
        #expect(result.detectedVolume == "Shared")
        #expect(result.output == "\\\\srv01\\Shared\\Design\\A\n\\\\srv01\\Shared\\Design\\B")
        #expect(result.ruleDescription == "Converted 2 paths")
    }

    @Test("Mount source parser")
    func mountSourceParser() {
        let smb = MountDetector.parseMountSource("//alice@fileserver.local/Shared")
        #expect(smb?.host == "fileserver.local")
        #expect(smb?.share == "Shared")

        let encoded = MountDetector.parseMountSource("//user@10.0.0.5:445/Shared%20Files")
        #expect(encoded?.host == "10.0.0.5")
        #expect(encoded?.share == "Shared Files")

        let nfs = MountDetector.parseMountSource("nas01:/volume1/Shared")
        #expect(nfs?.host == "nas01")
        #expect(nfs?.share == "Shared")

        let ipv6 = MountDetector.parseMountSource("smb://user@[fe80::1]:445/Shared")
        #expect(ipv6?.host == "[fe80::1]")
        #expect(ipv6?.share == "Shared")

        let ipv6Nfs = MountDetector.parseMountSource("[fe80::1]:/export/Shared")
        #expect(ipv6Nfs?.host == "[fe80::1]")
        #expect(ipv6Nfs?.share == "Shared")

        #expect(MountDetector.parseMountSource("   ") == nil)
    }

    @Test("SMB URL strips port from host")
    func smbURLStripsPort() {
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "")
        let smb = "smb://alice@fileserver.local:445/Shared/Design/Brand%20Logos.pdf"
        let result = PathConverter.convert(smb, settings: settings)

        #expect(result.output == #"\\fileserver.local\Shared\Design\Brand Logos.pdf"#)
        #expect(result.detectedVolume == "Shared")
    }

    @Test("Custom UNC reverse mapping uses longest matching prefix")
    func customUNCReverseMappingLongestPrefixWins() {
        let generalMapping = VolumeMapping(
            volumeName: "ShareRoot",
            style: .unc,
            uncPrefix: #"\\nas\shared"#
        )
        let nestedMapping = VolumeMapping(
            volumeName: "Design",
            style: .unc,
            uncPrefix: #"\\nas\shared\Design"#
        )
        let settings = ConversionSettings(mappings: [generalMapping, nestedMapping])

        let nestedResult = PathConverter.convert(#"\\NAS\SHARED\DESIGN\Logos\File.ai"#, settings: settings)
        #expect(nestedResult.direction == .windowsToMac)
        #expect(nestedResult.detectedVolume == "Design")
        #expect(nestedResult.output == "/Volumes/Design/Logos/File.ai")
        #expect(nestedResult.smbURL?.absoluteString == "smb://nas/shared")

        let exactResult = PathConverter.convert(#"\\nas\shared\Design"#, settings: settings)
        #expect(exactResult.output == "/Volumes/Design")
    }

    @Test("Unmapped drive letter produces warning")
    func unmappedDriveLetterProducesWarning() {
        let settings = ConversionSettings(mappings: [])
        let result = PathConverter.convert(#"Q:\Projects\Logo.ai"#, settings: settings)

        #expect(result.direction == .windowsToMac)
        #expect(result.detectedVolume == nil)
        #expect(result.output == "/Volumes/Projects/Logo.ai")
        #expect(result.warnings.count == 1)
        #expect(result.warnings[0].contains("Q:"))
    }

    @Test("Non-Volumes macOS path falls back to slash conversion with warning")
    func nonVolumesFallbackWithWarning() {
        let settings = ConversionSettings()
        let result = PathConverter.convert("/Users/alice/Desktop/Logo.ai", settings: settings)

        #expect(result.direction == .macToWindows)
        #expect(result.detectedVolume == nil)
        #expect(result.output == #"Users\alice\Desktop\Logo.ai"#)
        #expect(result.warnings.count == 1)
    }

    @Test("Empty and whitespace-only input returns empty output")
    func emptyInputReturnsEmptyOutput() {
        let settings = ConversionSettings()
        let result = PathConverter.convert("   \n\t  ", settings: settings)

        #expect(result.output.isEmpty)
        #expect(result.warnings.isEmpty)
    }

    @Test("Hostless UNC respects disabled mounted volume auto-detect")
    func hostlessUNCRespectsAutoDetectDisabled() {
        let mounted = [
            MountedNetworkVolume(
                volumeName: "Shared",
                mountPoint: "/Volumes/Shared",
                serverHost: "nas.local",
                shareName: "Shared",
                fileSystemType: "smbfs"
            )
        ]
        let settings = ConversionSettings(defaultServerHost: "", useMountedVolumeAutoDetect: false)
        let result = PathConverter.convert(
            #"\\Shared\Design\Logos"#,
            settings: settings,
            mountedVolumes: mounted
        )

        #expect(result.output == "/Volumes/Design/Logos")
        #expect(result.detectedVolume == "Design")
        #expect(result.smbURL?.absoluteString == "smb://Shared/Design")
    }

    @Test("Custom UNC reverse mapping sorts by normalized prefix length")
    func customUNCReverseMappingSortsByNormalizedPrefixLength() {
        let paddedGeneralMapping = VolumeMapping(
            volumeName: "ShareRoot",
            style: .unc,
            uncPrefix: "   \\\\nas\\shared\\\\\\   "
        )
        let nestedMapping = VolumeMapping(
            volumeName: "Design",
            style: .unc,
            uncPrefix: #"\\nas\shared\Design"#
        )
        let settings = ConversionSettings(mappings: [paddedGeneralMapping, nestedMapping])

        let result = PathConverter.convert(#"\\nas\shared\Design\Logos\File.ai"#, settings: settings)
        #expect(result.direction == .windowsToMac)
        #expect(result.detectedVolume == "Design")
        #expect(result.output == "/Volumes/Design/Logos/File.ai")
    }

    @Test("SMB and file URLs with unencoded spaces")
    func smbAndFileURLsWithUnencodedSpaces() {
        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "")

        let smb = "smb://alice@fileserver.local/Shared/Design/Brand Logos - PRINT"
        let smbResult = PathConverter.convert(smb, settings: settings)
        #expect(smbResult.output == #"\\fileserver.local\Shared\Design\Brand Logos - PRINT"#)
        #expect(smbResult.detectedVolume == "Shared")

        let fileURL = "file:///Volumes/Shared/Design/Brand Logos - PRINT"
        let fileResult = PathConverter.convert(fileURL, settings: settings)
        #expect(fileResult.output == #"\\Shared\Design\Brand Logos - PRINT"#)
        #expect(fileResult.detectedVolume == "Shared")
    }

    @Test("Mounted subfolder SMB share normalizes UNC prefix and reverse-matches")
    func mountedSubfolderSMBShare() {
        let rootMount = MountedNetworkVolume(
            volumeName: "Shared",
            mountPoint: "/Volumes/Shared",
            serverHost: "nas",
            shareName: "Shared",
            fileSystemType: "smbfs"
        )
        let subfolderMount = MountedNetworkVolume(
            volumeName: "Subfolder",
            mountPoint: "/Volumes/Subfolder",
            serverHost: "nas",
            shareName: "Shared/Subfolder",
            fileSystemType: "smbfs"
        )

        #expect(subfolderMount.uncPrefix == #"\\nas\Shared\Subfolder"#)

        let settings = ConversionSettings(defaultStyle: .unc, defaultServerHost: "", useMountedVolumeAutoDetect: true)

        let forward = PathConverter.convert(
            "/Volumes/Subfolder/file.txt",
            settings: settings,
            mountedVolumes: [rootMount, subfolderMount]
        )
        #expect(forward.output == #"\\nas\Shared\Subfolder\file.txt"#)

        let reverse = PathConverter.convert(
            #"\\nas\Shared\Subfolder\file.txt"#,
            settings: settings,
            mountedVolumes: [rootMount, subfolderMount]
        )
        #expect(reverse.direction == .windowsToMac)
        #expect(reverse.detectedVolume == "Subfolder")
        #expect(reverse.output == "/Volumes/Subfolder/file.txt")
        #expect(reverse.smbURL?.absoluteString == "smb://nas/Shared/Subfolder")

        let reverseExact = PathConverter.convert(
            #"\\nas\Shared\Subfolder"#,
            settings: settings,
            mountedVolumes: [rootMount, subfolderMount]
        )
        #expect(reverseExact.detectedVolume == "Subfolder")
        #expect(reverseExact.output == "/Volumes/Subfolder")
    }
}
