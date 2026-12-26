import SwiftUI
import WebKit

@main
struct HometrainerApp: App {
    var body: some Scene {
        WindowGroup {
            Webseite()
                .ignoresSafeArea()                 // bis an alle Ränder
                .persistentSystemOverlays(.hidden) // Balken unten beim Training ausblenden
        }
    }
}

struct Webseite: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebseiteController { WebseiteController() }
    func updateUIViewController(_ controller: WebseiteController, context: Context) {}
}

/// Zeigt index.html aus der App und verbindet die Seite mit Bluetooth und Speicher.
final class WebseiteController: UIViewController, WKScriptMessageHandlerWithReply, WKNavigationDelegate, UITabBarDelegate {
    private static let speicherName = "seitendaten"
    private let bluetooth = Bluetooth()
    private var web: WKWebView!
    private var wartend: [[Any]] = []       // Bluetooth-Meldungen für die Seite
    private var seiteBeschaeftigt = false
    /// Die Tab Bar von iOS. Ab iOS 26 zeichnet das System sie von selbst als Liquid Glass.
    private let leiste = UITabBar()
    /// Name in index.html, Beschriftung und Symbol.
    private static let reiter = [("training", "Training", "gauge.with.dots.needle.50percent"), ("intervalle", "Intervalle", "chart.bar.fill"),
                                 ("fahrten", "Fahrten", "list.bullet"), ("einstellungen", "Einstellungen", "gearshape.fill")]

    override func viewDidLoad() {
        super.viewDidLoad()
        // Gleiche Farben wie --grund in index.html, damit beim Start nichts aufblitzt.
        let grund = UIColor { $0.userInterfaceStyle == .dark ? .black : UIColor(red: 241 / 255, green: 241 / 255, blue: 243 / 255, alpha: 1) }
        view.backgroundColor = grund

        let einstellungen = WKWebViewConfiguration()
        einstellungen.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "app")
        web = WKWebView(frame: view.bounds, configuration: einstellungen)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.isOpaque = false
        web.backgroundColor = grund
        web.scrollView.backgroundColor = grund
        // Den Abstand zu Kamera und Rand macht das CSS der Seite selbst (safe-area-inset).
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.alwaysBounceVertical = false
        web.navigationDelegate = self
        view.addSubview(web)
        baueLeiste()

