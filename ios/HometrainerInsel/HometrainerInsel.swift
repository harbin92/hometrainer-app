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
                Grosswert(name: "Leistung", wert: fahrt.watt, einheit: "W", seite: .leading)
                Spacer()
                Grosswert(name: "Puls", wert: fahrt.puls, einheit: fahrt.hatPuls ? "/min" : "", seite: .trailing)
            }
            .padding(18)
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { fahrt in
            DynamicIsland {
                // Gross, wenn man die Dynamic Island gedrückt hält
                DynamicIslandExpandedRegion(.leading) {
                    Grosswert(name: "Leistung", wert: fahrt.watt, einheit: "W", seite: .leading).padding(.leading, 8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Grosswert(name: "Puls", wert: fahrt.puls, einheit: fahrt.hatPuls ? "/min" : "", seite: .trailing).padding(.trailing, 8)
                }
            } compactLeading: {
                Text(fahrt.watt + " W").kompakt().accessibilityLabel("Leistung \(fahrt.watt) Watt")
            } compactTrailing: {
                Text(fahrt.puls).kompakt().accessibilityLabel(fahrt.hatPuls ? "Puls \(fahrt.puls)" : "Kein Puls")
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
    var puls: String { hatPuls ? String(state.puls ?? 0) : "<3" }
}

private extension Text {
    func kompakt() -> some View {
        font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
}

private struct Grosswert: View {
    let name: String, wert: String, einheit: String, seite: HorizontalAlignment

    var body: some View {
        VStack(alignment: seite, spacing: 2) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(wert).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                Text(einheit).font(.headline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
