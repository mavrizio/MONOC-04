# Editor delle animazioni

Con app e firmware **0.4.0** puoi regolare le pose dal vivo, provare la sequenza in RAM e salvare il risultato quando ti soddisfa. La libreria contiene anche **Scansione** (`scan`) e **Battito della palpebra** (`blink`), modificabili come le altre macro.

## Registrare e provare una sequenza

1. In **Animazioni → Libreria animazioni**, seleziona una macro esistente oppure premi **Nuova animazione**. Dai un nome e un codice alla nuova macro. Il codice inizia con una lettera minuscola, contiene da 1 a 15 caratteri tra lettere minuscole, numeri e `_`, e resta fisso dopo il salvataggio.
2. Premi **Attiva anteprima** e conferma. Il C3 controlla la calibrazione dei cinque assi e porta il robot alla posa neutra. Trascina i cursori nella **Posa di lavoro** per muovere il robot dal vivo. Se il C3 conferma il comando, l’app indica che la posa è pronta da registrare.
3. Per aggiornare un punto esistente, selezionalo sulla timeline, regola i cursori e premi **Sostituisci posa**. Il punto conserva il suo tempo. Per aggiungerne uno, scegli un tempo libero in **Registra a (ms)** e premi **Registra nuova posa**. Il pulsante **+600 ms** aiuta a inserire il punto seguente. Per cambiare soltanto il tempo di una posa, usa **Sposta posa al tempo scelto**.
4. Scegli per ogni posa **Pupilla → Accesa**, **Spenta** o **Mantieni**. Durante la riproduzione il C3 applica il cambio quando l’asse più lento raggiunge la posa. **Mantieni** conserva lo stato precedente.
5. Trascina l’indicatore della timeline per esplorare una posizione intermedia o seleziona una posa per tornarci. Premi **Riproduci bozza** per sentire il ritmo dell’intera sequenza. Puoi attivare **In ciclo**. **Ferma riproduzione** mantiene la posa corrente. **STOP** disabilita le uscite.
6. La riproduzione include anche l’ultima regolazione provvisoria della posa selezionata. Per conservarla nella bozza, premi **Sostituisci posa** prima di salvare.

Dal firmware **0.5.2**, **Riproduci bozza** mantiene abilitati gli assi alla fine della prova. Puoi regolare di nuovo i cursori subito. **In ciclo** ripete la bozza, **Ferma riproduzione** mantiene la posa corrente e **STOP** disabilita le uscite. Al termine di un’animazione richiamata con **Esegui dal C3**, con un pulsante rapido o con **Autoplay**, il C3 toglie gli impulsi ai servo dopo l’ultimo movimento. La pupilla conserva il suo stato.

Una macro salvabile contiene da 2 a 64 pose. Il primo tempo è **0 ms** e i tempi successivi sono crescenti, fino a **600 000 ms**. I quattro assi centrati usano percentuali da **−100% a +100%**. La palpebra va da **0% chiusa a 100% aperta**. Il firmware interpola gli assi insieme e può allungare un tratto per rispettare la velocità calibrata dei servo. La linea dello sguardo si verifica a vista sulla meccanica reale.

## Esempio: correggere Scansione

Apri **Scansione** e attiva l’anteprima. Seleziona un punto in cui lo sguardo sale, regola **Occhio verticale** tenendo fermo **Occhio orizzontale** e premi **Sostituisci posa**. Se serve una correzione fra due punti, raggiungi il nuovo tempo sulla timeline, correggi l’altezza e premi **Registra nuova posa**. Riproduci la bozza completa per controllare il passaggio da un punto all’altro.

## Quale copia stai usando?

| Azione | Risultato |
| --- | --- |
| **Registra nuova posa** o **Sostituisci posa** | Aggiorna la bozza aperta. |
| **Riproduci bozza** | Invia la sequenza al C3 in RAM e la esegue. |
| **Salva sul Mac** | Conserva la versione modificabile nelle preferenze locali dell’app MONOC-04. Salvala prima di chiudere l’app. |
| **STOP → Carica sul C3** | Scrive o sostituisce la macro nella memoria non volatile del C3, usando il suo codice. |
| **Esegui dal C3** | Richiama la copia caricata sul robot. |

I pulsanti rapidi di Scansione e Battito richiamano l’eventuale copia personalizzata presente sul C3. **Ripristina l’originale sul Mac** ripristina la copia modificabile. Per riportare anche il pulsante rapido al comportamento di fabbrica, premi **STOP** e usa **Elimina dal C3** sulla macro predefinita.

Un host USB può abilitare gli assi con `ARM ALL` e richiamare la copia presente sul C3 con `PLAY scan`, continuando a inviare il segnale di presenza. Per i messaggi completi e i tempi, vedi il [protocollo seriale](protocollo.md).


## Playlist autonoma

Con app e firmware **0.5.0**, apri **Animazioni → Playlist autonoma**. La configurazione iniziale contiene solo **Battito della palpebra** (`blink`), con una pausa di 30 secondi e Autoplay disabilitato.

1. Premi **STOP** se gli assi sono attivi. Scegli le animazioni con **Aggiungi alla playlist**. Puoi usare Battito, Scansione o le macro già caricate sul C3 e riordinare fino a otto voci.
2. Imposta la **pausa tra le animazioni** da 1 a 3600 secondi, attiva **Abilita Autoplay** e premi **Salva playlist sul C3**. La prima animazione parte dopo la pausa impostata. Le successive partono dopo la conclusione della precedente e un’altra pausa. Dal firmware 0.5.1, i servo restano senza segnale durante queste pause.
3. Premi **Avvia e disconnetti** per affidare la riproduzione al C3. Lascia alimentati il C3 e i servo. Se la USB del Mac è l’unica fonte di alimentazione per il C3, serve un’altra fonte prima di scollegare il cavo.

La playlist si ripete nell’ordine indicato. Se il flag resta attivo, alla prossima accensione il C3 parte dalla prima voce dopo la pausa. Per avviarla devono risultare calibrati tutti e cinque gli assi.

**Connetti** interrompe l’Autoplay e riprende il controllo manuale. Dal firmware 0.5.5, anche **STOP** ferma la riproduzione corrente lasciando invariato il flag salvato. La spunta mostra l’impostazione memorizzata. Per disabilitare Autoplay anche al prossimo riavvio, togli la spunta **Abilita Autoplay** e premi **Salva playlist sul C3**.


## Animazione di accensione

Con app e firmware **0.5.4**, apri **Animazioni → Animazione di accensione**. Scegli una voce e attiva **Esegui una volta all’accensione**, poi premi **Salva animazione di accensione**. Una macro personalizzata deve essere già caricata sul C3. L’impostazione iniziale è disattivata.

Il C3 avvia l’animazione circa due secondi dopo il boot se il PCA9685 risponde e tutti gli assi sono calibrati. Dopo l’ultimo movimento rilascia i servo. Se è attiva anche la playlist, a quel punto inizia la sua pausa e poi parte la prima voce. L’animazione di accensione si esegue anche con Autoplay disattivato. Per provarla, disconnetti l’app e riavvia il C3.

**Connetti** o **STOP** interrompono l’eventuale animazione di accensione di quel boot. Per disabilitarla anche ai riavvii successivi, togli la spunta e salva di nuovo.
