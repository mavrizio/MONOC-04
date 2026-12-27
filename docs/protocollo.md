# Protocollo USB v1

CDC ESP32-C3, 115200 nella configurazione host, ASCII con LF. Un comando alla volta. Il dispositivo risponde con eventuali righe dati e termina con `OK` o `ERR`. L'indice asse va da 0 a 4.

| Comando | Comportamento |
| --- | --- |
| `INFO` | `MONOC04 versione 1 pca` e cinque righe `AXIS indice minimo centro massimo velocità invertito salvato`. |
| `PING` | Mantiene attive le uscite. Inviare ogni 500 ms. |
| `STATE` | Dal firmware 0.5.1, restituisce `MOTION asse rilascio`. `asse` vale −1 senza servo abilitati, −2 con tutti abilitati o l’indice del singolo asse. `rilascio` vale 1 dopo il rilascio automatico. Vale anche come segnale di presenza. |
| `STOP` | Interrompe il movimento e un aggiornamento ancora in scrittura. Dal firmware 0.5.3 disattiva CH0–CH4 mantenendo il valore di CH5. |
| `ARM indice` | Abilita un asse al centro per il collaudo. |
| `ARM ALL` | Abilita tutti gli assi al centro dopo aver verificato le cinque calibrazioni. |
| `CAL indice minimo centro massimo velocità invertito` | Salva la calibrazione in NVS con uscite bloccate. Impulsi in µs, velocità in µs/s, inversione 0 o 1. |
| `MOVE indice percentuale` | Porta un asse abilitato alla posizione da −100 a +100. Per l'asse 2 è disponibile durante la ricerca dei finecorsa, prima di salvare la calibrazione dedicata. |
| `LIDINFO` | Restituisce `LID chiusa aperta` in µs. `LID 0 0` indica una palpebra ancora da calibrare. Disponibile dal firmware 0.2.0. |
| `LIDCAL chiusa aperta` | Salva i due impulsi in µs con le uscite disabilitate. Accetta anche un impulso di chiusura maggiore dell'impulso di apertura. |
| `LIDMOVE apertura` | Sposta la palpebra abilitata da 0% chiusa a 100% aperta. |
| `NEUTRAL` | Riporta gli assi attivi al centro e la palpebra calibrata alla posizione aperta. |
| `PLAY BLINK`, `PLAY SCAN` | Avvia battito o scansione quando tutti gli assi sono abilitati. Dal firmware 0.3.1 usa l’eventuale macro salvata sotto `blink` o `scan`. Sono accettati anche i codici minuscoli. |
| `POSE x y palpebra bocca collo [pupilla]` | Prova una posa con tutti gli assi abilitati. Le percentuali vanno da −100 a +100, salvo la palpebra da 0 a 100. |
| `MBEGIN codice numero_pose` | Inizia il caricamento a uscite disabilitate. Il codice inizia con una lettera minuscola e ha al massimo 15 caratteri tra a–z, 0–9 e underscore. |
| `MPOINT ms x y palpebra bocca collo [pupilla]` | Aggiunge una posa. Il primo tempo è 0 ms e i successivi crescono fino a un massimo di 600 000 ms. |
| `MSAVE` | Salva o sostituisce la macro nel C3 dopo aver ricevuto tutte le pose dichiarate, da 2 a 64 per macro. |
| `PLAY codice` | Esegue una macro salvata quando tutti gli assi sono abilitati. |
| `MDELETE codice` | Elimina una macro con le uscite disabilitate. |
| `LED 0`, `LED 1` | Imposta il livello elettrico del canale pupilla. Sul cablaggio attivo basso di MONOC, `LED 0` accende e `LED 1` spegne. Dal firmware 0.5.3 funziona anche con i servo disabilitati. |
| `UPDATE byte` | Disabilita le uscite e apre lo slot applicativo inattivo. |
| `DATA hex` | Invia dati come esadecimale minuscolo. Il parser accetta fino a 256 byte, mentre l’app invia blocchi da 96 byte per rientrare nella coda di ricezione USB anche sui firmware precedenti. Attendi `OK` prima del blocco successivo. |
| `END` | Completa l’immagine, seleziona lo slot e riavvia dopo la risposta. |

Dopo 1,8 secondi senza un comando valido il C3 ferma i servo in modalità manuale. Dal firmware 0.5.3 lascia attivo CH5 e usa OE per bloccare tutte le uscite se il comando I²C fallisce. Dopo 15 secondi senza traffico durante l’aggiornamento il firmware interrompe la scrittura. Il protocollo presume accesso fisico alla USB e un solo processo host.

## Macro personalizzate

