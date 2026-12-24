# Protokół ekranu Samsung EM32DX

Stan wiedzy na start projektu. Źródła to projekty społeczności (poniżej)
i dokumentacja Samsunga. Wszystko oznaczone „?” trzeba potwierdzić
eksperymentami ([EXPERIMENTS.md](EXPERIMENTS.md)).

## Urządzenie

| | |
|---|---|
| Panel | E Ink Spectra 6, 32", **2560×1440**, 6 farb: czarna, biała, żółta, czerwona, niebieska, zielona |
| System | Tizen 8.0, 8 GB eMMC |
| Łączność | Wi-Fi 5, Bluetooth 5.0; Ethernet przez przejściówkę USB-C → RJ45 |
| Zasilanie | bateria 4600 mAh, do ~200 dni przy jednej zmianie dziennie; zasilanie USB-C |
| Zalecenie producenta | odświeżać obraz co najmniej raz na 3 dni (ochrona panelu, ghosting) |

## Sterowanie: MDC (Multiple Display Control)

```
klient → TCP :1515
ekran  ← "MDCSTART<<TLS>>"
         TLS na tym samym gnieździe (certyfikat self-signed, bez weryfikacji)
klient → PIN jako ASCII (np. "123456")
ekran  ← "MDCAUTH<<PASS>>"  |  "MDCAUTH<<FAIL:0x01>>" (zły PIN)  |  "...FAIL:0x02>>" (blokada)
```

Ramka komendy: `AA cmd id len data… chk`, gdzie `chk = (cmd+id+len+Σdata) & 0xFF`.
Ramka odpowiedzi: `AA FF id len A|N rcmd data… chk`, gdzie `chk = (FF+id+…) & 0xFF`.
EM32DX bywa niekonsekwentny w bajcie `len` (±1), więc nasz parser
(`device/mdc.py: parse_reply`) akceptuje warianty z poprawną sumą kontrolną.

Ekran obsługuje **jedną sesję naraz** i trzyma martwą sesję zarezerwowaną przez
30–60 s. Dlatego łączymy się na krótko, ponawiamy połączenie z odstępem i nie
wysyłamy komend szybciej niż co ~0,3 s.

Wyjątek z E19 (2026-11-05, firmware 1130.7, zaraz po zimnym starcie): przy otwartej sesji z Maca ramka przyjęła drugą sesję od serwera i odpowiadała obu. Trzymanie sesji nie blokuje więc innych klientów.

