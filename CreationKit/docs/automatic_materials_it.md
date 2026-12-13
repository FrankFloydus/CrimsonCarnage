> **Archivio della versione precedente.** Per il Kit attuale segui [Dalla prima superficie al passo innevato](region_generation_it.md). La vecchia finestra Automatic Materials e il mondo Frontiera sono stati ritirati. La guida attuale riutilizza le otto texture originali con le regole di Regions.

# Frontiera · Tutorial del terreno da zero

Costruirai un canyon di arenaria con un passo ghiacciato e un sentiero che lo attraversa. Alla fine potrai spostare il confine del ghiaccio senza ridipingere il sentiero.

**Se hai già creato Frontiera e Desert**, apri la cella in Cell View e riprendi dal capitolo 4. Per il primo confronto usa una parete senza pittura manuale. Se hai già scavato il canyon, puoi passare direttamente al capitolo 5. Ogni esperimento suggerisce valori di partenza, modificabili a piacere.

| Cosa vuoi controllare | Dove si trova | Cosa salvi |
| --- | --- | --- |
| Colore della sabbia | Object Window → Miscellaneous → Texture | L'immagine sorgente |
| Colore e risposta alla luce di una superficie | Miscellaneous → Texture Set | Un materiale riutilizzabile |
| Dove compaiono sabbia e roccia | World → Automatic Materials | Un profilo condiviso |
| Quale profilo vale per il mondo o per un'area | World → Regions → Auto Material | Un'assegnazione e i suoi confini |
| Cosa disegni a mano | Terrain Materials and Edit Layers → Materials | I materiali disponibili per il pennello |
| Cosa puoi nascondere o attenuare insieme | Terrain Materials and Edit Layers → Edit Layers | Uno strato di modifiche al terreno |


Parti dalle immagini in `res://textures/landscape/tutorial/`. **Desert** e **Frozen** sono i nomi che darai tu a due profili. Compariranno nell'elenco del mondo dopo che li avrai salvati.

## 1. Crea la sabbia

1. Se all'avvio si apre **New Worldspace**, premi **Close**. Potrai riaprirlo da **File → New Worldspace**.
2. Nella **Object Window** apri **Miscellaneous → Texture**. Disattiva **Show Edited Forms Only** e cerca **Dune Sand A**.
3. Fai clic destro su **Dune Sand A** e scegli **Create Texture Set...**. In **Texture Maps → Albedo** verifica che sia selezionato `dune_sand_A.png`. L'albedo dà il colore alla superficie.
4. Scrivi **Desert Dune Sand** in **Name** e verifica **File name** `desert_dune_sand`, senza estensione. In **Surface Properties** imposta **Roughness** a **0,91** per ottenere una superficie opaca.
5. Premi **Save**, attendi la conferma e poi **Close**. Svuota il filtro e vai in **Miscellaneous → Texture Set**. Cerca **Desert Dune Sand**.

**Verifica** che la sabbia compaia fra i Texture Set. Il PNG è ancora fra le Texture. Hai creato una superficie riutilizzabile. Nessuna regola decide ancora dove metterla.

## 2. Crea la roccia e scrivi la prima regola

Ripeti il passaggio 1 partendo da **Red Sandstone A**. Usa **Desert Red Sandstone** come nome e `desert_red_sandstone` come file. Imposta **Roughness** a 0,85 e lascia **Metallic** a 0.

