# Skyrim SE · Transizioni meteo tra regioni

**Se torni indietro mentre il cielo sta passando da sereno a neve, nel percorso ordinario Skyrim registra subito la regione di rientro e lascia finire la transizione verso la neve.** Nel ramo esaminato il candidato scartato non viene accodato. Al completamento può quindi nevicare nella regione di partenza fino a una nuova valutazione valida.

Questo documento raccoglie l'analisi statica del 13 dicembre 2026 su Skyrim Special Edition. Le ultime due sezioni separano le proposte per Dread Origin dai risultati su Skyrim e indicano come ripetere la verifica. Non è stata eseguita una prova dinamica in Skyrim.

## Esempio di andata e ritorno

Supponiamo che A sia serena, che B selezioni `SkyrimOvercastSnow` e che la transizione venga accettata. Con i dati locali e l'orologio a velocità normale per questa partita, il cambio dura circa 23 secondi reali.

| Tempo reale | Regione | Stato del cielo |
|---:|:---:|---|
| 0 s | B | Il sereno diventa il meteo uscente. La neve è la destinazione. |
| 5 s | A | Il giocatore torna indietro al 22%. Il cielo continua verso la neve. |
| 11,5 s | A | La transizione arriva al 50% anche se il giocatore si è fermato. |
| 13,8 s | A | Si raggiunge la soglia di ingresso del fenomeno neve. |
| 23 s circa | A | Il cambio si completa. Il meteo uscente viene rilasciato. Qui non compare un ordine automatico di ritorno al sereno. |

Se invece si rientra in A **dopo** il completamento, il cambio di regione può avviare un nuovo passaggio verso il sereno. Dipende dalla scelta effettuata in A e dalla compatibilità della neve. Attraversare ripetutamente il confine durante lo stesso passaggio aggiorna la regione senza riavviare ogni volta il cielo. Eventi forzati, script e altre rivalutazioni possono cambiare l'esito.

## Come viene scelto il meteo

