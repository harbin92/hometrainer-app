import CoreBluetooth
import UIKit

struct Meldung: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Führt die Bluetooth-Aufträge aus, die bluetooth.js von der Seite weitergibt.
/// Alles läuft auf dem Haupt-Thread (queue: nil).
final class Bluetooth: NSObject {
    typealias Antwort = (Result<Any, Error>) -> Void

    weak var fenster: UIViewController?
    var anSeite: ((String, [String]) -> Void)?
    let insel = Insel()

    private var zentrale: CBCentralManager?
    private var wartetAufBluetooth: [(Error?) -> Void] = []
    private var geraete: [String: CBPeripheral] = [:]
    private var offen: [String: Antwort] = [:]       // Schlüssel: Auftrag|Gerät|Kennung
    private var suche: (auswahl: Geraeteauswahl, passt: (String, [CBUUID]) -> Bool)?

    // MARK: Aufträge

    func erledige(_ art: String, _ auftrag: [String: Any], _ antwort: @escaping Antwort) {
        if art == "suche" {
            return wennBereit { fehler in
                if let fehler { antwort(.failure(fehler)) } else { self.starteSuche(auftrag, antwort) }
            }
        }
        guard let id = auftrag["id"] as? String, let geraet = geraete[id], let zentrale else {
            return antwort(.failure(Meldung("Das Gerät ist nicht mehr bekannt.")))
        }
        if art == "trenne" {
            zentrale.cancelPeripheralConnection(geraet)
            return antwort(.success(true))
        }
        if art == "verbinde" { return verbinde(geraet, id, antwort) }

        guard geraet.state == .connected else { return antwort(.failure(Meldung("Die Verbindung ist unterbrochen."))) }
        guard let dienstText = auftrag["dienst"] as? String else { return antwort(.failure(Meldung("Unbekannter Auftrag."))) }
        if art == "dienst" {
            merke("dienst|\(id)", antwort) { geraet.discoverServices([CBUUID(string: dienstText)]) }
            return
        }
        guard let dienst = geraet.services?.first(where: { $0.uuid == CBUUID(string: dienstText) }),
              let merkmalText = auftrag["merkmal"] as? String else {
            return antwort(.failure(Meldung("Das Gerät bietet diesen Dienst nicht an.")))
        }
        let uuid = CBUUID(string: merkmalText)
        if art == "merkmal" {
            merke("merkmal|\(id)", antwort) { geraet.discoverCharacteristics([uuid], for: dienst) }
            return
        }
        guard let merkmal = dienst.characteristics?.first(where: { $0.uuid == uuid }) else {
            return antwort(.failure(Meldung("Das Gerät bietet diesen Datenkanal nicht an.")))
        }
        switch art {
        case "abonniere":
            merke("abonniere|\(id)|\(uuid.uuidString)", antwort) { geraet.setNotifyValue(true, for: merkmal) }
        case "schreibe":
            guard let daten = Data(base64Encoded: auftrag["daten"] as? String ?? "") else {
                return antwort(.failure(Meldung("Ungültige Daten.")))
            }
            merke("schreibe|\(id)|\(uuid.uuidString)", antwort) { geraet.writeValue(daten, for: merkmal, type: .withResponse) }
        default:
            antwort(.failure(Meldung("Unbekannter Auftrag.")))
        }
    }

    func allesTrennen() {
        suche?.auswahl.abbrechen()
        geraete.values.forEach { zentrale?.cancelPeripheralConnection($0) }
    }

    private func merke(_ schluessel: String, _ antwort: @escaping Antwort, _ start: () -> Void) {
        guard offen[schluessel] == nil else { return antwort(.failure(Meldung("Das Gerät ist noch beschäftigt."))) }
        offen[schluessel] = antwort
        start()
    }

    private func beende(_ schluessel: String, _ fehler: Error?) {
        guard let antwort = offen.removeValue(forKey: schluessel) else { return }
        if let fehler { antwort(.failure(fehler)) } else { antwort(.success(true)) }
    }

    // MARK: Bluetooth einschalten

    // Die Zentrale entsteht erst bei der ersten Suche, dann fragt iOS nach der Erlaubnis.
    private func wennBereit(_ weiter: @escaping (Error?) -> Void) {
        let zentrale = self.zentrale ?? CBCentralManager(delegate: self, queue: nil)
        self.zentrale = zentrale
        switch zentrale.state {
        case .poweredOn: weiter(nil)
        case .unknown, .resetting: wartetAufBluetooth.append(weiter)
        case .unauthorized: weiter(Meldung("Bluetooth ist für diese App nicht erlaubt. Schalte es in den Einstellungen unter Apps > Hometrainer ein."))
        case .poweredOff: weiter(Meldung("Bluetooth ist ausgeschaltet."))
        default: weiter(Meldung("Dieses Gerät unterstützt kein Bluetooth."))
        }
    }

    // MARK: Suche

    private func starteSuche(_ auftrag: [String: Any], _ antwort: @escaping Antwort) {
        guard suche == nil, let zentrale, let fenster else { return antwort(.failure(Meldung("Eine Suche läuft bereits."))) }
        let alle = auftrag["alle"] as? Bool ?? false
        let dienste = (auftrag["dienste"] as? [String] ?? []).map { CBUUID(string: $0) }
        let namen = auftrag["namen"] as? [String] ?? []

        let auswahl = Geraeteauswahl { [weak self] geraet in
            self?.zentrale?.stopScan()
            self?.suche = nil
            guard let self, let geraet else { return antwort(.failure(Meldung("Auswahl abgebrochen"))) }
            let id = geraet.identifier.uuidString
            geraet.delegate = self
            self.geraete[id] = geraet
            antwort(.success(["id": id, "name": geraet.name ?? "Unbekanntes Gerät"]))
        }
        suche = (auswahl, { name, angebot in
            alle || namen.contains(where: name.hasPrefix) || dienste.contains(where: angebot.contains)
        })
        // Schon mit dem iPhone verbundene Geräte senden nicht mehr und fehlen sonst in der Suche.
        if !dienste.isEmpty {
            zentrale.retrieveConnectedPeripherals(withServices: dienste).forEach { auswahl.zeige($0, name: $0.name ?? "Unbekanntes Gerät") }
        }
        zentrale.scanForPeripherals(withServices: nil)
        let rahmen = UINavigationController(rootViewController: auswahl)
        rahmen.modalPresentationStyle = .formSheet
        rahmen.presentationController?.delegate = auswahl
        fenster.present(rahmen, animated: true)
    }

