"""Widerstandstest für den Domyos EB520 (FTMS).

Muss im selben Ordner liegen wie hometrainer_check.py.
Start:  python widerstand_test.py

Findet heraus, in welchem Format der Hometrainer Widerstandsbefehle erwartet,
und lässt dich danach die Stufe von Hand wählen. Am Schluss wird die
ursprüngliche Stufe wiederhergestellt.
"""
import asyncio
from pathlib import Path

from bleak import BleakClient, BleakScanner

from hometrainer_check import BIKE_DATA, CONTROL_POINT, FTMS, log, parse_bike_data, zeilen

BERICHT = Path(__file__).with_name("widerstand_bericht.txt")
MIN_STUFE, MAX_STUFE = 1, 15
WARTEZEIT = 4  # Sekunden, bis die neue Stufe in den Live-Daten sichtbar sein muss

# Vorsichtigste Variante zuerst: Stufe 3 als «30» könnte sonst als zu hoch gelten.
FORMATE = {
    "Stufe direkt, 1 Byte": lambda s: bytes([0x04, s]),
    "Stufe x 10, 1 Byte": lambda s: bytes([0x04, s * 10]),
    "Stufe x 10, 2 Bytes": lambda s: bytes([0x04]) + (s * 10).to_bytes(2, "little"),
}
ANTWORTEN = {1: "OK", 2: "nicht unterstützt", 3: "ungültiger Wert",
             4: "fehlgeschlagen", 5: "keine Kontrolle"}


class Hometrainer:
    def __init__(self, client):
        self.client = client
        self.stufe = None
        self.antworten = asyncio.Queue()

    async def start(self):
        await self.client.start_notify(BIKE_DATA, self._daten)
        await self.client.start_notify(CONTROL_POINT, self._antwort)

    def _daten(self, _, daten):
        try:
            self.stufe = parse_bike_data(bytes(daten)).get("Widerstand (roh)", self.stufe)
        except ValueError:
            pass

    def _antwort(self, _, daten):
        self.antworten.put_nowait(bytes(daten))

    async def befehl(self, name, daten):
        while not self.antworten.empty():
            self.antworten.get_nowait()
        try:
            await self.client.write_gatt_char(CONTROL_POINT, daten, response=True)
            antwort = await asyncio.wait_for(self.antworten.get(), 3)
        except asyncio.TimeoutError:
            log(f"   {name} [{daten.hex(' ')}] -> keine Antwort")
            return False
        code = antwort[2] if len(antwort) >= 3 else None
        log(f"   {name} [{daten.hex(' ')}] -> {ANTWORTEN.get(code, 'unbekannt')} [{antwort.hex(' ')}]")
        return code == 1

    async def warte_auf_stufe(self, ziel):
        for _ in range(int(WARTEZEIT * 10)):
            if self.stufe == ziel:
                return True
            await asyncio.sleep(0.1)
        return self.stufe == ziel


async def format_finden(rad, ziel):
    for name, bauen in FORMATE.items():
        log(f"\nVersuch «{name}», Ziel Stufe {ziel}")
        await rad.befehl("Widerstand", bauen(ziel))
        if await rad.warte_auf_stufe(ziel):
            log(f"   Funktioniert, der Hometrainer meldet Stufe {rad.stufe}.")
            return name
        log(f"   Hometrainer meldet weiterhin Stufe {rad.stufe}.")
    return None


async def testen(client, eingabe):
    rad = Hometrainer(client)
    await rad.start()
    for _ in range(50):
        if rad.stufe is not None:
            break
        await asyncio.sleep(0.1)
    if rad.stufe is None:
        log("Keine Live-Daten erhalten. Tritt kurz in die Pedale und starte neu.")
        return
    start = rad.stufe
    log(f"Aktuelle Stufe: {start}")

    log("\nKontrolle anfordern")
    await rad.befehl("Kontrolle", b"\x00")
    ziel = 3 if start != 3 else 4
    gefunden = await format_finden(rad, ziel)
    if not gefunden:
        log("\nZweiter Durchgang, diesmal mit gestartetem Training")
        await rad.befehl("Start", b"\x07")
        gefunden = await format_finden(rad, ziel)
    if not gefunden:
        log("\nERGEBNIS: Der Widerstand liess sich nicht verstellen.")
        return
    log(f"\nERGEBNIS: Steuerung funktioniert mit «{gefunden}».")

    bauen = FORMATE[gefunden]
    try:
        while True:
            text = (await eingabe(f"\nStufe {MIN_STUFE}-{MAX_STUFE} (Enter = beenden): ")).strip()
            if not text:
                break
            if not text.isdigit() or not MIN_STUFE <= int(text) <= MAX_STUFE:
                print("Bitte eine Zahl von 1 bis 15 eingeben.")
                continue
            log(f"\nGewünscht: Stufe {text}")
            await rad.befehl("Widerstand", bauen(int(text)))
            await rad.warte_auf_stufe(int(text))
            log(f"   Hometrainer meldet Stufe {rad.stufe}.")
    finally:
        if client.is_connected and MIN_STUFE <= start <= MAX_STUFE:
            log(f"\nZurück auf Stufe {start}")
            await rad.befehl("Widerstand", bauen(start))
            await rad.warte_auf_stufe(start)


async def tastatur(frage):
    return await asyncio.to_thread(input, frage)


async def main():
    print("Suche den Hometrainer ...")
    geraet = await BleakScanner.find_device_by_filter(
        lambda g, w: "domyos" in (w.local_name or g.name or "").lower() or FTMS in w.service_uuids,
        timeout=20,
    )
    if not geraet:
        print("Nicht gefunden. Tritt kurz in die Pedale und schliesse die Domyos-App.")
        return
    log(f"Gerät: {geraet.name}")
    try:
        async with BleakClient(geraet, timeout=20) as client:
            await testen(client, tastatur)
    except Exception as fehler:
        log(f"\nFEHLER: {type(fehler).__name__}: {fehler}")
    finally:
        BERICHT.write_text("\n".join(zeilen), encoding="utf-8")
        print(f"\nBericht gespeichert: {BERICHT}")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        print("\nAbgebrochen.")