1. Svuota la ricerca, scegli **World → Automatic Materials** e premi **Ctrl+N** nella **Object Window**.
2. Inserisci **Name** `Desert` e **File name** `desert`. A sinistra trovi i cursori, a destra **Demo Terrain**. L'anteprima si aggiorna già durante la creazione, anche senza un mondo. Finché **Base** è vuota il terreno ha un aspetto neutro.
3. Seleziona **Overview** e scegli **Desert Dune Sand** in **Base (required)**. Guarda la sabbia coprire il rilievo. Aggiungi **Desert Red Sandstone** in **Rock** e lascia gli altri Texture Set su **None**.
4. Passa a **Slopes**. Imposta **Rock Start (°)** a **28** e **Full Rock (°)** a **41**. Cerca il punto sul pendio in cui la sabbia inizia a lasciare il posto alla roccia. Sposta **Rock Start (°)** a 15 e poi di nuovo a 28 per vedere dove si sposta il bordo.
5. In **Advanced → Variation and Distance** imposta **Transition Breakup**, **Macro Variation** e **Height Blend** a 0. Così il primo confronto usa solo le regole geometriche.
6. Passa a **Summit**. Attiva **Advanced → Scree and Rock → Use Rock Elevation**. Imposta **Rock Start (m)** a 13,7 e **Full Rock (m)** a 15,9. Disattiva e riattiva la casella per vedere l'effetto della quota sulla cima. Lasciala attiva per il capitolo 4.
7. Premi **Save**, attendi la conferma e poi **Close**.

Il terreno di prova misura **72 × 72 m** e sale da 0 a circa 20 m. Con **Shore** osservi la riva simulata a quota 0 m. L'acqua non viene disegnata. **Reset View** ripristina l'inquadratura selezionata e lascia intatte le regole.

**Verifica** che **World → Automatic Materials** elenchi **Desert**. Il profilo salvato in `res://world/auto_materials/desert.tres` contiene i riferimenti alle due superfici e le regole di pendenza e quota. È questa la voce che potrai assegnare al mondo.

## 3. Assegna Desert a un mondo nuovo

Apri **File → New Worldspace**. Per l'esercizio usa **Frontiera**, ID `frontiera`, una griglia **2 × 2** centrata, celle da **125 m** e qualità **High**. Il terreno misura 250 × 250 m, cioè 0,0625 km². Lascia **Region edge** a 8 per tenere le quattro celle nella stessa partizione di caricamento.

In **Landscape Materials → Default profile** scegli **Desert**. Il campo **Base** ora deriva dal profilo. Lascia vuota la lista **Paint** per questa prima prova. Premi **Create Worldspace** e attendi la fine del bake.

In **Cell View** fai doppio clic su una cella. Con il terreno piatto vedrai sabbia. La risoluzione High a 125 m corrisponde a circa 24,5 cm fra i vertici e 12,2 cm fra i campioni della maschera di pittura. Il contatore Paint 0/3 indica quanti materiali manuali aggiuntivi hai scelto. La roccia di Desert è già disponibile per la regola automatica.

## 4. Scava un canyon e isola le regole

Nella **3D Render Window** premi **B** oppure spunta **View → Cell Borders**. Le linee gialle tratteggiate mostrano i bordi delle celle. Scegli un bordo da attraversare con il canyon. Mentre scavi, la linea segue il fondo e le pareti. Premi di nuovo **B** per nasconderla. Il Kit ricorda la scelta anche dopo la chiusura. I bordi delle celle sono indipendenti dai confini delle regioni Desert e Frozen.

Porta il puntatore sulla vista 3D. Per guardarti intorno trascina col destro. Muoviti con WASD e sali o scendi con E e Q. Premi **H**. Seleziona **View → Brush Overlay → Full** per tenere sott'occhio nome, forza e raggio. Tieni premuto **V**, punta a uno strumento sull'anello esterno e rilascia V. Verifica che il cursore indichi Sculpt.