Disponibili dal firmware 0.3.0. Il Raspberry Pi potrà inviare `ARM ALL`, poi `PLAY scansione` e continuare a inviare `PING` ogni 500 ms. L’arrivo alla prima posa parte dalla posizione comandata corrente. Tra le pose il firmware interpola gli assi sullo stesso intervallo. Allunga il tratto se necessario per rispettare la velocità calibrata dell’asse più lento. Dal firmware 0.5.1, dopo l’ultima posizione comandata il C3 toglie gli impulsi ai servo e conserva lo stato della pupilla. Le versioni precedenti tenevano la posa fino a un altro comando o alla scadenza della connessione.

L’app tiene la libreria modificabile sul Mac. **Salva sul Mac** e **Carica sul C3** aggiornano le rispettive copie. Il numero di macro nel C3 dipende dallo spazio NVS disponibile. `STOP` annulla la riproduzione e un caricamento ancora in preparazione.

Nell’editor i cursori inviano `POSE` durante il trascinamento quando tutti gli assi sono abilitati. L’anteprima aggiorna la posa di destinazione in RAM. I due preset **Battito della palpebra** e **Scansione** sono modificabili dalla libreria. Per usare le modifiche anche con i pulsanti rapidi, salva la macro sul Mac e caricala sul C3. Eliminando la copia `blink` o `scan` dal C3, il firmware torna all’animazione di fabbrica.

## Anteprima della bozza in RAM

Dal firmware 0.4.0, i campi opzionali `pupilla` valgono `-1` per mantenere lo stato, `0` per spegnere e `1` per accendere. Il firmware applica il cambio di stato quando raggiunge il punto della timeline, usando la stessa polarità dei pulsanti dell’app. Le pose registrate prima della 0.4.0 mantengono lo stato della pupilla.

Con tutti gli assi abilitati, `TBEGIN numero_pose` prepara una bozza e sospende la riproduzione in corso. Invia le pose tramite `TPOINT ms x y palpebra bocca collo pupilla`, poi `TPLAY 0` per eseguirla una volta oppure `TPLAY 1` per ripeterla. La bozza resta in RAM. `TSTATUS` restituisce `TIMELINE in_esecuzione ms`; il tempo è quello nominale della timeline, anche quando il C3 estende un tratto per rispettare la velocità. Dal firmware 0.5.2, al termine di `TPLAY 0` gli assi restano abilitati per continuare l’editing. `THALT` ferma la riproduzione mantenendo la posa corrente. `STOP` disabilita le uscite. Continua a inviare il normale `PING` durante le prove.


## Playlist autonoma

Dal firmware 0.5.0 i comandi Autoplay condividono la stessa interfaccia ASCII.

| Comando | Comportamento |
| --- | --- |
| `AUTO GET` | Restituisce `AUTOPLAY abilitato pausa stato codici`. `stato` è 0 in controllo manuale, 1 in attesa, 2 in riproduzione autonoma. |
| `AUTO TAKE` | Ferma l’autoplay corrente e disabilita le uscite. Conserva flag e playlist. Invia questo comando prima di assumere il controllo da un host USB. |
| `AUTO SET abilitato secondi codici` | Memorizza flag 0 o 1, pausa 1–3600 s e fino a otto codici separati da virgola. Usa `-` per una lista vuota a flag spento. Richiede controllo manuale e uscite disabilitate. |
| `AUTO RUN` | Affida il controllo al C3. Richiede flag attivo, macro presenti, uscite funzionanti e tutti gli assi calibrati. |
| `STOP` | Ferma l’Autoplay corrente e disabilita i servo. Dal firmware 0.5.5, conserva il flag e la playlist in NVS. Per disabilitare l’avvio autonomo al riavvio, usa `AUTO SET 0 …`. |

Il C3 attende l’intervallo prima della prima voce e fra la conclusione di una voce e l’inizio della successiva. In modalità autonoma non richiede `PING`. Nel controllo manuale continua ad applicarsi la scadenza di 1,8 secondi.


## Animazione di accensione

Dal firmware 0.5.4, `BOOT GET` restituisce `STARTUP abilitato codice`. Con uscite disabilitate e in controllo manuale, `BOOT SET abilitato codice` memorizza il flag 0 o 1 e il codice della macro. Con flag attivo, la macro deve già essere disponibile sul C3.

Il salvataggio vale dal prossimo riavvio. Il C3 attende due secondi prima di avviare la macro e la esegue una sola volta. Se Autoplay è attivo, la sua pausa parte dopo la conclusione della macro di accensione. `AUTO TAKE` e `STOP` annullano l’eventuale esecuzione di quel boot. Il flag di accensione resta configurabile tramite `BOOT SET`.
