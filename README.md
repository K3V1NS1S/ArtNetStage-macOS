# ArtNet Stage 3.0 — nodo Art-Net virtuale + visualizzatore 3D per macOS

App nativa **macOS 13+** (Swift 5.9, SwiftUI MVVM, SceneKit, BSD sockets) che si comporta come una centralina Art-Net
collegata al Mac e mostra in tempo reale, in 3D, ciò che QLab, QLC+, Lightkey & co. inviano.

> **Nota onesta:** il codice è stato scritto senza poterlo compilare in Xcode (ambiente senza macOS).
> Se Xcode segnala errori o warning bloccanti al primo build, incollali nella chat e li correggo.

## Architettura

```
ArtNetStage/
├── ArtNetStageApp.swift        @main, finestra e iniezione degli environment object
├── AppViewModel.swift          coordinatore MVVM: server ↔ patch ↔ scena 3D ↔ palco/oggetti/scene salvate
├── ContentView.swift           UI: scena 3D a tutta finestra + pannello in vetro a sezioni (Rete/Catena/Luci/Palco/DMX), pillola viste, luminosità
├── ArtNetStage.entitlements    App Sandbox DISABILITATO
├── Models/
│   ├── FixtureModels.swift     FixtureProfile, ChannelRole, ColorWheelSlot, PixelConfig, PatchedFixture
│   ├── FixturePresets.swift    3 preset: PAR RGBW 8ch · Moving Head Beam 12ch · Barra LED 10 pixel
│   ├── PatchManager.swift      libreria JSON, patch/daisy-chain, auto-patch, conflitti, ancoraggio alle americane
│   ├── StageModels.swift       StageConfig (con colore americane), StageObject, CameraSnapshot
│   ├── SceneModel.swift        palco + oggetti 3D + selezione condivisa (selectedEntityID)
│   └── ProjectFile.swift       formato del file .artnetstage, versione app (AppInfo)
├── Network/
│   ├── ArtNetServer.swift      socket UDP 6454 (SO_REUSEADDR + SO_REUSEPORT), ArtPoll/ArtPollReply, ArtDmx, statistiche
│   ├── ArtNetPackets.swift     parsing ArtDmx/ArtPoll, costruzione ArtPollReply (239 byte)
│   ├── DMXStore.swift          buffer DMX thread-safe per Port-Address a 15 bit
│   └── NetworkInterfaces.swift getifaddrs + SystemConfiguration, alias IP via osascript/ifconfig
├── Stage/
│   ├── StageScene.swift        rig camera pivot→pitch→camera, palco dinamico, hitTest, loop a 60 fps
│   ├── FixtureRenderer.swift   coni additivi, SCNLight spot, pan/tilt, modalità colore (ruota/RGB/RGBW), strobo in Hz, gobo, prisma, pixel
│   ├── StageObjectRenderer.swift parallelepipedi e manichini (materiale blinn, castsShadow)
│   ├── GoboMask.swift          maschere gobo (PNG incorporati): immagine per SCNLight.gobo, macchia a terra, fascio di raggi; importatore JPG/PNG
│   ├── SceneHelpers.swift      linee, contorno di selezione, materiali
│   └── StageSceneView.swift    NSViewRepresentable + mouse/trackpad (orbita, pan, zoom, click per selezionare)
└── Views/
    ├── NetworkPanelView.swift  interfacce, IP, Net/SubNet, alias IP
    ├── PatchView.swift         patch, cavi daisy-chain, conflitti, mappa universi, posizione 3D
    ├── FixtureBuilderView.swift editor profili, mappatura canali, pixel, import/export JSON
    ├── FixtureOpticsEditors.swift modalità colore, strobo (Hz), gobo con NSOpenPanel, prisma radiale
    ├── StagePanelView.swift    dimensioni palco/americane, oggetti 3D, elenco unico degli elementi in scena
    └── DMXMonitorView.swift    sniffer: Hz, universi attivi, griglia live 1–512
```

## Vista 3D, palco e oggetti

* **Camera:** rig personalizzato `pivot (yaw, Y) → pitch (X) → camera (zoom)`, senza `allowsCameraControl`, quindi niente rollio e palco sempre in basso.
  Il nodo pitch è limitato a ±85° (`StageController.pitchLimit`); finché `allowCameraBelowStage = false` la camera non scende sotto il piano del palco.
* **Controlli:** trascina col tasto sinistro = orbita · tasto destro o ⇧/⌥ + trascina = pan sul piano del palco · rotellina, scroll a due dita o pizzico = zoom · click = seleziona · doppio click = vista 3/4.
* **Viste:** Frontale, Laterale, Superiore (pitch 85°), 3/4, animate con `SCNTransaction` (0,9 s).
* **Palco:** larghezza, profondità, altezza della base, altezza delle americane e «Mostra americane» si applicano in tempo reale. La Y delle luci è misurata dal piano del palco:
  le luci a terra seguono la base, quelle su americana restano agganciate quando cambi altezza o profondità.
* **Oggetti 3D:** parallelepipedi e manichini con posizione (X, Y, Z), dimensioni, rotazione e colore. Materiale `.blinn` e `castsShadow = true`: i fasci (una `SCNLight` spot per fixture) li illuminano e proiettano ombra.
  «Ombre dei fasci» nel pannello Palco si può disattivare se la scena rallenta con molte luci.
* **Selezione:** un solo stato, `SceneModel.selectedEntityID`, condiviso da elenchi e vista 3D. Click su una fixture o un oggetto nella scena = selezione, riga evidenziata nell'elenco e pannello giusto aperto;
  selezionando dall'elenco, l'elemento viene evidenziato nella scena con un contorno ciano.
* **Colore delle americane:** `ColorPicker` nel pannello Palco (con scorciatoie Nero / Alluminio). Aggiorna in tempo reale il materiale di tutta la struttura e viene salvato con la scena.

## Scene come file `.artnetstage`

Le scene non sono più preset interni: si salvano e si aprono come file veri sul Mac, con i pannelli nativi di macOS.

| Azione | Menu File | Scorciatoia | Toolbar |
|---|---|---|---|
| Apri scena… | File ▸ Apri scena… | ⌘O | cartella |
| Salva scena | File ▸ Salva scena | ⌘S | freccia in giù |
| Salva con nome… | File ▸ Salva con nome… | ⇧⌘S | freccia in giù con quadrato |

* Il primo ⌘S su una scena nuova apre «Salva con nome». Il titolo della finestra mostra il nome del file e «modificato» se ci sono modifiche non salvate; aprendo un altro file l'app chiede se salvare.
* Il file è JSON leggibile e contiene: dimensioni di palco e americane **e colore**, tutte le fixture patchate (profilo, universo, indirizzo e canali DMX, posizione, montaggio), la libreria fixture,
  tutti gli oggetti 3D (parallelepipedi e manichini con posizione, dimensioni, rotazione, colore), Net/SubNet e nome del nodo Art-Net, inquadratura della camera.
* Aprendo un file, la libreria fixture dell'app viene **unita** a quella del file (stesso id = versione del file); i profili che hai solo nell'app restano.
* Doppio click su un `.artnetstage` nel Finder apre l'app (grazie ai tipi di documento in `Info.plist`).
* Resta un salvataggio automatico dell'ultimo stato di lavoro in `~/Library/Application Support/ArtNetStage/` (`patch.json`, `library.json`, `scene.json`) solo per riaprire l'app dove l'avevi lasciata: non sostituisce il salvataggio su file.

## Novità della 1.2 — ottica delle fixture

Tutto si configura nel pannello **Luci** (Fixture Builder) e vale per le luci già patchate con quel profilo.

**Modalità colore** (sezione «Colore del fascio»): `Ruota Colori`, `RGB` o `RGBW`.
* *RGB / RGBW:* il colore segue direttamente i canali (nessuna transizione). In RGBW il bianco si somma a R, G, B.
* *Ruota Colori:* ogni slot associa un intervallo DMX (0–255) a un colore. L'ordine fisico degli slot sulla ruota è quello dei valori DMX crescenti.
  Passando da uno slot a uno **non adiacente** la ruota ruota davvero (14 slot/s, al massimo 0,7 s per il transito completo) e il fascio mostra brevemente i colori intermedi;
  tra due slot la finestra mostra una miscela dei due. Un valore DMX fuori da ogni intervallo lascia la ruota dov'è.
* I profili della 1.1 si aprono senza perdere nulla: la modalità viene dedotta dai canali (RGB/RGBW se ci sono, altrimenti ruota).

**Strobo in Hz** (sezione «Strobo»): frequenza massima a DMX 255 per ogni profilo, da 0,5 a 60 Hz (default 16; preset 20 Hz). DMX 0–9 = aperto, DMX 10 = 1 Hz, poi crescita lineare fino al massimo.
Il lampeggio è integrato sull'intervallo di ogni frame: a frequenze vicine al refresh dello schermo vedi l'ampiezza reale invece di flash persi; il limite fisico resta la frequenza del monitor.

**Gobo personalizzati** (ruolo canale `Gobo`, sezione «Gobo»):
* Aggiungi quanti intervalli DMX vuoi e, per ciascuno, scegli con il pannello di apertura file (`NSOpenPanel`) un'immagine **JPG o PNG quadrata in bianco e nero**: bianco = passa la luce, nero = la blocca.
  Un'immagine non quadrata viene ritagliata al centro; viene ridotta a 256×256 in scala di grigi (le zone trasparenti contano come nere). Un intervallo senza immagine è «aperto».
* La maschera sagoma il fascio in quattro punti: `SCNLight.gobo` (illumina davvero oggetti e palco), la macchia sul pavimento, il cono visibile (diventa un fascio di raggi che passa solo dove la maschera è chiara) e, con il prisma, ogni sotto-fascio.
* Le immagini sono **incorporate nel profilo come PNG in base64**: finiscono dentro i file `.artnetstage` (fixture e libreria) e nell'autosave, senza dipendere dai file originali.

**Prisma radiale** (ruolo canale `Prisma`, sezione «Prisma radiale»):
* Numero di facce da 2 a 24 (menu con 3, 4, 5, 6, 8, 12, 18, 24 più un contatore), valore DMX da cui il prisma è inserito (default 1), **soglia di rotazione** 0–255 e velocità a DMX 255 in giri/min.
* Prisma inserito: il fascio si duplica in N sotto-fasci a corona attorno all'asse ottico (ognuno con il suo cono e la sua macchia a terra). Fino alla soglia il prisma resta fermo; oltre ruota in modo continuo
  con velocità **proporzionale** a (valore − soglia) / (255 − soglia).
* Per non moltiplicare le luci di scena resta **una sola** `SCNLight` per fixture: con il prisma si allarga per coprire la corona e perde il gobo (che resta su coni e macchie).

**File:** il formato `.artnetstage` passa alla versione 2. La 1.2 apre ancora i file della 1.1; la 1.1 rifiuta quelli della 1.2 con un messaggio chiaro.
Il preset «Moving Head Beam 12ch» ora usa i ruoli `Gobo` e `Prisma` e la modalità ruota; se avevi già una libreria salvata dalla 1.1 i due canali vengono promossi in automatico.
Gobo e prisma non si applicano alle barre LED multi-pixel.

## Novità della 2.3

* **Gumball fluido anche per le luci.** Nel codice non c'era alcun arrotondamento delle coordinate delle fixture: lo spostamento e la rotazione scrivono il valore esatto
  del cursore. Ho alleggerito il percorso del trascinamento: una sola scrittura del modello per evento, confronto per uguaglianza (invece dell'hash dell'intero profilo,
  gobo inclusi) per decidere se ricostruire il modello 3D della luce, nessuna riconfigurazione del nodo Art-Net a ogni passo e nessun confronto della cronologia mentre si trascina.
* **Snap solo con Shift.** Senza tasti il movimento del Gumball è sempre continuo; tenendo premuto **Shift** lo spostamento va a passi di 10 cm e la rotazione a passi di 15°
  (valutato a ogni movimento del mouse, quindi si può premere o rilasciare Shift anche durante il trascinamento). Il pan con ⇧ resta valido fuori dal Gumball; il suggerimento in basso dice «Shift = a passi».
* **Pulsante «Orto».** Nella pillola delle viste: con Orto attivo, Frontale / Laterale / Superiore usano la proiezione ortogonale con `orthographicScale = distanza × tan(FOV/2)`,
  cioè la stessa inquadratura della prospettiva; rotellina e pizzico cambiano la scala. 3/4, Manichino (POV) o Orto spento tornano in prospettiva.
* **Stato del file.** Accanto al nome del file nel footer: «Modificato» (ambra) appena cambia qualcosa (scena, luci, canali DMX, profili, Net/SubNet, impostazioni), «Salvato» (verde) dopo il salvataggio
  o l'apertura di un file senza modifiche successive. Una scena nuova e intatta non mostra nulla.

## Novità della 2.2

* **Pubblico rimosso.** La folla della 2.1 (e la figura fantasma al centro del palco) non c'è più, né nella scena né nella scheda Palco né nei dati salvati.
  I file `.artnetstage` salvati con la 2.1 si aprono normalmente: la chiave `showCrowd` viene ignorata.
* **Barra delle viste.** I pulsanti Frontale, Laterale, Superiore, 3/4 e Manichino hanno larghezza naturale su una sola riga (`fixedSize` + `lineLimit(1)`):
  non si comprimono più quando compare la vista Manichino. Selettore del manichino e slider FOV stanno su una seconda riga sotto la pillola.
