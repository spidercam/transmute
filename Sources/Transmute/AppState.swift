import AppKit
import Combine
import Foundation
import TransmuteCore
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    static let exampleMacPath = "/Volumes/Shared/Design/Logos/Brand Logos - PRINT"

    // Keep the original preference keys and migrate from the legacy bundle ID so existing mappings and history survive.
    private static let legacyBundleID = "com.local.PathBridge"
    private let settingsKey = "PathBridge.ConversionSettings.v1"
    private let historyKey = "PathBridge.History.v1"
    private let maxHistoryCount = 30

    @Published var inputPath = "" {
        didSet {
            copiedToast = nil
            recompute()
        }
    }

    var copyTitle: String {
        guard !result.output.isEmpty else { return "Copy Path" }
        return result.direction == .macToWindows ? "Copy Windows" : "Copy macOS"
    }

    var singleMacOutputPath: String? {
        guard result.direction == .windowsToMac,
              !result.output.isEmpty,
              !result.output.contains("\n") else {
            return nil
        }
        return result.output
    }

    var canRevealOrMount: Bool {
        singleMacOutputPath != nil
    }

    @Published private(set) var shouldOfferServerMount = false

    var revealActionTitle: String {
        shouldOfferServerMount ? "Connect Server" : "Reveal in Finder"
    }

    var revealActionIcon: String {
        shouldOfferServerMount ? "externaldrive.connected.to.line.below" : "folder"
    }

    @Published var settings: ConversionSettings {
        didSet {
            saveSettings()
            recompute()
            refreshClipboardPreview(force: true)
        }
    }

    @Published var mountedVolumes: [MountedNetworkVolume] = []
    @Published var result: ConversionResult = ConversionResult(input: "", output: "", direction: .macToWindows)
    @Published var history: [HistoryItem] = []
    @Published var copiedToast: String?
    @Published var clipboardPreview: ConversionResult?

    private var toastResetTask: Task<Void, Never>?
    private var mountCheckTask: Task<Void, Never>?
    private var lastPasteboardChangeCount: Int = -1
    private var observers: [NSObjectProtocol] = []

    init() {
        Self.migrateLegacyDefaultsIfNeeded(settingsKey: settingsKey, historyKey: historyKey)
        self.settings = Self.loadSettings(key: settingsKey)
        self.history = Self.loadHistory(key: historyKey)
        refreshMountedVolumes()
        recompute()
        refreshClipboardPreview(force: true)
        startObservingSystemEvents()
    }

    deinit {
        toastResetTask?.cancel()
        mountCheckTask?.cancel()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func recompute() {
        result = PathConverter.convert(inputPath, settings: settings, mountedVolumes: mountedVolumes)
        updateServerMountAvailability()
    }

    private func updateServerMountAvailability() {
        mountCheckTask?.cancel()
        mountCheckTask = nil
        shouldOfferServerMount = false

        guard let path = singleMacOutputPath, result.smbURL != nil else {
            return
        }

        let detectedVolume = result.detectedVolume
        if let volume = detectedVolume,
           mountedVolumes.contains(where: { $0.volumeName.caseInsensitiveCompare(volume) == .orderedSame }) {
            return
        }

        mountCheckTask = Task { [weak self] in
            let needsMount = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                if let volume = detectedVolume {
                    if fm.fileExists(atPath: "/Volumes/\(volume)") {
                        return false
                    }
                }
                return !fm.fileExists(atPath: path)
            }.value

            guard !Task.isCancelled, let self, self.singleMacOutputPath == path else { return }
            self.shouldOfferServerMount = needsMount
        }
    }

    func refreshMountedVolumes() {
        mountedVolumes = MountDetector.detectMountedNetworkVolumes()
        recompute()
        refreshClipboardPreview(force: true)
    }

    func refreshClipboardPreview(force: Bool = false) {
        let currentCount = NSPasteboard.general.changeCount
        guard force || currentCount != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = currentCount
        clipboardPreview = previewClipboardConversion()
    }

    func pasteFromClipboard() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else {
            showToast("Clipboard has no text")
            return
        }
        inputPath = str
        if settings.autoCopyOnDrop, !result.output.isEmpty {
            copyOutput(recordHistory: true)
        }
    }

    func copyOutput(recordHistory: Bool = true) {
        let out = result.output
        guard !out.isEmpty else { return }
        copyToPasteboard(out)
        if recordHistory {
            addToHistory(input: result.input, output: out, direction: result.direction)
        }
        showToast("Copied to clipboard")
    }

    func copyText(_ text: String, label: String = "Copied") {
        guard !text.isEmpty else { return }
        copyToPasteboard(text)
        showToast(label)
    }

    @discardableResult
    func convertClipboardAndCopy() -> ConversionResult? {
        guard let clip = NSPasteboard.general.string(forType: .string),
              !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast("Clipboard is empty")
            return nil
        }
        inputPath = clip
        let converted = result
        guard !converted.output.isEmpty else { return nil }
        copyToPasteboard(converted.output)
        addToHistory(input: converted.input, output: converted.output, direction: converted.direction)
        showToast("Converted & copied!")
        return converted
    }

    func previewClipboardConversion() -> ConversionResult? {
        guard let clip = NSPasteboard.general.string(forType: .string),
              !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let preview = PathConverter.convert(clip, settings: settings, mountedVolumes: mountedVolumes)
        return preview.output.isEmpty ? nil : preview
    }

    func handleDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        inputPath = urls.map(\.path).joined(separator: "\n")
        if settings.autoCopyOnDrop, !result.output.isEmpty {
            copyOutput(recordHistory: true)
        }
    }

    func convertServiceInput(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let converted = PathConverter.convert(trimmed, settings: settings, mountedVolumes: mountedVolumes)
        guard !converted.output.isEmpty else { return nil }
        inputPath = trimmed
        copyToPasteboard(converted.output)
        addToHistory(input: converted.input, output: converted.output, direction: converted.direction)
        showToast("Converted & copied!")
        return converted.output
    }

    func revealInFinderOrMount() {
        guard let path = singleMacOutputPath else { return }
        let smbURL = result.smbURL
        let offerMount = shouldOfferServerMount

        Task { [weak self] in
            enum RevealTarget {
                case exact(URL)
                case mount(URL)
                case parent(URL)
                case missing
            }

            let target: RevealTarget = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                let url = URL(fileURLWithPath: path)
                if fm.fileExists(atPath: path) {
                    return .exact(url)
                }
                if offerMount, let smbURL {
                    return .mount(smbURL)
                }
                let parent = url.deletingLastPathComponent()
                if parent.path != "/", fm.fileExists(atPath: parent.path) {
                    return .parent(parent)
                }
                return .missing
            }.value

            guard let self else { return }
            switch target {
            case .exact(let url):
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .mount(let smbURL):
                NSWorkspace.shared.open(smbURL)
                self.showToast("Connecting to server…")
            case .parent(let parent):
                NSWorkspace.shared.activateFileViewerSelecting([parent])
                self.showToast("Revealed parent folder")
            case .missing:
                self.showToast("Path not found on this Mac")
            }
        }
    }

    func choosePathFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Select"
        panel.message = "Choose one or more files or folders (e.g. inside /Volumes) to convert"
        if FileManager.default.fileExists(atPath: "/Volumes") {
            panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        }
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            handleDroppedURLs(panel.urls)
        }
    }

    func loadExample() {
        inputPath = Self.exampleMacPath
    }

    func clearInput() {
        inputPath = ""
    }

    // MARK: - Mappings

    func hasMapping(for volumeName: String) -> Bool {
        settings.mappings.contains {
            $0.volumeName.caseInsensitiveCompare(volumeName) == .orderedSame
        }
    }

    func upsertMapping(_ mapping: VolumeMapping) {
        if let idx = settings.mappings.firstIndex(where: { $0.id == mapping.id }) {
            settings.mappings[idx] = mapping
            settings.mappings.removeAll {
                $0.id != mapping.id &&
                $0.volumeName.caseInsensitiveCompare(mapping.volumeName) == .orderedSame
            }
        } else if let idx = settings.mappings.firstIndex(where: {
            $0.volumeName.caseInsensitiveCompare(mapping.volumeName) == .orderedSame
        }) {
            var updated = mapping
            updated.id = settings.mappings[idx].id
            settings.mappings[idx] = updated
        } else {
            settings.mappings.append(mapping)
        }
    }

    func deleteMapping(id: UUID) {
        settings.mappings.removeAll { $0.id == id }
    }

    // MARK: - History

    func addToHistory(input: String, output: String, direction: ConversionDirection) {
        let trimmedIn = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIn.isEmpty, !output.isEmpty else { return }
        // Deduplicate identical consecutive or existing entries
        history.removeAll { $0.input == trimmedIn && $0.output == output }
        history.insert(HistoryItem(input: trimmedIn, output: output, direction: direction), at: 0)
        if history.count > maxHistoryCount {
            history = Array(history.prefix(maxHistoryCount))
        }
        saveHistory()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    // MARK: - System Observation

    private func startObservingSystemEvents() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let mountObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshMountedVolumes()
            }
        }
        let unmountObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshMountedVolumes()
            }
        }
        let activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshClipboardPreview()
            }
        }
        observers = [mountObserver, unmountObserver, activeObserver]
    }

    // MARK: - Helpers

    private func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastPasteboardChangeCount = pb.changeCount
        clipboardPreview = PathConverter.convert(text, settings: settings, mountedVolumes: mountedVolumes)
    }

    private func showToast(_ message: String) {
        copiedToast = message
        toastResetTask?.cancel()
        toastResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled {
                copiedToast = nil
            }
        }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    private static func migrateLegacyDefaultsIfNeeded(settingsKey: String, historyKey: String) {
        guard Bundle.main.bundleIdentifier != legacyBundleID,
              let legacyDefaults = UserDefaults(suiteName: legacyBundleID) else {
            return
        }
        let standard = UserDefaults.standard
        if standard.data(forKey: settingsKey) == nil,
           let legacySettings = legacyDefaults.data(forKey: settingsKey) {
            standard.set(legacySettings, forKey: settingsKey)
        }
        if standard.data(forKey: historyKey) == nil,
           let legacyHistory = legacyDefaults.data(forKey: historyKey) {
            standard.set(legacyHistory, forKey: historyKey)
        }
    }

    private static func loadSettings(key: String) -> ConversionSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(ConversionSettings.self, from: data) else {
            return ConversionSettings()
        }
        return decoded
    }

    private static func loadHistory(key: String) -> [HistoryItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([HistoryItem].self, from: data) else {
            return []
        }
        return decoded
    }
}