I [record del Creation Kit](environment-reference.md#weather-climate-and-regions) hanno ruoli diversi. `REGN` associa un'area a una lista pesata di meteo, `CLMT` fornisce il clima e la sua variabilità, `WTHR` descrive un singolo meteo e i suoi parametri di transizione.

In `Skyrim.esm` la regione `WeatherSnow` contiene questi sei pesi. In questo caso sommano a 100.

| Weather | Peso |
|---|---:|
| SkyrimOvercastSnow | 35 |
| SkyrimCloudySN | 25 |
| SkyrimClearSN | 20 |
| SkyrimStormSnow | 10 |
| SkyrimClearSN_A | 5 |
| SkyrimCloudySN_A | 5 |

Il peso 35 riguarda l'estrazione del candidato. La probabilità effettiva di vedere il cielo cambiare a ogni attraversamento dipende anche dallo stato precedente.

1. L'aggiornamento del cielo legge la regione meteorologica risolta. Se è cambiata, memorizza il nuovo riferimento prima di decidere se sostituire il meteo.
2. Con una regione valida estrae un candidato in base ai pesi. Una variabile globale associata a una voce può determinarne il peso effettivo. Fuori da una regione meteorologica entrano in gioco il meteo di riferimento e la lista del clima.
3. Se il candidato è diverso, verifica se il meteo corrente figura ancora con peso effettivo diverso da zero. Se è ammesso, un confronto casuale può conservarlo. Se è incompatibile, salta questa prova di conservazione.
4. Se il candidato coincide con il meteo corrente, non riparte la transizione. Se è diverso, serve comunque che il cambio precedente sia finito, salvo forzature.

### Due tempi distinti

La **Volatility** del clima regola l'intervallo di riferimento per rivalutare il meteo. A parità di regione, senza segnali di rivalutazione forzata, il ramo ordinario confronta il tempo trascorso con questo intervallo.

```text
intervallo_ore = 1 + 22 × (1 − Volatility / 255)
rapporto = ore_di_gioco_trascorse / intervallo_ore
```

In `SkyrimClimate`, con il byte 50, risultano **18,69 ore di gioco**. Al cambio di regione, con un candidato diverso e un meteo corrente ammesso, il ramo conserva il meteo corrente se il rapporto è inferiore a un numero casuale normalizzato. Un meteo recente ha quindi più probabilità di restare. L'intervallo non garantisce che il tempo cambi alla scadenza.

Il **Trans Delta** del meteo **in ingresso** regola invece la durata del passaggio visivo. Il codice compensa il passaggio della mezzanotte aggiungendo 24 ore se l'ora corrente è inferiore a quella iniziale.

```text
durata_ore = fWeatherTransMin + (TransDelta / 255) × (fWeatherTransMax − fWeatherTransMin)
avanzamento = ore_di_gioco_trascorse / durata_ore
secondi_reali = durata_ore × 3600 / TimeScale
```

Con i valori dell'eseguibile `fWeatherTransMin = 0,01` e `fWeatherTransMax = 0,25` ore, il byte 125 dà **7,66 minuti di gioco**, pari a **22,98 secondi reali** a `TimeScale = 20`. Vale a orologio continuo, senza accelerazione. Velocità del personaggio e metri dal confine non compaiono nella formula di avanzamento. Il progresso globale non misura direttamente la percentuale di nuvole o l'intensità dei fiocchi.

### Soglie della neve

| Weather in Skyrim.esm | FormID | Trans Delta | Begin Fade In | End Fade Out |
|---|---|---:|---:|---:|
| SkyrimClear | `0000081A` | 125 | 0 | 0 |
| SkyrimOvercastSnow | `0004D7FB` | 125 | 153/255 = 60% | 102/255 = 40% |
| SkyrimStormSnow | `000C8221` | 125 | 152/255 ≈ 59,6% | 103/255 ≈ 40,4% |

In entrata si legge la soglia del meteo entrante. In uscita si usa quella dell'uscente, misurata sul progresso del **nuovo** passaggio. Per esempio, da neve coperta a sereno la soglia del 40% cade a circa 9,2 secondi dall'inizio del ritorno. I byte provengono dai record locali e l'interpretazione dello stato di nevicata è confrontabile con [Sky::IsSnowing](https://github.com/CharmedBaryon/CommonLibSSE-NG/blob/main/src/RE/S/Sky.cpp). Restano da misurare il primo e l'ultimo fiocco visibili. Questi tempi riguardano il fenomeno atmosferico, separato dal deposito sui materiali.

## Stati e accelerazione

| Stato o evento | Operazione nel percorso esaminato |
|---|---|
| Stabile | `lastWeather` è nullo e, con un meteo valido, il progresso è 1. |
| Candidato diverso accettato | Salva il vecchio `currentWeather` in `lastWeather`, imposta il nuovo `currentWeather` e registra l'ora. |
| Cambio in corso | `lastWeather` è valorizzato. La sostituzione ordinaria è bloccata anche se il nuovo candidato è incompatibile con il meteo corrente. |
| Accelerazione richiesta | Memorizza il progresso già raggiunto e accelera soltanto l'incremento successivo. |
| Superamento di 1 | Fissa il progresso a 1, azzera `lastWeather` e lo stato di accelerazione. |
| Cambio forzato | Il flag `0x10` consente di superare il blocco e di scartare l'uscente. Va distinto dal semplice attraversamento. |

Con `p0` uguale al progresso al momento dell'attivazione, il ramo accelerato calcola `p0 + (p_normale − p0) × (1 + fWeatherTransAccel)`. Il valore locale di `fWeatherTransAccel` è 16, quindi la parte successiva avanza a **17 volte** la velocità normale. Nel ramo regionale analizzato non risulta un'attivazione automatica al ritorno oltre il confine.

## Dove eravamo arrivati per Dread Origin

**Proposta rimasta aperta.** Nella configurazione storica di Passo Nord, Desert e Frozen avevano 10 m di falloff. Percorsi a 7 m/s sono appena 1,43 s. Un'interpolazione spaziale morbida può così chiudere il cielo quasi di colpo. Il [falloff di Dynamic Sky](../../docs/dynamic_sky.md#local-weather-and-materials) resta utile per la posizione. La proposta era separare tre responsabilità.

| Componente | Responsabilità proposta |
|---|---|
| Region | Sceglie la destinazione da un clima o da un meteo fisso. |
| Weather Transition | Conserva il cielo visibile e gestisce il passaggio nel tempo. |
| Weather Effects | Regola localmente precipitazioni, polvere, visibilità e compatibilità fra fenomeni. |

**Regioni con clima variabile.** Conservare un meteo compatibile e lasciare finire il cambio in corso. Ricordare solo l'ultima regione occupata (`pendingRegion`). Alla fine rivalutarla una volta. Se il meteo raggiunto è compatibile, tenerlo. Altrimenti avviare una nuova transizione. Questo controllo finale è un'aggiunta proposta per Dread Origin.

**Regioni con meteo fisso.** Garantire la destinazione senza estrazione casuale. Fra due destinazioni fisse consentire l'inversione dal progresso raggiunto, con una piccola isteresi al confine. Per esempio, tornando dopo 10 s su 23 si riparte dal 43% verso lo zero. A velocità simmetrica servono altri 10 s e la neve non raggiunge il 60%. Come primi valori da provare erano emersi 25 s in ingresso, 35 s in uscita e 5 m di isteresi.

**Sandstorm ↔ Blizzard.** Far calare la sabbia fino a zero entro il 40%, lasciare vento, foschia e nuvole tra il 40% e il 60%, poi consentire la neve quando il cielo è abbastanza coperto. Su 40 s significa sabbia esaurita a 16 s e neve possibile da 24 s. Invertendo al 70% si ripercorrono le curve al contrario. Si evita di dover disegnare una terza regione o creare un preset per ogni coppia. Pioggia e neve potrebbero invece convivere per il nevischio.

L'ultima ipotesi prevedeva inerzia diversa per cielo e fenomeni locali. Queste finestre sono esempi da provare, senza impegno a esporre sei nuovi parametri. Le soglie di compatibilità vanno comunque rispettate.

| Cielo e nuvole | Luce | Vento | Nebbia locale | Sabbia locale | Neve locale |
|---:|---:|---:|---:|---:|---:|
| 30–60 s | 20–40 s | 10–20 s | 5–15 s | 3–6 s | 5–10 s |

## Riscontri e verifica ripetibile

Ghidra 11.4.2, `SkyrimSE.exe` con versione file locale `1.7.104.0`, base immagine `0x140000000`. Gli indirizzi valgono per questa build. I nomi dei campi seguono la [struttura Sky di CommonLibSSE-NG](https://ng.commonlib.dev/Sky_8h_source.html). Per ritrovare i punti chiave bastano i riferimenti qui riportati, anche dopo la pulizia dei file temporanei.

| Indirizzo virtuale | Riscontro |
|---|---|
| `0x140411EC0` → `0x140412810` | Aggiornamento del cielo e funzione principale di selezione e avanzamento. |
| `0x1404129D3` | Scrittura del riferimento alla regione prima del controllo sulla sostituzione. |
| `0x14024F8A0` / `0x14024F8E0` | Estrazione regionale pesata e verifica di compatibilità. |
| `0x14030A3C0` / `0x14030A580` | Estrazione e verifica sulla lista del clima. |
| `0x140412BAD` | Controllo dell'uscente e del flag di cambio forzato. |
| `0x140412CAD` | Calcolo del progresso a partire dal byte del meteo entrante a `+0x667`. |
| `0x1404118F0` / `0x140411940` | Controlli distinti di accelerazione e cambio forzato. |

Offset in `Sky` da osservare durante una prova dinamica

| Offset | Dato |
|---|---|
| `+0x40`, `+0x68` | Clima corrente, regione corrente |
| `+0x48`, `+0x50` | Meteo entrante o attuale, meteo uscente |
| `+0x58`, `+0x60` | Meteo di riferimento, override |
| `+0x1B0`, `+0x1B4`, `+0x1B8` | Ora di gioco, ora dell'ultimo cambio, progresso |
| `+0x1D8`, `+0x1DC` | Progresso salvato per accelerazione, flag di stato |

Ripetere A → B restando in B, tornando in A al 22%, tornando dopo il completamento e attraversando più volte. Registrare regione, entrante, uscente e progresso anche dopo il completamento. Controllare eventuali chiamate esterne che forzano il cambio. Restano aperti la precedenza fra aree sovrapposte, il calcolo spaziale completo della regione e l'effetto di altri eventi sulla rivalutazione. La funzione studiata riceve una regione già risolta.

Impronte SHA-256 dei file locali controllati il 14 dicembre 2026

```text
SkyrimSE.exe  846EFCCF0C1374D71F892907F46549560F2FCB0A75CB87A3EED438BAA0F1402F
Skyrim.esm    E198C3B85E5E48E0C92A6580D8F66E644256B68D812EE32B61735CF9B753DF73
```
