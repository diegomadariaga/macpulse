import SwiftUI
import MacPulseCore

struct TVAppShortcutEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var tvRemote: TVRemoteController

    @State private var newName: String = ""
    @State private var newURI: String = ""
    @State private var newSymbol: String = "play.tv.fill"
    @State private var newColorHex: String = "#0A84FF"
    @State private var editingShortcut: TVAppShortcut?
    @State private var editName: String = ""
    @State private var editURI: String = ""

    private let symbolOptions = [
        "play.tv.fill", "tv.fill", "film.fill", "play.rectangle.fill",
        "music.note", "sparkles.tv.fill", "waveform", "sportscourt.fill",
        "globe", "gamecontroller.fill", "app.fill"
    ]

    private let colorOptions = [
        "#0A84FF", "#FF0033", "#113CCF", "#6C2BFF", "#FF2D55", "#30D158", "#FF9F0A"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Gestionar accesos directos de apps")
                    .font(.headline)
                Spacer()
                Button("Listo") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }

            if let device = tvRemote.selectedDevice {
                List {
                    ForEach(device.apps) { app in
                        HStack(spacing: 10) {
                            Toggle(
                                isOn: Binding(
                                    get: { app.isEnabled },
                                    set: { _ in tvRemote.toggleAppShortcut(id: app.id) }
                                )
                            ) {
                                EmptyView()
                            }
                            .toggleStyle(.checkbox)
                            .labelsHidden()

                            Image(systemName: app.symbolName)
                                .foregroundStyle(Color(hex: app.accentHex))
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name)
                                    .font(.callout.weight(.medium))
                                Text(app.uri)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Button {
                                editName = app.name
                                editURI = app.uri
                                editingShortcut = app
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Editar nombre o URI")

                            if app.isCustom {
                                Button(role: .destructive) {
                                    tvRemote.removeAppShortcut(id: app.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .help("Eliminar app personalizada")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onMove { source, destination in
                        tvRemote.moveAppShortcuts(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.inset)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Agregar app personalizada")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("Nombre (ej. Movistar TV)", text: $newName)
                        .textFieldStyle(.roundedBorder)
                    TextField("URI / Deep link (ej. https://... o market://...)", text: $newURI)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 10) {
                    Picker("Icono", selection: $newSymbol) {
                        ForEach(symbolOptions, id: \.self) { symbol in
                            Image(systemName: symbol).tag(symbol)
                        }
                    }
                    .frame(width: 110)

                    HStack(spacing: 5) {
                        ForEach(colorOptions, id: \.self) { hex in
                            Button {
                                newColorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: newColorHex == hex ? 1.5 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer()

                    Button("Agregar app") {
                        tvRemote.addCustomAppShortcut(
                            name: newName,
                            uri: newURI,
                            symbolName: newSymbol,
                            accentHex: newColorHex
                        )
                        newName = ""
                        newURI = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || newURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }

                Text(
                    "Tip: Android TV Remote v2 abre apps mediante deep link o URI (por ejemplo `https://www.youtube.com` o `market://launch?id=cl.movistarplay`)."
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 520)
        .sheet(item: $editingShortcut) { shortcut in
            VStack(alignment: .leading, spacing: 12) {
                Text("Editar acceso directo")
                    .font(.headline)
                HStack {
                    Text("Nombre").frame(width: 60, alignment: .trailing)
                    TextField("Nombre", text: $editName).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Text("URI").frame(width: 60, alignment: .trailing)
                    TextField("https://... o market://...", text: $editURI).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Spacer()
                    Button("Cancelar") {
                        editingShortcut = nil
                    }
                    .keyboardShortcut(.cancelAction)
                    Button("Guardar") {
                        var updated = shortcut
                        let trimmedName = editName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedURI = editURI.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedName.isEmpty && !trimmedURI.isEmpty {
                            updated.name = trimmedName
                            updated.uri = trimmedURI
                            tvRemote.updateAppShortcut(updated)
                        }
                        editingShortcut = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || editURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
            .padding(18)
            .frame(width: 420)
        }
    }
}
