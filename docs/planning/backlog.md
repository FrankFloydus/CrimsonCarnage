# Dread Origin · Lavori

Questa tabella raccoglie i lavori del progetto. Ogni ID è stabile. La colonna **Origine** conserva la sigla del [piano storico](../../CreationKit/docs/terrain_status_it.md). L’ordine delle fasi indica la sequenza concordata. **Dipendenze** elenca soltanto i prerequisiti confermati. Le schede sotto la tabella descrivono i criteri di accettazione.

Per le verifiche che scrivono dati usare mondi di prova dedicati. **Passo Nord** resta un riferimento in sola lettura. Controllare le prestazioni durante ogni consegna e registrare i limiti riscontrati. Seguire la guida a [Save All e ai salvataggi mirati del Kit](../../CreationKit/README.md#saving-the-project).

## Attività

| ID | Titolo | Dominio | Stato | Priorità | Origine | Dipendenze | Responsabile | Avanzamento | Verifica | Riferimenti |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| DO-001 | Selezione multipla in Cell View | Kit | DONE | High | A1 | - | Codex | Selezione condivisa fra mappa, elenco e Inspector. Caricamento 3D ancora esplicito | 13 dicembre 2026. Due prove Qt a 100, 125, 150 e 200%. Inversione 4 → 3.596 → 4 su 60 × 60, zoom, riordino, cambio mondo, menu contestuale e Ctrl+freccia superati | [Selezione](../../CreationKit/docs/terrain_status_it.md#a1) |
| DO-002 | Comandi di caricamento e isolamento | Kit | VERIFY | High | A2 | DO-001 | Codex | Build del Kit installata. Menu, Focus, Expand e Invert implementati. Regole manuali e isolamento provati con preview simulata. Comandi di residenza disabilitati fino a DO-003. Resta la verifica interattiva del Kit con autorizzazione dell’utente. | 13 dicembre 2026. Due test Qt al 100, 125, 150 e 200%. I con selezione vuota ripristina le eccezioni. Verificati Load, inversione, Unload e recupero da gruppo vuoto. Camera e streaming automatico su due partizioni superati in headless e D3D12. | [Modalità](../../CreationKit/docs/terrain_status_it.md#celle) |
| DO-003 | Caricamento e rilascio effettivi delle celle | Engine | APPROVED | High | A3 | DO-002 | - | Definito il comportamento dello streaming nella preview | Isolare quattro celle su quattro partizioni e verificare residenza, memoria e ripristino | [Streaming](../landscape.md#streaming) |
| DO-004 | Stato delle celle e direzione della camera sulla mappa | UI | APPROVED | High | A4 | DO-003 | - | Concordati simboli, conteggi e superficie selezionata | Confrontare contatori e celle residenti nei due temi dal 100% al 200% | [Prove Qt](../../CreationKit/docs/verification.md#qt-layout-checks) |
| DO-005 | Protezione delle bozze e continuità sui bordi | World | APPROVED | High | A5 | DO-003 | - | Disponibile il coordinamento dei tratti fra partizioni | Provare annullamento, errore, undo, bake e riapertura su entrambi i lati | [Persistenza](../../CreationKit/docs/verification.md#cross-cell-persistence) |
| DO-006 | Generazione incrementale sulle celle attive | World | APPROVED | High | B1 | DO-003, DO-005 | - | Definite invalidazione locale e pubblicazione globale | Confrontare il risultato su celle escluse e riaperte con una generazione integrale | [Generazione](../../CreationKit/docs/architecture.md#region-generation-and-landscape-textures) |
| DO-007 | Anteprima alla qualità finale senza salvare | Rendering | APPROVED | High | B2 | DO-006 | - | La bozza ordinaria è a risoluzione ridotta | Ottenere Full Quality dopo il rilascio e scartare risultati tardivi senza scritture | [Anteprima](../../CreationKit/README.md#preview-and-publish-the-surface) |
| DO-008 | Slope Falloff e Height Falloff per regola | World | DONE | High | B3 | - | Codex | Aggiunti Slope Falloff e Height Falloff per parent e child. Soglie aperte ignorate, larghezza zero compatibile. | Curva Neve/Ghiaccio 6–10° e pesi a zero verificati. 14 test nativi sul motore installato, prova su due partizioni con pubblicazione e riapertura, 8 prove Qt su quattro scale. | [Transizioni](../../CreationKit/docs/terrain_status_it.md#superfici) |
| DO-009 | Parità fra anteprima, pubblicazione e gioco | Rendering | APPROVED | High | B4 | DO-006, DO-007, DO-008 | - | Esistono prove separate di bozza e riapertura | Confrontare campione per campione le maschere R8 e le immagini D3D12 a condizioni uguali | [Prove regionali](../../CreationKit/docs/verification.md#terrain-and-regions) |
| DO-010 | Generazione di oggetti regionali V1 | World | DONE | Unassigned | P5.1 | - | - | Regole parent e child, filtro per superficie, impronte, preview e Save Regions | Su due partizioni 39 palme in editor e 22 + 17 in gioco. Rimozione e riapertura hanno preservato roccia e paint manuali | [Prova di riapertura](../../CreationKit/tests/region_objects_round_trip.gd) |
| DO-011 | Palette e pennelli manuali Foliage nel Kit | Kit | PROPOSED | Unassigned | P5 | DO-009 | - | Tipi e strumenti già disponibili nel motore | Dipingere oltre un bordo su terreno e mesh, cancellare e riapplicare con le stesse impostazioni | [Pennelli nativi](../landscape.md#painting-foliage) |
| DO-012 | Strati cartografici della Cell View | Kit | PROPOSED | Unassigned | P6 | - | - | Disponibili quote, nomi, elenco, materiali e coordinate | Riconoscere lago, sentiero e villaggio su due partizioni senza aprire il 3D | [Cartografia](../../CreationKit/docs/terrain_status_it.md#mondo) |
| DO-013 | Ridimensionamento dei mondi e importazione delle quote | World | PROPOSED | Unassigned | P7 | - | - | New Worldspace crea la griglia e le partizioni | Importare ed esportare campioni noti conservando scala, assi, posizione e identità delle celle | [Creazione mondo](../landscape.md#create-a-worldspace) |
| DO-014 | Piano d’acqua e laghi nel Kit | World | PROPOSED | Unassigned | P8.1 | - | - | Livello, shader e Water Profile disponibili nel motore | Provare un lago su due celle, immersione, pioggia, undo, bake e riapertura | [Acqua e meteo](../landscape.md#water-and-weather) |
| DO-015 | Fiumi, cascate ed effetti | World | PROPOSED | Unassigned | P8.2 | - | - | Disponibili River, RiverPoint ed effetti nel progetto | Attraversare un bordo, annullare lo scavo e verificare la continuità al cambio di dettaglio | [Effetti](../../world/environment/water_fx/README.md) |
| DO-016 | Grotte, ingressi e fori del terreno | World | PROPOSED | Unassigned | P8.3 | - | - | Disponibili Cave Workshop e Cave Graph in Godot | Percorrere due ingressi dopo il bake e confrontare geometria e collisioni dopo la riapertura | [Grotte](../landscape.md#cave-authoring) |
| DO-017 | Creazione di interni e collegamenti fra porte | Kit | PROPOSED | Unassigned | P8.4 | - | - | Doorway gestisce già il punto e l’orientamento di arrivo | Entrare e uscire da una casa, ritrovando la strada davanti e la soglia libera anche fra scene distinte | [Interni](../interiors_it.md#uscire-guardando-la-strada) |
| DO-018 | Continuità di ora, meteo e audio fra esterno e interni | Gameplay | PROPOSED | Unassigned | P8.5 | - | - | Clima, meteo e record audio disponibili | Durante un temporale confrontare strada, porta, stanza e finestra, poi luce e audio al rientro | [Audio e finestre](../interiors_it.md#audio-e-finestre-nel-nostro-progetto) |
| DO-019 | Validazione del mondo da circa 56 km² | World | PROPOSED | Unassigned | P9 | - | - | Provata la persistenza su mondi piccoli. Budget di produzione da concordare | Confrontare griglie 60 × 60 e 64 × 56 a 125 m per lato con contenuti e traiettorie equivalenti | [Scala](../../CreationKit/docs/terrain_status_it.md#prove) |
| DO-020 | Sincronizzazione delle pubblicazioni dal Kit a Godot | Engine | DONE | Unassigned | Kit → Godot | - | - | Aggiornamento automatico delle risorse e delle scene pulite. Gli oggetti in gioco si aggiornano al caricamento del livello | Passo Nord con 148 palme in editor e 148 in gioco, 148 collisioni. Prova separata con modifiche locali protette e sostituzione di un PNG in memoria | [Editor refresh](../../CreationKit/docs/architecture.md#editor-refresh) · [Test](../../CreationKit/tests/editor_publication.gd) |
| DO-021 | Misurare il costo di navigazione e pennellate a ogni fase | Rendering | PROPOSED | Unassigned | P0 | - | - | Prove Smooth, navigazione e rilascio disponibili | Ripetere la stessa sequenza prima e dopo e registrare frame time, picchi e memoria residua | [Misure](../../CreationKit/docs/verification.md#rendered-probes-and-timing) |
| DO-022 | Isolare l’errore intermittente dopo Merge Areas e Paint Map | Kit | PROPOSED | Unassigned | P0 | - | - | Una prova concorrente fallita, quattro ripetizioni isolate riuscite | Ripetere merge, paint, undo e redo sotto carico verificando insieme preview e avviso di modifiche pendenti | [Sequenze](../../CreationKit/docs/verification.md#focused-test-sequences) |
| DO-023 | Preservare input e focus dei pennelli | UI | PROPOSED | Unassigned | P1 | - | - | Tab breve e tenuto, V e indicatore del pennello disponibili | Cambiare focus tra mappa, elenco, testo e 3D senza tratti accidentali o scorciatoie perse | [Controlli](../../CreationKit/README.md#landscape-editing) |
| DO-024 | Verificare palette diverse sui bordi | World | PROPOSED | Unassigned | P2 | - | - | Sostituzione e riordino per partizione già operativi | Invertire l’ordine dei materiali, sostituire un target e confrontare identità e pesi dopo il bake | [Palette](../../CreationKit/tests/terrain_palette.gd) |
| DO-025 | Confrontare Manage, Sculpt e Paint con gli strumenti nativi | Kit | PROPOSED | Unassigned | P3 | - | - | Prove disponibili per opzioni, maschere e intensità | Ripetere Smooth, tratti oltre bordo, modificatori e undo. Registrare le differenze intenzionali | [Opzioni](../../CreationKit/tests/terrain_brush_options.gd) |
| DO-026 | Fusione selettiva degli Edit Layers | Kit | PROPOSED | Unassigned | P3 | - | - | Collapse All è disponibile per livelli compatibili | Confrontare contributi e pesi prima e dopo fusione, undo e riapertura preservando i livelli esclusi | [Livelli](../../CreationKit/tests/terrain_layers.gd) |
| DO-027 | Valutare la distinzione tra Texture Set e Material | UI | IDEA | Unassigned | P3 | - | - | Discussione rinviata. Nessuna migrazione autorizzata | Confrontare i flussi di creazione e modifica e identificare i riferimenti da preservare | [Risorse](../../CreationKit/README.md#inspect-textures-and-materials) |
| DO-028 | Gestire i prop manuali a cavallo di celle isolate | World | PROPOSED | Unassigned | P4 e P4.1 | DO-003 | - | Già disponibili posa, selezione di gruppo, gizmo e cronologia mista | Scaricare e ricaricare un confine, verificando una sola istanza, trasformazioni, visibilità, blocco e undo | [Piazzamenti](../../CreationKit/README.md#props-and-history) |
| DO-029 | Continuità di regole, figli e impronte fra partizioni | World | PROPOSED | Unassigned | P5.1 | DO-010 | - | Il distanziamento della stessa radice attraversa il bordo. Figli e regole diverse operano per partizione | A seed fisso confrontare generazione intera e suddivisa in entrambi gli ordini di caricamento | [Limiti V1](../../CreationKit/docs/terrain_status_it.md#p51) |
| DO-030 | Verificare gli oggetti regionali in isolamento | World | PROPOSED | Unassigned | P5.1 | DO-003, DO-010 | - | Le istanze seguono le celle di dettaglio | Ripetere isolamento ed espansione controllando conteggi, posizioni, ombre, LOD e rilascio dei gruppi | [Celle e oggetti](../../CreationKit/tests/region_generated_objects.gd) |
| DO-031 | Modificare e salvare le istanze Foliage manuali | Kit | PROPOSED | Unassigned | P5 | DO-011 | - | Da definire il comando che pubblica foliage.res per partizione | Trasformare una pianta, scolpire alla base, ricaricare, annullare, salvare e riaprire in gioco | [Vegetazione](../vegetation_pipeline.md#build-and-validate-an-asset) |
| DO-032 | Conservare i ritocchi locali agli oggetti procedurali | World | IDEA | Unassigned | P5 | DO-010 | - | Da valutare come escludere una singola istanza generata | Rigenerare con lo stesso seed mantenendo eccezioni, vegetazione manuale e prop indipendenti | [Regole](../../CreationKit/README.md#generate-objects-in-a-region) |
| DO-033 | Continuità fra partizioni dopo chiusura e riapertura | World | PROPOSED | Unassigned | P7 | - | - | I filtri hanno vicinati locali e chiudere una sessione azzera la sua cronologia terreno | Confrontare entrambi i lati dopo spostamento dell’origine, ordine inverso e bake | [Cronologia](../../CreationKit/tests/terrain_partition_history.gd) |
| DO-034 | Conservare la densità di pittura nelle partizioni grandi | World | PROPOSED | Unassigned | P7 | - | - | Otto celle con 1.024 intervalli richiedono 8.192 intervalli contro il limite attuale di 4.096 | Confrontare costi, perdita di dettaglio e continuità con maschere suddivise e risoluzioni locali | [Risoluzione](../../CreationKit/tests/terrain_paint_resolution.gd) |
| DO-035 | Recupero dopo interruzioni su più partizioni | Engine | PROPOSED | Unassigned | P7 | - | - | Esistono controlli delle revisioni e rollback | Simulare conflitto sulla seconda partizione e riavvio a metà pubblicazione. Riaprire l’ultima versione coerente | [Persistenza](../../CreationKit/docs/architecture.md#ownership-and-persistence) |
| DO-036 | Rilevare modifiche Godot e riconciliarle nel Kit | Kit | PROPOSED | Unassigned | P7 | - | - | Il Kit verifica le revisioni durante il salvataggio | Cambiare lo stesso record nei due editor e risolvere esplicitamente senza perdita di dati locali | [Sincronizzazione](../../CreationKit/docs/architecture.md#editor-refresh) |
| DO-037 | Verificare meteo regionale e preferenze locali | Rendering | PROPOSED | Unassigned | P8 | - | - | Environment, Climate e anteprima dalla camera sono disponibili | Con Weather Effects in World attraversare il confine nei due sensi e disattivare la precipitazione senza cambiare il mondo | [Meteo](../../CreationKit/tests/world_weather_preview.gd) |
| DO-038 | Valutare la vista esterna dalle finestre | Rendering | IDEA | Unassigned | P8.5 | - | - | Da confrontare apertura nel mondo e rappresentazione in una scena separata | Confrontare parallasse, ora, luce e meteo della vista interna con l’esterno e misurare il costo | [Finestre](../interiors_it.md#audio-e-finestre-nel-nostro-progetto) |
| DO-039 | Misurare i costi per cella e partizione | Engine | PROPOSED | Unassigned | P9 | - | - | Disponibili prove su piccola scala fino a 512 regioni e 128 contorni | Confrontare una griglia 8 × 8 e quattro celle fra partizioni variando densità, materiali e istanze | [Distribuzione](../../CreationKit/tests/region_object_generation.gd) |
| DO-040 | Named Working Sets per mondo | Kit | DEFERRED | Unassigned | C1 | DO-001 | - | Opzione successiva per gruppi locali sovrapposti | Salvare, richiamare e convalidare due gruppi dopo un ridimensionamento | [Opzioni](../../CreationKit/docs/terrain_status_it.md#opzioni) |
| DO-041 | Mostrare il terreno lontano durante l’isolamento | Rendering | DEFERRED | Unassigned | C2 | DO-003 | - | Preferenza proposta, inizialmente disattivata | Ruotare oltre il bordo e verificare contesto senza picking, occlusioni, oggetti né collisioni | [Opzioni](../../CreationKit/docs/terrain_status_it.md#opzioni) |
| DO-042 | Diagnostica dei costi della singola cella | Tools | DEFERRED | Unassigned | C3 | - | - | Da concordare la presentazione dei costi | Confrontare memoria, streaming ed elaborazione con i contatori del motore distinguendo risorse proprie e condivise | [Opzioni](../../CreationKit/docs/terrain_status_it.md#opzioni) |
| DO-043 | Valutare Shrink Selection | UI | IDEA | Unassigned | C3 | DO-002 | - | Proposto come operazione inversa di Expand Selection | Simulare sottrazione di un anello per selezioni con fori, contorni e celle isolate | [Opzioni](../../CreationKit/docs/terrain_status_it.md#opzioni) |
| DO-044 | Valutare aggiornamenti dei piazzamenti a partita avviata | Engine | IDEA | Unassigned | Kit → gioco | - | - | I nuovi piazzamenti si leggono al caricamento del livello | Definire cosa accade a stato della partita, istanze e collisioni durante un aggiornamento | [Contratto](../../CreationKit/docs/architecture.md#editor-refresh) |
| DO-045 | Distinguere i materiali di post-processing nel catalogo | UI | IDEA | Unassigned | Object Window | - | - | Segnalata una scheda priva di opzioni per alcuni materiali | Inventariare i tipi e proporre un comportamento esplicito per le risorse senza editor compatibile | [Catalogo](../../CreationKit/docs/architecture.md#object-window-and-material-previews) |
| DO-046 | Verificare camera e dettaglio dopo il rilascio del pennello | Rendering | PROPOSED | Unassigned | P0 | - | - | Corretto il cambio di dettaglio quando il punto di mira esce dal mondo in volo | Percorrere una griglia 2 × 2 da 125 m durante orbita, volo e rilascio senza far sparire le celle | [Rendering](../../CreationKit/docs/verification.md#rendered-probes-and-timing) |
| DO-047 | Rendere più leggibili i contributi di pittura | UI | IDEA | Unassigned | P3 | - | - | Difficile distinguere l’effetto di Blend Method e Layer Hardness su materiali simili | Confrontare aggiunta, sottrazione e copertura a parità di pennello con due texture contrastanti | [Materiali](../../CreationKit/README.md#materials-and-edit-layers) |
| DO-048 | Valutare la maschera di polvere nelle tempeste di sabbia | Rendering | DEFERRED | Unassigned | Meteo | - | - | La prova di integrazione nello shader è stata ritirata. Nessun ripristino automatico | Prima di riprendere, concordare un confronto con il meteo attuale | [Discussione sul meteo](codex://threads/01a25f0a-1ca1-7f23-9d30-a9d3b2675237) |
| DO-049 | Verificare la ripetizione delle dune a distanza | World | IDEA | Unassigned | Materiali | - | - | Texture continua disponibile. Eventuale intervento da valutare su terreno esteso | Confrontare inquadrature vicine e lontane a parità di scala UV | [Dune](codex://threads/01a26a9e-201f-7883-87b1-34bb405e6a45) |
| DO-050 | Misurare il contesto usato dopo la migrazione della documentazione | Tools | IDEA | Unassigned | Codex | - | - | Serve un campione di sessioni confrontabili prima e dopo la migrazione | Confrontare letture e consumo su richieste analoghe, segnalando le differenze di perimetro | [Codex Performance](codex://threads/01a26f37-e036-71b1-b076-a30283f15ce2) |
| DO-100 | Unificare il piano, le decisioni e le prove delle fasi precedenti | Tools | DONE | High | Pianificazione | - | Codex | Piano migrato. Stato e criteri leggibili per ID. Conservati gli indirizzi del piano storico | 13 dicembre 2026. Controllate 54 schede, dipendenze, 23 documenti e 763 collegamenti locali senza errori | [Archivio](archive/README.md) |
| DO-101 | Board locale consultabile senza server | Tools | DONE | High | Pianificazione | - | Codex | Disponibili Board, Elenco, Roadmap e Completate. Apri Board rilegge la tabella e rigenera la pagina | 11 test Python superati. In Chromium offline verificate ricerca, ordinamento, filtri, apertura schede, dipendenze ed Esc su 7 larghezze da 360 a 1920 px | [Guida](README.md) · [Test](test_board.py) |
| DO-102 | Integrare la gestione dei lavori nel plugin Dread Origin | Tools | DONE | High | Codex | - | Codex | Installato Dread Origin 1.1.1 nel solo ambito di progetto, inclusa la skill dread-planning | Doctor nativo ha rilevato 11 skill e 10 profili su 5 percorsi. Provati aggiornamento, riepilogo, dettaglio, ricerca, filtro e prossimo ID in JSON | [Comandi](README.md#consultare-il-piano) |
| DO-103 | Automatizzare le prove di pubblicazione Kit → editor → gioco | Tools | DONE | High | Kit → Godot | DO-020 | Codex | Due verifiche ripetibili con dati temporanei. Controllo dell’editor aperto e ripristino delle schede di prova | Ultima esecuzione su due partizioni con 30 palme e la roccia manuale. Ripresa dopo conflitto, reimport PNG, riapertura, rimozione e ripristino delle tre voci di sessione verificati. Invariati gli hash dei quattro file di Passo Nord controllati | [Procedure](../../CreationKit/docs/verification.md#generated-region-objects) |
| DO-104 | Condition System e anteprime live per oggetti e texture regionali | World | VERIFY | High | Regions · Generazione procedurale | DO-010 | Codex | Tappe 0–6. Preview nel dialogo della funzione, Maiusc+clic in 2D e 3D sul perimetro arancione. Le vecchie svolte oltre il terreno restano selezionabili sul tratteggio 3D. Nuovi vertici e pennelli limitati al mondo. Per Desert usare Edit Boundary → Fit Area to Terrain, verificare gli angoli fissi, provare Annulla e la navigazione 3D. Passo Nord in sola lettura. 9 funzioni reali, 8 anche come influenza. Dropdown provato con 10000 voci sintetiche più 2 descrittori. | Ritaglio e annullamento su coordinate Desert in memoria a quattro scale, 195 → 157 → 195 vertici, angolo (125,125) incluso. Pennello su due lati PASS. Prova D3D12 con Maiusc+clic esterno e test Qt con risposta obsoleta scartata. Preview spenta sospende la modifica in corso. Log do104-fit-qt.log, do104-guide-qt.log e do104-region_brush.log. 22 test Terrain, 5539 asserzioni sulla build e sul motore installato, SHA-256 identico. Ultima verifica Qt 4 suite a 100/125/150/200%. 336 confronti numerici con NOT, dentro/fuori, 32 curve, angolo fisso 390 campioni su due partizioni. Round trip e pubblicazione con editor aperto superati, 53 palme e roccia manuale conservata. D3D12 17 combinazioni renderizzate, frame p95 8,51 ms, 25 modifiche con un solo lavoro in attesa, 38,98 ms al risultato esatto esclusi Qt e debounce di 250 ms. Log do104-matrix.log e do104-region_condition_guides.log. Misure precedenti: 393 parent × 253 tentativi, 173831 visite, 32683 scarti reali, 8679 figli in 346 ms. Stesso hash legacy. Parità R8, sottofondo e trasformazioni a ordine invertito. Bordo 65/65. Round trip e pubblicazione con editor aperto superati, 48 palme e roccia manuale conservata nella prova editor. Ryzen 7900X, RTX 4090, D3D12 960×540, due partizioni, 4000 istanze. Cambio vista da 211–220 a 7,7–8,9 ms, primo risultato 253 ms. Dopo 25 modifiche, 227 ms oggetti e 36 ms texture esclusi Qt e attesa di 250 ms. Frame p95 8,38 ms. Log locali do104-dense.log e do104-region_rule_probe.log.  Limiti: guide campionate, quote salvate. Restano verifica manuale della vista 3D, orbita e latenza completa in Windows. | [Piano completo DO-104](do-104-condition-system.md) · [Avviso e raggi](do-104-condition-system.md#7-prima-urgenza--spiegare-e-correggere-i-limiti-di-generazione) · [Tappe e prove](do-104-condition-system.md#8-sequenza-di-implementazione) |
| DO-105 | Play Game e gestione delle sessioni dal Creation Kit | Kit | VERIFY | Unassigned | Play dal Kit · 1/3 | - | Codex | Toolbar Play, salvataggi, gestione del processo, sospensione e ripresa delle anteprime. Errori in View → Warnings. Da confermare pannelli, selezione e sessione esterna nel Kit. | Qt con processo figlio, Cancel, Play Saved, errore di salvataggio, Restart e Stop. Su Passo Nord D3D12 contatore 388, 388, 749 e GPU 3D del worker a 0% durante la pausa. Avvio da camera 4,67 s a 960×540 su RTX 4090. | [Salvataggi](../../CreationKit/README.md#saving-the-project) |
| DO-106 | Avviare il gioco con ora e meteo del Kit | Kit | VERIFY | Unassigned | Play dal Kit · 2/3 | DO-105 | Codex | Ora e meteo globali o locali con blocchi separati. Resta il confronto manuale fra toolbar, Restart e avvio dal Kit. | Prove headless e D3D12 con alba, notte, pioggia e tempesta di sabbia. Verificati confine regionale nei due versi, blocchi separati e insieme, avvio ordinario e integrità dei dati. | [Meteo](../../CreationKit/README.md#preview-the-worlds-weather) |
| DO-107 | Play from Here nella viewport 3D del Kit | Kit | VERIFY | Unassigned | Play dal Kit · 3/3 | DO-105, DO-106 | Codex | Menu 3D, coordinate e orientamento. Per le mesh del Kit si verifica la prima collisione fino a 1,5 m sotto il clic, a X e Z invariati. Restano da verificare a schermo menu, gesti degli strumenti e bake mancante. | Passo Nord D3D12 sul motore installato. Riprodotto lo scarto di 0,998 m e confermati appoggio a X 9,644 Z 12,532 e camminata di 0,9 m. Verificati terreno, camera, mesh, partizione, origine traslata, avvio ordinario, clic e trascinamento. Respinti acqua, pendenza eccessiva, collisione assente e dislivello di 2,1 m. | [Viewport](../../CreationKit/docs/ui.md#embedded-3d-views) |

## Criteri e vincoli

### DO-001 — Selezione multipla in Cell View

- Aprire **F4**. Condividere fra [mappa](../../CreationKit/src/CellMap.cpp) ed [elenco](../../CreationKit/src/CellView.cpp) un insieme di coordinate X/Z globali per mondo e una cella corrente per l’Inspector. Conservarle dopo aggiornamento e ordinamento.
- Clic per sostituire, trascinamento sinistro per il rettangolo. **Shift + clic** commuta una cella, **Shift + rettangolo** aggiunge e **Alt + rettangolo** sottrae. Il clic destro dentro la selezione la conserva.
- **Ctrl+A** seleziona tutte le celle valide, **Ctrl+I** inverte sull’intero mondo, **Esc** deseleziona. Limitare queste scorciatoie a mappa ed elenco. Conservare rotellina, pan centrale, Home, Go To e doppio clic.
- In una [prova Qt](../../CreationKit/docs/verification.md#qt-layout-checks) selezionare un quadrato 2 × 2, alternare una cella, aggiungere e sottrarre rettangoli, poi invertire due volte. Ripetere con una sola cella e cambiare mondo. Nessuna interrogazione di dettaglio per riga, apertura 3D implicita, scrittura o voce di undo.

### DO-002 — Modalità di caricamento

- Menu contestuale su mappa e tabella con **Focus Selection** (F), **Load Selected Cells**, **Unload Selected Cells**, **Isolate Selected Cells** (I), **Expand Selection**, **Invert Selection** e **Restore Automatic Streaming**. Lasciare **Rename Cell** per una cella. Expand aggiunge un anello, diagonali incluse, entro il mondo. Disabilitare i comandi ancora privi di effetto.
- In automatico seguire la camera in volo e il bersaglio in orbita. In manuale **Load** mantiene le celle residenti e **Unload** le esclude anche vicino alla camera. L’ultimo comando per cella prevale. Il resto continua a seguire la camera.
- **I** conserva modalità ed eccezioni locali, poi carica solo le celle scelte. In isolamento solo Load e Unload cambiano il gruppo. Un secondo **I** ripristina lo stato precedente anche a selezione vuota. **Restore Automatic Streaming** azzera le eccezioni.
- Confrontare I con la sequenza Load sulle quattro celle, inversione, Unload. Allontanarsi e tornare. Scaricare anche l’ultima cella e verificare che Cell View consenta di recuperare una vista utile.

### DO-003 — Isolamento nel motore

- Inviare al [processo di anteprima](../../CreationKit/bridge/region_preview.gd) le variazioni confermate dai comandi. Tradurre le coordinate globali con `cell_offset`. In [StreamingWorld](../../../DreadEngine/modules/crimson_world/streaming_world.cpp) gestire letture anticipate e richieste superate, evitando di tenere una cella obbligatoria per partizione. Applicare le eccezioni solo nel Kit.
- Escludere da rendering, picking e calcoli locali anche il terreno lontano delle celle rimosse. Liberare mesh, istanze, foliage e risorse esclusive scaricabili. Conservare mappa, dati sorgente e risorse condivise. Misurare separatamente il costo residuo di ogni partizione.
- Isolare quattro celle all’incrocio di quattro partizioni. Ruotare, uscire dal mondo e rientrare. A coda esaurita contare quattro celle di dettaglio, nessuna ricomparsa del terreno escluso e nessuna crescita continua di RAM o VRAM su cicli ripetuti. Ripristinare la modalità automatica. Verificare streaming e collisioni in un processo di gioco indipendente.

### DO-004 — Stato leggibile durante il caricamento

- In Cell View usare una barra compatta con icone e suggerimenti. Attenuare le celle escluse e marcare in azzurro quelle selezionate. Aggiungere simboli per celle fissate, caricamenti, modifiche pendenti e direzione della camera. Evitare pannelli permanenti nella Render Window.
- Mostrare quantità e km² selezionati, celle effettivamente residenti sul totale e modalità. Controllare i contatori mentre avanza la coda e alla fine. Provare la finestra minima al 100%, 125%, 150% e 200% in entrambi i temi.

### DO-005 — Proteggere bozze, tratti e bordi

- Prima di cambiare modalità o scaricare una cella, risolvere tratti attivi e operazioni pendenti. Conservare le bozze ove possibile. Prima di chiudere una sessione modificata offrire salvataggio, scarto esplicito o annullamento. Un errore deve lasciare bozza e stato recuperabili.
- Mostrare la porzione del pennello oltre il gruppo attivo e limitare le scritture. Per Smooth, erosione, pendenze e normali leggere una fascia di campioni esterni senza istanziare l’intera cella. Sincronizzare il campione comune e invalidare i bake dipendenti su entrambi i lati.
- Estendere il [coordinamento dei tratti](../../CreationKit/bridge/partition_strokes.gd). Confrontare con un terreno continuo quote, paint, maschere e fori sui confini interni ed esterni. Ripetere dopo undo, redo, espansione, conflitto e riapertura. Preservare la cronologia dei prop.

### DO-006 — Invalidazione locale e pubblicazione globale

- Ricalcolare l’unione delle impronte precedente e nuova, transizioni, sovrapposizioni e vicini necessari. Includere eliminazione di aree, modifiche di materiali e bake delle quote. Servire prima le celle visibili, poi le altre caricate. Aggiornare le escluse alla loro attivazione o al salvataggio.
- Ritagliare la griglia di pubblicazione mantenendo origine, passo, bordo condiviso, vicinato di pendenza, rumore in coordinate mondo e seed. In una coda asincrona con budget di memoria tenere conto di mondo, porzione, griglia, quote e vicini, regole ordinate, materiali, UV e versione dell’algoritmo. Scartare revisioni superate e liberare risorse escluse. Registrare celle e byte elaborati.
- [Save Regions](../../CreationKit/bridge/region_generation.gd) completa anche le parti scaricate, riusa risultati compatibili, verifica le revisioni e preserva la precedenza del paint manuale. Errore o annullamento lasciano apribile la versione precedente.
- Modificare una regione oltre il gruppo isolato. Controllare quali celle calcolano la preview durante il trascinamento, espandere il gruppo e pubblicare con una parte ancora scarica. Verificare quella parte in gioco rispetto alla generazione integrale.

### DO-007 — Dalla bozza alla qualità finale

- Durante il trascinamento mostrare **Draft Preview**. Alla pausa o al rilascio passare a **Refining**. Provare 200–300 ms di inattività prima di avviare il calcolo e misurare separatamente il tempo necessario a completarlo.
- Indicare **Full Quality** quando tutte le celle richieste mostrano le maschere definitive della revisione corrente. Revocare subito l’indicazione alla prima variazione, ignorare lavori scaduti e mantenere la navigazione reattiva.
- Segnalare le quote ancora da pubblicare. Riferire la qualità alle quote salvate e invalidare le celle interessate dopo **Save Terrain**. **Discard** ripristina le maschere pubblicate senza scritture.
- [Bozza ordinaria](../../CreationKit/bridge/region_draft_preview.gd) e pubblicazione prevedono fino a 512 e 4.096 intervalli per asse e partizione, più il campione finale. Le regole di oggetti filtrate con **On surface** usano già la griglia di pubblicazione. Nel [caso storico](../../CreationKit/docs/terrain_status_it.md#superfici) senza filtro, 250 m passano da 513 a 2.049 campioni per asse. La risoluzione dell’albedo è indipendente dai pesi.

### DO-008 — Sfumatura di quota e pendenza

- Nella prova Neve/Ghiaccio tutti i 2.577 salti interni di almeno 128/255 attraversavano la soglia di 8°. Riprodurre il caso su terreno sintetico con child a densità 30%, clustering 65 e pendenza 0–8°. La griglia grossolana rende più evidente il taglio.
- In [Landscape Textures](../../CreationKit/src/RegionTextureEditor.cpp) esporre per parent e child **Slope Falloff** in gradi e **Height Falloff** in metri, con valori numerici e suggerimenti. Conservare separati Transition geografica e falloff del pennello. [Validare](../../CreationKit/bridge/unified_region_data.gd) valori finiti, non negativi e intervalli ordinati. Coprire lettura, invalidazione, salvataggio e riapertura.
- Condividere fra preview e pubblicazione il [calcolo nativo](../../../DreadEngine/modules/crimson_world/crimson_region_generation.cpp). Campi assenti o zero devono conservare i pesi originali. Provare una curva `smoothstep` centrata sulla soglia, crescente al minimo e decrescente al massimo. Ignorare le soglie aperte. Gestire sovrapposizioni, intervalli degeneri e limiti 0–90°.
- Con massimo 8° e larghezza totale 4°, a 6°, 7°, 8°, 9° e 10° attendersi rispettivamente 100%, 84,375%, 50%, 15,625% e 0% del contributo disponibile. A larghezza zero i primi tre fattori rimangono al 100% e gli ultimi due a zero.
- Applicare i fattori anche con densità 100%. Il child sottrae al parent solo la propria quota. Conservare il totale tra fratelli, le priorità dei parent, la base, il seed e il contributo geografico. Evitare buchi o doppi pesi dopo gli arrotondamenti.

### DO-009 — Prova di parità prima dei pennelli Foliage

- Estendere le prove di [bozza](../../CreationKit/tests/region_draft_preview.gd) e [generazione](../../CreationKit/tests/region_generation.gd) con una rampa, una fascia di quota, due parent e più child. Includere densità 0 e 100%, soglie minime e massime, bordi tra celle e partizioni, gruppi sovrapposti, ordine di caricamento inverso e regole prive dei nuovi campi.
- A quote, griglia e revisione uguali confrontare ogni peso R8 per materiale e coordinata fra Full Quality, pubblicazione e nuovo processo di gioco, inclusi bordi e ritagli. Confrontare anche materiali, UV, paint manuale e immagini D3D12 con camera, luce, meteo e LOD equivalenti. Registrare ogni scostamento.
- Trascinare a raffica, annullare, ricaricare una cella, salvare a calcolo aperto e simulare un conflitto. Nessun risultato superato, nessun Full Quality su errore, hash su disco invariati durante la sola anteprima. Misurare il tempo fra fine input e qualità finale.

### DO-010 — Portata della generazione regionale V1

- In **World → Regions → Objects** usare [palme ed erba](../../CreationKit/docs/region_generation_it.md#oggetti-regionali) per controllare On surface, figli presso il tronco e Ground Texture. Il seed è condiviso con Landscape Textures. **Save Regions** pubblica i gruppi per partizione. La preview conta anche i piazzamenti scaricati.
- La regola modifica il gruppo. Un albero da spostare individualmente si posa come prop. I dati dei pennelli Foliage restano separati. Limiti della prima versione di 32 regole per regione e 32.768 istanze per partizione.
- Le [prove di pubblicazione](../../CreationKit/docs/verification.md#generated-region-objects) coprono riapertura, rimozione e tutela dei dati manuali. I casi fra partizioni e in isolamento sono in DO-029 e DO-030.

### DO-011 — Pennelli manuali Foliage

- Inventariare le funzioni del pannello nativo e quelle richiamabili dal Kit. Usare le risorse `FoliageType` esistenti, incluse le varianti di [Plant Variations](../world_formations.md). Mostrare miniature e controlli per densità per 100 m², distanza minima, pendenza, allineamento, scala e rotazione.
- Portare Paint, Erase con Shift, Single, Reapply e Fill distinguendo terreno e mesh. Provare tratti continui oltre bordo. Prima di esporre lo strumento chiarire quale comando conserva le modifiche, come previsto in DO-031.

### DO-012 — Strati cartografici

- Aggiungere strati attivabili per superficie dominante, acqua e rive, vegetazione e insediamenti con legenda compatta. Allineare Cell View, Regions, coordinate 3D e sovrapposizioni B e R.
- Dopo la pubblicazione aggiornare solo i riquadri modificati e mantenere la mappa consultabile a scene scaricate. Dal lago, sentiero e villaggio di prova aprire la cella corretta. Aggiornare la mappa e ritrovare selezione e isolamento. Ripetere dopo l’integrazione dell’acqua.

### DO-013 — Gestione dei mondi esistenti

- Presentare prima dell’importazione o del ridimensionamento scala, orientamento, origine e dati interessati. Conservare UID, coordinate, piazzamenti, foliage, regioni, percorsi e nomi delle celle mantenute.
- Esportare per cella quando una singola immagine supera il limite. Confrontare un campione noto per vertice e bordo dopo reimportazione. Decidere il trattamento delle risoluzioni diverse con DO-034 prima di cambiare il formato.

### DO-014 — Piano d’acqua

- Distinguere le funzioni disponibili nel motore da quelle legate all’editor Godot. Per acqua, fiumi, grotte e interni riusare risorse del progetto e vista 3D del Kit, con pubblicazione reversibile.
- Esporre attivazione, livello in metri, copertura, Water Profile, shader, riflessi, moto e immersione. Collegare luce, pioggia e vento al [cielo del mondo](../../CreationKit/docs/environments.md). Verificare rive e passaggio sopra e sotto la superficie prima e dopo un cambio di quota.

### DO-015 — Corsi d’acqua

- Modificare punti della spline River/RiverPoint, sezione, flusso e scavo del letto. Collegare rapide, cascate, spruzzi e schiuma a luce e meteo.
- Annullare insieme le modifiche correlate del letto. Dopo ricarica e isolamento verificare continuità del fondo, dell’acqua e degli effetti sul bordo e nei cambi di LOD.

### DO-016 — Grotte

- Collegare percorsi, volumi, camere, ingressi e fori di Cave Workshop e Cave Graph a mesh, collisioni, ambiente e bake.
- Entrare a piedi dalla superficie. Verificare che entrambe le aperture coincidano con le collisioni dopo scaricamento e riapertura. Scartare una modifica e verificare il ripristino di terreno, ingresso e collisioni.

### DO-017 — Porte e interni

- Creare scene interne nel Kit. Esporre destinazione, ritorno e controllo dell’orientamento di arrivo di Doorway.
- Verificare coordinate, spazio libero davanti alla soglia e caricamento della cella esterna. Uscendo, la camera deve guardare verso la strada. Ripetere con destinazioni in scene distinte.

### DO-018 — Ambiente degli interni

- Coordinare l’ora e il meteo attraverso il cambio di scena. Riutilizzare i [record audio](../../CreationKit/docs/architecture.md#audio-records) per volumi acustici, occlusione, riverbero, portali e attenuazione della pioggia e dei tuoni.
- Passare dall’esterno a un riparo, poi alla stanza e alla finestra. Verificare le variazioni di audio durante un temporale e il ritorno alle condizioni esterne. La visuale oltre una finestra richiede una decisione separata in DO-038.

### DO-019 — Dimensioni di produzione

- Confrontare 3.600 celle su 56,25 km² con partizioni parziali sul perimetro e 3.584 celle su 56 km² con 56 partizioni piene da 8 × 8. Misurare quattro celle isolate, volo automatico, caricamento manuale ed espansione. Ripetere con vegetazione, acqua, prop e meteo.
- I limiti del creatore sono 16.384 celle e 256 partizioni. Le prove su 300 e 512 regioni e 128 contorni dimostrano persistenza su scene piccole. Usare i risultati di DO-021 e DO-039 per concordare i budget prima di dichiarare sostenibile la scala di produzione.

### DO-020 — Ambito della sincronizzazione Kit → Godot

- [Publication](../../addons/creation_kit_sync/publication.gd) segnala salvataggi riusciti e importazioni convalidate. [Creation Kit Sync](../../addons/creation_kit_sync/creation_kit_sync.gd) aggiorna risorse in memoria, file generati e scene pulite. Le bozze, i salvataggi falliti e i file esterni al progetto restano locali.
- Il plugin attende la fine delle interazioni e delle importazioni. Se trova modifiche a scene, risorse o terreno, avvisa e sospende l’aggiornamento interessato fino alla risoluzione. Le celle di dettaglio in editor ospitano istanze interne senza collisioni o salvataggio duplicato.
- Verificare separatamente il gioco dopo il caricamento del livello e l’editor con una [pubblicazione su due partizioni](../../CreationKit/docs/verification.md#generated-region-objects). La verifica del verso inverso è in DO-036. L’aggiornamento dei piazzamenti durante una partita è in DO-044.

### DO-021 — Metodo di misura

- Annotare revisioni, eseguibili, hardware, backend, viewport, risoluzioni sculpt e paint, contenuti, traiettoria e stato delle cache. A parità di celle visibili e densità, misurare primo fotogramma, tempi CPU e GPU mediani, p95, p99 e massimo, latenza del tratto e del rilascio, tempo a Full Quality, caricamenti, picco e memoria residua, bake e riapertura.
- Ripetere [Smooth sullo stesso punto](../../CreationKit/docs/smooth_performance_it.md). Su due celle e due partizioni controllare campioni al bordo, normali, collisioni, maschere, undo, redo, rollback e riapertura nel Kit, in Godot e in gioco.

### DO-022 — Sequenza Merge Areas e Paint Map

- Registrare ordine e tempi delle azioni sia in isolamento sia durante altre operazioni. Verificare che preview attiva e avviso delle modifiche pendenti siano presenti insieme. Conservare traccia della prima divergenza per distinguere errore di sincronizzazione della prova ed errore dell’editor.

### DO-023 — Focus e scorciatoie

- Verificare Tab breve e tenuto, radiale V, navigazione con destro, indicatore di strumento, raggio e forza. Provare Ctrl + Shift e trascinamento sinistro, Shift + rotellina per il raggio, Ctrl + rotellina per la forza e Ctrl + destro per campionare.
- Con overlay regionale attivo controllare il campionamento dell’area e Ctrl + rotellina per la transizione. Premere F nei diversi contesti per distinguere inquadratura della mappa, posa dei prop e preset della regione.

### DO-024 — Identità dei materiali

- Creare palette adiacenti con target comuni in ordine diverso. Verificare aggiunta, sostituzione con pesi conservati, riordino e rimozione. Confrontare i pesi sul bordo per identità di materiale dopo undo, bake e riapertura.

### DO-025 — Strumenti di terreno

- Confrontare ognuna delle modalità con il pannello nativo usando stessa griglia, raggio, forza e falloff. Includere opzioni, modificatori, maschere, preview, restrizioni per cella, undo e salvataggio. Verificare il carattere temporaneo di Edit Mask.

### DO-026 — Fusione dei livelli

- Mostrare il risultato prima di fondere i soli livelli compatibili scelti. Verificare contributi, quote e pesi di tutti i livelli, inclusi quelli esclusi, prima e dopo l’operazione, dopo undo e dopo riapertura. Mantenere distinta la fusione degli Edit Layers dal raggruppamento dei contorni geografici con Merge Areas.

### DO-027 — Texture Set e Material

- Confrontare creazione, navigazione, anteprime e utilizzi nella palette, nelle regole regionali e negli altri materiali. Identificare i collegamenti e gli identificatori da conservare. Trattare i materiali di post-processing in DO-045 prima di discutere cambi di modello dati.

### DO-028 — Prop ai bordi

- Posare da Object Window, ripetere una posa e allinearla alla pendenza. Usare gruppo, duplicazione e gizmo a cavallo di due celle. Alternare esclusione e ripristino delle celle per verificare istanze uniche, blocco e visibilità. Controllare la cronologia mista dopo **Save Objects** e dopo lo scarto di una modifica al solo terreno.

### DO-029 — Distribuzione sui confini

- Provare due regole radice concorrenti, un figlio il cui raggio attraversa la partizione e una Ground Texture centrata sul bordo. Le impronte oggi si attenuano sul limite. Confrontare distanze, posizioni dei figli e pesi del terreno con una distribuzione continua, includendo il caso già coperto di un’unica radice.

### DO-030 — Gruppi generati in isolamento

- Separare il conteggio mondiale dai gruppi residenti nelle celle di dettaglio. Ripetere espansione, scaricamento e ripristino con una regola oltre il perimetro. Confrontare gruppi attivi, duplicati, memoria e costo delle ombre. Controllare separatamente le collisioni in gioco.

### DO-031 — Modifica delle istanze manuali

- Selezionare, trasformare e cancellare istanze e gruppi. Integrare le modifiche locali del [sistema nativo](../../../DreadEngine/modules/crimson_world/crimson_terrain_foliage.cpp), undo, redo e salvataggio per partizione. Aggiornare solo i gruppi interessati da scolpitura, fori, spostamento o cambio di superficie.
- Dopo riapertura confrontare conteggi, trasformazioni, contatto a terra, collisioni, vento, ombre, meteo, costo dei gruppi e passaggio ai LOD.

### DO-032 — Ritocchi dopo la generazione

- Valutare, dopo la prova dei pennelli, come riconoscere ed escludere singole istanze attraverso una rigenerazione. Confrontare due esecuzioni con seed invariato. Descrivere anche cosa accade cambiando seed o eliminando la regola di origine.

### DO-033 — Continuità dei dati

- Estendere la prova DO-005 ai vicinati dei filtri, alla cronologia tra sessioni e alle palette compatibili. Confrontare normali, PBR, UV, quote, pesi, fori, collisioni e passaggio al LOD sui due lati. Portare alla luce eventuali difetti che impediscono l’isolamento o la parità di anteprima durante le stesse fasi A e B.

### DO-034 — Densità delle maschere

- Misurare il dettaglio perso con otto celle e Paint 1.024 al limite di pubblicazione corrente. Valutare maschere suddivise, risoluzioni locali differenziate, campionamento del bordo e costo dei dati. Definire la compatibilità dei mondi esistenti prima di scegliere un nuovo formato.

### DO-035 — Integrità del salvataggio

- Confrontare UID, coordinate, piazzamenti, foliage, regioni, percorsi e nomi delle celle prima e dopo un conflitto o riavvio. Riaprire nel Kit, nell’editor e in gioco. Controllare che riferimenti e dati appartengano alla stessa revisione in ogni partizione.

### DO-036 — Modifiche provenienti da Godot

- Verificare cosa rileva il Kit quando Godot modifica una scena o un record già aperto. Provare sia con vista pulita sia con bozza concorrente. Rendere esplicita la scelta della versione prima di sovrascrivere e conservare la possibilità di annullare.

### DO-037 — Clima dalla camera

- Attraversare una regione pubblicata con neve e una con cielo sereno. Confrontare cielo, precipitazioni e transizione al passaggio della camera. Ripetere dopo avere disattivato e riattivato gli effetti. Verificare che le preferenze di preview lascino invariati Environment, Climate e Weather su disco.

### DO-038 — Visuale oltre la finestra

- Distinguere l’apertura con esterno nello stesso mondo dalla vista ricostruita per una scena interna separata. Provare lo spostamento laterale vicino alla finestra, la variazione di ora e un temporale. Valutare separatamente resa visiva e comportamento dei portali audio.

### DO-039 — Costo della residenza

- Separare il costo di una partizione, di una cella e dei suoi vicini. A più densità registrare RAM, VRAM, elementi residenti, coda, pause al cambio cella, tempi di preview e bake. Ripetere la misura ridotta a ogni sistema aggiunto.

### DO-040 — Gruppi richiamabili

- Memorizzare gruppi locali per mondo anche sovrapposti. Segnalare le coordinate divenute invalide dopo un ridimensionamento. Il richiamo deve lasciare intatti dati di clima e gameplay.

### DO-041 — Contesto lontano

- Se attivato, mostrare solo il terreno distante a basso dettaglio. Escludere interazioni, prop, foliage e collisioni. Verificare che restino visibili le celle dettagliate anche quando il punto di mira esce dal mondo.

### DO-042 — Costi per cella

- Separare memoria propria e condivisa per evitare doppi conteggi. Associare ai costi di streaming ed elaborazione un intervallo di misura riproducibile con DO-039.

### DO-043 — Riduzione della selezione

- Definire il comportamento sui bordi del mondo, sui fori e sui gruppi disgiunti. Verificare l’effetto dell’operazione su una sola cella e sul gruppo intero, senza avviare caricamenti.

### DO-044 — Partita in corso

- Distinguere l’aggiornamento della preview dall’effetto sui piazzamenti già presenti in una partita. Prima di introdurre un ricaricamento a caldo esaminare le istanze modificate, rimosse, vicine al giocatore o con cui ha già interagito.

### DO-045 — Catalogo dei materiali

- Verificare quali tipi compaiono nella categoria Material di Object Window. Rilevare schede vuote, disponibilità di anteprime applicabili e riferimenti consultabili. Confrontare i risultati con le attività di creazione e modifica in DO-027.

### DO-046 — Camera e dettaglio

- A camera ferma e durante il giro ripetere un tratto, rilasciare il mouse e spostare il punto di mira oltre il bordo. Controllare le celle di dettaglio attive e la continuità del rendering prima, durante e dopo il rilascio.

### DO-047 — Feedback sul paint

- Usare prima due texture contrastanti, poi due terreni visivamente simili. Variare un solo parametro per volta. Confrontare l’effetto previsto con i pesi effettivi prima e dopo il tratto e registrare quali combinazioni rimangono difficili da interpretare.

### DO-048 — Polvere nel meteo desertico

- La disponibilità della maschera non autorizza il ripristino della modifica allo shader. Mantenere il comportamento corrente finché il confronto non sarà richiesto.

### DO-049 — Dune su grandi superfici

- Verificare prima se il motivo ripetuto emerge sul terreno, distinguendo la continuità del singolo bordo dalla ripetizione su più celle. Conservare il materiale attuale.

### DO-050 — Consumo di contesto

- Confrontare campioni di lavoro simili. Distinguere le letture di documenti dai costi di build, test e attività delegate. Evitare conclusioni su campioni non confrontabili.

### DO-100 — Stato del progetto

- Conservare le sigle originarie e distinguere un intervento già verificato da una proposta. Usare un solo stato per attività. Il piano precedente rimane raggiungibile con le ancore originarie.

### DO-101 — Consultazione locale

- Aprire la pagina rigenerata a partire dal Markdown. Cercare una voce relativa al falloff, ordinare la tabella, navigare tra dipendenze e verificare lo storico. Provare sia le larghezze di un desktop sia quelle di una finestra stretta.
- Bloccare ID duplicati, dipendenze mancanti o circolari, chiusure prive di prova e aggiornamenti su un file già cambiato.

### DO-102 — Plugin e comandi di pianificazione

- Conservare la configurazione riservata al progetto. Il coordinatore registra decisioni e risultati. Gli specialisti restituiscono le verifiche senza creare altre code.
- Consultare una sola scheda o fase alla volta. Verificare il comando per trovare il prossimo lavoro pronto senza promuovere automaticamente le proposte.

### DO-103 — Verifiche di pubblicazione

- Eseguire le prove su mondi temporanei. Controllare la pubblicazione, la riapertura, la protezione delle modifiche locali e la rimozione degli oggetti generati. Preservare i recenti dell’editor e non modificare il mondo dell’autore.

### DO-104 — Condition System e anteprime live

- Leggere il [piano operativo](do-104-condition-system.md) e partire dalla tappa 0. Riprodurre “Too many overlapping object candidates” in una scena temporanea. Distinguere costo delle ricerche, tentativi e sovrapposizioni reali. Rendere leggibili Density, Radius, Parent radius e Size con stime e cerchi sul terreno.
- Usare un solo Condition Item con Context modificabile, Function ricercabile, parametri dinamici e filtri rapidi. Integrare Conditions, Influences e Distribution per oggetti e texture, rispettando parent, figli, impronte e ritocchi.
- Mostrare regola isolata, peso combinato, risultato effettivo e causa degli scarti senza salvare. Verificare annullamento, qualità finale, prestazioni e riapertura su due partizioni. Passo Nord resta in sola lettura.
- Aggiornare questa scheda per tappa. Alla consegna riportare misure, limiti e procedura manuale. Attendere la verifica dell’utente prima di segnare il lavoro completato.

### DO-105 — Play Game e gestione delle sessioni dal Creation Kit

- Aggiungere una toolbar separata dall’orologio. Scorciatoie proposte da verificare nel Kit per Play Game (F5), Play Current World (F6), Restart (Ctrl+F5) e Stop (F8). Distinguere la scena principale dal mondo aperto e spiegare eventuali scene mancanti.
- Centralizzare in GameLaunchController la gestione del processo Qt. Avviare DreadEngine.exe con la sola finestra di gioco, mantenendo aperto il Kit. Restart ripete l’ultima richiesta completa. Stop agisce solo sulla sessione avviata dal Kit.
- Elencare le modifiche pendenti a terreno, oggetti e regioni. Offrire Save & Play, Play Saved e Cancel, con salvataggio automatico facoltativo. Rispettare i salvataggi separati, fermarsi su conflitto o errore e conservare le bozze. Valutare in futuro una sessione su dati temporanei senza pubblicazione.
- Sospendere il rendering delle anteprime durante il gioco. Misurare tempi di avvio e carico GPU. Dopo Stop, chiusura della finestra, errore o arresto inatteso verificare ripresa, camera, selezione, strumenti e pannelli. Controllare che una sessione esterna resti intatta.

### DO-106 — Avviare il gioco con ora e meteo del Kit

- Nel menu Play Settings offrire Use Preview Time e Use Preview Weather, attivi di default, e Lock Time e Lock Weather, inizialmente disattivati. Leggere PreviewWeatherState al lancio. Usare i valori della scena per le opzioni di anteprima escluse.
- Con World calcolare il meteo regionale nel punto di partenza. Con un preset applicare il meteo scelto. Lasciare evolvere normalmente ora e simulazione salvo blocchi espliciti. Tenere separati i controlli di visualizzazione della preview e la simulazione completa di gioco.
- Provare alba, notte, pioggia e tempesta di sabbia, attraversare un confine regionale e verificare i blocchi singolarmente e insieme. Confrontare Restart e un avvio ordinario successivo. Verificare che gli override restino confinati al processo e che scena, preset e mondo su disco siano invariati.

### DO-107 — Play from Here nella viewport 3D del Kit

- Aprire il menu con un clic destro breve. Conservare navigazione con trascinamento, Ctrl+clic destro e gesti degli strumenti come la chiusura di un poligono. Includere Play from Here, Play from Camera e Copy World Coordinates.
- Riutilizzare CRIMSON_PLAY_FROM_CELL e i controlli nativi di StreamingWorld per scena, mondo, cella, posizione e superficie. Ereditare la direzione orizzontale della camera e, se attivo, Local Override della viewport secondo le opzioni di DO-106. Conservare la compatibilità con Play from Here nell’editor Godot.
- Verificare il punto di arrivo su terreno e mesh con collisione, anche dopo uno spostamento dell’origine di streaming. Mostrare il motivo quando il punto è sott’acqua, manca la collisione o serve il bake. Evitare partenze silenziose altrove. Ripetere con Restart e controllare il successivo spawn ordinario.
