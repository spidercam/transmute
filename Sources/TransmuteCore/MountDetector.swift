import Foundation
#if os(macOS)
import Darwin
#endif

public enum MountDetector {
    /// Inspects currently mounted SMB/CIFS/AFP/NFS network volumes under `/Volumes/`.
    public static func detectMountedNetworkVolumes() -> [MountedNetworkVolume] {
        #if os(macOS)
        var stats: [Darwin.statfs] = []
        var count: Int32 = 0
        for _ in 0..<3 {
            let estimated = getfsstat(nil, 0, MNT_NOWAIT)
            guard estimated > 0 else { return [] }

            let capacity = max(Int(estimated) + 16, stats.count * 2)
            stats = Array<Darwin.statfs>(repeating: Darwin.statfs(), count: capacity)
            let bufferSize = Int32(MemoryLayout<Darwin.statfs>.stride * stats.count)
            count = getfsstat(&stats, bufferSize, MNT_NOWAIT)
            guard count > 0 else { return [] }
            if Int(count) < capacity {
                break
            }
        }

        var results: [MountedNetworkVolume] = []
        let networkTypes: Set<String> = ["smbfs", "afpfs", "nfs", "cifs", "webdav"]

        for i in 0..<Int(count) {
            let fs = stats[i]
            let fsType = cString(from: fs.f_fstypename).lowercased()
            guard networkTypes.contains(fsType) else { continue }

            let mountPoint = cString(from: fs.f_mntonname)
            guard mountPoint.hasPrefix("/Volumes/") else { continue }

            let volumeName = URL(fileURLWithPath: mountPoint).lastPathComponent
            let mountFrom = cString(from: fs.f_mntfromname)

            if let parsed = parseMountSource(mountFrom) {
                results.append(
                    MountedNetworkVolume(
                        volumeName: volumeName,
                        mountPoint: mountPoint,
                        serverHost: parsed.host,
                        shareName: parsed.share,
                        fileSystemType: fsType
                    )
                )
            }
        }

        return results.sorted { $0.volumeName.localizedCaseInsensitiveCompare($1.volumeName) == .orderedAscending }
        #else
        return []
        #endif
    }

    /// Parses a Darwin `f_mntfromname` string such as:
    /// - `//alice@fileserver.local/Shared`
    /// - `//fileserver/Shared`
    /// - `smb://user@fileserver/Shared`
    /// - `fileserver:/export/Shared` (NFS)
    public static func parseMountSource(_ rawSource: String) -> (host: String, share: String)? {
        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle //user@host/share or smb://user@host/share
        var working = trimmed
        var hadSchemeOrSlashes = false
        for scheme in ["smb://", "cifs://", "afp://", "http://", "https://"] {
            if working.lowercased().hasPrefix(scheme) {
                working = String(working.dropFirst(scheme.count))
                hadSchemeOrSlashes = true
                break
            }
        }
        if working.hasPrefix("//") {
            working = String(working.dropFirst(2))
            hadSchemeOrSlashes = true
        }

        // If it looks like NFS: host:/path/share or [fe80::1]:/path/share
        if !hadSchemeOrSlashes {
            let nfsSeparator: String.Index?
            if working.hasPrefix("["), let closeBracket = working.firstIndex(of: "]") {
                let afterBracket = working.index(after: closeBracket)
                nfsSeparator = (afterBracket < working.endIndex && working[afterBracket] == ":") ? afterBracket : nil
            } else if let colonIndex = working.firstIndex(of: ":"), !working[..<colonIndex].contains("/") {
                nfsSeparator = colonIndex
            } else {
                nfsSeparator = nil
            }

            if let colonIndex = nfsSeparator {
                let hostPart = String(working[..<colonIndex])
                let pathPart = String(working[working.index(after: colonIndex)...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let share = pathPart.split(separator: "/").last.map(String.init) ?? ""
                let decodedShare = share.removingPercentEncoding ?? share
                return (host: stripUserAndPort(from: hostPart), share: decodedShare)
            }
        }

        let parts = working.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else { return nil }

        let host = stripUserAndPort(from: String(first))
        guard !host.isEmpty else { return nil }

        let rawShare = parts.count > 1 ? String(parts[1]) : ""
        let decodedShare = (rawShare.removingPercentEncoding ?? rawShare)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return (host: host, share: decodedShare)
    }

    static func stripUserAndPort(from authority: String) -> String {
        var result = authority
        if let atIndex = result.lastIndex(of: "@") {
            result = String(result[result.index(after: atIndex)...])
        }
        // Strip port (handling bracketed IPv6 addresses like [::1]:445)
        if result.hasPrefix("[") {
            if let closeBracket = result.firstIndex(of: "]") {
                result = String(result[...closeBracket])
            }
        } else if let colonIndex = result.lastIndex(of: ":") {
            let possiblePort = result[result.index(after: colonIndex)...]
            if !possiblePort.isEmpty && possiblePort.allSatisfy(\.isNumber) {
                result = String(result[..<colonIndex])
            }
        }
        return result.removingPercentEncoding ?? result
    }

    private static func cString<T>(from tuple: T) -> String {
        withUnsafePointer(to: tuple) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { cPtr in
                String(cString: cPtr)
            }
        }
    }
}
