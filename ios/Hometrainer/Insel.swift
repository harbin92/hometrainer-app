import ActivityKit
import UIKit

/// Zeigt Leistung und Puls in der Dynamic Island und auf dem Sperrbildschirm, solange der Hometrainer verbunden ist.
/// Liest die Bluetooth-Pakete selbst, weil iOS die Seite im Hintergrund anhalten kann.
final class Insel {
    private var aktivitaet: Activity<Fahrtanzeige>?
    private var velo: (id: String, watt: Int, puls: Int)?
    private var messer: (id: String, puls: Int, zeit: Date)?
    private var gesendet: (werte: Fahrtanzeige.ContentState, zeit: Date)?
    private var gescheitert = false     // erst beim nächsten Öffnen der App wieder versuchen

    init() {
        // Reste einer früheren Sitzung, zum Beispiel nach einem Absturz
        for alte in Activity<Fahrtanzeige>.activities { Task { await alte.end(nil, dismissalPolicy: .immediate) } }
        let zentrum = NotificationCenter.default
        zentrum.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.gescheitert = false }
        zentrum.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.zeige(sofort: true) }
        zentrum.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.beendeVorSchluss() }
    }

    func paket(_ id: String, _ merkmal: String, _ daten: Data) {
        switch merkmal {
        case "2ad2":
            guard let werte = Self.leseVelodaten([UInt8](daten)) else { return }
            velo = (id, werte.watt, werte.puls)
        case "2a37":
            guard let puls = Self.lesePuls([UInt8](daten)) else { return }
            messer = (id, puls, Date())
        default: return
        }
        zeige(sofort: false)
    }

    func getrennt(_ id: String) {
        if messer?.id == id { messer = nil }
        guard velo?.id == id else { return }
        velo = nil
        gesendet = nil
        guard let alte = aktivitaet else { return }
        aktivitaet = nil
        Task { await alte.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: Anzeige

    // Wie jetztPuls() in index.html: Der Pulsmesser geht vor, sonst gilt der Puls des Hometrainers.
    private var puls: Int? {
        let wert = if let messer { Date().timeIntervalSince(messer.zeit) < 5 ? messer.puls : 0 } else { velo?.puls ?? 0 }
        return wert > 0 ? wert : nil
    }

    private func zeige(sofort: Bool) {
        guard let velo else { return }
        // iOS erlaubt hier keine endlose Animation. Darum bewegt sich das Herz mit jeder Meldung einmal.
        let schlag = gesendet?.werte.schlag ?? false, nun = Date()
        var werte = Fahrtanzeige.ContentState(watt: velo.watt, puls: puls, schlag: schlag)
        let gleich = werte == gesendet?.werte
        werte.schlag.toggle()
        // Bleiben Pakete aus, gelten die Werte nach 15 Sekunden als veraltet.
        let inhalt = ActivityContent(state: werte, staleDate: nun.addingTimeInterval(15))
        let zustand = UIApplication.shared.applicationState

        if let aktivitaet, aktivitaet.activityState == .active || aktivitaet.activityState == .stale {
            // Bei offener App zeigt iOS die Dynamic Island nicht, dann braucht sie keine neuen Werte.
            guard sofort || zustand != .active else { return }
            if !sofort, let gesendet {
                let alter = nun.timeIntervalSince(gesendet.zeit)
                guard alter >= (gleich && werte.puls == nil ? 5 : 1) else { return }
            }
            gesendet = (werte, nun)
            Task { await aktivitaet.update(inhalt) }
        } else if zustand != .background, !gescheitert, ActivityAuthorizationInfo().areActivitiesEnabled {
            // iOS erlaubt den Start nur, solange die App offen ist. Darum entsteht die Anzeige schon beim Verbinden.
            do {
                aktivitaet = try Activity.request(attributes: Fahrtanzeige(), content: inhalt)
                gesendet = (werte, nun)
            } catch {
                gescheitert = true
                print("Dynamic Island nicht möglich:", error)
            }
        }
    }

    // Wird die App weggewischt, bleibt iOS nur ein kurzer Moment zum Aufräumen.
    private func beendeVorSchluss() {
        guard let aktivitaet else { return }
        let fertig = DispatchSemaphore(value: 0)
        Task.detached {
            await aktivitaet.end(nil, dismissalPolicy: .immediate)
            fertig.signal()
        }
        _ = fertig.wait(timeout: .now() + 2)
    }

    // MARK: Pakete

    /// «Indoor Bike Data» (0x2AD2), gleich wie leseVelodaten in index.html.
    static func leseVelodaten(_ b: [UInt8]) -> (watt: Int, puls: Int)? {
        guard b.count >= 2 else { return nil }
        let flags = Int(b[0]) | Int(b[1]) << 8
        func hat(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        var p = 2, rpm = 0, watt = 0, puls = 0
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        if !hat(0) { p += 2 }                   // Tempo, Bit 0 ist umgekehrt
        if hat(1) { p += 2 }                    // Ø Tempo
        if hat(2) { rpm = u16(p); p += 2 }
        if hat(3) { p += 2 }                    // Ø Trittfrequenz
        if hat(4) { p += 3 }                    // Distanz
        if hat(5) { p += 2 }                    // Stufe
        if hat(6) { watt = Int(Int16(truncatingIfNeeded: u16(p))); p += 2 }
        if hat(7) { p += 2 }                    // Ø Leistung
        if hat(8) { p += 5 }                    // Energie
        if hat(9), p < b.count { puls = Int(b[p]) }
        return (rpm > 0 ? max(0, watt) : 0, puls)
    }

    /// «Heart Rate Measurement» (0x2A37). Bit 0: Puls mit zwei statt einem Byte.
    static func lesePuls(_ b: [UInt8]) -> Int? {
        guard b.count >= 2 else { return nil }
        if b[0] & 1 == 0 { return Int(b[1]) }
        return b.count >= 3 ? Int(b[1]) | Int(b[2]) << 8 : nil
    }

    #if DEBUG
    /// Für die Bildschirmfotos der automatischen Prüfung: Im Simulator gibt es kein Bluetooth.
    func probe(mitPuls: Bool) {
        UIApplication.shared.beginBackgroundTask()
        var watt = 150
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            watt = watt >= 199 ? 150 : watt + 1
            // Tempo, Trittfrequenz 80, Distanz, Stufe 4, Leistung, Energie, Puls 0
            self?.paket("velo", "2ad2", Data([0x74, 0x0b, 0, 8, 160, 0, 1, 0, 0, 4, 0, UInt8(watt), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
            if mitPuls { self?.paket("gurt", "2a37", Data([0, 132])) }
        }
    }
    #endif
}
