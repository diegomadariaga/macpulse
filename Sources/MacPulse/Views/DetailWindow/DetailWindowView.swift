import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MacPulseCore

struct DetailWindowView: View {
    @Bindable var appState: AppState
    @Bindable var windowState: DetailWindowState
    var onToggleHUD: (() -> Void)?
    @State private var exportFeedback: String?
    @State private var feedbackTask: Task<Void, Never>?

    private var availableTabs: [DetailTab] {
        DetailTab.allCases.filter { tab in
            tab != .tv || appState.tvRemote.isEnabled
        }
    }

    var body: some View {
        let _ = appState.localizationRevision
        NavigationSplitView {
            List(availableTabs, selection: $windowState.selectedTab) { tab in
                Label(tab.localizedTitle, systemImage: tab.systemImage)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 195, max: 230)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Divider()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(.green)
                            .frame(width: 7, height: 7)
                        Text(L10n.tr("detail.live"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        } detail: {
            ScrollView {
                Group {
                    switch windowState.selectedTab {
                    case .overview:
                        OverviewTabView(
                            appState: appState,
                            historyWindow: windowState.selectedHistoryWindow,
                            onSelectTab: { windowState.selectedTab = $0 }
                        )
                    case .network:
                        NetworkTabView(
                            appState: appState,
                            historyWindow: windowState.selectedHistoryWindow
                        )
                    case .compute:
                        ComputeTabView(
                            appState: appState,
                            historyWindow: windowState.selectedHistoryWindow
                        )
                    case .memory:
                        MemoryTabView(
                            appState: appState,
                            historyWindow: windowState.selectedHistoryWindow
                        )
                    case .storage:
                        StorageTabView(
                            appState: appState,
                            historyWindow: windowState.selectedHistoryWindow,
                            uiState: windowState.storageUIState,
                            scannerUIState: windowState.scannerUIState
                        )
                    case .power:
                        PowerThermalTabView(
                            appState: appState,
                            historyWindow: windowState.selectedHistoryWindow
                        )
                    case .tv:
                        if appState.tvRemote.isEnabled {
                            TVTabView(tvRemote: appState.tvRemote)
                        } else {
                            OverviewTabView(
                                appState: appState,
                                historyWindow: windowState.selectedHistoryWindow,
                                onSelectTab: { windowState.selectedTab = $0 }
                            )
                        }
                    }
                }
                .padding(20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                if windowState.selectedTab != .tv {
                    Picker(L10n.tr("detail.history_window"), selection: $windowState.selectedHistoryWindow) {
                        ForEach(HistoryWindow.allCases) { window in
                            Text(window.label).tag(window)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 176)
                    .help(L10n.tr("detail.history_help", windowState.selectedHistoryWindow.displayTitle))
                }

                if let onToggleHUD {
                    Button {
                        onToggleHUD()
                    } label: {
                        Image(systemName: appState.isFloatingHUDVisible ? "pin.fill" : "pin")
                    }
                    .help(L10n.tr("detail.pin_hud_help"))
                }

                if let feedback = exportFeedback {
                    Label(feedback, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }

                Menu {
                    Button {
                        appState.copyDiagnosticReport(format: .markdown)
                        showFeedback(L10n.tr("detail.markdown_copied"))
                    } label: {
                        Label(L10n.tr("detail.copy_markdown"), systemImage: "doc.on.clipboard")
                    }

                    Button {
                        appState.copyDiagnosticReport(format: .json)
                        showFeedback(L10n.tr("detail.json_copied"))
                    } label: {
                        Label(L10n.tr("detail.copy_json"), systemImage: "curlybraces")
                    }

                    Divider()

                    Button {
                        exportDiagnosticFile(format: .markdown)
                    } label: {
                        Label(L10n.tr("detail.export_markdown"), systemImage: "square.and.arrow.up")
                    }

                    Button {
                        exportDiagnosticFile(format: .json)
                    } label: {
                        Label(L10n.tr("detail.export_json"), systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Label(L10n.tr("detail.diagnostic"), systemImage: "square.and.arrow.up")
                }
                .help(L10n.tr("detail.diagnostic_help"))
            }
        }
        .frame(minWidth: 780, minHeight: 540)
        .onAppear {
            syncActiveTabNeeds(for: windowState.selectedTab)
        }
        .onChange(of: windowState.selectedTab) { _, newTab in
            syncActiveTabNeeds(for: newTab)
        }
        .onChange(of: appState.tvRemote.isEnabled) { _, isEnabled in
            if !isEnabled && windowState.selectedTab == .tv {
                windowState.selectedTab = .overview
            }
        }
        .onDisappear {
            appState.needsProcessSampling = false
            appState.needsNetworkDiagnostics = false
            feedbackTask?.cancel()
        }
    }

    private func syncActiveTabNeeds(for tab: DetailTab) {
        appState.needsProcessSampling = (tab == .compute || tab == .memory)
        appState.needsNetworkDiagnostics = (tab == .network)
        if tab == .storage {
            appState.refreshNVMeSMART()
        }
    }

    private func showFeedback(_ text: String) {
        feedbackTask?.cancel()
        exportFeedback = text
        feedbackTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            exportFeedback = nil
        }
    }

    private func exportDiagnosticFile(format: DiagnosticReportFormat) {
        let panel = NSSavePanel()
        panel.title = "Exportar informe de diagnóstico"
        panel.nameFieldStringValue = "macpulse-diagnostico.\(format.fileExtension)"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = format == .json ? [.json] : [.plainText]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let content = appState.generateDiagnosticReport(format: format)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            showFeedback("Exportado")
        } catch {
            showFeedback("Error al guardar")
        }
    }
}
