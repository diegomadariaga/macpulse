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

        appState.onMenuBarTextChanged = { [weak self] _ in
            self?.updateStatusItemAppearance()
        }

        appState.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.stop()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        updateStatusItemAppearance()
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }
        button.title = ""
        if let rendered = StatusBarRenderer.render(appState: appState) {
            if statusItem.length != rendered.width + 2 {
                statusItem.length = rendered.width + 2
            }
            button.image = rendered.image
        } else {
            if statusItem.length != 26 {
                statusItem.length = 26
            }
            let image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "MacPulse")
            image?.isTemplate = true
            button.image = image
        }
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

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
        popover.contentViewController = hostingController
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            if let hostingView = popover.contentViewController?.view {
                hostingView.layoutSubtreeIfNeeded()
                let fitting = hostingView.fittingSize
                if fitting.width > 0 && fitting.height > 0 {
                    let maxHeight = (NSScreen.main?.visibleFrame.height ?? 800) - 60
                    popover.contentSize = NSSize(
                        width: max(380, fitting.width),
                        height: min(fitting.height, maxHeight)
                    )
                }
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) {
        appState.isPopoverVisible = true
    }

    func popoverDidClose(_ notification: Notification) {
        appState.isPopoverVisible = false
    }

    private func openDetailWindow(tab: DetailTab) {
        popover.performClose(nil)
        detailWindowState.selectedTab = tab

        if let window = detailWindow {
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

    func windowWillClose(_ notification: Notification) {
        if let closedWindow = notification.object as? NSWindow, closedWindow == detailWindow {
            appState.isDetailWindowVisible = false
        }
    }
}