1. **Pendenza**. Seleziona **Lower**. Prova con raggio 8 m, forza 0,35 e falloff 50%. Scava una curva lunga circa 30 m, ripassando più volte sullo stesso tracciato. Sotto quota zero la regola di altitudine di questo esercizio non interviene. Cerca arenaria sulle pareti e sabbia sul fondo piatto. La roccia comincia a 28° e arriva a piena copertura a 41°. Se la sabbia copre ancora tutto, restringi il raggio e insisti al centro del solco.
2. **Smooth**. Leviga un solo fianco con raggio 6 m e forza 0,30. Confrontalo con l'altro. La sabbia ritorna dove la pendenza scende sotto la soglia. Usa **Ctrl+Z** e **Ctrl+Y** per confrontare la stessa inquadratura. Se non cambia più nulla, spostati sul bordo di un rilievo. Una superficie uniforme è già liscia.
3. **Quota**. Con **Raise**, raggio 20 m e forza 0,5, costruisci un rilievo separato. Usa **Flatten** partendo dalla sommità per ricavare una terrazza. Con **Use Rock Elevation** attivo una terrazza oltre 15,9 m può essere tutta di roccia anche se piatta. Tra 13,7 e 15,9 m il contributo della quota cresce gradualmente. Il motore prende il contributo maggiore fra quota e pendenza. Per provare la regola su una collina bassa, nel capitolo 5 attiva **Preview on World** e abbassa temporaneamente le soglie a 1 e 2 m.
4. **Persistenza**. Attraversa un bordo di cella con un tratto di Raise, annulla e ripeti. Premi **Save Terrain** e attendi la conferma del bake. Chiudi la vista, riapri la cella adiacente e osserva lo stesso tratto da entrambi i lati. Il profilo resta collegato al mondo. Le modifiche di forma sono registrate nel terreno.

### Comandi del pennello

| Azione | Comando |
| --- | --- |
| Alternare Sculpt e Paint | Premi e rilascia Tab |
| Usare temporaneamente l'altra modalità | Tieni Tab mentre trascini col sinistro, rilascia il mouse e poi Tab |
| Scegliere strumento o materiale | Tieni V e rilascia sull'icona. Al centro annulli la scelta |
| Cambiare raggio | Ctrl+Shift e trascinamento sinistro orizzontale, oppure Shift+rotella |
| Cambiare forza | Ctrl+rotella |
| Invertire Raise e Lower o cancellare in Paint | Shift durante il tratto |
| Annullare il tratto in corso | Esc |
| Campionare il materiale sotto il puntatore | Ctrl+clic destro |
| Uscire dalla modifica del terreno | H |

## 5. Confronta le variazioni nello stesso punto

Riapri **Desert** con doppio clic in **World → Automatic Materials**. Espandi **Advanced → Variation and Distance** e porta i tre cursori qui sotto a **0**. In **Demo Terrain** scegli l'inquadratura indicata. Per ogni prova porta **un solo cursore da 0 a 1 e poi di nuovo a 0**. Tieni ferma la camera durante il confronto. Puoi provare tutte le combinazioni prima di salvare.

| Cursore | Vista | Cosa cambia |
| --- | --- | --- |
| Transition Breakup | Slopes, poi Summit | Il contorno dell'arenaria diventa irregolare. Il rumore modifica le maschere di pendenza e quota |
| Macro Variation | Overview | Sulla distesa di sabbia compaiono ampie zone più chiare e più scure. Cambia la luminosità della superficie |
| Height Blend | Slopes, da vicino | Dove sabbia e arenaria si sovrappongono, i dettagli in rilievo di una texture emergono attraverso l'altra. La forma del pendio resta identica |

**Height Blend** usa l'altezza codificata nel canale alfa dell'albedo, se presente. Altrimenti ricava un rilievo dal contrasto normalizzato di ciascuna texture. Sulla sabbia pura l'effetto è nullo. Se fatichi a vederlo, allarga la fascia mista portando **Rock Start (°)** a 15, ripeti il confronto e torna a 28.

Per regolare la dimensione delle macchie, imposta **Macro Variation** a 1 e prova **Pattern Scale (m)** da 85 a 25. Le macchie diventano più piccole. Scegli ora i valori che vuoi tenere.

### Controlla il risultato su Frontiera

**Preview on World** è disattivato all'apertura. Attivalo per vedere la bozza nella **3D Render Window** dove il profilo è già assegnato. Disattivalo per ritrovare nel mondo l'ultima versione salvata. La demo continua a mostrare la bozza. Premi **Save** quando sei soddisfatto. Il profilo è condiviso e il salvataggio aggiorna tutti i suoi utilizzi, compresa la vista 3D aperta, anche con la casella disattivata. Non serve **Reload**.

### Esercizi facoltativi per gli altri slot