| Komenda | Dane | Znaczenie | Status |
|---|---|---|---|
| `0x0B` | – | numer seryjny | potwierdzone (społeczność) |
| `0x0E` | – | wersja oprogramowania | potwierdzone |
| `0x10` | – | model: kod `02 7a 01`, nie tekst | odczytane (E1) |
| `0x11` | `00`/`01` | zasilanie wył./wł. (odczyt NAK) | potwierdzone; wył. przy obudzonym launcherze (pusta kontrola) rysuje jego ekran i urywa odświeżanie, obraz zostaje zepsuty (E20, E20b) |
| `0x1B` | `73` | stan baterii: `payload[4]` = poziom %, `payload[6]` = zasilanie USB-C (`02` podłączone, `00` odłączone); reszta (`00 01 01`, `02`) bez zmian; `payload[1]` bywa `00` na zasilaczu także w trakcie ładowania (zgłoszenie Mateusza, ikonka zmieniała się we wtyczkę), więc nie mówi o ładowaniu (serwer: ładuje się = zasilacz i poziom poniżej 95 %, 2026-10-31) | częściowo (E1) |
| `0x25` | jeden bajt `00`–`05` | Na firmware 1130.7 **nie** jest budzikiem z godziną: przyjmuje tylko jeden bajt `00`–`05` (odczyt zwraca go z powrotem), każdy zapis z hh:mm (`en repeat hh mm 01` z node-samsung-emdx, 12 h z AM/PM, 2–15 bajtów) kończy się NAK `01`. Znaczenie nieznane. Patrz [WAKE.md](WAKE.md#tryb-oszczędny) | E13 (2026-10-27) |
| `0xCB` | – | odczyt `01 20` przy „Sleep After” = 00:20 w aplikacji; prawdopodobnie czas uśpienia (do potwierdzenia) | E13 |
| `0x1B` + sub | – | poza `0x73` (bateria) odpowiadają m.in. `0x13`, `0x61`, `0x62`, `0x71`, `0x75`, `0x81` (MAC jako tekst), `0x87` (**PIN**, nie wklejać), `0x88`, `0x8C`, `0x8D`, `0xB0`, `0xB1`, `0xB2` | E13 |
| `0x67` | – | nazwa urządzenia | potwierdzone |
| `0xA7` | – | zegar: dzień, godzina 1–12, minuta, miesiąc, rok (2 bajty), `01` = AM (np. `19 0c 00 0a 07 ea 01` = 25.10.2026 00:00) | odczytane (E1) |
| `0xB5` | `00`/`01` | network standby (nasłuch Wi-Fi w uśpieniu, potrzebny do WoL) | potwierdzone |
| `0xC7` | `53 80 len url` | **content download**: ekran pobiera manifest z `url` | potwierdzone |
| `0xC7` | `81` + bajt | źródło treści (launcher): `01` = Custom (aplikacja Tizen z URL), `02` = Mobile, `00` = czarny ekran. **Zapis `81 01` od razu wyzwala pobranie i instalację aplikacji** | E16 |
| `0xC7` | `82` + URL (ASCII) | adres aplikacji Custom (odczyt `C7 82` → `82 <url>`); sama zmiana adresu nie wyzwala instalacji | E16 |

Wake-on-LAN: standardowy magic packet (UDP :9 i :7). Wysyłamy na 255.255.255.255,
na broadcast podsieci /24 i unicastem na adres ekranu. Działa tylko przy włączonym
network standby, a według instrukcji Samsunga (EM32DX-A) tylko w sieci Wi-Fi 2,4 GHz.
**E8: przez Wi-Fi nie obudził ekranu uśpionego na baterii** (firmware 1130.7); budzi go
krótkie naciśnięcie przycisku. Więcej w [WAKE.md](WAKE.md).

Obecność w sieci bez budzenia: uśpiony ekran nie odpowiada na MDC (TCP :1515
milczy, połączenie kończy się timeoutem). Gdy MDC milczy, serwer sprawdza tablicę
sąsiadów jądra (rtnetlink, bez uprawnień; kontener działa w sieci hosta): po
próbie połączenia wpis ekranu kończy jako REACHABLE (moduł Wi-Fi odpowiedział na
ARP, czyli ekran śpi w sieci) albo FAILED (brak odpowiedzi; `connect` zwraca
wtedy od razu „No route to host”). Za routerem wpisu nie ma i nic nie wiadomo.
Czy EM32DX odpowiada na ARP w uśpieniu: E15.

## Treść: manifest `content.json`

Po `0xC7` ekran pobiera (HTTP GET) manifest, a potem obraz z `image_url`.
Format naśladuje to, co publikuje aplikacja Samsung E-Paper na iOS
(`deploy_type: MOBILE`):

```json
{
  "schedule": [{
    "start_date": "1970-01-01", "stop_date": "2999-12-31", "start_time": "00:00:00",
    "contents": [{
      "image_url": "http://192.168.1.10:8099/panel/images/ABCD.png",
      "file_id": "ABCD",
      "file_path": "/home/owner/content/Downloads/vxtplayer/epaper/mobile/contents/ABCD/ABCD.png",
      "duration": 91326,
      "file_size": "612345",
      "file_name": "ABCD.png"
    }]
  }],
  "name": "frame", "version": 1, "create_time": "2026-10-23 20:00:00", "id": "ABCD",
  "program_id": "com.samsung.ios.ePaper", "content_type": "ImageContent", "deploy_type": "MOBILE"
}
```

Uwagi:

- Zapytania ekranu (E2): brak User-Agenta, tylko `Accept: */*`, bez `Range` i `If-Modified-Since`. Pobiera `content.json` ok. 0,25 s po `0xC7`, obraz zaraz po nim.
- Obraz (E3): PNG i JPEG działają, także JPEG 13 MB. Inna rozdzielczość jest wpasowywana w 2560×1440 z zachowaniem proporcji (pion 1440×2560 = wąski pas z szarymi bokami, bez obracania). Piksele 2560×1440 są pokazywane 1:1 (E5). Obraz spoza 6 farb ekran sam ditheruje szumem w stylu dyfuzji błędu.

- Ukośniki są escapowane (`\/`), tak jak robi to aplikacja Samsunga. Robimy to samo na wszelki wypadek.
- Znaczenie `duration` i to, czy kilka pozycji lub wpisów `schedule` tworzy playlistę, sprawdza **E6**.
- Ekran **zapamiętuje URL** i pobiera go ponownie później. Odpowiedź 404 kończy się komunikatem „Configuration error” na ekranie, dlatego nasz serwer zawsze serwuje bieżącą treść (także po restarcie) i ma treść zastępczą od pierwszego uruchomienia.
- Do URL dodajemy `?v=<file_id>`, żeby każda wysyłka miała inny adres. Serwer ignoruje ten parametr.
- Ekran raportuje postęp pobierania zapytaniami `POST /content-transfer-progress` na **główny** adres serwera (nie pod `/panel/`). Zaobserwowane 2026-10-24 przy błędnym `image_url`: kilka raportów w ciągu minuty, obrazu nie pobrał. Treść raportu nie jest jeszcze znana; serwer zapisuje ją w logu (`panel progress report: …`) i odpowiada 200.

## Aplikacja Frame (tryb Custom)

Gdy ramka działa w naszej aplikacji (E16, [WAKE.md](WAKE.md#aplikacja-frame-na-ramce-2026-10-28)),
nie dostaje poleceń `0xC7 53 80`, tylko sama pyta serwer (bez autoryzacji,
z nagłówkiem CORS, bo strona aplikacji ma pochodzenie `file://`):

| Zapytanie | Kiedy | Odpowiedź |
|---|---|---|
| `GET /panel/app/sssp_config.xml`, `GET /panel/app/Frame.wgt` | launcher przy przełączeniu na Custom i czasem przy usypianiu | wersja i rozmiar paczki, paczka podpisana na Macu |
| `GET /panel/app/app.js` | przy każdym starcie aplikacji | logika aplikacji z `window.FRAME_CODE` (wersja) |
| `GET /panel/next?reason=start\|resume\|wake\|poll\|retry&build=&code=&screen=&battery=&charging=&now=` | start, wznowienie po śnie, co 10 s przy ładowarce; `now` = zegar ramki w ms | `action` (`sleep` / `stay` / `wait`), `image`, `file_id`, `wake_at`, `wake_ms`, `standby` (`ON`/`OFF`), `wait_s`, `code`, `capture` (zrzut ekranu na żądanie, tylko przy `stay`) |
| `GET /panel/images/<plik>` | gdy obraz się zmienił | obraz jak dla manifestu; pobranie oznacza dostarczenie |
| `POST /panel/report` (`text/plain`, JSON z `event`) | `shown`, `sleep` (budzik, standby), `error`, `wifi`, `progress`; do logu `probe` (sonda na zasilaczu), `key`, `battery`, `capture`, `clock` (ustawienie zegara ramki) | `{}` |
| `POST /panel/capture` (`text/plain`, plik JPEG) | po `capture: true` | `{"saved": bool}`; obraz pod `GET /api/device/screenshot.jpg` (właściciel; prośba `POST /api/device/screenshot`, stan `GET /api/device/screenshot`) |

## Tizen / VXT

- **Custom App** (E16): własna aplikacja webowa Tizen instalowana przez SSSP URL Launcher (`sssp_config.xml` + `.wgt`), z API `webapis.epaper` (budzik `setScheduleWakeupTime`, `goToSleep`, LED). Działa tylko z paczką podpisaną certyfikatem Samsunga (poziom Partner, DUID ramki). Szczegóły, sygnatury i zachowanie w [WAKE.md](WAKE.md#aplikacja-custom-budzik-działa-e16-2026-10-28).
- Developer mode (w aplikacji Samsung E-Paper, IP komputera, restart) otwiera sdb na `:26101` (`sdb shell 0 getduid`, `tizen install`, `tizen run`). Odczyty `capability`: Tizen 8.0, profil `tv`, `can_launch: tv-samsung`, armv7.
- **Samsung VXT** to chmurowy CMS Samsunga. Nie korzystamy z niego.

## Kolejne ramki: paperlesspaper OpenPaper L (13,3″)

Druga ramka Mateusza (2026-12-20), obok EM32DX. Panel Spectra 6 13,3″,
natywnie 1200 × 1600 (pion; dwa sterowniki 600 × 1600), ESP32-C6, 4 × AA,
0,169 mm na piksel. Pracuje na **firmware offline producenta**
([paperlesspaper-firmware-offline](https://github.com/paperlesspaper/paperlesspaper-firmware-offline)),
bez chmury: budzi się, pobiera jeden adres, rysuje, zasypia. Nie da się
jej obudzić z sieci. Kod serwera: `server/src/frame_server/frames/`
(nic w nim nie dotyka ramki Samsunga).

| Co | Jak |
|---|---|
| Zapytanie ramki | `GET /op/<token>.bmp` (bez autoryzacji, poza `/panel/`; token jest sekretem ramki). Adres do 128 znaków, bez przekierowań, wpisany raz w ramce jako „Download URL”. Pola „Settings JSON URL” nie używamy. |
| Dwa pytania w pobudce | Dla adresu `http://` firmware pyta dwa razy: najpierw o przekierowanie (`getRedirect`: te same nagłówki ramki, bez `If-None-Match`, treści i nagłówka snu nie czyta), po ułamku sekundy o obraz. Serwer liczy pytanie do 10 s po poprzednim za tę samą pobudkę (`TWICE`): ten sam sen i ten sam stopień „wróć później” (EXPERIMENTS P1). |
| Nagłówki ramki | `X-OpenPaper-Battery-Millivolts`, `-USB-Connected`, `-Charging`, `-Firmware-Version`, `-Display` (`epd13`), `-Wakeup` (`timer` / `button` / `motion` / `reset`), `-WiFi-RSSI`, `-Orientation` (0–3), oraz `If-None-Match`. Zapytanie bez żadnego `X-OpenPaper-*` (przeglądarka, „Prüfen” na stronie producenta) serwer traktuje jako podgląd: nic nie zmienia w stanie ramki. |
| Odpowiedź | `200` z BMP albo `304`; zawsze `ETag`, `Last-Modified` i `X-OpenPaper-Sleep-Seconds` (60–86400). Nagłówek snu ramka czyta tylko przy 200 i 304; przy błędzie pokazuje tekst błędu i śpi według własnego ustawienia. |
| Obraz | BMP 4 bity na piksel, 1200 × 1600, **z ujemną wysokością (od góry)**, indeksy = kody farb panelu: 0 czerń, 1 błękit, 2 zieleń, 3 czerwień, 5 żółć, 6 biel. Tylko taki plik idzie 1:1; każdy inny (JPEG, inne wymiary, BMP od dołu) firmware sam przelicza prostą dyfuzją błędu wobec farb nominalnych. |
| Dither | Po stronie serwera, pełny (`frames/inked.py`): wobec farb **zmierzonych** z planszy barw (albo domyślnych), zapis w kodach farb. Inaczej niż u Samsunga, który ditheruje sam. Najciemniejsze i najjaśniejsze miejsce samego obrazu (1. i 99. setna jasności, bez passe-partout) staje się czernią i bielą panelu (`inked.span`). Jak barwy obrazu trafiają na farby, mówi **sposób** (`inked.MANNERS`): czym jest szarość (szarość z pomiaru albo odcień mieszanki czerni z bielą), jak jasne są jasne partie i ile zachowują koloru (`white_point`, `highlight_chroma`, jak dla Samsunga w E14), ile jasności jasna barwa oddaje za kolor (`gamut.GIVEN`) i który raster (najbliższa farba z dyfuzją błędu, najmniej farb: `dither.coverage`, albo stopień między nimi, `Manner.fewest`: udziały farb obu rastrów zmieszane, przy czym udziały pierwszego są zmierzone na płaskich polach, `dither.habit`). Domyślny sposób (`inked.MANNER`) to „paper”: jak obraz szykowany dla Samsunga. Który wygląda dobrze, wybiera się na samej ramce: `POST /api/frames/{id}/trial` (ciało `{"manners": [...]}`, do czterech nazw, domyślnie `inked.TRIAL`) pokazuje przy najbliższym zapytaniu dzieło z ramki cztery razy na jednej planszy, każde z literą swojego sposobu (`inked.LETTERED`: A room, B paper, C pure, D warm, E fine, F mid, G crisp, H vivid, I even, J clean; litera znaczy to samo na każdej planszy); przycisk ramki przywraca dzieło, a wybrany sposób zapisuje `PATCH /api/frames/{id}` z `manner` (ramka dostaje dzieło narysowane od nowa). Ramka ma też **odcień** dobrany na oko (`tint`: `{"a": …, "b": …}`, przesunięcie w OKLab do ±0,05; a w górę = mniej zieleni, b w górę = cieplej; zapis tym samym `PATCH`): dodawany każdej barwie poza najjaśniejszymi partiami, goły papier zostaje goły; ciemne i jasne partie mogą mieć własne przesunięcie (`"dark": {"a","b"}`, `"light": {…}`; brak = jak średnie). Pole planszy może mieć własny odcień po dwukropku („mid:0.012,-0.01” albo ciemne/średnie/jasne: „mid:0,0/0.012,-0.008/0.006,0”) i po drugim dwukropku własny wygląd („mid:0.012,0:-0.4,0.5,0”: jasność, kontrast, nasycenie jak w `look`); z `"items": [id, …]` (do dwóch dalszych dzieł) plansza ma wiersz na dzieło, a warianty (do trzech) stoją obok siebie pod tym samym numerem w każdym wierszu; następna plansza wysłana na miejsce wiszącej zostaje do naciśnięcia przycisku na niej samej; plansza z więcej niż czterema polami (do dziewięciu) albo z odcieniami jest siatką 3×3 z numerami od 1 wierszami i paskiem trzech szarości pod każdym obrazem. Plansze i wybór ustawia się z Maca, w aplikacji ich nie ma (decyzja z 2026-12-22). Trzy kolejne zamiary liczone z pomiarów (P4, P8, P9) nie wyglądały dobrze, choć panel pokazywał dokładnie to, co zamierzono: panel miesza farby jak światło. Zmiana sposobu rysowania w kodzie (`inked.WAY`) rysuje od nowa to, co ramka pokazuje i co na nią czeka. |
| Plansza z zewnątrz | `POST /api/frames/{id}/given` (właściciel): ciało to gotowy plik panelu (BMP 4 bit, od góry, natywny rozmiar, same kody farb; inaczej 422). Serwer zapisuje go z własnym nagłówkiem i pokazuje jak planszę próbną przy najbliższym pytaniu ramki. Liczy ją `server/scripts/frame_sheet.py` (Mac, kod gałęzi) z `GET …/drawing/{dzieło}` i `…/original`. |
| Orientacja | Ramka leżąca: serwer obraca obraz o ćwierć obrotu do natywnego pionu. Firmware ma autorotację z akcelerometru: `X-OpenPaper-Orientation` 0 i 2 to przeciwne boki, 1 i 3 też, a przy 2 i 3 obraca obraz o 180° (nigdy o 90°). „Obróć obraz o 180°” w aplikacji jest więc tylko ręczną poprawką. Kierunek ćwierć obrotu i to, która para oznacza pion, do potwierdzenia na urządzeniu (P2). |
| Sen | Do następnej zmiany (albo „dodatkowej pobudki”), z poprawką na zegar ramki (uczony z kolejnych zapytań, 0,9–1,1). Obraz „na teraz”, który serwer dopiero rysuje: 120 s. Nic do pokazania: schodki 120, 300, 900, 3600 s. |
| Przycisk | Duży przycisk z tyłu (reset). Jedno naciśnięcie: 30 s trybu ustawień (Bluetooth), potem zwykłe pobranie, razem około 1–1,5 min do obrazu. Dwa naciśnięcia (w ciągu 3 s): bez trybu ustawień i z pobraniem także niezmienionego obrazu. Pięć naciśnięć: ustawienia fabryczne. Ramka zgłasza `X-OpenPaper-Wakeup: button` (tak samo po wymianie baterii); serwer daje wtedy następne dzieło (`button_next`). |
| Bateria | Poniżej 4,4 V aplikacja prosi o wymianę; poniżej 4,0 V firmware nie odświeża już obrazu. |
| Skan planszy barw | (Tak było w aplikacji od 1.145.624 do wydania z 2026-12-24; potem kalibracja znikła z aplikacji, patrz wiersz „Kalibracja farb”.) Robiony wprost z „Kalibracja farb” na stronie ramki (Mateusz 2026-12-20 12:38 UTC: „Kalibrację barw w całości przeprowadź w karcie kalibracja farb. Pomiń dodawanie do galerii etc.”), jednym zdjęciem na wprost albo pod lekkim kątem, bez zdjęć z boków, bez łączenia i bez ustawiania narożników (Mateusz 2026-12-20 22:33 UTC: „Trzeba zostawić zdjęcie na wprost lub pod lekkim kątem. bez składania z bocznymi. Myślę że kadrowanie może zrobić automat po znacznika w narożnych planszy.”): serwer znajduje planszę na całym zdjęciu po znacznikach ArUco w jej rogach (`chart._found`, wystarczą trzy). Telefon wysyła gotowe zdjęcie z `no_work` (serwer nie robi z niego obrazów dzieła), a `POST /api/frames/{id}/inks` z jego `token` czyta farby i zwalnia czekające zdjęcie. Skan nigdy nie jest dziełem ani nie trafia do Kolekcji prywatnej; kopia zostaje w folderze ramki (`chart-scan.jpg`, nieudany: `chart-scan-failed.jpg`), a źródła skanu dwa tygodnie w `scan-sources/<token>/`. Starsza aplikacja (bez `token`): odczyt z najnowszego skanu w Kolekcji prywatnej, który serwer potem z niej usuwa. |
| „Prüfen” na stronie producenta | Nie używać przy naszym adresie: gdy przeglądarka nie pobierze obrazu wprost (a ze strony https nie pobierze http), strona wysyła adres do publicznych pośredników (corsproxy.io, allorigins), o ile host nie wygląda na prywatny. NAS ma adres z puli publicznej (192.100.…), więc token poszedłby w świat. Samo zapytanie przeglądarki, bez nagłówków `X-OpenPaper-*`, niczego w stanie ramki nie zmienia. |
| Błąd pobrania | Ramka pokazuje raz tekst błędu i próbuje po 5 min, 15 min, 1 h, potem co swój interwał (co najmniej 1 h). Naciśnięcie przycisku zaczyna od nowa. |
| Kalibracja farb | `POST /api/frames/{id}/chart` (plansza 5 × 5 z samych czystych farb: każda farba w czterech polach, parami po przeciwnych stronach środka, biel w rogach i w środku; znaczniki ArUco 14–17, plansza z polami mieszanymi z 1.145.624–626 miała 10–13 i jej skan dostaje prośbę o pokazanie nowej), jedno zdjęcie planszy aparatem skanu z kartą koloru obok, robione z tej samej karty, `POST /api/frames/{id}/inks` (`token` gotowego skanu, `charted`: czy telefon odczytał kartę koloru). Wyniki w `data/frames/<id>/inks.json`. Odczyt: światło w poprzek planszy wyznaczone płaszczyzną przez pięć białych pól i zdjęte, z czterech pól farby odrzucone najjaśniejsze i najciemniejsze (odblask na jednym polu nie zmienia wyniku), ostrzeżenia, gdy pola jednej farby różnią się o ponad 6 % światła papieru. Pól mieszanych nie ma (P4: przez aparat telefonu wprowadzały w błąd), przełącznika „Farby według pól mieszanych” też już nie. Od wydania z 2026-12-24 w aplikacji nie ma kalibracji (Mateusz: „Usuń całkiem z aplikacji”): planszę pokazuje się i farby czyta z Maca przez te same adresy (`item_id` skanu planszy zrobionego w aplikacji jako własne dzieło, z kartą koloru obok). Ramka z zapisanym sposobem rysowania (`manner`, wygląd dobrany na oko) nie przyjmuje nowego pomiaru ani powrotu do farb producenta: `POST` i `DELETE …/inks` odpowiadają 409. |
| Aplikacja | `/api/frames…` (lista, dodanie, ustawienia, „pokaż”, kolejka, „następne”, podgląd w farbach ramki). |
| Kadr dzieła dla ramki | `GET/PUT/DELETE /api/frames/{id}/framing/{dzieło}` i `…/preview`: kadr pod proporcje płótna tej ramki (3:4 w pionie, 4:3 w poziomie), trzymany przy dziele pod kluczem kształtu („3x4”, „4x3”) obok kadrów ramki Samsung. Bez własnego kadru ramka idzie za kadrem ramki głównej dla tej samej orientacji. Po zapisaniu obraz, który ramka pokazuje albo który na nią czeka, jest rysowany od nowa i trafia na nią przy najbliższej pobudce. |

Przed wgraniem firmware'u offline: kopia partycji z certyfikatami chmury
producenta (strona producenta w Chrome, Firmware → USB-Kabel →
„Zertifikate sichern”), żeby dało się wrócić do ich aplikacji. Strona czyta
z prędkością 921600 i odczytu nie sprawdza; na macOS z tym modelem odczyt bywa
zrywany (issue #29 firmware'u offline), przy 115200 działa. Kopię robić dwa razy
i porównać pliki (262 144 bajty), a gdy strona zawodzi: `esptool --chip esp32c6
--baud 115200 read_flash 0x3B0000 0x40000 plik.bin`.

Po kablu bez strony producenta (sprawdzone 2026-12-20, EXPERIMENTS P7): płytka
nie ma automatycznego resetu, a firmware (producenta i offline) przechodzi do
bootloadera ROM, gdy przy starcie dostaje na porcie szeregowym (115200) bajt
„B”; wysyłać go co 100 ms i nacisnąć raz duży przycisk, potem esptool z
`--before no_reset --after no_reset`, odczyty przy 115200 (460800 zrywa).
Firmware offline dla 13,3″ to `firmware_offline_epd13.bin` ze strony producenta,
pisany pod `0x10000` razem z `0xE000` (0x2000 × 0xFF, żeby ruszył app0), bez
kasowania reszty; partycja certyfikatów `0x3B0000` zostaje.

## Kolejne ramki: InkJoy Muse 13,3″

Trzecia ramka Mateusza (2026-12-24: „Mam jeszcze ramkę InkJoy.”, „13,3””).
Panel Spectra 6 S133E6, natywnie 1200 × 1600 (pion), bateria 5000 mAh. Sama
o nic nie pyta: obraz **wysyła** jej chmura producenta, a chmurze nasz serwer
przez [oficjalne API](https://openapi.inkjoyframe.com). Kod:
`frames/inkjoy.py` (konto i API), `frames/push.py` (wysyłanie). Kolejka,
godziny, kadr i rysowanie są wspólne z OpenPaper (`Kind.pushed`). Wszystko
poniżej jest z dokumentacji producenta i z notatek innych właścicieli; na
ramce Mateusza jeszcze nic nie sprawdzone (EXPERIMENTS I1–I5).

| Co | Jak |
|---|---|
| Odpowiedzi API | Zawsze `{code, msg, data}`, `code` 0 = udało się, także przy HTTP 200. |
| Konto | `POST /api/v1/auth/login` (e-mail, hasło) daje token do `Authorization: Bearer`. Drugie logowanie unieważnia pierwszy token, więc pytania idą po jednym, a przy odrzuconym tokenie serwer loguje się ponownie raz. Hasło wpisuje się tylko w aplikacji (Konfiguracja → Kolejne ramki), serwer sprawdza je logowaniem przed zapisaniem i nigdy nie odsyła. Hasło, które przestało działać, nie jest próbowane w kółko. |
| Ramki | `GET /api/v1/devices`: rozmiar, `status` (`ONLINE`, `OFFLINE`, `SLEEPING`, `SHUTDOWN`), `orientation` (0, 90, 180, 270), a w `currentStatus` bateria 0–100, ładowanie, sygnał Wi-Fi i firmware. Serwer pyta co 10 min, a gdy ma obraz do wysłania, co minutę (co 3 min, gdy ramki nie ma w sieci). |
| Obraz | `POST /api/v1/devices/{id}/publish`, formularz z plikiem PNG i `timezone`; bez `adjust` plik musi mieć rozmiar panelu. Wysyłamy zawsze natywny pion 1200 × 1600, dla ramki leżącej obrócony o ćwierć obrotu. Ustawień orientacji w chmurze nie zmieniamy. |
| Bez podwójnych wysłań | Obraz idzie też do ramki `SLEEPING` (chmura wciąż ją ma), nie do `OFFLINE` i `SHUTDOWN`. Po `FAILED` serwer pyta jeszcze raz, zanim wyśle ponownie, a uśpionej nie wysyła drugi raz, dopóki się nie obudzi. Nowy obraz czeka do 10 min, aż poprzedni się rozstrzygnie. Gdy na wysłanie nie przyszła odpowiedź, serwer szuka go w `publish/history/list`. |
| Kto rozkłada barwy | Domyślnie chmura InkJoy z obrazu w pełnych barwach. `dots` w ustawieniach ramki: nasz raster w czystych barwach farb. Czy chmura zostawia go bez zmian, producent nie pisze; pokazuje to `POST /api/frames/{id}/halves` („Porównaj na ramce”): lewa połowa dzieła w pełnych barwach, prawa w naszym rastrze. |
| Potwierdzenie | `GET /api/v1/devices/playCheck/{id}/{numer}`: `SUCCESS` i `displayStatus` `END` znaczą, że obraz jest na ekranie. Starsze ramki nie podają `displayStatus`, wtedy wystarcza `SUCCESS` po 3 min. `FAILED` przychodzi po 40 s bez odpowiedzi i może się jeszcze odwołać, więc serwer czeka 4 min i dopiero wysyła ponownie (po 1, 5, 15 i 60 min). |
| Limit | Kod 10011 „try again in N seconds”: inni zmierzyli około 50 obrazów na dobę na ramkę. Serwer odczekuje podany czas. |
| Ramka poza siecią | Dzieło, którego jeszcze nie pokazała, czeka na nią, a kolejka nie biegnie dalej. |
| Pokaz w aplikacji InkJoy | Aktywny harmonogram albo pokaz slajdów na tej ramce zastępowałby nasze obrazy: trzeba go wyłączyć. |

## Źródła

- [johanneswilm/ha-emdx](https://github.com/johanneswilm/ha-emdx): integracja HA, zweryfikowana na EM32DX z firmware S-RSEDWWC-1050.1.
- [WeeJeWel/node-samsung-emdx](https://github.com/WeeJeWel/node-samsung-emdx) i [node-samsung-mdc](https://github.com/WeeJeWel/node-samsung-mdc): pierwsze publiczne odtworzenie przepływu content download.
- [Samsung Epaper API (Tizen)](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/epaper-api.html?device=signage)
- [CNX Software: EMDX, Tizen 8, 2560×1440](https://www.cnx-software.com/2025/04/09/samsung-32-emdx-color-e-paper-display-runs-tizen-8-0-offers-2560x1440-resolution-up-to-200-days-of-battery-life/)
- [Samsung: 32" Color E-paper EM32DX](https://www.samsung.com/hk_en/business/smart-signage/e-paper/color-e-paper-emdx-a-lh32emdiagbxxk/)
- [paperlesspaper-firmware-offline](https://github.com/paperlesspaper/paperlesspaper-firmware-offline): firmware offline OpenPaper (nagłówki, BMP, sen).
