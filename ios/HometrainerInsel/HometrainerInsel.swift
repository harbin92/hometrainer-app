import SwiftUI
import WidgetKit

@main
struct HometrainerInsel: WidgetBundle {
    var body: some Widget { Fahrtaktivitaet() }
}

struct Fahrtaktivitaet: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Fahrtanzeige.self) { fahrt in
            // Sperrbildschirm, auch auf iPhones ohne Dynamic Island und auf dem iPad
            HStack(alignment: .bottom) {
                Grosswert(name: "Leistung", wert: fahrt.watt, einheit: "W", herz: nil, seite: .leading)
                Spacer()
                Grosswert(name: "Puls", wert: fahrt.puls, einheit: "", herz: fahrt.herz, seite: .trailing)
            }
            .padding(18)
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { fahrt in
            DynamicIsland {
                // Gross, wenn man die Dynamic Island gedrückt hält
                DynamicIslandExpandedRegion(.leading) {
                    Grosswert(name: "Leistung", wert: fahrt.watt, einheit: "W", herz: nil, seite: .leading).padding(.leading, 8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Grosswert(name: "Puls", wert: fahrt.puls, einheit: "", herz: fahrt.herz, seite: .trailing).padding(.trailing, 8)
                }
            } compactLeading: {
                Text(fahrt.watt + " W").kompakt().accessibilityLabel("Leistung \(fahrt.watt) Watt")
            } compactTrailing: {
                HStack(spacing: 3) {
                    Text(fahrt.puls).kompakt()
                    if let schlag = fahrt.herz { Herz(schlag: schlag, groesse: 11) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(fahrt.hatPuls ? "Puls \(fahrt.puls)" : "Kein Puls")
            } minimal: {
                // Nur so viel Platz, wenn gleichzeitig eine andere App die Dynamic Island braucht
                Text(fahrt.watt).kompakt().accessibilityLabel("Leistung \(fahrt.watt) Watt")
            }
        }
    }
}

private extension ActivityViewContext<Fahrtanzeige> {
    // Kommen keine neuen Werte mehr, sollen keine alten stehen bleiben.
    var watt: String { isStale ? "–" : String(state.watt) }
    var hatPuls: Bool { !isStale && state.puls != nil }
    var herz: Bool? { hatPuls ? state.schlag : nil }
    var puls: String { hatPuls ? String(state.puls ?? 0) : "<3" }
}

private extension Text {
    func kompakt() -> some View {
        font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Springt bei jedem Wechsel von «schlag» zwischen klein und gross.
private struct Herz: View {
    let schlag: Bool, groesse: CGFloat

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: groesse))
            .foregroundStyle(Color(red: 240 / 255, green: 52 / 255, blue: 60 / 255))   // --akzent in index.html
            .scaleEffect(schlag ? 1 : 0.7)
            .animation(.spring(response: 0.35, dampingFraction: 0.4), value: schlag)
            .accessibilityHidden(true)
    }
}

private struct Grosswert: View {
    let name: String, wert: String, einheit: String, herz: Bool?, seite: HorizontalAlignment

    var body: some View {
        VStack(alignment: seite, spacing: 2) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(wert).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                if !einheit.isEmpty { Text(einheit).font(.headline).foregroundStyle(.secondary) }
                if let herz { Herz(schlag: herz, groesse: 22) }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
