# DO-104 — Condition System e anteprime live per oggetti e texture

**Specifica di lavoro per la prossima chat · Dread Creation Kit e DreadEngine.** Lo stato, il responsabile e le prove effettive vivono nella [scheda DO-104](backlog.md#do-104--condition-system-e-anteprime-live). Questo documento descrive il risultato da costruire. Le caratteristiche attuali sono raccolte nella sezione 2.

**Da dove iniziare.** Leggere il mandato e il punto di partenza, quindi affrontare subito [l’avviso sui candidati e il rapporto parent/child](#7-prima-urgenza--spiegare-e-correggere-i-limiti-di-generazione). Seguire la [sequenza di implementazione con le prove](#8-sequenza-di-implementazione). Per i dettagli della tappa corrente consultare le sezioni qui sotto.

1. [Esperienza richiesta](#1-risultato-che-deve-vedere-chi-crea-il-mondo) e [stato del progetto](#2-ripresa-nel-workspace-e-punto-di-partenza)
2. [Editor delle condizioni](#3-come-si-usa-nel-kit) e [anteprima 2D e 3D](#4-anteprima-e-ispezione-sul-terreno)
3. [Getter, condizioni, influenze e distribuzione](#5-contratto-comune-delle-regole) e [mappa del codice](#6-punti-tecnici-da-seguire-e-rischi)
4. [Verifica manuale](#9-consegna-alla-persona-che-prova-il-kit)

## 1. Risultato che deve vedere chi crea il mondo

In **World → Regions → Objects** seleziono un cespuglio. Voglio chiazze irregolari di cespugli sui pendii dolci, più frequenti vicino agli angoli del confine. Spostando il limite di pendenza vedo sul terreno dove la pianta può crescere. Spostando la distanza dal bordo vedo dove aumenta il suo peso. Cambiando la dimensione delle chiazze vedo gli spazi vuoti allargarsi. In ogni momento posso leggere perché in un punto preciso manca un cespuglio. La camera, la selezione e il seed restano fermi.

**Prova iniziale da realizzare prima di estendere il catalogo.** Una regola, una rampa, uno slider per la pendenza massima. Mostrare la regola da sola, il suo effetto insieme alle altre e i cespugli realmente accettati. Passare da 15° a 35° e tornare a 15° deve riprodurre lo stesso risultato. Tutto avviene sulla mappa 2D di Regions e nella 3D Render Window collegata, senza salvare, riaprire celle o perdere i ritocchi. Se questo percorso non è leggibile e reattivo, correggerlo prima di moltiplicare le funzioni.

### Mandato concordato

- Un **Condition System** riutilizzabile nel motore. Un solo editor **Condition Item** nel Kit. Iniziare dal terrain, con gli stessi strumenti in **Objects** e **Landscape Textures**. I controlli frequenti restano immediati e l’utente può lavorare senza aprire l’editor avanzato.
- Due selettori principali nella finestra. **Context** viene scelto in base al punto di apertura e rimane modificabile. **Function** è una lista unica, piatta, ricercabile, limitata al contesto scelto. I parametri dipendono dalla funzione. Evitare sezioni con decine di funzioni, una tendina per categoria o una nuova finestra di anteprima.
- Tenere distinti il permesso di generare, la probabilità relativa, la forma della distribuzione e la trasformazione finale. Le regole devono poter favorire bordi, angoli, prossimità a oggetti e chiazze irregolari. Dare riscontro visivo anche quando due materiali si somigliano, la densità è già al massimo o una regola successiva annulla il risultato.
- Riutilizzare l’anteprima regionale, la gerarchia parent/child, il salvataggio globale e i dati giocabili esistenti. Prestazioni e fedeltà della preview sono parte della consegna. L’utente verifica personalmente il risultato prima della chiusura definitiva.

**Scelte progettuali proposte per rendere eseguibile il mandato.** I nomi inglesi dei nuovi controlli, il catalogo iniziale, le curve, gli esempi e le soglie di prova sotto sono una base per l’implementazione. Verificarli nel Kit. Se una soluzione equivalente si integra meglio, motivarla e conservare comportamento, semplicità e prove. Le funzioni per dungeon, attori, dialoghi, quest, magie e meteo dinamico sono estensioni future. Non implementare nuovi sistemi di gioco, acqua, strade o un editor a nodi per completare questa scheda.

## 2. Ripresa nel workspace e punto di partenza

1. Aprire il workspace `C:\Users\Drako\Desktop\Dread Origin Dev`. Usare il plugin locale Dread Origin, [istruzioni del gioco](../../AGENTS.md), [istruzioni del Kit](../../CreationKit/AGENTS.md) e [istruzioni del motore](../../../DreadEngine/AGENTS.md) insieme alla root del workspace. Per le priorità usare `dread-planning`. Per i confini fra repository partire da `dread-workbench`, quindi scegliere le guide pertinenti a Kit, UI, mondo, motore e verifiche.
2. Dalla root eseguire i comandi sotto. Esaminare i diff locali nei due repository. Al passaggio di consegne esistono modifiche locali importanti anche oltre gli ultimi commit. Conservare il lavoro di chi sta usando il progetto. **Passo Nord rimane in sola lettura.** Usare livelli e asset di prova temporanei per qualunque modifica persistente.
3. Il coordinatore si assegna DO-104 quando inizia lo sviluppo. Una sola scheda per tutte le tappe. Tenere l’avanzamento nel backlog, includendo il numero della tappa e la prima prova ancora da fare. Nessuna promozione automatica di altre schede.

```powershell
.\dread.ps1 board show DO-104
.\dread.ps1 board show DO-010
git -C DreadOrigin status --short
git -C DreadEngine status --short
```

### Cosa esiste oggi

| Passaggio | Comportamento da conservare | Punto di ingresso |
| --- | --- | --- |
| Regole | Fino a 16 regole texture e 32 regole oggetti per regione. Le texture hanno parent e child. Gli oggetti possono avere discendenti. Il seed regionale è condiviso. | [Flusso di authoring](../../CreationKit/README.md#generate-objects-in-a-region) e [dati unificati](../../CreationKit/bridge/unified_region_data.gd) |
| Bozza | Qt raggruppa modifiche, invia dati interi o differenze e verifica gli ID. Il worker usa quote salvate e dà precedenza alle partizioni vicine. La bozza ordinaria è limitata a 512 intervalli per asse. Il filtro oggetti **On surface** richiede già la griglia di pubblicazione. | [Sessioni](../../CreationKit/docs/architecture.md#interactive-preview-sessions) e [worker di bozza](../../CreationKit/bridge/region_draft_preview.gd) |
| Texture | I parent successivi hanno precedenza. Il primo parent idoneo in posizione zero assorbe il residuo se attivo. I child prendono solo dal proprio parent. Maschere R8 e risorse condivise. | [Generazione nativa](../../../DreadEngine/modules/crimson_world/crimson_region_generation.cpp), in particolare `TextureRule::take` e `write_sample` |
| Oggetti | Candidati radice su griglia mondo, chiazze di rumore per **Clustering**, figli intorno ai parent accettati. Il raggio, la scala, l’ordine dei rami e lo spazio occupato limitano i piazzamenti. | [Distribuzione attuale](../../CreationKit/bridge/region_object_generation.gd), `Scatter._branch`, `_roots`, `_sample`, `_occupied` |
| Impronte | **On surface** pesa il terreno generato prima di **Ground Texture**. Le impronte hanno casualità indipendente. Il paint manuale resta sopra. Il renderer applica anche i ritocchi locali agli oggetti. | [Impronte](../../../DreadEngine/modules/crimson_world/crimson_region_footprints.cpp), [ritocchi alla superficie](../../CreationKit/README.md#retouch-a-generated-surface) e [ritocchi agli oggetti](../../CreationKit/README.md#brush-objects-and-revert-regional-edits) |
| Pubblicazione | **Save Regions** pubblica regole, maschere e gruppi insieme. **Ctrl+S** coordina le bozze dei vari editor. Godot aggiorna le schede pulite e protegge le modifiche locali. Il gioco legge i dati pubblicati al caricamento. | [Persistenza](../../docs/architecture.md#scenes-and-ownership), [store](../../CreationKit/bridge/region_store.gd), [generatore](../../CreationKit/bridge/region_generation.gd) e [renderer condiviso](../../scripts/world/region_generated_objects.gd) |

**Relazioni con il piano esistente.** DO-010 è la base consegnata. DO-006 e DO-007 descrivono il calcolo locale e la qualità finale. DO-008 disciplina le sfumature delle texture. DO-009 definisce le prove di parità. DO-021 riguarda le misure e DO-029/030 i confini e l’isolamento. DO-032 riguarda la conservazione dei ritocchi. Leggere le rispettive schede prima della tappa pertinente. Riutilizzare quanto già disponibile nel checkout, che può essere più avanti della board. Partire sulle partizioni attualmente caricate. La consegna locale richiede un confronto esatto sulla zona richiesta anche se lo streaming selettivo dell’intero mondo sarà completato separatamente. Evitare di duplicare quelle attività o di dichiararle completate per effetto di questa scheda.

## 3. Come si usa nel Kit

### Dalla regola alla condizione

Mantenere gli alberi di **Objects** e **Landscape Textures**, i riferimenti alle risorse e i controlli comuni. Accanto alla regola selezionata rendere disponibile un comando con l’occhio e nome accessibile **Preview Rule**. Una sola riga compatta ospita la scelta della vista, preferibilmente nella toolbar della mappa. La finestra 3D resta libera. Si può attivare la stessa diagnostica da **View** quando il collegamento è disponibile.

```text
Regions  /  Objects  /  Desert Shrub
  Density           65 %         Radius           0.6 m
  Slope              0°  –  25°  On surface       Sabbia
  Distribution      Patches      Patch Size        18 m

  ▸ Additional Conditions (2)                        +
  ▸ Influences (1)                                   +

  Preview Rule       Selected    Combined    Result
```

Questo è uno schema di gerarchia. Conservare le altre proprietà esistenti, raccogliendo quelle occasionali in sezioni richiudibili. Non usare pulsanti permanenti per ogni operazione. Doppio clic o Invio modifica, menu contestuale per modifica, duplicazione, attivazione, rimozione e raggruppamento. La riga riassume la condizione in linguaggio leggibile, con unità e riferimento. Gli strumenti di analisi e la selezione visuale non sporcano il documento.

```text
Condition Item
  Context       [ Terrain Generation                 ▾ ]
  Function      [ GetDistanceToRegionBoundary        ▾ ]
  Region        [ Current Region                       ]
  Comparison    [ ≤ ]  [ 12.0 ] m
  Distance to current region boundary ≤ 12 m
                                  [ Cancel ]  [ OK ]
```

- **Context** parte da **Terrain Generation** per entrambe le schede. L’elenco include solo contesti registrati, più **All Functions** come accesso volontario al catalogo. Per provare il cambio di contesto senza creare gameplay fittizio, offrire una seconda vista utile sui getter già disponibili, ad esempio **World Geometry**, con funzioni geometriche condivise. Verificare anche la registrazione di un secondo consumatore in un test.
- **Function** mostra una sola lista ordinata. La ricerca combina parole, alias e nomi tecnici, senza vincoli di maiuscole. Digitare `distance boundary` trova il getter. Frecce, Invio ed Esc funzionano. Descrizione, tipo e unità sono disponibili nel tooltip. Per cataloghi estesi usare un modello Qt con righe visibili, filtro indicizzato e nessun caricamento anticipato di risorse.
- Cambiare **Context** filtra il catalogo senza cambiare il proprietario o il soggetto della valutazione. Mantenere la funzione se compatibile. Quando esce dal filtro, mantenere la bozza precedente recuperabile, richiedere la nuova scelta e bloccare la conferma di una riga incompleta. Nessuna sostituzione con la prima voce disponibile. Riaprendo una regola valida la funzione salvata deve essere visibile.
- Il contesto di esecuzione determina quali dati esistono. In **All Functions** spiegare perché una funzione richiede, ad esempio, un attore, una partita avviata o un parent. Un contesto diverso non crea tali dati. Mostrare **Run On** solo quando esistono più soggetti reali. Con un unico soggetto, ad esempio il punto campionato, implicarlo.
- Generare solo i parametri necessari. Numero con slider e campo preciso, bool con True/False, riferimento con picker e drag dal catalogo, thumbnail quando pertinente. Riutilizzare [regole visive e numeriche](../../CreationKit/docs/ui.md#numeric-input-and-preview-state). UI e tooltip in inglese. Controllare il form locale di riferimento del Creation Kit di Skyrim prima del lavoro UI, annotando eventuali limiti di accesso. Non attribuire a Skyrim formule interne non verificate.
- La modifica valida aggiorna la preview durante l’editing. **OK** applica una sola operazione alla bozza regionale. **Cancel**, Esc o chiusura della finestra ripristinano l’esatto stato precedente, incluse altre modifiche ancora da salvare. Un cambio di funzione con parametri incompleti lascia visibile l’ultima preview valida, marcata come precedente. **Ctrl+S** con dialogo attivo conferma solo una bozza valida prima di passare a **Save All**. In caso contrario indicare il campo da correggere, senza salvare una versione diversa da quella mostrata.

## 4. Anteprima e ispezione sul terreno

### Tre viste con un solo selettore

| Vista | Domanda | Cosa rappresenta |
| --- | --- | --- |
| **Selected** | Cosa fa il controllo che sto modificando? | Evidenziare il solo termine attivo. Per una soglia distinguere passa/escluso, per un’influenza mostrare il fattore 0–100%, per le chiazze mostrare il campo di distribuzione. Gli altri filtri non devono nascondere la causa. |
| **Combined** | Dove può funzionare questa regola con tutte le altre? | Applicare area, priorità, disponibilità del parent, filtri e pesi. Mostrare il peso combinato prima dell’estrazione casuale finale e distinguere le zone escluse. Per le texture rendere visibile la quota disponibile dal parent. |
| **Result** | Cosa verrà generato? | Render ordinario con le istanze effettivamente accettate, le texture composte e le impronte. In 2D disegnare i punti finali e la copertura risultante. Consentire di spegnere la diagnostica e guardare il materiale reale sotto la stessa luce. |

- A diagnostica attiva, selezionare una riga o muovere un controllo aggiorna la vista senza richiedere un altro clic. Non strappare all’utente una modalità scelta esplicitamente. La mappa deve funzionare anche quando la 3D Render Window è chiusa. Aprendo una vista 3D sullo stesso livello si condivide la medesima bozza. Una vista su un altro mondo non deve ricevere i dati.
- Usare un overlay semitrasparente sul rilievo con legenda breve, scala stabile, opacità regolabile e contorno leggibile. Distinguere una zona senza campioni da una zona valida di peso zero. Evitare scale ricalcolate sui soli valori visibili, che farebbero sembrare identici un peso del 5% e uno del 100%. Rendere visibili gli esiti anche su neve e sabbia e senza affidarsi solo alla distinzione rosso/verde.
- Una pendenza o un campo di distanza esistono ovunque sul terreno. La distanza da un parent scelto, il controllo dell’ingombro o una decisione casuale esistono per un candidato concreto. In questi ultimi casi disegnare candidati e motivi campionati, senza inventare una maschera continua. Per una regola figlia poter isolare il contributo di un parent reale.
- Contatori compatti relativi alla regola e all’area visualizzate, con ambito indicato. Per gli oggetti distinguere proposte, idonei e accettati. Per le texture distinguere quota disponibile, trasferita e finale. Con più regole sullo stesso asset o materiale conservare la provenienza prima dell’aggregazione. I conteggi mondiali esistenti non equivalgono a quelli nelle celle visibili.
- Per confrontare prima e dopo, proporre **Compare** a pressione momentanea con l’ultima versione pubblicata. Al rilascio o alla perdita del focus tornare alla bozza, mantenendo camera e seed. In assenza di una versione pubblicata, indicarlo. Non avviare un nuovo bake per confrontare due risultati già disponibili.

### Ispezione puntuale

Con la diagnostica accesa mostrare al passaggio del cursore un riepilogo breve. Il comando **Inspect** fissa il punto in coordinate mondo X/Z, così si può tornare allo slider senza perdere il campione. Esc libera il punto. L’ispezione esplicita non modifica la mappa. Proteggere navigazione, campionamento delle regioni e pennelli. L’utente deve poter ritrovare lo stesso punto passando da 2D a 3D.

Esempio illustrativo per un candidato, con valori simulati.

```text
Desert Shrub  ·  Cell (-1, 1)  ·  X -28.0 m  Z 41.0 m
Slope                  18° ≤ 25°                   Pass
Generated sand         72% ≥ 40%                   Pass
Distance to corner      6 m                        × 0.50
Candidate                                         Rejected
Nearest accepted plant  0.8 m    Required          1.2 m
```

Per ogni ispezione poter distinguere almeno i seguenti casi.

- Nessun candidato in quel punto. Mostrare i dati geometrici e, se possibile, la distanza dal candidato più vicino. Non attribuire una decisione casuale a un punto arbitrario.
- Fuori area, coperto da una regione a priorità maggiore, parent assente, superficie assente, condizione falsa, peso azzerato, estrazione casuale fallita, spazio insufficiente o limite di generazione. Se il candidato si è fermato prima, indicare i passaggi successivi come non valutati.
- Generato ma nascosto, eliminato o spostato da un ritocco locale. Distinguere il risultato generato da quello visibile con le modifiche manuali. Per una texture mostrare separatamente la copertura generata, l’impronta e l’eventuale copertura manuale.
- Risultato precedente, errore parziale o dati insufficienti. Un errore non deve apparire come una distribuzione vuota. Se la causa è `Ground Texture`, poter continuare a vedere le posizioni valide con l’avviso che mancano le impronte.

### Qualità, reattività e fiducia

1. **Draft Preview** durante il gesto. Dare un primo riscontro sulla porzione visibile, usando i valori già campionati quando cambia solo una soglia. Se temporaneamente rimane visibile un risultato vecchio indicarlo. Non far attendere la fine del trascinamento per il primo riscontro.
2. **Refining** dopo il rilascio o una breve pausa. Come punto di partenza provare i 200–300 ms di inattività di DO-007. Misurare separatamente il ritardo volontario e il tempo di completamento. Questa è una proposta di attesa, non una promessa di tempo finale.
3. **Full Quality** soltanto quando campo, maschere, istanze e impronte richieste per la zona dichiarata sono completi, alla griglia di pubblicazione e sulla revisione corrente. Revocare lo stato appena cambiano gli input. Per la mappa distinguerlo dall’eventuale riduzione dell’immagine a schermo. Una porzione esatta non certifica l’intero mondo.
4. Le quote oggi provengono dal terreno salvato. Se ci sono modifiche di sculpt ancora da pubblicare, mostrare **Using saved heights** e non certificare la corrispondenza con lo sculpt corrente. Dopo **Save Terrain** invalidare quote, normali e dipendenze interessate. Il semplice spostamento di uno slider non deve richiedere salvataggi.
5. Se arriva una revisione nuova o si annulla, impedire a quella vecchia di aggiornare immagini, istanze, contatori, stato o punto ispezionato. Su errore conservare l’ultimo risultato valido, con indicazione esplicita della causa. Riprovare sulla successiva modifica valida. Nessun aggiornamento dello stato può azzerare una bozza non salvata.
6. **Zero scritture ai dati di progetto durante l’anteprima.** I messaggi temporanei della sessione possono usare il trasporto esistente. Nessun file generato definitivo, notifica di pubblicazione, reload della scena o comando undo per l’accensione della diagnostica.

## 5. Contratto comune delle regole

### Responsabilità

| Livello | Valore | Esempio verificabile |
| --- | --- | --- |
| **Conditions** | Esito logico | Il punto è nella regione e la pendenza è al massimo 25°. |
| **Influences** | Fattore continuo | L’idoneità scende gradualmente da 1 a 0 fra 2 e 10 m dal bordo. |
| **Distribution** | Forma e densità spaziale | I cespugli formano chiazze irregolari di scala caratteristica 18 m. |
| **Placement** | Possibilità fisica e trasformazione | Scala, ingombro, distanza minima, rotazione, allineamento e interramento. |

Una condizione può vietare un punto. Un’influenza regola quanto lo si favorisce rispetto agli altri. Una distribuzione decide dove si propongono candidati o dove varia la copertura. Nessuna di queste opzioni deve consentire al child di consumare più copertura del parent o a due oggetti di violare le regole di separazione esistenti.

### Catalogo nativo e contesto

Realizzare nel modulo esistente `crimson_world` un nucleo C++ riutilizzabile. Tenere separati registrazione dei getter, validazione, piano di valutazione e dati acquisiti per la singola operazione. Evitare un motore di script arbitrari, un secondo interprete Qt o chiamate per texel attraverso il bridge. Esaminare per prima cosa eventuali registri già aggiunti nel frattempo.

Ogni descrittore specifica ID stabile, nome, alias, descrizione, tipo restituito, unità, parametri tipizzati e valori consentiti, contesti di ricerca, soggetti ammessi, dati necessari, fasi in cui il valore è disponibile e indicazione di quanto si può visualizzare in continuo. Qt acquisisce il catalogo dal motore e lo riusa. Il salvataggio contiene la funzione e gli argomenti, non il testo localizzato o il filtro di ricerca.

Il valutatore riceve una fotografia immutabile del mondo utile al lavoro richiesto. Preparare una volta i parametri, le risorse e i riferimenti. Risolvere gli ID prima dei cicli intensivi. Calcolare soltanto i valori effettivamente richiesti. Riutilizzare la stessa valutazione per risultato, overlay e ispezione. Attivare le spiegazioni dettagliate soltanto su richiesta. Nessuna interrogazione dell’albero di scena, apertura di asset o ricerca globale per ogni candidato.

### Catalogo iniziale proposto

| Funzione | Valore e convenzione | Dove può essere usata |
| --- | --- | --- |
| `GetSlope` | Gradi da 0 a 90, con lo stesso vicinato del calcolo effettivo | Texture e oggetti |
| `GetTerrainHeight` | Quota mondo in metri, anche negativa | Texture e oggetti |
| `IsInsideRegion` | Appartenenza geometrica all’area, distinta dal peso della transizione | Entrambi, regione corrente o riferimento valido |
| `GetDistanceToRegionBoundary` | Minima distanza X/Z in metri dal contorno effettivo | Entrambi, inclusi contorni multipli |
| `GetDistanceToRegionCorner` | Distanza in metri dal vertice significativo più vicino del confine | Entrambi, con la convenzione geometrica sotto |
| `GetLandscapeTextureWeight` | Copertura generata di un Texture Set in [0,1], esposta in percentuale | Oggetti dopo la generazione delle superfici |
| `GetDistanceToParent` | Distanza orizzontale dall’istanza del parent a cui appartiene il candidato | Solo oggetti figli |
| `GetDistanceToObject` | Distanza orizzontale dal piazzamento pertinente più vicino entro un raggio di ricerca in metri | Oggetti con sorgente generata già risolta, escludendo sé stessi |
| `GetNoiseValue` | Campo deterministico normalizzato in [0,1], con scala in metri e seed derivato | Entrambi, quando serve una condizione o una modulazione esplicita |

Precisare come si gestiscono i casi ambigui prima di estendere i getter.

- Il bordo di una regione è il contorno della sua copertura geometrica, indipendente dalle celle, dalla triangolazione, dai confini tra partizioni e dalla dissolvenza grafica. Una sovrapposizione interna alla stessa regione non introduce un secondo margine. Verificare isole, ritagli e giunti dei poligoni dopo Paint Map e Merge Areas.
- Per gli angoli usare variazioni significative di direzione. Ignorare vertici collineari, microsegmenti e rumore del pennello. Definire una tolleranza in metri e una soglia angolare documentate, riproducibili e indipendenti dallo zoom. Un quadrato con lati suddivisi deve produrre quattro angoli. Un’area priva di angoli significativi deve poterlo segnalare. Lasciare intatto il poligono dell’autore.
- Per la distanza da altri oggetti partire da un insieme di riferimento già generato, indicizzato nello spazio e con raggio finito. Validare l’ordine delle dipendenze, vietare cicli, auto-riferimenti e dipendenze da elementi futuri del proprio ramo. Un vicino assente nel raggio è un esito previsto, diverso da una sorgente di dati indisponibile. Definire un esito esplicito, per esempio **No match** con condizione di prossimità falsa e influenza di prossimità nulla. Non sostituire la distanza con zero. I prop manuali richiederebbero una fotografia e un’invalidazione proprie.
- Non attivare funzioni di distanza dall’acqua, dalle strade o di meteo corrente sulla base di dati fittizi. Aggiungerle quando esistono sorgenti affidabili e stabili per entrambi i percorsi, bozza e pubblicazione. Fino ad allora testare il meccanismo dei contesti con dati reali di geometria e con registri di prova.

### Composizione, dati e compatibilità

- Le condizioni numeriche ammettono confronti, intervalli e unità coerenti. I booleani mostrano il valore atteso. Raggruppare con **All** e **Any**, consentire **Not** su termine o gruppo, mostrare la struttura senza precedenze implicite. Una lista senza condizioni attive lascia passare. Saltare i termini disattivati anche dentro **Any**. Rifiutare i gruppi esplicitamente vuoti durante la modifica o normalizzarli in modo dichiarato. Un dato obbligatorio non disponibile produce un errore, mai un successo dovuto a **Not**.
- I controlli rapidi esistenti sono la fonte dei rispettivi vincoli. Compilarli nel medesimo piano delle condizioni aggiuntive, combinati con **All** alla radice. Non serializzare due copie dello stesso vincolo. Lasciare intatto un gruppo avanzato quando si cambia uno slider semplice. Per una logica come `pendenza < 10° OR quota > 300 m`, con il filtro rapido di pendenza neutro, verificare che cambiando scheda o riaprendo il livello l’espressione resti identica. **On surface** è un peso continuo esistente, la soglia su un Texture Set è un filtro esplicito.
- Conservare i record in `_creation_kit_regions`. Per ogni regola si propongono i campi opzionali `rule_id`, `conditions`, `influences` e `distribution`, più la versione del formato quando occorre. Ogni termine riferisce ID funzione, argomenti tipizzati, operatore e valore oppure profilo di risposta. Validare numeri finiti, unità, limiti di complessità, profondità, risorse, riferimenti e versioni anche in lettura. Rifiutare pubblicazioni invalide con regione, regola, campo e motivo. Conservare la bozza recuperabile e i dati originali.
- Non usare l’indice visuale come ID. Conservare l’ordine di authoring, aggiornare i parent all’operazione di riordino, dare nuovi ID alle copie rimappando i riferimenti interni. Segnalare riferimenti pendenti quando si elimina una sorgente. Oggi l’indice influenza anche il seed. Congelare i risultati storici prima di introdurre ID nuovi. Nessuna riscrittura al semplice caricamento. Campi assenti o profili neutri devono riprodurre le regole precedenti.
- Separare la casualità di proposte, selezione, trasformazioni, figli e impronte. Non consumare estrazioni aggiuntive per debug, campionamento o ordinamento della tabella. Rendere deterministici i nuovi flussi mediante seed, identità stabile, coordinate mondo e chiave del candidato. Mantenere il percorso storico dove il nuovo algoritmo altererebbe dati esistenti.

### Influences e Distribution

**Influenza.** Riutilizzare lo stesso getter del filtro e trasformare il valore in un fattore continuo. Esporre due estremi con unità, direzione crescente/decrescente, intensità e una piccola curva con il punto ispezionato. Iniziare con **Linear** e **Smooth**. A intensità nulla il fattore vale 1. A intensità piena coincide con la curva. Esporre la percentuale locale e quella combinata. Definire cosa accade se gli estremi coincidono e rifiutare intervalli invertiti. L’inversione della direzione è un comando esplicito.

Proposta per la prima versione. Normalizzare il campione nell’intervallo limitandolo a [0,1]. Con **Smooth** usare `t² × (3 − 2t)`. Per favorire le vicinanze invertire la curva. Con intensità `a` ottenere `1 − a + a × curva`. Moltiplicare tra loro i fattori con identità 1, separatamente dalla densità e dal filtro di superficie già esistenti. A distanza 2, 6 e 10 m una curva decrescente 2–10 m al 100% deve dare 1, 0,5 e 0. Al 50% deve dare 1, 0,75 e 0,5. Una preferenza relativa può ridurre il totale. Evitare di promettere un numero fisso di piante o di compensare silenziosamente la densità.

**Distribuzione.** Conservare il comportamento attuale in assenza delle nuove impostazioni. Proporre **Uniform** come disposizione senza aggregazione aggiuntiva e **Patches** per le chiazze. Tenere separati **Density**, raggio di ingombro, intensità di aggregazione, scala fisica delle chiazze e irregolarità. Mostrare controlli pertinenti al solo modo selezionato. Nessun doppio passaggio che applichi sia il vecchio clustering sia la nuova aggregazione.

- Valutare un campo coerente in coordinate mondo con seed stabile, scala in metri e deformazione controllata del contorno. L’intensità zero deve neutralizzare la modulazione. La dimensione delle chiazze deve poter cambiare senza cambiare il raggio di esclusione. Una densità del 100% non deve annullare una maschera di chiazze esplicitamente attiva.
- Bordi, angoli e prossimità usano le **Influences**. Combinare la distribuzione irregolare con una distanza da un angolo e un’esclusione per pendenza. Evitare un algoritmo separato per ogni combinazione. Per i child mantenere il limite spaziale del parent. Per le texture mostrare soltanto i parametri pertinenti alla copertura.
- Misurare la concentrazione oltre al conteggio totale. A seed fisso e a densità confrontabile, confrontare occupazione di quadrati di lato noto, frazione di quadrati vuoti e vicinanza fra punti. Ripetere su più seed. Dimezzare il numero di oggetti può aumentare i vuoti anche senza creare gruppi. Usare un controllo uniforme con lo stesso numero di punti prima di attribuire il risultato al clustering.

### Ordine di valutazione da preservare

1. Geometria regionale completa, priorità, transizioni, quote e vicinato di pendenza. Usare coordinate mondo anche durante lo spostamento dell’origine di streaming.
2. **Landscape Textures**. Applicare filtri e fattori alla quota effettivamente disponibile, inclusi i percorsi ottimizzati per densità 100%. Per un child restituire al parent la parte non consumata. Evitare buchi e pesi duplicati. Conservare la precedenza e la base di riserva. Verificare che un’influenza sulla base sia visibile o segnalare l’assenza di un materiale sottostante distinto. Per il falloff di quota e pendenza riutilizzare il contratto DO-008, senza confonderlo con la transizione geografica o il pennello.
3. **Objects**. Consultare solo le superfici generate prima delle impronte. Separare proposta, peso di ammissione, competizione per lo spazio e trasformazione finale. La sequenza storica effettua già alcuni scarti di distanza in `_roots` prima di `_sample`. Tracciare l’ordine effettivo. Per nuove distribuzioni evitare che un candidato vietato dalla propria condizione blocchi un vicino idoneo. Provare una radice, due radici concorrenti e un figlio. Il child viene proposto soltanto da un parent accettato.
4. **Ground Texture**. Applicare le impronte dopo i piazzamenti, una volta per risultato, partendo dalle maschere pulite. Una palma che genera ghiaia non può soddisfare il proprio filtro tramite quella stessa ghiaia. Per generare un cespuglio vicino alla palma usare il parent o la distanza dall’oggetto. Vietare letture cicliche di una copertura ancora in costruzione.
5. Comporre paint e ritocchi manuali al livello già previsto. Una pianta spostata localmente può avere un’impronta precedente indipendente. Se la nuova distribuzione elimina il punto a cui era legato un ritocco, conservarne il dato e indicare la mancata corrispondenza. Nessun abbinamento arbitrario alla pianta più vicina.

## 6. Punti tecnici da seguire e rischi

| Percorso | Intervento e rischio da coprire |
| --- | --- |
| [Editor oggetti](../../CreationKit/src/RegionObjectEditor.cpp) e [texture](../../CreationKit/src/RegionTextureEditor.cpp) | Riutilizzare la sezione e il form delle condizioni. Verificare `updateDetails/edit/publishTree`, `updateControls/editRule/publishRules` e `AuthoringTree::orderRole`. Tenere separati selezione, ordinamento e struttura salvata. |
| [RegionDialog](../../CreationKit/src/RegionDialog.cpp) | Attualmente `editObjectRules` e `editField` seguono percorsi diversi. Estendere `exchangeFields` e `regionCommand` per ripristinare anche le texture e la selezione. I nuovi slider dinamici vanno registrati anche dopo la scansione iniziale. Un trascinamento produce un undo. Preservare **Ctrl+Z/Y**, cronologia dei confini e **Ctrl+S**. |
| [Mappa](../../CreationKit/src/RegionMap.cpp) e [vista condivisa](../../CreationKit/src/PreviewViewport.h) | In `paintEvent` comporre la diagnostica col rilievo mantenendo sopra i bordi, le maniglie e il pennello. In 3D mantenere la sessione e l’inquadratura. Evitare un secondo renderer. In assenza della vista 3D fornire alla mappa i dati dallo stesso calcolo tramite worker senza finestra, evitando un secondo algoritmo Qt. |
| [Worker](../../CreationKit/bridge/region_preview.gd), [overlay](../../CreationKit/bridge/region_terrain_overlay.gd) e [input](../../CreationKit/bridge/region_view_edit.gd) | Separare la visualizzazione dal picking di aree e dal paint. Conservare **R**, **B**, **F**, Ctrl+destro, pan, rotellina, Tab e navigazione. Nessuna perdita di rendering passando dal dialogo alle altre finestre. |
| [Dati e validazione](../../CreationKit/bridge/unified_region_data.gd) | `_textures`, `prepare_objects` e `prepare` ricostruiscono i record campo per campo. Gestire sia i percorsi JSON sia i riferimenti Godot. Provare `Unified.same` dopo la riapertura. Controllare anche la validazione della bozza, che può seguire un percorso diverso. |
| [Calcolo temporaneo](../../CreationKit/bridge/region_draft_preview.gd) | Riesaminare `sameLandscape` in Qt, poi `_project`, `_rows_for`, `_paint_inputs`, `_uses`, `_generate` e `_finish_generation`. Individuare dipendenze in gruppi e influenze anche quando `surface` è vuoto. Un getter che legge una maschera deve ottenere la risoluzione e la revisione corrette. |
| [Pubblicazione](../../CreationKit/bridge/region_generation.gd) e [ricarica editor](../../addons/creation_kit_sync/publication.gd) | Riutilizzare valutazione e ordine della preview esatta, verificare le revisioni prima della sostituzione. Controllare anche parti fuori vista, salvataggi durante il calcolo, conflitti, rollback e propagazione alle schede pulite di Godot. |
| [Modulo nativo](../../../DreadEngine/modules/crimson_world/crimson_region_generation.h) | Condividere il calcolo numerico tra texture e oggetti. Valutare i candidati in blocchi e usare strutture compatte, senza trasferire una mappa JSON per candidato. Mantenere una sola implementazione delle formule tra bozza, diagnostica e pubblicazione. |

### Costi e bordi da affrontare subito

- Raggruppare le modifiche a raffica e riutilizzare gli ID delle richieste della sessione. L’attuale coda Qt parte da 16/60 ms. Misurare prima di cambiare questi valori. Identificare risultato e diagnostica con mondo, revisione degli input, partizione, regola, termine e qualità. Non scambiare revisioni su disco, sequenze di input e ID di lavoro.
- Calcolare su worker interrompibili con dati immutabili. Nessuna attesa sincrona dell’intero mondo nel thread di rendering o Qt. Dare priorità alla zona visibile, limitare gli upload per frame, rilasciare le risorse obsolete. Conservare soltanto la diagnostica richiesta, con memoria limitata. Trasferire immagini o blocchi compatti e riassunti. Ispezionare un candidato a richiesta.
- Considerare l’unione fra vecchia e nuova area, regioni sovrapposte, fonti consultate e margine massimo delle dipendenze. `_rows_for` oggi può ritagliare i poligoni. Calcolare distanze e angoli sul contorno reale. Il margine di lettura può superare il falloff geografico. Usare il vicinato delle quote di `_padded` e le sorgenti oltre il bordo per figli, prossimità e impronte. Ogni candidato va emesso da una sola partizione.
- Conservare la cache delle coperture antecedenti alle impronte. Cambiare solo una condizione oggetti non deve rigenerare la superficie di base se gli input restano compatibili. Invalidare anche le dipendenze indirette quando cambiano parent, priorità, materiali, geometria o terreno salvato. Cambiare solo la vista diagnostica non modifica l’esito.
- Rispettare i limiti correnti di 32.768 istanze, 262.144 candidati e 4.000.000 controlli di prossimità per partizione. Indicizzare le sorgenti, evitare confronti fra tutte le coppie. Gestire sforamenti con un errore recuperabile e dati di costo. Evitare tagli silenziosi e aumenti arbitrari dei limiti.

## 7. Prima urgenza — spiegare e correggere i limiti di generazione

L’utente ha segnalato lo screenshot **“Too many overlapping object candidates. Reduce density or split the rules.”** mentre cambia densità, parent, raggi e dimensioni. Affrontare il problema nell’attuale generatore prima di aggiungere moltiplicatori e regole spaziali. Il lavoro comprende sia l’efficienza del calcolo sia la chiarezza di ciò che si sta chiedendo al generatore.

### Cosa fanno davvero i controlli oggi

Nel [generatore oggetti](../../CreationKit/bridge/region_object_generation.gd) un parent può essere a sua volta figlio. I controlli si leggono rispetto alla riga selezionata e al suo **genitore immediato**. Una radice genera sul terreno. Un figlio ripete una distribuzione locale per ciascuna istanza accettata del suo parent. Se non passa alcun parent, il ramo produce zero figli.

| Controllo della riga | Radice, ad esempio palma | Figlio, ad esempio cespuglio |
| --- | --- | --- |
| **Density** | Regola la quantità di proposte nella regione. Per una zona uniforme il riferimento prima dei filtri è circa area divisa per `(2 × Radius)²`, moltiplicata per la frazione di densità. La griglia può essere diradata alle basse densità. | Probabilità per singolo tentativo locale attorno a ogni parent accettato. Non è la percentuale di parent che avranno un figlio, né una densità globale del mondo. |
| **Radius** | Raggio di spazio riservato. Determina anche il passo di partenza, quindi aumentando il raggio si riduce il numero di proposte. | Raggio di spazio riservato **dal figlio**, usato anche per calcolare quante posizioni tentare per parent. A parità di area, dimezzarlo genera circa quattro volte i tentativi. |
| **Parent radius** | Non applicabile. Nascondere il controllo per una radice. | Raggio massimo della zona attorno all’origine del parent in cui si propongono i figli. Raddoppiarlo quadruplica circa i tentativi. Non è la dimensione fisica del parent. |
| **Size ±** | Variazione della scala del modello. Modifica anche l’ingombro usato nella separazione. | Stesso effetto sul figlio. Non cambia direttamente il numero di tentativi calcolato usando il raggio nominale. |
| **Clustering** | La densità varia in chiazze nello spazio mondo. | Le posizioni si concentrano verso un centro locale associato al parent. Può aumentare gli scarti per spazio senza diminuire il costo iniziale. |
| **Paint radius** | Solo l’impronta di Ground Texture. | Come per la radice. Non regola la distanza fra piante o la quantità di figli. |

Per due istanze senza legame di discendenza il controllo usa la somma dei raggi scalati. Due cespugli di raggio 0,37 m con scala 1 richiedono 0,74 m tra i centri. Un figlio può sovrapporsi ai propri antenati, mentre deve rispettare fratelli e altri oggetti. Per garantire un anello libero intorno al tronco usare un limite minimo sulla distanza dal parent. Il solo **Parent radius** indica la distanza massima.

### Esempio riproducibile con i parametri salvati

Valori letti in sola lettura dalla regione **Desert** di Passo Nord alla stesura del piano. Sono un esempio delle impostazioni persistite. Lo screenshot non rivela i valori della bozza che ha raggiunto il limite. Riprodurre il profilo su un livello temporaneo.

- Palma **Coconut Palm Broad Crown**, radice con Density 30%, Radius 1,55 m e Size ±15%. Il terreno e gli altri vincoli determinano quante palme sono davvero accettate.
- **Leafless Low Scrub Compact**, figlio con Density 43,3%, Radius 0,37 m, Parent radius 6,64 m, Clustering 78,9% e Size ±15%. Per un figlio abilitato a densità positiva, il codice calcola `max(1, round(π × ParentRadius² / (2 × Radius)²))` tentativi **per parent**. Prima di estrarre la probabilità sottrae dal budget tutti i tentativi moltiplicati per i parent accettati.

| Parent radius | Radius figlio | Tentativi per palma | Attesi dopo il solo 43,3% | Tentativi con 100 palme ipotetiche |
| --- | --- | --- | --- | --- |
| 3,32 m | 0,37 m | 63 | 27,3 | 6.300 |
| 6,64 m | 0,37 m | 253 | 109,5 | 25.300 |
| 13,28 m | 0,37 m | 1.012 | 438,2 | 101.200 |
| 6,64 m | 0,74 m | 63 | 27,3 | 6.300 |

La stima dopo Density è una media, gli esiti reali a seed fisso sono discreti. Seguono altri scarti. **Ridurre la densità del figlio può diminuire il lavoro di prossimità, ma oggi non diminuisce il budget iniziale dei tentativi del ramo finché la densità è positiva.** Modificare il raggio della palma influenza invece il numero di parent disponibili per tutto il ramo. Ogni livello successivo moltiplica per gli elementi accettati al livello immediatamente precedente.

### Diagnosi verificata sul sorgente e lavoro da fare

1. Il messaggio dello screenshot viene da `Scatter._occupied`. Il contatore `checks` parte da 4.000.000 per partizione. Anche `_coverage` lo consuma per aree e priorità. Non misura il numero di sovrapposizioni reali, il numero di piante o tutti i confronti del generatore. La regola che lo esaurisce può essere diversa da quella che ne ha consumato la maggior parte.
2. `prepare` dimensiona una griglia unica sul maggiore diametro potenziale delle regole attive, inclusa la variazione di scala. Una specie grande può far finire molti oggetti piccoli nello stesso settore. `_occupied` visita fino a nove settori e sottrae `items.size()` prima del ciclo, anche quando il primo confronto sarebbe sufficiente. `_coverage` addebita uno o più contorni con un criterio preventivo. Il costo può essere sovrastimato. Misurare il caso misto prima di scegliere una correzione.
3. Separare le diagnosi di tentativi (`_budget`, 262.144), costo geometrico, ricerche di vicinato, istanze accettate (32.768) e impronte. I controlli fra proposte in `_roots` seguono un altro percorso. Misurarli separatamente. Rilevare lavoro prenotato, elementi realmente visitati, distanze calcolate, rifiuti effettivi e tempo per categoria. Conservare limiti di sicurezza contro input patologici. Vietare correzioni basate sul solo aumento delle soglie.
4. Creare prove per raggi molto diversi, figli densi, tanti poligoni, primo vicino già bloccante e controllo senza sovrapposizioni. Confrontare con una verifica esaustiva su un insieme piccolo. Ridurre scansioni e addebiti inutili, per esempio conteggiando le visite effettive e usando griglie per classi di raggio con ricerca geometrica completa. Includere il margine per i raggi grandi e gli antenati, punti sul bordo e coordinate negative. A input in precedenza validi preservare posizioni, priorità, seed e assenza di compenetrazioni vietate.
5. Se rimane un carico reale eccessivo, interrompere in modo controllato. Mantenere la bozza modificabile e l’ultima preview valida identificata come tale. Una stima prudenziale è informativa, non un blocco preventivo se la richiesta potrebbe essere valida. Nessun alleggerimento automatico delle regole, salvataggio incompleto o cambio silenzioso di seed.

### Feedback richiesto durante il gesto

All’interno di **Objects**, vicino al parametro in uso, rendere chiaro il suo significato prima che arrivi un errore. Esempio di presentazione compatta con il ramo precedente.

```text
Desert  /  Coconut Palm  /  Low Scrub
  Density per attempt     43.3 %
  Object radius            0.37 m
  Spread around parent     6.64 m
  253 attempts per palm  ·  ~110 after density, before spacing
```

- Per una radice indicare la stima per superficie, ad esempio per ettaro, e l’area realmente considerata. Per un figlio riportare il nome del parent e la stima per istanza. Alla fine del calcolo sostituire le stime con conteggi misurati chiaramente distinti. Non scambiare ultimi dati validi per risultati attuali.
- Su mappa e terreno evidenziare un parent campione, cerchio del raggio di distribuzione, piccoli dischi d’ingombro dei figli e marcatori distinti per accettati e scartati. L’ispezione può isolare quel parent. Mostrare una sola causa per il singolo scarto. Evitare migliaia di dischi per l’intero mondo.
- Inviare dal worker un codice strutturato, fase, regione, ID e percorso della regola, partizione, utilizzo/limite, primo punto di arresto e maggiori contributori. Mantenere il messaggio leggibile di compatibilità. Propagare i dettagli anche attraverso `_fail`, `_report`, risposta di pubblicazione e `showRegionPreviewResult`. Restare coerenti con la revisione della bozza.
- Una sola riga persistente, espandibile su richiesta, con **Show rule** e **Show on map**. Portare alla riga corretta anche con colonna riordinata. Per contatori aggregati non attribuire il problema a una singola pianta. Mostrare una mappa dei costi solo quando sono disponibili misure spaziali. Nessuna cascata di popup durante il trascinamento.
- Proporre la correzione coerente con la causa. Per troppi tentativi figli mostrare l’effetto di ridurre il raggio di distribuzione o aumentare il raggio del figlio. Per vicinato affollato mostrare i contributori e la separazione. Per molte aree indicare i contorni coinvolti. Per troppe istanze suggerire interventi sul ramo con più accettati. Dividere regole nella stessa partizione non rinnova il budget. Non proporlo genericamente.
- Esempio per il caso dello screenshot, da compilare con dati effettivi. **“Spacing check limit reached in {partition}. Showing the previous preview.”** Nei dettagli indicare ramo, conteggi, quanto ha consumato il ramo più oneroso e una modifica pertinente. Alla correzione riuscita eliminare avviso ed evidenziazione automaticamente.
- Possibile estensione da valutare solo dopo la prova del flusso base. Se l’obiettivo artistico è “cespugli sotto il 30% delle palme, da due a cinque ciascuna”, una modalità esplicita con probabilità per parent e quantità per parent sarebbe più diretta. Non reinterpretare la Density esistente e non cambiare i vecchi mondi per introdurla.

## 8. Sequenza di implementazione

Lavorare in ordine, chiudendo il percorso visibile di ogni tappa prima di estendere il successivo. I numeri sono checkpoint della stessa scheda. Se il lavoro riprende in un’altra sessione, consultare l’avanzamento della scheda e le prove già registrate.

| Tappa | Consegna concreta | Prova di uscita |
| --- | --- | --- |
| 0. Baseline e avviso | Riprodurre il profilo della sezione 7 in ambiente temporaneo. Strumentare tentativi, copertura e vicinato. Correggere conteggio e ricerca, distinguere limiti reali e falsi allarmi. Aggiungere stima locale, raggi, spiegazione e recupero. | Riproduzione prima/dopo con parametri, tempi e contatori. Un caso misto prima penalizzato si risolve senza nascondere oggetti. Un caso davvero eccessivo resta protetto e la bozza torna valida correggendo il parametro. |
| 1. Prima regola visibile | Implementare il nucleo minimo, soglia di pendenza e passo completo dalle due viste al salvataggio. Esportare dal calcolo reale maschera ed esiti. | Rampa 15° → 35° → 15°, confronto a seed fisso, ispezione di uno scarto, annullamento senza modificare il disco. |
| 2. Editor e persistenza | Registro tipizzato, **Context**, **Function**, parametri, condizioni composte e filtri rapidi nei due editor. Accessibilità, riferimenti, cronologia e compatibilità. | Ricerca e cambio contesto anche con funzioni condivise. Un gruppo negato e un riferimento a un Texture Set sopravvivono a riordino, undo, redo, salvataggio e riapertura. |
| 3. Influenze | Curve e diagnostica per pendenza, quota, bordi, angoli, parent e sorgenti spaziali. Controllare le dipendenze prima di valutare. | Esempio 2–10 m, quadrato suddiviso, regione irregolare e due istanze di riferimento ai lati di un confine. Raw, fattore e risultato concordano. |
| 4. Distribuzioni | Separare dimensione, aggregazione e irregolarità delle chiazze dall’ingombro. Mantenere il percorso precedente e il limite dei parent. | Misure con seed ripetibili, controllo uniforme a pari conteggio e variazione visibile delle chiazze. Le impronte non spostano gli oggetti. |
| 5. Qualità e prestazioni | Completare il calcolo locale esatto, le cache, le revisioni e il recupero su errore. Verificare anteprima, maschere, figli e impronte sulle partizioni adiacenti. | Input a raffica, uscita e ritorno della camera, cambio livello, annullamento e salvataggio durante il calcolo. Nessun risultato obsoleto o ripristino parziale. |
| 6. Consegna integrata | Pubblicazione nel progetto, editor Godot già aperto in prova controllata, riapertura in gioco, prove grafiche, documentazione e breve guida di verifica manuale. | Confronto sui dati, immagini, tempi, limiti residui e passaggi per l’utente. Lasciare la scheda da verificare finché manca la conferma manuale. |

### Casi di prova obbligatori

**A. Controlli e assenza di regressioni.** Caricare un mondo senza i nuovi campi. Confrontare prima/dopo le maschere R8 per percorso e coordinata, le trasformazioni canoniche raggruppate per asset e i riferimenti alle risorse. Controllare una gerarchia di tre livelli, ramo disabilitato, zero parent, densità 0 e 100, variazione scala, materiali duplicati, un riferimento eliminato e un ciclo. Conservare algoritmo e seed dei vecchi dati nei casi prima riusciti. Controllare che l’apertura da sola non richieda un salvataggio.

**B. Limiti.** Esercitare per ciascun contatore un caso sotto la soglia, uno esattamente al limite e uno oltre, anche tramite un budget ridotto in prova. Misurare separatamente il caso reale al budget di produzione. Verificare che un blocco al primo vicino non contabilizzi tutto il settore. Distinguere il ramo dominante da quello che incontra per ultimo la soglia. Confrontare anteprima e pubblicazione quando il limite viene raggiunto. Un errore non pubblica dati parziali. Controllare che la prima modifica valida ripristini risultati e stato senza reload.

**C. UI.** Provare i due temi e scale Windows 100, 125, 150 e 200%. Catalogo sintetico grande, ricerca per alias e più parole, tastiera, campi decimali, selezione risorse, sostituzione per trascinamento, ridimensionamento e schermate strette. Verificare **OK**, Esc, chiusura, **Save All**, un solo undo per gesto, redo e riapertura dopo riordino. Verificare che selezione, overlay, ispezione e confronto da soli non generino modifiche. Cambiare finestra durante l’orbita e controllare il rendering reale.

**D. Parità spaziale.** Costruire una scena temporanea con due celle confinanti, poi due partizioni, una coordinata negativa, un pendio con soglia esatta, un’isola e due regioni sovrapposte. Due regole usano lo stesso materiale. Collocare un parent vicino al bordo, figli e impronta che lo attraversano, una roccia manuale, una pianta ritoccata e un tratto di paint a mano. Provare ordine di caricamento inverso e confronto con generazione continua. Le diagnosi di regola restano distinte prima di sommare lo stesso materiale.

**E. Pubblicazione.** Congelare seed, quote e revisione. Confrontare **Full Quality** con l’output pubblicato e con un processo di gioco nuovo. Pesi R8 identici per materiale e posizione, stessa appartenenza e numero di istanze, trasformazioni equivalenti in coordinate mondo con tolleranza esplicitata. Controllare le immagini a camera, luce, LOD e meteo equivalenti. Verificare anche la vegetazione al vento, le collisioni e i ritocchi. Salvare durante il calcolo, simulare un conflitto, provocare un errore delle sole impronte e riaprire dopo un errore di pubblicazione. Conservare gli hash dei dati dell’autore durante la sola preview.

**F. Prestazioni.** Ripetere a cache fredda e calda lo stesso tragitto e la stessa sequenza di modifiche prima e dopo, con livello piccolo e caso denso. Annotare hardware, build, renderer, risoluzione e celle interessate. Riportare latenza input → primo feedback, rilascio → risultato esatto, frame time CPU/GPU mediano, p95, p99, massimo, memoria di picco e residua, lavori cancellati e quantità di dati trasferiti. Verificare che una raffica non formi una coda crescente e che spegnere la diagnostica ne liberi le risorse. Separare tempo di calcolo da blocchi della UI. Nessuna approvazione basata sui soli FPS medi.

### Verifiche da riusare

- [Qt e finestre](../../CreationKit/docs/verification.md#qt-layout-checks). Estendere `region_object_editor`, `region_texture_actions`, `unified_regions`, `region_map`, `region_map_paint`, `save_all` e prove mirate dell’editor delle condizioni.
- [Test nativi](../../../DreadEngine/modules/crimson_world/tests/test_region_generation.h) per soglie, campioni, pesi, rumore, gerarchie e bordi. Aggiungere prove del registro e degli indici spaziali con conteggio dei casi eseguiti. Controllare che il filtro dei test includa i casi nuovi.
- [Prove regionali](../../CreationKit/docs/verification.md#generated-region-objects). Estendere `region_object_records.gd`, `region_object_generation.gd`, `region_generation.gd`, `region_draft_preview.gd`, `region_objects_preview.gd`, `region_paint_retouch.gd`, `generated_prop_edits.gd`, `region_generated_wind.gd` e `region_objects_round_trip.gd`. Il vecchio `region_overlay_probe.gd` richiede una scena ritirata. Adattarlo a un livello temporaneo prima di usarlo come prova.
- [Misure con rendering](../../CreationKit/docs/verification.md#rendered-probes-and-timing) e [finestre reali](../../CreationKit/docs/verification.md#windows-and-visibility). Le prove headless non dimostrano la leggibilità delle maschere o l’assenza di scatti. Seguire le istruzioni della root per i permessi di verifica manuale.
- Dalla root consultare il piano dei controlli prima di eseguirli. I comandi qui sotto senza `--run` elencano cosa fare. Per l’esecuzione autorizzata aggiungere `--run` ai controlli pertinenti, uno alla volta per le due prove di pubblicazione, con editor del progetto chiuso. Usare il percorso di build ordinario e i binari installati. Chiedere di salvare e chiudere una specifica applicazione solo se impedisce effettivamente la consegna, dopo avere finito la preparazione possibile.

```powershell
.\dread.ps1 check engine-terrain kit-regions
.\dread.ps1 check kit-region-round-trip
.\dread.ps1 check kit-editor-publication
```

## 9. Consegna alla persona che prova il Kit

Aggiornare le istruzioni effettive del Kit e il tutorial sulle regioni dopo l’implementazione. Nella scheda indicare prove eseguite, limiti e prove ancora da fare. Riferire le misure anche se sfavorevoli. Fornire un percorso di verifica di pochi minuti.

1. Selezionare un parent e un child. Mostrare sulla mappa i due raggi e i tentativi per parent. Variare separatamente Density, Radius e Parent radius.
2. Isolare la pendenza, aggiungere un’influenza verso gli angoli e passare a chiazze irregolari. Puntare un vuoto e identificare il motivo con **Inspect**.
3. Provare un’impostazione deliberatamente costosa nella scena di prova. Trovare il ramo responsabile dal messaggio, correggerlo e verificare il recupero immediato. Tornare allo stato iniziale con undo.
4. Attendere la qualità finale sull’area richiesta, salvare una volta e verificare il risultato riaperto in Godot e in gioco, inclusi i ritocchi manuali.

Durante l’implementazione solo il coordinatore aggiorna la [board](README.md#aggiornare-una-voce). Alla consegna lasciare **VERIFY** se resta la prova dell’utente. Registrare **DONE** soltanto con evidenza tecnica e conferma manuale. Non modificare lo stato di altre schede sulla base di questa pianificazione.
