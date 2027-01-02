import AppKit
import TransmuteCore
import SwiftUI

final class TransmuteServiceProvider: NSObject {
    var onServiceInput: ((String) -> String?)?

    @objc func transmutePath(
        _ pboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = pboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        let input = ServiceInputConverter.extractInput(
            fileURLs: urls,
            string: pboard.string(forType: .string)
        )

        guard let input else {
            error.pointee = "No file or path text found to convert." as NSString
            return
        }

        guard let handler = onServiceInput, let output = handler(input), !output.isEmpty else {
            error.pointee = "Could not convert the selected path." as NSString
            return
        }

        pboard.clearContents()
        pboard.setString(output, forType: .string)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let startupContentSize = NSSize(width: 834, height: 196)
    static var sharedAppState: AppState?
    let serviceProvider = TransmuteServiceProvider()

    private var hasAppliedStartupSize = false

    override init() {
        super.init()
        serviceProvider.onServiceInput = { input in
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    Self.sharedAppState?.convertServiceInput(input)
                }
            }
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    Self.sharedAppState?.convertServiceInput(input)
                }
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.sharedAppState?.handleDroppedURLs(urls)
    }

    func applyStartupSizeIfNeeded(to window: NSWindow) {
        guard !hasAppliedStartupSize else { return }
        hasAppliedStartupSize = true

        let targetSize = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: Self.startupContentSize)
        ).size
        var frame = window.frame
        let centerX = frame.midX
        let topY = frame.maxY
        frame.size = targetSize
        frame.origin.x = round(centerX - targetSize.width / 2)
        frame.origin.y = round(topY - targetSize.height)

        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        }

        window.setFrame(frame, display: true)
    }
}

private struct WindowStartupSizer: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class TrackingView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        private var didNotify = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !didNotify, let window else { return }
            didNotify = true
            DispatchQueue.main.async { [weak window, onWindow] in
                guard let window else { return }
                onWindow?(window)
            }
        }
    }

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onWindow = onWindow
    }
}

@main
struct TransmuteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState: AppState

    init() {
        let state = AppState()
        _appState = StateObject(wrappedValue: state)
        AppDelegate.sharedAppState = state
    }

    var body: some Scene {
        WindowGroup("Transmute", id: "main") {
            ContentView()
                .environmentObject(appState)
                .background(WindowStartupSizer { window in
                    appDelegate.applyStartupSizeIfNeeded(to: window)
                })
        }
        .defaultSize(width: 834, height: 196)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Convert") {
                Button("Paste & Convert") {
                    appState.pasteFromClipboard()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Button("Copy Converted Path") {
                    appState.copyOutput(recordHistory: true)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(appState.result.output.isEmpty)

                Button(appState.revealActionTitle) {
                    appState.revealInFinderOrMount()
                }
                .keyboardShortcut("o", modifiers: [.command])
                .disabled(!appState.canRevealOrMount)

                Divider()

                Button("Convert Clipboard & Copy") {
                    appState.convertClipboardAndCopy()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("Clear") {
                    appState.clearInput()
                }
                .keyboardShortcut("k", modifiers: [.command])
            }
        }

        MenuBarExtra("Transmute", systemImage: "arrow.left.arrow.right.square") {
            MenuBarContentView()
                .environmentObject(appState)
        }
    }
}

struct MenuBarContentView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Convert Clipboard & Copy") {
            appState.convertClipboardAndCopy()
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])

        if let preview = appState.clipboardPreview {
            Text(truncated(preview.output.replacingOccurrences(of: "\n", with: " · "), maxLength: 52))
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
            if appState.canRevealClipboardPath {
                Button(appState.clipboardRevealTitle) {
                    appState.revealClipboardInFinderOrMount()
                }
            }
        }

        Divider()

        if !appState.history.isEmpty {
            Text("Recent")
            ForEach(appState.history.prefix(5)) { item in
                Button {
                    appState.copyText(item.output, label: "Copied")
                } label: {
                    Text(truncated(item.output.replacingOccurrences(of: "\n", with: " · "), maxLength: 52))
                }
            }
            Divider()
        }

        Button("Open Transmute") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }

        Button("Quit Transmute") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
        .onAppear {
            appState.refreshClipboardPreview()
        }
    }

    private func truncated(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let half = (maxLength - 1) / 2
        return "\(text.prefix(half))…\(text.suffix(half))"
    }
}