        bluetooth.fenster = self
        bluetooth.anSeite = { [weak self] funktion, werte in self?.melde(funktion, werte) }
        lade()
    }

    // MARK: Tab Bar

    private func baueLeiste() {
        leiste.items = Self.reiter.enumerated().map { nummer, r in
            UITabBarItem(title: r.1, image: UIImage(systemName: r.2) ?? UIImage(systemName: "bicycle"), tag: nummer)
        }
        leiste.selectedItem = leiste.items?.first
        leiste.tintColor = .label
        leiste.delegate = self
        leiste.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(leiste)
        NSLayoutConstraint.activate([
            leiste.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            leiste.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            leiste.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        rufe("reiter", [Self.reiter[item.tag].0])
    }

    /// Die Seite hält unten so viel Platz frei, wie die Leiste braucht.
    private func meldeLeiste() {
        rufe("leiste", ["\(Int(leiste.frame.height.rounded(.up)) + 8)"])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        meldeLeiste()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        faerbe()
    }

    /// Übernimmt die Wahl «Darstellung» der Seite, damit auch Leiste und Uhrzeit dazu passen.
    private func faerbe() {
        let daten = UserDefaults.standard.dictionary(forKey: Self.speicherName) as? [String: String]
        let stil: UIUserInterfaceStyle = switch daten?["farbe"] {
        case "\"hell\"": .light
        case "\"dunkel\"": .dark
        default: .unspecified
        }
        overrideUserInterfaceStyle = stil
        view.window?.overrideUserInterfaceStyle = stil
    }

    private func lade() {
        guard let seite = Bundle.main.url(forResource: "index", withExtension: "html"),
              let datei = Bundle.main.url(forResource: "bluetooth", withExtension: "js"),
              let bruecke = try? String(contentsOf: datei, encoding: .utf8) else {
            fatalError("index.html oder bluetooth.js fehlt in der App.")
        }
        let daten = UserDefaults.standard.dictionary(forKey: Self.speicherName) as? [String: String] ?? [:]
        let skripte = web.configuration.userContentController
        skripte.removeAllUserScripts()
        for code in ["window.gespeicherteDaten = \(alsJSON(daten));", bruecke] {
            skripte.addUserScript(WKUserScript(source: code, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web.loadFileURL(seite, allowingReadAccessTo: seite)
    }

    private func alsJSON(_ wert: Any) -> String {
        guard let daten = try? JSONSerialization.data(withJSONObject: wert) else { return "null" }
        return String(decoding: daten, as: UTF8.self)
    }

    private func rufe(_ funktion: String, _ werte: [String]) {
        web.evaluateJavaScript("window.eigeneApp?.\(funktion)(...\(alsJSON(werte)))", completionHandler: nil)
    }

    /// Gibt Bluetooth-Meldungen mit ihrer Uhrzeit weiter, immer nur einen Stapel auf einmal.
    /// Hält iOS die Seite im Hintergrund an, sammeln sie sich hier und die Seite holt die Fahrt danach auf.
    private func melde(_ funktion: String, _ werte: [String]) {
        wartend.append([Date().timeIntervalSince1970 * 1000, funktion] + werte)
        sendeWartende()
    }

    private func sendeWartende() {
        guard !seiteBeschaeftigt, !wartend.isEmpty else { return }
        seiteBeschaeftigt = true
        let stapel = alsJSON(wartend)
        wartend = []
        web.evaluateJavaScript("window.eigeneApp?.stapel(\(stapel))") { [weak self] _, _ in
            self?.seiteBeschaeftigt = false
            self?.sendeWartende()
        }
    }

    // MARK: Nachrichten der Seite

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let auftrag = message.body as? [String: Any], let art = auftrag["art"] as? String else {
            return replyHandler(nil, "Ungültige Nachricht.")
        }
        if art == "speichere", let name = auftrag["name"] as? String, let wert = auftrag["wert"] as? String {
            var daten = UserDefaults.standard.dictionary(forKey: Self.speicherName) ?? [:]
            daten[name] = wert
            UserDefaults.standard.set(daten, forKey: Self.speicherName)
            if name == "farbe" { faerbe() }
            return replyHandler(true, nil)
        }
        if art == "reiter", let name = auftrag["name"] as? String {
            leiste.selectedItem = leiste.items?.first { Self.reiter[$0.tag].0 == name }
            return replyHandler(true, nil)
        }
        if art == "leiste", let sichtbar = auftrag["sichtbar"] as? Bool {   // unter dem Fenster «Fahrt beenden?» stört sie
            UIView.animate(withDuration: 0.2) { self.leiste.alpha = sichtbar ? 1 : 0 }
            return replyHandler(true, nil)
        }
        if art == "teile", let name = auftrag["name"] as? String, let text = auftrag["text"] as? String {
            func zahl(_ schluessel: String) -> Double { (auftrag[schluessel] as? NSNumber)?.doubleValue ?? 0 }
            do {
                try teile(name, text, bei: CGRect(x: zahl("x"), y: zahl("y"), width: zahl("breite"), height: zahl("hoehe")))
                return replyHandler(true, nil)
            } catch { return replyHandler(nil, error.localizedDescription) }
        }
        bluetooth.erledige(art, auftrag) { ergebnis in
            switch ergebnis {
            case .success(let wert): replyHandler(wert, nil)
            case .failure(let fehler): replyHandler(nil, fehler.localizedDescription)
            }
        }
    }

    /// Öffnet das Teilen-Menü von iOS mit einer Datei. Auf dem iPad zeigt es auf den Knopf der Seite.
    private func teile(_ name: String, _ text: String, bei knopf: CGRect) throws {
        let datei = FileManager.default.temporaryDirectory.appendingPathComponent((name as NSString).lastPathComponent)
        try Data(text.utf8).write(to: datei, options: .atomic)
        let menue = UIActivityViewController(activityItems: [datei], applicationActivities: nil)
        menue.popoverPresentationController?.sourceView = web
        menue.popoverPresentationController?.sourceRect = knopf
        present(menue, animated: true)
    }

    // MARK: Navigation

    // Beendet iOS die Seite im Hintergrund, neu laden. Die offene Fahrt stellt die Seite selbst wieder her.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        bluetooth.allesTrennen()
        leiste.alpha = 1
        leiste.selectedItem = leiste.items?.first
        lade()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        meldeLeiste()
        #if DEBUG
        // Für Bildschirmfotos der automatischen Prüfung: «-demo» öffnet die Demo, «-reiter name» danach einen Reiter.
        let argumente = ProcessInfo.processInfo.arguments
        if argumente.contains("-demo") {
            webView.evaluateJavaScript("document.getElementById('demo').click()", completionHandler: nil)
        }
        if argumente.contains("-insel") { bluetooth.insel.probe(mitPuls: true) }
        if argumente.contains("-inselOhnePuls") { bluetooth.insel.probe(mitPuls: false) }
        if let i = argumente.firstIndex(of: "-reiter"), i + 1 < argumente.count { rufe("reiter", [argumente[i + 1]]) }
        #endif
    }
}
