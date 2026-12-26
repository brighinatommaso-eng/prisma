# App musicale privata — design

**Data:** 2026-09-12
**Stato:** proposta, in attesa di approvazione
**Nome in codice:** Prisma

---

## 1. Obiettivo

Un'app musicale personale su un solo iPhone, con libreria offline. L'utente cerca un brano, lo scarica sul telefono attraverso un backend self-hosted basato su yt-dlp, e lo ascolta senza rete. Quello che è sul server ma non ancora sul telefono si ascolta in streaming finché il server risponde: il file locale, quando c'è, vince sempre.

### Cosa deve fare

- Cercare brani, album e artisti con metadata puliti (titolo, artista, album, durata, copertina).
- Scaricare l'audio sul server, taggarlo, e trasferirlo sull'iPhone.
- Riprodurre offline con controlli di sistema (lock screen, AirPods, Centro di Controllo).
- Riprodurre in streaming dal proprio server i brani non ancora scaricati, con gli stessi controlli di sistema, e tornare ai soli brani locali quando il server non è raggiungibile.
- Importare le playlist esportate dall'app Demus: ricreare la playlist con lo stesso nome e
  lo stesso ordine, mettere ogni brano nei preferiti e scaricarlo su server e iPhone.
- Funzionare identica in casa e fuori, senza esporre porte su internet.
- Avere un'interfaccia curata, conforme a Liquid Glass, chiara o scura come il sistema.

### Cosa NON deve fare (fuori scope, esplicito)

| Fuori scope | Motivo |
|---|---|
| Pubblicazione su App Store | Verrebbe rifiutata. La distribuzione è sideload personale. |
| Multi-utente / account | Un solo utente, un solo dispositivo. |
| App CarPlay dedicata | Richiede un entitlement che Apple concede solo ad account a pagamento approvati. I controlli su schermo auto arrivano comunque via `MPRemoteCommandCenter`. |
| Sincronizzazione playlist con servizi esterni | Non serve. |
| Testi, radio, raccomandazioni algoritmiche | Complessità sproporzionata rispetto al valore. |
| Widget e Live Activity | Richiedono target aggiuntivi. Eventuale fase successiva. |

### Criteri di successo

1. Da "cerco un brano" a "ce l'ho sul telefono" in meno di 30 secondi su rete domestica.
2. L'app riproduce in modalità aereo senza alcun degrado: tutto quello che è scaricato si ascolta, e quello che non lo è dice perché non si può ascoltare invece di restare in attesa.
3. I download proseguono con l'app in background o schermo bloccato.
4. La libreria sopravvive a un aggiornamento dell'app (nessuna perdita di file).
5. Un brano che è solo sul server parte in streaming, e se il server sparisce a metà la riproduzione continua dal primo brano scaricato della coda, dicendo cosa è successo.

---

## 2. Architettura generale

```
┌─────────────────────────────┐         ┌──────────────────────────────┐
│  your-server                │         │  iPhone                      │
│  Ubuntu 24.04 · Docker      │         │  iOS 26                      │
│                             │         │                              │
│  ┌───────────────────────┐  │         │  ┌────────────────────────┐  │
│  │ container: harmonia   │  │◄────────┼──┤ SwiftUI app            │  │
│  │  FastAPI              │  │Tailscale│  │  SwiftData (libreria)  │  │
│  │  ytmusicapi (ricerca) │  │ MagicDNS│  │  URLSession background │  │
│  │  yt-dlp + ffmpeg      │  │         │  │  AVQueuePlayer         │  │
│  │  mutagen (tag)        │  │         │  │  File system locale    │  │
│  │  Pillow (palette)     │  │         │  └────────────────────────┘  │
│  │  SQLite (catalogo)    │  │         └──────────────────────────────┘
│  └───────────┬───────────┘  │
│              │              │
│   /mnt/nas/musica/*.m4a     │
└─────────────────────────────┘
```

Tre unità indipendenti, ognuna testabile da sola:

- **Backend** — non sa nulla dell'iPhone. Espone una API HTTP. Testabile con `curl`.
- **App** — non sa nulla di yt-dlp. Parla solo la API. Testabile con un server finto.
- **Pipeline di build** — non sa nulla delle altre due. Prende un progetto Xcode, sputa un `.ipa`.

Il contratto tra backend e app è l'unico punto di accoppiamento, ed è un file OpenAPI generato automaticamente da FastAPI.

---

## 3. Backend

### 3.1 Stack

Container Docker singolo su `your-server`, gestito via `docker compose`, visibile in CasaOS.

| Componente | Ruolo |
|---|---|
| FastAPI + uvicorn | API HTTP |
| ytmusicapi | ricerca su YouTube Music |
| yt-dlp | download |
| ffmpeg | remux / transcodifica di fallback |
| mutagen | scrittura tag e copertina |
| Pillow | estrazione palette dalla copertina |
| SQLite | catalogo e coda job |

