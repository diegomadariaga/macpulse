import AppKit
import SwiftUI
import MacPulseCore

@MainActor
private final class ProcessIconCache {
    static let shared = ProcessIconCache()
    private var cache: [String: NSImage] = [:]
    private let defaultIcon: NSImage = {
        let img = NSWorkspace.shared.icon(forFile: "/bin/sh")
        img.size = NSSize(width: 16, height: 16)
        return img
    }()

    func icon(for pid: Int32, bundlePath: String?, executablePath: String?) -> NSImage {
        let key = bundlePath ?? executablePath ?? "pid:\(pid)"
        if let existing = cache[key] {
            return existing
        }

        let resolved: NSImage
        if let bundlePath, FileManager.default.fileExists(atPath: bundlePath) {
            resolved = NSWorkspace.shared.icon(forFile: bundlePath)
        } else if let runningIcon = NSRunningApplication(processIdentifier: pid)?.icon {
            resolved = runningIcon
        } else if let executablePath, FileManager.default.fileExists(atPath: executablePath) {
            resolved = NSWorkspace.shared.icon(forFile: executablePath)
        } else {
            return defaultIcon
        }

        let copy = (resolved.copy() as? NSImage) ?? resolved
        copy.size = NSSize(width: 16, height: 16)
        if cache.count > 256 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = copy
        return copy
    }
}

struct ProcessExplorerCard: View {
    let appState: AppState
    let sortBy: ProcessSortMetric

    @State private var searchQuery: String = ""
    @State private var groupByApplication: Bool = false
    @State private var expandedGroupIDs: Set<String> = []
    @State private var pendingAction: PendingTermination?
    @State private var actionErrorMessage: String?

    private struct PendingTermination: Identifiable {
        let id = UUID()
        let process: ProcessSample
        let signal: ProcessTerminationSignal
    }

    private var rawProcesses: [ProcessSample] {
        sortBy == .cpu ? appState.topCPUProcesses : appState.topMemoryProcesses
    }

    private var filteredProcesses: [ProcessSample] {
        ProcessGrouping.filter(rawProcesses, query: searchQuery)
    }

    private var groupedProcesses: [ProcessGroup] {
        ProcessGrouping.group(filteredProcesses, sortBy: sortBy)
    }

    private var cardTitle: String {
        sortBy == .cpu ? "Top procesos por CPU" : "Top procesos por memoria RAM"
    }

    private var cardIcon: String {
        sortBy == .cpu ? "list.number" : "list.bullet.rectangle"
    }

    private var accentColor: Color {
        sortBy == .cpu ? .indigo : .teal
    }

