import SwiftUI
import AppKit
import MacPulseCore

enum DiskScannerViewMode: String, CaseIterable, Identifiable {
    case list = "Lista"
    case treemap = "Treemap"
    case both = "Ambos"

    var id: String { rawValue }
}

@MainActor
@Observable
final class DiskScannerUIState {
    var pathStack: [URL] = []
    var visibleLimit: Int = 35
    var viewMode: DiskScannerViewMode = .both
    var pendingTrashNode: DiskNode?
    var trashErrorMessage: String?
}

struct DiskScannerView: View {
    @Bindable var appState: AppState
    @Bindable var uiState: DiskScannerUIState

    private func resolveBreadcrumbs(from root: DiskNode) -> [DiskNode] {
        var crumbs: [DiskNode] = [root]
        var cursor = root
        for nextURL in uiState.pathStack {
            if let match = cursor.children.first(where: { $0.url == nextURL }) {
                crumbs.append(match)
                cursor = match
            } else {
                break
            }
        }
        return crumbs
    }

    private func zoomInto(_ child: DiskNode) {
        let canDrillInto = child.isDirectory && (!child.children.isEmpty || child.itemCount > 0 || child.sizeBytes > 0)
        guard canDrillInto else { return }
        uiState.pathStack.append(child.url)
        uiState.visibleLimit = 35
        if child.children.isEmpty {
            appState.drillDownScannedDirectory(at: child.url)
        }
    }