### 3.2 La scelta del formato audio (decisione non ovvia)

YouTube offre come audio migliore Opus in contenitore WebM. **AVPlayer su iOS non riproduce Opus in WebM.** Transcodificare Opus → AAC significa una seconda perdita di qualità su un file già lossy.

Soluzione: scaricare direttamente la traccia **AAC in contenitore M4A** che YouTube già fornisce (itag 140, 128 kbps), senza ricodifica. È un copy puro, istantaneo, e nativamente supportato da AVPlayer. Se per un video specifico l'M4A non esiste, si scarica Opus e si transcodifica ad AAC 192 kbps come fallback.

```
-f 'bestaudio[ext=m4a]/bestaudio'
→ se non m4a: ffmpeg -c:a aac -b:a 192k
```

Il contenitore M4A supporta anche i tag MP4 con copertina incorporata, quindi i metadata viaggiano dentro al file e sopravvivono a qualunque cosa.

### 3.3 Estrazione della palette lato server

Il player usa i 4 colori dominanti della copertina per il suo campo colore (§5.4). Farlo sul telefono significherebbe analizzare un'immagine ad ogni cambio traccia.

Si fa invece **una volta sola, sul server, al momento del download**: Pillow quantizza la copertina, si scartano i colori troppo scuri o desaturati, si ordinano per frequenza, si salvano quattro hex in SQLite. L'app li riceve già pronti dentro il JSON del brano. Costo sul telefono: zero.

### 3.4 Modello dati

```sql
tracks(
  id TEXT PRIMARY KEY,        -- videoId YouTube
  title TEXT, artist TEXT, album TEXT,
  duration_s INTEGER,
  file_path TEXT,
  file_bytes INTEGER,
  artwork_path TEXT,
  palette TEXT,               -- JSON: ["#ff2e7e","#ff9a1f","#7b2ff7","#00d4c8"]
  added_at INTEGER
)

jobs(
  id INTEGER PRIMARY KEY,
  track_id TEXT,
  state TEXT,                 -- queued | running | done | failed
  progress REAL,              -- 0.0–1.0
  error TEXT,
  created_at INTEGER
)
```

### 3.5 API

| Metodo | Path | Note |
|---|---|---|
| `GET` | `/search?q=&type=songs\|albums\|artists` | ytmusicapi, nessun download |
| `POST` | `/downloads` | body `{video_id}` → crea job, risponde 202 |
| `GET` | `/downloads` | stato di tutti i job |
| `DELETE` | `/downloads/{job_id}` | annulla |
| `GET` | `/library` | brani pronti, con palette |
| `GET` | `/library/delta?since=` | solo le modifiche dal timestamp — sincronizzazione incrementale |
| `GET` | `/tracks/{id}/file` | il file audio, **con supporto Range** |
| `GET` | `/tracks/{id}/artwork` | JPEG copertina |
| `GET` | `/health` | versione yt-dlp, spazio disco, numero brani, `missing_files` (§3.8) |
| `POST` | `/import/demus` | body = file `.playlist` grezzo → playlist letta, nessuna scrittura (§3.9) |
| `POST` | `/repair` | riaccoda i brani con file mancante o SHA errato; `?dry_run=true` elenca soltanto (§3.8) |

**Range — verificato:** `FileResponse` di Starlette **1.6.0 implementa le richieste Range** (`_parse_range_header`, `_handle_single_range`, `_handle_multiple_ranges`), quindi non serve implementarlo a mano. Misurato sul deploy, non dedotto dalla documentazione: `curl -r 0-1023` risponde `206` con `content-range: bytes 0-1023/7069872` e 1024 byte esatti; una richiesta senza header `Range` risponde `200` con il file intero; scaricando lo stesso file in due metà e concatenandole, lo sha256 coincide con quello nel database. `accept-ranges: bytes` è annunciato sia sul 200 sia sul 206. Resta valido il motivo per cui serve: senza Range un download interrotto al 90% ripartirebbe da zero. Da riverificare se la versione di Starlette cambia.

**Coda:** un singolo worker asyncio che consuma la tabella `jobs`. Niente Celery, niente Redis: il carico è un utente e un download alla volta. Aggiungere un broker sarebbe complessità senza beneficio.

### 3.6 Il problema yt-dlp

yt-dlp si rompe periodicamente, senza preavviso, quando YouTube cambia qualcosa lato server. È il singolo punto di fragilità più prevedibile dell'intero progetto.

Mitigazione, tre livelli:
1. `pip install -U yt-dlp` all'avvio del container.
2. Restart automatico del container ogni notte (`restart: unless-stopped` + cron).
3. `/health` espone la versione di yt-dlp e la data dell'ultimo download riuscito, così quando qualcosa smette di funzionare la diagnosi è immediata invece che un'ora di confusione.

