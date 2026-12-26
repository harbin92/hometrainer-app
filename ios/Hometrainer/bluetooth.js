// Bildet in der eigenen App die Teile von Web Bluetooth nach, die index.html braucht.
// Die eigentliche Arbeit macht Bluetooth.swift. Läuft vor dem Code der Seite.
(() => {
  "use strict";
  const sende = nachricht => webkit.messageHandlers.app.postMessage(nachricht);
  const BASIS = "-0000-1000-8000-00805f9b34fb";
  const kurz = u => { u = String(u).toLowerCase(); return u.startsWith("0000") && u.endsWith(BASIS) ? u.slice(4, 8) : u; };
  const ausBase64 = t => Uint8Array.from(atob(t), z => z.charCodeAt(0));
  const geraete = new Map(), merkmale = new Map();

  class Merkmal extends EventTarget {
    constructor(ort) { super(); this.ort = ort; this.value = null; }
    async startNotifications() { await sende({ art: "abonniere", ...this.ort }); return this; }
    async writeValueWithResponse(bytes) {
      await sende({ art: "schreibe", ...this.ort, daten: btoa(String.fromCharCode(...new Uint8Array(bytes.buffer ?? bytes))) });
    }
  }

  class Geraet extends EventTarget {
    constructor(id, name) {
      super();
      this.id = id; this.name = name;
      this.gatt = {
        connect: async () => { await sende({ art: "verbinde", id }); return this.gatt; },
        disconnect: () => { sende({ art: "trenne", id }).catch(() => {}); },
        getPrimaryService: async dienst => {
          dienst = kurz(dienst);
          await sende({ art: "dienst", id, dienst });
          return {
            getCharacteristic: async merkmal => {
              const ort = { id, dienst, merkmal: kurz(merkmal) };
              await sende({ art: "merkmal", ...ort });
              const m = new Merkmal(ort);
              merkmale.set(id + "|" + ort.merkmal, m);   // ersetzt das Merkmal der vorherigen Verbindung
              return m;
            },
          };
        },
      };
    }
  }

  Object.defineProperty(navigator, "bluetooth", { value: {
    async requestDevice({ filters = [], acceptAllDevices = false }) {
      const { id, name } = await sende({
        art: "suche", alle: acceptAllDevices,
        dienste: filters.flatMap(f => f.services ?? []).map(kurz),
        namen: filters.flatMap(f => f.namePrefix ?? []),
      });
      if (!geraete.has(id)) geraete.set(id, new Geraet(id, name));
      return geraete.get(id);
    },
  } });

  // Wird von Bluetooth.swift aufgerufen.
  window.eigeneApp = {
    // Nachricht der Seite an die App, zum Beispiel ein Wechsel des Reiters.
    sende(nachricht) { sende(nachricht).catch(() => {}); },
    wert(id, merkmal, daten) {
      const m = merkmale.get(id + "|" + merkmal);
      if (!m) return;
      m.value = new DataView(ausBase64(daten).buffer);
      m.dispatchEvent(new Event("characteristicvaluechanged"));
    },
    // Meldungen von Bluetooth, jede mit ihrer Uhrzeit: [Zeit, Funktion, ...Werte]. Nach einer Pause im Hintergrund sind es viele.
    stapel(meldungen) {
      for (const [zeit, funktion, ...werte] of meldungen) {
        this.zeit = zeit;
        try { this[funktion](...werte); } catch (f) { console.error(f); }
      }
      this.zeit = null;
    },
    zeit: null,
    getrennt(id) { geraete.get(id)?.dispatchEvent(new Event("gattserverdisconnected")); },
  };

  // iOS darf den Speicher der Seite löschen, darum liegen die Fahrten zusätzlich in der App.
  const original = Storage.prototype.setItem;
  for (const [k, w] of Object.entries(window.gespeicherteDaten ?? {})) original.call(localStorage, k, w);
  Storage.prototype.setItem = function (k, w) {
    original.call(this, k, w);
    if (this === localStorage) sende({ art: "speichere", name: String(k), wert: String(w) }).catch(() => {});
  };
})();