    var body: some View {
        MetricCard(
            title: "Escáner de carpetas grandes (bajo demanda)",
            systemImage: "magnifyingglass.circle.fill",
            accent: .orange,
            trailingText: appState.scanResult.map { String(format: "%.1fs", $0.durationSeconds) }
        ) {
            // Controles de escaneo + selector de vista
            HStack(spacing: 10) {
                Button {
                    uiState.pathStack.removeAll()
                    uiState.visibleLimit = 35
                    appState.startDiskScan(at: FileManager.default.homeDirectoryForCurrentUser)
                } label: {
                    Label("Escanear carpeta de usuario (~)", systemImage: "house")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(appState.isScanning)

                Button {
                    chooseFolderAndScan()
                } label: {
                    Label("Elegir carpeta o volumen...", systemImage: "folder.badge.questionmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(appState.isScanning)

                if appState.isScanning {
                    Button("Cancelar", role: .destructive) {
                        appState.cancelDiskScan()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                if appState.scanResult != nil {
                    Picker("Vista", selection: $uiState.viewMode) {
                        ForEach(DiskScannerViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 190)
                }
            }

            // Progreso en vivo
            if appState.isScanning, let progress = appState.scanProgress {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Escaneando \(progress.scannedItems) elementos · \(Formatting.diskBytes(progress.scannedBytes))")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                    Text(progress.currentPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.vertical, 6)
            } else if let err = appState.scanError {
                Text("Error al escanear: \(err)")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if let result = appState.scanResult {
                let crumbs = resolveBreadcrumbs(from: result.root)
                let node = crumbs.last ?? result.root
                // Breadcrumbs
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(crumbs.enumerated()), id: \.element.id) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            Button {
                                if idx == 0 {
                                    uiState.pathStack.removeAll()
                                } else {
                                    uiState.pathStack = Array(uiState.pathStack.prefix(idx))
                                }
                                uiState.visibleLimit = 35
                            } label: {
                                Text(crumb.name)
                                    .font(.system(size: 11.5, weight: idx == crumbs.count - 1 ? .semibold : .regular))
                                    .foregroundStyle(idx == crumbs.count - 1 ? .primary : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 2)

                HStack {
                    Text("Total en esta carpeta: \(Formatting.diskBytes(node.sizeBytes))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if result.skippedProtectedCount > 0 {
                        Text("\(result.skippedProtectedCount) ruta(s) protegidas omitidas por permisos de macOS")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Divider()

                if node.children.isEmpty {
                    if appState.drillingDownURL == node.url {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Analizando subcarpeta…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    } else {
                        Text("No hay subelementos detallados en este nivel.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                } else {
                    // Mapa visual Treemap interactivo en Canvas
                    if uiState.viewMode == .treemap || uiState.viewMode == .both {
                        DiskTreemapView(
                            nodes: node.children,
                            parentSizeBytes: node.sizeBytes,
                            onZoomDirectory: { zoomInto($0) },
                            onRevealInFinder: { appState.openInFinder($0.url) },
                            onRequestTrash: { uiState.pendingTrashNode = $0 }
                        )
                        .padding(.bottom, uiState.viewMode == .both ? 8 : 0)
                    }

                    // Vista de lista detallada
                    if uiState.viewMode == .list || uiState.viewMode == .both {
                        VStack(spacing: 6) {
                            let parentSize = max(1.0, Double(node.sizeBytes))
                            let visibleChildren = Array(node.children.prefix(uiState.visibleLimit))
                            let hiddenCount = max(0, node.children.count - visibleChildren.count)
                            let shownBytes = visibleChildren.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
                            let remainingBytes = node.sizeBytes > shownBytes ? (node.sizeBytes - shownBytes) : 0

                            ForEach(visibleChildren) { child in
                                let share = min(1.0, Double(child.sizeBytes) / parentSize)
                                let canDrillInto =
                                    child.isDirectory && (!child.children.isEmpty || child.itemCount > 0 || child.sizeBytes > 0)
                                HStack(spacing: 10) {
                                    Image(systemName: child.isDirectory ? "folder.fill" : "doc.fill")
                                        .foregroundStyle(child.isDirectory ? .blue : .secondary)
                                        .frame(width: 16)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 4) {
                                            Text(child.name)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            if canDrillInto {
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .foregroundStyle(.tertiary)
                                            }
                                            Spacer()
                                            Text(Formatting.diskBytes(child.sizeBytes))
                                                .font(.system(size: 12, weight: .semibold))
                                                .monospacedDigit()
                                        }

                                        Canvas { context, size in
                                            let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
                                            context.fill(bg, with: .color(Color.primary.opacity(0.07)))
                                            let fillWidth = max(3, size.width * CGFloat(share))
                                            let fg = Path(
                                                roundedRect: CGRect(x: 0, y: 0, width: fillWidth, height: size.height),
                                                cornerRadius: size.height / 2)
                                            context.fill(
                                                fg,
                                                with: .color(child.isDirectory ? Color.orange.opacity(0.75) : Color.secondary.opacity(0.5)))
                                        }
                                        .frame(height: 4)
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        zoomInto(child)
                                    }

                                    Button {
                                        appState.openInFinder(child.url)
                                    } label: {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Mostrar en Finder")

                                    Button(role: .destructive) {
                                        uiState.pendingTrashNode = child
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Mover a la Papelera")
                                }
                                .padding(.vertical, 3)
                            }

                            if remainingBytes > 0 {
                                let share = min(1.0, Double(remainingBytes) / parentSize)
                                HStack(spacing: 10) {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 16)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(
                                                hiddenCount > 0
                                                    ? "Otros \(hiddenCount)+ elementos no mostrados"
                                                    : "Resto de archivos menores"
                                            )
                                            .font(.system(size: 12, weight: .regular))
                                            .foregroundStyle(.secondary)
                                            Spacer()
                                            Text(Formatting.diskBytes(remainingBytes))
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                        }

                                        Canvas { context, size in
                                            let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
                                            context.fill(bg, with: .color(Color.primary.opacity(0.05)))
                                            let fillWidth = max(3, size.width * CGFloat(share))
                                            let fg = Path(
                                                roundedRect: CGRect(x: 0, y: 0, width: fillWidth, height: size.height),
                                                cornerRadius: size.height / 2)
                                            context.fill(fg, with: .color(Color.secondary.opacity(0.28)))
                                        }
                                        .frame(height: 4)
                                    }
                                }
                                .padding(.vertical, 3)
                            }

                            if hiddenCount > 0 {
                                HStack {
                                    Button("Mostrar todos (\(node.children.count))") {
                                        uiState.visibleLimit = node.children.count
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    Spacer()
                                }
                                .padding(.top, 2)
                            }
                        }
                    }
                }
            } else {
                Text(
                    "Ejecuta un escaneo bajo demanda para identificar las carpetas y archivos que más espacio ocupan. Nunca corre en segundo plano."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        }
        .alert(
            "¿Mover a la Papelera?",
            isPresented: Binding(
                get: { uiState.pendingTrashNode != nil },
                set: { if !$0 { uiState.pendingTrashNode = nil } }
            ),
            presenting: uiState.pendingTrashNode
        ) { node in
            Button("Cancelar", role: .cancel) {
                uiState.pendingTrashNode = nil
            }
            Button("Mover a la Papelera", role: .destructive) {
                do {
                    try appState.trashScannedNode(node)
                } catch {
                    uiState.trashErrorMessage = error.localizedDescription
                }
                uiState.pendingTrashNode = nil
            }
        } message: { node in
            Text(
                "Se moverá «\(node.name)» (\(Formatting.diskBytes(node.sizeBytes))) a la Papelera de macOS. Podrás restaurarlo desde allí si lo necesitas."
            )
        }
        .alert(
            "No se pudo mover a la Papelera",
            isPresented: Binding(
                get: { uiState.trashErrorMessage != nil },
                set: { if !$0 { uiState.trashErrorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {
                uiState.trashErrorMessage = nil
            }
        } message: {
            Text(uiState.trashErrorMessage ?? "")
        }
    }

    private func chooseFolderAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Escanear"
        panel.message = "Selecciona una carpeta o volumen para analizar su espacio"
        if panel.runModal() == .OK, let url = panel.url {
            uiState.pathStack.removeAll()
            uiState.visibleLimit = 35
            appState.startDiskScan(at: url)
        }
    }
}

private struct DiskTreemapView: View {
    let nodes: [DiskNode]
    let parentSizeBytes: UInt64
    let onZoomDirectory: (DiskNode) -> Void
    let onRevealInFinder: (DiskNode) -> Void
    let onRequestTrash: (DiskNode) -> Void

    @State private var hoveredTileID: URL?
    @State private var cachedSize: CGSize = .zero

    private static let folderPalette: [Color] = [
        .orange, .blue, .teal, .indigo, .purple, .pink, .mint, .cyan
    ]

    private func tileColor(for tile: TreemapTile) -> Color {
        if tile.node.isDirectory {
            return Self.folderPalette[tile.colorIndex % Self.folderPalette.count]
        }
        return Color.secondary
    }

    var body: some View {
        let tiles = TreemapLayout.layout(
            nodes: nodes,
            in: CGRect(origin: .zero, size: cachedSize.width > 1 ? cachedSize : CGSize(width: 640, height: 220)),
            maxTiles: 30
        )
        let hoveredTile = tiles.first(where: { $0.id == hoveredTileID })

        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let liveTiles = TreemapLayout.layout(
                    nodes: nodes,
                    in: CGRect(origin: .zero, size: geo.size),
                    maxTiles: 30
                )

                Canvas { context, _ in
                    for tile in liveTiles {
                        let insetRect = tile.rect.insetBy(dx: 1.5, dy: 1.5)
                        guard insetRect.width > 1, insetRect.height > 1 else { continue }
                        let isHovered = (tile.id == hoveredTileID)
                        let baseColor = tileColor(for: tile)
                        let path = Path(roundedRect: insetRect, cornerRadius: 5)
                        context.fill(path, with: .color(baseColor.opacity(isHovered ? 0.88 : (tile.node.isDirectory ? 0.62 : 0.36))))
                        context.stroke(
                            path,
                            with: .color(isHovered ? Color.white.opacity(0.9) : Color.primary.opacity(0.14)),
                            lineWidth: isHovered ? 1.5 : 0.8
                        )

                        if insetRect.width >= 58 && insetRect.height >= 28 {
                            let labelText = Text(tile.node.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                            let resolvedLabel = context.resolve(labelText)
                            let textRect = CGRect(
                                x: insetRect.minX + 6,
                                y: insetRect.minY + 5,
                                width: insetRect.width - 12,
                                height: 15
                            )
                            context.drawLayer { layer in
                                layer.clip(to: Path(textRect))
                                layer.draw(resolvedLabel, at: CGPoint(x: textRect.minX, y: textRect.minY), anchor: .topLeading)
                            }

                            if insetRect.height >= 44 {
                                let sizeText = Text(Formatting.diskBytes(tile.node.sizeBytes))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.88))
                                let resolvedSize = context.resolve(sizeText)
                                let sizeRect = CGRect(
                                    x: insetRect.minX + 6,
                                    y: insetRect.minY + 21,
                                    width: insetRect.width - 12,
                                    height: 14
                                )
                                context.drawLayer { layer in
                                    layer.clip(to: Path(sizeRect))
                                    layer.draw(resolvedSize, at: CGPoint(x: sizeRect.minX, y: sizeRect.minY), anchor: .topLeading)
                                }
                            }
                        }
                    }
                }
                .onAppear { cachedSize = geo.size }
                .onChange(of: geo.size) { _, newSize in cachedSize = newSize }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hoveredTileID = liveTiles.first(where: { $0.rect.contains(location) })?.id
                    case .ended:
                        hoveredTileID = nil
                    }
                }
                .onTapGesture { location in
                    if let hit = liveTiles.first(where: { $0.rect.contains(location) }), hit.node.isDirectory {
                        onZoomDirectory(hit.node)
                    }
                }
                .contextMenu {
                    if let active = hoveredTile {
                        if active.node.isDirectory {
                            Button {
                                onZoomDirectory(active.node)
                            } label: {
                                Label("Explorar «\(active.node.name)»", systemImage: "arrow.down.right.circle")
                            }
                        }
                        Button {
                            onRevealInFinder(active.node)
                        } label: {
                            Label("Mostrar en Finder", systemImage: "folder")
                        }
                        Button(role: .destructive) {
                            onRequestTrash(active.node)
                        } label: {
                            Label("Mover a la Papelera", systemImage: "trash")
                        }
                    }
                }
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            // Barra de inspección del bloque bajo el cursor
            HStack(spacing: 8) {
                if let hovered = hoveredTile {
                    let pct = parentSizeBytes > 0 ? (Double(hovered.node.sizeBytes) / Double(parentSizeBytes)) * 100.0 : 0
                    Image(systemName: hovered.node.isDirectory ? "folder.fill" : "doc.fill")
                        .font(.caption)
                        .foregroundStyle(tileColor(for: hovered))
                    Text(hovered.node.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("· \(Formatting.diskBytes(hovered.node.sizeBytes)) (\(Formatting.percent(pct, decimals: 1)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if hovered.node.isDirectory {
                        Text("Clic para explorar")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    Text("Pasa el cursor sobre un bloque para inspeccionar · Clic en una carpeta para hacer zoom")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
            }
            .frame(height: 16)
        }
    }
}