### 3.7 Storage e rete

I file finiscono in `/mnt/nas/musica/`, montato nel container. Puntando **Navidrome** (già disponibile nell'app store di CasaOS) alla stessa cartella si ottiene gratis un player web dal PC, senza scrivere una riga di codice in più.

La rete è già risolta: Tailscale è installato su entrambi i dispositivi. L'app punta a `http://your-server:8000` via MagicDNS e funziona identica ovunque. Nessuna porta aperta sul Fritz!Box, nessun DDNS, nessun certificato.

### 3.8 Integrità della libreria e backup

Il catalogo e i file audio possono divergere: l'11 ottobre 2026 una cancellazione manuale
dal file manager di CasaOS ha tolto tutti i file sotto la cartella musica tranne `.prisma`,
e il catalogo ha continuato a elencare brani senza file. Da allora:

- **`missing_files` in `/health`** — quanti brani vivi hanno il file assente o uno SHA-256
  diverso da quello registrato. Calcolato con gli altri probe e la stessa cache di 60 s;
  un file si riesamina solo quando cambiano dimensione o data di modifica. `null` quando non
  si sa, mai `0` per finta.
- **`POST /repair`** — riaccoda quei brani sul worker normale: concorrenza 1, pausa tra i
  download, cooldown sul muro anti-bot, nessun retry. Parte solo se chiamato: mai all'avvio,
  mai a tempo, mai da `/health`.
- **Auto-riparazione** — `POST /downloads` tratta un brano in catalogo con il file mancante
  come assente e lo accoda invece di rispondere `exists`.
- **Percorsi** — due video id diversi non finiscono mai sullo stesso file: il secondo prende
  `{Titolo} [{video_id}].m4a`, e il catalogo registra quel percorso.
- **Backup di `.prisma`** — ogni notte uno script sull'host copia catalogo e
  `collection.json` fuori dalla cartella musica e tiene le ultime 7 copie. La copia del
  database SQLite usa la API di backup e viene verificata prima di contare. Il percorso sta
  nel `.env`, mai nei file del repository.
- **Avviso visibile** — un file `LEGGIMI-NON-CANCELLARE.txt` nella cartella musica, perché
  compaia in qualunque file manager che la apre.

### 3.9 Import da Demus

Il file `.playlist` di Demus è JSON compresso xz: titolo, data e i brani in ordine. L'`id`
di ogni brano è il videoId YouTube, la chiave di Prisma, quindi la corrispondenza è esatta e
mai approssimata. `albumId` non è affidabile (a volte è un id di canale) e si ignora: i
metadati dell'album li risolve la pipeline di download come per ogni altro brano.

`POST /import/demus` legge soltanto: nessun download, nessuna scrittura. Dimensione compressa
e decompressa hanno un limite, controllato mentre si legge, così un file ostile non esaurisce
la memoria. Un file illeggibile risponde 422 con il motivo.

Un import accoda decine di download, il volume che aveva già fatto scattare il muro anti-bot
di YouTube. Il worker resta a concorrenza 1, lascia 12–20 s tra un download e l'altro, e
quando un job incontra il muro anti-bot quel job fallisce senza retry e il resto della coda
si ferma per circa 30 minuti. La fine del cooldown è salvata nel database, perché un redeploy
è proprio ciò che segue di solito un blocco. `/health` dice se un cooldown è attivo e quando
finisce.

---

## 4. App iOS

### 4.1 Requisiti tecnici

- **Deployment target: iOS 26.0.** Non negoziabile: `glassEffect` non esiste prima. L'iPhone deve essere su iOS 26.
- SwiftUI, macro `@Observable`, SwiftData per la libreria locale.
- Nessuna dipendenza esterna. Ogni package è una cosa in più che può rompere la build in CI e che non puoi debuggare senza Xcode.

### 4.2 Moduli

**`APIClient`** — un attore che incapsula tutte le chiamate HTTP. Tipizzato sui modelli generati dall'OpenAPI del backend. Unica cosa che conosce l'indirizzo del server.

**`DownloadManager`** — `URLSession` con configurazione `.background(withIdentifier:)`. Questo è il pezzo che rende i download affidabili: proseguono ad app chiusa e sopravvivono al kill del sistema. Richiede un `UIApplicationDelegateAdaptor` che implementi `handleEventsForBackgroundURLSession`, altrimenti al ritorno in foreground i completamenti vanno persi silenziosamente. Al termine: sposta il file dalla cartella temporanea ad Application Support, scrive il record SwiftData, marca la URL come esclusa dal backup iCloud (altrimenti la libreria satura lo spazio iCloud).

**`PlayerEngine`** — `AVQueuePlayer`. Configura `AVAudioSession` in categoria `.playback` (senza questo, l'audio si ferma al blocco schermo e rispetta il silenzioso). Aggiorna `MPNowPlayingInfoCenter` a ogni cambio traccia e registra gli handler di `MPRemoteCommandCenter` per play/pausa/avanti/indietro/seek. Durante un salto il tempo mostrato resta sul punto scelto finché il player non ci arriva: il suo tempo, fino ad allora, è ancora quello vecchio.

**Shuffle intelligente** (`Playback/SmartShuffle.swift`, una funzione pura) — Casuale e l'interruttore dello shuffle ordinano la coda così, senza mai escludere un brano:
- *Freschezza.* Il telefono salva quando ogni brano ha suonato l'ultima volta (`UserDefaults`, solo in locale). L'ordine è un campionamento casuale pesato: un brano mai ascoltato, o non da 30 giorni, pesa 4; uno appena ascoltato pesa 1. I brani freschi tendono a uscire per primi.
- *Artisti distanziati.* Due brani dello stesso artista non sono mai consecutivi quando i numeri lo permettono, e il successivo evita, se può, gli artisti degli ultimi tre.
- *Aperture.* Ogni lista (playlist, Preferiti) ricorda i brani che hanno aperto gli ultimi 3 shuffle: nessuno di loro apre il prossimo, salvo che la lista non abbia altro.
- *Server non ancora contattato.* Se alla pressione di Casuale la raggiungibilità non è ancora nota, la coda parte con i brani sul telefono; quelli solo sul server entrano mescolati nella parte non ancora ascoltata quando il server risponde, e vengono lasciati fuori se non risponde. Senza brani sul telefono si tentano quelli in streaming, come prima.

**`ThemeSettings`** — Sistema / Chiaro / Scuro, il colore di accento e il campo colore del player: §5.4.

**`LibraryStore`** — SwiftData, sincronizzazione incrementale via `/library/delta`.

### 4.3 Storage su dispositivo

```
Application Support/
  Music/
    {videoId}.m4a
  Artwork/
    {videoId}.jpg
```

Non `Documents` (visibile in File e sincronizzata), non `Caches` (il sistema la cancella quando lo spazio scarseggia, e perderesti la libreria senza preavviso).

---

### 4.4 Import da Demus sull'iPhone

Il file arriva dal foglio di condivisione di Demus (Prisma dichiara il tipo `.playlist`) o dal
pulsante "Importa da Demus" in Libreria → Playlist. Un'anteprima mostra nome, numero di
brani, quanti sono già nei preferiti e la durata totale; finché non si conferma non cambia
nulla. Alla conferma, tutto salvato prima in locale:

1. La playlist con lo stesso nome e lo stesso ordine, ripetizioni comprese. Se ne esiste già
   una con quel nome si chiede se aggiornarla (aggiungendo solo le voci mancanti) o crearne
   una nuova.
2. Ogni brano nei preferiti, con la durata di Demus, senza duplicati.
3. Ogni brano non ancora sul telefono acquisito con destinazione Entrambi, attraverso la
   catena di acquisizione esistente; quelli già sul server ricevono solo il download sul
   telefono.
4. Prima di partire, un controllo dello spazio libero stimato dalla durata.

In Download una riga per import ("Importazione «Sad»: 12 di 53") spiega anche un cooldown
di YouTube e l'ora di ripresa. Un server irraggiungibile non fa fallire nulla: le richieste
aspettano e ripartono quando `ServerReachability` lo vede tornare. L'import non avvia mai la
riproduzione.

## 5. Design system — Prisma

Riferimento visivo: `docs/prisma-redesign.html`, la proposta approvata con le schermate
principali in chiaro e in scuro, i componenti e i simboli di stato. Valori e regole sono
in `ios/Prisma/Theme/Tokens.swift`; in caso di divergenza vince il codice per i valori e
questo testo per le regole.

### 5.1 Principio

La pulizia e la gerarchia di Apple Music con la densità di informazioni di Spotify. Il
colore viene dalle copertine; l'interfaccia intorno è neutra. Nessuna sfumatura di
colore, nessuna sfocatura dietro il testo, nessuna ombra sui contenuti, nessun riquadro
dentro un riquadro.

L'identità viene dall'icona: quattro bande piatte e ondulate (blu, rosa, ambra, verde
acqua) affiancate senza sfumature. Ne derivano l'ambra, che è l'accento predefinito, il cuore rosa e la
firma: il bordo ondulato, usato solo nell'orlo del campo colore del player e nelle
copertine segnaposto.

Il Liquid Glass resta solo sul livello funzionale (regola di Apple per iOS 26): tab
bar, mini-player, barre di navigazione, chiusura e menu del player, pulsante play.
Mai su liste, copertine, gruppi di Impostazioni o fogli.

### 5.2 Colori

Ogni colore ha un valore scuro e uno chiaro e segue da solo lo stile dell'interfaccia.

| Ruolo | Scuro | Chiaro | Uso |
|---|---|---|---|
| Fondo | `#0B0C0E` | `#FFFFFF` | ogni schermata |
| Superficie | `#17181B` | `#F2F3F5` | gruppi di Impostazioni, fogli, pulsante disattivato |
| Rialzo | `#232529` | `#E6E8EB` | Casuale, filtro, campo di ricerca, copertina vuota |
| Testo | `#F3F4F6` | `#131417` | titoli, nomi |
| Testo secondario | `#A3A7AF` | `#5C6068` | artista, durata, spiegazioni |
| Solo simboli | `#7B8089` | `#767B84` | simboli e testo disattivato, mai testo da leggere |
| Accento | `#FBA402` | `#AD4800` | brano in riproduzione, scheda attiva, azioni di testo |
| Accento pieno | `#FBA402` | `#FBA402` | Riproduci, play, interruttori; testo sopra `#1B1200` |
| Cuore | `#E73B86` | `#D92B77` | solo il cuore |
| Errore | `#FF7161` | `#C4281C` | solo gli errori |

Contrasto misurato su fondo, superficie e rialzo: testo e testo secondario almeno
4,5:1, l'accento almeno 4,5:1, cuore ed errore almeno 3,75:1 come simboli e 4,5:1 come
testo dove fanno da testo; l'ambra piena con il suo testo 9,19:1. Fili sottili: il testo
al 10%.

**Accento.** I valori in tabella sono dell'ambra, il predefinito. In Impostazioni se ne
può scegliere un altro, e cambia ovunque: le view usano solo `PrismaColor.accent`,
`accentFill` e `onAccentFill`. Cuore, errori e campo della copertina non cambiano mai.

| Nome | Scuro | Chiaro | Pieno in chiaro |
|---|---|---|---|
| Ambra | `#FBA402` | `#AD4800` | `#FBA402` |
| Abisso | `#47B5FF` | `#1361DB` | `#1363DF` |
| Brace | `#FDE047` | `#7B6701` | `#FDE047` |
| Serra | `#269F56` | `#14532D` | `#14532D` |
| Cenere | `#94A3B8` | `#576983` | `#94A3B8` |
| Aurora | `#149C91` | `#0F746C` | `#0F766E` |
| Nebulosa | `#A78BFA` | `#6D28D9` | `#A78BFA` |
| Agrume | `#65A30D` | `#487409` | `#65A30D` |
| Laguna | `#22D3EE` | `#0A7383` | `#22D3EE` |
| Vinile | `#C37C1C` | `#784C11` | `#784C11` |
| Neon | `#BB68E5` | `#9A25D4` | `#9A25D4` |
| Crepuscolo | `#818CF8` | `#4338CA` | `#4338CA` |

In scuro il pieno è lo stesso colore del testo. Sopra il pieno, nero o bianco puro, quello
con più contrasto; l'ambra tiene il suo `#1B1200`. Regole, verificate da `ios/LogicTests`
su ogni colore: almeno 4,5:1 su fondo, superficie e rialzo e per il testo sopra il pieno;
distanza CIEDE2000 di almeno 20 dal rosso degli errori e dal rosa del cuore, che tra loro
distano 22. L'ambra è esente dalla seconda: in chiaro il suo testo dista 12 dal rosso, ed
è rimasto com'era.

### 5.3 Tipografia, spazi, raggi, movimento

- **Testo**: SF Pro attraverso gli stili di sistema, quindi Dynamic Type ovunque e
  nessuna misura fissa. `.largeTitle` bold per i titoli delle schede, `.title2` bold per
  il nome di una playlist e il titolo nel player, `.title3` semibold per le sezioni,
  `.body` per i campi, `.callout` per il titolo di un brano (semibold nei pulsanti),
  `.subheadline` semibold per le azioni di testo, `.footnote` per artista, durate ed
  errori (cifre tabulari per i tempi). I simboli usano uno stile di testo e crescono
  con esso.
- **Spazi**: 4, 8, 12, 16, 24, 32. Margine dello schermo 16.
- **Raggi**: 4 copertina in riga, 8 copertina grande, 24 gruppi; pulsanti e campi sono
  capsule.
- **Altezze minime** (crescono con il testo): riga brano 56, riga playlist 72, riga di
  Impostazioni 48, pulsante 48, area di tocco 44.
- **Copertine**: 32 nel mini-player, 44 nelle righe, 56 nelle righe playlist, 128
  nell'intestazione, a tutta larghezza meno i margini nel player.
- **Movimento**: una curva, 150 ms per pressioni e cambi di stato, 250 ms per il campo
  colore del player. Le barre del brano in riproduzione sono l'unica animazione continua.

### 5.4 Aspetto

In Impostazioni → Aspetto: **Sistema / Chiaro / Scuro**, il **Colore di accento** (§5.2,
campioni circolari, effetto immediato, salvato in `appearance.accent`; un valore non
riconosciuto torna all'ambra) e l'interruttore **Colori della copertina nel player**.

Lo stile si applica alla finestra (`overrideUserInterfaceStyle`), non con
`.preferredColorScheme`: player, fogli e avvisi lo ereditano, e Sistema torna davvero a
seguire iOS anche nei fogli già aperti.

**Campo colore del player.** Con l'interruttore acceso, dietro la parte alta del player
c'è un colore piatto preso dalla palette della copertina (i quattro colori che il server
calcola, §3.3), chiuso in basso dal bordo ondulato. Regola: tra i tre colori che non sono
il dominante, il più saturo con luminosità HLS ≥ 0,15 e saturazione ≥ 0,20; nessun campo
senza palette, con una palette non valida o con una copertina grigia o quasi nera. Il
testo sopra il campo è nero o bianco puro, quello con più contrasto: su qualunque colore
piatto almeno 4,58:1. La barra di stato segue lo stesso inchiostro. La palette arriva al
player dentro la riga proiettata (`TrackRowData.cover.palette`), mai letta da SwiftData
in una view. Regola e migrazione stanno in `Theme/ThemeLogic.swift`, testate in
`ios/LogicTests`.

**Migrazione** dal motore dei temi precedente (chiavi `theme.mode` e `theme.preset`,
lette e lasciate al loro posto): Bianco → Chiaro senza campo; Nero → Scuro senza campo;
Adattivo o Preset → Scuro con campo; niente salvato → Sistema con campo. Nessun avviso.

### 5.5 Componenti

- **Riga brano**: una sola, su ogni schermata. Copertina 44, titolo, sottotitolo, durata
  al margine destro in una colonna. Il sottotitolo è sempre prima l'artista; lo stato
  segue solo quando non è quello normale ("Ida Corsari · solo sul server"), e se manca
  spazio si accorcia l'artista, mai lo stato. Nessun simbolo per un brano sul telefono;
  il simbolo compare prima della durata solo per gli stati da notare, con area di tocco
  44. VoiceOver legge comunque lo stato, "sul telefono" compreso. Nelle playlist la
  copertina sostituisce il numero e VoiceOver legge la posizione ("3 di 53").
- **Simboli di stato**, uno per significato:

  | Stato | Simbolo | Parole dopo l'artista |
  |---|---|---|
  | Sul telefono | nessuno | nessuna |
  | In riproduzione | quattro barre nel colore di accento, ferme con Riduci movimento | quelle dello stato |
  | Solo sul server | `arrow.down.circle` | "solo sul server" |
  | Da scaricare | `arrow.down.circle.dotted`, riga attenuata | "da scaricare" |
  | Download in corso | anello | "download 62%" |
  | In coda | `clock` | "in coda" |
  | In attesa del server | `externaldrive.badge.xmark` | "in attesa del server" |
  | Non riuscito | `arrow.clockwise` rosso | "non riuscito", con la frase completa e Riprova sotto |

  In Cerca lo stato "da scaricare" è quello normale e non ha parole. In Download la fase
  è scritta per intero ("download sul server 34%", "download sul telefono 62%").
- **Intestazione playlist**: mosaico 128 a sinistra, nome e "N brani · durata" a destra;
  in verticale con i caratteri di accessibilità. Sotto, Riproduci e Casuale.
- **Riproduci / Casuale**: capsule piene alte almeno 48, accento e rialzo, non in vetro;
  disattivate con colori propri, non con l'opacità. In verticale con i caratteri di
  accessibilità.
- **Mini-player**: nello slot nativo `tabViewBottomAccessory` sopra la tab bar, il vetro
  lo disegna il sistema. Copertina, titolo, artista, cuore, play/pausa, successivo,
  linea di avanzamento. Attesa dell'audio ed errore prendono il posto dell'artista,
  quindi l'altezza non cambia. Visibile anche senza brano quando c'è un errore di
  riproduzione.
- **Player**: campo colore (§5.4), chiusura e menu in vetro, copertina con raggio 8 e
  senza ombra, titolo e artista con il cuore, barra di avanzamento, trasporto con play
  `.glassProminent` nell'accento, casuale e ripeti nell'accento quando attivi, coda e
  AirPlay in basso.
- **Barra di avanzamento**: 6 pt, 12 mentre la si tocca, area di tocco 44. Trascinando
  cambiano i tempi, l'audio salta solo al rilascio. Il gesto vince sullo scorrimento della
  pagina; se iOS lo annulla, o se intanto cambia il brano, non salta. VoiceOver la regola a
  passi di 10 s.
- **Cerca**: campo di ricerca nativo, la ricerca parte con Invio. A destra una sola
  azione, lo stesso slot di stato delle altre schermate; Preferito sta nel menu a
  pressione lunga e nello scorrimento, come su ogni riga. Nella ricerca aperta dal + di
  una playlist l'unica azione è + / spunta, e lo stato va nel sottotitolo.
- **Impostazioni e fogli** (Scarica, import Demus, aggiunta brani, coda): elenchi di
  sistema a gruppi su superfici opache.
- **Errori**: una frase completa in linguaggio semplice con la causa probabile e cosa
  controllare, il triangolo nel colore d'errore, e Riprova o Chiudi come azione di
  testo. Nessun dato diagnostico nell'interfaccia (dimensioni in byte, millisecondi, id,
  codici grezzi).
- **Stati vuoti**: copertina segnaposto, titolo e una frase che dice cosa fare.

### 5.6 Accessibilità

- **Dynamic Type**: solo stili di testo; righe, pulsanti e intestazioni crescono invece
  di tagliare, e passano in verticale alle misure di accessibilità.
- **Contrasto**: AA in chiaro e in scuro (§5.2), anche sul campo colore (§5.4).
- **VoiceOver**: ogni simbolo e pulsante ha un'etichetta; una riga si legge come titolo,
  artista, stato, durata.
- **Riduci trasparenza**: il vetro diventa opaco (`opaqueBar`, `#1D1F23` / `#F7F7F9`).
- **Riduci movimento**: barre ferme, il campo colore cambia senza animazione.

### 5.7 Struttura delle schermate

Quattro tab (Libreria, Cerca, Download, Impostazioni), il player a schermo intero e la
pagina playlist spinta dentro Libreria. Il mini-player compare sopra la tab bar su ogni
tab e su ogni schermata spinta, e scompare nel player.

| Schermata | Contenuto |
|---|---|
| **Libreria** | Titolo grande, sincronizzazione in alto a destra, filtro Preferiti / Playlist. Preferiti: riepilogo, Riproduci / Casuale, brani, ultima sincronizzazione. Playlist: Nuova playlist e Importa da Demus affiancati, le playlist con mosaico 56, Modifica per riordinare. |
| **Playlist** | Modifica, + e … in alto; intestazione (§5.5), Riproduci / Casuale, brani, "Scarica N brani mancanti" quando serve. Casuale usa lo shuffle intelligente di §4.2. |
| **Cerca** | Campo nativo, risultati con miniatura 44 e "artista · album". |
| **Download** | Riga dell'import Demus in corso, poi In corso / Non riuscito / Annullati / Scaricati; in fondo gli avvisi e Controlla i trasferimenti. |
| **Impostazioni** | Server (indirizzo, stato, streaming, sincronizzazione, Salva, Verifica connessione), Aspetto, Info. |
| **Player** | Vedi §5.5. |


---

## 6. Build e distribuzione

### 6.1 Pipeline

```
Windows (Claude Code) ──push──► GitHub, repo pubblico
                                      │
                                      ▼
                         GitHub Actions, runner macos-26-intel
                         xcodebuild archive CODE_SIGNING_ALLOWED=NO
                         zip Payload/App.app → App.ipa
                                      │
                                      ▼
                         artifact scaricabile
                                      │
                                      ▼
                    Windows: Sideloadly firma con Apple ID gratuito
                                      │
                                      ▼
                              iPhone, via cavo
                                      │
                                      ▼
                    SideStore rifirma ogni 7 giorni via WiFi
```

Il runner va **pinnato** a una versione esplicita (`macos-26-intel`, mai `macos-latest`) e la versione di Xcode va fissata (26.6). L'immagine è quella Intel perché i Mac arm64 di GitHub possono mancare per ore; l'app resta solo arm64, e la build lo verifica. I test logici girano su Linux (`ubuntu-24.04`, immagine ufficiale `swift:6.3.3-noble`, la versione di Swift di Xcode 26.6), quindi il Mac serve solo a compilare. Un aggiornamento silenzioso del runner che rompe la build è impossibile da diagnosticare senza un Mac.

### 6.2 Vincoli del sideload gratuito

| Vincolo | Conseguenza |
|---|---|
| Certificato valido 7 giorni | SideStore rifirma automaticamente via WiFi. Se il telefono resta offline più di una settimana, l'app non si apre finché non la rifirmi. |
| Massimo 3 app ID a settimana | SideStore ne occupa uno, l'app un altro. Ne resta uno libero. |
| Runner macOS gratis solo su repo pubblici | Il repository va pubblico. È codice tuo, non è un problema, ma non ci vanno dentro segreti. |
| Il Mac remoto serve solo in fase UI | Previews e simulatore per costruire le schermate. Dopo, Actions basta. |

### 6.3 Configurazione

L'indirizzo del server sta in un file di configurazione locale non committato, non nel codice. Il repo è pubblico.

---

## 7. Gestione degli errori

| Scenario | Comportamento |
|---|---|
| Server irraggiungibile | L'app resta pienamente funzionante in sola lettura. La libreria locale suona. Un banner discreto segnala lo stato, niente alert modali. |
| Download fallito | Il job resta in `failed` con il messaggio di errore visibile. Retry manuale. Nessun retry automatico infinito: maschererebbe un yt-dlp rotto. |
| yt-dlp rotto | `/health` lo rende evidente. L'app mostra lo stato nelle impostazioni. |
| Spazio esaurito sull'iPhone | Controllo preventivo prima di avviare il download, confronto con lo spazio libero. |
| File corrotto | Checksum SHA-256 calcolato dal server, verificato dall'app dopo il trasferimento. File corrotto → cancellato e riscaricato. |
| Certificato scaduto | L'app semplicemente non si apre. Non è gestibile da codice, va solo saputo. |

---

## 8. Testing

**Backend** — pytest. La ricerca e il download si testano contro fixture registrate, non contro YouTube: i test non devono dipendere dalla rete né rompersi quando YouTube cambia. Un singolo test di integrazione marcato `@slow` colpisce YouTube davvero, eseguito a mano.

**I test non girano mai in produzione.** Ogni script di test si rifiuta di partire, prima di
importare o creare qualunque cosa, se la cartella musica che eredita è `/music` o
`/opt/prisma/music`, o se lì c'è un catalogo. Dove servono le dipendenze del server si usa un
container usa e getta della stessa immagine, senza volume e senza rete, con
`PRISMA_MUSIC_DIR` puntato altrove; mai `docker compose exec` nel container che serve la
libreria.

**App** — unit test sulla logica pura: parsing, colore e inchiostro del campo del player, contrasto e distanza dei colori di accento, migrazione delle impostazioni d'aspetto, macchina a stati del download, shuffle. Le view non si testano automaticamente in questo contesto: senza simulatore in CI non ha senso.

Il meccanismo è un piccolo Swift Package in `ios/LogicTests`, fuori dal progetto Xcode: `project.pbxproj` non ha target di test e non ne avrà. Ogni file sotto `Sources/PrismaLogic` è un symlink al file dell'app, così il test compila esattamente il codice che viene distribuito; per questo un file testato così importa solo Foundation, mai SwiftData, AVFoundation o UIKit, e la logica da testare si scrive come funzione pura con l'ingresso in valori (il caso casuale come generatore iniettabile). Il job `Logic tests` del workflow iOS controlla i symlink ed esegue `swift test` su Linux, con la stessa versione di Swift dell'Xcode della build, e la build dell'`.ipa` parte solo se passa. In locale, su un Mac o su Linux con Swift: `cd ios/LogicTests && swift test`. Per aggiungere un file: un nuovo symlink in `Sources/PrismaLogic` e i suoi test in `Tests/PrismaLogicTests`.

**Verifica manuale** — una checklist fissa da ripetere a ogni release, perché senza simulatore è l'unica rete di sicurezza reale: modalità aereo, blocco schermo durante il download, cambio brano da AirPods, Sistema, Chiaro e Scuro con e senza campo colore, cambio del colore di accento, trascinamento della barra su un brano locale e in streaming, Dynamic Type alla misura più grande, VoiceOver sulle righe, Reduce Transparency e Riduci movimento attivi, riavvio del telefono con download in corso.

---

## 9. Ordine di costruzione

1. **Backend completo e testato via curl.** Zero codice iOS. Se questo non funziona, tutto il resto è inutile.
2. **Pipeline di build** con un'app SwiftUI vuota. Si verifica che l'intera catena Actions → Sideloadly → iPhone funzioni prima di scriverci dentro qualcosa. Scoprire che la pipeline è rotta dopo aver scritto tremila righe è il modo peggiore di scoprirlo.
3. **App funzionale, UI grezza.** Ricerca, download, riproduzione. Bruttissima, funzionante.
4. **Design system Prisma** sul Mac remoto, con Previews.
5. **Rifinitura** — accessibilità, gestione errori, stati vuoti.

Questo ordine mette i due rischi più grandi — backend e pipeline — all'inizio, quando abbandonare costa poco.

---

## 10. Rischi noti

| Rischio | Gravità | Mitigazione |
|---|---|---|
| yt-dlp si rompe | alta probabilità, impatto medio | auto-update, `/health` diagnostico |
| Iterazione UI lenta senza Mac | certezza | design congelato prima di scrivere SwiftUI; Mac remoto in fase 4 |
| Testo illeggibile sul campo colore del player | bassa | inchiostro nero o bianco puro, almeno 4,58:1 per costruzione, testato |
| Rifirma settimanale dimenticata | certezza nel tempo | SideStore automatico; comunque un attrito permanente del progetto |
| iPhone non su iOS 26 | bloccante | da verificare **prima** di iniziare |
