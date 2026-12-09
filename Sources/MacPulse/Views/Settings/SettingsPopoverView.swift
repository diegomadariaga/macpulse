import SwiftUI
import MacPulseCore

struct SettingsPopoverView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Visible en la barra de menú")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Toggle("Velocidad de red (↓ / ↑)", isOn: $appState.menuBarConfig.showNetwork)
                Toggle("Uso de CPU (%)", isOn: $appState.menuBarConfig.showCPU)
                Toggle("Uso de GPU (%)", isOn: $appState.menuBarConfig.showGPU)
                Toggle("Memoria RAM (%)", isOn: $appState.menuBarConfig.showMemory)
                Toggle("Almacenamiento principal (%)", isOn: $appState.menuBarConfig.showDisk)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.callout)

            Divider()
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Refresco de red")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $appState.networkRefreshInterval) {
                        Text("1 s").tag(1)
                        Text("2 s").tag(2)
                        Text("3 s").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 132)
                }

                Text("Promedio móvil de 3 s y filtro de ruido (< 1 KB/s) en los números; el gráfico sigue en tiempo real.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Con el popover y la ventana cerrados, MacPulse solo muestrea las métricas activas arriba para ahorrar batería.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
