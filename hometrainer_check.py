"""Bluetooth-Diagnose für den Domyos EB520.

Liest nur aus und sendet keine Steuerbefehle an den Hometrainer.

Installation:  py -m pip install bleak
Start:         py hometrainer_check.py
"""
import asyncio
import struct
from pathlib import Path

from bleak import BleakClient, BleakScanner

SCAN_SEKUNDEN = 10
LIVE_SEKUNDEN = 30
BERICHT = Path(__file__).with_name("hometrainer_bericht.txt")


def uuid16(kurz):
    return f"0000{kurz}-0000-1000-8000-00805f9b34fb"


FTMS = uuid16("1826")
FTMS_FEATURES = uuid16("2acc")
BIKE_DATA = uuid16("2ad2")
RESISTANCE_RANGE = uuid16("2ad6")
CONTROL_POINT = uuid16("2ad9")

zeilen = []


def log(text=""):
    print(text)
    zeilen.append(text)


def parse_bike_data(daten):
    """Zerlegt ein FTMS-Paket «Indoor Bike Data» (0x2AD2)."""
    flags = int.from_bytes(daten[:2], "little")
    pos = 2
    werte = {}

    def lies(name, laenge, faktor=1, signed=False):
        nonlocal pos
        teil = daten[pos:pos + laenge]
        if len(teil) < laenge:
            raise ValueError("Paket zu kurz")
        werte[name] = int.from_bytes(teil, "little", signed=signed) * faktor
        pos += laenge

    if not flags & 1:  # Bit 0 ist umgekehrt: 0 = Tempo vorhanden
        lies("Tempo km/h", 2, 0.01)
    if flags & 1 << 1:
        lies("Ø Tempo km/h", 2, 0.01)
    if flags & 1 << 2:
        lies("Trittfrequenz", 2, 0.5)
    if flags & 1 << 3:
        lies("Ø Trittfrequenz", 2, 0.5)
    if flags & 1 << 4:
        lies("Distanz m", 3)
    if flags & 1 << 5:
        lies("Widerstand (roh)", 2, signed=True)
    if flags & 1 << 6:
        lies("Leistung W", 2, signed=True)
    if flags & 1 << 7:
        lies("Ø Leistung W", 2, signed=True)
    if flags & 1 << 8:
        lies("Energie kcal", 2)
        lies("kcal/h", 2)
        lies("kcal/min", 1)
    if flags & 1 << 9:
        lies("Puls", 1)
    if flags & 1 << 10:
        lies("MET", 1, 0.1)
    if flags & 1 << 11:
        lies("Zeit s", 2)
    if flags & 1 << 12:
        lies("Restzeit s", 2)
    return werte


async def geraet_waehlen():
    print(f"Suche {SCAN_SEKUNDEN} Sekunden nach Bluetooth-Geräten ...")
    gefunden = await BleakScanner.discover(timeout=SCAN_SEKUNDEN, return_adv=True)
    liste = sorted(gefunden.values(), key=lambda g: g[1].rssi, reverse=True)
    if not liste:
        print("Keine Geräte gefunden. Ist Bluetooth am PC eingeschaltet?")
        return None
    print("\nStärkstes Signal zuerst:")
    for nr, (geraet, werbung) in enumerate(liste, 1):
        name = werbung.local_name or geraet.name or "(ohne Name)"
        treffer = "domyos" in name.lower() or FTMS in werbung.service_uuids
        print(f"{nr:3}  {name}  {werbung.rssi} dBm{'   <-- wahrscheinlich' if treffer else ''}")
    while True:
        eingabe = input("\nNummer des Hometrainers (Enter = abbrechen): ").strip()
        if not eingabe:
            return None
        if eingabe.isdigit() and 1 <= int(eingabe) <= len(liste):
            geraet, werbung = liste[int(eingabe) - 1]
            return geraet, werbung.local_name or geraet.name or "(ohne Name)"
        print("Bitte eine Nummer aus der Liste eingeben.")


async def untersuchen(client):
    log("\n=== Dienste ===")
    for dienst in client.services:
        log(f"\nDienst {dienst.uuid}  {dienst.description}")
        for c in dienst.characteristics:
            log(f"   {c.uuid}  [{', '.join(c.properties)}]  {c.description}")

    if not client.services.get_service(FTMS):
        log("\nERGEBNIS: Kein FTMS. Der Hometrainer nutzt vermutlich ein eigenes Protokoll.")
        return

    log("\nERGEBNIS: FTMS vorhanden (offener Standard).")
    if client.services.get_characteristic(FTMS_FEATURES):
        roh = bytes(await client.read_gatt_char(FTMS_FEATURES))
        log(f"Funktionen (roh): {roh.hex(' ')}")
        if len(roh) >= 8:
            ziele = struct.unpack("<II", roh[:8])[1]
            for bit, name in ((2, "Widerstand"), (3, "Zielleistung"), (13, "Simulation Steigung")):
                log(f"   {name} steuerbar: {'ja' if ziele & 1 << bit else 'nein'}")
    if client.services.get_characteristic(RESISTANCE_RANGE):
        roh = bytes(await client.read_gatt_char(RESISTANCE_RANGE))
        log(f"Widerstandsbereich (roh): {roh.hex(' ')}")
        if len(roh) >= 6:
            tief, hoch, schritt = struct.unpack("<hhH", roh[:6])
            log(f"   {tief / 10} bis {hoch / 10}, Schritt {schritt / 10}")
    log(f"Steuerkanal vorhanden: {'ja' if client.services.get_characteristic(CONTROL_POINT) else 'nein'}")

    if not client.services.get_characteristic(BIKE_DATA):
        log("Keine Velodaten (2AD2) vorhanden.")
        return

    log(f"\n=== Live-Daten, {LIVE_SEKUNDEN} Sekunden: jetzt treten! ===")
    anzahl = 0

    def empfangen(_, daten):
        nonlocal anzahl
        anzahl += 1
        daten = bytes(daten)
        try:
            text = "  ".join(f"{k}: {round(v, 2)}" for k, v in parse_bike_data(daten).items())
        except ValueError as fehler:
            text = f"nicht lesbar ({fehler})"
        log(f"{text}   | {daten.hex(' ')}")

    await client.start_notify(BIKE_DATA, empfangen)
    await asyncio.sleep(LIVE_SEKUNDEN)
    if client.is_connected:
        await client.stop_notify(BIKE_DATA)
    log(f"\n{anzahl} Datenpakete empfangen.")


async def main():
    wahl = await geraet_waehlen()
    if not wahl:
        return
    geraet, name = wahl
    log(f"Gerät: {name}")
    try:
        print("Verbinde ...")
        async with BleakClient(geraet, timeout=20) as client:
            await untersuchen(client)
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
    except Exception as fehler:
        print(f"\nFEHLER: {type(fehler).__name__}: {fehler}")
        print("Prüfe, ob der PC Bluetooth hat und ob es eingeschaltet ist.")