* **Manichino con faccia.** La testa ha una visiera scura e un naso arancione sul lato frontale. Con rotazione Y = 0 il manichino guarda **verso il pubblico**
  (lato +Z, dove c'è la scritta «PUBBLICO»); ruotandolo con il Gumball o con il campo Yaw la faccia segue.
* **Vista Manichino (POV) corretta.** La camera sta all'altezza degli occhi, davanti alla faccia, e guarda esattamente dove guarda il manichino
  (di default verso il pubblico), seguendo le sue rotazioni anche in tempo reale. Trascinando nella vista ci si guarda intorno.
* **Annulla / Ripristina.** ⌘Z e ⇧⌘Z (menu Modifica ▸ Annulla / Ripristina) su: posizione, rotazione e dimensioni di fixture e oggetti (campi numerici e
  trascinamento del Gumball: un passo per trascinamento, chiuso al rilascio del mouse), aggiunta / eliminazione / duplicazione di luci, stativi e oggetti,
  profili (canali DMX, ruota colori, gobo, prisma, strobo), palco (misure, colori di americane e piano, luminosità), luminosità di scena e luci, Net/SubNet.
  Le raffiche di modifiche (slider, digitazione) si fondono in un solo passo. Con il cursore in un campo di testo, ⌘Z annulla prima la digitazione.
  Aprire un file azzera la cronologia (fino a 200 passi, non salvati nel file). Non sono annullabili le azioni di sistema (alias IP) e i valori DMX di prova.

## Novità della 2.1

* **Sfondo unico a tutta finestra.** Un solo sfondo continuo, scuro e atmosferico, tinto dal colore della sezione (Rete, Catena, Luci, Palco, DMX).
  La scena 3D ha sfondo trasparente (anche il suolo non disegna colore), quindi dietro al palco si vede lo stesso sfondo della finestra.
  Il pannello di sinistra poggia direttamente sullo sfondo, senza riquadro; lo separa dalla viewport solo una sottile barra verticale traslucida,
  trascinabile (si illumina al passaggio del mouse).
* **Palco centrato nella zona libera.** La vista 3D occupa solo l'area a destra della barra: il centro ottico della camera coincide quindi con il centro
  dello spazio visibile e si aggiorna da solo quando ridimensioni il pannello (Gumball e selezione restano precisi).
* **Blackout UI.** Il pulsante con la luna (in alto a destra) porta lo sfondo di tutta la finestra a nero puro #000000; pannelli, card e controlli in vetro restano com'erano. Lo stato viene ricordato.
* **Scheda «Catena».** «Collegamenti» (2.0) → **Catena**, anche nei titoli interni.
* **Vista Manichino (POV).** Accanto a Frontale / Laterale / Superiore / 3/4 c'è «Manichino»: la camera si porta all'altezza degli occhi del manichino
  selezionato (o del primo) guardando nella sua direzione frontale (−Z ruotato dallo yaw: per default verso il palco). Trascina per guardarti intorno;
  se ci sono più manichini compare un menu per sceglierli; lo slider **Campo visivo** va da 35° (tele) a 110° (grandangolo) e agisce in tempo reale su `SCNCamera.fieldOfView`
  (orizzontale). Se sposti o ruoti il manichino con il Gumball, la vista lo segue. In POV pan e zoom sono disattivati.
* **Folla** (rimossa nella 2.2, vedi sotto).

## Novità della 2.0 — nuova interfaccia

Solo grafica: rendering 3D, motore Art-Net, Gumball, file `.artnetstage` e generazione dell'icona sono invariati.

* **Finestra unificata.** Niente barra del titolo: la scena 3D occupa tutta la finestra e il pannello dei controlli è una lastra di vetro
  satinato traslucido (`NSVisualEffectView`) appoggiata sopra. Apri/Salva/Salva con nome sono nell'intestazione del pannello
  (restano anche nel menu File con ⌘O, ⌘S, ⇧⌘S). La finestra si sposta trascinando l'intestazione.
* **Ridimensionamento.** Trascina la maniglia sottile sul bordo destro del pannello (si illumina al passaggio del mouse); la larghezza viene ricordata.
* **Vetro su tutta la UI.** Badge Art-Net, pillola delle viste, pannello Luminosità e suggerimenti usano lo stesso vetro (angoli continui, bordo bianco al 12%, ombre morbide).
* **Schede.** «Patch» diventa **Catena** (dalla 2.1; nella 2.0 si chiamava «Collegamenti») e «Fixture» diventa **Luci**. La barra a pillole (animata) assegna a ogni scheda un colore:
  Rete ciano/blu, Catena verde smeraldo/acquamarina, Luci magenta/viola, Palco ambra/arancio, DMX indaco.
  Il colore tinge il vetro del pannello, le card, i pulsanti, le selezioni e gli slider.
* **Card e controlli.** Ogni riquadro è una card in vetro (`cornerRadius: 14`, continuo); pulsanti e campi numerici hanno uno stile dedicato con cifre tabulari.
* Il nuovo `Theme.swift` raccoglie colori delle sezioni, vetro, stili e maniglia.

## Novità della 1.5

* **Strobo a intervalli DMX proporzionali alla frequenza.** Nel riquadro «Strobo» del Fixture Builder il canale ha due intervalli (0–255):
  **Strobo spento** (predefinito 0–9: shutter aperto, fascio fisso) e **Strobo attivo** (predefinito 10–255). Nell'intervallo attivo la
  frequenza cresce linearmente col valore DMX, da 1 Hz all'inizio fino alla frequenza massima (Hz) impostata per la fixture alla fine.
  Se un valore cade in entrambi gli intervalli vale «spento»; fuori da «attivo» il fascio resta fisso.
* **File `.artnetstage`.** Intervalli e frequenza massima vengono salvati; i file precedenti si aprono con i valori predefiniti
  (identici al comportamento della 1.4). Il formato resta il 3.

## Novità della 1.4

* **Prisma a 3 intervalli DMX.** Nel Fixture Builder, riquadro «Prisma radiale», il canale Prisma ha tre intervalli configurabili (0–255):
  **Spento** (es. 0–9: fascio singolo), **Attivo fisso** (es. 10–127: N sotto-fasci a corona, senza rotazione) e **Rotazione**
  (es. 128–255: la corona ruota attorno all'asse ottico; la velocità cresce linearmente da «inizio rotazione» a «fine rotazione», in giri/min).
  Se gli intervalli si sovrappongono vale l'ordine Spento → Rotazione → Fisso; i valori fuori da ogni intervallo lasciano il prisma spento.
  I profili 1.2/1.3 (soglia singola) vengono convertiti automaticamente in tre intervalli equivalenti.
* **Piano del palco.** In «Dimensioni del palco» trovi il colore del piano (ColorPicker) e lo slider «Luminosità piano» (0–150%),
  indipendenti dallo slider «Elementi scena». Il pulsante «Standard» ripristina colore e luminosità predefiniti.
* **File `.artnetstage`.** Gli intervalli del prisma e colore/luminosità del piano vengono salvati e caricati; i file 1.3 si aprono con i
  valori convertiti o predefiniti. Il formato resta il 3.

## Novità della 1.3

**Barra LED** (Fixture Builder ▸ tipologia «Barra LED Multi-Pixel»)
* *Tipo di barra:* `Non motorizzata` (fissa) oppure `Motorizzata`: il canale **Tilt** viene aggiunto come primo canale e inclina l'intera barra attorno al proprio asse longitudinale (escursione regolabile).
* *LED:* menu 4 / 8 / 10 / 12 / 16 / 20 / 24 / 32 più un contatore fino a 170; modalità **RGB** (3 canali per LED) o **RGBW** (4), valida per barre fisse e motorizzate.
* *Dimensioni:* lunghezza, altezza e spessore si regolano per ogni luce nella Patch (campi numerici + scala %); il passo dei LED si adatta alla lunghezza.
* *Pixel mapper:* mappa grafica con i LED numerati e i canali in sequenza (nel Builder è la mappa della sola assegnazione; nella Patch, per la luce selezionata, mostra i valori DMX reali).
  Click su un LED = lo accende/spegne con il colore di prova scelto: nel 3D si accende **solo quel segmento**, con il suo cono.

**PAR LED e Wall Wash**
* Forma del corpo `Tondo` (cilindrico) o `Rettangolare`. Modalità colore **RGB / RGBW** per PAR e Wall Wash (niente ruota colori: è dei proiettori a testa mobile).
* Nuovi preset in libreria: «Wall Wash RGBW 7ch», «Barra LED motorizzata 8 pixel RGBW» e «Macchina del Fumo 1ch» (aggiunti una sola volta alla libreria già esistente).
* **Dimensioni 3D** per teste mobili, PAR, Wall Wash, barre e macchina del fumo: larghezza / altezza / profondità e scala uniforme, in Patch ▸ luce selezionata. Salvate per ogni luce.

**Stativi / cavalletti** (pannello Palco ▸ Oggetti 3D ▸ «Stativo / Cavalletto luci»)
* Tre varianti: `Singolo` (1 attacco), `T-Bar 2 posti`, `T-Bar 4 posti`. Altezza asta (estensione), larghezza della barra superiore e ingombro della base a treppiede regolabili.
* Le luci si agganciano ai punti di montaggio dal pannello dello stativo («Attacchi per le luci») o dalla Patch («Aggancia a»). Una luce agganciata segue lo stativo se lo sposti, lo ruoti o ne cambi altezza/larghezza; spostarla a mano la stacca.

**Occlusione dei fasci:** per ogni fascio (e per ogni LED della barra, e per ogni sotto-fascio del prisma) si esegue un raycast `hitTestWithSegment` lungo l'asse contro oggetti, manichini e stativi, più un'intersezione analitica con pedana e suolo.
Il cono viene troncato alla distanza dell'impatto e sulla superficie colpita compare la macchia di luce (orientata secondo la normale). Il fascio non prosegue oltre.

**Macchina del fumo:** tipologia «Macchina del Fumo» con canale ruolo `Fumo` (0 = spenta, 255 = emissione massima). Nel 3D è un solo `SCNParticleSystem` con sprite sfumati (≈ 16 particelle/s al massimo, nessun calcolo volumetrico).
Nella Patch c'è uno slider di prova.

**Gumball 3D:** con un elemento selezionato (oggetti, manichino, stativi, luci) compare al suo centro: frecce **X rosso, Y verde (verticale), Z blu** per spostare e tre archi per ruotare, sempre visibili e cliccabili anche dietro l'oggetto.
* Click su una freccia/arco: l'orbita della camera si blocca e il trascinamento è vincolato a quell'asse; il movimento del cursore viene proiettato sull'asse 3D. I campi numerici della sidebar si aggiornano in tempo reale.
  Al rilascio i controlli della camera tornano normali. Con **⌃** premuto: passi di 5 cm / 5°.
* Archi: **verde** = orientamento base (yaw); **rosso** = inclinazione dell'oggetto / Tilt di una luce; **blu** = rollio dell'oggetto / Pan di una luce. Gli stativi e la macchina del fumo ruotano solo sul verde.

**Luminosità** (pannello in basso a sinistra nella vista 3D, salvata nella scena)
* *Elementi scena* (0–100 %): luce ambiente + materiali senza illuminazione (pedana, bagliore delle americane, scritta). Aiuta a distinguere palco, stativi, parallelepipedi e manichini anche al buio. **Lo sfondo resta sempre nero (`NSColor.black`).**
* *Luci (master)* (0–200 %): moltiplicatore sull'intensità delle `SCNLight` delle fixture e sulla luminosità dei coni e delle macchie; non tocca la luce ambiente.

**File:** il formato `.artnetstage` passa alla versione **3** (dimensioni, forma, barre motorizzate, stativi con aggancio, fumo, inclinazione/rollio degli oggetti, posizioni e rotazioni da Gumball, i due livelli di luminosità).
La 1.3 apre ancora i formati 1 e 2; le versioni precedenti rifiutano i file di formato 3 con un messaggio chiaro.

## Versione

La versione è **4.2** (build 18): `CFBundleShortVersionString` in `Info.plist`, `AppInfo.version` nel codice (footer della sidebar e voce «Informazioni su ArtNet Stage»).
Il pacchetto non contiene un `project.pbxproj`: il progetto Xcode lo crei tu seguendo i passi sotto. Se usi Xcode imposta **Target ▸ General ▸ Version = 1.3** e **Build = 4**
(equivale a `MARKETING_VERSION = 4.2`) e usa `Info.plist` come file Info del target, così il tipo `.artnetstage` risulta registrato.
Con `build_app.sh` non serve fare nulla: copia `Info.plist` nel bundle e vi imposta `CFBundleShortVersionString = 4.2` e `CFBundleVersion = 18`
(le variabili `APP_VERSION` e `APP_BUILD` in cima allo script: cambiale insieme a `AppInfo` quando alzi la versione).

## Icona dell'app

Metti nella cartella principale del repository, accanto a `build_app.sh`, un file **`AppIcon.png`** quadrato (consigliato **1024×1024**, con trasparenza se vuoi).
Durante la compilazione `build_app.sh` lo converte da solo, con gli strumenti di macOS `sips` e `iconutil`, in `AppIcon.icns` (10 dimensioni da 16 a 1024 px, come richiede un `.iconset`),
lo copia in `ArtNetStage.app/Contents/Resources/` e imposta `CFBundleIconFile = AppIcon` nell'`Info.plist` del bundle.
Non serve installare nulla: `sips` e `iconutil` sono inclusi in macOS e nei runner GitHub `macos-latest`, quindi funziona anche con il workflow `github/build.yml`
(basta che `AppIcon.png` sia stato caricato nel repository).

* Se `AppIcon.png` manca, non è quadrato o la conversione fallisce, la build **non si ferma**: lo script scrive un avviso e crea l'app con l'icona generica.
* Per cambiare icona basta sostituire `AppIcon.png` e rilanciare la build. Se il Finder mostra ancora la vecchia, riavvia il Finder (`killall Finder`).
* Con un progetto Xcode l'icona si gestisce invece dall'asset catalog (**AppIcon** in `Assets.xcassets`): lo script non serve in quel caso.

## Senza Xcode (consigliato se hai poco spazio)

Basta il pacchetto **Command Line Tools** di Apple (compilatore Swift + SDK di macOS, già con SwiftUI e SceneKit): occupa
una frazione di Xcode, che pesa decine di GB.

1. Apri il Terminale e lancia `xcode-select --install`, poi conferma nella finestra che appare (mostra la dimensione del download).
   Se i Command Line Tools sono già presenti il comando lo segnala.
2. Decomprimi `ArtNetStage.zip`, poi nel Terminale: `cd` nella cartella decompressa (quella con `build_app.sh`).
3. Lancia `bash build_app.sh`. Compila e crea `ArtNetStage.app` (con l'icona, se c'è `AppIcon.png`; firma ad-hoc, senza sandbox), poi la avvia.
4. Alla prima esecuzione consenti l'accesso alla rete locale. L'app compilata in locale non viene bloccata da Gatekeeper.
5. Per riaprirla in futuro: `open ArtNetStage.app` (o doppio clic). Se modifichi il codice, rilancia `bash build_app.sh`.

Per recuperare spazio in seguito: elimina la cartella `ArtNetStage.app` e, se non ti servono più i Command Line Tools,
`sudo rm -rf /Library/Developer/CommandLineTools`.

La sezione seguente serve solo se usi Xcode: con lo script, sandbox disattivata e descrizione del permesso rete
locale sono già gestite (resta solo da consentire l'accesso alla prima esecuzione).

## Guida rapida all'avvio (con Xcode)

### 1. Creare il progetto in Xcode
1. **File ▸ New ▸ Project ▸ macOS ▸ App**. Nome `ArtNetStage`, Interface **SwiftUI**, Language **Swift**.
2. Elimina i file generati `ArtNetStageApp.swift` e `ContentView.swift`.
3. Trascina nel progetto l'intera cartella `ArtNetStage/` di questo pacchetto (spunta *Copy items if needed* e *Create groups*, target `ArtNetStage` selezionato).
4. **Target ▸ General ▸ Minimum Deployments:** macOS **13.0**.

### 2. Disabilitare l'App Sandbox
1. **Target ▸ Signing & Capabilities**: se compare la capability **App Sandbox**, rimuovila con il cestino (✕).
2. **Build Settings ▸ Code Signing Entitlements** → `ArtNetStage/ArtNetStage.entitlements` (il file ha `com.apple.security.app-sandbox = false`).
3. Lascia *Hardened Runtime* attivo se vuoi, non interferisce.

### 3. Info.plist, versione e permesso rete locale
**Build Settings ▸ Info.plist File** → `Info.plist` (quello incluso nel pacchetto, già con versione 2.3, tipo `.artnetstage` e `NSLocalNetworkUsageDescription`).
In alternativa aggiungi a mano le chiavi nella scheda **Info** del target. Alla prima esecuzione consenti l'accesso alla rete locale.

### 4. Primo avvio
Premi **⌘R**. Al primo avvio l'app carica una patch dimostrativa (4 PAR, 4 teste mobili, 1 barra) e mette il nodo in ascolto
su UDP 6454. Nel pannello **DMX** premi **Accendi tutto** per verificare subito la scena senza software esterno.

### 5. Collegare il software mittente (stesso Mac)
Le voci esatte cambiano tra versioni; in generale:

| Software | Impostazione |
|---|---|
| **QLab** | *Settings ▸ Lighting*: aggiungi un Lighting Network di tipo **Art-Net**, destinazione **127.0.0.1** (unicast) oppure l'IP scelto qui. |
| **QLC+** | *Inputs/Outputs ▸ Universe ▸ Art-Net*: scegli l'interfaccia, in uscita spunta **Unicast** con IP `127.0.0.1` (o broadcast). |
| **Lightkey** | *Preferences ▸ Output ▸ Art-Net*: indirizzo di destinazione `127.0.0.1` o broadcast. |

* **Universi:** nel software mittente usa gli stessi universi della patch (U0 = universo Art-Net 0 con Net 0 / SubNet 0).
  Alcuni programmi numerano da 1: se non vedi nulla, prova a scalare di uno (guarda il pannello **DMX** per vedere quale universo arriva).
* **ArtPoll:** se il programma fa discovery, il Mac comparirà come nodo «ArtNet Stage» con gli universi della patch.
* **Rete fisica / altro computer:** scegli l'interfaccia Ethernet nel pannello **Rete**; con **Aggiungi alias…** puoi dare al Mac un IP tipo `2.0.0.2`
  (netmask `255.0.0.0`) anche senza switch collegato.

### Risoluzione problemi
* **«Porta 6454 occupata»:** un altro programma ha aperto la porta senza `SO_REUSEPORT`. Chiudilo, oppure avvia ArtNet Stage prima di lui.
  Se più processi condividono la porta, il **broadcast** arriva a tutti, mentre l'**unicast** viene consegnato a uno solo (tipicamente l'ultimo che ha fatto bind): usa il broadcast o chiudi i programmi che non servono.
* **L'alias IP non funziona senza cavo:** `ifconfig alias` su un'interfaccia senza link dipende dall'adattatore; il metodo più robusto è usare **lo0 (Loopback)** come interfaccia dell'alias, oppure `127.0.0.1`.
  Gli alias spariscono al riavvio.
* **Nessun dato ma i pacchetti partono:** controlla il firewall di macOS (consenti connessioni in entrata per l'app) e che mittente e nodo usino lo stesso Net/SubNet/Universe.
* **Luci spente anche con dati in arrivo:** come su una fixture reale, il canale **Dimmer** deve essere > 0 (nelle fixture che lo prevedono).

## Note tecniche

* **Assi della scena:** X = sinistra/destra, Y = altezza, Z = profondità (positivo verso il pubblico). Unità = metri.
* **Pan/Tilt:** il valore centrale del range (es. DMX 127/128, o 32768 a 16 bit) porta il fascio sull'asse del montaggio
  (verso l'alto a terra, verso il basso se appesa, verso il pubblico se verticale). Usa *Offset Pan/Tilt* e *Inverti* per adattare la scena al tuo rig.
* **Pan/Tilt Speed:** 0 = massima velocità (~400°/s), 255 = lentissimo (~6°/s); senza canale speed i motori vanno a ~300°/s. In più c'è uno smorzamento esponenziale.
* **Strobe/Shutter:** valori 0–9 = aperto; 10–255 = da 1 Hz alla frequenza massima del profilo (vedi «Novità della 1.2»).
* **Color wheel:** con transito fisico tra gli slot (vedi «Novità della 1.2»); senza slot definiti il colore è bianco.
* **RGB / RGBW:** il bianco (solo in RGBW) viene sommato a R, G, B (limitato a 1). La modalità scelta decide quali canali colore contano: non si moltiplicano più ruota e RGB.
* **Fixture Builder:** le modifiche a un profilo si riflettono subito sulle luci già patchate con lo stesso profilo. Libreria e patch sono salvate in
  `~/Library/Application Support/ArtNetStage/` (`library.json`, `patch.json`). I profili si possono esportare/importare in JSON.
* **ArtPollReply:** pacchetto da 239 byte (Art-Net 4), Port-Address a 15 bit, fino a 4 porte per risposta (più risposte con `BindIndex` crescente se la patch usa più di 4 universi).

### 2.3 (revisione)
- **Orto**: pulsante testuale nella barra viste in alto a destra, con divisore verticale, legato a `isOrthographic`. In Frontale/Laterale/Superiore usa la proiezione ortogonale (`orthographicScale = distanza × tan(FOV/2)`); rotellina e pizzico cambiano direttamente `orthographicScale`; in 3/4 e Manichino torna prospettica.
- **Gumball 1:1**: la luce segue il cursore (anteprima 3D immediata, modello dati a ~30 Hz e al rilascio), nessun arrotondamento.
- **Shift**: snap relativo allo spostamento (10 cm) e alla rotazione (15°); senza Shift movimento continuo.
- **Footer**: etichetta testuale «Modificato» / «Salvato» accanto al nome file, senza pallino.

### 2.4
- **Ambiente chiuso / sala** (scheda Palco → «Ambiente»): `Palco Aperto` oppure `Ambiente Chiuso / Sala` con pareti di fondo, sinistra, destra e soffitto (fronte pubblico aperto). Larghezza, profondità, altezza soffitto, colore e luminosità delle superfici regolabili; interruttore «Mostra Americana» indipendente in entrambe le modalità. I fasci si fermano su pareti e soffitto (stesso raycast `trace` degli oggetti di scena) senza attraversarli.
- **Rete → Bridge Virtuale Art-Net (bridge1)**: pulsante «Attiva collegamento feth su bridge1» (password amministratore tramite `NSAppleScript`), indicatore feth0 presente/assente, aggiornamento automatico dell'elenco interfacce e messaggio di errore (es. bridge1 non ancora creato).
- **Parallelepipedo**: dimensioni da 0,05 m, slider fine (1 cm), stepper da 5 cm e valore decimale libero.
- **Chiusura**: finestra (X rossa, ⌘W) e app (⌘Q, Esci) chiedono Salva / Non salva / Annulla solo se ci sono modifiche non salvate; il pallino rosso della finestra mostra il punto interno.
- **File `.artnetstage`**: salvati tipologia ambiente, dimensioni sala, altezza soffitto, colore/luminosità pareti e presenza americana; i file precedenti si aprono come palco aperto (formato 3).

### 2.5
- **Gumball più sottile**: aste delle frecce e archi di rotazione molto più fini, coni affusolati e compatti, per non coprire fixture e oggetti. Attorno a frecce e archi c'è una geometria di collisione invisibile (`opacity = 0.001`) più spessa, quindi restano facili da afferrare.
- **Test Luci** (viewport, in basso a destra): accende tutte le fixture con dimmer/shutter al 100%, un colore saturo diverso per ogni luce (e per ogni pixel delle barre LED) e un movimento fluido casuale di pan/tilt per le luci motorizzate. È solo un override di rendering: non scrive nel DMX, non entra in Annulla/Ripristina e non rende il file «Modificato». Alla disattivazione tornano subito i valori reali Art-Net/DMX e le posizioni effettive di pan/tilt.

### 2.6
- **Nuovo oggetto «Kevin»** (scheda Palco → «Aggiungi Kevin»): modello 3D colorato del chitarrista, alto 1,75 m con i piedi a Y = 0 e lo sguardo verso il pubblico (+Z). Si seleziona con un click (anche sulle sotto-mesh) o dall'elenco «Elementi in scena», si sposta/ruota con il Gumball (Shift = a passi), si ridimensiona dal pannello (larghezza/altezza/profondità o slider «Statura» proporzionale). Le sue mesh partecipano al raycast dei fasci (illuminazione, ombre, blocco del fascio) come il manichino.
- **Vista POV**: Kevin compare nel selettore della vista Manichino insieme ai manichini; la camera sta all'altezza dei suoi occhi e guarda dove guarda lui, con FOV regolabile.
- **Salvataggio e cronologia**: Kevin è un normale oggetto di scena (`kind` = "Kevin") nei file `.artnetstage` e in Annulla/Ripristina; i file delle versioni precedenti si aprono senza problemi.
- **Modello nel bundle**: `build_app.sh` copia `Modelli3D/kevin.obj`, `kevin.mtl` e `kevin_texture.png` in `Contents/Resources`. SceneKit non legge i `.glb`, quindi il modello è stato convertito in OBJ (scala, posizione ed orientamento già corretti); il `.glb` originale resta in `Modelli3D/kevin_originale.glb`.

### 3.0
- **Campi numerici fluidi** (`DecimalTextField`): si scrive liberamente con cifre, `,`, `.` e `-`, senza riformattazioni durante la digitazione. Il valore entra nel modello (con la virgola normalizzata in punto) solo con Invio o quando il campo perde il focus: un solo passo di Annulla. Usato per posizioni, dimensioni, valori del palco e frequenza dello strobo.
- **⌫ / Canc**: cancellano l'oggetto 3D o la fixture selezionati (ANNULLA con ⌘Z, il documento diventa «Modificato»). Non agiscono mentre si scrive in un campo di testo né con pannelli aperti.
- **Lucchetto proporzioni** (`lock` / `lock.open`, «Blocca proporzioni»): nelle dimensioni degli oggetti (parallelepipedo, manichino, Kevin) modificare un asse ricalcola gli altri due con lo stesso rapporto.
- **Ombre reali**: gli spot delle fixture (`SCNLight`, `shadowMode = .forward`, mappa 1024², raggio morbido, bias anti-acne, `zNear` 0,3) proiettano ombre su palco, pareti/soffitto della sala e oggetti. Il piano del palco ora riceve luce dai fasci (la luce ambiente non lo tocca, quindi il suo aspetto base e il suo slider restano indipendenti). Americane, coni, Gumball e griglia non proiettano ombre. Intensità e colore seguono dimmer, strobo e colore effettivi, anche con «Test Luci». Si disattivano con «Ombre dei fasci sugli oggetti» nel pannello Palco.

### 3.1
- **Mappatura canali DMX dinamica** (scheda Luci → «Mappatura canali»): ogni canale ha UUID stabile, offset 1-based derivato dalla posizione, funzione (Dimmer, Pan, Tilt, Pan/Tilt Speed, Color Wheel, Rosso, Verde, Blu, Bianco, Strobo, Prisma, Prisma — rotazione, Gobo, Macro/Auto, Reset/Controllo, Pixel Rosso/Verde/Blu/Bianco, Custom) e nome personalizzabile. `channelCount` = `channels.count`.
- **Riordino**: maniglia `line.3.horizontal` (trascina e rilascia con linea di inserimento), frecce `chevron.up/down` per un passo, badge `CH n` e indirizzo DMX assoluto (`Start + offset − 1`, dalla prima luce in Catena che usa il profilo) aggiornati subito.
- **Aggiungi / elimina**: «+ Aggiungi Canale» (in intestazione e in fondo), menu «Altro» con duplica ultimo canale, +2/+4/+8 canali, LED RGB/RGBW completi; `minus.circle` per riga (disattivato con 1 solo canale), gli offset successivi scalano da soli.
- **Catena e conflitti**: l'ingombro in Catena segue il profilo in tempo reale; il Builder elenca i conflitti (sovrapposizione con altre luci o oltre il canale 512) e la Catena mostra il banner rosso.
- **Visualizzatore 3D**: ogni parametro è risolto dalla posizione del ruolo nell'array (nessun indice fisso). Nelle barre LED l'i-esimo canale Pixel R/G/B/W appartiene al LED i-esimo (ordine dell'elenco = ordine dei pixel); in una barra senza ruoli Pixel, più canali Rosso/Verde/Blu/Bianco diventano pixel in sequenza. Il canale «Prisma — rotazione» (0 = ferma, 1–255 = velocità minima→massima) agisce a prisma inserito. Macro e Reset occupano canali ma non hanno effetto visivo.
- **Annulla / Ripristina**: aggiunta, rimozione, cambio funzione e riordino sono passi distinti di ⌘Z / ⇧⌘Z.
- **Compatibilità**: i file ≤ 3.0 si aprono senza errori; i vecchi canali «Multi-Pixel» diventano Pixel R/G/B/W in base a primo canale e passo, mantenendo nomi e ordine. Formato file invariato (3).

### 4.0 — QLab
- **Parametro QLab per canale** (scheda Luci → «Mappatura canali»): sotto ogni canale (Pan, Tilt, Dimmer, Color Wheel, RGBW, Gobo, Prisma, Strobo, canali pixel delle barre…) c'è il campo opzionale `Parametro QLab` (es. `Beam.pan`, `Bar.red1`). Fa parte del profilo: si salva nei `.artnetstage`, entra in Annulla/Ripristina e i file precedenti si aprono con i campi vuoti.
- **Scheda «QLab»** (teal `#00BFA5 → #00897B`, sesta scheda): resta montata nello `ZStack` della barra laterale, quindi il cambio scheda è istantaneo e lo stato (script, scorrimento, riproduzione) non si perde.
  - **A · Audio**: importa WAV/MP3/AIFF/M4A (`NSOpenPanel`), inviluppo con `vDSP`, forma d'onda con testina, Play/Pausa/Stop e scrubbing con click. Analisi locale: BPM (autocorrelazione dell'onset) con griglia dei beat, picchi energetici e cambi di sezione (Intro / Strofa / Ritornello / Break / Outro, euristica sull'energia) in `MM:SS.cc` e secondi. Marker manuali con etichetta e tempo modificabili («Marker qui» durante l'ascolto, oppure click sulla forma d'onda con l'interruttore «Click = nuovo marker»).
  - **B · Luci coinvolte**: una riga per luce con checkbox, nome e Universo/DMX, **posizione** `Sinistra / Centro / Destra` a pillola e campo **Suggerimenti** affiancato (a destra se c'è spazio, altrimenti subito sotto). La posizione è rilevata dalla coordinata X rispetto al soggetto (primo manichino o Kevin in scena, altrimenti X = 0; X minore → Sinistra, maggiore → Destra, entro 5 cm → Centro) e resta modificabile a mano. Gli indirizzi DMX condivisi sono segnalati per scegliere una sola luce «Master».
  - **C · Pacchetto**: «Copia Pacchetto per NotebookLM» copia durata, BPM, tabella cronologica di marker/sezioni/picchi, l'elenco numerato delle N luci coinvolte (nome, posizione, Parametri QLab, intervalli DMX di colori, gobo, prisma a 3 intervalli, strobo in Hz, suggerimenti) e l'istruzione di restituire esattamente N script AppleScript QLab 5 separati e numerati (`=== SCRIPT k di N · nome (posizione) ===`).
  - **D · Anteprima 3D ed esportazione**: N box (uno per luce coinvolta, intestati con nome e posizione) dove incollare gli script, ciascuno con **Copia** ed **Esporta...** (`.txt`, `.applescript` o `.scpt` compilato con `osacompile`). Con Play la musica parte e l'interprete esegue gli N script nel 3D; i valori calcolati sostituiscono l'ingresso Art-Net delle sole luci con uno script (override nel renderer, nessuna scrittura nel DMX) e allo Stop torna l'ascolto UDP.
- **Interprete**: non esegue AppleScript, ne legge i comandi di luce: `set light "Beam.pan" to 128 in 2 seconds` (anche `fade`/`over`/`duration`), le stesse righe dentro `set command text of newCue to "…"`, `delay N`, `at MM:SS.cc`, `set pre wait of newCue to N`. Valori: DMX 0–255, `50%`, `90deg`, `8hz`, `30rpm`, nomi della ruota/gobo, `open/off/static/rotate/on`. Verifica nella documentazione di QLab 5 che il testo dei cue Light coincida con la sintassi che vuoi eseguire davvero.
- **File**: `ProjectFile.qlab` (opzionale) salva marker, luci coinvolte, posizioni scelte a mano, suggerimenti, script e percorso della traccia; modificarli rende il file «Modificato» (non entrano in Annulla/Ripristina della scena: ogni editor di testo ha il proprio ⌘Z).

### 4.1 — Generatore QLab 5 dinamico e cambio scheda istantaneo
- **Prompt per l'AI riscritto**: la tabella `Canale | DMX | Funzione | Parametro QLab` di ogni luce esclude Pan Fine, Tilt Fine, Macro, Reset/Control e Custom/Unused. La legenda dei valori è costruita sui canali realmente presenti (Pan/Tilt con 128 = centro e Speed = 0, ruota colori, RGB/RGBW additivo con esempi, numero di pixel delle barre con effetti uniformi o a pixel, strobo, gobo, prisma a 3 intervalli) e usa solo interi 0–255: niente decimali, nomi tra virgolette o unità (%, deg, hz, rpm).
- **Sezione 4 del prompt**: sintassi AppleScript QLab 5 (`make type "Light"`, `set newCue to last item of (selected as list)`, `set q name`, `set pre wait`, `set duration`, `set command text of newCue to "Param = Valore" & return & "Param2 = Valore2"`), movimento continuo con `duration` = intervallo fino alla cue successiva (solo con Pan/Tilt), scatti con `duration` 0.0 sui canali discreti, alta dinamica per sezione con «respiro» prima dei picchi, setup iniziale e blackout finale. Le regole su movimento, canali discreti e prisma compaiono solo se le luci scelte le hanno. L'esempio finale usa i Parametri QLab reali della prima luce.
- **Semplificazione**: rimossi box di incolla/interprete/simulatore degli script e l'override del DMX. La scheda ha «Copia Pacchetto per AI» e «Salva Pacchetto .txt»; l'anteprima 3D arriva dall'Art-Net reale di QLab 5 (scheda Rete, bridge1).
- **Cambio scheda**: tutte le schede restano montate in uno `ZStack` (`opacity`, `allowsHitTesting`, `zIndex`); il click sulla barra usa `Transaction.disablesAnimations`; il monitor DMX, il mapper pixel e la prova fumo non si ridisegnano quando la loro scheda è nascosta (`panelActive`); il campo Art-Net in alto a destra osserva da solo il server (2 Hz), senza ridisegnare la finestra; la forma d'onda è rasterizzata con `.drawingGroup()` e la testina osserva un orologio separato.
- **Rendering 3D**: il viewport è sempre visibile accanto alla barra laterale (serve a ogni scheda per mostrare l'Art-Net), quindi non si ferma per scheda: si mette in pausa quando la finestra è ridotta, coperta o su un altro Space, e riparte subito.

### 4.2 — Scrittura fluida, QLab a tutta finestra, waveform con zoom e marker modificabili
- **Scrittura senza lag**: nuovi `BufferedTextField` e `BufferedTextEditor` (`Views/BufferedText.swift`) tengono il testo in uno `@State` locale (`draftText`) e lo scrivono nel modello solo dopo 0,35–0,4 s di pausa, con Invio o quando il campo perde il focus. La digitazione non ridisegna più Catena, vetro e cronologia; Annulla registra una modifica per frase, non una per lettera. Usati per i suggerimenti delle luci, le etichette e i tempi dei marker, il genere personalizzato, il nome delle luci e degli oggetti, i parametri QLab, i nomi dei canali e delle fessure di ruote, il nome breve Art-Net (i campi numerici non cambiano).
- **QLab a tutta finestra**: con la scheda «QLab» la viewport 3D è nascosta e il rendering SceneKit è in pausa (`StageSCNView.userPaused`); la scheda occupa tutta la larghezza e l'altezza. Il pulsante «Mostra anteprima 3D» in alto riporta la viewport accanto al pannello (split) per vedere gli script di QLab 5 in azione; «Nascondi 3D» torna a tutta finestra. Le altre schede non cambiano.
- **Waveform con zoom e scorrimento**: zoom da 1× (traccia intera) fino a una finestra di 0,4 s (≈ centesimo di secondo per pixel), con slider logaritmico, pulsanti − / +, «1×», pizzico sul trackpad, ⌘ o ⌥ + rotellina (zoom attorno al puntatore), scorrimento con rotellina / due dita, navigatore in miniatura trascinabile e opzione «Segui testina». Righello dei tempi che si adatta allo zoom. Implementato con una finestra di visualizzazione propria (non con `ScrollView`): la rotellina sull'onda non fa scorrere la pagina e il trascinamento di un marker non sposta mai la vista.
- **Marker unificati**: cambi di sezione e picchi dell'analisi diventano marker reali (importati una sola volta per progetto; «Rileva di nuovo» li ricrea). Tutti i marker si trascinano sull'onda (tempo in diretta), si selezionano con un click (evidenziati), si eliminano con ⌫ / Canc quando nessun campo ha il focus (o con il cestino nell'elenco), si rinominano con doppio click (popover con etichetta e tempo) o dall'elenco, che ha anche il filtro Tutti / Automatici / Personalizzati. **Colori**: automatici ciano `#00D9FF`, personalizzati ambra `#FFBF00`, sia sull'onda sia nell'elenco.
- **Genere musicale**: selettore accanto ai metadati della traccia (Pop / Dance, Rock / Hard Rock, Funk / Nu-Jazz, Blues / Soul, Elettronica / House / Techno, Ballad / Acustico, Reggaeton / Latin, Altro / Personalizzato con testo libero). Il pacchetto per l'AI riporta il genere e l'istruzione di calibrare velocità dei movimenti, cambi colore, stacchi e strobo sullo stile del genere (con indicazioni specifiche per ciascuno). Nella tabella degli eventi i marker mostrano il tipo (Cambio sezione / Picco energetico / Marker personalizzato).
- **Luci coinvolte**: checkbox per ogni luce, contatore «N di M luci incluse» e pulsanti «Tutte» / «Nessuna»: il pacchetto contiene esattamente un blocco e un script per ogni luce spuntata.
- **Viewport 3D**: oltre a «PUBBLICO» compaiono sul pavimento «SINISTRA» (X negativa) e «DESTRA» (X positiva) ai lati del palco, viste dal pubblico e coerenti con la posizione Sinistra / Centro / Destra della scheda QLab; seguono la luminosità degli elementi di scena.
- **File**: i marker salvano il tipo; il progetto salva anche genere, testo del genere e il flag di importazione. I file 4.0 / 4.1 si aprono senza problemi (i loro marker diventano personalizzati; i marker automatici vengono importati alla prima analisi).
- **Versione 4.2** (build 18): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.2» e voce Informazioni).

### 4.3 — Transizioni, QLab senza zoom anomalo, controlli per ogni luce e pacchetto per IA
- **Transizioni tra schede**: dissolvenza incrociata leggera (`opacity`, `.easeInOut(duration: 0.22)`) tra le 6 schede, che restano tutte montate nello `ZStack`. Non ho applicato `.drawingGroup()` ai pannelli: rasterizzerebbe campi di testo, slider e menu di sistema (che sono controlli nativi) facendoli sparire o diventare non interattivi.
- **Niente zoom della viewport entrando in QLab**: la `SCNView` non viene più ridimensionata. Mantiene sempre la larghezza che avrebbe con la colonna normale, sparisce solo con una dissolvenza e il suo rendering va subito in pausa; la colonna sinistra le scorre sopra. Il toggle «Mostra anteprima 3D» passa da tutta finestra a split con `withAnimation(.easeInOut(duration: 0.25))`.
- **Sezione B · Luci coinvolte**: tolto il selettore Sinistra / Centro / Destra (le scritte SINISTRA / DESTRA nella scena 3D restano). Spuntando una luce si apre un pannello compatto in base alla fixture (comprimibile con la freccia):
  - **Colori**: RGB / RGBW con `ColorPicker` di sistema, codice HEX e valori `R, G, B`; ruota colori con i chip degli slot realmente mappati nella fixture. Sequenza multi-colore, passaggio **Netto / Morbido** e punto del brano (marker o «Tutto il brano») per ogni colore.
  - **Strobo** (fixture con canale Strobo): Presente / Assente. Assente = il valore centrale dell'intervallo «Strobo spento (Open)». Presente = divisione 1/1 … 1/32 o Random; `Hz = BPM / 60 × moltiplicatore` (1/4 = un lampo per battito → ×1; 1/8 ×2; 1/16 ×4; 1/32 ×8; 1/2 ×0,5; 1/1 ×0,25) e `DMX = attivoDa + Hz / Hz_max × (attivoA − attivoDa)`, limitato all'intervallo attivo (l'intervallo Open è saltato). La UI mostra Hz, DMX e percentuale.
  - **Gobo** e **Prisma**: Presente / Assente, scelta di uno o più gobo mappati (o velocità di rotazione del prisma proporzionale all'intervallo di rotazione, con giri/min e DMX), ciascuno con punto del brano facoltativo.
  - **Pixel LED**: schema orizzontale dei LED visti dal pubblico; tocco = Sempre acceso → Alternato → Spento.
  - **Indicazioni extra**: `BufferedTextEditor`.
- **Pacchetto per IA**: «Copia Pacchetto per IA» / «Salva Pacchetto .txt», senza riferimenti a NotebookLM. Contiene durata, BPM, genere, timeline completa dei marker e, per ognuna delle N luci, tabella dei Parametri QLab, legenda e scelte (HEX/RGB o slot ruota, netto/morbido, strobo con Hz e DMX già calcolati, gobo, prisma, pixel, note), più le regole per N script AppleScript separati con `tell application id "com.figure53.QLab.5" to tell front workspace` e strobo fermo sul valore Open dove è «Assente».
- **File**: nuovo campo opzionale `lightConfigs` nel progetto; i file ≤ 4.2 si aprono senza problemi.
- **Versione 4.3** (build 19): `build_app.sh`, `Info.plist`, `AppInfo` (footer e Informazioni).

#### 4.3 — architettura delle prestazioni (aggiornamento) — SUPERATA dalla 4.4
_Questa parte descrive la versione 4.3 con `FrozenPanel` / `EquatableView`, `.compositingGroup()`, `drawingGroup` sullo sfondo e pausa della `SCNView` anticipata: la 4.4 li ha rimossi (vedi sotto). Restano validi il caricamento pigro delle schede, il throttling delle statistiche e la viewport a larghezza costante._
- **Schede**: caricamento pigro (`loadedTabs`): una scheda viene costruita al primo click e poi resta in cache. Le schede nascoste sono avvolte in `FrozenPanel` (`EquatableView`) e SwiftUI non rivaluta il loro body finché restano nascoste; la dissolvenza è solo di opacità (`.easeOut(0.14)`) su un `.compositingGroup()`, con `transaction { animation = nil }` sotto, così dimensioni e frame non si animano mai.
- **QLab / anteprima 3D**: nessun `withAnimation` su larghezze o split; il layout cambia in un solo frame. La `SCNView` non cambia mai dimensione; sparisce con una dissolvenza di opacità (`.easeOut(0.16)`) e, nello stesso istante, `isPlaying` e `rendersContinuously` vanno a `false`. `WaveformCanvas` e lo sfondo sfumato usano `.drawingGroup(opaque: false)`.
- **Flusso Art-Net verso la UI**: le statistiche (Hz, contatori, universi) sono già a 2 Hz; ora vengono assegnate solo se cambiano e, fuori dalle schede Rete e DMX, pubblicate una volta ogni 2 s. Il DMX verso SceneKit non passa dalle proprietà pubblicate e resta a pieno frame rate.

### 4.4 — Correzione del crash / blocco all'avvio
Tutte le funzioni della 4.3 sono invariate (formato file compreso). Cambia solo il ciclo di vita all'avvio:
- **Schede**: rimossi `FrozenPanel` / `EquatableView`, `.compositingGroup()` e il `drawingGroup` sullo sfondo radice della finestra. Le schede restano nello `ZStack` con caricamento pigro (`loadedTabs`); il cambio scheda è un semplice `opacity` (`.easeOut(0.14)`) sul contenuto della scheda, con `transaction { animation = nil }` sotto così dimensioni e frame non si animano.
- **`SCNView` sicura**: `makeNSView` configura la vista come nella 4.2 e non la mette mai in pausa; `rendersContinuously` non si usa più. La pausa (QLab a tutta finestra, finestra nel Dock o coperta) viene solo memorizzata finché la vista non è montata in una finestra e ha completato un giro del run loop; solo dopo `isPlaying` può passare a `false`. La viewport mantiene larghezza costante e sparisce con una dissolvenza di opacità: la sua larghezza non viene mai animata.
- **Art-Net**: `ArtNetServer.init()` legge solo le impostazioni da `UserDefaults`; niente scansione di rete, timer, socket o altre mutazioni `@Published`. `AppViewModel.init()` non avvia più il nodo e non assegna `isDirty`. Dopo la comparsa della finestra `ContentView` chiama `startServicesWhenReady()`: dopo 0,3 s parte `ArtNetServer.begin()` (scansione interfacce, timer statistiche a 2 Hz, socket UDP 6454 aperti su una coda di background; `isRunning` / `lastError` tornano sul main thread). Una richiesta di avvio superata da una più recente, o un «Ferma», scartano i socket già aperti.
- **DMX verso la UI**: invariato, massimo 20 fps (monitor DMX a 15 Hz solo con la scheda attiva; statistiche a 2 Hz, assegnate solo se cambiano).
- **`build_app.sh`**: versione `4.4` / build `4.4` (`CFBundleShortVersionString` e `CFBundleVersion`, riletti dal bundle e confrontati); verifica di eseguibile, `AppIcon.icns` e dei file del modello Kevin in `Contents/Resources`; firma `codesign --force --deep --sign -` eseguita SEMPRE sul `.app` finale (dopo `lipo`, che invalida la firma), con un secondo tentativo dopo la pulizia degli attributi estesi e verifica finale `codesign --verify --deep --strict`.
- **Se macOS si rifiuta ancora di aprire l'app** (app scaricata da GitHub): `xattr -cr ArtNetStage.app` toglie la quarantena. Se si chiude subito, invia il rapporto di crash (Console → Rapporti sui crash → ArtNetStage) o il messaggio di Console: senza di esso la causa non è dimostrabile.
- **Versione 4.4** (build 4.4): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.4» e voce Informazioni).

### 4.5 — Pulsante «Test» con macchina del fumo
- **«Test Luci» → «Test»** (icona `wand.and.rays`); lo stato è `isTestActive`.
- **Fumo legato solo a «Test»**: fuori dal test ogni emettitore di fumo ha `birthRate = 0` e nessuna particella in scena (il canale DMX «Fumo» non pilota più la visualizzazione). Con «Test» attivo, oltre ai proiettori (fasci al 100%, colori distinti, movimenti fluidi) si accendono la foschia del palco (due emettitori `SCNParticleSystem`) e le eventuali macchine del fumo in patch. Disattivando «Test», `birthRate` torna a 0, le particelle vengono rimosse subito e tornano i valori DMX reali.
- **Versione 4.5** (build 4.5): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.5» e Informazioni).
- **4.5.1 — avvio sicuro del fumo**: `SmokeVisual` all'avvio contiene solo un nodo vuoto; il `SCNParticleSystem` (sprite senza force-unwrap, animazioni, `birthRate = 0`) viene costruito e configurato per intero la prima volta che «Test» lo accende, e rimosso del tutto allo spegnimento. Fuori da «Test» non esistono particelle né chiamate SceneKit sui sistemi di particelle. In `build_app.sh` `codesign --force --deep --sign -` è ora l'ultimo passaggio che modifica il bundle (anche `touch` è prima).

### 4.6 — QLab in una finestra indipendente e fumo dall'ugello
- **Finestra principale**: solo le 5 schede core (Rete, Catena, Luci, Palco, DMX) accanto alla viewport 3D, che non viene mai nascosta, messa in pausa o ridimensionata da un cambio scheda. In alto, accanto ai comandi file, il pulsante **QLab** (icona `music.note.list`) apre — o porta in primo piano — la finestra «ArtNet Stage — QLab».
- **Finestra «ArtNet Stage — QLab»** (`Window` con id `qlab-window`, un'unica istanza): tutto il modulo QLab (importazione e rimozione audio con drag & drop, waveform con zoom e scorrimento, marker automatici e personalizzati, genere, luci coinvolte con colori / strobo / gobo / prisma / pixel, suggerimenti, pacchetto per l'IA) usa gli stessi oggetti condivisi (`AppViewModel`, `PatchManager`, `ArtNetServer`, `SceneModel`) passati come `@EnvironmentObject`. ⌫ / Canc eliminano il marker selezionato quando la finestra QLab ha il focus. «Mostra Stage 3D» porta in primo piano la finestra principale. Chiudendo la finestra principale l'app termina (come prima), anche con la finestra QLab aperta.
- **Sincronizzazione**: le luci non sono comandate dalla finestra QLab: gli script eseguiti da QLab 5 inviano Art-Net al nodo virtuale, che scrive nello stesso `DMXStore` letto dalla viewport 3D. Affiancando le due finestre la simulazione è in tempo reale, senza ridimensionamenti.
- **Fumo**: eliminato ogni emettitore globale/ambientale. Il `SCNParticleSystem` esiste solo come figlio del nodo di una fixture «Macchina del Fumo» in catena, sulla punta dell'ugello e orientato lungo il suo asse (cono iniziale di 7° che si allarga con la crescita degli sprite). Con «Test» spento `birthRate = 0` (salvo il canale DMX «Fumo» della macchina); con «Test» attivo emettono solo le macchine del fumo in catena. Senza macchine del fumo non esce fumo da nessuna parte.
- **Versione 4.6** (build 4.6): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.6» e Informazioni).

### 4.7 — Spot di servizio, Luminosità a comparsa, getto del fumo regolabile, QLab a tutto schermo e schermata di avvio
- **Spot di servizio dall'alto**: con «Test» spento un `SCNLight` spot fuori campo (≥ 14 m, sempre sopra americane e palco), rivolto verso il basso con un cono che copre tutto il palco, illumina la scena e proietta ombre reali (`castsShadow`, `shadowMode = .forward`, mappa 2048 px; segue l'opzione «ombre dei fasci» del palco) su oggetti, manichino / Kevin e stativi. La sua intensità è lo slider **Elementi scena** della finestrella «Luminosità» (0 % = buio completo). Con «Test» attivo l'intensità va a 0: risaltano solo i fasci delle luci e il fumo.
- **Luminosità**: chiusa all'avvio; si apre al passaggio del mouse (`onHover` sull'intera card, slider compresi) e si richiude all'uscita del puntatore.
- **Macchina del fumo**: nel pannello della fixture in Catena compare «Getto del fumo» con **Potenza** (0–100 %: frequenza di emissione, velocità iniziale e dispersione del `SCNParticleSystem`), **Direzione (Pan)** e **Inclinazione (Tilt)**; il modello 3D dell'ugello ruota insieme alla traiettoria delle particelle. Anche gli archi del Gumball valgono per la macchina del fumo (rosso = Tilt, verde = rotazione del corpo, blu = Pan). Potenza (`smokePower`, opzionale) e direzione (`staticPan` / `staticTilt`) sono nel file `.artnetstage` e in Annulla / Ripristina; i file precedenti si aprono come prima.
- **Finestra QLab**: tolto il pulsante «Mostra Stage 3D»; il contenuto occupa il 100 % di larghezza e altezza (nessun `maxWidth` fisso) e la forma d'onda cresce con l'altezza della finestra (240–520 pt); barra del titolo trasparente (`.hiddenTitleBar`, `titlebarAppearsTransparent`, `fullSizeContentView`): lo sfondo sale fino al bordo superiore con i semafori integrati.
- **Schermata di avvio**: all'apertura dell'app compare il launcher (icona, «ArtNet Stage 4.7», **Nuovo Progetto**, **Apri da File…**, elenco dei **progetti recenti** con nome, cartella, data di ultima modifica e numero di luci). I recenti sono in `UserDefaults` (percorso + segnalibro macOS, massimo 12); le voci con file mancante sono segnate e si tolgono singolarmente o con «Rimuovi non trovati». Si riapre da File → «Schermata di Avvio…» (⇧⌘0); «Continua senza aprire un progetto» torna alla scena corrente. Aprire un file dal Finder salta il launcher.
- **Versione 4.7** (build 4.7): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.7», launcher e Informazioni).

### 4.8 — Avvio sicuro (correzione del crash della 4.7)
Nessuna funzione della 4.7 è stata tolta: spot di servizio con ombre, Luminosità a comparsa, getto del fumo regolabile, QLab a tutto schermo, schermata di avvio con progetti recenti. Cambia solo **come** parte l'app. Nessun log di crash era disponibile, quindi la causa esatta non è dimostrata: sono stati resi sicuri, uno per uno, tutti i punti introdotti nella 4.7 che toccano l'avvio.
- **Scene dell'app (macOS 13+)**: la finestra QLab è una `WindowGroup(QLabWindow.title, id: "qlab-window")` (non più `Window`), con `.windowStyle(.hiddenTitleBar)`, `.defaultSize` e `.windowResizability`. Entrambe le scene ricevono esplicitamente `vm`, `vm.patch`, `vm.server` e `vm.scene` con `.environmentObject(...)` fin dal primo frame. Il pulsante «QLab» (`ContentView.openQLabWindow`) riporta in primo piano la finestra già aperta, anche se ridotta nel Dock, invece di aprirne una seconda. Nessuna API di macOS 14+.
- **Progetti recenti**: lettura di `UserDefaults`, JSON, segnalibri e attributi dei file con `do / try / catch`. Dati corrotti o file spostati / cancellati vengono scartati in silenzio, senza mai interrompere l'avvio. I segnalibri si risolvono con `.withoutUI` e `.withoutMounting` (nessuna finestra, nessun volume di rete montato all'avvio). Il launcher non accede più al disco durante il disegno: mostra subito l'elenco, poi controlla i file su una coda in background.
- **Spot di servizio**: `StageController.installServiceSpot()` crea il nodo, lo aggiunge alla `rootNode`, e solo dopo configura `SCNLight` (`.spot`, `castsShadow = true`, mappa ombre 2048 px) e collega l'intensità allo slider «Luminosità». Nessun force-unwrap.
- **Finestra QLab**: lo stile `.hiddenTitleBar` si applica con la scena; la barra del titolo trasparente viene impostata su `NSWindow` solo quando la finestra è davvero visibile (con qualche tentativo a brevi intervalli), mai prima dell'apertura e senza toccare `styleMask`.
- **Versione 4.8** (build 4.8): `build_app.sh` (`CFBundleShortVersionString` e `CFBundleVersion` = 4.8, icona `AppIcon.icns` e modello 3D `kevin` copiati nel bundle, `codesign --force --deep --sign -` come ultimo passaggio sul `.app`), `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.8», launcher e Informazioni). Il formato del file `.artnetstage` non cambia.

### 4.9 — Teleprompter per marker in QLab e slider «Spot»
- **Testo / Teleprompter per Marker** (finestra QLab, sezione collassabile sotto «B · Luci coinvolte»): un box per ogni marker (automatici e personalizzati), in ordine cronologico, con intestazione `[MM:SS.cc — Nome]` e un `BufferedTextEditor` per incollare testo e/o accordi. L'elenco segue in tempo reale aggiunte, spostamenti, rinomine ed eliminazioni. Box vuoto = sezione strumentale: nessun testo a schermo fino al marker successivo con testo. Testi, nome del Video Stage e dimensione del font sono salvati nel file `.artnetstage` (campi opzionali).
- **Copia Script Text Cue QLab 5**: genera in modo deterministico (nessuna IA) un AppleScript `tell application id "com.figure53.QLab.5" to tell front workspace` che crea un Group Cue in modalità Timeline: un Text Cue per ogni marker con testo (`pre wait` = secondi del marker) e uno Stop Cue sul Text Cue precedente; sui marker vuoti solo lo Stop Cue; l'ultimo testo si ferma a fine traccia. Video Stage, font e dimensione sono impostati con `try` silenziosi (le proprietà dipendono dalla versione di QLab).
- **Luminosità**: tre slider separati. **Elementi scena** = solo luce ambiente / di riempimento; **Luci (master)** = intensità dei fasci; **Spot** (0–100 %) = spot di servizio dall'alto con ombre reali, sempre spento con «Test» attivo. Lo spot è salvato nel file (`spotLevel`); i file vecchi lo fanno seguire a «Elementi scena». «Ripristina» riporta a default tutti e tre.
- **Versione 4.9** (build 4.9): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.9», launcher e Informazioni).

### 4.10 — Zoom disaccoppiato dall'audio, Spazio = Play/Pausa, placeholder «Drag and drop»
- **Zoom e scorrimento della waveform** cambiano solo la vista grafica (`zoom`, `start`) e mai la posizione dell'audio: nessun `seek` né `currentTime`. L'audio salta solo con un click o al rilascio del trascinamento sulla waveform (durante il trascinamento si sposta solo la testina visiva, la riproduzione prosegue senza scatti) o con un click su un marker.
- **Barra Spaziatrice** = Play / Pausa della traccia nella finestra QLab, solo quando il focus non è in un campo di testo (`TextField`, `TextEditor`, rinomina marker, suggerimenti, teleprompter): lì lo spazio si scrive normalmente.
- **Riquadro vuoto della waveform**: icona e scritta «Drag and drop» (mp3 · wav · m4a · aiff); il drop vale sull'intero riquadro.
- **Versione 4.10** (build 4.10): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.10», launcher e Informazioni).
- **Seek solo dalla barra dei secondi**: click, pizzico o rotella sul corpo della waveform non toccano mai l'audio; la testina si sposta (e l'audio salta, al rilascio) solo cliccando o trascinando il righello in alto. Il corpo della waveform serve solo a zoom, scorrimento e marker.
- **Nessuno scorrimento automatico**: la vista non segue più la testina durante la riproduzione. Il pulsante «Centra playhead» riporta la vista sulla testina una volta, su richiesta.

### 4.11 — Righello separato, righello più alto, Luminosità animata
- **Waveform in due viste**: `TimeRulerView` (righello dei secondi) e `WaveformBodyView` (corpo), impilate in un `VStack(spacing: 0)` con `contentShape` e gesti propri. Il seek (`DragGesture(minimumDistance: 0)` → `scrub` durante il trascinamento, `seek` al rilascio) è solo nel righello. Il corpo non ha più gesti di seek, né di trascinamento della testina: ha solo un tap per aggiungere marker (modalità marker) o deselezionare. Zoom e scorrimento (rotella, trackpad, pizzico, slider) cambiano solo `zoom` e `start`, mai il player.
- **Righello a 28 pt**: sfondo contrastato, tacche maggiori e minori, etichette più grandi, cursore a freccia sulla testina, cursore «mano» al passaggio. I marker partono sotto il righello, che resta sempre cliccabile.
- **Luminosità**: apertura e chiusura con `.animation(.spring(response: 0.24, dampingFraction: 0.82), value: isBrightnessExpanded)` e transizione `.opacity` + `.scale(0.96, anchor: .bottomLeading)`, dichiarate sul solo pannello (il contenitore della viewport azzera le animazioni ereditate, quindi la `SCNView` non viene mai animata).
- **Versione 4.11** (build 4.11): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.11», launcher e Informazioni).
- **Avvio più sicuro (4.11, correzione)**: nessun log di crash era disponibile, quindi la causa non è dimostrata; sono stati blindati i punti nuovi o a rischio. Il monitor `NSEvent` di zoom / scorrimento della waveform si registra solo dopo che la vista è montata in una finestra reale (al giro successivo del run loop), si rimuove quando la vista lascia la finestra, allo smontaggio e in `deinit`; il monitor della tastiera (⌫ / Canc / Spazio) parte da `onAppear` della finestra principale e si toglie in `onDisappear`. All'avvio il ripristino automatico delle finestre è disattivato (`NSQuitAlwaysKeepsWindows`): compare solo la finestra principale e QLab si apre dal suo pulsante. Righello e disegno della waveform ignorano dimensioni o tempi non validi; i due `as!` della copia del cono dei fasci sono diventati `as?` con ripiego.

### 4.12 — Testo & Struttura, Teleprompter avanzato, prefisso Parametro QLab, Bridge1 permanente
- **Forma d'onda a due modalità** (selettore sopra l'onda, nella finestra QLab): **Luci** mostra e modifica solo i marker luci di sempre; **Testo & Struttura** mostra solo i **marker di testo** (magenta, uno all'inizio di ogni frase cantata) e le **regioni** della struttura del brano. La modalità è solo di interfaccia (non cambia il progetto). In «Testo & Struttura» ⌫ / Canc eliminano il marker di testo o la regione selezionati, mai i marker luci.
  - **Regioni**: si creano trascinando sull'onda (anteprima tratteggiata); non si sovrappongono (il trascinamento si ferma contro le regioni vicine; durata minima 0,2 s). Bande semitrasparenti colorate (6 colori) con l'etichetta in alto: trascina i due bordi per ridimensionare, trascina l'etichetta per spostare, doppio click sull'etichetta per modificare (etichetta con suggerimenti Intro / Strofa 1 / Strofa 2 / Pre-ritornello / Ritornello / Bridge / Assolo / Finale, inizio, fine, colore, elimina). Le stesse modifiche sono nell'elenco sotto l'onda.
  - **Marker di testo**: click in modalità «Click sulla forma d'onda = nuovo marker di testo», oppure «Marker testo qui» durante l'ascolto; trascinabili, doppio click per modificarli. Dentro una regione, l'N-esimo marker corrisponde alla N-esima riga del suo blocco di testo.
  - Il righello in alto resta l'unico punto di seek (4.11): il corpo dell'onda non sposta mai la riproduzione.
- **Teleprompter avanzato** (sezione «Testo / Teleprompter»): con le regioni c'è un box di testo per ciascuna regione, con la sua etichetta; senza regioni restano i box per marker luci della 4.9, che funzionano come prima. **Modalità**: «Cambio pagina netto» (una pagina per regione, sostituita nettamente dalla successiva; schermo nero nelle regioni senza testo) oppure «Testo unico scorrevole» (tutto il testo unito in un'unica sequenza che avanza a ogni regione e a ogni frase). **Anticipo** 0,0–5,0 s (passo 0,5): in `Copia Script Text Cue QLab 5` ogni Text Cue ha `pre wait = max(0, tempo − anticipo)`; lo Stop Cue del testo precedente cade nello stesso istante in cui compare il successivo, quindi i testi non si sovrappongono. Nota: i Text Cue di QLab sono statici, quindi lo «scorrevole» è a scatti sincronizzati (finestra di 8 righe che avanza a ogni frase), non un movimento continuo.
- **Parametro QLab più veloce e prefisso** (scheda Luci, editor del profilo): il campo del Parametro QLab scrive nel modello solo con Invio o a fine modifica (niente più ricalcolo a ogni lettera, anche con fixture da 16–32 canali). In cima alla tabella dei canali c'è il **Prefisso Parametro QLab** (es. `Beam12CH.` o `WashLED_`) con **Applica prefisso a tutti i canali**; i canali aggiunti dopo ricevono prefisso e numero in automatico. Il prefisso è concatenato senza spazi: `Beam12CH.` + `1pan` = `Beam12CH.1pan`. Cambiare prefisso sostituisce quello precedente, senza duplicarlo.
- **Scheda Rete — Bridge Virtuale Permanente (bridge1 / feth)**: riquadro con stato in tempo reale (feth0, feth1, bridge1, LaunchDaemon; aggiornato ogni 3 s) e due pulsanti. **Attiva Bridge1 Permanente** crea `feth0` ⇄ `feth1`, `bridge1` con entrambi come membri (porte «private», per evitare l'anello tra i due capi del cavo virtuale), gli indirizzi `2.0.0.1/8` e `10.0.0.1/8`, e installa `/Library/LaunchDaemons/com.artnetstage.bridge1.plist` (`RunAtLoad` + `StartInterval` 20 s) che esegue `/usr/local/libexec/artnetstage-bridge1.sh`, idempotente: ricrea ciò che manca al riavvio e dopo la ripresa dallo standby. **Disattiva Bridge1** scarica e rimuove il LaunchDaemon e distrugge feth0, feth1 e bridge1 (bridge1 resta solo se contiene altre interfacce non create da ArtNet Stage). Entrambe usano `NSAppleScript` con `do shell script … with administrator privileges` (password o Touch ID nativi). Il box «Bridge Virtuale Art-Net (bridge1)» della 2.4 resta invariato.
- **Formato file**: nessun cambio di versione del formato (3); campi opzionali nuovi `qlabPrefix` (profili fixture) e, in `qlab`, `textMarkers`, `regions`, `teleprompterMode`, `teleprompterLead`: i file ≤ 4.11 si aprono come prima.
- **Versione 4.12** (build 4.12): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.12», launcher e Informazioni). I nuovi publisher di `AppViewModel` seguono lo schema a `AnyPublisher<Void, Never>` tipizzati della 4.9.

### 4.13 — Bridge virtuale a un clic, schede Luci / Testo, Group Cue nel prompt IA
- **Bridge Virtuale Art-Net (scheda Rete)**: un solo box (il vecchio «Attiva collegamento feth su bridge1», che presupponeva un `bridge1` creato a mano, è stato eliminato). Causa degli errori `SIOCIFCREATE2: File exists`, `SIOCDRVSPEC set peer: Resource busy` e `interface bridge1 does not exist`: lo script ricreava `feth0`/`feth1` senza eliminare quelle rimaste bloccate e dava per scontato che `bridge1` esistesse. Ora **Attiva Bridge1 Permanente** (prompt nativo password / Touch ID via `NSAppleScript` e `do shell script … with administrator privileges`) esegue sempre: `ifconfig bridge1 destroy; ifconfig feth0 destroy; ifconfig feth1 destroy` (errori ignorati) e poi `feth0 create && feth1 create && feth0 peer feth1 && bridge1 create && bridge1 addm feth0 && bridge1 up && feth0 up && feth1 up && bridge1 inet <IP> netmask <MASK>`. IP e netmask si scrivono nel box (predefiniti `2.0.0.1` / `255.0.0.0`, menu «Preset» con `10.0.0.1`; validati prima dell'esecuzione). Installa anche il LaunchDaemon `/Library/LaunchDaemons/com.artnetstage.bridge1.plist` (`RunAtLoad` + controllo ogni 20 s) che ricostruisce il bridge **solo** se manca o è spento: con tutto in regola non tocca nulla. **Disattiva / Rimuovi Bridge1** scarica e cancella il LaunchDaemon e distrugge `bridge1`, `feth0` e `feth1`. Il pallino è verde («Attivo») solo se `bridge1` e `feth0` esistono e sono UP (flag `IFF_UP`, riletto ogni 3 s); i chip mostrano lo stato UP / DOWN di ogni interfaccia.
- **Finestra QLab: schede Luci / Testo** (due pulsanti sempre visibili in alto, fuori dallo scorrimento). **Luci**: genere musicale, luci coinvolte con colori / strobo / gobo / prisma / pixel, Pacchetto per l'IA. **Testo**: modalità `Cambio pagina netto` / `Testo unico scorrevole`, `Anticipo`, i box di testo delle regioni (o dei marker, se non ci sono regioni), Video Stage e font, `Copia Script Text Cue QLab 5`. La forma d'onda resta in entrambe e la scheda decide anche i marker mostrati (marker luci oppure marker di testo e regioni); il selettore sopra l'onda della 4.12 è stato sostituito dalle schede.
- **Pacchetto per l'IA**: regole ed esempio aggiornati; ogni script crea per prima cosa un Group Cue `make type "Group"` → `set mainGroup to last item of (selected as list)` → `set mode of mainGroup to timeline` → `set q name of mainGroup to "<Nome Luce> — <Titolo Brano>"` (il nome esatto è indicato per ogni luce nel pacchetto) e sposta ogni cue di quella luce con `move cue id newCueID to end of mainGroup`.
- **Versione 4.13** (build 4.13): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.13», launcher e Informazioni). Nessun nuovo publisher Combine: la catena in `AppViewModel` resta a `AnyPublisher<Void, Never>` tipizzati.

### 4.14 — Teleprompter a testo unico con scorrimento verticale pilotato dalle regioni
- **Scheda Testo, un solo campo di testo**: spariscono il selettore «Cambio pagina netto» / «Testo unico scorrevole» e i box di testo per marker o per regione. Al loro posto c'è un unico `BufferedTextEditor` dove si scrive o si incolla l'intera canzone come un file continuo. **Una riga vuota** (oppure una riga di separatore: `---`, `===`, `***`, `___`, `~~~`, `###`, `///`) delimita i blocchi; se nel testo c'è almeno un separatore, dividono i blocchi solo i separatori e le righe vuote restano spazi dentro il blocco.
- **Blocchi ⇄ regioni**: il 1° blocco va alla 1ª regione **cantata** della forma d'onda (in ordine di tempo), il 2° alla 2ª e così via. Ogni regione ha il flag **strumentale / cantata** (icona nota / microfono nell'elenco regioni, nell'editor della regione e nell'elenco «Regioni e blocchi» della scheda Testo): le regioni strumentali (Intro, Assolo, Finale) non ricevono testo e lo scorrimento resta fermo. Etichette note (Intro, Assolo, Finale, Outro… / Strofa, Ritornello, Bridge…) impostano da sole il flag. Blocchi in più confluiscono nell'ultima regione cantata, regioni cantate senza blocco restano ferme: in entrambi i casi l'interfaccia lo segnala.
- **Scorrimento dal basso verso l'alto, regione per regione**: il testo parte nella parte bassa dello schermo e sale; la «riga di lettura» sta nella fascia centrale / alta (12 % dell'altezza sopra il centro). Dentro ogni regione cantata il testo avanza **linearmente dalla prima riga del suo blocco alla prima riga del blocco successivo**: la velocità è righe-del-blocco ÷ `T_fine − T_inizio` della regione, quindi cambia da regione a regione; fra regioni e negli assoli il testo è fermo. Se prima della prima regione c'è tempo, un primo scorrimento di ingresso (fino a 4 s) porta il testo dal basso alla riga di lettura.
- **Anticipo (slider 0–5 s, passo 0,5)**: l'intero scorrimento è anticipato di X secondi, così ogni sezione di testo arriva nella fascia di lettura prima dell'inizio effettivo della sua regione: `pre wait = max(0, inizio − anticipo)`, `duration` = durata della regione (accorciata solo se l'anticipo viene tagliato a zero all'inizio del brano).
- **Colore del testo attivo**: quattro preset ad alta leggibilità su palco (Giallo brillante, Ciano, Verde lime, Bianco puro) più `ColorPicker` libero. Nell'anteprima la riga più vicina alla riga di lettura ha quel colore, le righe non ancora raggiunte restano in bianco tenue e quelle già passate in grigio semitrasparente. Nello script QLab tutto il testo ha il colore scelto (un Text Cue è un unico blocco: QLab non può evidenziare una riga sola).
- **Anteprima compatta** (16:9, in scala 1080 px) sincronizzata con la testina audio (`QLabClock`): mostra posizione, riga attiva, regione corrente e velocità in righe/s, usando la stessa `QLabTelePlan` dello script (stessa riga di lettura, stessa velocità, stesso anticipo).
- **`Copia Script Text Cue QLab 5`**: crea un Group Cue in modalità `timeline` con **un unico Text Cue** (tutto il testo, colore scelto in `rgbaColor`, font, `text alignment` centrato, Video Stage con `stage name`, posizione iniziale in basso, durata fino a fine dell'ultima regione cantata + 1 s) e **un Fade Cue per ogni regione cantata** che anima `translation y` del Text Cue (`do translation`, `translation x` 0, `video fade mode` assoluto), più un Fade Cue di ingresso. In testa allo script ci sono `rowHeight`, `readY`, `yDir` per calibrare l'altezza di riga e il verso dell'asse Y senza rigenerare lo script.
- **Correzione ai nomi QLab 5**: nello script della 4.9–4.13 `surface name`, `font family` e `font size` erano nomi della versione 4 e le impostazioni (saltate in silenzio) non venivano applicate; ora si usano `stage name` e il record `text format` con `fontFamily`, `fontSize` e `rgbaColor` (come da dizionario AppleScript di QLab 5).
- **Formato file**: versione del formato invariata (3); campi opzionali nuovi `teleprompterText` e `teleprompterColor` in `qlab` e `instrumental` nelle regioni. I file 4.12 / 4.13 si aprono come prima: i blocchi di testo delle regioni (o, senza regioni, i testi per marker della 4.9) vengono uniti nel testo unico alla prima apertura; le regioni senza testo diventano strumentali; il vecchio `teleprompterMode` viene ignorato. I marker di testo restano sulla forma d'onda come riferimento visivo (la riga N-esima della regione è mostrata accanto al marker), ma non influenzano lo script: lo scorrimento è per regioni.
- **Versione 4.14** (build 4.14): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.14», launcher e Informazioni). I nuovi publisher di `AppViewModel` (`$teleprompterText`, `$teleprompterColor`) seguono lo schema a `AnyPublisher<Void, Never>` tipizzati.

