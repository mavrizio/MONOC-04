# Collegamenti e primo avvio

## Base e testa

```text
Mac ── USB dati ── ESP32-C3 SuperMini (base)
                      GPIO4 ───────────────── SDA ─┐
                      GPIO5 ───────────────── SCL  │
                      GPIO6 ───────────────── OE   │
                        3V3 ───────────────── VCC  ├─ PCA9685 (testa)
                        GND ─────┬─────────── GND  │
                                 │             V+ ─┘
Alimentatore servo 5,5 V    – ───┘             │
                            + ── interruttore ─┘

Sulla testa
  OE ── 10 kΩ ── VCC (3,3 V)
  3V3 ── 470 Ω ── anodo LED rosso, catodo ── CH5 PWM
```

| Canale | Uscita |
| --- | --- |
| CH0 | Occhio sinistra/destra |
| CH1 | Occhio alto/basso |
| CH2 | Palpebra |
| CH3 | Bocca |
| CH4 | Collo |
| CH5 | Pupilla LED |

- Separa `V+` (rail servo) da `VCC` (logica). Verifica con il multimetro che i pull-up di SDA e SCL vadano a 3,3 V. Il firmware usa indirizzo `0x40` e I²C a 100 kHz.
- Il pull-up su OE deve tenerlo alto quando il C3 è in reset. Controlla se il breakout ha un pull-down o un ponte su OE. Se presente, rimuovilo o usa un breakout con OE modificabile e verifica con il tester che OE sia alto con GPIO6 scollegato. Serve un conduttore aggiuntivo base-testa per OE.
- Porta la corrente servo con una coppia dedicata fino alla testa. Dimensiona alimentatore e cavi sui picchi misurati dei cinque servo. Usa 5,5 V solo dopo aver verificato il codice esatto dei servo e il loro intervallo nominale. Lascia accessibile lo spegnimento del rail servo.
- Il controllo della pupilla in app e timeline assume un LED attivo basso. Lo schema mostra un collegamento coerente con questa polarità: il canale 5 porta a massa il catodo per accendere il LED. La resistenza da 470 Ω è un punto di partenza per un LED rosso indicatore a 3,3 V. Verifica il collegamento effettivo e il comportamento durante STOP e reset sulla tua scheda.
- Verifica che il SuperMini esponga GPIO4, 5 e 6 come indicato. GPIO18 e GPIO19 restano assegnati alla USB integrata. Durante il collaudo il C3 è alimentato dalla USB.
- Con cablaggio lungo controlla prima il bus con servo scollegati, poi durante i movimenti. Se compaiono errori rileva lunghezza, pull-up e forma dei segnali prima di modificare lo schema.

Riferimenti tecnici: [NXP PCA9685](https://www.nxp.com/docs/en/data-sheet/PCA9685.pdf), [USB nativa ESP32-C3](https://docs.espressif.com/projects/esp-idf/en/stable/esp32c3/api-guides/usb-serial-jtag-console.html).

## Calibrazione

1. Con V+ spento, collega il Mac e verifica che l’app veda il firmware e il PCA9685.
2. Verifica la posizione centrale del primo servo con la squadretta o l’asta scollegata. Abilita il solo canale in prova dopo aver acceso V+. Al momento dell’abilitazione, il servo riceve subito il centro impostato.
3. Premi STOP, spegni V+, collega l’asta senza precaricare il meccanismo e riparti con limiti vicini al centro. La prima configurazione parte da 1450–1550 µs con centro a 1500 µs.
4. Aumenta la corsa a piccoli passi. L’app mostra l’impulso comandato in µs. Usa **Imposta minimo** e **Imposta massimo** per copiare il valore corrente nei rispettivi campi. Premi STOP prima di salvare nuovi limiti, riabilita e prova la posizione con lo slider. Se il meccanismo arriva a battuta o il servo ronza, disattiva subito le uscite e riduci il limite.
5. Per la palpebra, memorizza le posizioni **Chiusa** e **Aperta** senza arrivare a battuta, poi premi STOP e salva. Il controllo finale è **0% chiusa, 50% socchiusa, 100% aperta**, indipendentemente dal verso del servo. Se conosci già i due impulsi puoi inserirli nei campi. Salva e verifica tutti gli assi prima di provare le animazioni.

STOP toglie il segnale di comando ai servo. La meccanica può muoversi liberamente quando perde coppia. Dal firmware **0.5.3**, il C3 disabilita CH0–CH4 singolarmente e lascia CH5 controllabile. Per il LED attivo basso, OE alto può forzare CH5 basso durante il reset, il flash o un guasto I²C. Questo blocco hardware continua a coinvolgere tutte le uscite.
