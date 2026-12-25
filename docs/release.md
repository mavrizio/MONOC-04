# Release pubbliche

Destinazione: `mavrizio/MONOC-04`. App e firmware condividono il tag stabile `vMAJOR.MINOR.PATCH`. Prima di taggare, allinea `VERSION` nel firmware e passa la stessa versione allo script Mac.

| File pubblico | Origine |
| --- | --- |
| `MONOC-04-esp32c3.bin` | `firmware/.pio/build/monoc04/firmware.bin` |
| `MONOC-04-macOS.dmg` | `./scripts/package-macos.sh MAJOR.MINOR.PATCH` |

La schermata Aggiornamenti usa la release stabile più recente e verifica il digest SHA-256 esposto da GitHub per ogni asset. L’app scarica e apre il DMG per l’installazione guidata. Per distribuire l’app su altri Mac, configura `MONOC_CODESIGN_IDENTITY` con un’identità Developer ID e `MONOC_NOTARY_PROFILE` con il profilo del portachiavi destinato alla notarizzazione. Senza queste variabili lo script produce un DMG di sviluppo con app firmata ad hoc.

Durante l’aggiornamento firmware il pannello mostra la fase in corso, la percentuale del trasferimento USB e l’esito del controllo dopo il riavvio. L’app salva una copia JSON della calibrazione in `~/Library/Application Support/MONOC-04`, verifica il binario e lo trasferisce allo slot applicativo inattivo attraverso USB. Il primo flash con PlatformIO inizializza anche la tabella delle partizioni. L’aggiornamento ordinario scrive solo nello slot applicativo e mantiene la partizione NVS.

Se la USB scompare durante il caricamento iniziale, tieni premuto BOOT sul SuperMini, premi RESET, quindi rilascia BOOT e riprova il caricamento con PlatformIO sulla porta USB rilevata in modalità download. Usa questa procedura anche per recuperare un firmware che non risponde più. Durante il recupero lascia spento il rail dei servo.
