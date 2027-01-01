import AppKit
import SwiftUI
import MacPulseCore

@MainActor
@Observable
final class DetailWindowState {
    var selectedTab: DetailTab = .overview
    var selectedHistoryWindow: HistoryWindow = .oneMinute
    let storageUIState = StorageTabUIState()
    let scannerUIState = DiskScannerUIState()
}

@main
@MainActor
final class MacPulseAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate, NSMenuDelegate {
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
        setupMainMenu()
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
        button.setAccessibilityLabel("MacPulse")
        button.setAccessibilityValue(appState.menuBarTitle ?? "Inactivo")
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        switch StatusBarRenderer.renderIfNeeded(appState: appState, backingScale: scale, isDarkAppearance: isDark) {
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
        if let event = NSApp.currentEvent,
            event.type == .rightMouseUp
                || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        {
            showStatusContextMenu()
            return
        }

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

    private func showStatusContextMenu() {
        if popover.isShown {
            popover.performClose(nil)
        }

        let menu = NSMenu(title: "MacPulse")
        menu.delegate = self

        let openItem = NSMenuItem(
            title: "Abrir ventana de Detalle…",
            action: #selector(openDetailOverviewFromMenu),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let barSubmenuItem = NSMenuItem(title: "Mostrar en barra de menú", action: nil, keyEquivalent: "")
        let barSubmenu = NSMenu(title: "Mostrar en barra de menú")
        let toggles: [(String, Bool, Int)] = [
            ("Velocidad de red (↓ / ↑)", appState.menuBarConfig.showNetwork, 0),
            ("Uso de CPU (%)", appState.menuBarConfig.showCPU, 1),
            ("Uso de GPU (%)", appState.menuBarConfig.showGPU, 2),
            ("Memoria RAM (%)", appState.menuBarConfig.showMemory, 3),
            ("Almacenamiento principal (%)", appState.menuBarConfig.showDisk, 4),
            ("Consumo energético (W)", appState.menuBarConfig.showPower, 5),
            ("Batería (%)", appState.menuBarConfig.showBattery, 6)
        ]
        for (title, isEnabled, tag) in toggles {
            let item = NSMenuItem(title: title, action: #selector(toggleMenuBarMetric(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = isEnabled ? .on : .off
            barSubmenu.addItem(item)
        }
        barSubmenuItem.submenu = barSubmenu
        menu.addItem(barSubmenuItem)

        let resetNetItem = NSMenuItem(
            title: "Reiniciar sesión de red",
            action: #selector(resetNetworkSessionFromMenu),
            keyEquivalent: ""
        )
        resetNetItem.target = self
        menu.addItem(resetNetItem)

        let updateItem = NSMenuItem(
            title: "Buscar actualizaciones…",
            action: #selector(checkForUpdatesFromMenu),
            keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.isEnabled = !appState.updater.isBusy
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Salir de MacPulse",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem.menu === menu {
            statusItem.menu = nil
        }
    }

    @objc private func openDetailOverviewFromMenu() {
        openDetailWindow(tab: .overview)
    }

    @objc private func toggleMenuBarMetric(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: appState.menuBarConfig.showNetwork.toggle()
        case 1: appState.menuBarConfig.showCPU.toggle()
        case 2: appState.menuBarConfig.showGPU.toggle()
        case 3: appState.menuBarConfig.showMemory.toggle()
        case 4: appState.menuBarConfig.showDisk.toggle()
        case 5: appState.menuBarConfig.showPower.toggle()
        case 6: appState.menuBarConfig.showBattery.toggle()
        default: break
        }
    }

    @objc private func resetNetworkSessionFromMenu() {
        appState.resetNetworkSession()
    }

    @objc private func checkForUpdatesFromMenu() {
        appState.updater.checkForUpdates(userInitiated: true)
    }

    @objc private func refreshVolumesFromMenu() {
        appState.refreshVolumesNow()
    }

    @objc private func selectTabFromMenu(_ sender: NSMenuItem) {
        let tab: DetailTab
        switch sender.tag {
        case 1: tab = .overview
        case 2: tab = .network
        case 3: tab = .compute
        case 4: tab = .memory
        case 5: tab = .storage
        case 6: tab = .power
        case 7:
            guard appState.tvRemote.isEnabled else { return }
            tab = .tv
        default:
            return
        }
        openDetailWindow(tab: tab)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // Menú de aplicación
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "MacPulse")
        appMenu.addItem(
            withTitle: "Acerca de MacPulse", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let checkUpdatesItem = NSMenuItem(title: "Buscar actualizaciones…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "")
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar MacPulse", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Salir de MacPulse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Menú de edición (soporte estándar en NSOpenPanel y campos de texto)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edición")
        editMenu.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Rehacer", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Menú Ver (navegación rápida de pestañas Cmd+1..7 y refresco Cmd+R)
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "Ver")
        let tabBindings: [(DetailTab, String, Int)] = [
            (.overview, "1", 1),
            (.network, "2", 2),
            (.compute, "3", 3),
            (.memory, "4", 4),
            (.storage, "5", 5),
            (.power, "6", 6),
            (.tv, "7", 7)
        ]
        for (tab, key, tag) in tabBindings {
            let item = NSMenuItem(title: tab.rawValue, action: #selector(selectTabFromMenu(_:)), keyEquivalent: key)
            item.target = self
            item.tag = tag
            viewMenu.addItem(item)
        }
        viewMenu.addItem(.separator())
        let refreshItem = NSMenuItem(title: "Actualizar volúmenes", action: #selector(refreshVolumesFromMenu), keyEquivalent: "r")
        refreshItem.target = self
        viewMenu.addItem(refreshItem)
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Menú Ventana (Cmd+W / Cmd+M)
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Ventana")
        windowMenu.addItem(withTitle: "Cerrar ventana", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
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
            NSApplication.shared.activate()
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
        NSApplication.shared.activate()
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
        NSApplication.shared.activate()
    }
}
