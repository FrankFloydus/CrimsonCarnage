# Archivio del porting del terreno nel Dread Creation Kit

> **Documento storico.** Questo file conserva il piano originario, i risultati delle prove e i limiti riscontrati nelle versioni di dicembre 2026. La sequenza degli Slice descrive il lavoro di allora. Le scene Desert Dunes, Playground, VeyrTest e Frontiera citate nelle misure appartengono a prove precedenti. Il progetto può avere un catalogo vuoto o mondi creati successivamente dall'autore.

## Percorso attuale

[Board e comandi](planning/README.md) · [Piano aggiornato e criteri di verifica](planning/backlog.md) · [Archivio P0–P9 e A–C](../CreationKit/docs/terrain_status_it.md)

| Obiettivo | Riferimento |
| --- | --- |
| Creare un mondo dalle texture | [Tutorial Desert e Frozen](../CreationKit/docs/region_generation_it.md) con gli otto PNG in `res://textures/landscape/tutorial/` |
| Modificare il terreno o gli oggetti | [Landscape e streaming](landscape.md) e [guida ai comandi del Kit](../CreationKit/README.md) |
| Generare superfici e assegnare il meteo | [World → Regions](landscape.md#generate-landscape-textures) e [persistenza delle regole](../CreationKit/docs/architecture.md#region-generation-and-landscape-textures) |
| Lavorare sul codice e verificare una modifica | [Istruzioni del progetto](../AGENTS.md), [istruzioni del Kit](../CreationKit/AGENTS.md) e [indice della documentazione](../CreationKit/docs/README.md) |

Ogni regione ammette fino a 128 contorni complessivi, comprese le parti attorno ai fori. Le sue aree condividono le regole di superficie e il clima opzionale. Si possono [modificare i poligoni e dipingere sulla mappa o in 3D](../CreationKit/README.md#regions-and-generated-surfaces). **Save Terrain** salva il rilievo e la pittura manuale. L’anteprima 3D delle regole usa le quote salvate. Dopo il bake, **Save Regions** (**Ctrl+S** in Regions) pubblica insieme confini, regole e maschere, anche quando si devono soltanto ricalcolare le superfici sulle nuove quote. **Save Objects** pubblica separatamente i riferimenti del mondo. Il [plugin di sincronizzazione](../addons/creation_kit_sync/creation_kit_sync.gd) conserva le modifiche locali dell'editor Godot.

## Risultati delle prime versioni

Le misure seguenti riguardano le scene, le build e l'hardware di ciascuna prova. Per una verifica attuale si parte dai [test del terreno](../CreationKit/docs/architecture.md#terrain-verification) con una scena dedicata.

Il [coordinatore del pennello](../CreationKit/bridge/partition_strokes.gd) raggruppa le operazioni delle partizioni attraversate dal tratto. Undo e redo operano sul gruppo. Un conflitto durante il secondo bake ha ripristinato i file della prima partizione e conservato le bozze. Dopo il nuovo salvataggio, alla riapertura in gioco coincidevano i 18 campioni di quota e i 135 campioni di pittura modificati sul bordo. I filtri usano ancora i vicini locali e raccordano i campioni al rilascio. Prima di scegliere da Cell View una nuova partizione occorre salvare o scartare. Non sono state misurate le prestazioni su 56 km².

### Prestazioni della vista 3D del 12 dicembre 2026

Il [test della vista](../CreationKit/tests/preview_motion_probe.gd) esegue il renderer del Kit con Godot Forward+ e misura gli intervalli fra i fotogrammi. La verifica della finestra Qt è separata. Il test usa un mondo piatto con 8 × 8 celle da 125 m, 510 intervalli di quota e 1024 di pittura, un pennello da 8 m e un materiale su `layer_1`. I tratti attraversano l'incrocio centrale di quattro celle e vengono scartati. [Procedura e formato dei risultati](../CreationKit/docs/architecture.md#terrain-sessions)

Tre esecuzioni su RTX 4090, D3D12, 1918 × 957 e build `82F5CFBDC177` hanno dato i seguenti tempi. L'apertura della scena e le acquisizioni delle immagini sono misurate separatamente dai gesti.

| Gesto | Fotogrammi | Media in ms | 95° percentile in ms | Massimo in ms |
| --- | ---: | ---: | ---: | ---: |
| Orbita | 426 | 8,32 | 9,51 | 13,58 |
| Rotazione sul posto | 915 | 8,34 | 17,73 | 19,82 |
| Attraversamento | 960 | 8,33 | 18,31 | 20,53 |
| Raise | 375 | 8,23 | 9,15 | 10,34 |
| Paint | 375 | 11,75 | 12,91 | 15,40 |

Il limite impostato per la finestra 3D è 120 FPS. La sessione valida le revisioni durante l'apertura della vista. La prima compilazione degli shader può ancora bloccare l'avvio. Con raggio 24 m, Paint Noise ha richiesto 26,04 ms in media e Hydro Erosion ha raggiunto 38,37 ms. Verificare anche le dimensioni maggiori, le partizioni multiple e i casi con LOD frazionario prima di estendere questi risultati ad altri mondi.

### Palette e livelli di modifica

La finestra **View → Terrain Materials and Edit Layers** permetteva di aggiungere, sostituire, rimuovere o spostare un materiale nella palette della partizione. La versione provata includeva ancora le regole automatiche nella cronologia e teneva i profili condivisi in sola lettura. Su **Edit Layers** si gestivano ordine, visibilità, blocco e contributi indipendenti di altezza e pittura. **Collapse All** univa i livelli compatibili. Il Kit verificava i materiali assegnati su entrambi i lati prima di dipingere tra partizioni.

I pennelli includono curve di attenuazione, maschere per canale, pattern ripetuti e selezione delle celle intere. La pittura ha restrizioni per cella, conteggio dei materiali e liste di autorizzazione. I test su scena temporanea coprono i comandi da tastiera, la cronologia mista, il conflitto di revisione e la riapertura di materiali e livelli. [Prove ripetibili](../CreationKit/docs/architecture.md#terrain-verification)

### Verifica con Tab, palette e livelli

Tre passaggi del [test grafico](../CreationKit/tests/preview_motion_probe.gd) sul mondo VeyrTest a 1918 × 957, con pennello di raggio 8 m, hanno registrato 3.051 fotogrammi fra orbita, rotazione, attraversamento, Raise e Paint. Nessuno di questi ha superato 50 ms. Il valore più alto è stato 33,79 ms durante l’attraversamento. Raise ha impiegato in media 8,24 ms e Paint con Tab 12,01 ms. Questi tempi escludono apertura, bake e modifiche alla struttura dei livelli.

Il [test tra partizioni](../CreationKit/tests/terrain_partition_history.gd) usa due partizioni da una cella, crea un livello, scolpisce sul confine, annulla e ripete, modifica una sola palette e verifica le quote alla riapertura. Una passata di pittura viene annullata se al di là del bordo la stessa chiave indica un altro materiale.

### Overlay del pennello e manipolazione dei props (P4)

**View → Brush Overlay** conserva la scelta tra Compact, Full, Minimal e Off. Compact è il predefinito e mostra vicino al cursore lo strumento effettivo, la forza in percentuale e in Paint la miniatura del materiale. Full aggiunge raggio, barra della forza e nome del materiale. Il layer attivo compare in alto a sinistra. Durante la navigazione e nel menu radiale le indicazioni si nascondono.

Con Landscape disattivato, selezionare un prop gestito dal Kit e sbloccato. **2** sposta lungo gli assi o sui piani, **3** ruota sugli anelli e **4** cambia la scala uniforme. Le stesse scelte sono disponibili in **Props → Reference**. **Ctrl** applica passi di 0,5 m, 15° e 0,1. **Esc** e la perdita del focus annullano il trascinamento. Un trascinamento confermato occupa una voce nella cronologia condivisa. **Save Objects** pubblica le trasformazioni indipendentemente da **Save Terrain**.

Il [test dei props](../CreationKit/tests/prop_gizmo_probe.gd) controlla annullamento, blocco e Undo/Redo su una scena temporanea. Dopo il salvataggio un nuovo processo deve ritrovare la panca a X = 1 m, con rotazione Y di 30° e scala 1,8.

Il [test grafico dell’overlay](../CreationKit/tests/brush_overlay_probe.gd) ha usato la scena di VeyrTest in sola lettura. Il testo e le miniature si ridisegnano al cambio di contenuto. A ogni spostamento del cursore si aggiorna la posizione del riquadro senza interpolazione fisica. Nel confronto finale a 1918 × 957, tre esecuzioni per modalità su RTX 4090, Compact ha registrato in media 8,94 ms in Raise e 15,29 ms in Paint, Off 8,74 e 14,68 ms. Fra i 3.051 fotogrammi attivi in Compact il più lento è stato di 30,44 ms durante l’attraversamento. La prova esclude apertura e salvataggio e non misura scene densamente popolate.

### Limiti annotati durante quelle prove

- La mappa mostra il rilievo salvato. Per riconoscere acqua, materiali, vegetazione e insediamenti serve ancora una rappresentazione cartografica più completa. Per i mondi esistenti restano da portare le operazioni di gestione, fra cui ridimensionamento e importazione delle quote.
- All'epoca il piano comprendeva il porting del pennello Foliage e la valutazione della generazione procedurale. La V1 successiva usa il seed per le superfici di **Landscape Textures**. L'authoring della vegetazione dipinta, dell'acqua, dei fiumi e delle grotte rimane negli [strumenti Godot](landscape.md#edit-in-godot).
- Fra partizioni rimangono i limiti indicati sopra per cronologia e filtri. Verificare la continuità delle normali e lo streaming su scala di produzione. La risoluzione locale differenziata rimane da progettare. L'export in una singola immagine di una regione 8 × 8 a 2048 richiederebbe 16.385 campioni per asse. Il salvataggio per cella resta disponibile.
- Il sincronizzatore aggiorna le scene pulite in Godot dopo la pubblicazione dal Kit. Il flusso inverso e la riconciliazione di modifiche concorrenti non sono automatici.

### Stato precedente al ripristino del 12 dicembre 2026

Prima del ripristino il Kit leggeva le celle di Dune e Playground, distingueva i pesi composti dalla palette e collegava **Used By** al target nel livello. La rilettura delle Dune mostrava peso di `layer_1` in **(2, 1)** e **(2, 2)**. L’audit precedente descriveva un salvataggio diverso.

La prima implementazione verificata copriva gli Slice 0 e 1, il primo tratto dello Slice 2 e la pittura su target già assegnati. **H** apriva **Landscape Edit Settings** e **View** apriva le finestre indipendenti **Props** e **Preview Environment**. Le prove sulla casa delle Dune coprivano selezione, inquadratura, semitrasparenza e occultamento. [Sessione e prove ripetibili](../CreationKit/docs/architecture.md#terrain-sessions)

In quella versione le operazioni sugli oggetti si limitavano alla sessione. Il piano degli Slice più avanti documenta la sequenza originale di sviluppo. Per sapere quali funzioni sono oggi disponibili, partire dal [percorso attuale](#percorso-attuale).

### Riscontri storici del 12 dicembre 2026

Nelle Dune il worker ha mantenuto lo stesso processo passando da `(3, 3)` a `(0, 0)`, poi a `(2, 2)` e di nuovo a `(3, 3)`. I centri X/Z erano rispettivamente `(192, 192)`, `(−192, −192)` e `(64, 64)` metri. Il Kit ha rifiutato la coordinata fuori griglia. La bozza di Regions è stata completata e scartata. **Desert Dune Sand** risulta la base di 16 celle per ciascun livello. La preview della rugosità nelle Dune è passata da 0,92 a 0,27 ed è tornata a 0,92 alla chiusura.

Misure del viewport con Dread Engine 4.8 beta `df8dc9549` locale, Forward+ D3D12, RTX 4090, 900 × 540, cella `(2, 2)` e 9 celle attive. Il primo frame è misurato dal lancio del worker. Le coppie CPU/GPU riportano i tempi centrali di 40 frame di rendering in millisecondi, in una singola esecuzione per livello.

| Livello | Primo frame | Clear 07:00 | Clear 11:00 | Sandstorm 11:00 |
| --- | ---: | ---: | ---: | ---: |
| Desert Dunes | 3,33 s | 3,64 / 1,85 | 3,84 / 2,13 | 3,61 / 6,57 |
| Playground | 3,11 s | 2,94 / 5,17 | 3,11 / 5,38 | 3,09 / 5,55 |

Il [test su due celle](../CreationKit/tests/terrain_round_trip.gd) con input simulato ha confrontato 32.640 campioni dopo annullamento, undo e redo. Con l’eseguibile installato il bake headless ha impiegato 127,7 ms. Dopo la riapertura, i 128 campioni sul bordo e le normali delle due mesh coincidevano. Lo scarto massimo di quota della collisione era 0,0381 mm. Il personaggio ha attraversato il bordo nei due sensi, anche dopo lo spostamento dell’origine. Una seconda modifica di 25 cm salvata dall’editor Godot era leggibile alla riapertura nel Kit. Il test ha usato una scena e uno storage temporanei.

La prova successiva con il motore installato e la finestra Qt ha dipinto attraverso X = 0 in prossimità di Z = 24. Un nuovo processo di gioco ha letto 192 campioni modificati, 88 per lato e 16 sul bordo. Coincidevano i 390 texel condivisi dalle tile, compreso il margine, e i pesi del LOD. Le quote erano intatte. Il bake dei due tasselli ha richiesto 162,9 ms in questa esecuzione. Undo dopo il salvataggio ha reso modificato il terreno e redo lo ha riportato allo stato pubblicato. La chiusura è avvenuta senza un secondo avviso. Il test copre anche il limite di opacità, la cancellazione e il ripristino della base.

Nella vista delle Dune la rotazione al bordo poteva portare la camera fuori dalla griglia o sotto la superficie. La versione corretta leggeva la quota prima dell'inquadratura iniziale, conservava almeno 60 cm di spazio sopra il suolo e inclinava l'orbita quando mancava spazio orizzontale. In Forward+ D3D12 le prove nelle celle (2, 2) e (3, 3) hanno mantenuto visibile il terreno nei due casi riprodotti. È ancora possibile guardare il cielo o vedere il limite fisico della mappa.

## Obiettivo e piano originali

Il progetto prevedeva di aprire o creare un worldspace nel Kit, scegliere una cella, navigare nella **3D Render Window**, scolpire, dipingere e pubblicare dati leggibili direttamente dal gioco. Una regione poteva raggruppare molte celle e definire climi e regole propri.

Il primo incarico comprendeva la lettura delle celle, il collegamento fra layer e anteprima materiale e la prima modifica persistente di altezza oltre il bordo fra due celle. La verifica del bake, di undo e redo e della riapertura in gioco è riportata nei [riscontri del 12 dicembre](#riscontri-storici-del-12-dicembre-2026).

L'[audit del terreno](../CreationKit/docs/terrain-authoring-audit.md) documenta il confronto con Skyrim e i materiali delle Dune. La ricognizione ai tempi del porting seguiva due percorsi, dall'[input Sculpt in Godot](../../DreadEngine/modules/crimson_world/crimson_terrain_editor.cpp) al campione modificato e da [Cell View](../CreationKit/src/CellView.cpp) al [worker 3D](../CreationKit/bridge/region_preview.gd).

Le sezioni successive registrano i requisiti e le ipotesi del piano originario. Per le funzionalità disponibili, i comandi e i vincoli di oggi vale il [percorso attuale](#percorso-attuale).

## Riferimenti storici e compatibilità

- **Desert Dunes** era la scena principale. Il `StreamingWorld` partiva da X/Z `−256 m`, copriva `512 × 512 m` e usava celle da `128 m`. Il Terrain diretto conteneva `4 × 4` celle. La cella locale `(2, 2)` era l'esempio verificato che distingueva un target dipinto da un materiale presente nella palette.
- **Desert Dune Sand** era il materiale base condiviso. Nelle Dune `layer_1` usava **Playground Weather Metal**. La sabbia di prova è stata rimossa. La base alimenta il profilo condiviso dei depositi meteo del Terrain. [Creare una nuova base e generare le superfici](../CreationKit/docs/region_generation_it.md) · [Materiale metallico](../materials/prototype/playground_weather_metal.tres) · [Audit dei materiali e dei pesi](../CreationKit/docs/terrain-authoring-audit.md)
- **Cell View** elenca le celle, accetta le esatte coordinate del suo grid e apre direttamente la singola **3D Render Window**. Nello stesso livello il worker resta aperto mentre cambia la cella. **Regions** ha la sua mappa integrata. Un'operazione di authoring usa la stessa finestra di rendering quando possibile, con controlli pertinenti allo strumento. Lasciare la finestra aperta dopo **Save**. **Cancel** o la chiusura senza salvataggio devono ripristinare lo stato salvato. [Percorso Cell View → Render Window](../CreationKit/src/RegionDialog.cpp) · [Viewport condiviso](../CreationKit/src/RenderWindow.cpp)
- Fino al collaudo di ogni tool nel Kit, Godot continua ad aprire e modificare gli stessi mondi con gli strumenti nativi. Entrambe le UI possono invocare lo stesso comando estratto. Una modifica del formato o una rimozione dell'authoring esistente va decisa quando i test dimostrano che scene e dati precedenti si aprono e funzionano attraverso il nuovo percorso.

## Architettura prevista dal piano originale

| Parte | Responsabilità |
| --- | --- |
| **Qt / Creation Kit** | Object Window, Cell View, selezione del mondo e del tool, proprietà, scorciatoie, comandi di undo/redo e salvataggio, stato e messaggi. Riusa la finestra nativa 3D, con controlli del viewport coerenti con il Kit e tooltip in inglese. |
| **Processo nativo Dread Engine** | Apre una sessione di authoring, idrata i dati sorgente, carica celle e vicini, riceve input del viewport, calcola hit test e pennello, conserva la cronologia della sessione, aggiorna mesh e materiali e gestisce pubblicazione e rollback. Possiede camera, streaming, meteo e renderer del gioco. |
| **Runtime del gioco** | Legge la scena e gli asset pubblicati, carica i tile vicini, collisioni, foliage e acqua, mantiene il meteo e il passaggio continuo fra celle. Fra i requisiti del porting figurava la compatibilità con il formato esistente. |

Partire dai binding nativi `apply_height_brush`, `apply_paint_brush`, `apply_foliage_brush` e `set_paint_target_material`. Il plugin Godot possiede ancora la regia degli strumenti, tra cui hit test, frequenza dei campioni durante il drag, modificatori, maschere, selezione, anteprima locale e commit di fine operazione. Estrarre la regia riutilizzabile dai metodi del plugin e fare in modo che Qt e Godot usino la stessa implementazione. Heightfield, collisione, composizione del paint e UV restano di competenza del processo nativo. [Binding Terrain](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp) · [Binding Paint](../../DreadEngine/modules/crimson_world/crimson_terrain_paint.cpp) · [Binding Foliage](../../DreadEngine/modules/crimson_world/crimson_terrain_foliage.cpp) · [Editor nativo](../../DreadEngine/modules/crimson_world/crimson_terrain_editor.cpp)

Il primo contratto previsto comprendeva apertura di sessione con revisione, scelta della cella, inizio/aggiornamento/fine o annullamento della passata, undo/redo, save e discard. Conservare nella sessione nativa la posizione e lo stato del pennello per ogni passata. Il Kit invia impostazioni e azioni di authoring, mentre il processo nativo riceve i movimenti del mouse nel suo viewport. L'IPC può partire dalla richiesta/risposta serializzata che esiste già nel worker. Durante un drag il processo aggiorna la geometria direttamente. Riservare l'IPC a comandi, stato e metadati di authoring. [Worker del Kit](../CreationKit/bridge/region_preview.gd) · [Coda richieste Qt](../CreationKit/src/RegionDialog.cpp)

La sessione runtime analizzata caricava le risorse necessarie alla preview. Un Terrain figlio di `StreamingWorld` può avere celle renderizzate senza che sia stata idratata la sorgente modificabile. L'apertura di una sessione di authoring deve caricare esplicitamente quote, componenti, edit layer delle altezze, fori, paint, palette e foliage e dichiarare il Terrain modificabile solo dopo la validazione. Una sessione deve distinguere livello, mondo, Terrain, cella selezionata e revisione. Mantenere stabile la posizione della camera quando cambiano cella, proprietà o risorse. [Caricamento del terreno](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp) · [Lettura della sorgente heightfield](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp) · [Input camera condiviso](../CreationKit/bridge/preview_camera_navigation.gd)

## Dati, identità e salvataggio nel piano originale

| Dato | Come trattarlo durante il porting |
| --- | --- |
| **Scena `.tscn` del mondo** | Conservare UID, gerarchia e riferimenti, configurazione di `StreamingWorld` e `Terrain`, coordinate, assegnazioni e ordinamento dei target, regole automatiche, acqua, caves, rivers e altri nodi autore. Mantenere compatibilità con le scene precedenti e con localizzazioni delle celle già salvate. |
| **`heightfield.res`** | Sorgente nativa per l'altezza con componenti, visibilità, pesi legacy/fine, target nominati e layer di authoring. Conservare le chiavi dei target e gli ID degli edit layer, inclusi peso, ordine e blend. Un cambio di materiale riusa la maschera del target. |
| **`foliage.res`** | Sorgente dei piazzamenti, trasformazioni e proprietà di istanza. Conservare gli identificatori di tipo e varianti, i trasform e i collider previsti. Un rigeneratore futuro deve distinguere piazzamenti generati con seed stabile e ritocchi manuali. |
| **`cell_*.scn`, `heightfield_lod.res`, `ground_material.res`** | Risultati del bake. Generare con la pipeline nativa. Il catalogo degli utilizzi autore deve puntare ai target e alle risorse sorgente, anche quando il file generato mantiene una vecchia dipendenza. |
| **Materiali, Texture Set, `TerrainAutoMaterial`** | Risorse riutilizzabili. Un salvataggio della risorsa condivisa si riflette nei mondi che la usano. Un'assegnazione o un uso è identificato dal mondo, dal Terrain e dalla chiave del target. Mantenere la lettura delle regole automatiche legacy `auto_*` durante la transizione. |

Mantenere come chiave di lavoro almeno **risorsa del livello, percorso del mondo, percorso del Terrain, coordinata della cella e chiave del target**. Una chiave di cella locale già salvata resta stabile. Quando arriveranno le coordinate firmate, introdurre una mappatura esplicita a un'origine globale e conservare quella locale per i dati precedenti. Salvare revisioni del livello e dello storage interessato per rilevare modifiche di altre sessioni. Verificare la revisione all'apertura e prima di pubblicare. Su conflitto mostrare la risorsa toccata e lasciare intatta la bozza. [Dati e bake](../../DreadEngine/modules/crimson_world/crimson_terrain_bake.cpp) · [Serializzazione della sorgente paint](../../DreadEngine/modules/crimson_world/crimson_terrain_paint_coverage.cpp) · [Identità e convenzioni](naming_conventions.md#placement-and-asset-identity)

**Undo** appartiene alla sessione e una passata del pennello costituisce un'operazione. L'undo deve recuperare gli stessi campioni, le stesse maschere e gli stessi piazzamenti interessati. Il redo riapplica la stessa operazione. Un nuovo comando dopo undo tronca il ramo redo di quella sessione. La cronologia può usare delta di regioni o chunk già mantenuti dal motore, evitando di copiare tutto il mondo a ogni movimento. Il cursore della cronologia e la revisione pubblicata sono stati distinti. **Save** aggiorna il secondo quando la transazione è completa e lascia aperta la finestra.

La pipeline Godot esaminata usava `EditorNode` per la scelta del proprietario di scena e `add_scene_save_completion` per coordinare serializzazione e bake. Il piano prevedeva di estrarre il contratto di preparazione, staging, commit e rollback e mantenere compatibilità con **Ctrl+S** di Godot. Preparare i file interessati, salvare la scena che li referenzia, poi completare la pubblicazione secondo lo stesso contratto con pulizia su errore. Verificare anche la copia di asset, perché il motore riserva uno storage indipendente quando copia un Terrain posseduto o quando salva un override di una scena condivisa. `Terrain::save_terrain()` copre la parte Terrain di quella transazione. [Ownership e transazione editor](../../DreadEngine/modules/crimson_world/crimson_terrain_bake.cpp) · [Notifica di salvataggio](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp)

## Sequenza originale degli Slice e criteri di regressione

Gli obiettivi sotto erano formulati prima delle implementazioni. La modalità chiamata **Region Selection** nel piano corrisponde alla maschera temporanea **Edit Mask** nel Kit. Per assegnare o disegnare le regioni del mondo si usa **World → Regions**.

### Slice 0 — Baseline di riferimento in sola lettura

- Verificare che un catalogo vuoto apra **New Worldspace**. Quando è disponibile una scena di prova, aprirne due celle distanti e controllare il centro osservato, i nomi delle risorse e il riuso del processo. Aprire Regions e completare una bozza senza salvarla. Avviare il livello di prova attraverso gli entry point del gioco.
- Rilevare UID, riferimenti, coordinate, layer, file interessati e revisioni. Usare il percorso di verifica del Kit e una piccola lettura nativa per le origini e le associazioni effettive. Annotare le misure di caricamento e streaming con la stessa posizione, meteo e condizioni della macchina. [Scena temporanea su due celle](../CreationKit/tests/terrain_round_trip.gd) · [Catalogo celle](../CreationKit/bridge/region_store.gd) · [Validazione del progetto nel Kit](../CreationKit/README.md#project-checks)

### Slice 1 — Aprire il contesto reale del materiale

- Estendere Cell View con una lettura tipizzata delle associazioni del Terrain, separate in base, regole automatiche attive, target con peso effettivo nella cella e materiali disponibili nel Terrain. La ricerca **Used By** del materiale apre la stessa cella e lo stesso target. Omettere i duplicati prodotti dal bake. Il catalogo dei livelli adatti al terreno deve poter crescere separatamente dal registro delle aree validato da Regions.
- Usare il worker mantenuto in memoria per applicare un `MaterialStore.preview_draft()` alla chiave di target con `set_paint_target_material`. Applicare una sola bozza validata per aggiornamento, mantenere il riferimento originale per l'annullamento e ricaricare la revisione salvata dopo **Save**. La bozza resta interna al worker. Le celle visibili dello stesso Terrain che usano quel target mostrano l'aggiornamento. Una preview limitata al singolo tile richiederebbe un punto di aggancio diverso.
- Per la copertura, fare una query limitata alla cella e alla revisione su pesi composti, anche quando provengono da formati precedenti. `is_paint_target_used` oggi risponde sui componenti caricati, non sulla singola cella. `get_paint_target_image` costruisce l'immagine dell'intero Terrain quando la sorgente è disponibile. Usarli per capire la semantica, poi riusare i campionatori e lo storage a blocchi per la query limitata. [MaterialStore](../CreationKit/bridge/material_store.gd) · [Target e copertura](../../DreadEngine/modules/crimson_world/crimson_terrain_paint_targets.cpp) · [Refresh di near e LOD](../../DreadEngine/modules/crimson_world/streaming_world.cpp)

### Slice 2 — Sessione modificabile e ciclo Sculpt completo

- Estrarre l'idratazione della sorgente e la transazione di pubblicazione prima di collegare la modifica persistente. Aprire una piccola scena di prova con due celle adiacenti e la stessa pipeline di runtime. Mantenere aperto il worker, il cielo e il viewport del Kit.
- Implementare una sola operazione di altezza con le stesse regole native per sito, raggio e forza. Usare l'input del viewport nativo e registrare una passata come comando reversibile. Testare drag attraverso il confine, annullamento della passata, undo, redo, save, apertura del risultato in gioco e in Godot e riapertura nel Kit. Simulare un errore in staging su un percorso di test e controllare che l'ultima versione pubblicata si apra ancora.
- Solo quando quel percorso è verificato trasferire gli altri strumenti Sculpt e Manage, inclusi visibilità, region selection ed edit layer. La regia mantiene le variazioni di modalità, anteprima e input nel motore. [Sorgente heightfield](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp) · [Invalidazione delle celle](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp) · [Salvataggio coordinato](../../DreadEngine/modules/crimson_world/crimson_terrain_bake.cpp)

### Slice 3 — Paint, foliage e ambienti interni al worldspace

- Portare **Paint** riusando target nominati, maschere, edit layer condivisi, metodi di blend, limitazioni, visibilità, undo e salvataggio. Prima provare un target esistente che attraversa il bordo, poi aggiunta, sostituzione del materiale e rimozione con undo. La sostituzione mantiene la chiave e la copertura. Mantenere l'Inspector Godot funzionante via comandi condivisi durante la transizione.
- Portare **Foliage** con palette, distribuzione, filtri, densità, varianti, collisioni e trasformazione di singole istanze. Le regole di generazione restano opzionali. Una futura generazione di regione scrive su dati riconoscibili e rigenerabili con seed riproducibili, con ritocchi manuali su un livello separato. Rivers, acqua, caves e fori mantengono riferimenti e resa durante ogni porting, quindi estendere i rispettivi strumenti dopo la verifica delle dipendenze del terreno. [Workspace Terrain](../../DreadEngine/modules/crimson_world/crimson_terrain_editor.cpp) · [Persistenza paint](../../DreadEngine/modules/crimson_world/crimson_terrain_bake.cpp) · [Runtime foliage](../../DreadEngine/modules/crimson_world/crimson_terrain_foliage.cpp)

### Parità dei comandi del Terrain editor

Completare il porting con la stessa copertura di comandi e interazioni dell'editor Godot. Inventariare **Manage**, **Sculpt**, **Paint** e **Foliage** per modalità e superficie valida. Registrare per ogni strumento le opzioni, il comportamento del pennello, i modificatori da tastiera e mouse, l'anteprima, la selezione, i menu contestuali, l'undo/redo e il salvataggio. Usare il percorso nativo come riferimento di test per verificare lo stesso risultato nel viewport del Kit.

Per **Paint** la baseline comprende **Paint**, **Smooth**, **Flatten**, **Noise**, **Visibility** e **Region Selection**, con gli stessi target, maschere, regole di blend, raggio, forza, falloff e peso obiettivo. Su Windows, **Shift + rotellina** varia la grandezza del pennello in Sculpt e Paint. **Ctrl + rotellina** varia la forza in Sculpt nelle modalità supportate. Verificare anche la regolazione durante la passata, il feedback dell'anello, la gestione del focus e la navigazione della camera. Ripetere le prove su celle adiacenti e verificare undo, redo, salvataggio e riapertura. [Modalità Paint](../../DreadEngine/modules/crimson_world/crimson_terrain_editor.cpp) · [Gestione della rotellina](../../DreadEngine/modules/crimson_world/crimson_terrain_editor.cpp)

### Slice 4 — Creazione del mondo e gruppi di lavoro

- Il Kit crea una scena con origine, celle, materiali, **Player**, **DynamicSky** e una coppia `StreamingWorld/Terrain` per partizione. La dimensione delle celle e le risoluzioni per sculpt e paint sono indipendenti. La cartella `data/landscape/<id>/region_<x>_<z>/` conserva la sorgente e il bake della singola partizione. [Struttura del mondo](architecture.md#scenes-and-ownership)
- I limiti di 16.384 celle e 256 partizioni sono limiti di configurazione. Una griglia di 64 × 56 celle da 125 m produce 56 km² in 56 partizioni da 8 × 8 celle. Prima di usare un mondo di queste dimensioni per la produzione, misurare memoria, salvataggi e streaming. Rimangono da verificare separatamente il passaggio in gioco, lo spostamento dell'origine e il raccordo dell'editing fra partizioni. [Associazione Terrain allo streamer](../../DreadEngine/modules/crimson_world/streaming_world.cpp) · [Limiti del singolo Terrain](../../DreadEngine/modules/crimson_world/crimson_terrain.h)

## Invarianti dei bordi e del mondo grande

Per un Terrain gli indici dei campioni sono `celle × segmenti + 1` per asse. Due tile condividono la stessa riga o colonna di campioni sul confine. La mesh calcola le normali leggendo i campioni vicini e usa UV ancorate all'intera griglia. Il bake conserva dati di bordo dettagliati per allineare la geometria vicina e distante. Una modifica dei campioni al bordo invalida anche le celle adiacenti interessate. Preservare queste proprietà quando un lato appartiene a un altro gruppo di lavoro. [Griglia e mesher](../../DreadEngine/modules/crimson_world/crimson_terrain.cpp) · [Campioni e normali di bordo nel bake](../../DreadEngine/modules/crimson_world/crimson_terrain_bake.cpp) · [Accoppiamento LOD](../../DreadEngine/modules/crimson_world/streaming_world_terrain_lod.cpp)

Per estendere una singola passata a più partizioni, usare lo stesso sistema di coordinate, dimensione cella e campioni canonici per i bordi. Definire chi scrive ciascun campione condiviso e come i vicini lo vedono nella propria revisione. Una passata che tocca entrambe le partizioni dovrà produrre la stessa geometria di un unico Terrain, inclusi raccordo di LOD, normali, PBR, paint, visibilità e collisione. Caricare i vicini necessari al pennello anche quando il resto del gruppo rimane scarico. Propagare l'invalidazione e verificare la pubblicazione dei due lati in modo coerente. Lo spostamento dell'origine di rendering deve lasciare stabili le coordinate autore, le risorse delle celle, le istanze, le zone e le proiezioni del terreno. [Rebase dello streaming](../../DreadEngine/modules/crimson_world/streaming_world.cpp)

## Criteri di verifica del piano originale

| Verifica | Esito da osservare |
| --- | --- |
| **Cell View e Regions** | Aprire l'ultima cella di un livello di prova, poi la prima. La prima apertura inquadra la cella scelta e il passaggio in uno stesso livello riusa processo e viewport. Una coordinata assente mostra un messaggio senza caricare la cella. Regions continua a completare e annullare una bozza dalla propria mappa. |
| **Materiale reale, salvataggio e annullamento** | In una scena di prova confrontare una cella con `base` e `layer_1` dipinto e una con la sola base. Cambiare roughness `0.92 → 0.27` in bozza, controllare il rendering del terreno reale e annullare. Confrontare gli hash delle risorse e della scena prima e dopo l'annullamento. Eseguire la prova di salvataggio su un materiale o una scena di prova, ricaricando poi l'ultima revisione. |
| **Sculpt e paint oltre bordo** | Con due tile da `128 m`, misurare altezza e normali lungo la riga comune, poi attraversarla in gioco. Controllare collisione e fori, posizione delle maschere, paint e transizione LOD vicino/lontano prima e dopo modifiche, undo, redo e riapertura. Ripetere dopo un rebase e con i vicini caricati in ordine inverso. |
| **Rollback e concorrenza** | Con una scena di prova, provocare un errore prima del commit e verificare che la revisione precedente continui ad aprirsi. Aprire due sessioni sulla stessa risorsa e tentare di salvare la più vecchia dopo un salvataggio dell'altra. L'errore deve conservare i dati pubblicati e la bozza locale. Vista la natura multi-file del progetto, misurare anche il riavvio dopo un'interruzione al confine della transazione. |
| **Round trip** | Modificare nel Kit, aprire dal gioco e da Godot, modificare con l'altro editor e riaprire nel Kit. Verificare UID, slot, edit layer, pesi, fori, collisioni, foliage e proprietà fuori dallo scope. Controllare che la scena di prova generata dal Kit funzioni attraverso gli entry point runtime normali. |
| **Resa e performance** | Confrontare due revisioni di uno stesso livello di prova nelle stesse posizioni e condizioni, ad esempio a `07:00` e `11:00` con Clear e una scena a vento forte con Sandstorm. Misurare primo frame, latenza del pennello, frame time CPU/GPU, picchi al confine, RAM/VRAM e durata del bake incrementale. Confrontare gli stessi tile, renderer e opzioni. Registrare l'eseguibile e il backend usati, distinguendo prove headless, test nativi e ispezione visiva. |

I test nativi vanno avviati con il motore del checkout e ripetuti sui percorsi di lancio effettivi dopo una build. La validazione headless controlla dati e comandi. Per la comparazione visiva usare D3D12 con lo stesso asset e lo stesso meteo del runtime. Eseguire compilazione e installazione secondo le regole della workspace, evitando di sostituire un eseguibile in uso. [Convenzioni e build engine](godot_conventions.md#engine-references) · [Build Kit](../CreationKit/README.md#build-on-windows)

## Rischi e decisioni valutati durante il porting

- **Dati sorgente e bake possono divergere** quando vengono cambiati due percorsi separati. La transazione condivisa, il controllo dei proprietari e la verifica di riapertura sono parte della prima operazione persistente.
- **Il costo di ricreare l'intero mondo a ogni modifica** cresce con il numero di celle. Mantenere il worker aperto, limitare l'aggiornamento alle regioni modificate e usare debounce per le proprietà che innescano l'aggiornamento di più tile. Misurare separatamente frame time e bake.
- **Le celle con bordi uguali possono comunque mostrare linee** quando normali, UV, maschere, fori o LOD sono calcolati separatamente. La prova di due tile e l'invalidazione dei vicini devono precedere il passaggio a più partizioni.
- **Un renderer indipendente è una scelta successiva**. Il primo porting riusa Dread Engine e la pipeline usata dal gioco, compresi luce, acqua, foliage, meteo e ombre. Se le misure individuano un collo di bottiglia, confrontare con un adattatore nativo o un mesher dedicato usando le stesse scene e gli stessi criteri. Scegliere quel percorso dopo la misurazione.
- **La migrazione dei riferimenti è una decisione separata**. Se serve un nuovo schema per worldspace, partizioni o profili, introdurre lettura compatibile, conversione verificabile e recupero dei dati. I target e i piazzamenti esistenti devono essere ancora identificabili dopo la conversione.
