import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable, Equatable, Codable {
    case system
    case spanish
    case english

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return L10n.tr("settings.language.system")
        case .spanish: return "Español"
        case .english: return "English"
        }
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .spanish:
            return .spanish
        case .english:
            return .english
        case .system:
            for code in preferredLanguages {
                let lower = code.lowercased()
                if lower.hasPrefix("es") {
                    return .spanish
                }
                if lower.hasPrefix("en") {
                    return .english
                }
            }
            return .english
        }
    }
}

public enum ResolvedLanguage: String, Sendable, Equatable {
    case spanish = "es"
    case english = "en"

    public var locale: Locale {
        Locale(identifier: rawValue)
    }
}

public enum L10n {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var language: AppLanguage = .system
        var bundleCache: [ResolvedLanguage: Bundle] = [:]
    }

    private static let state = State()

    public static var currentLanguage: AppLanguage {
        state.lock.lock()
        defer { state.lock.unlock() }
        return state.language
    }

    public static var resolvedLanguage: ResolvedLanguage {
        currentLanguage.resolved()
    }

    public static func setLanguage(_ language: AppLanguage) {
        state.lock.lock()
        state.language = language
        state.lock.unlock()
    }

    public static func tr(_ key: String, language: ResolvedLanguage? = nil) -> String {
        let lang = language ?? resolvedLanguage

        if let bundle = lprojBundle(for: lang) {
            let sentinel = "__MACPULSE_MISSING__"
            let localized = bundle.localizedString(forKey: key, value: sentinel, table: "Localizable")
            if localized != sentinel {
                return localized
            }
        }

        if let fallback = fallbackStrings[key] {
            return lang == .english ? fallback.en : fallback.es
        }
        return key
    }

    public static func tr(_ key: String, language: ResolvedLanguage? = nil, _ args: CVarArg...) -> String {
        let format = tr(key, language: language)
        guard !args.isEmpty else { return format }
        return String(format: format, locale: (language ?? resolvedLanguage).locale, arguments: args)
    }

    private static func lprojBundle(for language: ResolvedLanguage) -> Bundle? {
        state.lock.lock()
        if let cached = state.bundleCache[language] {
            state.lock.unlock()
            return cached
        }
        state.lock.unlock()

        let candidates: [Bundle] = [Bundle.main]
        for candidate in candidates {
            if let path = candidate.path(forResource: language.rawValue, ofType: "lproj"),
                let bundle = Bundle(path: path)
            {
                state.lock.lock()
                state.bundleCache[language] = bundle
                state.lock.unlock()
                return bundle
            }
        }
        return nil
    }

    // MARK: - Fallback table (ensures identical localization in SwiftPM, direct swiftc, CLI tests, and .app)
    static let fallbackStrings: [String: (es: String, en: String)] = [
        // General & Navigation
        "app.name": ("MacPulse", "MacPulse"),
        "app.inactive": ("Inactivo", "Idle"),
        "tab.overview": ("Resumen", "Overview"),
        "tab.network": ("Red", "Network"),
        "tab.compute": ("CPU y GPU", "CPU & GPU"),
        "tab.memory": ("Memoria", "Memory"),
        "tab.storage": ("Almacenamiento", "Storage"),
        "tab.power": ("Energía y Térmico", "Power & Thermal"),
        "tab.tv": ("TV", "TV"),

        // Popover
        "popover.detail": ("Detalle", "Details"),
        "popover.configure": ("Configurar MacPulse", "Configure MacPulse"),
        "popover.back_to_metrics": ("Volver a métricas", "Back to metrics"),
        "popover.click_hint": ("Haz clic en cualquier tarjeta para ver el detalle", "Click any card to view details"),
        "popover.quit": ("Salir", "Quit"),
        "popover.pin_hud": ("Fijar HUD flotante", "Pin floating HUD"),
        "popover.unpin_hud": ("Cerrar HUD flotante", "Close floating HUD"),
        "popover.no_local_ip": ("Sin IP local", "No local IP"),
        "popover.session": ("Sesión", "Session"),
        "popover.cores_count": ("%d núcleos", "%d cores"),
        "popover.user_short": ("Usuario", "User"),
        "popover.sys_short": ("Sis.", "Sys."),
        "popover.memory_ram": ("Memoria RAM", "RAM Memory"),
        "popover.available_short": ("disp.", "avail."),
        "popover.loading_volumes": ("Cargando volúmenes...", "Loading volumes..."),
        "popover.ac_power": ("Alimentación AC", "AC Power"),
        "popover.charging_eta": ("Carga: %@", "Charging: %@"),
        "popover.remaining_eta": ("Restante: %@", "Remaining: %@"),
        "popover.health": ("Salud %@", "Health %@"),
        "popover.fan_short": ("Vent. %@", "Fan %@"),
        "popover.cycles": ("%d ciclos", "%d cycles"),

        // Menu bar & App menu
        "menu.open_detail": ("Abrir ventana de Detalle…", "Open Detail Window…"),
        "menu.show_in_menubar": ("Mostrar en barra de menú", "Show in Menu Bar"),
        "menu.floating_hud": ("Mostrar HUD flotante (Always on Top)", "Show Floating HUD (Always on Top)"),
        "menu.hide_floating_hud": ("Ocultar HUD flotante", "Hide Floating HUD"),
        "menu.reset_network_session": ("Reiniciar sesión de red", "Reset Network Session"),
        "menu.check_updates": ("Buscar actualizaciones…", "Check for Updates…"),
        "menu.quit": ("Salir de MacPulse", "Quit MacPulse"),
        "menu.about": ("Acerca de MacPulse", "About MacPulse"),
        "menu.hide": ("Ocultar MacPulse", "Hide MacPulse"),
        "menu.edit": ("Edición", "Edit"),
        "menu.undo": ("Deshacer", "Undo"),
        "menu.redo": ("Rehacer", "Redo"),
        "menu.cut": ("Cortar", "Cut"),
        "menu.copy": ("Copiar", "Copy"),
        "menu.paste": ("Pegar", "Paste"),
        "menu.select_all": ("Seleccionar todo", "Select All"),
        "menu.view": ("Ver", "View"),
        "menu.refresh_volumes": ("Actualizar volúmenes", "Refresh Volumes"),
        "menu.window": ("Ventana", "Window"),
        "menu.close_window": ("Cerrar ventana", "Close Window"),
        "menu.minimize": ("Minimizar", "Minimize"),

        // Menu bar metric names & styles
        "metric.network": ("Velocidad de red", "Network Speed"),
        "metric.network_menu": ("Velocidad de red (↓ / ↑)", "Network Speed (↓ / ↑)"),
        "metric.cpu": ("CPU", "CPU"),
        "metric.cpu_menu": ("Uso de CPU (%)", "CPU Usage (%)"),
        "metric.gpu": ("GPU", "GPU"),
        "metric.gpu_menu": ("Uso de GPU (%)", "GPU Usage (%)"),
        "metric.memory": ("Memoria RAM", "RAM Memory"),
        "metric.memory_menu": ("Memoria RAM (%)", "RAM Memory (%)"),
        "metric.disk": ("Disco (SSD)", "Disk (SSD)"),
        "metric.disk_menu": ("Almacenamiento principal (%)", "Primary Storage (%)"),
        "metric.power": ("Consumo (W)", "Power (W)"),
        "metric.power_menu": ("Consumo energético (W)", "Power Consumption (W)"),
        "metric.battery": ("Batería", "Battery"),
        "metric.battery_menu": ("Batería (%)", "Battery (%)"),
        "style.text": ("Texto", "Text"),
        "style.bar": ("Barra", "Bar"),
        "style.sparkline": ("Gráfico", "Graph"),
        "netmode.both": ("Ambas (↓ ↑)", "Both (↓ ↑)"),
        "netmode.activeOnly": ("Solo activa", "Active only"),
        "netmode.hideArrows": ("Sin flechas", "No arrows"),

        // Pressure & Thermal
        "pressure.normal": ("Normal", "Normal"),
        "pressure.warning": ("Advertencia", "Warning"),
        "pressure.critical": ("Crítica", "Critical"),
        "thermal.nominal": ("Nominal", "Nominal"),
        "thermal.fair": ("Moderado", "Fair"),
        "thermal.serious": ("Serio", "Serious"),
        "thermal.critical": ("Crítico", "Critical"),
        "battery.charging": ("Cargando", "Charging"),
        "battery.discharging": ("Con batería", "On Battery"),
        "battery.charged": ("Cargada", "Charged"),
        "battery.ac": ("Enchufado (AC)", "Plugged In (AC)"),
        "network.none": ("Sin red", "No Network"),

        // Detail Window
        "detail.live": ("En vivo · 1 Hz", "Live · 1 Hz"),
        "detail.history_window": ("Ventana de historial", "History window"),
        "detail.history_help": ("Escala de tiempo de los gráficos (%@)", "Chart time scale (%@)"),
        "detail.diagnostic": ("Diagnóstico", "Diagnostics"),
        "detail.diagnostic_help": ("Copiar o exportar informe de diagnóstico del sistema", "Copy or export system diagnostic report"),
        "detail.copy_markdown": ("Copiar diagnóstico (Markdown)", "Copy diagnostics (Markdown)"),
        "detail.copy_json": ("Copiar diagnóstico (JSON)", "Copy diagnostics (JSON)"),
        "detail.export_markdown": ("Exportar como Markdown…", "Export as Markdown…"),
        "detail.export_json": ("Exportar como JSON…", "Export as JSON…"),
        "detail.markdown_copied": ("Markdown copiado", "Markdown copied"),
        "detail.json_copied": ("JSON copiado", "JSON copied"),
        "detail.exported": ("Exportado", "Exported"),
        "detail.save_error": ("Error al guardar", "Save failed"),
        "detail.export_panel_title": ("Exportar informe de diagnóstico", "Export diagnostic report"),
        "detail.pin_hud_help": ("Abrir o cerrar el mini-HUD flotante", "Toggle floating mini-HUD"),

        // Settings
        "settings.menubar_header": ("Barra de menú (arrastra para reordenar)", "Menu Bar (drag to reorder)"),
        "settings.drag_help": ("Arrastra para cambiar el orden", "Drag to reorder"),
        "settings.alert_colors": ("Color de alerta en barra de menú", "Menu bar alert colors"),
        "settings.alert_colors_hint": (
            "Monocromo nativo en reposo; cambia a ámbar/rojo solo ante carga o presión crítica.",
            "Native monochrome when idle; tints amber/red only on critical load or pressure."
        ),
        "settings.network_menubar": ("Red en barra de menú", "Menu Bar Network"),
        "settings.unit": ("Unidad", "Unit"),
        "settings.format": ("Formato", "Format"),
        "settings.fixed_unit": ("Unidad fija (siempre %@)", "Fixed unit (always %@)"),
        "settings.idle_savings_hint": (
            "Con el popover y la ventana cerrados, MacPulse solo muestrea las métricas activas arriba para ahorrar batería.",
            "When popover and window are closed, MacPulse only samples active metrics above to save battery."
        ),
        "settings.system": ("Sistema", "System"),
        "settings.launch_at_login": ("Iniciar al arrancar macOS", "Launch at macOS login"),
        "settings.launch_unavailable": (
            "Disponible al ejecutar MacPulse desde MacPulse.app (por ejemplo en /Applications).",
            "Available when running MacPulse from MacPulse.app (e.g. in /Applications)."
        ),
        "settings.launch_hint": (
            "Abre MacPulse automáticamente en la barra de menú al iniciar sesión.",
            "Automatically opens MacPulse in the menu bar when you log in."
        ),
        "settings.language": ("Idioma", "Language"),
        "settings.language.system": ("Sistema (macOS)", "System (macOS)"),
        "settings.language_hint": (
            "Cambia el idioma de la interfaz al instante sin reiniciar MacPulse.",
            "Switches the interface language immediately without restarting MacPulse."
        ),
        "settings.processes": ("Procesos", "Processes"),
        "settings.allow_termination": ("Permitir finalizar procesos", "Allow terminating processes"),
        "settings.allow_termination_hint": (
            "Habilita Terminar (SIGTERM) y Forzar salida (SIGKILL) con confirmación en las tablas de CPU y RAM.",
            "Enables Terminate (SIGTERM) and Force Quit (SIGKILL) with confirmation in CPU and RAM tables."
        ),
        "settings.tv_header": ("Televisor (Android TV / Google TV)", "TV (Android TV / Google TV)"),
        "settings.tv_enable": ("Habilitar control remoto de TV", "Enable TV remote control"),
        "settings.tv_theme": ("Tema del mando", "Remote theme"),
        "settings.tv_enabled_hint": (
            "Muestra la tarjeta de mando en el popover y la pestaña TV en Detalle. Se conecta solo al abrir la interfaz.",
            "Shows the remote card in the popover and the TV tab in Details. Connects only when the UI is open."
        ),
        "settings.tv_disabled_hint": (
            "Actívalo para descubrir y controlar tu televisor Android TV o Google TV en la red local.",
            "Enable to discover and control your Android TV or Google TV on the local network."
        ),

        // Smart Alerts (FEAT-07)
        "settings.alerts_header": ("Alertas inteligentes", "Smart Alerts"),
        "settings.alerts_enable": ("Activar notificaciones del sistema", "Enable system notifications"),
        "settings.alerts_hint": (
            "Usa histéresis y periodo de espera (cooldown) para avisar solo ante eventos críticos sin saturarte.",
            "Uses hysteresis and cooldown so you are only notified on critical events without spam."
        ),
        "settings.alerts_cooldown": ("Espera entre alertas", "Alert cooldown"),
        "settings.alerts_memory": ("Presión de memoria crítica / Swap > %d GB", "Critical memory pressure / Swap > %d GB"),
        "settings.alerts_disk": ("Disco principal < %d GB o < %d%% libre", "Primary disk < %d GB or < %d%% free"),
        "settings.alerts_cpu": ("CPU > %d%% sostenida durante %d min", "CPU > %d%% sustained for %d min"),
        "settings.alerts_thermal": ("Estado térmico Serio o Crítico", "Thermal state Serious or Critical"),
        "settings.alerts_battery": ("Batería < %d%% descargándose", "Battery < %d%% while discharging"),
        "settings.alerts_auth_denied": (
            "Notificaciones bloqueadas en Ajustes del Sistema.", "Notifications are blocked in System Settings."
        ),
        "settings.alerts_open_settings": ("Abrir Ajustes", "Open Settings"),
        "settings.alerts_test": ("Probar alerta", "Test Alert"),
        "settings.alerts_unavailable": (
            "Las notificaciones nativas requieren ejecutar MacPulse.app.", "Native notifications require running MacPulse.app."
        ),

        // Alert Notification Copy
        "alert.memory.title": ("Presión de memoria crítica", "Critical Memory Pressure"),
        "alert.memory.body_pressure": (
            "La presión de memoria alcanzó nivel crítico (%@ usados, Swap %@).",
            "Memory pressure reached critical level (%@ used, Swap %@)."
        ),
        "alert.memory.body_swap": ("El uso de Swap superó el umbral: %@ en disco.", "Swap usage exceeded threshold: %@ on disk."),
        "alert.disk.title": ("Poco espacio en disco", "Low Disk Space"),
        "alert.disk.body": ("El volumen %@ tiene solo %@ libres (%.1f%% disponible).", "Volume %@ has only %@ free (%.1f%% available)."),
        "alert.cpu.title": ("CPU sostenida por encima del %d%%", "CPU Sustained Above %d%%"),
        "alert.cpu.body": (
            "El uso de CPU se mantuvo sobre %d%% durante más de %d minutos (actual: %.0f%%).",
            "CPU usage stayed above %d%% for over %d minutes (current: %.0f%%)."
        ),
        "alert.thermal.title": ("Temperatura elevada (%@)", "Elevated Thermal State (%@)"),
        "alert.thermal.body": (
            "macOS reporta estado térmico %@. El rendimiento puede reducirse para proteger el hardware.",
            "macOS reports %@ thermal state. Performance may be throttled to protect hardware."
        ),
        "alert.battery.title": ("Batería baja (%d%%)", "Low Battery (%d%%)"),
        "alert.battery.body": (
            "La batería está al %d%% descargándose. Conecta el cargador pronto.", "Battery is at %d%% and discharging. Connect power soon."
        ),
        "alert.test.title": ("Alerta de prueba de MacPulse", "MacPulse Test Alert"),
        "alert.test.body": (
            "Las alertas inteligentes con histéresis están configuradas correctamente.",
            "Smart alerts with hysteresis are configured properly."
        ),

        // Global Hotkey & Floating HUD (FEAT-10)
        "settings.hotkey_header": ("Atajo global y HUD flotante", "Global Hotkey & Floating HUD"),
        "settings.hotkey_enable": ("Activar atajo global para abrir MacPulse", "Enable global shortcut to toggle MacPulse"),
        "settings.hotkey_shortcut": ("Atajo", "Shortcut"),
        "settings.hotkey_record": ("Grabar…", "Record…"),
        "settings.hotkey_recording": ("Pulsa teclas…", "Press keys…"),
        "settings.hotkey_reset": ("Restablecer", "Reset"),
        "settings.hotkey_hint": (
            "Funciona desde cualquier app sin permisos de Accesibilidad (usa Carbon HotKeys).",
            "Works from any app without Accessibility permissions (uses Carbon HotKeys)."
        ),
        "settings.hud_toggle": ("Mostrar mini-HUD flotante", "Show floating mini-HUD"),
        "settings.hud_hint": (
            "Ventana flotante compacta visible incluso sobre apps a pantalla completa.",
            "Compact floating overlay visible even above full-screen apps."
        ),
        "hud.title": ("MacPulse HUD", "MacPulse HUD"),
        "hud.open_detail": ("Abrir ventana de Detalle", "Open Detail Window"),
        "hud.close": ("Cerrar HUD flotante", "Close floating HUD"),

        // Ecosystem: Widgets & AppIntents (FEAT-11)
        "ecosystem.health.optimal": ("Óptimo", "Optimal"),
        "ecosystem.health.moderate": ("Moderado", "Moderate"),
        "ecosystem.health.critical": ("Crítico", "Critical"),
        "intent.status.title": ("Obtener estado del Mac", "Get Mac Status"),
        "intent.status.description": (
            "Devuelve un resumen rápido de CPU, memoria, almacenamiento, batería y estado térmico desde MacPulse.",
            "Returns a quick summary of CPU, memory, storage, battery, and thermal state from MacPulse."
        ),
        "intent.scanner.title": ("Abrir escáner de disco", "Open Disk Scanner"),
        "intent.scanner.description": (
            "Abre MacPulse directamente en la pestaña de Almacenamiento y Escáner de Disco.",
            "Opens MacPulse directly to the Storage and Disk Scanner tab."
        ),
        "intent.network.title": ("Consultar IP y velocidad de red", "Check IP and Network Speed"),
        "intent.network.description": (
            "Obtiene la interfaz activa, dirección IP local y velocidades actuales de descarga y subida.",
            "Gets the active network interface, local IP address, and current download/upload speeds."
        ),
        "widget.title": ("Estado de MacPulse", "MacPulse Status"),
        "widget.description": (
            "Resumen de almacenamiento, memoria, batería y salud general del Mac.",
            "Overview of storage, memory, battery, and overall Mac health."
        ),
        "widget.free": ("libres", "free"),
        "widget.ram": ("RAM", "RAM"),
        "widget.disk": ("SSD", "SSD"),
        "widget.battery": ("Bat.", "Bat."),
        "widget.health": ("Salud", "Health"),

        // Updates
        "updates.header": ("Actualizaciones", "Updates"),
        "updates.new_version": ("Nueva versión %@", "New version %@"),
        "updates.installed": ("Instalada: v%@", "Installed: v%@"),
        "updates.view": ("Ver", "View"),
        "updates.update": ("Actualizar", "Update"),
        "updates.downloading": ("Descargando %@…", "Downloading %@…"),
        "updates.verifying": ("Verificando integridad de %@…", "Verifying integrity of %@…"),
        "updates.installing": ("Instalando %@ y reiniciando…", "Installing %@ and restarting…"),
        "updates.open_github": ("Abrir en GitHub", "Open on GitHub"),
        "updates.window_title": ("Actualización de MacPulse", "MacPulse Update")
    ]
}
