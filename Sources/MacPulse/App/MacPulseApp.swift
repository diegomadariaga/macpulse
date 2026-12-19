import AppKit
import SwiftUI
import MacPulseCore

@MainActor
@Observable
final class DetailWindowState {
    var selectedTab: DetailTab = .overview
    let storageUIState = StorageTabUIState()
    let scannerUIState = DiskScannerUIState()
}

@main
@MainActor
final class MacPulseAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let appState = AppState()
    private let popoverUIState = PopoverUIState()
    private let detailWindowState = DetailWindowState()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var detailWindow: NSWindow?
    private var updateWindow: NSWindow?
    private lazy var fallbackStatusImage: NSImage? = {
        let image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "MacPulse")
        image?.isTemplate = true
        return image
    }()

    static func main() {
        let app = NSApplication.shared
        let delegate = MacPulseAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()

        appState.onMenuBarNeedsUpdate = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        appState.updater.onPromptUserForUpdate = { [weak self] release in
            self?.presentUpdatePrompt(for: release)
        }
        appState.updater.onRequestAppTermination = {
            NSApplication.shared.terminate(nil)
        }

        appState.start()
        appState.updater.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.updater.stop()
        appState.stop()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.title = ""
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        updateStatusItemAppearance()
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        switch StatusBarRenderer.renderIfNeeded(appState: appState, backingScale: scale) {
        case .unchanged:
            return
        case let .rendered(image, width):
            if statusItem.length != width {
                statusItem.length = width
            }
            button.image = image
        case .fallbackIcon:
            if statusItem.length != 26 {
                statusItem.length = 26
            }
            button.image = fallbackStatusImage
        }
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        // No montar SwiftUI hasta que el usuario abra el popover (ahorra CPU y RAM en reposo)
    }

    private func makePopoverHostingController() -> NSHostingController<PopoverView> {
        let rootView = PopoverView(
            appState: appState,
            onOpenDetail: { [weak self] tab in
                self?.openDetailWindow(tab: tab)
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            },
            uiState: popoverUIState
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]
        return hostingController
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            let hostingController = makePopoverHostingController()
            popover.contentViewController = hostingController
            let hostingView = hostingController.view
            hostingView.layoutSubtreeIfNeeded()
            let fitting = hostingView.fittingSize
            if fitting.width > 0 && fitting.height > 0 {
                let maxHeight = (NSScreen.main?.visibleFrame.height ?? 800) - 60
                popover.contentSize = NSSize(
                    width: max(400, fitting.width),
                    height: min(fitting.height, maxHeight)
                )
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            hostingView.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) {
        appState.isPopoverVisible = true
    }

    func popoverDidClose(_ notification: Notification) {
        appState.isPopoverVisible = false
        // Desmontar el grafo de SwiftUI y liberar texturas RenderBox/Metal al cerrar
        popover.contentViewController = nil
    }

    private func openDetailWindow(tab: DetailTab) {
        popover.performClose(nil)
        detailWindowState.selectedTab = tab
        appState.needsProcessSampling = (tab == .compute || tab == .memory)

        if let window = detailWindow {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            appState.isDetailWindowVisible = true
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "MacPulse"
        window.titlebarAppearsTransparent = false
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self

        let rootView = DetailWindowView(appState: appState, windowState: detailWindowState)
        window.contentViewController = NSHostingController(rootView: rootView)

        detailWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        appState.isDetailWindowVisible = true
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == detailWindow else { return }
        appState.isDetailWindowVisible = window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == detailWindow else { return }
        appState.isDetailWindowVisible = false
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == detailWindow else { return }
        appState.isDetailWindowVisible = window.occlusionState.contains(.visible)
    }

    func windowWillClose(_ notification: Notification) {
        if let closedWindow = notification.object as? NSWindow {
            if closedWindow == detailWindow {
                appState.isDetailWindowVisible = false
                appState.needsProcessSampling = false
                closedWindow.contentViewController = nil
                detailWindow = nil
            } else if closedWindow == updateWindow {
                closedWindow.contentViewController = nil
                updateWindow = nil
            }
        }
    }

    private func presentUpdatePrompt(for release: UpdateRelease) {
        updateWindow?.close()

        let hasNotes = !ReleaseNotesParser.parse(release.notes, releaseTag: release.tagName).isEmpty
        let initialSize = hasNotes ? NSSize(width: 560, height: 460) : NSSize(width: 480, height: 220)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Actualización de MacPulse"
        window.minSize = NSSize(width: 460, height: hasNotes ? 360 : 200)
        window.isReleasedWhenClosed = false
        window.delegate = self

        let closePrompt: () -> Void = { [weak window] in
            window?.close()
        }

        let promptView = UpdatePromptView(
            release: release,
            currentVersion: appState.updater.currentVersionString,
            onInstall: { [weak self] in
                closePrompt()
                self?.appState.updater.installUpdate(release)
            },
            onLater: {
                closePrompt()
            },
            onSkip: { [weak self] in
                closePrompt()
                self?.appState.updater.skipVersion(release)
            }
        )

        window.contentViewController = NSHostingController(rootView: promptView)
        window.center()

        updateWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