Aggiungi una superficie alla volta usando lo stesso procedimento del capitolo 1. Provala nella demo. Per escludere una regola rimetti il suo slot su **None**. Salva solo le modifiche che vuoi conservare.

| Slot | Esempio | Esperimento |
| --- | --- | --- |
| Soil | Salt Clay A → Desert Salt Clay | Varia Soil Angle e Soil Fade e osserva la parte bassa del pendio |
| Ground Cover | Desert Salt Clay | Prova Cover Amount a 0, poi a 0,4 su terreno dolce |
| Scree | Desert Gravel A → Desert Gravel | Cerca una fascia di detriti intorno a Scree Angle 33°. Cambia Scree Width |
| Shore | Desert Salt Clay | Scegli la vista Shore e prova Shore Height a 0 e poi a 2 m. Guarda la fascia sopra quota zero. Nel mondo la regola segue il livello dell'acqua configurato |
| Second Rock | Frost Shale A → Frozen Frost Shale | Nel profilo Frozen del capitolo successivo, prova Second Rock Mix e poi Strata Amount. Osserva le bande sulla parete |
| Snow | Frozen Powder Snow | Su Desert prova una Snow Line che tagli un rilievo visibile, con Snow Noise a zero. Regola Snow Fade e Snow Max Angle. Su Frozen la neve sarà già la base |

## 6. Crea Frozen con lo stesso procedimento

Crea due nuovi Texture Set come nel passaggio 1. Nel filtro **Texture** digita `landscape/tutorial/` per vedere solo le otto immagini del tutorial. Nel progetto esiste anche una seconda immagine chiamata **Powder Snow A** in un’altra cartella.

| Texture | Name | File name |
| --- | --- | --- |
| Powder Snow A | Frozen Powder Snow | `frozen_powder_snow` |
| Slate Cliff A | Frozen Slate Cliff | `frozen_slate_cliff` |

Apri **World → Automatic Materials**, premi **Ctrl+N** e crea **Frozen** con file `frozen`. Scegli la neve in **Base (required)** e l'ardesia in **Rock**. Usa ancora **28°** e **41°** per isolare l'effetto delle superfici. Premi **Save** e **Close**. Hai creato il profilo e il mondo continua a usare **Desert**.

## 7. Assegna Frozen solo a una zona

1. Apri una cella di **Frontiera** in 3D. Scegli **World → Regions** nel Kit o **View → Regions…** nella vista 3D. Passa alla scheda **Auto Material** e lascia **World Default** su **Desert**. Durante il lavoro in Landscape puoi raggiungere Regions anche tenendo premuto **V** e scegliendo **Biomes**.
2. Premi **New Region**, chiamala **Passo di ghiaccio** e scegli **Frozen** in **Auto Material**. Imposta **Priority** a 1 e **Transition (m)** a 15. In **Color** scegli un azzurro riconoscibile e attiva **Show in 3D**. Il colore identifica la regione nella mappa e sul terreno, anche se due regioni usano lo stesso profilo. Resta fuori dal gioco.
3. Premi **Draw Boundary**. Fai quattro o cinque clic distinti intorno a metà collina, attraversando una linea della griglia. Ogni clic aggiunge un vertice. Il disegno a mano libera è riservato al pennello 3D.
4. Dopo almeno tre vertici, chiudi con **Invio**, **Finish**, un doppio clic o un clic destro. Il Kit unisce automaticamente l'ultimo punto al primo. Il tratteggio mostra il limite esterno della fascia di transizione.
5. Spegni solo **Colors** e lascia attivo **Show in 3D**. Dovresti vedere neve e ardesia dentro la zona, sabbia e arenaria fuori. Il profilo Frozen è pieno fino al bordo, poi sfuma nei 15 m esterni. Se hai assegnato **Desert** a entrambi i lati, vedrai solo la tinta di controllo quando riattivi **Colors**.
6. Con la stessa inquadratura prova **Hard 0** (taglio netto), **Soft 10**, **Wide 30** e **Broad 100**. Il numero indica i metri della fascia esterna. Ogni scelta aggiorna subito il terreno. Per l'esercizio torna a 15 e premi **Save Regions**. Spegnendo **Show in 3D** ritrovi la versione salvata. La bozza resta nella finestra finché non la salvi o la scarti.