### 4.15 — Formato Schermo, Fill / Fit, font nell'anteprima, Annotazioni Pre-Testo
- **Formato Schermo** (scheda Testo, sezione «Testo / Teleprompter»): due modalità. **Proporzioni**: `16:9` (predefinito, 1920 × 1080), `4:3` (1440 × 1080), `21:9` (2520 × 1080), `16:10` (1728 × 1080), `9:16` verticale (1080 × 1920). **Pixel**: due campi numerici `Larghezza (px)` × `Altezza (px)` (64…16384, es. 1920 × 1080, 1280 × 720); con i pixel manuali valgono sempre i pixel scritti. Passando da Proporzioni a Pixel i campi partono dalle dimensioni del preset in uso. L'**anteprima** adatta il proprio `aspectRatio` al formato (altezza massima ≈ 340 pt, larghezza massima 460 pt) e mostra in basso a destra `larghezza × altezza · Fill/Fit`.
- **Modalità Stage Fill / Fit** (analoga a *Fill Stage* di QLab 5). **Fill**: il testo occupa la larghezza utile dello schermo (96 % della larghezza, margine di sicurezza del 2 % per lato); l'a-capo e il calcolo dello scorrimento verticale usano la larghezza piena del frame, e la riga di lettura resta fissa nella fascia centrale / alta (12 % sopra il centro), quindi le parole da cantare restano sempre nello stesso punto dello schermo. **Fit**: il blocco resta contenuto nel frame con i margini (80 % della larghezza), senza forzare la larghezza piena. Le righe lunghe vanno a capo da sole, misurando le parole con il font del Text Cue (Helvetica Neue, `QLabTextWrapper`): anteprima e script usano le stesse righe a schermo e la velocità di ogni regione è righe a schermo ÷ durata (`QLabTelePlan`). Una parola più larga dello schermo è segnalata (⚠︎) nella riga di stato del testo. Linee tratteggiate nell'anteprima mostrano i margini della larghezza utile.
- **Font direttamente nell'anteprima**: barra sopra lo schermo con `−` / `+` (2 pt), cursore 12…300, campo numerico in pt (1 pt = 1 px dello stage; Invio per confermare) e il numero di righe che stanno nello schermo. Cambia `teleprompterFontSize` (lo stesso valore salvato nel progetto e scritto nello script): altezza di riga, altezza totale del blocco (`totalRows × rowHeight`) e quindi tutti i `translation y` dei Fade Cue si ricalcolano. Lo Stepper «Font» della 4.14 è stato tolto dalla riga delle opzioni.
- **Annotazioni Pre-Testo**: campo dedicato sopra il testo della canzone (tonalità, tempo, attacco, istruzioni di palco). Sulla forma d'onda (scheda Testo) la **regione Annotazioni** è ambra, con etichetta «✎ …», trascinabile e ridimensionabile come le altre. Si crea con «Crea regione Annotazioni» (primo spazio libero dall'inizio, 8 s), con la casella «Annotazioni» nell'editor della regione (doppio click sull'etichetta) o dal menu delle etichette; ce n'è al massimo una e non riceve blocchi di testo. Tempi: le annotazioni sono a schermo da `max(0, inizio − anticipo)` a `fine − anticipo`, centrate in ambra; il testo principale parte subito dopo (`mainStart`) e il suo scorrimento di ingresso usa il tempo che resta fino alla prima regione cantata. Se la regione non inizia prima del primo scorrimento, o manca il testo, l'interfaccia lo segnala e le annotazioni non entrano nello script. L'anteprima mostra le annotazioni nel loro intervallo e lo schermo nero prima dell'inizio del Text Cue e dopo la sua fine.
- **`Copia Script Text Cue QLab 5`**: stesso Group Cue Timeline della 4.14, ora con (se c'è la regione Annotazioni) un Text Cue «Annotazioni — …» ambra e centrato (`pre wait` = inizio, `duration` = intervallo) prima del Text Cue del testo (`pre wait` = fine delle annotazioni). Per entrambi: `fill stage` = falso (Custom Geometry, necessaria ai Fade Cue di `translation y`), `fixed width` = larghezza dello stage in Fill e 0 (automatica) in Fit, `text alignment` centrato, `stage name`, `text format` (`fontFamily`, `fontSize`, `rgbaColor`); le righe sono già spezzate nello script, quindi QLab non rimanda a capo. `rowHeight`, `readY` e `totalRows` seguono pixel e font. Le impostazioni facoltative passano da `qlTry`: se la tua versione di QLab non le accetta vengono saltate. Da verificare sul tuo QLab (non verificabili da qui): l'unità di `fixed width` (si assume pixel dello stage) e il verso di `translation y` (`yDir`).
- **Formato file**: versione del formato invariata (3); campi opzionali nuovi `screenFormat`, `stageMode` e `annotationText` in `qlab` e `annotation` nelle regioni. I file ≤ 4.14 si aprono come prima (16:9, Fill, nessuna annotazione).
- **Versione 4.15** (build 4.15): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.15», launcher e Informazioni). I nuovi publisher di `AppViewModel` (`$teleprompterScreen`, `$teleprompterStageMode`, `$teleprompterAnnotations`) seguono lo schema a `AnyPublisher<Void, Never>` tipizzati (una `qlabPart.append(Self.trigger(…))` per publisher). Il piano del Teleprompter è in cache (`QLabPlanCache`): l'a-capo misura i testi e si ricalcola solo se cambia regioni, testo, annotazioni, font, formato, modalità o anticipo.