    var body: some View {
        MetricCard(
            title: cardTitle,
            systemImage: cardIcon,
            accent: accentColor,
            trailingText: groupByApplication
                ? "\(groupedProcesses.count) app(s)"
                : "\(filteredProcesses.count) proceso(s)"
        ) {
            // Barra de búsqueda y modo agrupación
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Buscar proceso, app o PID…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Toggle(isOn: $groupByApplication) {
                    Label("Agrupar por app", systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Consolida procesos hijos y helpers (ej. Chrome/Edge/Electron) bajo su aplicación principal")
            }

            if rawProcesses.isEmpty {
                Text("Recopilando procesos...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else if filteredProcesses.isEmpty {
                Text("No hay procesos que coincidan con «\(searchQuery)».")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 4) {
                    tableHeader
                    Divider()

                    if groupByApplication {
                        ForEach(groupedProcesses.prefix(20)) { group in
                            groupRow(group)
                        }
                    } else {
                        ForEach(filteredProcesses.prefix(20)) { proc in
                            processRow(proc, indented: false)
                        }
                    }
                }
            }
        }
        .alert(
            pendingAction?.signal == .forceKill ? "¿Forzar salida del proceso?" : "¿Terminar proceso?",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            presenting: pendingAction
        ) { action in
            Button("Cancelar", role: .cancel) {
                pendingAction = nil
            }
            Button(action.signal == .forceKill ? "Forzar salida" : "Terminar", role: .destructive) {
                let result = appState.terminateProcess(pid: action.process.pid, signal: action.signal)
                if case .failure(let error) = result {
                    actionErrorMessage = error.localizedDescription
                }
                pendingAction = nil
            }
        } message: { action in
            Text(
                "Se enviará \(action.signal.displayName) a «\(action.process.name)» (PID \(action.process.pid)). Los cambios no guardados podrían perderse."
            )
        }
        .alert(
            "No se pudo finalizar el proceso",
            isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { if !$0 { actionErrorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {
                actionErrorMessage = nil
            }
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 8) {
            Text(groupByApplication ? "Aplicación / Proceso" : "Proceso")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(groupByApplication ? "PID / N" : "PID")
                .frame(width: 66, alignment: .trailing)
            if sortBy == .cpu {
                Text("CPU").frame(width: 72, alignment: .trailing)
                Text("RAM").frame(width: 84, alignment: .trailing)
            } else {
                Text("RAM").frame(width: 84, alignment: .trailing)
                Text("CPU").frame(width: 72, alignment: .trailing)
            }
            Spacer().frame(width: 22)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func groupRow(_ group: ProcessGroup) -> some View {
        let isSingle = group.processCount == 1
        let isExpanded = expandedGroupIDs.contains(group.id)
        let icon = ProcessIconCache.shared.icon(
            for: group.representativePID,
            bundlePath: group.bundlePath,
            executablePath: group.representativePath
        )

        VStack(spacing: 2) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    if !isSingle {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 10)
                    } else {
                        Spacer().frame(width: 10)
                    }

                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 16, height: 16)

                    Text(group.displayName)
                        .fontWeight(isSingle ? .regular : .medium)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if !isSingle {
                        Text("\(group.processCount)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isSingle else { return }
                    if isExpanded {
                        expandedGroupIDs.remove(group.id)
                    } else {
                        expandedGroupIDs.insert(group.id)
                    }
                }

                Text(isSingle ? "\(group.representativePID)" : "\(group.processCount) proc.")
                    .foregroundStyle(.secondary)
                    .frame(width: 66, alignment: .trailing)

                if sortBy == .cpu {
                    Text(String(format: "%.1f%%", group.totalCPUPercent))
                        .fontWeight(.semibold)
                        .foregroundStyle(group.totalCPUPercent > 50 ? .orange : .primary)
                        .frame(width: 72, alignment: .trailing)
                    Text(Formatting.memoryBytes(group.totalMemoryBytes))
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .trailing)
                } else {
                    Text(Formatting.memoryBytes(group.totalMemoryBytes))
                        .fontWeight(.semibold)
                        .frame(width: 84, alignment: .trailing)
                    Text(String(format: "%.1f%%", group.totalCPUPercent))
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .trailing)
                }

                if let singleProc = isSingle ? group.processes.first : nil {
                    processActionMenu(for: singleProc)
                } else if let repPath = group.representativePath {
                    Menu {
                        Button {
                            appState.openInFinder(URL(fileURLWithPath: repPath))
                        } label: {
                            Label("Mostrar app en Finder", systemImage: "folder")
                        }
                        Button {
                            appState.copyToClipboard(repPath)
                        } label: {
                            Label("Copiar ruta", systemImage: "doc.on.doc")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 22)
                } else {
                    Spacer().frame(width: 22)
                }
            }
            .font(.system(size: 12))
            .monospacedDigit()
            .padding(.vertical, 3)
            .help(group.representativePath ?? group.displayName)
            .contextMenu {
                if let singleProc = isSingle ? group.processes.first : nil {
                    processContextItems(for: singleProc)
                } else if let repPath = group.representativePath {
                    Button {
                        appState.openInFinder(URL(fileURLWithPath: repPath))
                    } label: {
                        Label("Mostrar app en Finder", systemImage: "folder")
                    }
                    Button {
                        appState.copyToClipboard(repPath)
                    } label: {
                        Label("Copiar ruta", systemImage: "doc.on.doc")
                    }
                }
            }

            if !isSingle && isExpanded {
                VStack(spacing: 2) {
                    ForEach(group.processes) { child in
                        processRow(child, indented: true)
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 6)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    private func processRow(_ proc: ProcessSample, indented: Bool) -> some View {
        let icon = ProcessIconCache.shared.icon(
            for: proc.pid,
            bundlePath: proc.bundlePath,
            executablePath: proc.path
        )

        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                if indented {
                    Spacer().frame(width: 14)
                }
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: indented ? 14 : 16, height: indented ? 14 : 16)
                Text(proc.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(indented ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("\(proc.pid)")
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .trailing)

            if sortBy == .cpu {
                Text(String(format: "%.1f%%", proc.cpuPercent))
                    .fontWeight(indented ? .medium : .semibold)
                    .foregroundStyle(proc.cpuPercent > 50 ? .orange : (indented ? .secondary : .primary))
                    .frame(width: 72, alignment: .trailing)
                Text(Formatting.memoryBytes(proc.memoryBytes))
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .trailing)
            } else {
                Text(Formatting.memoryBytes(proc.memoryBytes))
                    .fontWeight(indented ? .medium : .semibold)
                    .foregroundStyle(indented ? .secondary : .primary)
                    .frame(width: 84, alignment: .trailing)
                Text(String(format: "%.1f%%", proc.cpuPercent))
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing)
            }

            processActionMenu(for: proc)
        }
        .font(.system(size: indented ? 11.5 : 12))
        .monospacedDigit()
        .padding(.vertical, 2)
        .help(proc.path ?? proc.name)
        .contextMenu {
            processContextItems(for: proc)
        }
    }

    private func processActionMenu(for proc: ProcessSample) -> some View {
        Menu {
            processContextItems(for: proc)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 22)
    }

    @ViewBuilder
    private func processContextItems(for proc: ProcessSample) -> some View {
        if let path = proc.path, !path.isEmpty {
            Button {
                appState.openInFinder(URL(fileURLWithPath: path))
            } label: {
                Label("Mostrar ejecutable en Finder", systemImage: "folder")
            }
        }

        Button {
            appState.copyToClipboard("\(proc.pid)")
        } label: {
            Label("Copiar PID (\(proc.pid))", systemImage: "number")
        }

        if let path = proc.path, !path.isEmpty {
            Button {
                appState.copyToClipboard(path)
            } label: {
                Label("Copiar ruta", systemImage: "doc.on.doc")
            }
        }

        if appState.allowProcessTermination {
            Divider()
            Button(role: .destructive) {
                pendingAction = PendingTermination(process: proc, signal: .terminate)
            } label: {
                Label("Terminar (SIGTERM)", systemImage: "xmark.circle")
            }

            Button(role: .destructive) {
                pendingAction = PendingTermination(process: proc, signal: .forceKill)
            } label: {
                Label("Forzar salida (SIGKILL)", systemImage: "bolt.slash.circle")
            }
        }
    }
}
