# Installazione, aggiornamenti e release

La [release pubblica](https://github.com/mavrizio/MONOC-04/releases/latest) distribuisce due file.

| File | Destinazione |
| --- | --- |
| `MONOC-04-macOS.dmg` | Installa l’app universale per macOS 14 o successivi. |
| `MONOC-04-esp32c3.bin` | Immagine applicativa per aggiornare un C3 già inizializzato con le partizioni MONOC. |

## Aggiornare dal Mac

1. Apri **Aggiornamenti → Controlla aggiornamenti**. L’app legge la release stabile più recente e verifica il digest SHA-256 di ciascun file scaricato.
2. Per l’app, premi **Scarica e apri il DMG**, chiudi la versione in uso e sostituiscila con quella del DMG. Se usi una build del progetto, chiudi l’istanza in uso e riapri direttamente `dist/MONOC-04.app`.
3. Per il C3, collega MONOC, lascia spento il rail dei servo e premi **Aggiorna ESP32-C3**. Mantieni collegata la USB durante tutte le fasi. La barra al 100% indica che il trasferimento è finito. Attendi **Aggiornamento completato**, che compare dopo la verifica della versione avviata.

Prima di trasferire il firmware, l’app salva una copia JSON della calibrazione in `~/Library/Application Support/MONOC-04/`. L’aggiornamento scrive nello slot applicativo inattivo e conserva la partizione NVS che contiene calibrazione, macro e impostazioni Autoplay. App e firmware **0.4.0** sono necessari per la riproduzione della bozza e la traccia della pupilla. Per configurare ed eseguire la playlist autonoma servono app e firmware **0.5.0**.

## Primo flash e recupero

Per un C3 nuovo, con i servo spenti, collega la scheda via USB dati. Da una shell aperta nella cartella del progetto, compila e carica con PlatformIO, sostituendo `/dev/cu.usbmodemXXXX` con la porta rilevata.

```sh
pio run -d firmware
pio run -d firmware -t upload --upload-port /dev/cu.usbmodemXXXX
```

Per liberare una porta occupata, chiudi l’app e ogni monitor seriale che la usa. Se il C3 non compare sul bus USB, verifica cavo dati e alimentazione. Con la USB collegata e il rail dei servo spento, tieni premuto **BOOT**, premi e rilascia **RST**, poi rilascia **BOOT**. Ricontrolla la porta e usa il caricamento PlatformIO se necessario.

## Preparare una release

Le release vivono in `mavrizio/MONOC-04`. App e firmware condividono il tag stabile `vMAJOR.MINOR.PATCH`. Prima di taggare, controlla la versione nel firmware e il valore di riserva dell’app. Lo script usa la versione del firmware come default.

```sh
pio run -d firmware
./scripts/package-macos.sh
cp firmware/.pio/build/monoc04/firmware.bin dist/MONOC-04-esp32c3.bin
```

Lo script genera **`dist/MONOC-04-macOS.dmg`** e aggiorna la **copia libera `dist/MONOC-04.app`**. Verifica la versione di entrambe, controlla la firma del bundle e il checksum del DMG. Pubblica il DMG e il binario firmware sul tag corrispondente. Controlla che l’API delle release pubbliche esponga i due digest e che coincidano con quelli locali. La CI compila app e firmware e conserva i risultati come artefatti.

Per la distribuzione con firma Developer ID, configura `MONOC_CODESIGN_IDENTITY` e `MONOC_NOTARY_PROFILE` per notarizzare e allegare il ticket al DMG. Il pacchetto da banco usa una firma ad hoc quando queste impostazioni non sono fornite.