### 4.16 — Velocità di scorrimento per regione, Annulla / Ripristina della finestra QLab
- **Velocità per regione**: ogni regione cantata ha un moltiplicatore `speed` da **0,25× a 3,0×** (predefinito 1,00×, salvato nel progetto come campo opzionale della regione). Si regola con cursore, campo numerico e azzeramento (↺) nell'**elenco delle regioni** (scheda Testo, sotto la forma d'onda), nell'**editor della regione** (doppio click sull'etichetta sulla waveform) e nell'elenco **«Regioni e blocchi»** del box Testo / Teleprompter. Le regioni strumentali e la regione Annotazioni non scorrono: il controllo è disattivato.
- **Come agisce**: lo spostamento base del blocco di una regione (`toRow − fromRow`, in righe a schermo) viene **moltiplicato per la velocità**, nella stessa durata della regione: la riga di lettura va da `fromRow` a `endRow = fromRow + speed × (toRow − fromRow)`, quindi la velocità in righe/s diventa `speed × righe del blocco ÷ durata`. Con 1,00× tutto è identico alla 4.15. L'anteprima mostra `×velocità` nell'etichetta e usa le stesse posizioni dello script.
- **Riallineamento**: se `endRow` non coincide con la prima riga del blocco successivo (velocità ≠ 1,00×), subito dopo la fine della regione il testo va a quella riga (`catchUp`: al massimo 1 s, dentro lo spazio libero fino alla regione seguente; con regioni adiacenti è uno scatto immediato). Così ogni blocco parte sempre dalla sua riga e un valore diverso da 1,00× non sposta il resto del brano. Con velocità < 1,00× le ultime righe del blocco non vengono raggiunte; con velocità > 1,00× il testo supera la fine del blocco e poi torna indietro. L'elenco «Regioni e blocchi» indica quante righe scorrono davvero e se c'è il riallineamento.
- **Script `Copia Script Text Cue QLab 5`**: il Fade Cue di ogni regione porta `translation y` a `yFor(endRow)` (stessa formula, stessa durata e `pre wait`); dove serve, un Fade Cue «Riallineamento — …» (`pre wait` = fine della regione, durata fino a 1 s, 0 = scatto) riporta il testo alla prima riga del blocco successivo. Il commento di ogni Fade Cue riporta moltiplicatore, righe percorse e righe/s.
- **Annulla / Ripristina della finestra QLab** (`QLabHistory`, `undoStack` / `redoStack`): istantanee leggere dello stato annullabile della finestra — marker luci, marker di testo, regioni (tempi, durate, velocità, flag strumentale / annotazione, colore), luci coinvolte con posizioni e configurazioni (colori, strobo, gobo, prisma, pixel), genere, anticipo, corpo del font, colore del testo, formato schermo e modalità Stage. Le raffiche (slider, digitazione di un'etichetta) si fondono in un solo passo (0,45 s di pausa); i trascinamenti di marker e regioni scrivono nel modello solo al rilascio, quindi sono un passo solo. Fino a 200 passi; la cronologia riparte da zero all'apertura di un progetto e non viene salvata nel file.
- **⌘Z / ⇧⌘Z**: le voci del menu Modifica restano le stesse (non sono più mai disattivate) e scelgono cosa annullare. 1) Se il focus è dentro un campo di testo modificabile (`NSTextField`, `TextEditor`, anche nei popover) vale prima l'undo / redo **nativo del testo**; i testi liberi (testo della canzone, Annotazioni Pre-Testo, suggerimenti delle luci, nome del Video Stage) non sono nelle istantanee. 2) Se il testo non ha più nulla da annullare, oppure il focus non è in un campo, e la finestra QLab è quella attiva (anche con un suo popover in primo piano) si annulla / ripristina l'ultima azione della finestra QLab; il campo di testo con il focus lo rilascia prima, così la sua bozza non riscrive un valore vecchio. 3) Con la finestra principale in primo piano vale la cronologia della scena, come prima. Dalla 4.16 il controllo del focus riconosce anche i `TextEditor`, che non sono field editor: nelle versioni precedenti ⌘Z in un `TextEditor` annullava la scena invece del testo.
- **Pulsanti nella barra superiore** della finestra QLab: `arrow.uturn.backward` (Annulla, ⌘Z) e `arrow.uturn.forward` (Ripristina, ⇧⌘Z), a destra del titolo; si attivano e si disattivano in base agli stack.
- **Formato file**: versione del formato invariata (3); unico campo opzionale nuovo `speed` nelle regioni. I file ≤ 4.15 si aprono come prima (tutte le velocità a 1,00×).
- **Versione 4.16** (build 4.16): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.16», launcher e Informazioni). Nessun nuovo publisher in `AppViewModel` (la velocità sta dentro `$regions`, già osservato); `QLabHistory` usa un elenco esplicito di `AnyPublisher<Void, Never>` tipizzati, uno per riga, come `SceneHistory`.

