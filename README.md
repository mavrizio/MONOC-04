# MONOC-04

Robot animatronico da banco con cinque servo e una pupilla rossa. Un ESP32-C3 SuperMini controlla il PCA9685 nella testa. L’app nativa macOS permette di calibrare gli assi, creare animazioni e aggiornare il firmware via USB.

<img src="docs/media/monoc-04-assemblato.jpg" width="700" alt="MONOC-04 assemblato, con occhio singolo e scocca verde e grigia, sul piano della stampante 3D">

**Versione di banco corrente: 0.5.5.** [Scarica app e firmware da GitHub Releases](https://github.com/mavrizio/MONOC-04/releases/latest).

## Da dove partire

| Obiettivo | Guida |
| --- | --- |
| Collegare il SuperMini, il PCA9685 e i servo | [Collegamenti e primo avvio](docs/collegamenti.md) |
| Calibrare un asse o la palpebra | [Calibrazione](docs/collegamenti.md#calibrazione) |
| Registrare, provare e salvare una scansione | [Editor delle animazioni](docs/animazioni.md) |
| Configurare una singola animazione di avvio | [Animazione di accensione](docs/animazioni.md#animazione-di-accensione) |
| Far ripetere una playlist al C3 senza il Mac | [Playlist autonoma](docs/animazioni.md#playlist-autonoma) |
| Installare l’app, aggiornare il C3 o recuperarlo via BOOT | [Installazione, aggiornamenti e release](docs/release.md) |
| Richiamare una macro da un host USB | [Protocollo seriale](docs/protocollo.md) |
| Consultare le modifiche principali | [Cronologia](CHANGELOG.md) |

## Primo avvio

1. Controlla i collegamenti con il rail dei servo spento. Per il primo caricamento prepara il C3 con PlatformIO. La [procedura di primo flash](docs/release.md#primo-flash-e-recupero) inizializza anche la tabella delle partizioni.
2. Avvia MONOC-04 su macOS 14 o successivi. Se compili dal progetto, puoi aprire direttamente `dist/MONOC-04.app`. Nel DMG pubblico trovi la stessa app universale per Mac Intel e Apple Silicon.
3. In **Porta USB**, seleziona la porta `usbmodem…` del C3 e premi **Connetti**. Verifica che il PCA9685 risponda e calibra un asse alla volta.
4. In **Animazioni**, usa **Attiva anteprima** dopo aver calibrato i cinque assi. Regola i cursori, registra le pose e premi **Riproduci bozza** per provare la sequenza. Quando ti soddisfa, premi **Salva sul Mac**, poi **STOP → Carica sul C3** per renderla richiamabile con il suo codice.

Nel menu **Vista**, **⌘+** e **⌘−** regolano la dimensione dei caratteri. **⌘0** ripristina la dimensione normale. Chiudendo l’ultima finestra, l’app termina e rilascia la porta USB.

## Sviluppo

- Firmware PlatformIO in [`firmware/`](firmware/). Compila con `pio run -d firmware`.
- App SwiftUI in [`macOS/`](macOS/). Avvia in sviluppo con `swift run --package-path macOS` oppure genera app e DMG con `./scripts/package-macos.sh`.
- In VS Code, apri la cartella principale con l’estensione Swift. Le configurazioni locali condivise permettono di avviare il target `MONOC04` in Debug o Release.
- Il Raspberry Pi potrà usare i codici delle macro via USB. La telecamera e il puntamento di un bersaglio variabile sono sviluppi successivi.

## Crediti del modello meccanico

MONOC-04 si basa sul modello **3D Printed Animatronic Puppet** (*Baby Bastion*) di **Jonathan Odom (JON-A-TRON)**, pubblicato su Instructables il **16 agosto 2017**. La scheda originale indica la licenza **Creative Commons Attribuzione – Non commerciale – Condividi allo stesso modo 4.0 Internazionale**. [Progetto originale](https://www.instructables.com/3D-Printed-Animatronic-Puppet/) · [Profilo dell’autore](https://www.instructables.com/member/JON-A-TRON/) · [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/deed.it)

MONOC-04 aggiunge il controllo ESP32-C3 e PCA9685, la pupilla a LED e l’app macOS per la calibrazione e le animazioni. I PDF di riferimento e i modelli di terzi in `_docs` restano locali.
