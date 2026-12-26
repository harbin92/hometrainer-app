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
final class WebseiteController: UIViewController, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    private static let speicherName = "seitendaten"
    private let bluetooth = Bluetooth()
    private var web: WKWebView!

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

        bluetooth.fenster = self
        bluetooth.anSeite = { [weak self] funktion, werte in self?.rufe(funktion, werte) }
        lade()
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
            return replyHandler(true, nil)
        }
        bluetooth.erledige(art, auftrag) { ergebnis in
            switch ergebnis {
            case .success(let wert): replyHandler(wert, nil)
            case .failure(let fehler): replyHandler(nil, fehler.localizedDescription)
            }
        }
    }

    // MARK: Navigation

    // Beendet iOS die Seite im Hintergrund, neu laden. Die offene Fahrt stellt die Seite selbst wieder her.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        bluetooth.allesTrennen()
        lade()
    }

    #if DEBUG
    // Für Bildschirmfotos der automatischen Prüfung: Start mit «-demo» öffnet die Demo.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            webView.evaluateJavaScript("document.getElementById('demo').click()", completionHandler: nil)
        }
    }
    #endif
}
