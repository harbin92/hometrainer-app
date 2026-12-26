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
                VStack(alignment: .leading, spacing: 2) { Name("Leistung"); Leistung(fahrt: fahrt) }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) { Name("Puls"); Puls(fahrt: fahrt) }
            }
            .padding(18)
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { fahrt in
            DynamicIsland {
                // Gross, wenn man die Dynamic Island gedrückt hält. Neben der Kamera ist nur Platz für die Namen,
                // die Zahlen stehen darunter auf der ganzen Breite.
                DynamicIslandExpandedRegion(.leading) { Name("Leistung").padding(.leading, 8) }
                DynamicIslandExpandedRegion(.trailing) { Name("Puls").padding(.trailing, 8) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack { Leistung(fahrt: fahrt); Spacer(); Puls(fahrt: fahrt) }.padding(.horizontal, 8)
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

    // Wird es doch einmal eng, schrumpft die Zahl, statt mit «…» zu enden.
    func gross() -> some View {
        font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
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

private struct Name: View {
    let name: String
    init(_ name: String) { self.name = name }

    var body: some View {
        Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).accessibilityHidden(true)
    }
}

private struct Leistung: View {
    let fahrt: ActivityViewContext<Fahrtanzeige>

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(fahrt.watt).gross()
            Text("W").font(.headline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Leistung \(fahrt.watt) Watt")
    }
}

private struct Puls: View {
    let fahrt: ActivityViewContext<Fahrtanzeige>

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(fahrt.puls).gross()
            if let schlag = fahrt.herz { Herz(schlag: schlag, groesse: 22) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fahrt.hatPuls ? "Puls \(fahrt.puls)" : "Kein Puls")
    }
}
