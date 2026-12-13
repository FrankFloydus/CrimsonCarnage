# Dread Origin · Board dei lavori

La [tabella delle attività](backlog.md) è l'unico elenco da aggiornare. Contiene le decisioni, i lavori ancora aperti e le prove delle funzionalità consegnate. Gli ID restano uguali anche quando cambia la priorità. Le sigle A, B, C e P0–P9 risalgono al [piano del Kit](../../CreationKit/docs/terrain_status_it.md), ora conservato per consultazione.

## Consultare il piano

Su questo PC fai doppio clic su **Apri Board** nella cartella di avvio del progetto. Ogni apertura rilegge la tabella e rigenera **Dread Origin Board.html** accanto a `DreadOrigin`. Puoi anche aprire direttamente l'HTML dell'ultima generazione. La pagina è in sola lettura, funziona offline e riporta data e revisione del contenuto. Se la lasci aperta, ricaricala dopo un aggiornamento. I collegamenti a conversazioni o siti esterni possono richiedere la rispettiva app o una connessione.

- **Board** raggruppa le schede per stato. I contatori in alto filtrano il piano. Il numero vicino alla catena indica quanti prerequisiti restano aperti.
- **Elenco** permette di ordinare con un clic sull'intestazione. **Roadmap** raggruppa per fase. **Completate** conserva le consegne e le relative verifiche.
- Premi **/** per cercare un ID, una fase, una parola o un criterio di prova. Usa insieme i filtri di dominio, priorità e stato. **Azzera filtri** torna all'intero piano.
- Apri una scheda per vedere responsabile, avanzamento, blocco, prove e riferimenti. Puoi seguire le dipendenze in entrambi i versi. **Esc** chiude il dettaglio. Puoi aggiungere `#DO-008` all'indirizzo della pagina per aprire direttamente quella scheda.

Dalla cartella di lavoro sono disponibili anche questi comandi.

```powershell
.\dread.ps1 board
.\dread.ps1 board open
.\dread.ps1 board next
.\dread.ps1 board blocked
.\dread.ps1 board show DO-008
.\dread.ps1 board list --search foliage
.\dread.ps1 board list --domain Kit --priority High --state APPROVED
.\dread.ps1 board --json list --state VERIFY
```

Con il solo repository del gioco usa Python 3.10 o successivo e `python -B -X utf8 docs/planning/board.py open` dalla radice di DreadOrigin. Non servono server, pacchetti Python esterni o un'istanza del Kit. Se manca il checkout del motore, i riferimenti ai relativi sorgenti restano leggibili come testo. L'[HTML di partenza](dashboard.html) è un modello. La pagina consultabile viene generata fuori dal repository dai dati della revisione corrente.

## Aggiornare una voce

Il coordinatore cerca prima un ID esistente con `board list`, legge `board show` e verifica il risultato con il responsabile. Gli specialisti restituiscono risultati e limiti al coordinatore. Cambiare codice, produrre un piano o compilare non basta per dichiarare conclusa una funzionalità.

| Stato | Quando usarlo |
| --- | --- |
| IDEA | Spunto da discutere. |
| PROPOSED | Proposta con obiettivo e criterio di prova, da approvare. |
| APPROVED | Ambito concordato, in coda. |
| READY | Attività concordata da avviare, con tutti i prerequisiti conclusi. |
| IN_PROGRESS | Lavoro effettivamente iniziato. Indicare il responsabile. |
| BLOCKED | Registrare in Avanzamento la causa concreta e come sbloccarla. |
| VERIFY | Implementazione disponibile, verifica di accettazione ancora aperta. |
| DONE | Verifica eseguita, esito ed eventuali limiti documentati. |
| DEFERRED | Decisione rimandata o attività rinviata. |
| CANCELLED | Attività abbandonata, con motivazione. |

`board next` considera solo le voci READY e usa la priorità, poi l'ordine della tabella. Una dipendenza chiusa non implica un'approvazione. Quando una fase concordata si conclude, verificare i prerequisiti della successiva e promuoverla esplicitamente se pronta.

```powershell
.\dread.ps1 board update --help
.\dread.ps1 board validate
.\dread.ps1 board render
```

Per aggiornare una voce usa `board update ID` con i campi interessati fra `--state`, `--priority`, `--owner`, `--progress`, `--evidence` e `--deps`. Passa testo tra virgolette e usa un trattino per azzerare un campo opzionale. Per chiudere indica nella stessa operazione `--state DONE --evidence "prova, esito e limiti"` con i dati reali. Il comando valida la tabella prima di sostituirla, controlla eventuali modifiche concorrenti e rigenera la vista. Rileggi la scheda. Se il browser era già aperto, aggiorna la pagina.

## Aggiungere una scheda

1. Apri [backlog.md](backlog.md). Aggiungi una sola riga in fondo alla tabella con un nuovo ID `DO-` seguito da almeno tre cifre. Mantieni le undici colonne nello stesso ordine. Usa `-` dove manca un dato opzionale. Evita barre verticali nei testi.
2. Scegli titolo concreto, dominio, stato, priorità (`Critical`, `High`, `Normal`, `Low`, `Unassigned`) e origine. Elenca solo dipendenze necessarie, separate da virgole. Conserva il criterio di accettazione anche dopo la prova nella scheda estesa.
3. Per le istruzioni di dettaglio usa una sezione `### DO-123 — Titolo` sotto la tabella. Collega i file con percorsi relativi alla cartella di pianificazione. Riporta in documentazione tecnica i contratti durevoli. Tieni nella tabella stato, decisioni temporanee e verifiche.
4. Dopo qualsiasi modifica diretta esegui `board validate`, `.\dread.ps1 check docs --file DreadOrigin/docs/planning/backlog.md --run` per controllare anche le ancore, poi `board render`. Non modificare la pagina generata. La cronologia delle righe risiede in Git. Le [versioni storiche del piano](archive/README.md) non ricevono aggiornamenti di stato.

## Verificare gli strumenti

Dalla radice del gioco esegui `python -B -m unittest discover -s docs/planning -p test_board.py`. Verifica anche una ricerca per ID, il passaggio a un prerequisito e il ritorno all'elenco con Esc in un browser offline. Per pubblicazione e riapertura del mondo usa le [prove dedicate del Kit](../../CreationKit/docs/verification.md#generated-region-objects).
