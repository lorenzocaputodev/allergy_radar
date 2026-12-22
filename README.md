![Banner](assets/images/banner.png)

# 🌾 Allergy Radar

[![CI](https://github.com/lorenzocaputodev/allergy_radar/actions/workflows/ci.yml/badge.svg)](https://github.com/lorenzocaputodev/allergy_radar/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/lorenzocaputodev/allergy_radar)](https://github.com/lorenzocaputodev/allergy_radar/releases/latest) [![License](https://img.shields.io/github/license/lorenzocaputodev/allergy_radar)](LICENSE) ![Flutter](https://img.shields.io/badge/built%20with-Flutter-02569B)

> **Scopri quanti pollini ci sono nella tua zona e quali ti danno davvero fastidio.**

- 🌿 Graminacee, Parietaria e altri 13 allergeni in tutta Italia: sai sempre se è una previsione, una misura o una stima
- 🔒 Senza account e senza pubblicità: i tuoi dati restano solo sul tuo telefono

## 📲 Scarica l’app

Vuoi solo installarla? Scarica l’APK dall’**[ultima versione pubblicata](https://github.com/lorenzocaputodev/allergy_radar/releases/latest)** e aprilo dal telefono: Android ti chiederà di consentire l’installazione di app scaricate dal browser.

Serve Android 7.0 o successivo.

## 📸 Schermate

<p align="center">
  <img src="assets/screenshots/app_oggi.webp" alt="Oggi" width="23%">
  <img src="assets/screenshots/app_diario.webp" alt="Diario" width="23%">
  <img src="assets/screenshots/app_andamento.webp" alt="Andamento" width="23%">
  <img src="assets/screenshots/app_calendario.webp" alt="Calendario" width="23%">
</p>

<p align="center"><sub>Oggi · Diario · Andamento · Calendario</sub></p>

---

## ✨ Funzionalità principali

- 🧭 Oggi: livello della giornata, i tuoi allergeni, i prossimi giorni, l’aria e gli altri pollini in zona
- 🌦️ Una riga sola quando serve: pioggia, vento o temporale in arrivo, e l’ora migliore per uscire (mai sotto un temporale) con il dettaglio ora per ora
- 🌫️ Aria: ozono, polveri fini e sabbia del deserto, con cosa sono e cosa fare toccando ogni riquadro
- 🏷️ Ogni valore dice se è una **previsione**, una **misura** o una **stima**
- ⚡ Le previsioni arrivano in un secondo, senza aspettare le misure; se una fonte non risponde restano gli ultimi dati o le stime, sempre dichiarati
- 🔎 Dettaglio di ogni allergene: ora per ora, prossimi giorni, stagione, da che livello segnalarlo e una tavola botanica d’epoca con dove cresce e le reazioni crociate
- 📓 Diario dei sintomi da 10 secondi, con i farmaci più usati già in lista, sonno e ore all’aperto
- 📈 Andamento su 30 giorni, 3 mesi o 1 anno (giorno, settimana o mese): per ogni allergene, se stai peggio nei giorni in cui è da tenere d’occhio, con un punteggio sintomi + farmaci adattato dal CSMS dell’EAACI; le misure ISPRA completano da sole i giorni passati
- 🗓️ Calendario stagionale per **Nord**, **Centro** e **Sud e Isole**
- 📍 Luogo dalla posizione approssimativa o dalla ricerca: tutti i comuni italiani sono inclusi nell’app, quindi i risultati compaiono mentre scrivi, anche senza rete; i luoghi scelti restano a portata di tocco, con gli ultimi dati anche senza rete, e con «Segui la mia posizione» il luogo si aggiorna quando apri l’app o tocchi ↻ sul widget; se la posizione è ferma da più di 12 ore Oggi, widget e avvisi lo dicono
- 📲 Widget Android per la schermata Home, con le pagine degli allergeni e il tasto ↻ che aggiorna pollini e posizione; se qualcosa non riesce, lo scrive
- 🔔 Avvisi, proposti già al primo avvio, e l’elenco di quelli ricevuti, che cancelli con uno swipe o tutti insieme
- 📄 PDF per l’allergologo, diario in CSV, backup e ripristino
- 🎨 Tema **scuro / chiaro / sistema**
- 🆕 Avviso in Oggi quando esce una nuova versione, con la frequenza del controllo che scegli tu (ogni giorno, settimana, mese o mai)
- 🔒 Dati salvati localmente sul dispositivo

---

## 🔔 Sistema notifiche

L’app può mandare tre avvisi, ognuno con il suo orario, anche ad app chiusa:

- ☀️ **Pollini di oggi**: cosa c’è nell’aria oggi per i tuoi allergeni, con pioggia, vento o temporale in arrivo; anche solo nei giorni da tenere d’occhio
- 📈 **Allerta per domani**: la sera prima, se domani un tuo allergene è da tenere d’occhio, con il meteo di domani
- 📓 **Promemoria diario**: se oggi non hai ancora registrato i sintomi; con «Nessun sintomo» registri la giornata direttamente dalla notifica

Un allergene è «da tenere d’occhio» quando arriva al livello che scegli in «Segnala da» (di base Moderato), per ognuno in «I miei allergeni». Il diario è facoltativo: gli avvisi funzionano anche senza.

Con «Orario esatto» attivo (permesso Android «Sveglie e promemoria») arrivano all’ora scelta; senza, possono tardare fino a un’ora. L’interruttore compare già al primo avvio.

Le notifiche sono gestite su Android tramite:

- `flutter_local_notifications`
- `workmanager`

---

## 🛠️ Piattaforme

- 🤖 **Android**: piattaforma prioritaria
- 🖥️ **Windows**: supporto utile per debug e test locali

---

## 🧰 Requisiti per compilare

Prerequisiti, con le versioni su cui la build è verificata:

- Flutter **3.47.5** stable (Dart 3.13.4)
- Android SDK con platform **android-36**, build-tools 36.0.0 e NDK 28.2.13676358
- **JDK 21** — Gradle 8.14.5 non supporta JDK 25, quindi va agganciato con
  `flutter config --jdk-dir "<percorso del JDK 21>"`
- Visual Studio Code
- Solo per la versione Windows: Visual Studio Build Tools con i componenti C++ e **C++ ATL**

La catena di build usa Gradle 8.14.5, AGP 8.13.2 e Kotlin 2.2.21, volutamente
entro la linea 8.x di AGP.

Senza `android/key.properties`, `flutter build apk --release` si ferma con un errore: la release non si firma
con la chiave di debug. Per provare l’app basta `flutter build apk --debug`.

`android/gradle.properties` dimensiona il daemon Gradle a 2 GB di heap: su
macchine con poca RAM valori più alti fanno terminare il daemon a metà build.

---

## ⚡ Compilare il progetto

Se vuoi compilare il progetto sul tuo PC:

### 1. Clona la repository
```bash
git clone https://github.com/lorenzocaputodev/allergy_radar.git
cd allergy_radar
```

### 2. Installa le dipendenze
```bash
flutter pub get
```

### 3. Genera le icone ufficiali
```bash
dart run flutter_launcher_icons
```

### 4. Avvia l’app
```bash
flutter run
```

---

## 📂 Struttura essenziale

- `lib/models/` → allergeni, livelli, luoghi, stazioni, diario, meteo e andamento
- `lib/services/` → fonti dei dati, avvisi, posizione, widget, backup e PDF
- `lib/data/` → scelta della fonte di ogni allergene e cache
- `lib/state/` → stato applicativo e persistenza
- `lib/screens/` → schermate principali
- `lib/widgets/` → componenti UI riutilizzabili
- `lib/theme/` → colori e temi
- `android/app/src/main/kotlin/dev/lorenzocaputo/allergyradar/widget/` → implementazione nativa del widget Android

---

## 🔐 Privacy e dati

- Nessun account richiesto
- Nessun backend: l’app usa solo i dati aperti di Open-Meteo e ISPRA, e chiede a GitHub il numero dell’ultima versione (si spegne dal Profilo)
- Posizione solo approssimativa, e solo se la chiedi tu (una volta, oppure con «Segui la mia posizione» quando apri l’app o tocchi ↻ sul widget); il nome del comune lo ricava il telefono, o l’elenco dei comuni incluso nell’app se il telefono tarda
- Le misure ISPRA arrivano una volta a settimana: quando sono più vecchie di due settimane, o non c’è una stazione vicina, l’app usa il valore tipico del mese e lo dichiara come **stima**
- Dati salvati localmente sul dispositivo

Previsioni © Copernicus/CAMS e meteo tramite Open-Meteo, misure della rete POLLnet-SNPA di ISPRA ed elenco dei comuni da GeoNames, con licenza CC BY 4.0.
Le tavole botaniche sono di pubblico dominio (Thomé, Köhler, Lindman, Duhamel du Monceau, Flora Batava, Elliott), da Wikimedia Commons.
L’app informa, non sostituisce il medico.

---

## 👨‍💻 Sviluppo

Durante lo sviluppo, il debugging e la rifinitura del progetto è stato utilizzato supporto AI come assistenza tecnica per troubleshooting, revisione della documentazione, verifica di problemi tecnici e supporto alla scrittura e pulizia del codice.

---

## 👤 Autore

**Lorenzo Caputo**  
GitHub: [lorenzocaputodev](https://github.com/lorenzocaputodev)  
Portfolio: [lorenzocaputo.is-a.dev](https://lorenzocaputo.is-a.dev/)
