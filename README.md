# MONOC-04

Robot animatronico da banco con un occhio, una palpebra, una bocca e un collo mobili. La pupilla rossa si accende dal pannello di controllo.

| Componente | Percorso |
| --- | --- |
| Firmware ESP32-C3 e controllo PCA9685 | [firmware](firmware/) |
| Pannello nativo SwiftUI per macOS 14 o successivi | [macOS](macOS/) |
| Schema e primo avvio | [Collegamenti](docs/collegamenti.md) |
| Interfaccia USB per app Mac e futuro host Raspberry Pi | [Protocollo](docs/protocollo.md) |
| Pacchetti e aggiornamenti | [Release](docs/release.md) |

Il riferimento meccanico è il [progetto animatronico di JON-A-TRON](https://www.instructables.com/3D-Printed-Animatronic-Puppet/). I PDF e gli eventuali modelli di terzi in `_docs` restano locali.

## Avvio rapido

1. Controlla lo schema con alimentazione servo scollegata.
2. Compila il firmware con `pio run -d firmware`. Per il primo caricamento usa `pio run -d firmware -t upload --upload-port /dev/cu.usbmodemXXXX` sostituendo la porta con quella del C3.
3. Per provare l’app in sviluppo usa `swift run --package-path macOS`. Usa `./scripts/package-macos.sh` per aggiornare il DMG universale e la copia avviabile `dist/MONOC-04.app`. Puoi aprire quella copia direttamente dal Finder.
4. Connetti l’app, verifica che riconosca il PCA9685 e calibra un asse alla volta. Prima di abilitare tutte le uscite, verifica le corse meccaniche e salva i cinque assi.

Nel menu **Vista**, **⌘+** e **⌘−** regolano la dimensione dell’interfaccia. **⌘0** ripristina la dimensione normale. Chiudendo l’ultima finestra, l’app termina e rilascia la porta USB.

Versione iniziale di banco. Verifiche da fare su MONOC montato: modello e corsa dei servo, livello del segnale, assorbimenti, cablaggio, aggiornamento USB e recupero BOOT.
