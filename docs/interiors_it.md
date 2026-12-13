# Interni, finestre e porte

## Uscire guardando la strada

Nel nostro progetto puoi già verificare il passaggio con [Doorway Yard](../tests/fixtures/doorway_yard.tscn) e [Doorway Room](../tests/fixtures/doorway_room.tscn). Sono due scene di prova con un pavimento e un pannello al posto del modello della porta.

1. Apri **Doorway Yard** nell'editor e premi **F6**. Guarda il pannello e premi **E**.
2. All'arrivo la porta resta alle tue spalle. Girati, guardala e premi di nuovo **E**.
3. All'esterno la visuale è orizzontale e rivolta verso il cortile. La porta è dietro di te. Le due scene usano assi diversi, quindi girare la camera di 180° rispetto alla posa della stanza darebbe un risultato sbagliato.

### Collegare una coppia di porte

- Aggiungi un'istanza di [Doorway](../scenes/world/doorway.tscn) per lato. Posiziona l'origine ai piedi della porta. Il prefab contiene il corpo di collisione e il marker. Aggiungi il modello visibile e adatta la collisione al vano. Se un muro o un altro collider copre la porta, il raggio si ferma sul primo ostacolo.
- Sposta il marker **Arrival** dove devono atterrare i piedi, sul lato calpestabile, con spazio libero per la capsula del giocatore. Nell'istanza salvata è a 1,2 m dalla soglia e 5 cm sopra il suolo. Orienta il suo asse locale `−Z` verso la strada sul lato esterno e verso la stanza sul lato interno. Puoi ruotare l'intera istanza.
- **Stesso livello** — lascia vuoto **Destination Scene** e assegna a **Destination Door** l'altra porta, con percorso relativo alla porta corrente. Per due porte sorelle un esempio è `../PortaCortile`. Configura anche il ritorno.
- **Scene distinte** — indica il file `.tscn` in **Destination Scene** e il percorso della porta rispetto alla radice della scena di arrivo in **Destination Door**, per esempio `Casa/PortaIngresso`. Ogni scena deve contenere il [Player](../scenes/player/player.tscn) come figlio diretto della radice, con nome `Player`. Il caricamento usa la versione salvata. Lo stato temporaneo della scena abbandonata, inclusi orologio e meteo in corso, non viene trasferito automaticamente.

[L'esploratore](../scripts/player/first_person_explorer.gd) usa l'azione `explorer_use_door`, inizialmente associata a **E**. Con il mouse catturato, guarda la porta da una distanza massima di **Door Reach** (2,5 m di default). [Doorway](../scripts/world/doorway.gd) controlla la destinazione prima del passaggio. Un marker al centro della soglia è invalido. Se il marker punta verso la porta, la direzione orizzontale dalla soglia al marker corregge l'orientamento. Il passaggio azzera inclinazione, movimento del mouse in attesa, velocità e interpolazione della posa precedente.

Il [test](../tests/doorway_transition.gd) usa i due livelli di prova e controlla anche collegamenti mancanti, distanza, marker invertito e porta con genitore ruotato. Dalla radice del progetto di gioco puoi avviarlo in PowerShell.

```powershell
& ..\DreadEngine.exe --headless --path . --script res://tests/doorway_transition.gd
```

In modalità grafica, togliendo `--headless`, il test invia la pressione di **E** al viewport. In modalità headless verifica il binding e chiama direttamente il percorso di interazione fisica perché il display virtuale non cattura il mouse.

## Cosa fa Skyrim

Queste osservazioni derivano dai record del solo `Skyrim.esm` locale di Skyrim Special Edition. Le espansioni e le mod possono modificarli. Le condizioni sono state interpretate attraverso lo [schema xEdit](https://github.com/TES5Edit/TES5Edit/blob/dev-4.1.6/Core/wbDefinitionsTES5.pas#L254) e la voce [IsInInterior](https://github.com/TES5Edit/TES5Edit/blob/dev-4.1.6/Core/wbDefinitionsTES5.pas#L376).

**Porte.** I riferimenti di Breezehome `000166A9` e `0001A6F9` si richiamano a vicenda. Ciascun [XTEL](https://github.com/TES5Edit/TES5Edit/blob/dev-4.1.6/Core/wbDefinitionsTES5.pas#L9478) contiene l'altra porta con posizione e rotazione di arrivo. Nel Creation Kit si orienta la freccia del marker verso il luogo in cui si entra, lasciando la porta alle spalle. [Guida illustrata al collegamento delle celle](https://skyrimromance.com/wp-content/uploads/2019/12/How_to_Connect_Interior_and_Exterior_Cells_with_Doors.pdf#page=3)

**Pioggia e tuoni.** Una cella può indicare uno spazio acustico per l'ambiente e il riverbero. Breezehome usa `IntRoomWoodMediumAcousticSpace`. Anche i singoli suoni possono avere condizioni. Nel Weather `SkyrimStormRain` la pioggia forte e il tuono distante richiedono `IsInInterior = 0`. Il tuono richiede anche `IsRaining = 1`. In `FalkreathLodsHouse` esiste una sorgente di pioggia interna dedicata, `000823C0`, il cui descriptor `AMBWeatherRainInteriorLPSD` verifica `IsRaining = 1`. La presenza del marker non garantisce di udire la pioggia in tutte le case. [Audit audio del Kit](../CreationKit/docs/skyrim-audio-audit.md#acoustic-space-e-riverbero) · [Esempio di mod che amplia l'audio degli interni](https://www.nexusmods.com/skyrimspecialedition/mods/146004)

**Finestre.** Molte case con caricamento separato usano geometria e illuminazione dedicate. Hjerim usa il pezzo di parete `WHIntWoodWallWindow01` e il negozio di Belethor usa la luce `WRWindowFill`. Una finestra luminosa può quindi suggerire la luce esterna senza renderizzare la strada. Una vista prospettica del mondo oltre il vetro richiede un trattamento ulteriore, come quello illustrato da [Windowsill](https://www.nexusmods.com/skyrimspecialedition/mods/199240). Non ho misurato la resa visiva o sonora di ciascuna casa durante il gioco.

## Audio e finestre nel nostro progetto

In un edificio con interni ed esterni nello stesso mondo, usa i collider di pareti e tetto e configura **Dynamic Sky → Shared Weather Effects → Weather Audio → Weather Audio Settings → Sound Occlusion** per attenuazione e filtro al chiuso. Assicurati che la maschera delle sonde includa i collider. Il tuono considera il tragitto acustico dal fulmine. [Impostazioni meteo e audio](dynamic_sky.md#author-effects-on-the-main-rig)

Per una finestra o un'apertura aggiungi [Weather Audio Portal](../addons/dynamic_sky/audio/weather_audio_portal.tscn). Aumenta **Global Openness** da zero per consentire il passaggio del suono di pioggia e neve. **Directional Openness** regola il contributo direzionale del vento. Verifica prima da vicino e poi dietro una parete che blocca il segmento fra la sorgente e l'ascoltatore.

Quel marker agisce sull'audio dello stesso mondo 3D. Una scena separata deve ricevere autonomamente le condizioni esterne per ricreare l'audio del temporale. Per una finestra con visuale reale sulla strada, la soluzione più semplice è mantenere interno ed esterno nella stessa scena e realizzare un'apertura nella geometria. Per un ambiente caricato separatamente si può usare una finestra illuminata e modulare la luce in base all'ora.
