import AppKit
import Combine
import Foundation
import TransmuteCore
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    static let exampleMacPath = "/Volumes/Shared/Design/Logos/Brand Logos - PRINT"

    // Keep the original preference keys and migrate from the legacy bundle ID so existing mappings and history survive.
    private let settingsKey = "PathBridge.ConversionSettings.v1"
    private let historyKey = "PathBridge.History.v1"
    private let maxHistoryCount = HistoryList.defaultMaxCount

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

    var shouldOfferServerMount: Bool {
        singleMacOutputPath != nil && PathConverter.needsServerMount(result, mountedVolumes: mountedVolumes)
    }

    var revealActionTitle: String {
        shouldOfferServerMount ? "Connect Server" : "Reveal in Finder"
    }

    var revealActionIcon: String {
        shouldOfferServerMount ? "externaldrive.connected.to.line.below" : "folder"
    }

    @Published var settings: ConversionSettings {
        didSet {
            guard settings != oldValue else { return }
            let onlyServerHostChanged = {
                var copy = oldValue
                copy.defaultServerHost = settings.defaultServerHost
                return copy == settings
            }()
            settingsUpdateTask?.cancel()
            if onlyServerHostChanged {
                settingsUpdateTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    guard !Task.isCancelled, let self else { return }
                    self.saveSettings()
                    self.recompute()
                    self.refreshClipboardPreview(force: true)
                }
            } else {
                saveSettings()
                recompute()
                refreshClipboardPreview(force: true)
            }
        }
    }

    @Published var mountedVolumes: [MountedNetworkVolume] = []
    @Published var result: ConversionResult = ConversionResult(input: "", output: "", direction: .macToWindows)
    @Published var history: [HistoryItem] = []
    @Published var copiedToast: String?
    @Published var clipboardPreview: ConversionResult?

    private var toastResetTask: Task<Void, Never>?
    private var mountRefreshTask: Task<Void, Never>?
    private var settingsUpdateTask: Task<Void, Never>?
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
        mountRefreshTask?.cancel()
        settingsUpdateTask?.cancel()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func recompute() {
        result = PathConverter.convert(inputPath, settings: settings, mountedVolumes: mountedVolumes)
    }

    func refreshMountedVolumes() {
        mountRefreshTask?.cancel()
        mountRefreshTask = Task { [weak self] in
            let volumes = await Task.detached(priority: .utility) {
                MountDetector.detectMountedNetworkVolumes()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.mountedVolumes = volumes
            self.recompute()
            self.refreshClipboardPreview(force: true)
        }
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
        guard let outcome = ServiceInputConverter.convert(
            raw,
            settings: settings,
            mountedVolumes: mountedVolumes,
            history: history,
            maxHistoryCount: maxHistoryCount
        ) else {
            return nil
        }
        inputPath = outcome.trimmedInput
        copyToPasteboard(outcome.conversion.output)
        if outcome.updatedHistory != history {
            history = outcome.updatedHistory
            saveHistory()
        }
        showToast("Converted & copied!")
        return outcome.conversion.output
    }

    var clipboardMacPath: String? {
        guard let preview = clipboardPreview, !preview.output.isEmpty else { return nil }
        if preview.direction == .windowsToMac {
            return preview.output.contains("\n") ? nil : preview.output
        }
        guard !preview.input.contains("\n") else { return nil }
        let normalized = PathConverter.normalizeMacInput(preview.input).path
        return normalized.hasPrefix("/") ? normalized : nil
    }

    var canRevealClipboardPath: Bool {
        clipboardMacPath != nil
    }

    var clipboardRevealTitle: String {
        if let preview = clipboardPreview,
           preview.direction == .windowsToMac,
           PathConverter.needsServerMount(preview, mountedVolumes: mountedVolumes) {
            return "Connect Server"
        }
        return "Reveal in Finder"
    }

    func revealClipboardInFinderOrMount() {
        guard let preview = clipboardPreview, let path = clipboardMacPath else { return }
        revealPathInFinderOrMount(path: path, conversion: preview.direction == .windowsToMac ? preview : nil)
    }

    func revealInFinderOrMount() {
        guard let path = singleMacOutputPath else { return }
        revealPathInFinderOrMount(path: path, conversion: result)
    }

    private func revealPathInFinderOrMount(path: String, conversion: ConversionResult?) {
        Task { [weak self] in
            enum RevealTarget {
                case exact(URL)
                case mount(URL)
                case parent(URL)
                case missing
            }

            let target: RevealTarget = await Task.detached(priority: .userInitiated) {
                // Recheck before probing either the file or its parent on a possibly replaced mount.
                if let conversion,
                   let smbURL = conversion.smbURL,
                   PathConverter.needsServerMount(conversion, mountedVolumes: MountDetector.detectMountedNetworkVolumes()) {
                    return .mount(smbURL)
                }
                let fm = FileManager.default
                let url = URL(fileURLWithPath: path)
                if fm.fileExists(atPath: path) {
                    return .exact(url)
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
        settings.hasMapping(for: volumeName)
    }

    func upsertMapping(_ mapping: VolumeMapping) {
        settings.upsertMapping(mapping)
    }

    func deleteMapping(id: UUID) {
        settings.deleteMapping(id: id)
    }

    // MARK: - History

    func addToHistory(input: String, output: String, direction: ConversionDirection) {
        let updated = HistoryList.record(
            input: input,
            output: output,
            direction: direction,
            in: history,
            maxCount: maxHistoryCount
        )
        guard updated != history else { return }
        history = updated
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
        LegacyDefaultsMigrator.migrateIfNeeded(
            currentBundleID: Bundle.main.bundleIdentifier,
            source: UserDefaults(suiteName: LegacyDefaultsMigrator.legacyBundleID),
            destination: UserDefaults.standard,
            keys: [settingsKey, historyKey]
        )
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
