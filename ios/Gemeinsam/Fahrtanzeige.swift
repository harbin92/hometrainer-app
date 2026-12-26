import ActivityKit

/// Werte für Dynamic Island und Sperrbildschirm. Die App liefert sie, HometrainerInsel zeichnet sie.
struct Fahrtanzeige: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var watt: Int
        var puls: Int?      // nil: kein Puls erkennbar
        var schlag = false  // wechselt mit jeder Meldung und lässt so das Herz pulsieren
    }
}
