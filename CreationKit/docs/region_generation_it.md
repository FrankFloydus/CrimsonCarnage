# Desert e Frozen · Dal PNG al terreno giocabile

Costruirai un valico in un mondo di quattro celle. A ovest ci saranno dune, argilla screpolata e pareti di arenaria. A est lo stesso rilievo si coprirà di neve, ghiaccio, ardesia e scisto. Un sentiero di ghiaia attraverserà il confine. Alla fine sposterai la linea della neve e controllerai che il sentiero resti al suo posto.

**Se hai già salvato Sabbia**, tienila. Al capitolo 2 le assegnerai la vera texture delle dune. Se parti da zero, lo stesso capitolo spiega come crearla dal PNG. Desert e Frozen saranno due regioni che creerai durante la prova.

**Se hai già il mondo e vuoi provare le regole**, apri una sua cella in **Cell View** e affianca **3D Render Window** e **Regions**. Dal [capitolo 7](#7-prova-desert-in-3d) puoi regolare la pendenza guardando la parete. Prova le modifiche in anteprima. Quando ti convincono, **Save Regions** salva tutte le regioni del mondo e genera le texture e gli eventuali oggetti in un unico passaggio. Usa **Ctrl+S** in **Regions** o nella vista 3D con il pennello delle regioni attivo. Se hai appena scolpito, usa prima **Save Terrain** nella vista 3D e aspetta il bake.

**Per provare direttamente gli oggetti regionali**, vai a [Palme sulla sabbia ed erba vicino ai tronchi](#oggetti-regionali). Ti basta una regione disegnata. L'esempio completo usa le superfici dei capitoli 7 e 8.

## 1. Trova le otto texture originali

1. Apri **Dread Creation Kit**. Se appare **New Worldspace**, spostala di lato o premi **Close**. Prima prepariamo i materiali.
2. Nella finestra principale scegli **View → Refresh**. È importante se il Kit era aperto quando sono state ripristinate le immagini.
3. Apri **View → Object Window** (**F2**) e nell'albero a sinistra espandi **Miscellaneous → Texture**.
4. Disattiva **Show Edited Forms Only**. Fai clic nel filtro sopra la tabella, cancella il testo precedente e scrivi `landscape/tutorial/`.
5. Verifica che ci siano **otto righe**. Il filtro cerca anche nel percorso. Nel progetto esiste un'altra immagine chiamata **Powder Snow A**, quindi per la neve controlla la cartella.

Tutti i PNG sono già in `res://textures/landscape/tutorial/`. Sono immagini di albedo da 1.254 × 1.254 pixel. Confronta le miniature con i file proposti dal Kit.

### Desert

| Dune Sand A | Salt Clay A | Desert Gravel A | Red Sandstone A |
| --- | --- | --- | --- |
| ![Sabbia delle dune](../../textures/landscape/tutorial/dune_sand_A.png) | ![Argilla salina screpolata](../../textures/landscape/tutorial/salt_clay_A.png) | ![Ghiaia desertica](../../textures/landscape/tutorial/desert_gravel_A.png) | ![Arenaria rossa](../../textures/landscape/tutorial/red_sandstone_A.png) |
| Fondo sabbioso | Conche piatte | Pendii dolci e sentiero | Pareti ripide |

### Frozen

| Powder Snow A | Glacier Ice A | Slate Cliff A | Frost Shale A |
| --- | --- | --- | --- |
| ![Neve farinosa](../../textures/landscape/tutorial/powder_snow_A.png) | ![Ghiaccio di ghiacciaio](../../textures/landscape/tutorial/glacier_ice_A.png) | ![Parete di ardesia](../../textures/landscape/tutorial/slate_cliff_A.png) | ![Scisto gelato](../../textures/landscape/tutorial/frost_shale_A.png) |
| Fondo innevato | Lastre in piano | Pareti ripide | Chiazze sulla roccia |

**Prima distinzione utile.** In **Texture** trovi il PNG. In **Texture Set** salverai la superficie che usa quel PNG, con una scala e una risposta alla luce. In **Regions** deciderai dove stenderla. Se cerchi un PNG direttamente nella tendina dei materiali del mondo, il passaggio mancante è la creazione del Texture Set.

## 2. Collega la sabbia e controllala in anteprima

Scegli una sola delle due procedure. Entrambe arrivano allo stesso file `res://materials/sabbia.tres`.

### Se hai già il Texture Set Sabbia

1. Svuota il filtro, passa a **Miscellaneous → Texture Set**, cerca `sabbia` e fai doppio clic su **Sabbia**. Il campo **File name** di un materiale già salvato rimane bloccato.
2. Apri **Texture Maps**. Sulla riga **Albedo** premi **Choose…**.
3. In **Search textures** scrivi `tutorial/dune_sand_A.png`. Seleziona la riga `res://textures/landscape/tutorial/dune_sand_A.png` e premi **OK**.
4. Apri **Surface Properties**. Premi il campione **Base color** e imposta bianco puro, RGB 255, 255, 255 e alfa 255. Conferma con **OK**. **Questo passaggio rimuove la vecchia tinta ocra** che altrimenti si moltiplicherebbe per il colore del PNG.
5. Procedi con la verifica qui sotto. Non creare una seconda Sabbia.

### Se parti senza Sabbia

1. In **Miscellaneous → Texture**, con il filtro `landscape/tutorial/`, fai clic destro su **Dune Sand A** e scegli **Create Texture Set...**.
2. In **Name** scrivi `Sabbia`. In **File name** verifica `sabbia`, senza cartelle e senza estensione.
3. Espandi **Texture Maps**. **Albedo** deve già contenere `dune_sand_A.png`. Mantieni **Base color** bianco per vedere i colori originali della texture.

### Verifica l'immagine, la scala e la luce

1. Fai clic sulla miniatura di **Albedo** e guarda la scheda **Texture**. Dovresti riconoscere il disegno delle dune della prima miniatura.
2. Passa a **3D Preview**. Scegli **Plane** e il canale **Albedo**. In **Surface Properties → UV scale** imposta temporaneamente X, Y e Z a **1**. Poi prova **2** su tutti e tre gli assi. Aumentando la scala, l'immagine si ripete più volte e i dettagli diventano più piccoli. Guarda le giunte fra una ripetizione e la successiva.
3. Scegli **Sphere** e **Lit**. Prova **Roughness** a 0,20 e poi a 0,92 senza cambiare la luce. Il riflesso si allarga quando aumenti la rugosità. Per la sabbia conserva **0,92**.
4. Per il terreno imposta **UV scale** a **0,25 su X, Y e Z**, **Metallic** a **0**. Lascia **Dynamic weather** attivo. Per confrontare i materiali tieni **Preview Weather** su **Clear**.
5. Premi **Save**. Aspetta il messaggio `Saved res://materials/sabbia.tres` e poi **Close**. Il pulsante Save mantiene aperto l'editor per permetterti di continuare a lavorare.
6. In **Miscellaneous → Texture Set** riapri **Sabbia**. Controlla che Albedo punti ancora al PNG e che la scala sia 0,25. Chiudi.

**Perché gli altri slot restano vuoti?** Le otto immagini hanno il suffisso `_A`. Contengono il colore del terreno. Per questa prova lascia vuoti **Normal**, **Roughness map**, **Metallic map** e **Ambient occlusion**. Usa i valori numerici di rugosità e metallicità. La stessa foto in Normal produrrebbe un'illuminazione errata. Il rilievo della montagna verrà dallo sculpt.

## 3. Prepara gli altri sette Texture Set

Parti dalla roccia per imparare il percorso che ripeterai sulle altre sei immagini.

1. Torna in **Miscellaneous → Texture**, riapplica `landscape/tutorial/` e fai clic destro su **Red Sandstone A → Create Texture Set...**.
2. Imposta **Name** su `Arenaria` e verifica **File name** `arenaria`. Controlla che in **Albedo** ci sia `red_sandstone_A.png`.
3. In **Surface Properties** imposta **Roughness** a **0,85** e **UV scale** a **0,20** sui tre assi. Lascia metallicità zero e tinta neutra.
4. In **3D Preview** confronta **Plane** e **Sphere**. Salva e chiudi.
5. Ripeti per ogni riga mancante. Se un Texture Set esiste già, aprilo e correggi **Albedo** come hai fatto per Sabbia. Controlla **Used By** prima di modificare un materiale condiviso. Ogni suo utilizzo riceverà la modifica.

| PNG in Texture | Name | File name | Roughness | UV scale X, Y, Z |
| --- | --- | --- | ---: | ---: |
| `dune_sand_A.png` | Sabbia | `sabbia` | 0,92 | 0,25 |
| `red_sandstone_A.png` | Arenaria | `arenaria` | 0,85 | 0,20 |
| `salt_clay_A.png` | Argilla Salina | `argilla_salina` | 0,94 | 0,40 |
| `desert_gravel_A.png` | Ghiaia | `ghiaia` | 0,88 | 0,50 |
| `powder_snow_A.png` | Neve | `neve` | 0,90 | 0,30 |
| `glacier_ice_A.png` | Ghiaccio | `ghiaccio` | 0,24 | 0,25 |
| `slate_cliff_A.png` | Ardesia | `ardesia` | 0,78 | 0,20 |
| `frost_shale_A.png` | Scisto Gelato | `scisto_gelato` | 0,82 | 0,35 |

I valori sono punti di partenza artistici. Inserisci lo stesso valore in tutte e tre le caselle della scala. Se il controllo mostra il punto decimale, per esempio, scrivi `0.25`. Il nome file determina il nome che ritroverai nelle liste. Controllalo prima del primo salvataggio.

**Controllo prima di continuare.** Svuota il filtro `landscape/tutorial/` quando passi da **Texture** a **Texture Set**. I materiali sono salvati in `res://materials/`. Cerca prima `Argilla Salina` e poi `Scisto Gelato`. Se li trovi con le rispettive miniature, hai completato il passaggio dai PNG ai materiali.

## 4. Crea il mondo Passo Nord

1. Riapri **File → New Worldspace** o torna alla finestra rimasta aperta.
2. In **Name** scrivi `Passo Nord` e verifica **Worldspace ID** `passo_nord`. Se esiste già una prova con questo ID, scegli un altro ID libero e usalo anche nel percorso finale.
3. Seleziona **Grid → 2 × 2 cells**, **Cell size → 125 m**. Lascia la griglia centrata e le opzioni di **Origin and streaming** ai valori iniziali.
4. In **Terrain Quality** scegli **High**. Il riepilogo deve indicare un mondo di **250 × 250 m**, pari a **0,0625 km²**, con quattro celle. I 510 intervalli di sculpt danno circa 24,5 cm fra i campioni. I 1.024 intervalli di paint danno circa 12,2 cm.
5. In **Landscape Materials → Base Texture Set** scegli **Sabbia**. In **Paint** spunta solo **Ghiaia** e **Ghiaccio**. Controlla che il contatore sia **2/3**.
6. Premi **Create Worldspace** e attendi la fine del bake. In **Cell View** fai doppio clic su una cella per aprire la **3D Render Window**.

**Perché solo due spunte con otto texture?** Le spunte preparano i materiali da dipingere a mano. Le regole di una regione possono scegliere fra tutti i Texture Set salvati. Arenaria, Neve e gli altri saranno disponibili al momento giusto.

Ora il terreno deve essere interamente coperto dalle dune. Avvicinati al suolo. Se sembrano dune enormi aumenta la scala UV di Sabbia, per esempio da 0,25 a 0,40. Se sono troppo fitte prova 0,15. Risoluzione dello sculpt, risoluzione del pennello e dimensione del disegno della texture sono tre regolazioni distinte.

## 5. Scolpisci un rilievo che metta alla prova le regole

Ti servono una pianura, un pendio dolce e una parete abbastanza ripida da ricevere la roccia. Preparali su entrambi i lati del mondo, così potrai confrontare Desert e Frozen sulla stessa forma.

1. In **3D Render Window** premi **B** per vedere i bordi gialli delle celle e le coordinate **X, Z** di **Cell View**. Se da vicino non vedi il centro della cella, punta il terreno e leggi le coordinate in basso a destra. Individua l'incrocio centrale. Con **View → Brush Overlay → Full** vedrai strumento, raggio e intensità.
2. Premi **H** per aprire **Landscape Edit Settings**. Scegli **Sculpt → Raise**. Prova **Edit Radius** 22 m, **Edit Falloff** 65% e **Strength** 0,30.
3. Trascina il sinistro da sinistra a destra, attraversando la linea centrale. Ripassa lungo la stessa dorsale per alzarla. Lascia una fascia pianeggiante davanti e dietro, utile per l'argilla, il ghiaccio e il sentiero.
4. Riduci il raggio a 8 m. Alza ancora la cima lungo buona parte della cresta. Ruota la vista tenendo il destro per controllare il profilo di lato. Vuoi almeno un fianco con un salto netto.
5. Con **Smooth**, raggio 14 m e Strength 0,15, smussa soltanto un fianco. Lascia l'altro ripido. Se esageri usa **Ctrl+Z**. **Ctrl+Y** ripristina il tratto.
6. Premi **Save Terrain** oppure **Ctrl+S** nella vista 3D. Aspetta il completamento del bake e lascia la finestra aperta. L'anteprima delle regioni e la generazione definitiva calcolano quote e pendenze dal terreno salvato.

I valori del pennello guidano il gesto. La durata e il numero delle passate cambiano il risultato. Il controllo decisivo arriverà quando applicherai l'arenaria.

## 6. Disegna la regione Desert

1. Dalla vista 3D scegli **View → Regions…** oppure dal menu principale **World → Regions**. In **World** verifica **Passo Nord**. Affianca le finestre. Se il pulsante **3D** sopra la mappa è disabilitato, fai doppio clic su una cella dello stesso mondo in **Cell View**.
2. Premi **Fit Map** o **Home** sulla mappa. Ingrandisci con la rotella e trascina col centrale per spostarti. Trascina il divisore verticale per dare più spazio ai parametri o alla mappa.
3. Premi **New Region**. Nella scheda **General** scrivi `Desert` in **Region Name**. Lascia **Enable this region** attivo. Scegli un arancione in **Map Color**, imposta **Priority** a **0** e premi **Hard 0**.
4. Nella barra a icone in alto scegli **Draw Boundary**. Se hai dubbi su un'icona, fermaci sopra il puntatore. Fai quattro clic in senso orario agli angoli del mondo, includendo la futura zona di neve. Vicino al perimetro del mondo il punto si aggancia al bordo. Tieni premuto **Alt** per disattivare l’aggancio entro i limiti del terreno. Anche **Paint Map** e **Paint in 3D** ritagliano la pennellata sul bordo del mondo.
5. Premi **Invio** o **Finish** per chiudere il poligono. Funzionano anche il doppio clic e il clic destro. Mentre disegni, **Backspace** annulla l'ultima modifica ai vertici e **Clear** ti fa ripartire da zero. Ogni contorno richiede da 3 a 512 vertici e deve chiudersi senza incroci. Lascia almeno 1 cm fra vertici consecutivi.
6. Sull'area già disegnata la stessa icona ora si chiama **Edit Boundary**. Trascina un vertice verso l'interno. Fai clic su un lato per aggiungere un vertice e premi **Canc** per rimuovere quello selezionato. Durante il disegno **Ctrl+Z** e **Ctrl+Y** annullano e ripristinano le modifiche ai vertici. Per questa prova premi **Esc** e poi **Discard** nella finestra **Unsaved Boundary**. Verifica che Desert copra di nuovo il mondo intero. Quando vuoi mantenere la correzione, premi **Finish**. Per ritagliare un’area esistente apri la freccia di **Edit Boundary** e scegli **Fit Area to Terrain**. Controlla gli angoli fissi che potrebbero essere stati rimossi. **Ctrl+Z** annulla il ritaglio.

**Finish applica il contorno alla bozza.** Il badge **Unsaved changes** e l'asterisco nel titolo di **Regions** indicano che hai modifiche da salvare. Puoi passare da Desert a Frozen e continuare a lavorare sulla stessa mappa. Se avvii un'operazione che scarterebbe le modifiche, come ricaricare la mappa, cambiare mondo o chiudere la finestra, il Kit ti avvisa. Scegli **Cancel** per tornare alla bozza e salvarla, oppure **Discard** per abbandonarla.

Desert copre anche la futura zona Frozen per avere sabbia e roccia sotto la sfumatura della neve. **Map Color** serve a riconoscere una regione sulla mappa e nell'overlay. Per giudicare i materiali lascia spento il pulsante **3D** della barra regionale. L'anteprima delle texture funziona comunque.

## 7. Prova Desert in 3D

### Prima prova · fai apparire la roccia

1. Inquadra insieme la parete e un tratto di pianura. Seleziona **Desert → Landscape Textures**, attiva **Enable Landscape Textures** e imposta **Seed** a **31**.
2. Premi **Add Parent**. In **Parent Rule → Texture Set** cerca e scegli **Sabbia**. Puoi anche trascinare un Texture Set salvato dall'**Object Window** sul campo o sul percorso sotto di esso. Lascia **Density** a 100%. In **Slope and Height** trovi le colonne **Minimum** e **Maximum**. Lascia **Slope** da 0° a 90° e **Height** ai valori iniziali.
3. Premi ancora **Add Parent** e scegli **Arenaria**, con **Density** a 100%. A 0°–90° l'arenaria dovrebbe coprire anche la pianura. Aspetta che la bozza si aggiorni nella vista 3D.
4. Senza muovere la camera, trascina **Slope → Minimum** da 0° a 10°, poi a 20° e infine a **25°**. Osserva la sabbia che ricompare dal basso. Lascia **Maximum** a 90°. Se sparisce tutta la roccia, riduci il minimo finché la parete torna visibile.

**Continua a provare senza salvare.** Il Kit aggiorna la bozza in sottofondo sulle partizioni interessate, iniziando da quelle più vicine alla camera. Una nuova riga vuota richiede prima la scelta del materiale. Per includere anche le ultime pennellate di sculpt devi prima salvare le quote con **Save Terrain**.

### Controlla l'immagine o modifica il materiale

- **Per controllare il PNG**, fai un clic sulla miniatura accanto ad **Arenaria**. Nella finestra **Albedo** usa la rotella per ingrandire e trascina l'immagine per spostarti. Prova **100%** per osservare la grana e **Repeat** per controllare le giunte. **Fit Image** o un doppio clic sull'immagine la riportano a misura di finestra. Se un materiale è privo di mappa Albedo vedrai un quadrato con il suo **Base color**.
- **Per modificare il materiale condiviso**, fai doppio clic sul **nome** Arenaria, premi **Open** o usa il tasto destro → **Open Texture Set**. Nell'editor controlla **Albedo**. **Save** qui aggiorna tutti gli usi di Arenaria. Per questa prova basta chiudere.
- **Per confrontare due rocce**, fai clic destro su Arenaria → **Replace Texture Set…**. Cerca `ardesia` per nome o percorso, scegli con **↑ / ↓** e conferma con **Invio** o un clic. La parete cambia materiale mantenendo pendenze, densità e gerarchia. Ripeti con `arenaria` per tornare alla ricetta iniziale. Il doppio clic su una riga vuota o con **Missing** apre direttamente il selettore.

### Seconda prova · aggiungi le chiazze sul fondo

1. Clicca la riga **Sabbia** e premi **Add Child**. In **Child Rule** scegli **Argilla Salina**. Imposta **Density** 22%, **Clustering** 55% e **Slope** da 0° a 6°.
2. Seleziona di nuovo **Sabbia** e premi **Add Child**. Scegli **Ghiaia**. Imposta **Density** 35%, **Clustering** 30% e **Slope** da 6° a 25°.
3. Verifica l'indentazione. Argilla Salina e Ghiaia devono essere entrambe sotto Sabbia. Arenaria deve essere allineata a Sabbia.
4. Cerca l'argilla screpolata sul piano e la ghiaia sul fianco che hai smussato. Puoi richiudere **Slope and Height** con la freccia accanto al titolo. I limiti rimangono attivi.

| Ordine di Desert | Tipo | Density | Pendenza | Clustering |
| --- | --- | ---: | --- | ---: |
| Sabbia | Parent | 100% | 0°–90° | 0% |
| ↳ Argilla Salina | Child di Sabbia | 22% | 0°–6° | 55% |
| ↳ Ghiaia | Child di Sabbia | 35% | 6°–25° | 30% |
| Arenaria | Parent | 100% | 25°–90° | 0% |

### Terza prova · capisci perché una texture compare in quel punto

- **Parent**. I Parent più in basso nell'ordine di generazione vengono valutati per primi. Arenaria prende le pendenze da 25° in su. Il primo Parent, Sabbia, copre quello che rimane dove è ammesso, purché la sua Density sia maggiore di zero. Per spegnere il primo Parent imposta Density a zero.
- **Child**. Può sostituire solo la copertura effettiva del proprio Parent. Ghiaia, figlia di Sabbia, non finirà sulle zone già coperte interamente da Arenaria. Un altro **Add Child** con un figlio selezionato inserisce un fratello.
- **Density**. Porta Argilla Salina da 22% a 100%. Sul piano idoneo dovresti vedere quasi esclusivamente le crepe. Riporta il valore a 22%. La percentuale si riferisce alla superficie idonea e la distribuzione locale può variare.
- **Clustering**. Lascia Density a 22%. Confronta 10% e 80% in 3D. Con il valore alto dovresti vedere gruppi più estesi. Torna a 55%.
- **Seed**. Cambia 31 in 32 per spostare le chiazze. Rimetti 31 per ritrovare la distribuzione precedente a parità di ordine, regole e terreno.
- **Ordine**. **Up / Down** o clic destro → **Move Up / Move Down** cambiano la precedenza fra regole dello stesso livello. Un Parent porta con sé i figli, anche se lo rimuovi con **Remove Rule**. Clicca sull'intestazione per ordinare solo la vista, di nuovo per invertirla e una terza volta per tornare all'ordine di generazione. Trascina il separatore fra le colonne per ridimensionarle.

### Pubblica Desert

Premi **Save Regions** oppure **Ctrl+S nella finestra Regions**. Il Kit convalida tutte le regioni del mondo, calcola le superfici sulle ultime quote salvate e pubblica regole e maschere insieme. La vista 3D riceve il risultato senza riaprire la cella. Controlla che l'avviso **Unsaved changes** sia scomparso. In `Generated … texture masks across … partitions.` leggi quante maschere hanno copertura effettiva. Puoi verificarle in **Cell View** selezionando una cella e cercando **Generated** nella colonna **Use** dei materiali.

La bozza ordinaria usa fino a **512 intervalli per asse e per partizione**. La generazione definitiva arriva a **4.096**. Una regola per oggetti con il filtro **On surface** usa già la griglia definitiva nella partizione interessata. Controlla in particolare i bordi stretti e le chiazze piccole dopo il salvataggio. Se decidi di scartare tutta la bozza regionale, premi **Reload** e conferma **Discard**. Un Texture Set già salvato nel proprio editor resta modificato.

## 8. Crea Frozen sopra la metà orientale

1. In **World → Regions** premi **New Region**. In **General** chiamala `Frozen`, lascia attivo **Enable this region**, scegli un azzurro e imposta **Priority** a **10**. Per la prima prova usa **Hard 0**.
2. Premi **Draw Boundary**. Disegna un rettangolo nella parte destra della mappa. Lascia il lato sinistro del rettangolo poco a destra della linea centrale delle celle. Fai in modo che il poligono comprenda una parte della cresta, della parete e della pianura. Premi **Invio**.
3. In **Landscape Textures** attiva **Enable Landscape Textures**, imposta **Seed** a **72** e crea l'albero seguente. Mantieni i limiti di altezza iniziali.

| Azione | Texture Set | Density | Pendenza | Clustering |
| --- | --- | ---: | --- | ---: |
| **Add Parent** | Neve | 100% | 0°–90° | 0% |
| Seleziona Neve → **Add Child** | Ghiaccio | 30% | 0°–8° | 65% |
| **Add Parent** | Ardesia | 100% | 30°–90° | 0% |
| Seleziona Ardesia → **Add Child** | Scisto Gelato | 35% | 30°–90° | 40% |

4. Controlla in particolare **Scisto Gelato**. Deve comparire rientrato sotto **Ardesia**, così potrà sostituire porzioni della parete senza comparire nella neve.
5. In 3D spegni le tinte. Da sinistra verso destra devi passare da sabbia a neve e da arenaria ad ardesia. Il ghiaccio compare sulle parti più piane. Se la roccia scura manca, abbassa la pendenza minima sia di Ardesia sia di Scisto Gelato.
6. In **Frozen → General** prova **Soft 10** e **Wide 30** tenendo la camera ferma sul confine. Osserva quanto si allarga la sfumatura. Per il resto della prova scegli **Soft 10**.

### Sfumare il ghiaccio in base alla pendenza

Seleziona **Ghiaccio** e apri **Slope and Height**. Con **Slope Falloff** a 0° le chiazze si interrompono appena la pendenza supera gli 8°. Porta **Slope Falloff** a 4° e scegli **Centered** senza cambiare il seed. La sfumatura occupa in totale 4°, metà per lato. A 6°, 7°, 8°, 9° e 10° rimangono rispettivamente il 100%, 84,375%, 50%, 15,625% e 0% del ghiaccio previsto in quel punto. La quota restante torna alla neve.

Anche i parent hanno questi controlli. **Height Falloff** regola la larghezza in metri attorno alle soglie di quota. Al minimo la copertura cresce e al massimo scende. Quando due sfumature dello stesso intervallo si sovrappongono, vale il limite più vicino. I fattori di pendenza e quota si moltiplicano. Il minimo di 0°, il massimo di 90° e gli estremi iniziali di quota lasciano aperto il rispettivo lato. Lascia a zero entrambe le larghezze per conservare i tagli netti.

### Conservare il ghiaccio sul piano e sfumarlo sulla riva

Regola il materiale che prende copertura. Tra neve e ghiaccio è il figlio **Ghiaccio**. Tra neve e ardesia è il parent successivo **Ardesia**, che prende il posto della neve.

1. Seleziona **Ghiaccio** e prova **Edge Softness** a **0,75 m**. Il raggio, da 0 a 10 m, ammorbidisce il contorno delle chiazze anche a quota costante. A zero il filtro è spento. Controlla il risultato sulla superficie 3D.
2. Per tenere il ghiaccio sul piano a quota 0 e farlo sparire entro 20 cm, attiva **Additional Conditions → GetTerrainHeight**, scegli `<=` e imposta **0,20 m**, **Falloff 0,20 m** e **Falloff Mode → Inside**. In alternativa usa **Height → Maximum** e **Height Falloff** con gli stessi valori. Usa un solo limite di quota per evitare che i due fattori si moltiplichino.
3. Lascia invariati seed e densità. Confronta le modalità a parità di limite massimo (0,20 m) e larghezza (0,20 m).

| Modalità | Inizio della sfumatura | Ghiaccio assente per effetto della quota |
|---|---|---|
| **Inside** | 0 m | da 0,20 m |
| **Centered** | 0,10 m | da 0,30 m |
| **Outside** | 0,20 m | da 0,40 m |

La tabella descrive il solo fattore di quota. **Edge Softness** può estendere la sfumatura sul terreno vicino. **Inside** con larghezza positiva mantiene il limite anche con il filtro attivo. Con un massimo di 0 m e **Inside** il ghiaccio scompare già sul piano a 0 m.

Le condizioni numeriche con `<`, `<=`, `>`, `>=` e **Between** usano l'unità della funzione. **Between** sfuma ai due estremi. In un gruppo **All** i pesi si moltiplicano, in **Any** prevale il più alto. Le condizioni booleane e i confronti `==` e `!=` restano esatti.

### Come leggere il confine tra due regioni

- **Priority** stabilisce quale regione ha la precedenza nella sovrapposizione. Frozen a 10 copre Desert a 0. Per la prova porta Frozen a −1 e osserva il deserto ricoprire anche la zona orientale. Ripristina 10. A parità di valore, per le superfici prevale l'ultima regione nell'ordine salvato. Scegli priorità distinte quando vuoi un risultato preciso.
- **Transition (m)** indica di quanti metri la regione sfuma **fuori** dal suo contorno. Con **Soft 10**, sul piano innevato la copertura di Frozen è piena fino al bordo, scende a circa metà 5 m più in là e si annulla a 10 m. Sotto riemerge Desert. **Hard 0** dà uno stacco netto. Con **Wide 30** e **Broad 100** la sfumatura si estende per 30 e 100 m.
- **Radius** misura il raggio del pennello che sposta il contorno. **Transition** vale per tutte le aree della regione, anche se dipingi con raggi diversi. **Edit Falloff** in **Landscape Edit Settings** regola invece il bordo di una passata manuale sul terreno.

### Prova facoltativa sulle quote, senza indovinare una soglia

La pianura originale è a quota 0 m. In **Frozen → Landscape Textures** seleziona **Neve** e porta **Slope and Height → Height → Minimum** a **1 m**. In anteprima la neve e il suo Child Ghiaccio perdono copertura sul piano. Sulle parti più alte ancora idonee resta la neve. Ardesia ha limiti indipendenti. Ripristina il minimo iniziale di Neve.

Premi **Save Regions** per pubblicare Frozen. Per ritrovarla fra molte regioni usa **Ctrl+F**, scrivi `froz` e osserva il conteggio dei risultati. Un clic su un'area nella mappa rivela la sua regione anche se il filtro la nascondeva.

### Fai una chiazza di neve con Paint Map

1. In **Regions** seleziona Frozen. Nel selettore sopra la mappa controlla che sia attiva **Area 1**, poi premi **Paint Map**. Puoi anche campionare un'area con **Ctrl + clic destro** dentro la zona azzurra. Funziona anche lontano dal bordo.
2. Porta **Transition** a **Hard 0** per distinguere bene i bordi. Regola il raggio a pochi metri con **Shift + rotella**. Fai due clic sinistri sul deserto, distanti fra loro e dal confine. Vedrai due chiazze di neve staccate. Nel selettore deve essere ancora attiva **Area 1**. Le due chiazze e la zona principale di Frozen appartengono alla stessa area.
3. Allarga una chiazza trascinando il sinistro. Riduci il raggio, poi fai **Shift + clic sinistro** al centro, ben lontano dal bordo. Nel foro deve riapparire il deserto. Prova **Ctrl+Z** e **Ctrl+Y**. Anche se attraversi tutta la chiazza con **Shift + sinistro** e la dividi in due, entrambe le parti restano in **Area 1**.
4. Regola la transizione con **Ctrl + rotella** e osserva anche il confine principale. La regolazione vale per tutta Frozen. Riporta la transizione a **Soft 10**. A tratto concluso premi **Esc** per uscire da **Paint Map**.
5. Con il pennello spento, fai clic sulla seconda chiazza e scegli **Edit Boundary**. Puoi anche aprire la freccia accanto a **Edit Boundary** e scegliere il contorno da correggere. La freccia compare quando l'area contiene più contorni. Sposta un vertice e premi **Finish**. Verifica che il confine principale sia rimasto dov'era.
6. Se vuoi tenere la modifica, premi **Save Regions**. Per tornare alla mappa appena salvata, scegli **Reload** e conferma **Discard**.

### Quando usare Add Area

Vuoi poter cancellare in un colpo solo tutti i nevai di una seconda montagna, senza toccare la prima? Scegli **Add Area**. Questo è il comando che aggiunge una voce al selettore. Su **Area 2** usa **Draw Boundary** per un perimetro preciso oppure **Paint Map** per dipingere più chiazze. Le due aree condividono texture, clima, priorità e transizione di Frozen.

Seleziona **Area 2**, attiva il pennello e passa con **Shift + sinistro** su una chiazza che appartiene solo ad **Area 1**. La neve rimane. Il pennello modifica esclusivamente l'area selezionata, anche in 3D. Per intervenire sulla prima montagna seleziona **Area 1** o campiona una delle sue chiazze.

**Remove Area** elimina tutti i contorni dell'area selezionata. Se era l'unica area della regione, la svuota e lascia la voce nel selettore. Anche cancellare l'ultima chiazza con **Shift** lascia l'area vuota. Prima di **Save Regions**, disegna o ridipingi ogni area vuota oppure rimuovila se ne rimane un'altra completa.

Il mondo può contenere **512 regioni**. Il limite di **128 contorni** vale per tutta la regione e comprende i pezzi che delimitano i fori. Ogni contorno ammette da **3 a 512 vertici**. Il selettore dell'area somma i vertici di tutti i contorni, quindi può mostrare più di 512. Apri la freccia accanto a **Edit Boundary** per vedere il conteggio di ciascun contorno. Ogni regione ammette **16 regole di superficie** e **32 regole per gli oggetti**, sommando Parent e Child.

### Riunisci i nevai con Merge Areas

Se vuoi dipingere insieme i nevai delle due montagne, lascia almeno una chiazza in ciascuna area di Frozen e spegni il pennello.

1. Seleziona **Area 2** e premi **Merge Areas**, accanto a **Add Area** e **Remove Area**.
2. La finestra elenca le altre aree non vuote di Frozen. Se hai solo due aree piene, **Area 1** è già spuntata. Con più aree puoi selezionarne diverse o usare **Select All**.
3. Premi **Merge Areas** per confermare oppure **Cancel** per uscire senza modifiche. Il gruppo prende la prima posizione tra le aree scelte, in questo caso **Area 1**. Le altre aree restano intatte.
4. Controlla che tra i nevai si veda ancora il terreno di prima. Puoi dipingerli insieme e continuare a correggere i singoli contorni con la freccia di **Edit Boundary**. Prova **Ctrl+Z** e **Ctrl+Y**. Basta un comando per annullare o ripristinare l'intera unione.

Prima di passare alla vista 3D, premi **Save Regions** per tenere i nevai oppure **Reload → Discard** per scartare la prova.

<a id="oggetti-regionali"></a>
### Prova facoltativa · palme sulla sabbia ed erba vicino ai tronchi

**Obiettivo.** Fai crescere le palme sulla sabbia, lascia libere le pareti e la neve e crea piccoli gruppi di erba attorno ai tronchi. Sotto ogni palma aggiungi un disco sfumato di ghiaia. I due modelli sono già nel progetto. L'esercizio riprende la gerarchia di [Hoddminir, Region generation part II](https://hoddminir.blogspot.com/2021/02/region-generation-part-ii-objects.html). Nel Kit le distanze sono in metri.

1. Affianca **Regions** e la vista 3D dello stesso mondo. Inquadra una zona di pianura sabbiosa. Spegni le tinte regionali con **R** se sono attive. Se hai appena scolpito, usa **Save Terrain** e attendi il bake.
2. Scegli **Desert → Objects** e attiva **Enable Objects**. Lascia **Seed** a **31**. È lo stesso numero di **Landscape Textures**. Cambiandolo sposti anche le chiazze dei materiali.
3. Premi **Add Parent**, cerca `coconut_palm_tall_crown.tres` e scegli [Coconut Palm Tall Crown](../../models/vegetation/trees/coconut_palm/variations/coconut_palm_tall_crown.tres). Imposta **Radius** a **8 m**, **Density** a **40%** e **On surface** a **Sabbia**. Espandi **Slope, Height and Clustering** e porta **Max slope** a **15°**. In **Rotation, Size and Sink** lascia **Conform to slope** spento per tenere i tronchi verticali.
4. Guarda la pianura. Digita **0%** in **Density**, conferma con **Invio** e fai clic sulla riga della palma. Le palme spariscono. Nella finestra **Regions** prova **Ctrl+Z**, poi **Ctrl+Y** e infine **Ctrl+Z** per tornare al 40%. Per distanziare le palme aumenta **Radius**. Per ridurre i tentativi riusciti a parità di spazio abbassa **Density**.
5. Seleziona la palma, premi **Add Child**, cerca `spinifex_grass_compact.tres` e scegli [Spinifex Grass Compact](../../models/vegetation/plants/spinifex_grass/variations/spinifex_grass_compact.tres). Verifica che la riga sia rientrata sotto la palma. Imposta **Radius** a **0,7 m**, **Parent radius** a **4 m**, **Density** a **35%** e **On surface** a **Sabbia**. Attiva **Conform to slope**. Avvicina la camera alla base dei tronchi per vedere i ciuffi. Togli e rimetti la spunta alla riga della palma. L'erba deve seguirla.
6. Riseleziona la **palma**. Espandi **Ground Texture**, scegli **Texture Set → Ghiaia** e imposta **Paint radius** a **2 m**. La palma viene scelta sulla sabbia prima che il Kit stenda la ghiaia. Per vedere solo l'effetto sul suolo alterna **Ghiaia** e **None**.
7. Premi **Save Regions**, aspetta la generazione e riapri la cella. Verifica le palme in gioco con **F6** sulla scena del tuo livello. Per tornare al paesaggio precedente, togli la spunta a **Enable Objects** e premi ancora **Save Regions**. Le regole rimangono disponibili. **Remove** elimina invece la regola selezionata e tutti i suoi figli.

**Se stai usando Passo Nord.** Per riprodurre la prova nella regione Desert già disegnata, conserva il suo Seed **131**. Sulla palma usa **Radius 4,5 m**, **Density 55%**, **Max slope 18°**, **On surface → Sabbia** e **Ground Texture → Ghiaia** con **Paint radius 1,7 m**. Per l’erba usa i valori del passo 5. Nella prova su questa versione del mondo sono comparse 23 palme e 132 ciuffi. Il conteggio dipende anche dalle quote, dalle aree e dalle texture salvate. Puoi provare senza salvare e poi usare **Reload → Discard**.

**Perché il filtro è importante qui.** Desert copre l'intero mondo. Con **Any surface** la regola può raggiungere anche la zona Frozen. Con **On surface → Sabbia** la probabilità dipende da quanta sabbia generata resta in quel punto. Se stai usando una regione priva di regole di superficie, lascia **Any surface** e salta il passaggio 6. La pittura a mano resta sopra il risultato. Una strada dipinta a mano non impedisce la crescita degli alberi.

**Per variare la distribuzione**, confronta **Clustering** a 0 e 100% lasciando invariati raggio, densità e seed. Ai valori alti compaiono radure anche a densità piena. Possono esserci meno piante perché resta valida la distanza minima fra i tronchi. Per vedere il vento nella vista 3D attiva **Weather Effects** e scegli un meteo ventoso. In **Rotation, Size and Sink**, **Yaw ±** varia la rotazione, **Size ±** varia la scala e **Sink** positivo abbassa il modello. **Sink ±** varia quell'affondamento. Puoi trascinare un modello dall'Object Window nello spazio vuoto di **Generated Objects** per creare una radice o su una riga per creare un figlio. **Up** e **Down** cambiano l'ordine di generazione tra fratelli. **Replace…** cambia il modello conservando regola e discendenti.

**Limiti della prova.** Puoi avere 32 regole per regione e fino a 32.768 istanze per partizione. Riduci la densità, aumenta **Radius** o restringi **Parent radius** se superi il limite di tentativi. I figli rimangono nella partizione del genitore e le impronte sfumano al bordo. Il conteggio della bozza riguarda tutto il mondo. La camera può inquadrare solo una parte delle piante.

<a id="prova-condizioni"></a>
### Confronta una regola e il risultato

1. Usa un mondo di prova con un pendio e lascia fisso il seed. Seleziona il figlio della palma e attiva **Selected** sopra la mappa. **Radius** regola lo spazio fra oggetti, **Parent radius** il raggio di ricerca intorno alla palma. Aumenta il secondo e osserva i tentativi per parent. **Density** interviene sui tentativi e **Size** sulla scala del modello.
2. In **Additional Conditions** premi **+**. In **Condition Item** apri il menu a tendina **Function** oppure scrivi `incline` direttamente nel campo. Seleziona `GetSlope` con **Invio** e scegli `<=`. Nella finestra della condizione o dell’influenza trovi la casella **Preview**, attiva inizialmente su **Selected**. Togli la spunta per sospendere l’anteprima della modifica in entrambe le viste. Chiudendo la finestra torni alla modalità precedente. Muovi lo slider prima di premere **OK**. Osserva la mappa di Regions e, con una cella dello stesso livello aperta, il terreno 3D. Il viola indica 0% e l’oro 100%. Lascia il limite rapido abbastanza alto per non tagliare il test. Confronta 15°, 35° e di nuovo 15°. **Esc** annulla la modifica in corso. Conferma con **OK** per conservarla nella bozza.
3. In **Influences** cerca `GetDistanceToRegionCorner`. Scegli una curva decrescente fra 0 e 20 m. Passa da **Uniform** a **Patches** e aumenta **Patch Size**. Confronta **Selected**, **Combined** e **Result** senza muovere la camera. Ripeti su una regola di **Landscape Textures**.
4. Attiva **Inspect** e fai clic in un vuoto sulla mappa. Soffermati sul riepilogo per leggere il dettaglio. Se manca un candidato, punta anche il più vicino. Con la vista 3D collegata controlla quanto copre la pittura manuale. Tieni premuto **Compare** per vedere il pubblicato.
5. Se superi il budget, leggi il ramo indicato, riduci **Parent radius** o aumenta **Radius** del figlio. Verifica il recupero e prova **Ctrl+Z** e **Ctrl+Y**. Attendi **Full Quality** sulle quote salvate, usa **Save Regions** e riapri la stessa zona in Godot e in gioco. Controlla impronte, collisioni e ritocchi al confine.

### Scegli un solo angolo e leggi le distanze

1. Aggiungi **GetDistanceToRegionCorner** in **Influences**. In **Region** scegli il poligono di riferimento. Seleziona **Selected** e porta l’opacità al 100% per isolare la tinta sul terreno.
2. La linea arancione segue il contorno della regione disegnata, comprese le rientranze. I punti bianchi indicano svolte di almeno 30°. In **Region outline corner** scegli le coordinate X/Z oppure usa **Maiusc + clic** su un punto bianco della mappa o del terreno 3D. In 3D il tratteggio e i punti arancioni indicano il tratto esterno al terreno. Anche questi angoli sono selezionabili. Mantengono le coordinate X/Z originali e usano la quota del bordo più vicino solo per la visualizzazione. Il centro attivo ha il bordo ciano. Le regole precedenti usano **Nearest**, che può produrre più massimi. Se elimini il vertice scelto, selezionane un altro.
3. Prova **Start 12 m**, **End 50 m**, **Linear**, **Decreasing**, **Intensity 100%**. Entro il cerchio ciano il peso è pieno. A 31 m vale il 50%. Dal cerchio bianco in poi è zero. Muovendo End cambia il raggio, mentre l’origine rimane ferma. La distanza è orizzontale.
4. Muovi il cursore sulla mappa o sul terreno e osserva la linea verso il riferimento. **Inspect** fissa il punto sulla mappa. Per le letture contrassegnate da ≈ usa il dettaglio del punto fissato. Le altre funzioni hanno [guide specifiche](../README.md#read-a-live-guide). **IsInsideRegion** ammette solo vero o falso.

### Varia le impronte sotto le palme

Per giudicare il bordo, isola prima una palma. Un raggio di 64 m produce un diametro di 128 m e copre una parte importante del mondo di prova. Tieni il raggio a 2 m, prova **Edge Noise 80%** e confronta **Noise Scale** a 0,5 e 3 m. Se il rumore è a zero, la scala rimane disattivata.

In **Ground Texture** prova **Radius Variation 25%** e **Offset Variation 15%**. Le chiazze cambiano dimensione e si decentrano leggermente. I tronchi restano fermi. Con **Opacity 80%** si intravede la sabbia. Porta **Falloff** a **40%** per sfumare solo la parte esterna del disco. Prova **Edge Noise 60%** e passa da **Noise Scale 0,5 m** a **2 m** per allargare le irregolarità del bordo. Salva la regola con **Save Regions**.

### Sposta una palma e correggi la ghiaia

1. Se le impronte risalgono a una versione precedente, premi **Save Regions** una volta anche a regole invariate. Il Kit memorizza la superficie che c'era prima della ghiaia.
2. Esci dalla pittura regionale e disattiva **Landscape Editing**. Clicca su una palma generata, premi **2** e spostala di qualche metro. La ghiaia resta nel punto originale. Usa **Save Objects** per salvare lo spostamento. In **View → Props → Region edits** puoi ritrovare la palma per nome o posizione e usare **Revert** per riportarla allo stato generato.
3. Lascia spento l'overlay **R**. Premi **H** e passa a **Paint** con **Tab**. Fai **Ctrl + clic destro** sul centro della vecchia impronta. Controlla che il materiale campionato sia **Ghiaia**. Il campionamento attiva Paint anche partendo da Sculpt.
4. Con **Shift + sinistro** togli la ghiaia. Sotto deve riapparire il terreno precedente. Con il **sinistro** stendila attorno al nuovo tronco. Puoi campionare anche un materiale generato assente dalla palette. Il primo tratto che lo aggiunge crea il bersaglio.
5. Nella lista **Texture** scegli **Sabbia · base** e copri un pezzo di neve. Poi passa **Restore · original surface** nello stesso punto per togliere sia la pittura manuale sia le sottrazioni locali e far riapparire il risultato delle regole. Salva i ritocchi con **Save Terrain**.

Per diradare più piante, disattiva **Landscape Editing** e apri **View → Props**. Con **Thin / Exclude** al **100%** togli tutti gli oggetti regionali modificabili nel raggio, anche di specie diverse. Prova **30%** per diradarli. **Restore** li ripristina conservando gli spostamenti precedenti. **Shift** inverte queste due operazioni. **Add** dipinge copie manuali del **Base Object** scelto. Regola il raggio tra i tratti con **Ctrl + rotella**, esci con **Esc** e usa **Save Objects**. Le modifiche seguono il modello e la posizione di origine nella partizione. Se cambi Seed, una palma può sparire e il ritocco perdere il suo riferimento.

## 9. Rifinisci la linea della neve direttamente in 3D

Con le regioni salvate, puoi chiudere la finestra **Regions**. Porta il cursore sulla **3D Render Window** e raggiungi un punto in cui vedi entrambi i terreni.

1. Premi **R** oppure scegli **View → Region Overlay**. Cerca l'azzurro di Frozen e l'arancione di Desert. Se hai aperto **Regions** puoi anche attivare **3D** e **Colors** nella barra sopra la mappa. **B** controlla separatamente le linee gialle e le coordinate delle celle.
2. Con il cursore visibile fai **Ctrl + clic destro** in una parte ben azzurra. Il Kit seleziona l'area di Frozen sotto il cursore e attiva la pittura dei confini. In una sfumatura prevale l'area con il contributo maggiore. Se vuoi scegliere esattamente su quale area agire, selezionala in **Regions** e attiva **Paint in 3D**.
3. Con **Shift + rotella** regola il raggio. Trascina il sinistro verso la sabbia oppure fai un clic staccato dal bordo per creare un'altra chiazza nella stessa area. Con **Shift + sinistro** scava una rientranza o un foro. Al rilascio, l'anteprima segue i nuovi contorni. Le altre aree restano intatte. Prova **Ctrl+Z** e **Ctrl+Y** mentre sei ancora in pittura regionale. Il messaggio **Unsaved regions** nella barra della vista 3D indica che la bozza è cambiata.
4. A pulsante del mouse rilasciato tieni premuto **F**, punta e rilascia **F**. Puoi regolare la stessa transizione anche con **Ctrl + rotella**.

| Su | Destra | Giù | Sinistra |
| --- | --- | --- | --- |
| Hard · 0 m | Soft · 10 m | Wide · 30 m | Broad · 100 m |

5. **Esc** annulla un tratto in corso oppure esce dalla pittura regionale. Premi **R** per spegnere l'overlay e valutare le texture in anteprima. La bozza resta visibile.
6. Premi **Ctrl+S** per salvare tutte le modifiche, anche con la finestra Regions nascosta. **File → Save Regions** resta disponibile se vuoi pubblicare soltanto le regioni.

### Regola la visibilità dell'overlay

Nella finestra principale apri **Edit → Preferences… → 3D Region Overlay**. Le modifiche si vedono in anteprima e valgono soltanto nel Kit.

| Controllo | Prova |
| --- | --- |
| **Color opacity** | Dal 70% iniziale scendi al 30% per leggere la texture sotto il colore. Con 0% e bordi attivi rimangono i soli contorni. |
| **Show borders** | Mostra o nasconde le linee che delimitano le regioni. |
| **Border width** | Prova 0,75 m vicino al terreno e 2 m dall'alto. Puoi scegliere da 0,10 a 10 m senza cambiare la sfumatura fra i materiali. |

Conferma con **OK** per mantenere queste preferenze nelle sessioni successive. **Cancel** ripristina i valori precedenti.

## 10. Dipingi il sentiero su un Edit Layer

Questa parte verifica perché conviene tenere separati il fondo generato e il lavoro fatto a mano. Metterai una strada di ghiaia sia sulla sabbia sia sulla neve, poi cambierai la regione sotto la strada.

### Prepara lo strato

1. Esci dalla pittura delle regioni e spegni le tinte. Da **3D Render Window** apri **View → Terrain Materials and Edit Layers**.
2. In **Materials** controlla che siano presenti **Ghiaia** e **Ghiaccio**. Se ne manca uno, scegli il Texture Set nel selettore accanto ad **Add**, premi **Add** e salva il terreno. Aggiungere una superficie alla palette la rende disponibile al pennello.
3. In **Edit Layers** premi **Enable Edit Layers** se il pulsante è presente. Il terreno già modellato rimane nello strato iniziale.
4. Premi **Add Layer**. In **Active Layer → Name** digita `Sentiero` e premi **Invio**. Tieni **Visible** attivo, **Locked** disattivato, **Paint Alpha** e **Height Alpha** a 1. Seleziona la riga Sentiero.

### Esegui il primo tratto

1. Apri **Landscape Edit Settings** con **H** se necessario. Passa a **Paint**, scegli lo strumento **Paint** e seleziona **Ghiaia** nella lista **Texture**. Controlla la miniatura vicino al cursore e il nome del layer attivo.
2. Usa **Edit Radius** 1,50 m, **Edit Falloff** 50%, **Strength** 0,25 e **Max Opacity** 100%. In **Paint limits and blending** lascia **Strength gamma** a 1 e **Use target weight** disattivato.
3. Premi **B** se la griglia delle celle è nascosta. In una parte piana, parti dal deserto e trascina verso la neve. Attraversa sia una linea gialla sia il limite visivo di Frozen. Rilascia il mouse.
4. Premi **Ctrl+Z**. Deve sparire l'intero tratto, compresa la parte oltre il bordo della cella. Con **Ctrl+Y** deve tornare.
5. Rilascia e fai una seconda passata solo sulla metà innevata. Il nuovo tratto aumenta la copertura. Per attenuare un bordo tieni **Shift** e passa con il sinistro. Per fare una piccola lastra lucida accanto alla strada scegli **Ghiaccio** e usa un raggio di 0,70 m.
6. In **Edit Layers** spegni e riaccendi **Visible** su Sentiero. Il sentiero e il ritocco di ghiaccio spariscono insieme. Le chiazze di ghiaia e ghiaccio generate dalle regioni restano sul terreno.
7. Porta **Paint Alpha** di Sentiero a **0,40**, osserva e riportalo a **1**. Premi **Save Terrain** e aspetta il bake.

### I comandi per lavorare senza tornare ogni volta al pannello

| Nella vista 3D con Landscape Editing attivo | Effetto |
| --- | --- |
| **Tab** con un tocco | Alterna Sculpt e Paint. |
| **Tab** tenuto durante il trascinamento sinistro | Usa temporaneamente l'altra modalità. |
| **V** tenuto, punta e rilascia | Anello esterno per Sculpt, centrale per Paint, interno per il materiale. |
| **Shift + rotella** | Cambia il raggio. |
| **Ctrl + Shift + sinistro** trascinato a destra o sinistra | Ingrandisce o riduce il pennello. |
| **Ctrl + rotella** | Regola Strength. Quando dipingi i confini regola invece Transition. |
| **Ctrl + clic destro** con overlay regionale spento | Campiona il materiale dominante, anche generato, e attiva Paint. Con i colori regionali attivi seleziona un'area. |
| **Destro** trascinato | Ruota la vista. |
| **Shift + sinistro** in Paint | Riduce localmente la copertura del materiale attivo, anche se generato. |
| **Esc** durante un tratto | Annulla il tratto in corso. |

## 11. Capisci pesi e sottrazione con due prove reversibili

Per finire il valico basta il layer Sentiero. Questi esercizi servono quando vuoi fare varianti o capire perché una pennellata copre un'altra.

### Prova A · togli un pezzo di ghiaia senza cancellare la strada

1. Aggiungi un layer **Interruzione** sopra Sentiero e selezionalo.
2. Espandi **Paint blending and brush input**. In **Paint Target** scegli **Ghiaia** e attiva **Subtractive Blend**.
3. In **Landscape Edit Settings → Paint** seleziona anche qui **Ghiaia**. Il selettore del layer indica quale materiale sottrarre, quello del pennello sceglie cosa stai effettivamente dipingendo.
4. Fai un tratto col sinistro attraverso la strada. Qui usa il sinistro da solo. Aumenta la copertura con un'altra passata se serve.
5. Nascondi Interruzione. Il pezzo di strada ricompare. Riattiva lo strato e scompare nuovamente. Per lasciare il sentiero continuo, nascondi Interruzione o elimina solo questo layer di prova.

### Prova B · confronta ghiaia e ghiaccio

Su un layer temporaneo **Prove**, in un angolo libero fai una chiazza di ghiaia e sovrapponi ghiaccio a metà. Mantieni fermi posizione e pennello. In **Materials** seleziona il bersaglio e apri **Blending and erosion**. Annota le impostazioni iniziali di entrambi i materiali prima di cambiarle. Le opzioni della palette si applicano alla partizione, anche quando cambi layer.

| Controllo | Cosa provare |
| --- | --- |
| **Blend Method → No Weight Blending** | Tieni i pesi indipendenti. Sovrapponi il ghiaccio e poi cancellane una parte per osservare la ghiaia rimasta sotto. |
| **Weight Blending (Legacy)** | Usa questo metodo su entrambi i bersagli per farli partecipare al gruppo normalizzato. Aumentare il peso del ghiaccio può ridurre quello della ghiaia. |
| **Advanced Weight Blending** | Assegna a entrambi lo stesso **Blend Group**, per esempio `Pista`, e premi Invio. Con **Weight blending → Exclusive** dipingi il ghiaccio sulla ghiaia. Ripeti in un angolo pulito dopo aver dato al ghiaccio un gruppo diverso. |
| **Layer Hardness** | Regola la resistenza del materiale all'erosione termica quando è attiva. A 1 una zona interamente coperta resiste, a 0 il materiale può spostarsi liberamente. Per ammorbidire il bordo del pennello usa **Edit Falloff**. |

Prima di continuare ripristina le impostazioni annotate, rimuovi il layer Prove e seleziona nuovamente Sentiero. Salva il terreno. Per regolare l'intera strada usa **Paint Alpha**, per correggere un singolo tratto usa il pennello oppure **Ctrl+Z**.

## 12. Associa il clima alle stesse aree

Fai questo passaggio dopo avere controllato le superfici. Così distinguerai la texture Neve dall'effetto del meteo.

1. In **World → Regions** seleziona **Desert → Climate / Weather**. Attiva **Enable Climate / Weather**, scegli **Climate → Desert Climate** e lascia **Weather → None**. Il clima gestirà la successione dei fenomeni.
2. Seleziona **Frozen → Climate / Weather**. Attiva la stessa opzione, imposta **Climate → None** e **Weather → Light Snow** per provare un meteo fisso nella zona.
3. Lascia i limiti di quota iniziali. In questa scheda **Min Height / Max Height** riguardano il clima. In **Landscape Textures** limitano invece l'applicazione di una singola superficie.
4. Premi **Save Regions**. Il Kit ricalcola anche le texture. Se regole e quote sono le stesse, ritroverai la stessa copertura del suolo. Le assegnazioni climatiche entrano in anteprima dopo il salvataggio.
5. Nella vista 3D imposta **View → Preview Environment → Follow Global**. Nella barra principale attiva **Weather Effects** e scegli **World**. Porta la camera dentro Frozen, entro i limiti di quota, e controlla la barra di stato. Cerca i fiocchi in movimento sopra la superficie innevata. Torna in Desert e osserva il cambio di meteo.

Scegli un meteo fisso in **Preview Weather** per confrontare Sabbia e Ghiaccio sotto la stessa luce, oppure spegni **Weather Effects** per lavorare senza precipitazioni. Le assegnazioni salvate restano invariate. [Guida a Environment e Dynamic Sky](environments.md)

## 13. Prova finale · sposta la neve e riapri il mondo

1. Scegli un punto in cui il sentiero attraversa il limite della neve. Tieni a mente dove cade il confine rispetto alla griglia gialla.
2. Verifica che il layer Sentiero sia visibile e che **Save Terrain** abbia terminato il bake.
3. Premi **R**, seleziona Frozen con **Ctrl + clic destro** sull'azzurro e trascina il confine verso il deserto, attraversando la strada. Esci con **Esc**.
4. Spegni le tinte con **R** e osserva il nuovo confine in anteprima. La neve deve avanzare e la strada restare nella posizione originale. Premi **File → Save Regions** nella finestra 3D e attendi la fine della generazione.
5. Ricontrolla il confine alla risoluzione definitiva. Nascondi Sentiero per vedere il terreno continuo sotto la strada. Riattivalo e salva il terreno se necessario.
6. Chiudi la vista 3D. Da **Cell View** riapri la stessa cella. Controlla la strada su entrambi i lati della linea gialla e la posizione aggiornata della neve.
7. In Godot apri `res://scenes/levels/passo_nord.tscn`, oppure la scena che corrisponde al tuo ID, e premi **F6**. Se c'era già una scheda con modifiche locali in Godot, preservale prima di ricaricare la scena da disco. Controlla il passaggio da terreno desertico a terreno innevato senza gli overlay del Kit.

**Risultato atteso.** L'argilla occupa parte del piano sabbioso, la ghiaia compare sui pendii e sul sentiero, le pareti rosse lasciano posto ad ardesia e scisto nella zona fredda. La neve si interrompe nelle lastre di ghiaccio. La strada resta nello stesso punto anche dopo aver rigenerato entrambe le regioni.

## 14. Se il risultato non torna

| Sintomo | Primo controllo |
| --- | --- |
| Non vedo le otto immagini | **View → Refresh**, poi **Miscellaneous → Texture**, togli **Show Edited Forms Only** e cerca `landscape/tutorial/`. Verifica il progetto aperto. |
| Ho due Powder Snow A | In **Choose…** cerca `tutorial/powder_snow_A.png` e controlla il percorso intero. |
| Sabbia è arancione anche dopo aver scelto il PNG | Verifica Albedo, poi neutralizza la vecchia tinta **Base color** del Texture Set. |
| Vedo l'immagine in Texture, ma manca nella lista dei materiali | Crea e salva il **Texture Set**. Svuota il filtro della cartella e controlla **Miscellaneous → Texture Set**. |
| Non posso spuntare tutte le texture in New Worldspace | Per la prova bastano Ghiaia e Ghiaccio. Le altre si assegnano in **Regions → Landscape Textures**. |
| Manca l'anteprima o il pulsante **3D** è grigio | Apri una cella dello stesso **World** in 3D e completa il contorno con **Finish**. Se il Kit chiede di generare le superfici di un vecchio mondo, premi **Save Regions**. |
| In 3D non riesco a campionare una regione | Attiva l'overlay con **R**, verifica che **Colors** sia acceso e posiziona il cursore su una zona colorata. Se la tinta è invisibile alza **Color opacity** nelle preferenze. |
| Il contorno è cambiato ma la neve è ferma | Verifica **Enable this region**, **Enable Landscape Textures**, la priorità e i Texture Set. Termina il disegno o rilascia il pennello. Spegni le tinte e leggi lo stato della bozza in **Regions**. |
| **Open** è grigio o leggo **Missing** | Doppio clic sulla riga e scegli un Texture Set salvato. Controlla il percorso per distinguere materiali omonimi. |
| **Save Regions** si interrompe | Termina la modifica con **Finish**, verifica ogni area e assegna un Texture Set a ogni regola. Le quote e le pendenze minime non devono superare i massimi. Per il clima attivo scegli un clima o un meteo e imposta una quota massima superiore alla minima. |
| Ho scolpito una nuova parete e non compare la roccia | Premi **Save Terrain**, attendi il bake e poi usa **Save Regions**, anche se le regole sono invariate. |
| La chiazza scompare al rilascio | Confronta la **Priority** delle regioni sovrapposte. La regione di priorità maggiore può coprire il nuovo tratto. |
| Con **Shift** la neve resta anche con **Hard 0** | Controlla il selettore. Un'altra area può coprire lo stesso punto. Campionala con **Ctrl + clic destro** oppure selezionala prima di passare il pennello. |
| Il selettore mostra un'area vuota | Ridipingila o usa **Draw Boundary**. Se ne rimane un'altra completa, puoi rimuovere quella vuota con **Remove Area**. |
| Ho cancellato la neve ma vedo ancora un alone | Prova **Hard 0**. La sfumatura esterna può riempire una piccola rientranza. Poi scegli una transizione più corta o allarga il taglio. |
| Il pennello regionale segnala troppi punti | Usa un pennello più largo o tratti più brevi. Ogni contorno ammette al massimo 512 vertici. |
| Il Child non appare | Controlla il Parent, la sua copertura residua, la pendenza e la quota. Per la prova alza la Density del Child al 100%. |
| Ctrl + clic destro prende la regione quando volevo il materiale | Esci dalla pittura regionale con **Esc** e nascondi l'overlay con **R**. Per scegliere una superficie manuale usa anche **V**. |
| Non vedo palme o erba | Controlla **Enable this region**, **Enable Objects** e le spunte della gerarchia. Prova **Any surface** e una pendenza di 0°–90°. Avvicinati al terreno. Un figlio richiede un genitore già collocato. |
| Il pennello non lascia segni | Controlla di essere in **Paint → Paint**, con una texture diversa da **None**, layer visibile e sbloccato, Paint Alpha sopra zero e nessuna selezione **Edit Mask** che escluda quel punto. |

### Quale salvataggio serve?

| Hai modificato | Salva con | Effetto |
| --- | --- | --- |
| PNG assegnato, scala UV o rugosità | **Save** nel Texture Set | Aggiorna il materiale condiviso. La distribuzione resta valida. |
| Altezza della montagna | **Save Terrain**, poi **Save Regions** | Aspetta il bake prima di ricalcolare le superfici e le posizioni degli oggetti. Funziona anche con regole invariate. |
| Pittura, ritocchi alle superfici generate o Edit Layers senza cambiare le quote | **Save Terrain** | Conserva le correzioni locali senza rigenerare le regioni. |
| Oggetti manuali, spostamenti ed esclusioni di singoli oggetti generati | **Save Objects** | Salva le modifiche agli oggetti. Le impronte sul terreno si correggono a parte. |
| Regole di superficie o di oggetti, assegnazione di un Texture Set, confine, priorità, transizione, Seed, colore o meteo | **Save Regions** in **Regions** oppure **File → Save Regions** in 3D | Pubblica insieme tutte le regioni, le maschere e gli oggetti generati. |

**Se hai cambiato sia rilievo sia regole**, premi una volta **Ctrl+S**. Il Kit aspetta il bake prima di generare le regioni. La generazione conserva pittura a mano, prop manuali e vegetazione dipinta.
