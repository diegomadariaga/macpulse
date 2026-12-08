import SwiftUI
import MacPulseCore

struct DetailWindowView: View {
    @Bindable var appState: AppState
    @Bindable var windowState: DetailWindowState

    var body: some View {
        NavigationSplitView {
            List(DetailTab.allCases, selection: $windowState.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.systemImage)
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
                        Text("En vivo · 1 Hz")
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
                        OverviewTabView(appState: appState, onSelectTab: { windowState.selectedTab = $0 })
                    case .network:
                        NetworkTabView(appState: appState)
                    case .compute:
                        ComputeTabView(appState: appState)
                    case .memory:
                        MemoryTabView(appState: appState)
                    case .storage:
                        StorageTabView(
                            appState: appState,
                            uiState: windowState.storageUIState,
                            scannerUIState: windowState.scannerUIState
                        )
                    }
                }
                .padding(20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 780, minHeight: 540)
        .onAppear {
            syncProcessSampling(for: windowState.selectedTab)
        }
        .onChange(of: windowState.selectedTab) { _, newTab in
            syncProcessSampling(for: newTab)
        }
        .onDisappear {
            appState.needsProcessSampling = false
        }
    }

    private func syncProcessSampling(for tab: DetailTab) {
        appState.needsProcessSampling = (tab == .compute || tab == .memory)
    }
}