Sulla mappa usa la rotella per lo zoom, trascina col centrale per spostarti e premi **Fit Map** per rivedere il mondo. Durante il disegno **Backspace** rimuove l'ultimo punto ed **Esc** abbandona la bozza. Per spostare un vertice esistente, seleziona la regione, premi **Draw Boundary**, trascina il vertice e premi **Finish**.

**Transition (m)** controlla la fascia tra due biomi. **Transition Breakup** nell'editor del profilo agisce sui passaggi fra superfici dello stesso bioma, per esempio sabbia e roccia.

### Rifinisci il confine sul terreno

1. In **Regions** seleziona **Passo di ghiaccio** e attiva **Paint in 3D**. Nella vista 3D parti dal bordo e trascina col **sinistro** verso il deserto per estendere la zona ghiacciata. Con **Shift + sinistro** erodi il bordo. **Ctrl+Z** annulla il tratto e **Ctrl+Y** lo ripristina.
2. Ogni regione ammette un solo contorno chiuso. Il pennello esclude tratti staccati, fori interni e tagli che dividerebbero la regione. Per un'isola di neve separata crea una seconda regione con lo stesso profilo **Frozen**.
3. Regola il raggio con **[** e **]**. Con **Ctrl+[** e **Ctrl+]** modifichi la transizione dell'intera regione. **Esc** annulla il tratto in corso. Il destro resta disponibile per navigare. Per verificare l'effetto sul terreno spegni **Colors**.
4. Disattiva **Paint in 3D** e premi **Save Regions**. Il pennello regionale sposta il confine fra i profili. La sua cronologia è separata da quella del terreno e degli oggetti. Nel capitolo 9 userai il pennello del terreno per dipingere un sentiero sopra entrambi.

**Controllo dei conflitti**. Con due aree sovrapposte vince la priorità maggiore. A parità di priorità prevale l'ultima area della lista Auto Material. Se fuori dalle aree vedi una superficie diversa da Desert, verifica **Partition profile** nella scheda **Materials**. Per l'esercizio usa **Inherit world default** e **Apply**. Un profilo esplicito della partizione prevale sul valore generale. La scheda **Climate / Weather** gestisce il meteo separatamente. Una costa ghiacciata può avere cielo sereno.

## 8. Prepara la ghiaia e il ghiaccio per dipingere

1. Crea **Desert Gravel** da **Desert Gravel A**, file `desert_gravel`, se non l'hai già fatto. Crea **Frozen Glacier Ice** da **Glacier Ice A**, file `frozen_glacier_ice`. Salva e chiudi ciascun editor.
2. In **3D Render Window** apri **View → Terrain Materials and Edit Layers → Materials**. Cerca **Desert Gravel** nel selettore accanto ad **Add**. Se il nuovo materiale non compare, salva il terreno, ricarica la vista e riapri la finestra.
3. Premi **Add**. Ripeti per **Frozen Glacier Ice**. Controlla che l'elenco includa le due superfici. Finché non pitturi, la copertura di un materiale appena aggiunto è zero.
4. Seleziona la ghiaia e lascia **Blend Method** su **No Weight Blending** per la prima prova. Premi **Save Terrain**. **Replace** riassegna una superficie conservando le sue pennellate. **Remove** elimina anche la copertura corrispondente.

## 9. Crea un Edit Layer per il sentiero

