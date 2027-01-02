import AppKit
import TransmuteCore
import SwiftUI
import UniformTypeIdentifiers

private enum Panel: String, Identifiable {
    case format, mappings, history
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var panel: Panel?
    @State private var editingMapping: VolumeMapping?
    @State private var suggestedMapping: VolumeMapping?
    @State private var isDropTargeted = false
    @State private var outputExpanded = false
    @FocusState private var editingPath: Bool

    private var pathField: some View {
        HStack(alignment: .top, spacing: 8) {
            ScrollView {
                TextField("Paste a macOS or Windows path", text: $appState.inputPath, axis: .vertical)
                    .accessibilityLabel("Path")
                    .focused($editingPath)
                    .textFieldStyle(.plain)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture { editingPath = true }
            }
            .frame(minHeight: 66, maxHeight: 160)

            if !appState.inputPath.isEmpty {
                Button {
                    appState.clearInput()
                    editingPath = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear path")
                .accessibilityLabel("Clear path")
            }
        }
        .padding(14)
        .frame(minHeight: 94)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(editingPath ? Color.accentColor : Color(nsColor: .separatorColor))
        }
    }

    private var outputPreview: some View {
        let lines = appState.result.output.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let isMultiLine = lines.count > 1
        let summary = isMultiLine
            ? "\(lines.count) paths · \(lines.first ?? "")"
            : appState.result.output

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    appState.copyOutput()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(summary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(appState.result.output)
                .accessibilityLabel("Converted path: \(summary)")

                if isMultiLine {
                    Button {
                        outputExpanded.toggle()
                    } label: {
                        Image(systemName: outputExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(outputExpanded ? "Collapse output preview" : "Expand all \(lines.count) paths")
                    .accessibilityLabel(outputExpanded ? "Collapse output preview" : "Expand all paths")
                }
            }

            if isMultiLine && outputExpanded {
                ScrollView {
                    Text(appState.result.output)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }

            if !appState.result.ruleDescription.isEmpty {
                Text(appState.result.ruleDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: isMultiLine) { multi in
            if !multi { outputExpanded = false }
        }
    }

    private func unmappedDriveLetter(from warning: String) -> String? {
        let prefix = "No volume mapping found for drive "
        guard warning.hasPrefix(prefix) else { return nil }
        let rest = warning.dropFirst(prefix.count)
        guard let first = rest.first, first.isLetter else { return nil }
        return String(first).uppercased()
    }

    var body: some View {
        VStack(spacing: 10) {
            pathField
            if !appState.result.output.isEmpty {
                outputPreview
            }
            ForEach(appState.result.warnings, id: \.self) { warning in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(warning, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let drive = unmappedDriveLetter(from: warning) {
                        Button("Save Mapping…") {
                            suggestedMapping = VolumeMapping(
                                volumeName: "",
                                style: .driveLetter,
                                driveLetter: drive,
                                includeVolumeInDrivePath: appState.settings.defaultIncludeVolumeInDrivePath
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else if let vol = appState.result.detectedVolume, !appState.hasMapping(for: vol) {
                        Button("Save Mapping…") {
                            suggestedMapping = VolumeMapping(
                                volumeName: vol,
                                style: appState.settings.defaultStyle,
                                uncPrefix: appState.settings.defaultServerHost.isEmpty
                                    ? "\\\\\(vol)"
                                    : "\\\\\(appState.settings.defaultServerHost)\\\(vol)",
                                driveLetter: appState.settings.defaultDriveLetter,
                                includeVolumeInDrivePath: appState.settings.defaultIncludeVolumeInDrivePath
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            HStack(spacing: 10) {
                advancedMenu
                Spacer()
                if let message = appState.copiedToast {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                if appState.canRevealOrMount {
                    Button {
                        appState.revealInFinderOrMount()
                    } label: {
                        Label(appState.revealActionTitle, systemImage: appState.revealActionIcon)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .help(appState.shouldOfferServerMount ? "Connect to network share in Finder (⌘O)" : "Reveal converted path in Finder (⌘O)")
                }
                Button {
                    appState.copyOutput()
                } label: {
                    Label(appState.copyTitle, systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(appState.result.output.isEmpty)
                .help(appState.result.output.isEmpty ? "Enter a path to convert" : appState.result.output)
            }
        }
        .padding(18)
        .frame(minWidth: 390, idealWidth: 834, minHeight: 196, idealHeight: 196)
        .onAppear { editingPath = true }
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .plainText], isTargeted: $isDropTargeted, perform: handleDrop)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $suggestedMapping, content: mappingEditor)
        .sheet(item: $panel) { selection in
            VStack(spacing: 0) {
                switch selection {
                case .format: formatView
                case .mappings: mappingsView
                case .history: historyView
                }
                Divider()
                HStack {
                    if let message = appState.copiedToast { Text(message).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Done") { panel = nil }.keyboardShortcut(.cancelAction)
                }
                .padding()
            }
            .frame(width: selection == .format ? 440 : 620, height: selection == .format ? 330 : 440)
            .sheet(item: $editingMapping, content: mappingEditor)
        }
    }

    private func mappingEditor(_ mapping: VolumeMapping) -> some View {
        let isNew = !appState.settings.mappings.contains(where: { $0.id == mapping.id })
        return MappingEditorSheet(mapping: mapping, isNew: isNew) { appState.upsertMapping($0) }
    }

    private var advancedMenu: some View {
        Menu {
            Button("Output Settings…") { panel = .format }
            Button("Volume Mappings…") { panel = .mappings }
            if let vol = appState.result.detectedVolume, !appState.hasMapping(for: vol) {
                Button("Save Mapping for “\(vol)”…") {
                    suggestedMapping = VolumeMapping(
                        volumeName: vol,
                        style: appState.settings.defaultStyle,
                        uncPrefix: appState.settings.defaultServerHost.isEmpty
                            ? "\\\\\(vol)"
                            : "\\\\\(appState.settings.defaultServerHost)\\\(vol)",
                        driveLetter: appState.settings.defaultDriveLetter,
                        includeVolumeInDrivePath: appState.settings.defaultIncludeVolumeInDrivePath
                    )
                }
            }
            Button("History…") { panel = .history }
            Divider()
            Button("Browse…") { appState.choosePathFromPanel() }
            Button("Paste & Convert") { appState.pasteFromClipboard() }
            Button("Try Example") { appState.loadExample() }
        } label: {
            Label("Advanced", systemImage: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var formatView: some View {
        Form {
            Section("Windows output") {
                Picker("Format", selection: $appState.settings.defaultStyle) {
                    Text("Network path (UNC)").tag(OutputStyle.unc)
                    Text("Mapped drive").tag(OutputStyle.driveLetter)
                }
                if appState.settings.defaultStyle == .unc {
                    TextField("Server host", text: $appState.settings.defaultServerHost, prompt: Text("Optional"))
                    Toggle("Auto-detect mounted servers", isOn: $appState.settings.useMountedVolumeAutoDetect)
                } else {
                    Picker("Drive", selection: $appState.settings.defaultDriveLetter) {
                        ForEach(65..<91, id: \.self) { code in
                            let letter = String(UnicodeScalar(code)!)
                            Text("\(letter):").tag(letter)
                        }
                    }
                    Toggle("Include volume name", isOn: $appState.settings.defaultIncludeVolumeInDrivePath)
                }
                Toggle("Quote paths containing spaces", isOn: $appState.settings.quoteIfContainsSpaces)
            }
            Section {
                Toggle("Copy automatically on drop, browse or Paste", isOn: $appState.settings.autoCopyOnDrop)
            }
            if !appState.result.ruleDescription.isEmpty {
                Text(appState.result.ruleDescription).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var mappingsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Custom Volume Mappings")
                                .font(.headline)
                            Text("Map specific macOS /Volumes/<Name> shares to a Windows UNC server path or drive letter.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            editingMapping = VolumeMapping(volumeName: "")
                        } label: {
                            Label("Add Mapping", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if appState.settings.mappings.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "externaldrive.badge.plus")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("No custom mappings yet")
                                .font(.callout.weight(.medium))
                            Text("Example: map volume \"Shared\" to \\\\fileserver\\Shared or Z:\\ so paths convert with one click.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(appState.settings.mappings) { mapping in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("/Volumes/\(mapping.volumeName)")
                                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                                        Text("→ \(mapping.previewTarget)")
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(mapping.style.shortName)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())

                                    Button("Edit") {
                                        editingMapping = mapping
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button(role: .destructive) {
                                        appState.deleteMapping(id: mapping.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .padding(10)
                                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                )

                // Mounted network volumes
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mounted Network Volumes")
                                .font(.headline)
                            Text("SMB/AFP/NFS shares currently mounted on this Mac under /Volumes.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            appState.refreshMountedVolumes()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if appState.mountedVolumes.isEmpty {
                        Text("No network volumes are currently mounted under /Volumes.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(appState.mountedVolumes) { vol in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(vol.mountPoint)
                                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                                        Text("\(vol.uncPrefix) (\(vol.fileSystemType))")
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Save Mapping") {
                                        editingMapping = VolumeMapping(
                                            volumeName: vol.volumeName,
                                            style: .unc,
                                            uncPrefix: vol.uncPrefix
                                        )
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .padding(10)
                                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                )
            }
            .padding(18)
        }
    }

    // MARK: - History View

    private var historyView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Recent Conversions")
                    .font(.headline)
                Spacer()
                if !appState.history.isEmpty {
                    Button("Clear History", role: .destructive) {
                        appState.clearHistory()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if appState.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No conversion history yet")
                        .font(.callout.weight(.medium))
                    Text("Paths you copy will appear here for quick reuse.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(appState.history) { item in
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.direction.label)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                        Text(item.timestamp, style: .relative)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(item.output)
                                        .font(.system(.callout, design: .monospaced))
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                    Text(item.input)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    appState.inputPath = item.input
                                    panel = nil
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Load into converter")

                                Button {
                                    appState.copyText(item.output, label: "Copied from history")
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(12)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    // MARK: - Helpers



    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        if !fileProviders.isEmpty {
            let group = DispatchGroup()
            let lock = NSLock()
            var collected: [(Int, URL)] = []

            for (index, provider) in fileProviders.enumerated() {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let directURL = item as? URL {
                        url = directURL
                    } else {
                        url = nil
                    }
                    if let url {
                        lock.lock()
                        collected.append((index, url))
                        lock.unlock()
                    }
                }
            }

            group.notify(queue: .main) {
                let ordered = collected.sorted { $0.0 < $1.0 }.map(\.1)
                if !ordered.isEmpty {
                    appState.handleDroppedURLs(ordered)
                }
            }
            return true
        }

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String?
                    if let str = item as? String {
                        text = str
                    } else if let data = item as? Data {
                        text = String(data: data, encoding: .utf8)
                    } else {
                        text = nil
                    }
                    if let text {
                        Task { @MainActor in
                            appState.inputPath = text
                            if appState.settings.autoCopyOnDrop, !appState.result.output.isEmpty {
                                appState.copyOutput(recordHistory: true)
                            }
                        }
                    }
                }
                return true
            }
        }
        return false
    }
}

struct MappingEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var mapping: VolumeMapping
    private let isNew: Bool
    let onSave: (VolumeMapping) -> Void

    init(mapping: VolumeMapping, isNew: Bool, onSave: @escaping (VolumeMapping) -> Void) {
        self._mapping = State(initialValue: mapping)
        self.isNew = isNew
        self.onSave = onSave
    }

    private var driveLetters: [String] {
        (65...90).compactMap { UnicodeScalar($0).map { String($0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "New Volume Mapping" : "Edit Volume Mapping")
                .font(.headline)

            Form {
                TextField("macOS Volume Name (e.g. Shared)", text: $mapping.volumeName)
                    .font(.system(.body, design: .monospaced))

                Picker("Windows Format", selection: $mapping.style) {
                    Text("UNC Network Path").tag(OutputStyle.unc)
                    Text("Mapped Drive Letter").tag(OutputStyle.driveLetter)
                }
                .pickerStyle(.segmented)

                if mapping.style == .unc {
                    TextField("UNC Prefix (e.g. \\\\fileserver\\Shared)", text: $mapping.uncPrefix)
                        .font(.system(.body, design: .monospaced))
                } else {
                    Picker("Drive Letter", selection: $mapping.driveLetter) {
                        ForEach(driveLetters, id: \.self) { letter in
                            Text("\(letter):\\").tag(letter)
                        }
                    }
                    Toggle("Include volume name in path (e.g. Z:\\Shared\\…)", isOn: $mapping.includeVolumeInDrivePath)
                }
            }
            .formStyle(.grouped)

            HStack {
                Text("Preview:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("/Volumes/\(mapping.volumeName.isEmpty ? "Shared" : mapping.volumeName)/Design → \(mapping.previewTarget)\(mapping.previewTarget.hasSuffix("\\") ? "" : "\\")Design")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    var cleaned = mapping
                    cleaned.volumeName = mapping.volumeName.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(cleaned)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(mapping.volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 360)
    }
}
