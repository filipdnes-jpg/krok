# Cesta – Domov / UNIZA

Osobná iOS aplikácia na cestu **Žilina (UNIZA) ↔ Čadca**: MHD Žilina + vlak, na jedno ťuknutie.

## Čo robí

- **Domov:** zistí tvoju polohu → nájde najbližšiu zastávku MHD → ukáže spoje na **Železničnú stanicu** → k nim vlaky **Žilina → Čadca**. Ku každému vlaku napíše, ktorým spojom MHD ho ešte stihneš.
- **UNIZA:** vlaky **Čadca → Žilina** → po príchode spoj MHD zo Železničnej stanice na **Fatranskú**.
- **Predmestská (kamarátov byt):** ak si v Žiline (do 12 km od stanice), ukáže iba MHD z najbližšej zastávky na **Predmestskú**. Ak si inde (napr. v Čadci), ukáže vlak do Žiliny a potom MHD zo Železničnej stanice na Predmestskú.
- **Odchod neskôr:** prepínač „Neskôr“ + čas (napr. otvoríš o 15:15, ale odísť môžeš až o 15:30).
- **Os vs. rýchlik:** zobrazuje všetky vlaky. Keď rýchlik odchádza neskôr, ale príde skôr, uvidíš „Ide neskôr ako Os…, ale príde o X min skôr“. Pri pomalšom vlaku je „Predbehne ho R…“. Vlak s najskorším príchodom má „Najskôr v cieli“.
- **Meškania vlakov** (ak sú dostupné) a koľaj.
- **Nastavenia:** čas na prestup, odhad jazdy MHD, čas z domu na stanicu v Čadci, rýchlosť chôdze, názvy zastávok.

## Zdroje dát

| Čo | Odkiaľ |
|---|---|
| MHD Žilina | online cestovný poriadok DPMŽ – `www.mybus.dpmz.sk` (`/Home/GetMapBusStopList`, `/Home/GetTimeTableReal`) |
| Vlaky | cestovný poriadok ŽSR (GTFS, CC0) + meškania (GTFS-RT) cez verejné API **Transitous** (`api.transitous.org`, MOTIS) |

DPMŽ nemá zverejnené API. Aplikácia používa tie isté adresy ako ich web s vyhľadávačom. Ak ich DPMŽ zmení, adresu vieš upraviť v Nastaveniach → Zdroje dát.

## Ako dostať aplikáciu na iPhone (SideStore, bez Macu)

1. Vytvor si na GitHube nový repozitár (môže byť súkromný) a nahraj doň obsah tohto priečinka (aj skrytý priečinok `.github`).
2. Otvor záložku **Actions** → workflow **Build IPA (SideStore)** sa spustí sám (alebo ho spusti cez *Run workflow*). Trvá asi 3–5 minút.
3. Hotové `CestaDomov.ipa` nájdeš v sekcii **Releases** (alebo ako artefakt pri behu workflowu).
4. Na iPhone stiahni `.ipa` (Safari → Stiahnuť) → otvor **SideStore** → **My Apps** → **+** → vyber súbor. SideStore ho podpíše tvojím Apple ID.
5. Pri prvom spustení povoľ prístup k polohe.

> S bezplatným Apple ID treba aplikácie v SideStore obnovovať každých 7 dní (Refresh).

### Máš Mac?
```
brew install xcodegen
xcodegen generate
open CestaDomov.xcodeproj
```

## Ako to počíta

- **Najbližšia zastávka:** zo zoznamu zastávok DPMŽ (so súradnicami). Berú sa všetky nástupištia s rovnakým názvom (oba smery). Ak je najbližšia zastávka nevhodná, v hlavičke je **Zmeniť**.
- **Spoj MHD na stanicu:** porovnajú sa tabule odchodov východiskovej a cieľovej zastávky. Ak sa ten istý spoj nájde na oboch, príchod je presný. Inak sa odhadne podľa linky a smeru (čas je označený **~**). Linky, ktoré na cieľ nejdú, sa nezobrazia.
- **Vlaky:** odchody z Žiliny a príchody do Čadce sa spárujú podľa spoja, takže vidno každý vlak (Os, REX, R, EC…), nielen „najlepší“.
- **Stihnem?** Vlak sa počíta ako stihnuteľný, ak príchod MHD + čas na prestup ≤ odchod vlaku.

## Obmedzenia

- Tabuľa DPMŽ ukazuje iba najbližšie odchody (približne najbližšiu hodinu). Pri ďalekom čase sa spoje MHD zobrazia, až keď sa čas priblíži.
- Kód som nemohol vyskúšať proti živým serverom ani preložiť (nemal som Mac/Xcode). Ak prvý build alebo načítanie MHD zlyhá, pošli mi chybu z Actions logu alebo text z „Upozornenia“ v aplikácii a opravím to.
- Neoficiálna aplikácia. Pri dôležitej ceste si spoj radšej over.

## Štruktúra

```
project.yml                 – definícia projektu (XcodeGen)
.github/workflows/build.yml – zostavenie nepodpísaného .ipa
Sources/
  CestaDomovApp.swift       – vstup aplikácie
  ContentView.swift         – úvod: čas odchodu, tlačidlá Domov / UNIZA
  TripView.swift            – výsledky: odporúčanie, MHD, vlaky
  SettingsView.swift        – nastavenia
  TripPlanner.swift         – logika spájania MHD + vlak
  MHDService.swift          – DPMŽ (zastávky, odchody, párovanie spojov)
  TrainService.swift        – vlaky cez Transitous / MOTIS
  LocationManager.swift     – poloha
  AppSettings.swift, Models.swift
Resources/Assets.xcassets   – ikona
```