1. Apri **Edit Layers**. Se compare **Enable Edit Layers**, premilo. Il terreno esistente resta nel primo strato. Se la tabella è già presente, passa al punto successivo.
2. Seleziona **Add Layer**. In **Active Layer → Name** digita **Sentiero** e premi Invio. Lascialo **Visible**, senza **Locked**, con **Paint Alpha** e **Height Alpha** a 1.
3. Nella vista premi **H** se necessario. Tocca **Tab** per passare a **Paint**. Seleziona lo strumento **Paint** e come materiale **Desert Gravel** dalla lista Texture o dall'anello interno di **V**. Controlla il nome del layer attivo e quello della superficie accanto al cursore.
4. Prova **Edit Radius** 1,5 m, **Strength** 0,25, **Strength gamma** 1, **Max Opacity** 100% e **Falloff** 50%. Lascia disattivata la modalità a peso obiettivo. Trascina il sinistro dal deserto verso la neve attraversando la linea di una cella. Rilascia e fai una seconda passata solo su metà strada.
5. Confronta le due metà. A gamma 1 la forza limita il contributo al centro di ogni passata. Ripassare senza rilasciare mantiene il contributo più forte del tratto. Rilasciare e premere di nuovo permette di accumularne un altro. **Shift** durante il tratto cancella. Con **base** puoi ripristinare il fondo automatico.
6. Disattiva **Visible** su Sentiero e poi riattivalo. Il sentiero deve sparire e tornare. Porta **Paint Alpha** a 0,4 e poi a 1. Le regole Desert e Frozen continuano a lavorare sotto il tuo intervento. Premi **Save Terrain**.

### Un secondo strato per lo sculpt

Aggiungi lo strato **Argine**. Con **Raise** rialza un lato del sentiero. Porta **Height Alpha** a 0, poi a 0,5 e infine a 1. Osserva il cambiamento della forma e l'eventuale comparsa della roccia. **Combined Layers Operation** attivo fa campionare al pennello il layer corrente e quelli sottostanti. Disattivandolo, il pennello legge il solo layer corrente. In entrambi i casi scrive sul layer attivo. Questo è importante per Smooth e Flatten.

Usa **Locked** per proteggere uno strato finito. **Up** e **Down** cambiano l'ordine di composizione. **Collapse All** unisce strati compatibili e riduce la possibilità di intervenire separatamente. Lascialo da parte durante queste prove.

## 10. Capisci i pesi con una prova reversibile

Un peso indica quanto una superficie contribuisce in un punto. Per distinguerlo dall'intensità dello strato, usa un nuovo Edit Layer chiamato **Prove**. Mantieni fermi pennello e inquadratura. Prima fai una macchia di ghiaia, poi sovrapponi il ghiaccio solo alla metà destra. Nascondi e mostra **Prove** per confrontare. Verifica una modalità alla volta e annulla le prove prima di cambiare impostazione. I cambi di modalità dei materiali valgono per la partizione.

| Comando | Quando usarlo | Cosa osservare |
| --- | --- | --- |
| No Weight Blending | Vuoi conservare pesi indipendenti | Il ghiaccio può coprire la ghiaia. Quando togli il contributo aggiunto puoi ritrovare il fondo |
| Weight Blending (Legacy) | Vuoi distribuire il peso fra bersagli dello stesso insieme normalizzato | Aumentando un materiale puoi ridurre la quota degli altri |
| Advanced Weight Blending | Vuoi controllare quali bersagli competono | Dai a due bersagli lo stesso **Blend Group**, per esempio **Pista**, e premi Invio. Confronta con due gruppi diversi |
| Subtractive Blend | Vuoi ritagliare un materiale già dipinto sotto di te | Sul layer superiore scegli **Paint Target → Desert Gravel**. Abilita la sottrazione e dipingi ancora ghiaia sopra il sentiero. Disattiva Visible sul layer superiore per far tornare la parte sottratta |
| Layer Hardness | Stai usando **Erosion** con la resistenza dei materiali attiva | Una zona a copertura piena con durezza 1 resiste all'erosione termica. A 0 il materiale può muoversi liberamente. Per regolare i bordi del pennello usa Falloff |

**Paint Target** nell'Edit Layer seleziona il materiale a cui applicare la sottrazione. Controlla a parte quale materiale è attivo sul pennello. Per correggere una passata appena fatta usa **Ctrl+Z**. Per conservare una variante reversibile, tienila su uno strato separato.

## 11. Rifinisci l'ambiente

