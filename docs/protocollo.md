# Protocollo USB v1

CDC ESP32-C3, 115200 nella configurazione host, ASCII con LF. Un comando alla volta. Il dispositivo risponde con eventuali righe dati e termina con `OK` o `ERR`. L'indice asse va da 0 a 4.

| Comando | Comportamento |
| --- | --- |
| `INFO` | `MONOC04 versione 1 pca` e cinque righe `AXIS indice minimo centro massimo velocità invertito salvato`. |
| `PING` | Mantiene attive le uscite. Inviare ogni 500 ms. |
| `STOP` | Disabilita OE, annulla l’animazione e interrompe un aggiornamento ancora in scrittura. |
| `ARM indice` | Abilita un asse al centro per il collaudo. |
| `ARM ALL` | Abilita tutti gli assi al centro dopo aver verificato le cinque calibrazioni. |
| `CAL indice minimo centro massimo velocità invertito` | Salva la calibrazione in NVS con uscite bloccate. Impulsi in µs, velocità in µs/s, inversione 0 o 1. |
| `MOVE indice percentuale` | Porta un asse abilitato alla posizione da −100 a +100. |
| `NEUTRAL` | Riporta gli assi attivi al centro. |
| `PLAY BLINK`, `PLAY SCAN` | Avvia un’animazione quando tutti gli assi sono abilitati. |
| `LED 0`, `LED 1` | Spegne o accende la pupilla con almeno un asse abilitato. |
| `UPDATE byte` | Disabilita le uscite e apre lo slot applicativo inattivo. |
| `DATA hex` | Invia un blocco di 1–256 byte codificato in esadecimale minuscolo. |
| `END` | Completa l’immagine, seleziona lo slot e riavvia dopo la risposta. |

Dopo 1,8 secondi senza un comando valido il firmware alza OE. Dopo 15 secondi senza traffico durante l’aggiornamento il firmware interrompe la scrittura. Il protocollo presume accesso fisico alla USB e un solo processo host.
