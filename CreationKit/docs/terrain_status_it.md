# Piano di lavoro del Dread Creation Kit

**13 dicembre 2026 · Terreno e costruzione del mondo**

> **Archivio del 13 dicembre 2026.** Il [backlog](../../docs/planning/backlog.md) conserva lo stato corrente, le priorità e le prove. Consulta la [guida della board](../../docs/planning/README.md) per riprendere il lavoro. Le voci aperte, le raccomandazioni e i comandi futuri qui sotto descrivono il momento della migrazione.

**Obiettivo di utilizzo.** In un mondo da migliaia di celle, selezionare un villaggio di quattro celle con un rettangolo e premere **I**. Scolpire e dipingere senza che la camera cambi il gruppo caricato. Regolare la transizione neve/ghiaccio, aspettare **Full Quality** e vedere la distribuzione che apparirà in gioco prima di salvare. Uscire dall'isolamento senza perdere la selezione, i dati o il contesto precedente.

[Stato P0–P9](#stato) · [Celle](#celle) · [Preview e falloff](#superfici) · [Foliage, cartografia e mondi](#mondo) · [Acqua, grotte e interni](#ambienti) · [Scala e verifiche](#prove) · [Opzioni successive](#opzioni) · [Comandi disponibili](#regioni-e-cielo)

## Come leggere questo archivio

- Leggere le istruzioni della workspace, del [gioco](../../AGENTS.md) e del [Kit](../AGENTS.md). Il Kit è dentro il repository del gioco. Il motore è un repository separato. Per la prossima sessione bastano queste istruzioni, la fase corrente e i link di quella fase.
- Conservare qui i riferimenti alle fasi originarie. Registrare esiti e decisioni soltanto nel backlog. Le suddivisioni di P5–P9 erano proposte operative.
- Per le prove che scrivono dati creare scene temporanee dedicate. **Passo Nord è il mondo dell'autore.** È utilizzabile come riferimento in sola lettura. Non sostituirlo con una scena di test. Non resuscitare i livelli ritirati. L'[handoff degli Slice](../../docs/terrain-creation-kit-handoff.md) è un archivio.
- Rispettare i tre salvataggi separati. **Save Terrain** pubblica quote, paint manuale e bake. **Save Regions** pubblica insieme regole, confini, maschere e oggetti generati sulle quote salvate. **Save Objects** pubblica i piazzamenti manuali. Sessioni, selezioni e filtri di visibilità restano locali al Kit. [Proprietà e persistenza](architecture.md#ownership-and-persistence)

<a id="stato"></a>
## Stato P0–P9

| Fase | Disponibile oggi | Lavoro residuo |
| --- | --- | --- |
| P0 · Prestazioni | Prove di navigazione, Smooth, pennellate e rilascio. Corretto il cambio di dettaglio quando il punto di mira esce dal mondo in volo. | Continuo. Misurare prima e dopo ciascuna fase, con celle visibili e densità comparabili. |
| P1 · Pennelli | [Tab breve o tenuto](../README.md#landscape-editing), radiale V, destro per navigare, indicatore di strumento, raggio e forza. | Preservare input e focus quando si aggiungono comandi alla mappa e strumenti foliage. |
| P2 · Palette | Aggiunta, sostituzione con pesi conservati, ordine e rimozione per partizione. | Verificare palette diverse ai bordi e conservare l'identità dei target. |
| P3 · Sculpt, Paint, Edit Layers | Strumenti, maschere, livelli e contributi indipendenti. **Edit Mask** è temporanea. **Collapse All** richiede livelli compatibili. | Fusione selettiva dei livelli, verifica degli strumenti e dei filtri sui confini. |
| P4 e P4.1 · Props | [Posa dalla Object Window](../README.md#props-and-history), ripetizione, allineamento, selezione multipla, gizmo, visibilità, blocco, storia mista e Save Objects. | Integrare i piazzamenti nel caricamento selettivo e provare istanze a cavallo dei bordi. |
| [P5.1 · Oggetti regionali](#p51) | Regole di distribuzione, figli, filtri per superficie, impronte, anteprima e pubblicazione con **Save Regions**. | Controllare i confini di partizione e i costi su scala P9. |
| P5 · Foliage | Piante singole come oggetti, tipi e pennelli nel motore. | Portare pennelli, gestione delle istanze e aggiornamento locale nel Kit. |
| P6 · Cartografia | Cell View con quote, nomi, elenco e materiali. **B** mostra bordi e coordinate X/Z. **R** mostra regioni. | A1–A4, poi strati cartografici per superfici, acqua, vegetazione e insediamenti. |
| P7 · Mondi | New Worldspace, risoluzioni indipendenti, partizioni, tratti coordinati e rollback. | A3–A5 e B1, continuità dei filtri, gestione di mondi esistenti, importazione quote e recupero. |
| P8 · Acqua, fiumi, grotte, interni | Strumenti nativi e collegamenti Doorway. Environment e meteo regionale in 3D già disponibili. | Portare gli strumenti nel Kit e collegare le scene interne all'ambiente esterno. |
| P9 · Mondo da circa 56 km² | Limiti configurabili e prove su mondi piccoli. | Verificare costo e qualità alla scala e alla densità di produzione. |

Gli Slice 0–2 hanno stabilito la base, il percorso cella → layer → materiale e il primo ciclo sculpt → undo → bake → gioco. Dello Slice 3 restano soprattutto P5 e P8. Dello Slice 4 restano gli interventi di P7 e le misure P9. Le regole correnti sono **World → Regions → Landscape Textures**. Il vecchio editor Automatic Materials è storico.

<a id="celle"></a>
## A · Selezione, caricamento e isolamento

**Distinzioni operative.** Una cella è una coordinata X/Z del mondo. Una partizione è una coppia `StreamingWorld/Terrain` con memoria, sorgenti e bake propri. Una regione è un insieme di aree artistiche con superfici e clima, libero di attraversare partizioni. Un'area può comprendere più contorni. **Merge Areas** raggruppa contorni, **Collapse All** combina Edit Layers.

<a id="a1"></a>
### A1 · Selezione multipla in Cell View

**Primo incremento.** Aprire Cell View con **F4**. In [CellMap.h](../src/CellMap.h) e [CellView.h](../src/CellView.h) individuare selezione corrente, eventi e connessioni. Aggiungere una prova Qt con griglia sintetica che copra prima la selezione 2 × 2 e la doppia inversione. Usare le [istruzioni per i test Qt](verification.md#qt-layout-checks).

- [ ] Condividere fra mappa e tabella un insieme di coordinate globali per mondo e una cella corrente per l'Inspector. Conservare le identità dopo ordinamento o aggiornamento. Oggi [CellMap](../src/CellMap.cpp) ha una sola selezione e [CellView](../src/CellView.cpp) usa `SingleSelection`. Iniziare qui, senza cambiare lo streaming.
- [ ] Click singolo sostituisce la selezione. Trascinamento sinistro crea un rettangolo. **Shift + click** aggiunge o toglie la singola cella. **Shift + rettangolo** aggiunge, **Alt + rettangolo** sottrae. **Ctrl+A** seleziona tutte le celle valide, **Ctrl+I** inverte sull'intero mondo, **Esc** deseleziona. Limitare le scorciatoie al contesto della mappa e dell'elenco.
- [ ] Conservare zoom con rotellina, pan centrale, Home, Go To e doppio clic per aprire o inquadrare. Il clic destro dentro una selezione la conserva. Evitare interrogazioni di dettaglio per ogni riga selezionata e qualsiasi caricamento 3D implicito.

**Prova di uscita.** Su griglia simulata 60 × 60, senza creare il mondo di produzione, selezionare 2 × 2, alternare una cella con Shift, aggiungere e sottrarre rettangoli, invertire 4 → 3.596 → 4. Ripetere a mappa ingrandita e tabella riordinata. Nessun caricamento, modifica o voce di undo. Verificare anche la singola cella e un cambio di mondo.

### A2 · Comandi e modalità

- [ ] Menu contestuale su mappa e tabella. **Focus Selection** (F), **Load Selected Cells**, **Unload Selected Cells**, **Isolate Selected Cells** (I), **Expand Selection**, **Invert Selection**, **Restore Automatic Streaming**. Lasciare **Rename Cell** per una cella. **Expand** aggiunge un anello, diagonali incluse, entro il mondo.
- [ ] Separare la selezione dal gruppo caricato. Rendere esplicito il comportamento seguente e tenere le azioni indisponibili disabilitate finché A3 non le rende operative.

| Modalità | Come cambia il caricamento |
| --- | --- |
| Automatica | Segue camera in volo e bersaglio in orbita. Nessuna eccezione manuale. |
| Manuale | **Load** mantiene le celle scelte in memoria, **Unload** esclude quelle scelte anche se la camera vi entra. L'ultimo comando su una cella prevale. Il resto continua a seguire la camera. |
| Isolamento | **I** salva la modalità e le eccezioni correnti e carica solo la selezione. Load e Unload modificano questo gruppo. Cambiare selezione o muoversi lascia invariato il gruppo. Un secondo **I** ripristina lo stato precedente anche con selezione vuota. |

**Restore Automatic Streaming** elimina le eccezioni locali. Provare sia **I** sia l'inversione con Unload. Nel secondo percorso, per mantenere anche le quattro celle lontane dalla camera, fissarle prima con Load. **I** esegue tutto in un solo gesto. Definire uno stato vuoto recuperabile da Cell View se si scarica l'ultima cella.

### A3 · Caricamento reale nel motore

- [ ] Trasmettere al [worker della scena](../bridge/region_preview.gd) le variazioni di selezione confermate con un comando di caricamento. Tradurre X/Z globali con `cell_offset`. Applicare le regole solo nelle anteprime del Kit. In [StreamingWorld](../../../DreadEngine/modules/crimson_world/streaming_world.cpp) coordinare celle richieste, letture anticipate, richieste superate, caricamento e rilascio. Evitare un caricamento obbligatorio per ogni partizione.
- [ ] Rilasciare mesh, istanze, foliage e risorse esclusive scaricabili. Escludere dalla vista, dal picking e dal calcolo locale le celle rimosse, compreso il terreno lontano in isolamento. Preservare risorse condivise, dati sorgente e mappa. Il Kit già omette il corpo fisico del terreno in preview. Verificare separatamente le collisioni in gioco.
- [ ] Gestire i props di `world_objects.tscn` e gli oggetti che attraversano più celle senza duplicare istanze né perdere modifiche. Misurare anche le risorse che restano allocate per partizione e i relativi costi.

**Prova di uscita.** Isolare quattro celle all'incrocio di quattro partizioni. Ruotare, allontanarsi, attraversare il limite del mondo e rientrare. Verificare quattro celle di dettaglio attive a caricamento finito, nessuna ricomparsa della mesh lontana esclusa, nessuna crescita continua di memoria su più cicli e streaming normale al ripristino. Avviare il gioco in un processo indipendente e verificare che lo streaming automatico e le collisioni restino invariati.

### A4 · Feedback nell'interfaccia

- [ ] Toolbar compatta con icone e tooltip. Mappa leggibile anche a celle scaricate, con luminosità ridotta per quelle escluse, selezione azzurra, pin manuale, indicatore di caricamento, modifiche pendenti e direzione della camera. Distinguere gli stati anche con simboli.
- [ ] Barra di stato con numero selezionato, caricate sul totale, modalità e km² selezionati. Mostrare il numero realmente residente mentre la coda avanza. Verificare le scale 100%, 125%, 150% e 200%, la finestra minima e i due temi. Nessun nuovo pannello permanente nella Render Window.

### A5 · Bordi e lavoro da proteggere

- [ ] Prima di scaricare o cambiare modalità, risolvere tratti attivi, operazioni pendenti e bozze interessate. Conservare le bozze quando possibile. Se si deve chiudere una sessione modificata, offrire salvataggio, scarto esplicito e annullamento. Un errore mantiene bozza e stato recuperabili.
- [ ] Evidenziare il pennello oltre l'area attiva e limitare le scritture al gruppo di lavoro. Leggere una fascia dei campioni confinanti per Smooth, erosione, pendenze e normali senza istanziare l'intera cella. Sincronizzare il campione comune e invalidare i bake dipendenti su entrambi i lati.
- [ ] Provare confini interni ed esterni con quote, paint, maschere e fori, poi undo/redo, espansione, bake, conflitto e riapertura. Confrontare con un terreno continuo. Conservare il [coordinamento dei tratti](../bridge/partition_strokes.gd) e la cronologia dei props. Oggi i filtri usano vicinati locali e chiudere la sessione di una partizione ne azzera la cronologia terreno.

<a id="superfici"></a>
## B · Preview delle superfici e transizioni fra Texture Set

**Caso di riferimento senza filtri On surface.** Su Passo Nord, 2 × 2 celle da 125 m, la [bozza](../bridge/region_draft_preview.gd) usa 513 × 513 campioni, circa 48,8 cm fra campioni. Anche a mouse fermo rimane così fino alla pubblicazione. [Save Regions](../bridge/region_generation.gd) usa 2.049 × 2.049, circa 12,2 cm, e aggiorna la scena senza riavviarla. Entrambi leggono le quote salvate. La risoluzione delle immagini Albedo è indipendente da quella dei pesi.

Nella [regola Frozen](../../world/passo_nord/regions.tscn) Neve è il parent, Ghiaccio il child, con densità 30%, clustering 65 e pendenza 0–8°. Il [generatore nativo](../../../DreadEngine/modules/crimson_world/crimson_region_generation.cpp) azzera il contributo appena si superano gli 8°. Nella misurazione del 13 dicembre tutti i 2.577 salti di almeno 128/255 tra campioni adiacenti interni alla coppia Neve/Ghiaccio attraversavano questa soglia. La bozza più grossolana accentua il difetto. Aumentare la risoluzione da solo lascia attivo il taglio.

### B1 · Generazione incrementale sulle celle attive

- [ ] Calcolare le celle interessate dall'unione di impronta precedente e nuova, transizioni, sovrapposizioni e vicini necessari. Invalidare anche se un'area viene eliminata, un materiale cambia o un bake modifica le quote. Dare priorità alle celle visibili, poi alle altre caricate. Ricalcolare le celle escluse all'attivazione oppure durante la pubblicazione.
- [ ] Elaborare sottofinestre della griglia di pubblicazione, conservando passo, origine, bordo condiviso, rumore in coordinate mondo e seed. Per le pendenze usare lo stesso vicinato del calcolo completo. Evitare di ricalcolare un'intera partizione a ogni variazione.
- [ ] Coda asincrona con budget di memoria, revisioni e scarto dei risultati obsoleti. Chiave di riuso almeno per mondo, porzione, griglia, quote e vicini, regole ordinate, materiali, UV e versione dell'algoritmo. Rilasciare le risorse escluse. Registrare celle e byte effettivamente elaborati.
- [ ] **Save Regions resta globale.** Riutilizzare risultati compatibili, completare tutte le aree interessate anche se scaricate e validare le revisioni prima di pubblicare mappa e riferimenti. Una cancellazione o un errore lasciano apribile la versione precedente. Il paint manuale mantiene la precedenza.

**Prova di uscita.** Modificare una regione oltre il gruppo isolato. Durante il drag solo le celle autorizzate producono preview. Allargare il gruppo e verificare la regola aggiornata. Salvare con parte della regione scarica, poi riaprirla altrove in gioco e confrontarla con una generazione integrale.

### B2 · Dalla bozza alla qualità finale senza salvataggio

- [ ] Durante lo spostamento dei cursori mostrare **Draft Preview**. Al rilascio o dopo una breve pausa avviare **Refining**. Partire da 200–300 ms di inattività e misurare la latenza reale. È il tempo di attesa prima del calcolo, non una durata garantita del calcolo.
- [ ] Passare a **Full Quality** quando tutte le celle richieste mostrano la revisione corrente con le maschere definitive. Alla prima variazione invalidare lo stato. Un lavoro vecchio che termina in ritardo non deve mai sostituire quello nuovo. Mantenere navigazione e input attivi.
- [ ] Indicare chiaramente se ci sono quote scolpite ancora da pubblicare. Finché si usano le quote salvate, qualificare la qualità rispetto a quelle quote. Dopo **Save Terrain** invalidare e aggiornare le celle dipendenti. **Discard** ripristina le maschere pubblicate senza scrivere sul mondo.

**Vincolo di scala.** Il limite è di 512 intervalli per asse e partizione nella bozza ordinaria e 4.096 per le maschere pubblicate, più il campione finale. P5.1 usa già la griglia di pubblicazione nelle partizioni con regole attive filtrate per superficie. La modalità progressiva B2 resta da implementare. Con otto celle e Paint 1.024 servirebbero 8.192 intervalli per conservare tutto il dettaglio. In B2 confrontare con il risultato effettivamente pubblicabile. In P7 decidere se suddividere le maschere per conservare la densità richiesta anche in partizioni grandi.

### B3 · Slope Falloff e Height Falloff per regola

- [ ] Aggiungere i due parametri nella sezione di pendenza e quota di [Landscape Textures](../src/RegionTextureEditor.cpp), su parent e child. Mostrare unità, tooltip e valore numerico. **Slope Falloff** in gradi, **Height Falloff** in metri. **Transition (m)** rimane la sfumatura geografica tra regioni. Il falloff del pennello riguarda il singolo tratto.
- [ ] Usare un unico calcolo nel motore per preview e pubblicazione. Per le regole esistenti, campi assenti o a zero conservano il taglio attuale e i pesi originali. Validare valori finiti, non negativi e intervalli ordinati. Collegare i nuovi campi a lettura, [validazione](../bridge/unified_region_data.gd), bozza, invalidazione, persistenza e riapertura.
- [ ] Convenzione proposta per la V1 approvata. Il valore rappresenta la larghezza totale di una fascia centrata sulla soglia. Usare una curva morbida continua (`smoothstep`) crescente al minimo e decrescente al massimo. Ignorare le soglie aperte. Definire e testare fasce sovrapposte, limiti fisici 0–90° e intervalli degeneri senza divisioni per zero.
- [ ] Applicare il fattore di quota e pendenza anche a densità 100%. Un child prende solo la propria quota dal parent. Il resto resta al parent. Conservare il budget fra fratelli, le priorità dei parent, la base, il seed e il contributo geografico. Arrotondare senza buchi o doppi pesi.

**Esempio verificabile.** Con Max Slope 8° e Slope Falloff 4°, la fascia si estende da 6° a 10°. La tabella indica il fattore applicato alla copertura disponibile. La densità e il rumore possono già averla ridotta.

| Pendenza | 6° | 7° | 8° | 9° | 10° |
| --- | ---: | ---: | ---: | ---: | ---: |
| Falloff 0° | 100% | 100% | 100% | 0% | 0% |
| Falloff 4° | 100% | 84,375% | 50% | 15,625% | 0% |

### B4 · Prova di parità e condizione per passare a P5

- [ ] Usare una rampa sintetica, una fascia di quota, due parent e più child. Provare gli estremi, la curva sopra, soglie minime e massime, densità 0 e 100%, bordi fra celle e partizioni, gruppi sovrapposti, diverso ordine di caricamento e assenza dei nuovi campi.
- [ ] Congelare revisione e quote. Confrontare, per materiale e coordinata, le maschere R8 di **Full Quality**, quelle pubblicate e quelle lette da un processo di gioco nuovo. Stessa griglia e stessi dati devono dare lo stesso peso in ogni campione, compresi bordi e ritagli. Confrontare anche materiali, UV, paint manuale e immagini D3D12 con camera, luce, meteo e LOD equivalenti.
- [ ] Trascinare a raffica, annullare, ricaricare una cella, salvare a calcolo in corso e simulare un conflitto. Verificare che non compaiano maschere superate, che un errore non segnali Full Quality e che la sola preview lasci invariati gli hash su disco. Misurare il tempo dalla fine dell'input alla qualità finale.

Estendere [region_draft_preview.gd](../tests/region_draft_preview.gd) e [region_generation.gd](../tests/region_generation.gd). Registrare gli scostamenti prima di dichiarare la parità. Le prove correnti di generazione e riapertura sono una base per B4.

<a id="mondo"></a>
## Dopo B4 · Foliage, cartografia e mondi esistenti

**Ordine consigliato.** Chiudere i difetti di continuità P3/P7 che bloccano A o B appena emergono. Dopo B4 portare P5, aggiornare P6 man mano che diventano disponibili le sorgenti, proseguire P7 e P8. Avviare le misure P9 su piccola scala già in P0 e ripeterle con ogni sistema aggiunto.

### P3 · Livelli e parità degli strumenti

- [ ] Confrontare Manage, Sculpt e Paint con i comandi nativi per opzioni, modificatori, maschere, anteprima, restrizioni per cella, undo e salvataggio. Includere Smooth ripetuto e pennellate oltre bordo. Documentare le differenze intenzionali.
- [ ] **Fusione selettiva degli Edit Layers.** Scegliere i livelli compatibili, mostrare il risultato atteso, impedire perdite di contributi o pesi e preservare quelli esclusi. Confrontare quote e pesi prima, dopo, dopo undo e dopo riapertura. Mantenere separati i concetti di layer, regola di superficie e area geografica.
- [ ] Valutare in un confronto dedicato la distinzione fra Texture Set e materiale generico, inclusi i materiali di post-processing. Conservare identificatori e riferimenti esistenti. Nessuna migrazione automatica è stata approvata.

<a id="p51"></a>
### P5.1 · Generazione di oggetti regionali

**Disponibile in World → Regions → Objects.** Il [tutorial con palme ed erba](region_generation_it.md#oggetti-regionali) mostra il filtro sulla sabbia, un figlio vicino a ogni palma e la texture sotto il tronco. La bozza condivide il Seed della regione con Landscape Textures. **Save Regions** pubblica i gruppi per partizione. [Prove ripetibili](verification.md#generated-region-objects) per confronto fra bozza, salvataggio, rimozione e riapertura, inclusa la conservazione dei prop manuali.

**Limiti della prima versione.** Le istanze generate seguono le celle caricate. Si modifica la regola del gruppo. Per una singola istanza spostabile usare P4. Fino a 32 regole per regione e 32.768 istanze per partizione. Il distanziamento di una stessa regola radice considera i candidati oltre il bordo. I controlli fra regole diverse e la ricerca dei figli si fermano al bordo della partizione. Le impronte si attenuano sul bordo. Verificare anche la convivenza con i futuri gruppi isolati di A3–A5.

### P5 · Foliage nel Kit

1. [ ] **Palette e pennelli.** Inventariare le funzioni del [pannello nativo](../../docs/landscape.md#painting-foliage) e i metodi effettivamente esposti al bridge. Riutilizzare `FoliageType`, i [tipi generati da Plant Variations](../../docs/world_formations.md) e le risorse del progetto. Collegare palette, miniature, varianti, densità per 100 m², distanza minima, pendenza, allineamento, scala e rotazione. Portare Paint, Erase con Shift, Single, Reapply e Fill, distinguendo terreno e mesh.
2. [ ] **Modifica e salvataggio.** Selezione, trasformazione e cancellazione di istanze e gruppi. Integrare le patch del [sistema nativo](../../../DreadEngine/modules/crimson_world/crimson_terrain_foliage.cpp), undo/redo e `foliage.res` per partizione. Dichiarare il comando di salvataggio prima di esporre lo strumento. Aggiornare solo i gruppi interessati da scolpitura, fori, spostamento o cambio di superficie.
3. [ ] **Ritocchi locali, opzionali.** Valutare dopo i pennelli come escludere singole istanze generate da P5.1 e conservare eventuali ritocchi attraverso una rigenerazione. Mantenere separati i dati del pennello Foliage, le regole regionali e i prop manuali.

**Prova di uscita.** Dipingere oltre un bordo, correggere una pianta, scolpire sotto di essa, scaricare e ricaricare il gruppo, annullare, salvare e riaprire in gioco. Confrontare conteggi e trasformazioni, contatto a terra, collisioni, vento, ombre, meteo, costo dei gruppi e passaggio ai LOD. Per la parte procedurale ripetere lo stesso seed e verificare la sopravvivenza dei ritocchi. [Verifica della vegetazione](../../docs/vegetation_pipeline.md#build-and-validate-an-asset)

### P6 · Cartografia

- [ ] Aggiungere strati attivabili per superficie dominante, acqua e rive, vegetazione e insediamenti, con legenda compatta e allineamento fra Cell View, Regions e coordinate 3D. Aggiornare i soli riquadri cambiati dopo la pubblicazione. Conservare la mappa consultabile senza caricare le scene 3D.
- [ ] Provare con un lago, un sentiero e un villaggio a cavallo di due partizioni. Riconoscerli sulla mappa, aprire la cella corretta e mantenere selezione e isolamento dopo il refresh. Ripetere dopo P8.

### P7 · Gestione di mondi e partizioni

- [ ] **Continuità.** Estendere A5 ai vicinati dei filtri, cronologia fra sessioni e palette compatibili. Confrontare normali, PBR, UV, quote, pesi, fori, collisioni e passaggio dettaglio/LOD dopo spostamento dell'origine, caricamento in ordine inverso e bake dei due lati.
- [ ] **Manage.** Portare ridimensionamento e importazione delle quote con anteprima di scala, orientamento, origine e dati interessati. Gestire l'export per cella quando una singola immagine supera il limite. Progettare la risoluzione locale differenziata e il trattamento dei bordi prima di cambiare il formato. Misurare il limite delle maschere indicato in B2.
- [ ] **Affidabilità.** Salvaguardare UID, coordinate, piazzamenti, foliage, regioni, percorsi e nomi delle celle. Testare conflitto sulla seconda partizione, riavvio a metà pubblicazione e rollback. Il [sync Kit → Godot](architecture.md#editor-refresh) aggiorna scene pulite. Per il verso opposto servono rilevamento delle revisioni e riconciliazione esplicita delle modifiche concorrenti.

<a id="ambienti"></a>
## P8 · Acqua, fiumi, grotte e interni

La base è nel motore. Prima di ogni porting verificare quali funzioni richiedono l'editor Godot e quali sono già richiamabili dal Kit. Usare le stesse risorse, la stessa vista 3D e un percorso reversibile di pubblicazione.

| Ordine proposto | Da realizzare nel Kit | Prova di uscita |
| --- | --- | --- |
| P8.1 · Acqua ferma | [Piano d'acqua del Terrain](../../docs/landscape.md#water-and-weather), abilitazione, livello in metri, copertura, Water Profile, shader, riflessi, moto e immersione. Collegare luce, pioggia e vento al cielo del mondo. | Creare un lago su due celle, cambiare quota, controllare rive, riflessi e transizione sopra/sotto l'acqua. Ripetere con pioggia, undo, bake e gioco. |
| P8.2 · Fiumi ed effetti | Spline River/RiverPoint, modifica dei punti, sezione, flusso e scavo del letto. Integrare [rapide, cascate, spruzzi e schiuma](../../world/environment/water_fx/README.md). Collegare gli effetti alla luce e al meteo. | Attraversare un bordo con il corso d'acqua. Annullare insieme le operazioni correlate sul letto, ricaricare e verificare continuità al cambio di dettaglio e all'isolamento. |
| P8.3 · Grotte | [Cave Workshop e Cave Graph](../../docs/landscape.md#cave-authoring), percorsi, volumi, camere, ingressi e fori del terreno. Integrare mesh, collisioni, ambiente e bake. | Entrare a piedi dalla superficie, controllare la corrispondenza fra apertura e collisione, scaricare e riaprire. Provare due ingressi e scarto delle modifiche. |
| P8.4 · Interni | Authoring di scene interne e collegamenti [Doorway](../../docs/interiors_it.md). Posizione e orientamento di arrivo già esistono. Esporre destinazione, ritorno e controllo della direzione di uscita. | Entrare e uscire da una casa, ritrovarsi rivolti verso l'esterno e verificare punto di arrivo libero, coordinate e streaming. Ripetere fra scene distinte. |
| P8.5 · Continuità ambientale | Collegare ora e meteo fra scene separate. Portare volumi acustici, occlusione, riverbero, portali audio e attenuazione di pioggia e tuoni. Distinguere la finestra reale nello stesso mondo dalla rappresentazione in una scena separata. | Confrontare strada, porta, stanza e finestra durante un temporale. Verificare luce e audio al rientro. Il portale audio da solo non produce la visuale dell'esterno. |

**Da preservare.** [Environment e Dynamic Sky](environments.md), Climate, Weather, anteprima regionale dalla camera e [record audio](architecture.md#audio-records) esistono. Verificare di nuovo **Weather Effects → World** attraversando una regione pubblicata e alternare gli effetti per lavorare senza precipitazioni. Tenere separati i controlli locali di preview e i dati salvati del gioco.

<a id="prove"></a>
## P0 e P9 · Verifiche e scala di produzione

| Scala | Scopo | Cosa registrare |
| --- | --- | --- |
| Due celle e due partizioni di prova | Correttezza e continuità | Campioni al bordo, normali, collisioni, maschere, undo/redo, rollback e riapertura nel Kit, in Godot e in gioco. |
| 2 × 2 da 125 m | Riprodurre il problema della camera e le soglie di Frozen | A camera ferma e durante il giro, nessuna perdita di celle dettagliate dovuta al punto di mira. Verificare anche la resa dopo il rilascio del pennello. |
| 8 × 8, poi quattro celle all'incrocio di partizioni | Separare costo di una partizione, di una cella e dei suoi vicini | RAM, VRAM, elementi residenti, coda, pause al cambio cella, tempi di preview e bake a densità diverse. |
| 60 × 60 da 125 m · 3.600 celle · 56,25 km² | Scenario di produzione proposto, con partizioni parziali sul perimetro | Confrontare quattro celle isolate, volo in automatico, caricamento manuale ed espansione. Ripetere con vegetazione, acqua, props e meteo. |
| 64 × 56 da 125 m · 3.584 celle · 56 km² | Confronto storico con 56 partizioni piene da 8 × 8 | Verificare continuità, costo dei dati e variazione rispetto alla griglia con partizioni parziali. |

- [ ] Annotare revisioni, eseguibili, hardware, backend, viewport, risoluzioni sculpt/paint, contenuti, traiettoria e stato delle cache. Misurare primo frame, frame time CPU/GPU mediano, p95, p99 e massimo, latenza di pennellata e rilascio, tempo a Full Quality, caricamenti, picco e memoria residua, bake e riapertura. Includere Smooth ripetuto sullo stesso punto. Concordare i budget dai dati prima di dichiarare la scala sostenibile.
- [ ] Ripetere i [test di persistenza](verification.md#cross-cell-persistence) e le [prove renderizzate](verification.md#rendered-probes-and-timing). Controllare i casi di raffica merge → paint → undo/redo durante altre operazioni. Una prova concorrente ha fallito il controllo congiunto di preview attiva e avviso di modifiche pendenti. Quattro ripetizioni isolate sono passate. La causa resta da isolare.
- [ ] Non confondere limiti del creatore (16.384 celle, 256 partizioni) con prestazioni misurate. I test su 300 e 512 regioni e su 128 contorni dimostrano persistenza su scene di prova. **P9 resta aperta.** Niente benchmark distruttivi sul mondo dell'autore.

<a id="opzioni"></a>
## C · Migliorie successive

- [ ] **C1 · Named Working Sets.** Salvare e richiamare gruppi locali per mondo, anche sovrapposti. Validare le coordinate dopo un resize e mantenere separati clima e gameplay.
- [ ] **C2 · Show Distant Terrain in Isolation.** Preferenza disattivata inizialmente. Se attivata, solo contesto lontano leggero senza interazione, props, foliage e collisioni. Verificare che non copra celle dettagliate né riattivi il problema del punto di mira.
- [ ] **C3 · Diagnostica per cella.** Mostrare costi misurati di memoria, streaming ed elaborazione, distinguendo risorse proprie e condivise. Valutare Shrink Selection come inverso di Expand.

---

Le sezioni seguenti descrivono i comandi disponibili alla data del piano. Per la procedura completa seguire il [tutorial italiano](region_generation_it.md).

## Regioni e cielo

Il [tutorial Desert e Frozen](region_generation_it.md) parte da otto immagini e arriva a un valico percorribile in gioco. Apri **World → Regions** e una cella dello stesso mondo in **3D Render Window**. Puoi provare molte variazioni e salvare una sola volta.

| Operazione | Comandi e risultato |
| --- | --- |
| [Disegnare o correggere un'area](region_generation_it.md#6-disegna-la-regione-desert) | Usa **Draw Boundary** per disegnare. Con il pennello spento fai clic sulla forma e scegli **Edit Boundary**. Se l'area ha più contorni, la freccia accanto al comando permette di sceglierne uno. Trascina un vertice o fai clic su un lato per inserirne uno. **Alt** sospende l'aggancio al perimetro del mondo. **Finish** applica la modifica alla bozza, **Esc** annulla l'operazione. |
| [Gestire aree indipendenti](region_generation_it.md#quando-usare-add-area) | **Add Area** aggiunge una voce al selettore. **Remove Area** elimina tutti i contorni della voce selezionata. Se è l'unica, la svuota. Prima di salvare ridisegna o ridipingi le aree vuote, oppure rimuovile lasciando almeno un'area completa. |
| [Riunire più aree](region_generation_it.md#riunisci-i-nevai-con-merge-areas) | Seleziona un'area, premi **Merge Areas**, spunta le altre aree da riunire e conferma con **Merge Areas**. Le chiazze restano separate sul terreno e ogni contorno rimane modificabile. **Ctrl+Z** annulla l'intera operazione. |
| [Provare le regole](region_generation_it.md#7-prova-desert-in-3d) | Modifica pendenza, quota, densità e materiali guardando la bozza 3D, anche con overlay spento. Un clic sulla miniatura mostra l'Albedo con zoom e spostamento. Senza immagine compare la tinta del materiale. Doppio clic sul nome per modificare il Texture Set condiviso, tasto destro → **Replace Texture Set…** per cambiare la sola regola. |
| [Generare oggetti](region_generation_it.md#oggetti-regionali) | In **Objects** abilita **Enable Objects** e scegli **Add Parent**. **On surface** filtra la distribuzione. **Ground Texture** aggiunge una macchia di materiale sotto ogni istanza. Pubblica con **Save Regions**. |
| [Dipingere sulla mappa](region_generation_it.md#fai-una-chiazza-di-neve-con-paint-map) | Scegli un'area e attiva **Paint Map**, oppure campionala con **Ctrl + clic destro**. Il sinistro aggiunge, **Shift + sinistro** sottrae. Anche le chiazze staccate e i fori restano nell'area selezionata. Con **Ctrl+Z** e **Ctrl+Y** annulli e ripristini un tratto. **Shift + rotella** regola il raggio. **Ctrl + rotella** cambia la transizione dell'intera regione. |
| [Dipingere in 3D](region_generation_it.md#9-rifinisci-la-linea-della-neve-direttamente-in-3d) | Premi **R**, campiona un'area con **Ctrl + clic destro** e usa gli stessi gesti della mappa. Per agire sull'area già selezionata scegli **Paint in 3D**. Tieni premuto **F** per scegliere una transizione di 0, 10, 30 o 100 m. Con **Esc** esci e con **R** nascondi i colori. **Edit → Preferences… → 3D Region Overlay** regola opacità, visibilità e spessore dei bordi nel Kit. |
| [Pubblicare le modifiche](region_generation_it.md#quale-salvataggio-serve) | L'asterisco nel titolo e **Unsaved changes** indicano una bozza. Il Kit avvisa prima di scartarla. Con **Ctrl+S** in **Regions** o **File → Save Regions** in 3D salvi tutte le regioni e generi maschere e oggetti nello stesso passaggio. Anche **Ctrl+S** nella vista 3D salva le regioni mentre il loro pennello è attivo. La pittura manuale resta separata. |

**Se hai scolpito**, usa prima **Save Terrain** nella vista 3D, aspetta il bake e poi premi **Save Regions**, anche se le regole sono rimaste uguali. La bozza usa le quote già salvate e, di norma, fino a 512 intervalli per asse e per partizione. Il filtro **On surface** di P5.1 usa la griglia definitiva, fino a 4.096 intervalli.

**Se una zona sembra sparire**, controlla **Priority**. Nelle sovrapposizioni prevale la regione con priorità più alta. La sfumatura di **Transition (m)** si estende verso l'esterno. Prova **Hard 0** per vedere il limite esatto. L'opacità e la larghezza dei bordi nelle preferenze riguardano solo l'overlay.

**Limiti attuali** · Fino a 512 regioni per mondo, 128 contorni per regione compresi i pezzi attorno ai fori, da 3 a 512 vertici per contorno. Ogni regione ammette 16 regole di superficie e 32 di oggetti, figli inclusi. **Ctrl+F** filtra le regioni per nome. La [prova su due partizioni](verification.md#terrain-and-regions) verifica il salvataggio, la riapertura e le maschere con 512 regioni e con 128 contorni raggruppati. Per il mondo di produzione resta la verifica P9.

L'[Environment](environments.md) definisce l'aspetto e le impostazioni del mondo. Nella [vista 3D](../README.md#preview-the-worlds-weather) usa **Follow Global**, abilita **Weather Effects** e scegli **World**. Attraversa un confine con la camera e controlla la regione attiva nella barra di stato. Per lavorare senza precipitazioni, disattiva gli effetti.
