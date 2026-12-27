# Cronologia delle modifiche

## 0.5.5

- STOP ferma il movimento e sospende l’Autoplay in corso. Il flag salvato sul C3 resta invariato.

## 0.5.4

- È possibile selezionare un’animazione da eseguire una sola volta all’accensione, con un flag salvato sul C3. Se è attivo anche Autoplay, la playlist parte dopo l’animazione di accensione e la pausa configurata.

## 0.5.3

- STOP e il rilascio degli assi agiscono sui soli canali servo. La pupilla mantiene lo stato e si può comandare anche con gli assi disabilitati.

## 0.5.2

- **Riproduci bozza** mantiene gli assi abilitati al termine della prova, così l’editing può continuare dalla posa finale. Il rilascio automatico resta attivo per le animazioni richiamate con `PLAY` e per l’Autoplay.

## 0.5.1

- Il C3 toglie il segnale di comando ai cinque servo al termine di un’animazione, anche tra due voci della playlist autonoma.
- La pupilla conserva l’ultimo stato. L’app mostra il rilascio dei servo dopo la conferma del C3.

## 0.5.0

- Playlist autonoma sul C3 con interruttore persistente, pausa configurabile e fino a otto voci.
- Configurazione e avvio dal Mac. Dopo l’avvio il C3 ripete la playlist senza USB dati.
- La riconnessione dell’app riprende il controllo manuale. STOP disabilita Autoplay anche al riavvio.

## 0.4.0

- Editor con posa di lavoro, anteprima dal vivo, registrazione, sostituzione e spostamento delle pose sulla timeline.
- Traccia della pupilla con stati Accesa, Spenta e Mantieni.
- Riproduzione delle bozze in RAM, una volta o in ciclo, con indicazione della posizione e arresto sulla posa corrente.
- Lettura delle macro salvate con il formato precedente.

## 0.3.x

- Libreria di macro con codici stabili e interpolazione sincronizzata dei cinque assi.
- Scansione e Battito modificabili. L’anteprima dal vivo permette di regolare i cursori senza salvare.

## 0.2.x

- Calibrazione della palpebra con due finecorsa e apertura da 0% a 100%. Acquisizione dei finecorsa direttamente dall’impulso comandato.
- Barra di avanzamento dell’aggiornamento firmware e controllo della versione dopo il riavvio.
- Connessione USB con tentativo di riavvio sulla porta Espressif e correzione dei blocchi di trasferimento.
- Icona originale, copia avviabile in `dist`, dimensione dei caratteri regolabile e rilascio della seriale alla chiusura dell’ultima finestra.

## 0.1.0

- Prima build da banco con firmware ESP32-C3, controllo PCA9685, app SwiftUI, calibrazione persistente e pacchetti su GitHub Releases.