    // MARK: Verbindung

    private func verbinde(_ geraet: CBPeripheral, _ id: String, _ antwort: @escaping Antwort) {
        if geraet.state == .connected { return antwort(.success(true)) }
        let schluessel = "verbinde|\(id)"
        // CoreBluetooth kennt keine Zeitgrenze, die Seite erwartet aber ein Ergebnis.
        let grenze = DispatchWorkItem { [weak self] in
            self?.zentrale?.cancelPeripheralConnection(geraet)
            self?.beende(schluessel, Meldung("Das Gerät antwortet nicht."))
        }
        merke(schluessel, { grenze.cancel(); antwort($0) }) {
            zentrale?.connect(geraet)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: grenze)
        }
    }

    private func verbindungVorbei(_ geraet: CBPeripheral, _ fehler: Error?) {
        let id = geraet.identifier.uuidString
        for schluessel in offen.keys.filter({ $0.split(separator: "|")[1] == id }) {
            beende(schluessel, fehler ?? Meldung("Die Verbindung wurde getrennt."))
        }
        bildschirmAnlassen()
        insel.getrennt(id)
        anSeite?("getrennt", [id])
    }

    // Beim Treten berührt niemand den Bildschirm, er soll trotzdem an bleiben.
    private func bildschirmAnlassen() {
        UIApplication.shared.isIdleTimerDisabled = geraete.values.contains { $0.state == .connected }
    }
}

extension Bluetooth: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            // Ohne Bluetooth meldet iOS die einzelnen Trennungen nicht.
            if central.state != .unknown { suche?.auswahl.abbrechen() }
            geraete.values.filter { $0.state != .disconnected || offen["verbinde|\($0.identifier.uuidString)"] != nil }
                .forEach { verbindungVorbei($0, Meldung("Bluetooth ist ausgeschaltet.")) }
        }
        guard central.state != .unknown, central.state != .resetting else { return }
        let wartende = wartetAufBluetooth
        wartetAufBluetooth = []
        wartende.forEach { wennBereit($0) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let suche, let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name else { return }
        let angebot = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        if suche.passt(name, angebot) { suche.auswahl.zeige(peripheral, name: name) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        bildschirmAnlassen()
        beende("verbinde|\(peripheral.identifier.uuidString)", nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        beende("verbinde|\(peripheral.identifier.uuidString)", error ?? Meldung("Das Gerät hat die Verbindung abgelehnt."))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        verbindungVorbei(peripheral, error)
    }
}

extension Bluetooth: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        beende("dienst|\(peripheral.identifier.uuidString)", error)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        beende("merkmal|\(peripheral.identifier.uuidString)", error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        beende("abonniere|\(peripheral.identifier.uuidString)|\(characteristic.uuid.uuidString)", error)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        beende("schreibe|\(peripheral.identifier.uuidString)|\(characteristic.uuid.uuidString)", error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let wert = characteristic.value else { return }
        let id = peripheral.identifier.uuidString, merkmal = characteristic.uuid.uuidString.lowercased()
        insel.paket(id, merkmal, wert)
        anSeite?("wert", [id, merkmal, wert.base64EncodedString()])
    }
}

/// Liste der gefundenen Geräte. Meldet genau einmal das gewählte Gerät oder nil bei Abbruch.
final class Geraeteauswahl: UITableViewController, UIAdaptivePresentationControllerDelegate {
    private var gefunden: [(geraet: CBPeripheral, name: String)] = []
    private var fertig: ((CBPeripheral?) -> Void)?

    init(fertig: @escaping (CBPeripheral?) -> Void) {
        self.fertig = fertig
        super.init(style: .insetGrouped)
        title = "Gerät wählen"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.abbrechen() })
        let kreis = UIActivityIndicatorView(style: .medium)
        kreis.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: kreis)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func zeige(_ geraet: CBPeripheral, name: String) {
        guard !gefunden.contains(where: { $0.geraet.identifier == geraet.identifier }) else { return }
        gefunden.append((geraet, name))
        tableView.reloadData()
    }

    func abbrechen() { schliesse(mit: nil) }

    private func schliesse(mit geraet: CBPeripheral?) {
        guard let fertig else { return }
        self.fertig = nil
        dismiss(animated: true)
        fertig(geraet)
    }

    // Nach unten weggewischt
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { schliesse(mit: nil) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { gefunden.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Dein Gerät fehlt? Es darf nicht mit einem anderen Gerät verbunden sein. Beim Hometrainer hilft es, kurz in die Pedale zu treten."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let zelle = UITableViewCell(style: .default, reuseIdentifier: nil)
        var inhalt = zelle.defaultContentConfiguration()
        inhalt.text = gefunden[indexPath.row].name
        zelle.contentConfiguration = inhalt
        zelle.accessoryType = .disclosureIndicator
        return zelle
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        schliesse(mit: gefunden[indexPath.row].geraet)
    }
}
