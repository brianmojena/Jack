import JackCore
import SwiftUI

/// Normal New: en vez de la franja de pestañas, una barra fina con «proyecto / agente» y, a la derecha,
/// los avisos que antes vivían en la barra de estado (solo se dibujan cuando hay algo) y los interruptores de paneles.
struct FreshTopBar<Trailing: View>: View {
    let project: String
    let title: String
    let sidebarVisible: Bool
    let onShowSidebar: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            if !sidebarVisible {
                // Sitio para los semáforos y el botón que devuelve la barra lateral.
                Color.clear.frame(width: 76).background(WindowDragArea())
                StripIconButton(symbol: "sidebar.left", help: "Mostrar la barra lateral (⌃⌘S)", action: onShowSidebar)
            }
            HStack(spacing: 6) {
                if !project.isEmpty {
                    Text(project).foregroundStyle(JackPalette.muted)
                    Text("/").foregroundStyle(JackPalette.faint)
                }
                Text(title).fontWeight(.medium).foregroundStyle(JackPalette.primaryText)
            }
            .font(.system(size: 12.5)).lineLimit(1)
            .padding(.leading, sidebarVisible ? 14 : 4)
            Spacer(minLength: 8).background(WindowDragArea())
            trailing
        }
        .font(.system(size: 11)).foregroundStyle(JackPalette.muted)
        .padding(.trailing, 6)
        .frame(height: JackMetrics.stripHeight)
        .jackSurface(.canvas)
    }
}

/// Pie de la barra lateral de Normal New: la cuota de cada proveedor en una línea fina; al pulsar, el detalle.
struct FreshQuotaFooter: View {
    let usage: [ChatProvider: ProviderUsage]
    let refreshing: Bool
    let refresh: () -> Void
    @State private var showing = false

    var body: some View {
        let providers = ChatProvider.allCases.filter { !(usage[$0]?.windows.isEmpty ?? true) }
        Button { showing.toggle() } label: {
            VStack(spacing: 7) {
                if providers.isEmpty {
                    Label("Uso y límites", systemImage: "gauge.with.dots.needle.33percent").font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(providers) { provider in row(provider, usage[provider]?.windows ?? []) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(JackPalette.faint)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(JackPalette.hairline).frame(height: 1) }
        .help("Uso y límites de cada proveedor")
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            ProviderUsageView(usage: usage, refreshing: refreshing, refresh: refresh, showsUsed: true)
        }
    }

    private func row(_ provider: ChatProvider, _ windows: [UsageWindow]) -> some View {
        // La ventana de 5 h es la que se agota antes; si el proveedor no la tiene, la primera que informe.
        let window = windows.first { $0.id == "five_hour" || $0.title.localizedCaseInsensitiveContains("5 h") } ?? windows.first
        let used = min(100, max(0, window?.usedPercent ?? 0))
        let tint: Color = used >= 90 ? JackPalette.red : used >= 70 ? JackPalette.amber : JackPalette.muted
        return HStack(spacing: 8) {
            ProviderMark(provider: provider, size: 11)
            Text(provider.title).font(.system(size: 11)).frame(width: 78, alignment: .leading).lineLimit(1)
            Capsule().fill(JackPalette.panelStrong).frame(height: 3)
                .overlay(alignment: .leading) { GeometryReader { Capsule().fill(tint).frame(width: $0.size.width * used / 100) } }
            Text("\(Int(used.rounded())) %").font(.system(size: 11).monospacedDigit()).frame(width: 34, alignment: .trailing)
        }
    }
}
