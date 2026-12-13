# Prestazioni di Smooth in Frontiera

13 dicembre 2026 · Dread Creation Kit · Windows · RTX 4090 · Direct3D 12 Forward+ · 1918 × 957 · limite 120 FPS

> **Misura storica.** Frontiera era la scena di prova della versione misurata. Per le verifiche di oggi usare la [guida alle prove](verification.md) e le [istruzioni di ripetizione](#come-ripetere-la-verifica).

## Esito

Il costo principale era il lavoro sulla geometria accodato dopo il calcolo del pennello. Su 200 pressioni nello stesso punto, 154 fotogrammi impiegavano oltre 33,33 ms. Con il motore installato per la prova il conteggio è sceso a zero. Il test iniziale ha riprodotto scatti importanti e ripetuti. Il blocco plurisecondo segnalato dopo il rilascio non si è manifestato isolatamente nel test. Resta distinto il tempo di preparazione della prima vista.

## Misure sulla scena salvata

Il worker grafico è quello del Kit, avviato sotto un contenitore Qt nascosto con input sintetici. Frontiera ha quattro celle da 125 m, 510 intervalli di sculpt, 1024 di paint, profilo Desert e un Edit Layer combinato. Il test centra il pennello sul bordo fra due celle, alterna raggi 2,34 e 1,43 m, kernel 4, forza 0,45 e falloff 50%. La quota di partenza viene resa ripetibile fissando il delta del tratto Raise preparatorio. Il mondo in memoria viene scartato alla chiusura.

I valori in tabella sono millisecondi fra inizio di fotogrammi consecutivi. P95 è il 95° percentile con arrotondamento per eccesso. La latenza del sistema operativo fra mouse fisico e schermo resta fuori dal test. Il confronto isola il motore mantenendo lo stesso script finale per entrambi i binari.

| Fase | N | Mediana prima | Mediana installata | P95 prima | P95 installata | Max prima | Max installato |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Vista ferma | 26 | 8,33 | 8,30 | 8,46 | 8,51 | 8,86 | 8,54 |
| Smooth, primi clic | 20 | 68,31 | 8,38 | 75,42 | 8,40 | 75,64 | 8,40 |
| Smooth, trascinamento | 37 | 73,88 | 8,37 | 84,11 | 8,40 | 86,23 | 8,57 |
| Pausa dopo il trascinamento | 60 | 8,30 | 8,33 | 8,41 | 8,40 | 8,43 | 8,51 |
| Annulla e assestamento | 5 | 8,29 | 8,29 | 67,44 | 9,55 | 67,44 | 9,55 |
| Ripeti e assestamento | 5 | 8,29 | 8,38 | 70,79 | 8,43 | 70,79 | 8,43 |
| 20 coppie di eventi nello stesso fotogramma | 1 | 79,39 | 9,24 | 79,39 | 9,24 | 79,39 | 9,24 |
| Smooth, pressioni ripetute | 200 | 69,57 | 8,37 | 83,74 | 8,45 | 90,00 | 8,93 |
| Smooth, rilasci ripetuti | 200 | 5,77 | 8,30 | 12,16 | 8,36 | 17,82 | 8,46 |
| Pausa dopo i 200 clic | 120 | 8,34 | 8,34 | 8,42 | 8,40 | 8,50 | 8,46 |
| Smooth in Paint, pressione | 20 | 8,79 | 8,37 | 9,62 | 8,43 | 10,61 | 8,46 |
| Pausa dopo Paint | 50 | 8,33 | 8,33 | 8,41 | 8,39 | 8,42 | 8,40 |
| Rotazione della vista | 90 | 8,33 | 8,34 | 8,40 | 8,38 | 8,42 | 8,40 |

Su 1.151 fotogrammi di lavoro per versione, 244 superavano 16,67 ms nella versione iniziale, zero in quella installata. Le fasi startup, settle e paint_settle sono escluse e restano nel CSV. Avviando il nuovo eseguibile per la prima volta, il primo fotogramma ha impiegato 6,11 s. Al secondo avvio era a 209 ms. È un costo di avvio a freddo da tenere separato dalle pennellate. La compilazione di varianti shader è una possibile causa da profilare. In una prima prova della build candidata il frame iniziale era arrivato a 8,94 s.

Un'altra coppia di prove ha isolato le notifiche su disco. A parità di nuovo motore, 20 coppie di eventi nello stesso fotogramma hanno richiesto 31,46 ms con una scrittura per rilascio e 9,59 ms con le notifiche raggruppate. È un test di carico sintetico. Le azioni e gli stati di Undo rimangono distinti.

## I sei controlli

| Area | Riscontro | Intervento o limite |
| --- | --- | --- |
| Geometria, normali, LOD e collisioni | In StreamingWorld::refresh_sculpt_cell, il LOD frazionario escludeva la via rapida del Kit. Una cella da 510 intervalli comportava 261.121 vertici e 1.560.600 indici, oltre a texture e normali. L'anteprima non montava già il corpo fisico | Il Kit sceglie la griglia modificabile al caricamento, riutilizza le mesh e aggiorna le altezze. Se i bordi non cambiano evita di ricostruire le superfici distanti adiacenti. Le collisioni di gioco restano nel bake |
| Cronologia e fine del tratto | Le altezze usano blocchi sparsi. La fine del tratto di sculpt nella prova CPU iniziale costava 0,04 ms di mediana. Un tratto invariato non aggiunge una voce | Verificati Undo, Redo e conteggio dei cambiamenti. Su mappe già molto dipinte la gestione delle copie dei pesi di Paint resta un rischio separato |
| Algoritmo Smooth e costo per campione | Il timer sample_ms si ferma prima del lavoro differito. Per un raggio di pochi metri il kernel non spiegava il costo. La maschera delle pendenze veniva ricalcolata sull'intera cella | Ricalcolo locale della maschera con lo stesso filtro, inclusi campioni oltre bordo. Cache limitata a quattro celle per sessione. I grandi kernel e i pennelli molto estesi vanno misurati separatamente |
| Worker 3D e messaggi | La scrittura sincrona di sculpt.json ad ogni rilascio si accumulava nelle raffiche | Il primo stato viene pubblicato subito. Gli stati conclusi e modificati dello stesso frame possono condividere la scrittura successiva. Salvataggi ed errori hanno precedenza. Verificata la sequenza finale |
| Qt e finestra nativa | Il mouse agisce sul worker. Qt legge lo stato ogni 75 ms. Il polling di file invariati e l'aggiornamento della lista oggetti possono pesare con molti props | La lentezza era riproducibile anche senza il pannello Qt completo. Nessuna modifica speculativa alla gestione del focus. Resta da profilare una sessione interattiva lunga con molti oggetti se emergono altri blocchi |
| Benchmark e integrità | Il test senza grafica separa campione, coda, rilascio e pausa. Quello D3D12 verifica fotogrammi, quote, mesh, cronologia e stato dell'ultimo tratto | Aggiunte due prove ripetibili e una soglia di regressione per l'host Qt nascosto |

## Verifiche e compromessi

- La quota del picco passa da 2,6484375 m a 2,0546875 m dopo i primi 20 clic su entrambe le versioni. Il gruppo lungo produce 164 modifiche, compresi i tratti di preparazione. I clic che lasciano invariati i campioni non aggiungono cronologia. In Paint il test registra 20 modifiche su 20.
- Il test CPU senza GPU misura 54,066 → 1,059 ms di mediana per il lavoro di sculpt, di cui 53,912 → 0,920 ms nella coda dopo la pressione. Paint registra 1,880 → 1,667 ms. Le ultime tre pressioni di sculpt a superficie ormai uniforme risultano invariate in entrambe le versioni. Il vecchio renderer dummy ha segnalato un materiale nullo durante lo scaricamento finale, assente nel test installato.
- I sei test nativi CrimsonWorld hanno superato 879 asserzioni. La parità della maschera di pendenza è controllata byte per byte sui cinque passi di griglia, anche ai bordi e dopo il ripristino delle altezze.
- La prova su un livello temporaneo verifica sculpt e paint a cavallo di due celle, undo/redo, bake e riapertura in un nuovo processo di gioco. Il personaggio ha attraversato il bordo in 54 tick. Scarto fisico massimo 0,0000534 m. Nella verifica delle maschere coincidono 3.081 texel condivisi. Le segnalazioni di rilascio di risorse RID all'uscita delle prove con --headless --editor sono presenti anche nel controllo vuoto.
- La geometria vicina resta a risoluzione piena. Le celle lontane del Kit possono avere meno dettaglio perché usano superfici semplificate con bordi ricuciti. Il gioco mantiene il LOD frazionario. Le topologie con fori legacy o componenti mancanti possono ancora usare il percorso più costoso. Le texture di altezza e pendenza vengono ancora caricate per cella. In questa scena la memoria statica massima riportata dal motore durante la fase di clic è passata da circa 316 a 322 MiB.
- Il test usa un mondo 2 × 2, una GPU e una sessione isolata. La navigazione misurata è una rotazione con le celle già caricate. Restano fuori il cambio di partizione su una mappa molto grande, i costi della finestra Qt completa, i kernel estremi, molte ore di editing e le pause da compilazione al primo avvio. Il test non dimostra l'assenza universale di blocchi.

## Come ripetere la verifica

Frontiera e il suo profilo Desert sono stati ritirati. Lo [script di misura](../tests/run_smooth_preview.ps1) conserva Frontiera come valore predefinito. Specificare sempre un livello di prova già salvato con **-Level**. Il nome di esempio qui sotto indica un livello da preparare se serve la misura. Lasciare intatto il mondo su cui l'autore sta lavorando.

Per il confronto usare una partizione regolare da 2 × 2 celle, 125 m per lato, centrata sull'origine, con un margine libero per il pennello. La prima partizione deve avere almeno due celle su ciascun asse per la prova CPU. Passare coordinate X/Z in metri interne alla prima cella. Se la griglia ha un'altra origine adeguare i parametri. Registrare le risoluzioni, il numero di layer e il materiale usato, insieme alla versione del motore.

Aprire PowerShell nella cartella sorgente `DreadOrigin/CreationKit/` e usare la [preparazione della console](../README.md#set-up-this-shell). Il test grafico richiede il build Qt esistente, MinGW nel PATH e il renderer D3D12 Forward+. La prova CPU si può eseguire separatamente.

```powershell
$level = 'res://scenes/levels/smooth_probe.tscn'
$scene = Join-Path $project ($level.Substring(6))
if (!(Test-Path -LiteralPath $scene -PathType Leaf)) {
    throw 'Indicare una scena di prova esistente con la griglia prevista.'
}
& $engine --headless --path $project --script res://CreationKit/tests/terrain_smooth_perf.gd -- $level 2.34 20 both | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'Prova CPU fallita.' }
& .\tests\run_smooth_preview.ps1 -Qt $qt -Level $level -X -63 -Z -63 -CellSize 125
```

La [prova CPU](../tests/terrain_smooth_perf.gd) misura campionamento, lavoro differito e tempi dopo il rilascio del pennello. Scarta le modifiche in memoria e controlla la revisione della scena. Accetta un raggio da 1 a 12 m, da 1 a 100 clic e una modalità fra `sculpt`, `paint` e `both`.

Lo script grafico compila il [contenitore Qt](../tests/smooth_preview_host.cpp) nella directory build del Kit e avvia il [worker grafico](../tests/smooth_preview_probe.gd) in una nuova sessione nascosta. Conserva `frames.csv`, `probe.log` e le immagini di confronto in quella sessione. Con la soglia predefinita fallisce se il P95 delle 200 pressioni supera 16,67 ms o il picco nelle fasi misurate supera 100 ms. Esaminare anche i rilasci e i fotogrammi durante le pause.

**Verificare la copertura di Paint.** La parte grafica di Smooth in Paint cerca il vecchio campo `palette.auto.rock`. Ha bisogno di quel materiale come bersaglio manuale o di uno slot libero per aggiungerlo in memoria. Se compare `Paint phase skipped, no shared rock texture`, registrare la fase come saltata. Una roccia generata da Regions da sola non popola quel campo. Controllare la presenza di `Paint Smooth edits` e delle righe `paint` nel CSV prima di riportare risultati per questa fase. Per una verifica indipendente su un mondo corrente seguire le [prove di pittura e riapertura](verification.md#terrain-and-regions) e misurare la vista 3D del Kit.

I CSV della misura storica erano nelle cartelle locali `CreationKit/build/smooth-baseline_final`, `smooth-candidate_final`, `smooth-installed_final` e `smooth-installed_warm`. Il binario installato **DreadEngine.exe** usato in quella prova aveva SHA-256 `61AF8005B01AECE789FEC3657018A22BE6605AECA29AFA2FFAD2C4420DFA8BDA`. Per una nuova esecuzione calcolare l'hash del binario corrente e distinguere i risultati dai valori storici.