### 4.17 — Scorciatoie file ⌘O / ⌘S / ⇧⌘S, prisma a cerchi concentrici con mini-anteprima
- **Comandi file globali** (menu File, `CommandGroup(replacing: .newItem)` e `.saveItem`; valgono con la finestra Stage 3D o QLab in primo piano): **Apri…** (⌘O, `NSOpenPanel`), **Salva** (⌘S) e **Salva con nome…** (⇧⌘S, sempre `NSSavePanel`). Titolo, tasto, simbolo e suggerimento stanno in un solo tipo, `FileCommand`, usato anche dai pulsanti della barra in alto (cartella, salva, salva con nome) e da «Apri da File…» della schermata di avvio; tutti passano da `AppViewModel.perform(_:)`.
- **Salva** scrive subito nel file `.artnetstage` già aperto o salvato e azzera `isDirty` (stato «Salvato» nel footer, pallino del titolo spento). Se il progetto è nuovo, senza percorso su disco, apre da solo «Salva con nome…». Se un campo di testo ha il focus, prima ne chiude la modifica (le bozze di `BufferedTextField`, `DecimalTextField` e degli editor di testo entrano nel modello) e dopo il salvataggio rimette il cursore dov'era: il file contiene anche l'ultima frase digitata.
- **Apri…** chiede conferma se il progetto corrente ha modifiche non salvate («Vuoi salvare le modifiche … prima di aprirne un altro?» con Salva / Non salvare / Annulla); lo stesso vale per Nuovo Progetto, progetti recenti e apertura dal Finder, ognuno con la propria frase.
- **Prisma a livelli concentrici** (scheda **Luci** → profilo fixture → «Prisma radiale», solo per i profili con canale Prisma). Il disegno del prisma è fatto da **1 a 4 livelli** (cerchi concentrici, raggi equidistanti: il livello `i` di `n` sta a `(i + 1)/n` dell'apertura massima) più un **punto centrale** facoltativo. Per ogni livello si scelgono le **copie del gobo da 1 a 24** (campo numerico + stepper) e lo **sfalsamento angolare** in gradi (−180…180, dall'alto in senso orario). Pulsanti «Sfalsa alterni» (i livelli pari ruotano di mezzo passo) e «Allinea», menu **Modelli** (un livello da 6 / da 8, centro + 6, centro + 6 + 12 sfalsato, 3 e 4 livelli). Quando si aumentano i livelli, quelli nuovi partono con 6 · 12 · 18 · 24 copie.
- **Un disegno per ogni modalità**: l'editor ha due schede, «Fisso» (intervallo DMX di prisma inserito fermo) e «Rotazione» (intervallo di rotazione). La rotazione usa di default la stessa geometria del fisso («Stessa geometria del prisma fisso»); togliendo la spunta si può dare alla rotazione livelli e copie diversi. Il prisma spento è sempre il fascio singolo.
- **Mini-anteprima circolare live** (`PrismLayoutPreview`, sfondo nero, nucleo bianco con alone nel colore del livello) accanto ai controlli, oppure subito sotto se il pannello è stretto. Si aggiorna a ogni modifica (livelli, copie, sfalsamento, punto centrale) e mostra gli stessi punti che disegna la vista 3D; con «Anteprima in rotazione» nella scheda Rotazione il disegno gira (il punto centrale resta fermo). In sotto-riga indica `centro + 6 + 12 = 19 sotto-fasci`. Anche la scheda **Luci** di QLab, sotto ogni impostazione del prisma, mostra in sola lettura la geometria con una mini-anteprima.
- **Vista 3D (SceneKit)**: `FixtureRenderer` costruisce tanti sotto-fasci (cono + macchia a terra) quanti ne servono alla geometria più numerosa e, quando il canale Prisma è nell'intervallo corrispondente, mostra quelli del disegno attivo: livello `i` inclinato di `(i + 1)/n` dell'apertura del prisma, copie equidistanti con il loro sfalsamento, punto centrale sull'asse. Con il canale «Prisma rotazione» dedicato sopra 0 vale la geometria di Rotazione. Fino a 24 sotto-fasci (massimo delle versioni precedenti) tutto resta come prima, con la stessa luminosità per copia; oltre 24 la luminosità di ciascuna copia scende con la radice del rapporto (24/N) e, a testa e prisma fermi, i raggi si ricalcolano al massimo ogni 0,1 s.
- **Pacchetto per l'IA («Copia Pacchetto per IA»)**: nella legenda di ogni fixture con prisma la riga `Prism` è seguita dalla **geometria strutturata** del prisma fisso e di quello in rotazione: numero di livelli, riepilogo `centro + 6 + 12 = 19 sotto-fasci`, una riga per livello (copie, raggio in % del massimo, sfalsamento) e gli stessi dati in forma compatta (`{"center":true,"levels":[{"level":1,"copies":6,"offsetDeg":0},…],"total":19}`). Nelle «Scelte dell'utente» ogni impostazione del prisma riporta la geometria con cui si presenta. I valori DMX non cambiano.
- **Formato file**: versione invariata (3). I profili fixture hanno due campi opzionali nuovi, `prismStaticLayout` e `prismRotLayout`. I file ≤ 4.16 si aprono come prima (un solo livello di `prismFacets` copie); un profilo 4.17 aperto con una versione precedente mostra quel livello singolo.
- **Versione 4.17** (build 4.17): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.17», launcher e Informazioni). Le catene Combine di `AppViewModel` restano divise in sotto-espressioni `AnyPublisher<Void, Never>` tipizzate (nessun nuovo publisher: i profili fixture sono già osservati con `patch.$library` e `patch.$patched`).
- **Rifinitura 4.17 — Ruota Colori: slot multi-colore** (scheda **Luci** → profilo fixture → «Colore del fascio» → Ruota Colori). Ogni intervallo DMX ha ora un elenco di colori (`colors`, da 1 a 8) invece di un colore solo. Accanto a ogni slot (per esempio `90–119` Celeste-Rosa) i pulsanti **+** e **−** aggiungono o tolgono l'ultimo colore (ne resta sempre almeno uno): **1 colore = fascio pieno, 2 colori = mezzo colore (split: il fascio è diviso a metà, primo colore a sinistra), 3 o più = fascio diviso in N spicchi uguali** (dall'alto, in senso antiorario). A sinistra di ogni riga c'è l'**anteprima circolare** dello slot (pieno / metà / spicchi) e sopra l'elenco una striscia con la sequenza fisica degli slot. I file ≤ 4.16 (un solo `colorHex`) si aprono come slot a un colore; i file nuovi scrivono anche `colorHex` (il primo colore), così una versione precedente mostra comunque lo slot pieno.
- **Vista 3D degli spicchi**: con la ruota ferma su uno slot a più colori, `BeamVisual` sostituisce il cono (e il suo nucleo) con N spicchi di cono, ciascuno nel suo colore; con un gobo i raggi sono divisi per spicchio (`GoboMask.rays(grid:sector:)`) e anche i sotto-fasci del prisma ereditano gli spicchi. La macchia a terra usa un'immagine già divisa e colorata (`SectorImages`, anche sopra la maschera del gobo) ruotata come il gobo rispetto al fascio. Durante il transito tra due slot la ruota continua a mescolare i colori medi, come prima. **Limite noto**: la luce reale di SceneKit (`SCNLight`, quella che illumina palco, oggetti e manichini) usa il **colore medio** dello slot, non gli spicchi.
- **Cambio Colori Automatico (Color Scroll)**: sotto la ruota, la sotto-sezione «Cambio Colori Automatico (Color Scroll)» (interruttore «Attivo») definisce una zona DMX (di partenza **140–255**) in cui il canale non seleziona più uno slot: la ruota **scorre da sola** attraverso tutti gli slot (valori DMX crescenti, poi ricomincia), un passo di slot per ogni «cambio colore». La **velocità massima** è in Hz (cambi colore al secondo, 0,1–30; predefinita 4 Hz) e vale al 100 %; la velocità al valore DMX attuale è data da una **curva a punti** DMX → % (partenza `DMX 140 = 100 %` → `DMX 198 = 5 %` → `DMX 255 = 100 %`). Si possono **aggiungere, modificare ed eliminare i punti** (almeno uno), scegliere l'interpolazione **Morbida** (curva a S) o **Lineare**, e vedere la curva in una piccola anteprima grafica (X = DMX dall'inizio alla fine della zona, Y = 0–100 %) con un cursore «Prova» che indica % e cambi/s a un valore DMX. «Curva standard» e «Tutto al 100 %» sono scorciatoie. Se la zona si sovrappone a degli slot, vale il Color Scroll (avviso arancione nell'editor).
- **Vista 3D del Color Scroll**: quando il valore del canale Color Wheel cade nella zona, `FixtureRenderer` fa avanzare una fase di `cambi/s × dt` e mostra lo slot corrispondente (con i suoi spicchi) a scatti, esattamente alla velocità della curva; uscendo dalla zona la ruota riparte dallo slot raggiunto con il transito fisico di sempre. Il pulsante «Test» sceglie, se può, slot fuori dalla zona.
- **Pacchetto per l'IA e QLab**: nella legenda della luce ogni slot a più colori è descritto («mezzo colore (split): a sinistra `#…` e a destra `#…`», «3 spicchi uguali …»); la riga **Color Scroll** riporta la zona DMX, la velocità massima, l'interpolazione, la **curva a punti** (`DMX 140 = 100 % → DMX 198 = 5 % → …`) e una **tabella valore DMX → % → cambi/s → secondi per cambio**, così l'IA sa quale valore scegliere per una certa velocità; gli slot sovrapposti alla zona indicano i soli valori ancora selezionabili e le «Scelte dell'utente» non usano mai un valore coperto dal Color Scroll. Nel selettore colori della scheda **Luci** di QLab ogni slot ha la sua anteprima circolare (pieno / metà / spicchi).
- **Formato file**: versione invariata (3). Ogni slot ha il campo nuovo `colors` (accanto a `colorHex`) e il canale Color Wheel il campo opzionale `colorScroll` (`enabled`, `from`, `to`, `maxHz`, `smooth`, `points`).

### 4.18 — Intervalli Intensità, oscillazione e alternanza gobo, anteprima live per canale
- **Intervalli DMX per l'Intensità** (scheda **Luci** → profilo fixture → «Intensità (Dimmer)», per i profili con canale Dimmer). Interruttore «Intervalli DMX personalizzati»: spento il canale resta **0–255 lineare** come nei progetti esistenti; acceso compaiono due intervalli, **Intensità Spenta (Blackout)** (`Inizio – Fine`, di partenza `0 – 7`, fascio a 0 %) e **Intensità che Aumenta (0 % → 100 %)** (di partenza `8 – 134`, luminosità lineare da 0 % all'inizio a 100 % alla fine). Sopra la fine dell'intervallo che aumenta il fascio resta al 100 %; se i due intervalli si sovrappongono vale «Spenta». Sotto i campi c'è un grafico valore DMX → luminosità con un cursore «Prova». Vale in vista 3D, nel «Test» e nel Pacchetto per l'IA.
- **Oscillazione del gobo (Gobo Shake)** (sezione **Gobo**). Uno o più intervalli DMX (`Da – A`), ciascuno con andamento **da piano a veloce** oppure **da veloce a piano** e frequenza **min / max in Hz** (interpolazione lineare lungo l'intervallo), più un'**ampiezza ±gradi** comune (predefinita 12°). In vista 3D (`FixtureRenderer`) ruota **solo l'immagine del gobo** attorno all'asse del fascio: i raggi della maschera nel cono e l'immagine della macchia a terra oscillano, il pan e il tilt della testa mobile restano quelli del DMX. L'immagine è quella dello slot gobo che contiene lo stesso valore DMX; senza gobo sagomato (aperto) non c'è nulla da far oscillare. Funziona anche con i sotto-fasci del prisma.
- **Alternanza Gobo Automatica** (sezione **Gobo**, sotto-sezione con interruttore «Attivo»). Zona DMX (di partenza **160 – 255**) e **velocità massima in Hz** (cambi gobo al secondo, 0,1–30, di partenza 4); **curva di velocità a punti** DMX → % (di partenza `DMX 160 = 100 %` → `DMX 208 = 5 %` → `DMX 255 = 100 %`) con punti aggiungibili, modificabili ed eliminabili, interpolazione **Morbida** o **Lineare**, anteprima grafica e cursore «Prova». Nella zona il canale non seleziona più uno slot: la fixture alterna da sola tutti i gobo configurati (per valori DMX crescenti, poi ricomincia), un passo per ogni cambio alla velocità data dalla curva; gli slot interamente dentro la zona non fanno parte del ciclo e avvisi arancioni segnalano le sovrapposizioni. L'editor della curva è lo stesso del Color Scroll (`ScrollCurveEditor`, protocollo `ScrollCurve`): `ColorScrollConfig` (4.17) e `GoboScrollConfig` condividono matematica, pulizia dei valori e testi per l'IA.
- **Anteprima live per ogni parametro** (scheda **Luci**, sotto ogni canale mappato). Pulsante **Anteprima** (occhio, evidenziato quando è attivo) e **slider rapido 0–255**. Attivandola, le luci che usano il profilo (se una di esse è selezionata nella scena 3D, solo quella) si comportano come se quel canale ricevesse il valore dello slider, con tutti gli altri a riposo: **fascio bianco** (dimmer a piena luce, shutter aperto, prisma spento, gobo aperto, pan/tilt al centro, colore bianco o slot più bianco della ruota). Per Rosso/Verde/Blu/Bianco (e i pixel) gli altri colori sono a 0, così si vede solo quel colore; per «Prisma rotazione» il prisma viene inserito fisso. Si vedono in tempo reale movimento, colore, oscillazione e alternanza gobo, prisma concentrico, strobo, fumo. **Nessun pacchetto Art-Net e nessun pulsante «Test»**: è solo stato di rendering (`FixtureRenderer.channelPreview`), non entra nel DMX, nella cronologia annulla/ripristina né nello stato «Modificato». Disattivandola, cambiando profilo, cambiando scheda o eliminando il canale, le luci tornano subito al DMX reale. Macro, Reset e canali generici non hanno anteprima.
- **Pacchetto per l'IA («Copia Pacchetto per IA»)**: la riga Dimmer riporta, con gli intervalli personalizzati, `Spenta` / `Aumenta` / `100 %` e una tabella percentuale → valore DMX (con una regola che chiede di convertire in percentuale ogni valore dimmer scritto nelle istruzioni generali); la riga Gobo aggiunge gli **intervalli di oscillazione** (andamento, frequenze agli estremi, ampiezza e valori di esempio) e l'**alternanza automatica** (zona, velocità massima, interpolazione, curva `DMX 160 = 100 % → DMX 208 = 5 % → …` e tabella valore DMX → % → cambi/s → secondi per cambio). Gli slot gobo coperti dall'alternanza indicano i soli valori ancora selezionabili e le «Scelte dell'utente» non usano mai un valore coperto.
- **Limiti noti**: la luce reale di SceneKit (quella che illumina palco e oggetti) usa il gobo fermo e il colore medio; con uno slot colore a spicchi e un gobo che oscilla, anche gli spicchi del cono a raggi ruotano insieme al gobo; con il prisma e un'alternanza gobo molto veloce (decine di cambi al secondo) la ricostruzione dei raggi dei sotto-fasci può pesare.
- **Formato file**: versione invariata (3). Campi opzionali nuovi nei profili fixture: `dimmerRanges` (`offFrom`, `offTo`, `rampFrom`, `rampTo`), `goboShakes` (`from`, `to`, `direction`, `minHz`, `maxHz`), `goboShakeAmplitude` e `goboScroll` (`enabled`, `from`, `to`, `maxHz`, `smooth`, `points`). I file ≤ 4.17 si aprono come prima (Dimmer 0–255 lineare, nessuna oscillazione né alternanza).
- **Versione 4.18** (build 4.18): `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.18», schermata di avvio e Informazioni). Le catene Combine di `AppViewModel` restano divise in sotto-espressioni `AnyPublisher<Void, Never>` tipizzate: nessun nuovo publisher (i profili fixture sono già osservati con `patch.$library` e `patch.$patched`; l'anteprima di un canale non è un dato di progetto).

### 4.19 — Prestazioni: digitazione istantanea, schede sempre in memoria, salvataggio in background, menu File
- **Digitazione istantanea (`FastBufferedTextField` / `FastBufferedTextEditor`, `Views/FastBufferedText.swift`).** Ogni campo di testo che scrive nel modello (scheda Luci, nomi canali/slot/modelli, nomi e IP in Rete, nomi fixture e oggetti del Palco, parametri e note QLab, marker e regioni, nome dello stage, testo unico del Teleprompter, annotazioni pre-testo, suggerimenti per l'IA…) usa una bozza `@State` locale: i caratteri digitati non toccano né `AppViewModel` né i `@Published` dei modelli, quindi non scatenano il ricalcolo della gerarchia SwiftUI né dei listener Combine. Il valore entra nel modello **dopo 400 ms senza digitare** (timer su thread a bassa priorità, `Task(priority: .utility)`; la scrittura nel modello, che pubblica `@Published`, avviene sul thread principale perché SwiftUI lo richiede), **quando il campo perde il focus** (`@FocusState`), **con Invio** (`onSubmit`), quando la vista scompare e **subito prima di qualsiasi salvataggio** (`TextBufferHub.shared.flushAll()`: ogni campo si iscrive al registro quando compare). I campi con `debounce: nil` (tempi `MM:SS.cc`, prefisso dei canali…) scrivono solo con Invio, perdita del focus o salvataggio. `BufferedTextField` / `BufferedTextEditor` della 4.2 sono sostituiti da questi due componenti. I campi numerici (`DecimalTextField`, `TextField(value:format:)`) erano già a conferma (Invio / perdita del focus) e vengono chiusi dal salvataggio con `makeFirstResponder(nil)`.
- **Meno ridisegni.** (1) L'anteprima di un canale (4.18) non è più un `@Published` di `AppViewModel` ma vive in `ChannelPreviewStore` (`vm.previewStore`), osservato solo dai controlli «Anteprima»: lo slider non ridisegna più le schede. (2) Le statistiche di ricezione (Hz, pacchetti, mittente, universi attivi) vivono in `ArtNetStats` (`server.stats`), osservato solo dal monitor DMX e dalla pillola «Art-Net in ricezione». (3) `isDirty` non viene più riassegnato a `true` a ogni modifica (un `@Published` notifica anche senza cambiare valore). (4) Il menu `ProjectCommands` non osserva più il ViewModel. (5) Cambiare solo i nomi di un profilo (modello, canali, slot colore e gobo, parametri QLab) non ricostruisce più il modello 3D del faro (`FixtureProfile.renderingIdentity`). Il tempo di riproduzione audio (`QLabClock`) era già un sub-store dalla 4.x.
- **Schede sempre in memoria.** Le 5 schede della finestra principale (Rete, Catena, Luci, Palco, DMX) sono costruite e montate tutte fin dall'apertura (niente più caricamento alla prima visita) in uno `ZStack` con `.opacity`, `.allowsHitTesting` e `.zIndex` secondo la scheda attiva. Nella finestra QLab le sezioni **Luci** e **Testo** (e, nella card A, l'elenco marker luci e la struttura del testo) sono montate insieme con lo stesso schema (`keepAliveSection`); la sezione nascosta non occupa altezza. La finestra QLab è **pre-inizializzata**: un secondo dopo l'apertura del progetto viene creata e subito nascosta, e la X rossa / ⌘W la nascondono invece di distruggerla (l'audio si ferma, come prima), quindi il pulsante «QLab» la mostra all'istante.
- **Salvataggio asincrono.** Prima di salvare si portano nel modello bozze e campo in focus (`flushAll()` + `NSApp.keyWindow?.makeFirstResponder(nil)`); poi lo snapshot (`makeProject()`) viene codificato in JSON **compatto** (niente `.prettyPrinted`, chiavi ordinate) e scritto in modo atomico (`.atomic`) in un `Task.detached(priority: .userInitiated)`. Al termine, sul `MainActor`, si aggiornano `currentFileURL` e `isDirty` — che resta `true` se nel frattempo hai modificato altro — e il footer mostra «Salvataggio…» finché il file non è su disco. Ogni snapshot ha un numero progressivo (`SaveGate`): uno più vecchio non sovrascrive mai uno più recente. Prima di chiudere l'app, aprire o creare un altro progetto il salvataggio resta sincrono, perché il file deve essere già su disco.
- **Menu File.** `ProjectCommands` elenca esplicitamente `CommandGroup(replacing: .newItem)` con **Nuovo Progetto ⌘N** e **Apri… ⌘O**, e `CommandGroup(replacing: .saveItem)` con **Salva ⌘S** e **Salva con nome… ⇧⌘S**. Valgono con la finestra principale e con la finestra QLab in primo piano; senza file su disco, ⌘S apre «Salva con nome…».
- **Formato file e versione.** Formato invariato (3): cambia solo il modo di scrivere (compatto); i file delle versioni precedenti si aprono come prima. Versione **4.19** (build 4.19) in `build_app.sh`, `Info.plist`, `AppInfo` (footer «ArtNet Stage 4.19», schermata di avvio, Informazioni). Le catene Combine di `AppViewModel` restano divise in sotto-espressioni `AnyPublisher<Void, Never>` tipizzate (nessun nuovo publisher).
- **Limiti noti.** Il timer di 400 ms dorme su un thread a bassa priorità ma la scrittura nel modello deve avvenire sul thread principale (scrivere un `@Published` da un altro thread è vietato da SwiftUI). Con tutte le schede montate l'avvio costruisce 5 pannelli invece di uno e usa più memoria. La finestra QLab pre-inizializzata può far balenare per un istante una finestra vuota alla prima creazione. Il codice non è stato compilato in questo ambiente.