| Strumento | Prova sul canyon |
| --- | --- |
| Raise e Lower | Alza una sponda o approfondisci il solco |
| Smooth | Addolcisci l'accesso al sentiero. Controlla sul cursore se stai modificando forma o pittura |
| Flatten | Parti dalla quota che vuoi mantenere e crea una piazzola |
| Ramp | Trascina fra due quote, poi rilascia per applicare il raccordo |
| Ridge | Disegna il percorso di un crinale e rilascia |
| Erosion e Hydro Erosion | Confronta una zona ripida prima e dopo l'erosione, su uno strato separato |
| Noise | Spezza una superficie troppo regolare con forza bassa |
| Visibility | Apri un piccolo foro di prova e ripristinalo con Shift. Controlla il terreno dopo la riapertura |
| Edit Mask | Limita temporaneamente sculpt e paint. Per i biomi usa **Regions**. **Protect painted area** inverte la protezione. **Clear Selection** libera la zona |

### Aggiungi un oggetto di scena

Premi **H** per uscire dalla modifica del terreno. Apri **View → Props**. Cerca un modello pubblicato nel campo **Base Object**, premi **Place** e fai clic sul terreno. Seleziona l'istanza sbloccata nella vista e usa **2**, **3** o **4** per cambiare manipolatore. Trascina un asse o un anello, rilascia per confermare e premi Esc per annullare una manipolazione in corso. Per dipingere sotto un oggetto puoi nasconderlo temporaneamente e riattivare H. Visibilità e blocco sono impostazioni della sessione. **Save Objects** pubblica i posizionamenti.

## 12. Salva e controlla la riapertura

1. Per le regole del profilo condiviso usa **Save** in **Automatic Materials**. La vista 3D si aggiorna automaticamente.
2. Per le assegnazioni, i colori e i confini usa **Save Regions**, anche dopo **Paint in 3D**. **Finish** chiude solo il contorno. Il salvataggio aggiorna la vista 3D aperta sullo stesso mondo.
3. Dopo modifiche alla geometria, alla palette o agli Edit Layers premi **Save Terrain**. Attendi che il bake si concluda prima di chiudere. Salva a parte gli oggetti con **Save Objects**.
4. Chiudi la vista, riapri Frontiera da **World → Worldspaces** o **Cell View** e visita una cella adiacente. Controlla terrazza, pareti del canyon, confine ghiacciato, continuità del sentiero e strati.
5. Se il progetto usa Frontiera come scena principale, avvia il gioco normalmente. Altrimenti in Godot apri `res://scenes/levels/frontiera.tscn` e avvia la scena corrente. Attraversa il bordo a piedi. Controlla sia il colore del terreno sia la quota alla quale cammina il personaggio. Se Godot ha modifiche locali aperte, salvale prima di ricaricare la scena dal disco.

### Se il risultato non torna

| Sintomo | Primo controllo |
| --- | --- |
| Tutte le regole sono grigie in Terrain Materials and Edit Layers → Automatic Materials | Torna a **Back to Palette** e leggi **Active**. Se indica **Desert**, apri **World → Automatic Materials** nella finestra principale e fai doppio clic su **Desert**. Il pannello locale è in sola lettura quando la partizione usa un profilo condiviso direttamente o tramite World Default. **Preview on World** mostra la bozza. **Save** modifica tutte le assegnazioni di quel profilo. |
| Desert assente in Default profile | Conferma il salvataggio in World → Automatic Materials e riapri New Worldspace |
| Nessuna roccia | Controlla Rock, la pendenza, la quota e la presenza di pittura manuale coprente |
| Neve dappertutto | Controlla World Default, Partition profile e la priorità dei poligoni |
| Il pennello non lascia segni | Verifica modalità, bersaglio, layer attivo, peso, Visible, Locked e selezione temporanea |
| Una pennellata cambia la forma invece del colore | Controlla Sculpt o Paint accanto al cursore e usa Tab |
| La mappa dei rilievi è uniforme | Un mondo piatto appare uniforme. Salva il terreno e usa Reload per aggiornare i dati |
| Il cambiamento è sparito alla riapertura | Controlla quale finestra possiede la modifica e quale pulsante Save hai usato |
