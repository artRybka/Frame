# Budzenie ekranu na baterii

Problem z Etapu 0 (E8, 2026-10-24, firmware S-RSEDWWC-1130.7): po odpięciu
ładowarki ekran od razu znika z sieci (brak pinga i MDC). Wake-on-LAN przez
Wi-Fi go nie budzi, mimo że network standby (`0xB5`) był włączony. Pomaga
tylko krótkie naciśnięcie przycisku zasilania. Po wybudzeniu ekran nie pobrał
sam ponownie `content.json`.

Ten dokument zbiera, co wiadomo z sieci, możliwe rozwiązania i plan testu
na ekranie (E13).

## Co mówią źródła

1. **Budzik ekranu przez MDC `0x25` (on-timer).** Projekt
   [taylorRichie/node-samsung-emdx](https://github.com/taylorRichie/node-samsung-emdx)
   (EM32DX, firmware 1050.1) używa go produkcyjnie: przed uśpieniem ustawia
   budzik `[en, repeat, hh, mm, 01]`, wyłącza network standby i wyłącza ekran
   (`0x11 00`). Ekran budzi się sam o hh:mm według własnego zegara (`0xA7`).
   Serwer co 30 s próbuje połączyć się przez MDC, a gdy ekran się pojawi,
   wysyła obraz i po kilku minutach znowu go usypia. Budzik ma tylko godzinę
   i minutę, więc działa codziennie (repeat `02`), a dłuższe odstępy obsługują
   „puste” pobudki, po których serwer od razu usypia ekran. Kody repeat:
   `01` raz, `02` codziennie, `03` pn–pt, `04` pn–sb, `05` sb–nd. Zegar
   budzika jest lokalny: serwer musi liczyć w strefie czasowej ekranu.
   W [ha-emdx](https://github.com/johanneswilm/ha-emdx) (`switch.py`) autor
   pisze wprost: z głębokiego uśpienia budzi tylko przycisk „albo on-timer”.
   U nas `0x25` odpowiada `00`, czyli budzik istnieje i jest wyłączony.
2. **Zdalne budzenie wymaga Wi-Fi 2,4 GHz.** Instrukcja Samsunga
   (EM32DX / EM32DX-A, sekcja „Network Settings (Wireless)”): *„EM32DX-A
   models only: To enable remote wake-up via the mobile app, VXT, or a custom
   app, a 2.4GHz Wi-Fi network connection is required.”* Karta katalogowa
   EM32DX-A podaje **dwa moduły Wi-Fi (802.11n i 802.11ac)**. Najpewniej
   w uśpieniu działa tylko oszczędny moduł 2,4 GHz. Jeśli ekran jest
   połączony z siecią 5 GHz, w uśpieniu jest głuchy, niezależnie od network
   standby. Nie wiemy jeszcze, czy nasz egzemplarz to EM32DX czy EM32DX-A
   (etykieta: `LH32EMDIA…` to wersja A, `LH32EMDIB…` zwykła).
3. **Ustawienia w aplikacji Samsung E-Paper** (menu „Power and Energy
   Saving”): tryb uśpienia *Sleep mode / Deep sleep mode / Sleep mode off*
   oraz *Sleep After* (czas bezczynności przed uśpieniem). Instrukcja ostrzega,
   że zmiana zwiększa zużycie baterii, a włączony network standby może
   rozładować baterię bez ostrzeżenia. Samsung podaje do 500 dni pracy przy
   zmianie co 3 dni z network standby **wyłączonym**.
4. **Tryb Auto ekranu**: przytrzymanie przycisku Mode przełącza Manual/Auto.
   W trybie Auto ekran sam zmienia obrazy z pamięci wewnętrznej, domyślnie
   co 4 godziny. Ekran ma więc własny harmonogram, który działa bez sieci
   (sprawdza E6).
5. **API Tizen E-Paper** (`webapis.epaper.setScheduleWakeupTime`,
   `setAutoSleepTime`, `setNetworkStandby`) daje pełną kontrolę z własnej
   aplikacji (Custom App URL), ale wymaga przywileju **Partner**. To ta sama
   funkcja co budzik `0x25`, tylko trudniej dostępna.
6. Nikt nie zgłaszał publicznie (GitHub, fora) problemu „WoL nie działa na
   baterii”. Obie integracje testowano głównie na zasilaczu. W
   node-samsung-emdx zaobserwowano, że po wyłączeniu przez MDC ekran jest
   osiągalny jeszcze ok. 2 minuty.

## Możliwe rozwiązania

| | Rozwiązanie | Wykonalność | Bateria | Zmiana na żądanie | Uwagi |
|---|---|---|---|---|---|
| A | **Budzik `0x25` + spotkanie z serwerem** | wysoka (działa u innych na EM32DX) | najlepsza (network standby wył.) | nie, do najbliższej pobudki albo przycisku | Główna propozycja. Działa także między podsieciami, bo to serwer łączy się z ekranem przez MDC (TCP). |
| B | **Wi-Fi 2,4 GHz + network standby + WoL** | średnia (jeśli to EM32DX-A, Samsung to wspiera) | gorsza | tak | Magic packet z NAS (inna podsieć) nie dotrze broadcastem. Potrzebny nadawca w 203.0.113.x (router, HA, Mac) albo unicast przez router ze stałym wpisem ARP. |
| C | **Przycisk + serwer czekający na ekran** | wysoka | bez wpływu | tak, ręcznie | Uzupełnienie A: krótkie naciśnięcie budzi ekran, serwer to widzi i od razu wysyła zaległy obraz. |
| D | **Playlista w manifeście / tryb Auto** | nieznana (E6) | dobra | nie | Kilka obrazów naraz, ekran zmienia je sam, bez sieci. Uzupełnienie A przy rzadkich pobudkach. |
| E | Własna aplikacja Tizen (`setScheduleWakeupTime`) | **potwierdzona (E16)**, wymaga certyfikatu Samsunga Partner z DUID ramki | dobra | nie | Jedyny działający budzik na 1130.7, patrz [niżej](#aplikacja-custom-budzik-działa-e16-2026-10-28). |
| F | Stałe zasilanie (USB-C albo przejściówka PoE) | pewna | nie dotyczy | tak | Rezygnacja z baterii, kabel do ramki. |

**Rekomendacja:** A jako podstawa polityki zasilania (2.6 w planie), C dla
zmian na żądanie, a B sprawdzić jednym testem, bo jeśli ekran to EM32DX-A
w sieci 5 GHz, przeniesienie go na 2,4 GHz może przywrócić WoL. Polityka:

- na ładowarce: jak dziś, wysyłka od razu;
- na baterii: przed uśpieniem serwer ustawia budzik na najbliższą zmianę
  (np. 07:00), wyłącza network standby i usypia ekran. Zmiany z aplikacji
  czekają w kolejce do pobudki, a aplikacja pokazuje „zmieni się o 07:00
  albo po naciśnięciu przycisku na ramce”.

## Aplikacja Custom: budzik działa (E16, 2026-10-28)

Własna aplikacja Tizen w trybie **Custom** sama budzi ramkę na baterii.
Sprawdzone aplikacją testową WakeProbe ([scripts/wakeprobe](../scripts/wakeprobe/)),
firmware 1130.7, ramka na baterii, network standby wł.

**Instalacja (tryb Custom = SSSP URL Launcher):**

- W aplikacji Samsung E-Paper: Content source → Custom, adres aplikacji
  (np. `http://192.0.2.30:3000/app`), Time Out (sekundy, ustawiliśmy 300),
  przełącznik Developer mode. To samo da się ustawić przez MDC: `0xC7` z
  podkomendą `0x82` + URL (ASCII) i `0x81 01` (tryb Custom). **Zapis
  `0x81 01` od razu wyzwala instalację**; sama zmiana URL nie.
- Zwykła strona nie wystarczy. Ramka pobiera `<url>/sssp_config.xml`
  (`<widget><ver>…</ver><size>bajty wgt</size><widgetname>WakeProbe</widgetname></widget>`),
  a zaraz potem `<url>/<widgetname>.wgt`. Zapytania bez User-Agenta.
- Paczka musi być podpisana **certyfikatem Samsunga**. Podpis własny
  (W3C widget signing z własnym CA), sam podpis autora i paczka bez podpisu
  kończą się czarnym ekranem bez żadnego ruchu z aplikacji. Instalacja przez
  sdb pokazuje przyczynę: `install failed[118, -12], reason: Check
  certificate error : :Invalid certificate chain with certificate in
  signature.`
- Działa certyfikat z Tizen Studio 6.1 + Samsung Certificate Extension:
  Certificate Manager → Samsung → TV, poziom **Partner** (był do wyboru na
  zwykłym koncie Samsung), DUID ramki `<DUID ramki>` (z `sdb shell 0
  getduid`; `webapis.productinfo.getDuid()` zwraca inny, `HQTFRZQO3L36X`).
  Profil `frame` jest na Macu Mateusza (`~/SamsungCertificate/frame`),
  pakowanie: `tizen package -t wgt -s frame -- <katalog>`. Certyfikat
  pasuje tylko do tej ramki.
- `config.xml`: przywilej `http://developer.samsung.com/privilege/systemcontrol`,
  metadane `http://samsung.com/tv/metadata/application/epaper.support` =
  `true`, profil `tv-samsung`. Skrypt `$WEBAPIS/webapis/webapis.js`.
- Developer mode (w aplikacji Samsunga: IP komputera + restart ramki)
  otwiera sdb na `:26101`: `sdb connect`, `tizen install`, `tizen run`.
  Do pracy na co dzień niepotrzebny.

**API (`webapis.epaper.getVersion()` = `"1.0"`), sprawdzone wywołania:**

| Wywołanie | Wynik |
|---|---|
| `setScheduleWakeupTime({year, month, day, hour, minute, second})` | czas lokalny ramki (JS `Date`, strefa CET), zwraca liczbowy id (173, 175, …) |
| `getScheduleWakeupTime(id)` | ten sam obiekt `{day, hour, minute, month, second, year}` |
| `cancelScheduleWakeupTime(id)` | działa dla budzika ustawionego w tym samym okresie czuwania (potem `getScheduleWakeupTime(id)` → `UnknownError` 9999); dla id sprzed ostatniej pobudki zawsze `UnknownError` 9999 |
| `goToSleep()` | usypia ramkę; JS działa jeszcze 20–130 s, potem ramka znika z sieci |
| `isScheduledPlayBootReason()` | liczba: `0` po zwykłym starcie, `1` po pobudce z budzika; wartość „lepka”: zostaje `1` także po pobudce przez WoL i przy starcie aplikacji z sdb |
| `getAutoSleepTime()` | liczba minut (`20` przy „Sleep After” 00:20), nie napis z dokumentacji |
| `getNetworkStandby()` | `"ON"` |
| `getScreenRefreshTime()` | `{"hour": "3", "minute": "0"}` (napisy) |
| `getBatteryWarningIconDisplay()` | `"ON"` |

**Zachowanie:**

- Pobudki w ciągu kilku sekund od zadanej godziny: 00:49:01 (budzik
  00:49:11), 00:56:00 (00:56:02), ok. 00:59:05 (00:59:00), 01:02:01
  (01:02:09). Ramka wraca do sieci sama, bez przycisku i bez WoL.
- Po pobudce aplikacja jest **wznawiana**, a nie uruchamiana od nowa: timery
  JS stoją w czasie snu, `document.visibilityState` jest `visible`. Aplikacja
  musi sama wykryć wznowienie (np. przerwa w liczniku) i wtedy zapytać
  serwer, co pokazać.
- Ekran pokazuje to, co narysuje strona (biała strona z tekstem pojawiła się
  zaraz po starcie). Aplikacja może więc wyświetlać obraz sama.
- Przy usypianiu launcher czasem pobiera `sssp_config.xml` i paczkę
  ponownie, instaluje ją i uruchamia aplikację od nowa zamiast zasnąć
  (00:45:41 i 00:56:31; przy 00:49:00, 00:53:32 i 00:59:39 nie). Aplikacja
  musi to znosić: po starcie zawsze pyta serwer o stan i ustawia budzik od nowa.
- Budziki się sumują, a `cancelScheduleWakeupTime` nie działa: budzik
  ustawiony przed ponownym startem aplikacji nadal obudził ramkę (00:59).
  Aplikacja musi więc znosić pobudki „nie w porę”: zapytać serwer i od razu
  zasnąć.

**Sen płytki i pełny (testy nocne 2026-10-28, WakeProbe 1.3.x):**

- **Płytki sen** (`goToSleep()` przy network standby ON): aplikacja jest
  wznawiana. Pobudki z budzika 0–29 s przed czasem (01:39:00 dla 01:39:29).
  **WoL budzi natychmiast**: pierwsza seria postawiła ramkę po 2 s (w trybie
  Mobile z sieci potrzeba było 60–145 s).
- Budzik, który przypada, zanim ramka naprawdę zaśnie (JS działa jeszcze do
  ok. 130 s po `goToSleep()`), **przepada**: ramka zasypia i już się nie
  budzi. Budzik ustawiać co najmniej 3 min po `goToSleep()`.
- **Pełny sen** (`setNetworkStandby("OFF")`, potem `goToSleep()`): budzik
  budzi ramkę 3 razy na 3 (11–18 s przed czasem), Wi-Fi wraca po kilku
  sekundach. To jednak **zimny start**: aplikacja nie jest wznawiana, tylko
  startuje od nowa (`pageshow`, `focus`). Uruchomiła się sama tylko raz na
  trzy; w pozostałych launcher pobrał `sssp_config.xml` ok. 45 s po pobudce
  i aplikacji nie uruchomił (obserwowane przez 2–7 min). Wtedy MDC odpowiada,
  a `0xC7 81 01` uruchamia aplikację w ok. 10 s. Możliwe, że to skutek
  instalacji przez sdb w Developer mode (`isCustomAppDownloaded()` = `false`),
  do sprawdzenia przy czystej instalacji przez launcher.
- Network standby ustawiony przez aplikację zostaje po pobudce (`OFF`), więc
  po pełnym śnie aplikacja albo serwer (`0xB5 01`) musi go przywrócić.
- Bateria: od 92% (00:09) do 70% (02:18) przy ciągłych testach (ramka
  obudzona większość czasu, wiele odświeżeń ekranu).

**Obraz 1:1 z aplikacji: rozwiązane (wieczór 2026-10-28).** W `config.xml`:

```xml
<tizen:metadata key="http://tizen.org/metadata/app_ui_type/base_screen_resolution" value="always"/>
```

Z tym wpisem strona ma 2560×1440 (`innerWidth`, `screen`, `visualViewport`,
`devicePixelRatio` 1), a PNG 2560×1440 w `<img>` 2560×1440
(`image-rendering: pixelated`) jest pokazywany piksel w piksel: szachownica
1 px wygląda jak równa szarość, paski 1 px w sześciu farbach są ostre
(zdjęcie Mateusza). Wpis podpatrzony w metadanych VXT Playera
(`tizen.application.getAppMetaData("PbHvnmrROv.VXPlayer")`); wartość
`extensive` z dokumentacji Samsunga nic nie zmienia. Odświeżenie po
`img.onload` dalej trzeba wymusić zmianą stylu. Serwer może więc wysyłać
ten sam obraz 2560×1440 co w trybie Mobile (nasz dither albo passthrough).

**Zasady dla aplikacji ramki (wieczór 2026-10-28, Developer mode wył.):**

- Czasy: po jednej zmianie strony (podmiana `src` obrazu już pobranego
  i zdekodowanego) ekran zaczyna mrugać po ok. 10 s i mruga ok. 29 s, czyli
  ok. 40 s razem. Do paska postępu w iOS.
- Pobieranie: Wi-Fi przy ramce słabe (poziom 2, 2,4 GHz, kanał 6), XHR
  60–215 KB/s; `<img>` nałożony na odświeżanie jest 4–10× wolniejszy.
  Najpierw pełne pobranie przez XHR (postęp z `onprogress`), potem
  `FileReader.readAsDataURL` → `img.decode()` → jedna podmiana. Adresy `blob:`
  z pochodzenia `file://` nie działają (błąd obrazka). JPEG q95 4:4:4
  (ok. 1 MB) zamiast PNG 3–4 MB.
- Nie przełączać `visibility`: ekran potrafi zostać w stanie ukrytym.
- **Nie usypiać w trakcie odświeżania:** `goToSleep()` 14 s po zmianie przerwał
  odświeżanie (szaro-brązowy ekran) i budzik przepadł. Usypiać ≥45–60 s po
  ostatniej zmianie ekranu.
- **Pełny sen** (standby OFF) na ładowarce i na baterii: budzik zawsze budzi
  (zimny start), ale **launcher sam aplikacji nie uruchamia** (tylko 2 z 9
  zimnych startów). Także przy czystej instalacji przez launcher, bez
  Developer mode i z `<webtype>tizen</webtype>`: przy tej samej wersji
  launcher pobiera `sssp_config.xml` i stoi, przy 404 też. **Potrzebne:**
  serwer po planowanej pobudce czeka na raport aplikacji i po ok. 60 s ciszy
  wysyła MDC `0xC7 81 01` (start w ok. 10 s, 8 z 8). Aplikacja po starcie
  przywraca `setNetworkStandby("ON")`.
- **Z network standby wył. WoL nie budzi ramki**, tylko budzik albo przycisk.
- Instalacja przez launcher działa bez Developer mode (certyfikat Partner
  z DUID wystarcza); `isCustomAppDownloaded()` zawsze `false`.
  `sssp_config.xml`: `<widget><ver>1.7.1</ver><size>…</size><widgetname>WakeProbe</widgetname><webtype>tizen</webtype></widget>`.
- Aktualizacja bez klikania (sprawdzone 21:00): serwer podnosi `<ver>`
  w `sssp_config.xml` i wystawia nową paczkę, aplikacja woła
  `webapis.systemcontrol.rebootDevice()`, po restarcie launcher instaluje nową
  wersję (ale jej nie uruchamia), serwer wysyła `0xC7 81 01`.
- Podpis bez Tizen Studio: `scripts/wakeprobe/sign_wgt.py` podpisuje
  katalog aplikacji certyfikatami Samsunga z profilu (`author.p12`,
  `distributor.p12`, hasło w pliku `.password`); paczki 1.7.3 i 1.7.4 tak
  podpisane launcher zainstalował i uruchomił. Serwer na NAS może więc sam
  budować aplikację. Certyfikaty i hasło tylko lokalnie, nigdy w repozytorium.
  **Certyfikaty ważne do 2027-10-27:** odnowić w Certificate Managerze.
  Daty sprawdzone 2026-11-03: oba liście (author `CN=frame` od „Samsung VD
  Author CA”, distributor `CN=TizenSDK` od „VD DEVELOPER Partner CA Class”)
  2026-10-27 → 2027-10-27; pośredni certyfikat autora do 2040-06-19 (korzeń
  „Tizen Developers Root Class” do 2033-12-25), pośredni dystrybutora do
  2029-06-16, więc odnowiony dystrybutor nie będzie ważny dłużej, dopóki
  Samsung nie wyda nowego (pewnie z Tizen Studio). Ważności nie da się
  wydłużyć: odnowienie to ten sam profil `frame`, nowy certyfikat
  dystrybutora (Samsung, TV, Partner, ten sam DUID) i stary albo przedłużony
  z tym samym kluczem certyfikat autora. Po wygaśnięciu ramka nie przyjmie
  nowej paczki (zmiana plików aplikacji, ratowanie zawieszonej przez nową
  wersję, reinstalacja przez launcher), więc trzeba zdążyć przed datą.
- Po wyłączeniu i włączeniu ramka potrafi połączyć się z inną zapamiętaną
  siecią Wi-Fi (raz „Sasiad IoT”, 198.51.100.20): wtedy serwer jej nie widzi.
  Aplikacja powinna raportować SSID i IP.
- Launcher sprawdza wersję także przy części wywołań `goToSleep()`; przy
  niezgodności przeinstalowuje i uruchamia aplikację (ekran instalacji).
  Serwer ma podawać tę wersję, która jest zainstalowana.
- Ramka nie ma czujników (akcelerometr, żyroskop, światło: brak), tylko
  mikrofon. Wi-Fi do odczytu: poziom sygnału, SSID, IP, częstotliwość.

**Wyświetlanie obrazu (rano 2026-10-28, przy ramce):**

- Wbudowanego odtwarzacza (Mobile, 1:1) nie da się łączyć z aplikacją:
  po wysyłce `0xC7 53 80` w trybie Custom na ekranie została strona
  aplikacji; `hide()` nie przerysowuje ekranu; po `exit()` launcher
  uruchamia aplikację ponownie w ok. 10 s, także po przełączeniu `0xC7 81`
  na `02` (Mobile). Wartości `0xC7 81`: `01` Custom, `02` Mobile, `00` czarny
  ekran. `avplay`/`epavplay` odrzucają PNG (`PLAYER_ERROR_NOT_SUPPORTED_FILE`).
- **Działa obraz rysowany przez aplikację:** JPEG 1920×1080 w `<img>` na
  cały ekran; ramka powiększa go do 2560×1440 i sama ditheruje (wygląd jak
  passthrough). Tekst czytelny od ok. 16 px, linie 2–4 px czyste, 1 px
  miękkie. Mateusz: „nie jest źle, ale na drobnych liniach 1px widać brak
  ostrości”.
- E-papier **nie** odświeża się sam po doczytaniu obrazka: po `img.onload`
  trzeba zmienić styl (np. `opacity` 0.99 i z powrotem 1 po 300 ms).
  `screenRefreshNow()` rzuca `UnknownError`.

**Pytania do aplikacji ramki (odpowiedzi):**

1. **Obraz 1:1: tak, z `base_screen_resolution` = `always`** (wyżej). Bez
   tego wpisu strona ma `screen` 1920×1080 i
   `devicePixelRatio` 1 (`tizen.systeminfo` DISPLAY też 1920×1080, a
   capability `screen.height` = 1440), panel ma 2560×1440, więc obraz ze strony
   jest skalowany ×4/3 i nasz dithering się rozjedzie. Strona odświeża ekran
   sama, bez `screenRefreshNow()`.
   `webapis.unipicture` (2.92) **nie działa**: `create()` → stan `INIT`,
   `setScalerType("MAIN"|"SUB")` ok, `setGeometry` zna `"FIT_SCREEN"` i
   `"ZOOM"`, `rotate` zna `"0"/"90"/"180"/"270"`, `setSlideShowEffect`
   `"WIPE"/"SPIRAL"/"CHECKER"/"LINEAR"/"RANDOM"`. `load(ścieżka)` (też
   `file://`) zwraca bez błędu, ale stan zostaje `INIT`, a `show()`,
   `setDisplayRect()` i `useSWDecoder()` dają `PICTURE_ERROR_INVALID_STATE`.
   `loadAsync()` po `create()` **wywraca aplikację** (restart co ok. 30 s),
   z adresem `http://` także (pliku nawet nie pobiera). Pozostaje
   `webapis.epavplay` (odtwarzacz e-papieru, `open(url)`, `setDisplayRect`,
   `setDisplayMethod`) i ustawienie rozdzielczości aplikacji; do sprawdzenia
   przy ekranie. Lokalny zapis pliku działa: `tizen.download.start(new
   tizen.DownloadRequest(url, "downloads", nazwa), {oncompleted})` →
   `/opt/usr/home/owner/content/Downloads/<nazwa>` (przywilej `download`).
2. **Sieć po pobudce:** z płytkiego snu XHR działa od pierwszego taktu po
   wznowieniu; po pełnym śnie raporty startu doszły ok. 20 s po powrocie
   pingu. Ponawiać zapytania.
3. **Wznowienie:** po pobudce z płytkiego snu nie przychodzi żadne zdarzenie
   (`visibilitychange`, `focus`, `pageshow`, `online` milczą); przy zasypianiu
   przychodzą `blur` i `visibilitychange` → `hidden` tylko wtedy, gdy launcher
   przeinstalowuje aplikację. Wznowienie wykrywać przerwą w `setInterval`.
4. **Bateria w aplikacji:** `webapis.deviced.getBatteryCapacity()` → `75`
   (zgodne z MDC `0x1B 73`), `getBatteryPowerSource()` → `"NO_CHARGER"`; są też
   `addBatteryCapacityListener` i `addChargingStatusListener`.
   `tizen.systeminfo.getPropertyValue("BATTERY")` zwraca błąd DBus, a po
   pobudce bywa, że nie odpowiada wcale (zawsze z limitem czasu).
5. **MDC i WoL w trybie Custom:** MDC działa przy działającej aplikacji, po
   płytkim i po pełnym śnie; WoL budzi z płytkiego snu w 2 s. `0xC7 81 01`
   uruchamia zainstalowaną aplikację. **`0xC7 53 80` (content.json) działa
   w trybie Custom** (02:38): ramka pobiera manifest i obraz, raportuje
   `Successful`, tryb zostaje Custom (`C7 81` → `01`), aplikacja działa dalej
   (widoczna, z fokusem, bez zdarzeń), a `goToSleep()` potem usypia ramkę.
   Czy na ekranie zostaje obraz 1:1, czy strona aplikacji: do sprawdzenia
   okiem (to podstawa wariantu hybrydowego: aplikacja budzi i usypia, obraz
   idzie przez MDC).
6. **Kod z serwera: działa.** `<script src="http://<serwer>/remote.js">`
   w podpisanym `index.html` ładuje się przy każdym starcie i ma pełny dostęp
   do `webapis`. Podpisana powłoka może być stała, a logika na serwerze
   (WakeProbe 1.3 ma tak zdalną konsolę JS).

**Inne moduły (odczyty z aplikacji, 2026-10-28):**

- `epaper`: diody `setLEDStateOn` (`LED_GREEN`, `LED_RED`, `LED_BLUE`),
  `setLEDStateBlink` (`LED_250MS`, `LED_500MS`, `LED_1000MS`) i `setLEDStateOff`
  przyjmują wywołania bez błędu (efektu nikt nie widział, w nocy).
  `setBatteryWarningIconDisplay("OFF"/"ON")`, `setAutoSleepTime("30MIN")` →
  `getAutoSleepTime()` = 30 i `setScreenRefreshTime({hour, minute})` działają;
  `resetAutoSleepTime()` nie zmienia wartości.
- `deviced`: bateria (wyżej).
- `productinfo`: `getRealModel()` `EM32DX`, `getModel()` `EMDX`,
  `getModelCode()` `24_ROSEE_LFD`, `getFirmware()`, `getDuid()`,
  `getLocalSet()` `EU`, `isDisplayRotatorSupported()` `true`.
- `systemcontrol` 1.5: `getSerialNumber()`, `getCustomAppInfo()` →
  `{connectionTimeout: "300SEC", downloadServerAddress: "<url>/app/"}`,
  `getButtonLock()` `OFF`, `getOnScreenMenuOrientation()` `LANDSCAPE`,
  `isCustomAppDownloaded()` `false`; są też `setCustomAppInfo`,
  `rebootDevice`, `captureScreen` (bez odpowiedzi w 30 s), `updateFirmware`,
  `setButtonLock`. Nieobsługiwane (`NotSupportedError`): lamp schedule,
  panel mute, safety lock, IR lock, auto power on, MagicInfo.
- `timer`: `getCurrentTime()` (czas lokalny), `getNTP()` →
  `{use: "OFF", timeZone: "Africa/Casablanca"}` (strefa w ustawieniach
  ramki jest dziwna, zegar mimo to pokazuje CET), `getDST()` mode `OFF`,
  `getSystemTimeSyncTimeout()` `30SEC`; on/off timer `NotSupportedError`.
- `remotepower`: wszystko `NotSupportedError`.
- `network`: `getActiveConnectionType()` `1` (Wi-Fi); z przywilejem
  `http://developer.samsung.com/privilege/network.public` także `getIp()`,
  `getMac()`, `getWiFiSignalStrengthLevel()` (3). `tizen.systeminfo`
  WIFI_NETWORK daje SSID, siłę sygnału (0,87) i IP.
- `0xC7 81 01` przy już wybranym Custom tylko uruchamia aplikację od nowa (też
  zawieszoną), nowej wersji nie pobiera, nawet po zmianie adresu `0xC7 82`.
  Launcher pobiera paczkę, gdy aplikacji nie ma, albo sam przy okazji
  (zasypianie, start), co kilkanaście minut.
- `tizen.systeminfo.getCapability("http://tizen.org/feature/screen.width")`
  = 1920, `screen.height` = 1440.
- Bez przywilejów: `avinfo` (jasność itp.), `widgetdata`, `drminfo`, `was`.

## Aplikacja Frame na ramce (2026-10-28)

Na podstawie E16. Ramka w trybie Custom uruchamia naszą aplikację, która sama
pyta serwer o obraz i sama ustawia budzik. Mateusz zdecydował 2026-10-28, że
Frame korzysta z trybu Custom.

**Pętla aplikacji** (`server/src/frame_server/web/panel_app/app.js`): przy
starcie i po każdym wznowieniu (przerwa w takcie 15 s dłuższa niż 45 s)
`GET /panel/next`, do 4 prób co 5 s. Odpowiedź:

- `sleep`: narysuj `image` (jeśli inny niż na ekranie), odczekaj 45 s na
  odświeżenie e-papieru, ustaw `setNetworkStandby(standby)` (tylko gdy inny),
  `setScheduleWakeupTime` na `wake_ms` (przeliczone na czas lokalny ramki
  jej własnym zegarem JS, więc strefa ramki, np. „Africa/Casablanca” z
  `getNTP`, nie przesuwa pobudki w czasie letnim; ten sam moment
  nie jest ustawiany drugi raz, bo budzików nie da się odwołać), zgłoś
  `sleep`, `goToSleep()`;
- `stay` (ładowarka albo „Obudź ramkę”): narysuj i zapytaj znowu za
  `wait_s` (20 s);
- `wait` (zmiana właśnie się przygotowuje, np. ramka obudziła się kilka sekund
  przed godziną zmiany): zapytaj znowu za 15 s, najwyżej 20 razy.

Bez serwera aplikacja śpi i próbuje znowu za 15, 30, 60… minut (najwyżej
6 h), a przy pierwszym starcie pisze na ekranie, z jakim serwerem nie może się
połączyć. Logikę ładuje z serwera (`/panel/app/app.js`) przy każdym starcie,
z kopią w paczce na wypadek braku sieci, więc zmiany w logice nie wymagają
nowego podpisu. Gdy serwer ma inną wersję logiki (`code`), aplikacja
przeładowuje się (najwyżej raz na 10 minut).

**Co odpowiada serwer** (`server/src/frame_server/panel_app.py`):

- pobudka: najbliższa zmiana (z uwzględnieniem przypięcia), w trybie
  Oszczędnym także „Sprawdzenia”; w trybie Online na baterii także
  początek ciszy nocnej, żeby wyłączyć Wi-Fi na noc. Najwyżej tydzień naprzód;
- network standby: `OFF` w trybie Oszczędnym i w ciszy nocnej, `ON` w dzień
  w trybie Online (WoL dostarcza wtedy zdjęcia z telefonu od razu);
- zmiana trybu pracy w aplikacji, gdy ramka śpi, obowiązuje od jej
  następnego pytania (budzik albo guzik): z Oszczędnego głębokiego snu nic
  jej wcześniej nie obudzi. Serwer zapamiętuje tryb, w którym zasnęła, i do
  pobudki podaje w statusie `mode_pending` (aplikacja iOS pokazuje to
  w Harmonogramie, w „Ramce” i w „Teraz”);
- ładowarka (`webapis.deviced.getBatteryPowerSource()` inny niż
  `NO_CHARGER`; bez niego bateria z MDC `0x1B 73`, czytana przed odpowiedzią,
  gdy ostatni odczyt ma ponad 10 minut): `stay`;
- pobudka bliżej niż za 5 minut: `wait` aż do niej (budzik ustawiony, zanim
  ramka naprawdę zaśnie, przepada, E16);
- obraz zaległy (`pending_push`) idzie przy pobudce i zostaje do następnej
  zmiany, jak dotąd.

**Wi-Fi ramki** (2026-10-28, prośba Mateusza): przy każdym starcie i pobudce
(na ładowarce co 5 minut) aplikacja zgłasza `/panel/report` `wifi`: z
`webapis.network` poziom sygnału 0–5, SSID, adres IP i częstotliwość (MHz;
wymaga uprawnienia `http://developer.samsung.com/privilege/network.public`,
paczka 1.2.0+), a w starszej paczce z `tizen.systeminfo` `WIFI_NETWORK`
(sygnał 0–1, SSID, adres; po pobudce bywa bez odpowiedzi, więc czeka 10 s).
Serwer trzyma ostatni odczyt w stanie ramki (`DeviceStatus.wifi`), a aplikacja
iOS pokazuje kreski sygnału i sieć w kafelku „Sieć” oraz w Konfiguracji nad
adresem ekranu. **Obca sieć:** serwer zapamiętuje SSID, z którym ramka ma
adres z konfiguracji (adres MDC); inny adres albo inny SSID to
`wrong_network` z ostrzeżeniem w logu i w aplikacji (po odcięciu zasilania
ramka raz weszła do sąsiedniego „Sasiad IoT”, 198.51.100.20, i serwer jej nie
widział). W trybie Mobile (bez aplikacji) nikt tego nie czyta, więc po
powrocie do Mobile odczyt znika.

**Po pełnym śnie** (Wi-Fi wył.) ramka startuje na zimno i launcher nie zawsze
uruchamia aplikację (E16): gdy sprawdzi wersję na serwerze i znajdzie tę samą,
zatrzymuje się; gdy nie sprawdza albo znajdzie nowszą, aplikacja startuje
(Developer mode nie ma tu znaczenia). Dlatego `0xC7 81 01` z serwera jest
głównym sposobem, nie zapasowym (5 na 5 startów w 10 s). Gdy aplikacja nie
zapyta w 60 s od budzika, serwer
uruchamia ją przez MDC `0xC7 81 01`, potem co 2 minuty, aż do uznania pobudki
za nieudaną (15 minut). Network standby ustawia aplikacja przed każdym snem.

**Sprawdzenie bez nowego obrazu nie mruga ekranem (2026-10-29, pomysł
Mateusza).** Aplikacja po zimnym starcie zaczynała od zera (`shown` tylko
w pamięci), więc przy każdym sprawdzeniu w trybie Oszczędnym pobierała
i rysowała ten sam obraz: ok. 40 s mrugania i bateria za nic. Sam zimny start
ekranu nie odświeża: w pobudkach z E16, w których launcher nie uruchomił
aplikacji, obraz został bez mrugnięcia. Teraz:

- przed snem z wył. Wi-Fi aplikacja ustawia naraz budziki na wszystkie
  sprawdzenia aż do następnej zmiany (`wakes_ms` w odpowiedzi `/panel/next`,
  najwyżej 12, przy „co godzinę” resztę ustawi po ostatnim z nich; budziki
  się sumują, a te już ustawione aplikacja pamięta
  i nie ustawia drugi raz, ale tylko do najbliższego snu: pobudka kasuje
  budziki, więc po każdym śnie i przy starcie aplikacja zapomina o nich,
  2026-11-02) i skraca automatyczne uśpienie do 5 minut
  (`setAutoSleepTime("5MIN")`; poprzednią wartość przywraca przy starcie);
- przy budziku serwer uruchamia aplikację przez MDC tylko wtedy, gdy jest
  coś nowego (obraz inny niż ten, który aplikacja zgłosiła jako pokazany,
  zaległa wysyłka albo zmiana w toku), a przy ostatnim z ustawionych
  budzików zawsze, żeby aplikacja ustawiła kolejne. Przy pustym sprawdzeniu
  ramka nikogo nie widzi i sama zasypia z wył. Wi-Fi, a serwer nie uznaje
  takiej pobudki za nieudaną;
- aplikacja pamięta w `localStorage` obraz na ekranie (`frame.screen`:
  `file_id` i wersja paczki) i nie rysuje tego samego obrazu drugi raz, także
  gdy launcher uruchomi ją sam. Zgłasza go serwerowi przy każdym pytaniu
  (`shown`). Po restarcie dla nowej paczki rysuje od nowa (instalacja
  przerysowuje ekran).

Do sprawdzenia na ramce: czy budziki ustawione przed pełnym snem przetrwają
zimny start i budzą kolejno, czy ramka po pustej pobudce sama zasypia po
5 minutach z wył. Wi-Fi i czy start aplikacji z pustą stroną nie przerysowuje
ekranu.

**Obraz w aplikacji: 1:1, ten sam co w trybie Mobile.** Paczka ma w
`config.xml` `base_screen_resolution` = `always`, więc strona ma 2560×1440
(wieczór 2026-10-28). `/panel/next` podaje ten sam obraz `/panel/images/…`,
który ramka pobiera w trybie Mobile (passthrough z kalibracją, więc ramka
dituje go sama, albo nasz dither, zależnie od ustawień), a aplikacja pokazuje
go w `<img>` 2560×1440 z `image-rendering: pixelated`. Starsza paczka (strona
1920×1080) dostaje ten sam obraz pomniejszony do strony, dopóki z Maca nie
przyjdzie nowa (`pack.sh`; launcher pobiera ją po zimnym starcie). Wcześniej
(add-on 0.24.1) serwer podawał osobną kopię 1920×1080 w pełnym kolorze; 1 px
był miękki. E-papier nie odświeża się sam po wczytaniu obrazka, a
`screenRefreshNow()` rzuca błąd: do 0.27.0 aplikacja po `onload` zmieniała
`opacity` na 0,99 i po 300 ms z powrotem na 1. Od 2026-10-29 aplikacja
wstawia na stronę gotowy, zdekodowany `<img>` w miejsce starego, jedną
zmianą strony i bez szturchania stylu. W 0.27.0 obraz po wysyłce mrugał
drugi raz po kilkudziesięciu sekundach; podejrzenie: druga zmiana strony
(powrót `opacity` na 1) w trakcie przygotowania odświeżenia dawała drugie
odświeżenie tego samego obrazu. *(Do sprawdzenia na ramce: jedno mrugnięcie
i obraz na pewno się pojawia.)*

**Pobieranie i pasek postępu (pomiary wieczorem 2026-10-28).** Wi-Fi ramki
jest słabe (sygnał 2/5, 2,4 GHz, 60–215 KB/s), a `<img>` pobierany w trakcie
odświeżania szedł 4–10× wolniej. Dlatego pełnokolorowy obraz (passthrough)
idzie do aplikacji jako JPEG q95 (`/panel/app-images/<id>.jpg`, ok. 1 MB
zamiast 3–4 MB PNG, różnicy nie widać); obraz z naszym ditheringiem (najwyżej
16 kolorów) zostaje bezstratnym PNG. Aplikacja pobiera cały plik przez XHR,
co 2 s zgłasza postęp (`/panel/report`, `progress`), a dopiero potem podmienia
obraz na stronie i zgłasza `shown`. Pasek w aplikacji iOS liczy z tego czas
pobierania, a odświeżanie (ok. 10 s przygotowania + ok. 30 s zmiany ekranu)
zaczyna od `shown`. Zmiana stylu o jeden piksel niezawodnie wymusza
odświeżenie; ukrycie i pokazanie na 1,5 s raz złapało pusty (biały) ekran.
Launcher po cichu instaluje każdą paczkę wskazaną w `sssp_config.xml` (sprawdza
wersję przy usypianiu, potem przeinstalowuje i przerysowuje ekran), więc
serwer musi zawsze podawać tę zainstalowaną; inną wersję zgłasza w logu.

**Kolejność przed snem.** `goToSleep()` nie czeka na trwające odświeżanie:
sen w jego trakcie zostawił pół narysowany szary ekran i zgubił budzik (E16).
Aplikacja pokazuje obraz, czeka 60 s od ostatniej zmiany ekranu (obraz albo
komunikat), dopiero wtedy ustawia network standby i budzik i zasypia. Od
0.37.2 czeka też co najmniej 150 s od załadowania strony (`START_SETTLE_MS`):
po starcie przez launcher (zimny start po głębokim śnie i `0xC7 81 01`)
ramka najpierw rysuje ekran instalatora Samsunga, a stronę dopiero po nim.
2026-10-30 obraz pokazany 6 s po starcie aplikacji zaczął się odświeżać
około 70 s później, a sen 60 s po nim urwał odświeżanie (fioletowy, nie do
końca narysowany obraz). Gdy
przez długie pobieranie do pobudki zostały mniej niż 2 minuty, pyta serwer
od nowa zamiast zasypiać.

**Instalacja i aktualizacje aplikacji.** Od 0.27.0 serwer sam buduje
i podpisuje paczkę (`server/src/frame_server/panel_package.py`, ten sam podpis
W3C co `scripts/wakeprobe/sign_wgt.py`, wynik bajt w bajt identyczny)
certyfikatami Samsunga wgranymi raz do katalogu danych (`panel-app/certs/`,
pliki z prawami 600; nigdy w repozytorium ani w logu). Nowa wersja (2.0.0,
2.0.1, …) powstaje przy starcie serwera albo przy pytaniu aplikacji, gdy
zmieni się `config.xml`, `index.html` albo adres serwera (trafia do
`config.js`). Logika (`app.js`) przychodzi z serwera przy każdym starcie, więc
zwykłe zmiany nie wymagają nowej paczki. Gdy aplikacja zapyta z inną wersją,
serwer odpowiada `reboot`: aplikacja woła
`webapis.systemcontrol.rebootDevice()`, launcher po restarcie instaluje nową
wersję, ale jej nie uruchamia, więc serwer po 60 s ciszy wysyła `0xC7 81 01`
(sprawdzone 2026-10-28 21:00). Restart najwyżej raz na wersję, żeby paczka,
która się nie instaluje, nie restartowała ramki w kółko. Certyfikaty są ważne
do 2027-10-27; 60 dni wcześniej aplikacja iOS pokazuje ostrzeżenie w zakładce
Ramka i w Konfiguracji → Aplikacja ramki.

**Tylko aplikacja, bez trybu Mobile (od 0.27.0, decyzja Mateusza
2026-10-28).** Serwer nie wysyła już obrazów przez `0xC7 53 80`
(`content.json`) i nie usypia ramki przez MDC (budzik `0x25`, cisza nocna,
lekki sen po obrazie): robi to aplikacja. Gdy ramka nie uruchamia aplikacji
(pierwsze uruchomienie, albo pobrała `content.json`, czyli wróciła do Mobile),
serwer co 5 minut, gdy ramka odpowiada, wysyła `0xC7 82 <adres>/panel/app`
i `0xC7 81 01`; tak samo przed wysłaniem obrazu i przy „Obudź ramkę”
(wtedy z Wake-on-LAN). Gdy obudzona aplikacja milczy dłużej niż 3 minuty
(zawiesiła się), serwer trzy razy co 2 minuty uruchamia ją od nowa
`0xC7 81 01`, potem uznaje, że ramka śpi (odłączona od ładowarki usypia od
razu, E8). `/panel/content.json` zostaje, żeby ramka, która wróciła do
Mobile, pokazała bieżący obraz, zanim serwer znów uruchomi aplikację.
W Konfiguracji → Aplikacja ramki zamiast przełącznika jest stan aplikacji,
wersje, ważność certyfikatów i „Uruchom aplikację ponownie”
(`POST /api/device/app/install`).

**Wysyłka z aplikacji iOS** w trybie aplikacji: bez `0xC7`. Aplikacja
obudzona (ładowarka) pobiera obraz przy najbliższym pytaniu; uśpiona z Wi-Fi
dostaje serię WoL (do 3 min) i pyta po wznowieniu; w głębokim śnie albo gdy
WoL zawiedzie obraz czeka do pobudki, a „Teraz” pokazuje jej godzinę. Gdy
budzik ramki dzwoni w ciągu 3 minut (zmiana z harmonogramu), serwer nie
budzi jej przez WoL, tylko czeka.

**„Głęboki sen” i „Wyłącz ramkę” (2026-10-29, prośba Mateusza).** W menu
„Zasilanie” w zakładce Ramka: głęboki sen na 6 h, 12 h, 1, 2 albo 3 dni
(najwyżej 3 dni, `REST_MAX`) i wyłączenie ramki (z ostrzeżeniem).
`POST /api/device/sleep?hours=N` albo `?off=true`. Przy najbliższym pytaniu
aplikacja dostaje `sleep` z czuwaniem sieci `OFF`: przy głębokim śnie jeden
budzik na jego koniec, przy wyłączeniu żadnego. Zmiany z harmonogramu w tym
czasie czekają, także na ładowarce. Ramka uśpiona w sieci (Online) dostaje
serię WoL, żeby zasnęła od razu; śpiąca bez Wi-Fi bierze to przy najbliższej
pobudce (serwer uruchamia wtedy aplikację, także przy sprawdzeniu bez nowego
obrazu). Prawdziwego wyłączenia (ramka gaśnie do białego ekranu) nie znamy
ani przez MDC (`0x11 00` to tylko uśpienie), ani w `webapis`, więc
„Wyłącz ramkę” to sen bez Wi-Fi i bez budzika: obraz zostaje, budzi tylko
przycisk.

Budzików nie da się odwołać, więc te ustawione przed snem nadal dzwonią
(`stray` w stanie aplikacji). Pytanie ±2/12 minut wokół takiego budzika albo
do 5 minut po uśpieniu (launcher potrafi uruchomić aplikację przy
zasypianiu) kładzie ramkę z powrotem spać; każde inne to przycisk i kończy
sen. Po przycisku launcher zwykle nie uruchamia aplikacji (zimny start),
dlatego w czasie każdego snu bez Wi-Fi (głęboki sen, wyłączenie, Oszczędny,
cisza nocna, ramka odpięta od zasilacza) serwer co minutę próbuje MDC, poza
oknem −2/+12 minut wokół budzików (sprawdzenie bez nowego obrazu zostaje bez
aplikacji) i pierwszymi 5 minutami po uśpieniu: ramka bez Wi-Fi nie
odpowiada, obudzona przyciskiem odpowiada i serwer uruchamia aplikację
(`0xC7 81 01`). Na każdy sen bez Wi-Fi aplikacja skraca „Sleep After” do
5 minut, żeby ramka obudzona budzikiem, dla którego serwer jej nie uruchamia,
szybko zasnęła z powrotem. *(Do sprawdzenia na ramce: przycisk w czasie
głębokiego snu i po wyłączeniu.)*

**Milcząca aplikacja to nie przytomna ramka (2026-10-29, zgłoszenie
Mateusza).** Ramka w czuwaniu (IoT_Synology), „Obudź ramkę” od razu mówiło
„Ramka się obudziła”, a nic się nie działo, a wysłany obraz czekał „na
pobudkę” (kafelek Obraz). Serwer uznawał aplikację za obudzoną tylko dlatego,
że nie kazał jej spać (`asleep` w stanie), i wtedy nie wysyłał ani jednego
pakietu WoL, ani przy „Obudź ramkę”, ani przy wysyłce obrazu. Tak bywa, gdy
ramka zasypia sama: aplikacja na ładowarce dostaje `stay` i pyta co 10 s, a po
odłączeniu zasilacza ramka zasypia od razu (E8), bez `goToSleep` aplikacji;
ostatni odczyt baterii zostawał przy tym „100 %, ładuje się”. Od 0.32:

- Obudzona jest tylko aplikacja, która odezwała się w ciągu 90 s
  (`HEARD_EVERY`, pytanie albo raport, np. postęp długiego pobierania).
  Milczącą „Obudź ramkę” i wysyłka budzą WoL jak śpiącą.
- Podczas serii WoL serwer co 15 s sprawdza, czy ramka odpowiada przez MDC.
  Gdy odpowiada, a aplikacja przez 30 s nie pyta (zawieszona albo
  nieuruchomiona po starcie), serwer uruchamia ją `0xC7 81 01` (`started`
  w odpowiedzi).
- Milcząca aplikacja, do której serwer nie może się dostać przez MDC (pierwsze
  „kopnięcie” po 3 minutach ciszy), to ramka śpiąca sama z siebie: stan
  `asleep` bez budzika, a odczyt „zasilacz” zmienia się na „bateria” (na
  zasilaczu aplikacja nie śpi). Odczyt z MDC przy następnej pobudce to
  poprawia. Od 0.36.1 ramka odpięta od zasilacza śpi głęboko, a na baterii
  decyduje ARP (niżej).

**Po odpięciu zasilacza ramka śpi bez Wi-Fi (2026-10-29, zgłoszenie
Mateusza, 0.34.0).** Po odpięciu kabla kafelki pokazywały „Czuwanie ·
wysyłka ją budzi” i „śpi w sieci”, a „Sprawdź stan” mówiło „Ramki nie ma w
sieci Wi-Fi”; WoL jej nie budził, budził dopiero przycisk. To nie nasza
aplikacja: przy odpięciu ramka zasypia sama i od razu, bez `goToSleep`, a
czuwanie sieci (`setNetworkStandby("ON")` przy każdej pobudce aplikacji)
nie ma tu znaczenia. Tak samo wyglądało E8 („od razu zniknął z sieci”), a
teraz NAS z tej samej podsieci nie dostawał odpowiedzi ARP. Sen zlecony
przez aplikację (`goToSleep`) z czuwaniem sieci trzyma Wi-Fi i WoL go budzi
(2026-10-26). Sprzeczność brała się z tego, że serwer uznawał taką ramkę za
śpiącą „w sieci” (`standby`), a brak odpowiedzi ARP pokazywał tylko jako
`on_network: false`. Tej samej nocy Mateusz zauważył w UniFi, że ramka po
odpięciu na chwilę znika z sieci, a po kilkunastu sekundach wraca, ale z
„Ch. 0 (2.4 GHz)” (ten sam MAC i adres), i dalej WoL jej nie budzi. Czyli
po odpięciu bywa skojarzona z siecią (może drugi, oszczędny moduł Wi-Fi
EM32DX-A, może martwy wpis w UniFi), ale magic packet jej nie budzi, więc
widoczność w sieci ani odpowiedź ARP nie znaczą „da się obudzić”. Od 0.36
(„Ch. 0” od 0.36.1):

- Ramka, która zasnęła sama, będąc na zasilaczu (aplikacja na zasilaczu nie
  śpi, więc to odpięcie), śpi głęboko bez względu na ARP: `wifi_lost` w
  stanie aplikacji i statusie, `power_state` `deep_sleep`. Zasnęła sama na
  baterii: „w sieci” tylko wtedy, gdy nie ma dowodu, że jej w sieci nie ma
  (brak odpowiedzi ARP).
- Ramki znanej jako głęboko śpiąca odpowiedź ARP nie przestawia na
  „Czuwanie”.
- Każde sprawdzenie, które nie dostanie odpowiedzi ARP od ramki uśpionej
  „w sieci” albo milczącej, przestawia ją tak samo (`lost_wifi`), więc
  kafelki, „Sprawdź stan” i „Obudź ramkę” mówią jedno: „Śpi głęboko,
  obudzi ją przycisk”. WoL wtedy nie idzie, wysłany obraz czeka („Czeka na
  przycisk ramki”, bez „Obudź ramkę”).
- Po przycisku serwer znajduje ramkę przez MDC w ciągu minuty (jak wyżej)
  i uruchamia aplikację. Ta przy pierwszym pytaniu dostaje czekający obraz,
  a serwer od razu prowadzi pasek postępu (pobieranie, potem odświeżanie).
  Aplikacja iOS, dopóki obraz czeka, co 8 s odświeża „Teraz” i stan ramki,
  więc „Czeka na ramkę” znika sam, a pasek pokazuje wysyłkę.
- **Obudzona ramka bez działającej aplikacji (2026-10-29, 0.34.0).** Po
  przycisku ramka była w sieci (UniFi ją widział, MDC odpowiadało), ale
  launcher nie uruchomił aplikacji. Wysyłka obrazu wysyłała wtedy tylko WoL
  i czekała na pobranie, więc „Budzę ramkę” trwało bez końca. Teraz wysyłka
  idzie jak „Obudź ramkę”: WoL plus co 15 s sprawdzenie MDC, a gdy ramka
  odpowiada, a aplikacja przez 30 s nie pyta, serwer ją uruchamia
  (`0xC7 81 01`). Tak samo każde sprawdzenie stanu, które zastanie ramkę
  przytomną, a aplikację uśpioną albo milczącą, ją uruchamia (nie w trakcie
  jej pytania, nie przez 5 minut po uśpieniu, nie wokół budzików). Ramka
  śpiąca w sieci z czekającym obrazem jest też szukana co minutę.
- **Zapasowe budziki na zasilaczu (pomysł Mateusza, tylko w trybie Online).**
  Na zasilaczu aplikacja przy każdym pytaniu dostaje w `stay` dwa najbliższe
  pełne półgodzinne budziki co najmniej 5 minut naprzód (`wake_ms`,
  `wakes_ms`) i ustawia każdy raz. Po odpięciu ramka sama wstaje przy
  najbliższym (najpóźniej po ~35 minutach), serwer po minucie uruchamia
  aplikację przez MDC (dla ramki z `wifi_lost` każdy budzik się liczy), a ta
  zasypia już zwyczajnie, w sieci, więc WoL znów działa. Serwer pamięta te
  budziki (`spare`), więc kafelki i „Teraz” podają godzinę pobudki. Budzików
  nie da się odwołać: pozostałe zadzwonią jeszcze raz w lekkim śnie (jedna
  krótka pobudka więcej). W trybie Oszczędnym zapasowych budzików nie ma, bo
  sen bez Wi-Fi jest tam celem. *(Do sprawdzenia na ramce: czy budzik
  dzwoniący na zasilaczu niczego nie psuje i czy budzi ramkę po odpięciu.)*

**Aplikacja, która przestała działać na przytomnej ramce (2026-10-30, logi
Mateusza z 0.36.1).** Ramka na baterii, w sieci, odpowiadała przez MDC
(„Połączona, przed chwilą”), a od 00:24:37 do końca logu (00:38:52) aplikacja
nie odezwała się ani razu: żadnego `/panel/next`, raportu ani pobrania
`app.js`, choć serwer kilkanaście razy wysłał `0xC7 82`/`81 01` i ramka każde
potwierdziła, a „Uruchom aplikację ponownie” dawało tylko ponowne
narysowanie strony (launcher wyciąga stronę na wierzch, ale jej JS stoi).
Przebieg:

- 00:24 „Uruchom aplikację ponownie”: WoL, ramka wstaje, launcher pobiera
  `sssp_config.xml`, aplikacja (wznowiona, `reason=resume`) pyta o 00:24:34
  i dostaje `sleep` do 21:50.
- 30 ms później serwer wysyła drugi start przez MDC: decyzję „milczy od
  00:17” podjął 5 s wcześniej (instalacja zmieniła stan na „nie śpi”, a
  ostatnie pytanie było stare), a sesja MDC otwierała się tyle, ile ramka
  się budziła. Po 2 s aplikacja woła `goToSleep()`, w środku restartu przez
  launcher.
- Od tej chwili po każdej pobudce (WoL, przycisk) ramka odpowiada przez MDC,
  a aplikacja nie działa i żadne `81 01` jej nie uruchamia.

Wniosek (hipoteza, do potwierdzenia testem E17): aplikacja stoi, bo jest
w tle. Nasza paczka miała `background-support="disable"`, a testowa
WakeProbe z E16 (którą WoL wznawiał w 2 s) `enable` (trop Mateusza: porównać
z VXT Playerem). Przy `disable` Tizen zatrzymuje JS strony w tle; po pobudce
aplikacja ruszała dopiero, gdy launcher wyciągnął ją na wierzch (o 00:24:27
po `81 01`). Start przez MDC w chwili zasypiania zostawił ją w tle na stałe,
a launcher, uważając ją za uruchomioną, tylko rysował stronę od nowa.
Od 0.36.2:

- Paczka ma `background-support="enable"` (nowa wersja: aplikacja przy
  najbliższym pytaniu restartuje ramkę i launcher ją instaluje, jak przy
  każdej aktualizacji).

- Start przez MDC nie idzie, gdy aplikacja zapytała w czasie otwierania
  sesji, przez 3 minuty po odpowiedzi `sleep` ani przez 150 s po jej raporcie
  `sleep` (`GOING_DOWN`, `DOWN_AFTER_REPORT`). Po instalacji („Uruchom
  aplikację ponownie”) aplikacja nie jest brana za milczącą, zanim zdąży
  zapytać.
- Po dwóch potwierdzonych startach bez żadnego pytania (`FROZEN_STARTS`)
  serwer buduje paczkę z następną wersją i wskazuje ją launcherowi, który
  instaluje ją i uruchamia od nowa (najwyżej co 30 minut). W logu:
  `installing it again as 2.0.x`, potem pobranie `Frame.wgt`.
- Każdy start przez MDC zapisuje w logu odczytane źródło (`source was 01`)
  i liczbę startów bez odpowiedzi, a aplikacja raportuje zmiany widoczności
  strony (`visibility`), przerwę po pobudce (`gap` w `/panel/next`) i
  pytanie, które nigdy się nie skończyło (wtedy pyta od nowa). Raz na
  wersję kodu raportuje też (`probe`), jak launcher widzi ją i VXT Playera
  (informacje, metadane, certyfikaty, działające aplikacje).

Ranek 2026-10-30 (0.37.0) pokazał, że to nie wystarcza: ramka stała w tym
stanie ponad 6 godzin. Ponowna instalacja nic nie dała, bo launcher też
milczał (ani `sssp_config.xml`, ani `Frame.wgt`), więc nowa paczka
z `enable` nigdy nie dotarła na ramkę (Konfiguracja: 2.0.3 na serwerze, 2.0.0
na ramce). Restartu przez MDC nie ma: `0x11 02` ramka odrzuca (NAK, test
z Maca 07:03 UTC). Do tego starty co kilka minut trzymały ją przytomną całą
noc i zjadły baterię (97 % do 58 %). Krótkie naciśnięcie przycisku niczego
nie zmieniało. Od 0.37.1:

- Na baterii, po `FROZEN_STARTS` startach bez odpowiedzi, kolejne starty idą
  coraz rzadziej: odstęp podwaja się od 5 minut do najwyżej godziny
  (`BACKOFF_MAX`), żeby ramka mogła zasnąć.
- Gdy 10 minut po ponownej instalacji (`DOWN_AFTER_REINSTALL`) aplikacja
  dalej milczy, serwer usypia ramkę głęboko przez MDC (`0xB5 00`, `0x11 00`).
  Taki sen kończy się świeżym startem przy najbliższym budziku albo po
  przycisku, a wtedy serwer uruchamia aplikację jak po każdej pobudce
  przyciskiem. W logu: `the frame's app stays stuck after a reinstall`.
- Ręcznie: przytrzymanie przycisku około 6 s wyłącza ramkę (biały ekran,
  czyszczenie e-papieru), a przytrzymanie około 3 s włącza ją z powrotem
  (miga zielona dioda z tyłu; krótkie naciśnięcie nie wystarczyło). Po takim
  starcie launcher od razu pobrał i zainstalował nową paczkę (2026-10-30
  08:17–08:19).
- Przełączenie źródła przez MDC (`0xC7 81 02`, potem `81 01`) nie
  restartuje ani launchera, ani aplikacji (test na zdrowej ramce 2026-10-30
  07:37 UTC: aplikacja pytała dalej bez przerwy), więc zdalnego restartu
  nadal nie ma.

**„Uruchom ponownie” (2026-10-29).** W menu „Zasilanie”: `POST
/api/device/restart`. Aplikacja przy najbliższym pytaniu dostaje `reboot`
i woła `rebootDevice()`, jak przy nowej paczce, ale bez zapamiętywania
wersji (`reboot_for`). Śpiącą w sieci serwer budzi WoL, zawieszoną uruchamia
przez MDC jak wyżej. Po zimnym starcie launcher aplikacji nie uruchamia, więc
serwer robi to sam po minucie (`0xC7 81 01`). Aplikacja rysuje obraz od nowa,
w sumie ok. 2–3 minut. W głębokim śnie nic do ramki nie dociera (jak
przy „Obudź ramkę”). „Uruchom aplikację ponownie” w Konfiguracji → Aplikacja
ramki zostaje: to restart samej aplikacji przez MDC, bez restartu ramki.

**Dzienny przegląd ekranu Samsunga (2026-10-31, zgłoszenie Mateusza).**
Ramka w głębokim śnie z budzikiem na 07:00 obudziła się także o 03:00 i po
5 minutach zasnęła sama (`AUTO_SLEEP`, aplikacja nie startowała). O 03:00
ramka ma ustawiony własny przegląd ekranu (`getScreenRefreshTime()` =
`{hour: "3", minute: "0"}`, E16), który budzi ją niezależnie od budzików,
także ze snu bez Wi-Fi. To ok. 5 minut przytomności co noc (ok. 0,35 %).
Aplikacja przed każdym snem z budzikiem przestawia przegląd
(`setScreenRefreshTime`) na godzinę i minutę tej pobudki, więc przegląd
wypada przy pobudce, która i tak następuje (zmianę widać w raporcie `sleep`
jako `refresh`, `null` gdy godzina już się zgadzała). *(Do sprawdzenia na
ramce: czy noc mija bez pobudki o 03:00 i czy przegląd przy porannej
pobudce nie daje dwóch mrugnięć ani nie gubi budzika.)*

**Zużycie baterii** (`battery.py`) serwer podaje od pierwszej minuty na
baterii i uczy się go z czasem. Śledzi, co ramka robi (czuwanie w sieci, sen
bez Wi-Fi, czas obudzona, pobudki, w tym budziki kontroli bez aplikacji,
oraz narysowane obrazy, `battery_activity`), a przy każdym odczycie poziomu
na baterii zapisuje poziom obok sum tych czynności (`battery_runs`, co
najmniej co 30 minut, pierwszy i ostatni odczyt każdego poziomu, do 120 dni,
osobno każdy okres na baterii). Koszt każdej czynności liczy regresja
z założeniem startowym: czuwanie 1,5%/h i obudzona ok. 4%/h
(samsung-epaper-calendar), sen prawie nic, zmiana ok. 0,3% (200 dni
Samsunga). Przy kilku odczytach przeważają odczyty. Szacunek to dzień
według harmonogramu (`day_plan`: zmiany, kontrole trybu Oszczędnego,
początek ciszy nocnej, głęboki sen, wyłączenie) razy te koszty; zakres
(80%) zawęża się z każdym odczytem. `battery` w statusie podaje dni, zakres,
dzień ramki i koszty (także na zasilaczu, dla pełnej baterii), a
`battery_per_day`/`battery_days` zostają dla starszych aplikacji. W iOS
kafelek Bateria mówi „ok. 2–14 dni”, dopóki koszty są założeniem, a
stuknięty pokazuje rozbicie (2026-10-30, prośba Mateusza: „szacunki podawaj
na podstawie tego, co już wiesz”).

**Certyfikaty na serwer (raz, i ponownie po odnowieniu).** Leżą tylko na
Macu (`~/SamsungCertificate/frame`), a do repozytorium trafić nie mogą, więc
raz trzeba je przenieść na NAS. Trzy sposoby, wszystkie równie dobre:

- **Z telefonu (od 1.87.0):** Konfiguracja → Aplikacja ramki → „Wgraj nowe
  certyfikaty”, wybrać `author.p12` i `distributor.p12` w Plikach (z Maca
  przez AirDrop) i wpisać hasło. Serwer sprawdza hasło, daty i to, czy klucz
  autora jest ten sam co dotąd: inny odrzuca, bo ramka wzięłaby aplikację za
  inną (w arkuszu można go wgrać mimo to).

- **Bez terminala (File Station albo Finder):** w folderze projektu `frame`
  na Synology wejść do `data`, utworzyć `panel-app/certs` i skopiować tam
  `author.p12` i `distributor.p12`, a hasło zapisać w pliku `password.txt`
  (albo skopiować ukryty `.password`; w Finderze pokazuje go Cmd+Shift+.).
  Serwer sam je zauważy przy najbliższym pytaniu aplikacji ramki albo przy
  próbie uruchomienia jej (co 5 minut), zbuduje i podpisze paczkę.
- **Jedną komendą na Macu:** `scripts/panel-app/upload-certs.sh <token API>
  --server http://<adres NAS>:8099` (albo zmienna `FRAME_SERVER`; adresu nie
  ma w repozytorium). Bierze pliki z `~/SamsungCertificate/frame` (`--dir`
  zmienia) i wysyła `PUT /api/device/app/certificates`. Serwer najpierw sprawdza hasło, potem
  zapisuje i od razu buduje paczkę; skrypt wypisuje ważność certyfikatów.

Potem Mac nie jest potrzebny. Adres w paczce (`config.js`), w
`sssp_config.xml` i ten wysyłany ramce w `0xC7 82` biorą się z
`FRAME_PUBLIC_HOST` i portu serwera (`http://<FRAME_PUBLIC_HOST>:8099/panel/app`,
ustawione w `frame.env` na NAS, poza repozytorium).
Ramka, która wciąż wskazuje na serwer testowy na Macu, wraca na NAS sama:
serwer co 5 minut (gdy ramka odpowiada) ustawia jej `0xC7 82` na swój adres
i `0xC7 81 01`, dopóki aplikacja z NAS nie zapyta; to samo robi każde
„kopnięcie” po budziku i przy zawieszonej aplikacji.

**Do sprawdzenia na ramce:** sposób na obraz 1:1 (wyżej), czy logika ładuje się z serwera
(`code` w raportach inny niż `local`), czy budzik budzi przy network standby
`OFF`, czy WoL wznawia aplikację w trybie Custom, jak aplikacja zachowuje się
na ładowarce (czy „Sleep After” jej nie usypia).

### Sonda odczytów (2026-11-04)

Prośba Mateusza z 2026-11-03: co jeszcze da się odczytać z ramki
(zestawienie: https://claude.ai/artifact/DZdSuXC7nMToUyvt7UKJHo). MDC jest
prawie wyczerpane (temperatura `0x84`, czas pracy panelu `0x08`, stan
`0x00`, błędy `0x0D`: NAK), więc reszta idzie przez aplikację. Wszystko
poniżej to zmiana `app.js` na serwerze, bez nowego podpisu paczki.

- **Sonda** (`probe()`): raz na wersję logiki, tylko na zasilaczu (odpowiedź
  `stay`), same odczyty, każdy w `try`, asynchroniczne z limitem czasu.
  Każda część to osobne zgłoszenie `probe` w logu serwera (`part`): `time`
  (`Date`, `webapis.timer`), `epaper` (ustawienia), `system`
  (`systemcontrol`, `productinfo`), `network` (brama, maska, DNS,
  zabezpieczenie Wi-Fi, MAC), `methods` (nazwy funkcji każdego modułu
  `webapis`, także nieopisanych jak `deviced`), `systeminfo` (`STORAGE`,
  `MEMORY`, `CPU`, `DEVICE_ORIENTATION`, `DISPLAY`, `BUILD`, `LOCALE`,
  pamięć, czujniki z `tizen.sensorservice`), `apps` (uruchomione aplikacje,
  VXT). Odczyt: `GET /api/debug/log?grep=probe` z tokenem właściciela.
- **Przycisk**: `keydown` i `tizenhwkey` zgłaszane jako `key` (najwyżej 20
  na start strony), żeby sprawdzić, czy naciśnięcie w ogóle dociera do
  strony.
- **Bateria na żywo**: `webapis.deviced.addBatteryCapacityListener` i
  `addChargingStatusListener` zgłaszane jako `battery` (najwyżej 60 na
  start). Na razie tylko do logu: serwer nie zmienia na ich podstawie
  `power_source`, bo „zasilacz” w ostatnim odczycie mówi mu, że ramka
  zasnęła przez odpięcie (`_fell_asleep`).
- **Zegar ramki**: każde `/panel/next` ma `now` (ms zegara ramki); serwer
  trzyma różnicę w `clock_offset_s` w stanie ramki i raz pisze w logu, gdy
  przekracza 60 s. Budziki są w czasie ramki, a ramka nie ma NTP.
- **MAC**: zgłoszenie `wifi` ma `mac` (`webapis.network.getMac()`); gdy w
  Konfiguracji nie ma MAC, serwer używa go do WoL (zapamiętany w
  `panel_mac_learnt`), inny niż wpisany tylko zapisuje w logu.
- **Firmware**: inny niż poprzednio odczytany przez MDC `0x0E` → ostrzeżenie
  w logu i powiadomienie „Nowy firmware ramki” (tylko właściciel).
- **Zrzut ekranu tylko na żądanie**: `POST /api/debug/panel-capture`
  (właściciel) ustawia znacznik; przy następnym `stay` odpowiedź ma
  `capture: true`, aplikacja wywołuje
  `systemcontrol.captureScreen("wgt-private-tmp")`, czyta
  `ScreenCapture.jpg` (`tizen.filesystem.openFile`, potem starszy
  `resolve`) i wysyła na `POST /panel/capture`; obraz pod
  `GET /api/debug/panel-capture.jpg`. Tylko na zasilaczu i nigdy sam, bo w
  E16 `captureScreen` bez ścieżki nie odpowiedział przez 30 s i może
  zatrzymać stronę (wtedy pomaga „Uruchom aplikację ponownie”, `0xC7 81 01`).

**Wynik pierwszej sondy (E18, 2026-11-04):** zob. EXPERIMENTS E18. Druga
wersja sondy (1.95.0): lista funkcji w kawałkach po 2500 znaków (log trzyma
4000 znaków linii), odczyty `remotepower` (`getPowerState`, wirtualny
standby), test budzika na obu zegarach (2 h naprzód według zegara strony i
według `timer.getCurrentTime()`, odczyt i od razu odwołanie; część `alarm`)
oraz zrzut ekranu czytany przez `XMLHttpRequest` z `file://<ścieżka>`, którą
zwraca `captureScreen`.

**Budziki według zegara ramki (1.95.1, po E18):** `arm()` czyta przed każdym
budzikiem `webapis.timer.getCurrentTime()` i, gdy różni się od zegara strony
o ponad 2 minuty, ustawia budzik przesunięty o tę różnicę (w zgłoszeniach
`shift_s`); gdy taki budzik się nie uda, próbuje jak dotąd według prawdziwej
godziny. Ustawień ramki nie zmienia (`setCurrentTime` i `setNTP` wymagają
przywilejów `devicetimer` i `networkbearerselection`, czyli nowej paczki).
Po przeładowaniu strony z powodu nowej logiki aplikacja zapomina obraz na
ekranie (`frame.screen`) i rysuje go ponownie. To nie wystarczyło (2026-11-04, 1.95.1): po
aktualizacji serwer uruchomił aplikację przez MDC, ekran instalatora
zamalował obraz, a nowa strona z tym samym `code` i `build` pamiętała go w
`frame.screen` i ekran został biały. Od 1.95.3 pierwsza odpowiedź na
`reason=start` po starcie przez MDC (`_unanswered > 0`) ma `redraw`, a
aplikacja zapomina wtedy obraz i rysuje go jeszcze raz. Start po własnym
budziku (bez MDC) dalej nie rysuje go drugi raz. Serwer ostrzega o zegarze
ramki dopiero po dwóch kolejnych odczytach ponad 60 s (spóźnione zapytanie
niesie stary czas). **Guziki (E18):** „następny” dochodzi do strony jako `keydown`
`ArrowRight` (keyCode 39), Bluetooth i zasilanie nie. Od 1.95.1 (wybór
Mateusza 2026-11-04) „następny” = następne dzieło: aplikacja zgłasza `key`,
serwer (`PanelApp._button`, najwyżej raz na 15 s) wywołuje
`player.next("button")`, a aplikacja pyta o obraz po 3 s. Czy naciśnięcie
budzące uśpioną ramkę też dochodzi jako klawisz: nie sprawdzone.
**Budzik na baterii (E18, 2026-11-04 wieczorem, 1.95.3):** działa. Zasilacz
odpięty 16:12 UTC, ramka od razu w głębokim śnie bez Wi-Fi; obraz zmieniony
16:15 czekał na nią. Zapasowy budzik 17:30 CET (przesunięty o
`shift_s` −89 674 046 s) obudził ją: 16:31:04 UTC `sssp_config.xml` (start
systemu ok. 64 s), serwer uruchomił aplikację przez MDC, 16:31:16 `shown`
nowego obrazu, 16:33:44 sen z czuwaniem Wi-Fi do 07:00. Drugi zapasowy
budzik (18:00) obudził ją na 2 s (`reason=wake`, bez MDC i bez rysowania),
zasnęła znowu; zadzwonił ok. 34 s przed pełną godziną według zegara
serwera. W czuwaniu na baterii ramka jest w sieci (ARP), ale MDC 1515 nie
odpowiada. Zimny start z głębokiego snu nie cofnął przesunięcia zegara.

**Zegar ramki ustawiany przez aplikację (1.98.0):** `setClock()` w `app.js`
przed każdym budzikiem: gdy `webapis.timer.getCurrentTime()` różni się od
zegara strony o ponad 2 min, `setCurrentTime` z lokalnym czasem strony
(przywilej `devicetimer`, poziom Partner; paczka 2.0.6), najwyżej raz na
godzinę, zgłoszenie `clock` z `before_s` i `after_s`. Gdy zegar przyjął
czas, aplikacja zapomina zapamiętane budziki (ustawione według starego
zegara są lata wstecz i nie zadzwonią) i ustawia potrzebne od nowa. NTP
i strefy (Africa/Casablanca) nie rusza: `setNTP` chce adresu IP serwera
czasu i przywileju `networkbearerselection`, a budziki liczą się w
lokalnym czasie ramki, który i tak równa się czasowi strony.

**Pierwsze ustawienie zegara (2026-11-04 19:05 UTC):** `setCurrentTime`
zadziałało już w paczce 2.0.5, bez przywileju `devicetimer` (`before_s`
−89 673 997, `after_s` 0); kolejne budziki bez przesunięcia. Przy aktualizacji
do 1.99.0 odpowiedź `reboot` (instalacja 2.0.6) przyszła w zatorze zapytań po
restarcie serwera, a aplikacja w tym czasie uznała serwer za niedostępny
(`offline: timeout`) i zasnęła na zasilaczu bez budzika (`plugged()` nie
odczytał zasilacza w trakcie restartu). Od 1.100.1: po `rebootDevice()`
aplikacja przez 5 min nie pyta (więc nie zasypia), `plugged()` bez odczytu
bierze ostatni znany stan, a serwer ponawia `reboot` dla tej samej wersji po
10 min, najwyżej 3 razy (`reboot_at`, `reboot_tries`). Instalacja przeszła
po „Uruchom ramkę ponownie” (paczka 2.0.7 po samonaprawie serwera).

**Zegar ramki spieszy się w głębokim śnie (1.145.199, 2026-11-16):** po
dobie snu bez Wi-Fi `webapis.timer` był 654 s do przodu (zgłoszenie
`clock`), więc budzik na 21:00 dzwonił o 20:49, a zmiana przychodziła
dopiero przy drugiej pobudce o 21:00 (dwie zmiany, gdy czekał obraz z
aplikacji). Tempo ok. 0,76 % zgadza się z „20–40 s przed czasem” przy
kontrolach co godzinę. Serwer wysyła budziki snu bez Wi-Fi przesunięte o
to, ile zegar zyska do ich godziny, 30 s przed czasem
(`PanelApp._on_panel`, `CLOCK_GAIN`, `ALARM_LEAD`), i uczy się tempa z
raportów `clock` (`before_s` przez czas od poprzedniego ustawienia,
`AppState.clock_gain`). Własne godziny budzików zostają w `wakes`, wysłane
w `alarm_ms`. W trybie oszczędnym pobudka do 15 min przed zmianą robi ją
od razu (`CHANGE_EARLY_DEEP`), a obraz czekający na ramkę pokazany tak
blisko zmiany zajmuje jej miejsce (`Player.postpone`, `POSTPONE_PAST`).

**Przegląd ekranu dwa razy w dobowym śnie (1.145.226, 2026-11-17):**
przegląd Samsunga jedzie na budziku według godziny i minuty zegara ramki
(`refreshAt`). Gdy zegar zyskuje ok. 11 min na dobę, a przy zaśnięciu jest
ustawiony dobrze, ramka przechodzi tę godzinę i minutę dwa razy: ok. 10 min
po zaśnięciu i przy budziku (17.11: 21:10 tego samego wieczoru, budzik na
21:10:30 według zegara ramki, czyli 21:00). Nie da się tego ominąć
ustawieniem zegara ani budzika. Do 27.12 serwer tę pobudkę zostawiał bez
aplikacji; to był błąd (niżej).

**Pobudka bez aplikacji niszczy obraz (2026-12-28, 1.145.653):** zostawiona
sama ramka po 4–5 min zaczyna rysować ekran ładowania Samsunga i ok. 5,5 min po
pobudce zasypia w trakcie (20.12 o 16:00 i 18:00, 27.12 o 21:10; zdjęcia
Mateusza: wyblakły obraz z kropkami i paskiem). Szóstego listopada kamera tego
nie widziała, więc nie dzieje się to zawsze, ale nie wolno na to liczyć. Każda
pobudka, która nie jest sprawdzeniem z planu, od razu dostaje aplikację
(`PanelApp._attend`, do czterech prób co 45 s; pobudkę w chwili zasypiania
sprawdza `_look_again`): ten sam obraz rysuje się do końca i aplikacja usypia
ramkę. Puste sprawdzenia trybu oszczędnego dalej zostają bez aplikacji
(`CHECK_REDRAWS`), dlatego są wyłączone.

**Każdy wieczór kończy się po minutach, które przychodzą dwa razy
(1.145.653):** zegar cofnięty o 11 min przechodzi drugi raz przez godzinę
budzika i przeglądu. Drugą pobudkę widać w logach 17.11 i 27.12, a 18.11, przy
tej samej minucie przeglądu i dwóch budzikach 12 ms od siebie, nie; z 19.11–16.12
logów nie ma. Która z dwóch rzeczy budzi, nie wiadomo, więc aplikacja przeczekuje
obie (`_hold`, do minuty budzika + 90 s), z przeglądem odsuniętym o 12 h
(`park_ms`) i skreślonym budzikiem Tizena. Koszt: ok. 8 min czuwania, ok. 0,6 %
baterii na dobę.

**Budzik ustawia się od nowa tuż przed snem (2026-12-29, 1.145.654):** 28.12
aplikacja ustawiła budzik raz, o 21:01:31, na 21:10:17 następnego dnia, czuwała
przez 21:10 i zasnęła o 21:11:35 z `already set`. 29.12 nic nie zadzwoniło, także
przegląd Samsunga ustawiony na tę samą minutę (E28). Tak samo przepadł budzik
07:00 z 2.11. Budzik ustawiony ponownie w chwili zasypiania po takim czuwaniu
zadzwonił (26.12 o 21:11). Najpewniej budzik „zużywa się”, gdy jego godzina i
minuta mijają na przytomnej ramce albo gdy mija wtedy starszy; dowodu nie ma.
Przed każdym snem aplikacja ustawia więc wszystkie budziki jeszcze raz, o 5 s
później (`anew` w `app.js`), a w raporcie `sleep` pisze, czy ramka znała
poprzedni (`held`). Pilnuje tego `tests/test_panel_app_js.py`.

**Stare budziki (2026-12-25, zmienione 27.12):** budzików nie da się
skasować, a ten sam budzik na 21:00 ustawiony w nocy i po południu ma różne
godziny według zegara ramki (dłuższy sen, większa poprawka). Starszy dzwonił
więc kilka minut po zmianie. Serwer pamięta wszystkie ustawione (`set_ms`),
a przed snem trzyma aplikację przytomną, aż miną te z najbliższych 15 min
(`PanelApp._hold`), i do nowej minuty przeglądu Samsunga, gdy się zmienia.
Na jedną zmianę ma być jeden budzik. Od 24 do 27.12 było ich po kilka obok
siebie: aplikacja ustawiała budzik od razu i drugi raz przed snem, według
planu policzonego od nowa (inny o ułamek sekundy lub kilka sekund), a od
25.12 dochodził zapasowy na zmianę po następnej. Kolejne mijały podczas startu
ramki, a po cofnięciu zegara o ok. 11 min najpewniej przychodziły drugi raz
(pobudka 27.12 o 21:10, E27). Teraz serwer podaje moment budzika, który już
stoi (`_as_set`), a zapasowego nie ma. Cena: gdy budzik przepadnie, ramka
milczy do naciśnięcia przycisku.

**Odpięcie w trybie oszczędnym (2026-11-04 19:31 UTC):** ostatnie pytanie
20:31:02 czasu polskiego na zasilaczu, po odpięciu panel od razu w głębokim śnie
bez słowa do aplikacji (jak w E8). W trybie oszczędnym na zasilaczu nie było
żadnego budzika, więc próbna zmiana 20:45 przepadła. Od 1.100.1 w trybie
oszczędnym aplikacja na zasilaczu trzyma budzik na najbliższą zmianę
(albo sprawdzenie), co najmniej 5 min naprzód.

**Zrzut zamówiony na baterii (1.102.0, 2026-11-05):** śpiąca na baterii ramka
nie zrobi zrzutu od razu, więc aplikacja iOS go zamawia (`POST
/api/device/screenshot`, `capture_asked` w stanie). Przy najbliższej pobudce
serwer uruchamia aplikację także przy sprawdzeniu bez nowości (`_rung`),
odpowiada `stay` z `capture` i trzyma ramkę obudzoną, aż zrzut dojdzie, najwyżej
3 min (`CAPTURE_AWAKE`); bez zrzutu próbuje znowu dopiero przy następnej
pobudce. `GET /api/device/screenshot` podaje `wake_at`, godzinę najbliższego budzika.

**Zrzut ekranu (E18, 2026-11-04 08:52 UTC):** działa. Prośba doszła przy
najbliższym `/panel/next` (11 s), `captureScreen` 69 ms, `openFile` i
`resolve` dają `SecurityError`, odczyt `XMLHttpRequest` z `file://` działa
(263 553 B, `via: file-xhr`). Obraz ma 640×360 (1/4 ekranu w każdym
wymiarze) i pokazuje to, co narysowała strona, w gładkich kolorach, bez
rastra Spectra 6: nadaje się do sprawdzenia, co jest na ramce, nie do oceny
wydruku. Zrzut 33 s po rysowaniu był jeszcze cały biały, więc od 1.98.0
aplikacja robi go co najmniej minutę po rysowaniu. W aplikacji iOS:
Konfiguracja → Aplikacja ramki → „Pokaż ekran ramki”.

**Do sprawdzenia na ramce (sesja na Macu):** czy listenery baterii
odpowiadają.

## Polityka zasilania przez MDC (tryb Mobile, usunięta w 0.27.0)

Historia: tak serwer usypiał i budził ramkę w trybie Mobile. Od 0.27.0 robi to
aplikacja ramki (wyżej), a `power.py` tylko odpowiada na jej pytania.

2026-10-25: ekran był połączony z siecią 5 GHz, co najpewniej tłumaczy wynik
E8. Zakładamy przejście na 2,4 GHz. Mateusz ustalił zasadę:

- **w dzień** zdjęcie z aplikacji trafia na ramkę od razu: ekran śpi
  z włączonym network standby, a serwer budzi go Wake-on-LAN (seria
  pakietów przez 15 s, broadcast i unicast);
- **w ciszy nocnej** ekran na baterii śpi całkowicie: serwer ustawia budzik `0x25`
  na koniec ciszy (codziennie), wyłącza network standby i wyłącza ekran.
  Cisza zaczyna się o godzinie ustawionej w aplikacji i trwa do najbliższej
  godziny zmiany obrazu, więc budzik budzi ekran na poranną zmianę;
- **po pobudce** (budzik albo przycisk) serwer przez 15 minut od porannej
  zmiany co 15 s sprawdza, czy ekran jest w sieci. Gdy go znajdzie, włącza
  z powrotem network standby i wysyła obraz, który czekał;
- obraz, który nie dotarł (ekran śpi albo nie odpowiada), czeka jako
  „zaległy” (`pending_push`). Rotacja wstrzymuje się do jego dostarczenia,
  a po dostarczeniu zostaje do następnej zmiany. Poza oknem pobudki serwer
  co 2 minuty sprawdza, czy ktoś nie obudził ekranu przyciskiem;
- budzik jest ustawiony na stałe (codziennie), także w dzień, więc nawet
  gdy WoL zawiedzie, ekran wróci najpóźniej rano. Bez ciszy nocnej budzik
  dzwoni na pierwszą zmianę dnia;
- **jeden harmonogram przy ładowarce i na baterii** (polecenie Mateusza,
  2026-10-25): te same godziny zmiany. Różni się tylko noc: głęboki sen
  dotyczy wyłącznie baterii, a na ładowarce zdjęcia trafiają na ekran od
  razu także w ciszy nocnej. Zmiana wypadająca dokładnie na początek ciszy
  idzie na ekran, zanim ten zaśnie.

Uwaga sieciowa: serwer na Synology (192.0.2.10) jest w innej podsieci niż
ekran. Broadcast stamtąd do 203.0.113.x nie dotrze, dociera tylko kopia
unicast przez router, a router musi znać adres MAC ekranu (wpis ARP). Jeśli
po przejściu na 2,4 GHz WoL działa z Maca, a z Synology nie, potrzebny jest
stały wpis ARP (albo rezerwacja DHCP z ARP) w routerze dla 203.0.113.152.

Do sprawdzenia w E13: czy budzik budzi ekran przy wyłączonym network
standby, jak długo ekran zostaje w sieci po pobudce, czy WoL na 2,4 GHz
działa na baterii.

## Diagnoza 2026-10-26: budzenie nie działa mimo Wi-Fi 2,4 GHz

Ekran jest już w sieci 2,4 GHz, a „Obudź ramkę” nadal go nie budzi. Trzy
możliwe przyczyny, od najbardziej prawdopodobnej:

1. **Pakiet nie dociera z Synology.** Serwer (192.0.2.10) wysyła magic
   packet trzy razy: na 255.255.255.255 (zostaje w sieci NAS-a), na
   203.0.113.255 (broadcast skierowany: domowe routery zwykle go odrzucają)
   i na 203.0.113.152 (unicast przez router). Unicast dociera tylko wtedy,
   gdy router zna jeszcze adres MAC ekranu. Wpis ARP wygasa po kilku
   minutach od zaśnięcia, a śpiący ekran może nie odpowiadać na zapytania
   ARP. Wtedy router po cichu wyrzuca pakiet. Rozwiązania: stały wpis ARP
   (powiązanie IP–MAC) dla 203.0.113.152 w routerze, funkcja WoL w samym
   routerze, albo serwer z nogą w sieci 203.0.113.x (np. drugi port LAN
   NAS-a; z `network_mode: host` broadcast na 203.0.113.255 wyjdzie wtedy
   prosto do tej sieci, bez zmian w kodzie).
   U nas router to UniFi Dream Machine Pro: nie ma w panelu stałych wpisów
   ARP (przez SSH da się je dodać, ale znikają po restarcie i aktualizacji),
   więc zalecana droga to drugi port LAN Synology RS1619xs+ w sieci
   ekranu (DHCP, brama domyślna zostaje na LAN 1).
   **Wybrane 2026-10-26:** osobny SSID w sieci NAS-a, ekran ma adres
   192.0.2.20, czyli jest w tej samej podsieci co serwer. Do sprawdzenia
   w UniFi: SSID tylko 2,4 GHz, „Multicast and Broadcast Control” wyłączone,
   MAC w aplikacji = MAC, który UniFi pokazuje przy ekranie (moduł 2,4 GHz
   może mieć inny adres).
2. **Network standby został wyłączony na noc i nie wrócił.** Na baterii
   w ciszy nocnej serwer wyłącza network standby (głęboki sen). Włączał go
   z powrotem tylko wtedy, gdy znalazł ekran w oknie porannej pobudki albo
   gdy czekał zaległy obraz. Jeśli budzik `0x25` nie zadziałał (E13 jeszcze
   niezrobione) albo ekran obudzono przyciskiem w innej porze, network
   standby zostawał wyłączony przez cały dzień i WoL nie miał szans.
   **Poprawione:** po nocy (i zawsze, gdy sprawdzenie stanu znajdzie
   network standby wyłączony) serwer co 2 minuty szuka ekranu, aż włączy
   go z powrotem.
3. **Ekran na baterii w ogóle nie słucha WoL**, także na 2,4 GHz (jeśli to
   nie wersja EM32DX-A). To rozstrzyga test z Maca w tej samej sieci
   (E13, krok 5): jeśli z Maca budzi, a z Synology nie, przyczyną jest
   punkt 1.

Do tego „Obudź ramkę” w aplikacji wysyłało tylko trzy pakiety w 0,4 s i od
razu meldowało „wysłano”. Teraz serwer wysyła pakiety przez 15 s, przez
30 s sprawdza, czy ekran odpowiada, i aplikacja pokazuje wynik: obudziła
się, nie odpowiada, albo jest w głębokim śnie do godziny budzika (wtedy
pomaga tylko przycisk). Po udanej pobudce serwer od razu włącza network
standby i wysyła zaległy obraz.

Kiedy serwer usypia ekran (2026-10-26): **w ciszy nocnej na baterii**
głęboki sen (budzik na poranną zmianę, network standby wył., ekran wył.),
a **w dzień na baterii lekki sen po każdym obrazie**: 90 s po pobraniu
(ok. 12 s przygotowania i 31 s odświeżania, E2) network standby wł. i ekran
wył. Kolejny obraz w tym czasie odwołuje usypianie. Przycisk „Uśpij ramkę”
w aplikacji daje ten sam lekki sen.

Poprawki z 2026-10-26 (po 0.12.0):
- Na ładowarce serwer usypia ekran po obrazie tylko wtedy, gdy ekran spał
  przed wysyłką (uśpiony z aplikacji albo obudzony dla tego obrazu). Ekran
  obudzony przez „Sprawdź stan” wraca do lekkiego snu po 60 s także na
  ładowarce. Ekran, który nie spał, na ładowarce zostaje włączony.
- Przed usypianiem po obrazie serwer czyta baterię na nowo. Ekran odpięty od
  ładowarki od razu znika z sieci, więc ostatni odczyt mógł jeszcze mówić
  „zasilacz” i serwer zostawiał wtedy obudzony ekran na baterii.
- Uśpiony przez MDC ekran odpowiada jeszcze przez ok. 2 minuty
  (node-samsung-emdx). Przez 3 minuty po uśpieniu sprawdzanie stanu nie
  łączy się z ekranem (sesja mogłaby go trzymać w gotowości) i pokazuje
  „czuwanie”. Wcześniej pierwsze odświeżenie po „Uśpij ramkę” widziało
  odpowiedź i pokazywało „Online”. Budzenie i wysyłka obrazu łączą się
  normalnie.
- Do sprawdzenia na urządzeniu: czy na ładowarce wyłączony przez MDC ekran
  nadal odpowiada na MDC po tych 3 minutach. Jeśli tak, aplikacja pokaże
  wtedy „Online”, bo ekran faktycznie odpowiada.

„Sprawdź stan” w aplikacji (2026-10-26): gdy ekran nie odpowiada, aplikacja
od razu próbuje go obudzić tak samo jak „Obudź ramkę”. Na baterii ekran
obudzony tylko po to wraca po 60 s do lekkiego snu, chyba że w tym czasie
coś zostanie na niego wysłane. W głębokim śnie nic nie jest wysyłane,
aplikacja tylko mówi, kiedy zadzwoni budzik. Kafelek „Sieć” pokazuje, co
ekran robi według serwera: **online** (odpowiada przez MDC), **czuwanie**
(śpi z network standby, WoL powinien go obudzić), **głęboki sen** (Wi-Fi
wyłączone na noc albo network standby nie wrócił: budzi tylko budzik lub
przycisk), **nie odpowiada** (serwer nigdy go nie widział albo nie wie,
dlaczego milczy). Śpiący ekran nie odpowiada na MDC, więc czuwanie i głęboki
sen serwer wnioskuje z tego, co sam zrobił i co zobaczył przy ostatnim
kontakcie.

Od 2026-10-29 (po krótkim epizodzie z budzeniem dopiero za drugim
naciśnięciem w 0.31.0) „Sprawdź stan” budzi jednym naciśnięciem. Gdy serwer
wie, że ramka śpi w sieci (aplikacja ramki zgłosiła sen ze standby wł.),
aplikacja od razu wysyła `POST /api/device/wake?sleep_after=true`. Gdy nie
jest pewien (ostatnio widział ramkę obudzoną albo nigdy), najpierw ją
sprawdza (MDC, potem ARP) i budzi, jeśli nie odpowiada. W głębokim śnie
i po „Wyłącz ramkę” niczego nie wysyła, tylko mówi, kiedy zadzwoni budzik
i że budzi przycisk. Ramki, której według serwera nie ma w sieci Wi-Fi, też
nie budzi. Przeciągnięcie w dół i wejście w zakładkę dalej tylko patrzą.

## Prawdziwa przyczyna (2026-10-26): serwer w ogóle nie wysyłał pakietów

Ekran na baterii, Wi-Fi 2,4 GHz, ta sama podsieć co serwer: aplikacja WoL
na iPhonie (LAN Broadcast, maska 255.255.255.0, port UDP 7) **budzi ekran**,
a „Obudź ramkę” z serwera nie. Powód: uvicorn uruchamia serwer na pętli
uvloop (instaluje ją `uvicorn[standard]`), a uvloop nie ma
`loop.sock_sendto`, więc każda próba wysłania magic packetu kończyła się
`NotImplementedError` jeszcze przed pierwszym pakietem. Testy tego nie
łapały, bo działają na zwykłej pętli asyncio, a komenda `frame device wake`
też. Poprawka: zwykłe `sendto` (datagram nie czeka) i test na uvloop.

## Tryb Oszczędny

Od 0.27.0 działa przez aplikację ramki (jej budzik), a nie przez MDC `0x25`;
opis niżej to historia wersji przez MDC.

2026-10-27, prośba Mateusza: tryb pracy wybierany w Ramka → Harmonogram,
„Online” (jak dotąd) albo „Oszczędny” (`power_mode: economy`). Cel: dużo
dłuższa praca na baterii przy np. dwóch zmianach dziennie.

Co pozwala ekran (EMDX 224B, firmware 1130.7):

- **Ekran sam nie pyta serwera o nowe obrazy.** Fabryczne oprogramowanie
  pobiera `content.json` tylko na polecenie MDC `0xC7` (E7; projekt
  [samsung-epaper-calendar](https://github.com/Here-Be-Dragons/samsung-epaper-calendar)
  przez 3 h nie widział żadnego zapytania). „Pobieranie przez ramkę” to więc
  budzik `0x25`, a po pobudce serwer zauważa ekran i wysyła obraz. Serwer
  musi działać o godzinie pobudki.
- **Jeden budzik naraz** (godzina i minuta, raz albo codziennie). Serwer
  ustawia go przy każdym usypianiu na następną pobudkę, z powtarzaniem
  codziennym: gdy pobudka się nie uda, ekran wstanie następnego dnia o tej
  samej porze.
- **W głębokim śnie WoL nie działa** (network standby wył.). Wcześniej
  pomaga tylko przycisk na ramce; serwer szuka ekranu co 2 minuty.
- Bateria: samsung-epaper-calendar zmierzył 1,5–2% na godzinę w uśpieniu
  z network standby (ok. 4%/h obudzony). Samsung podaje do ok. 200 dni przy
  jednej zmianie dziennie. Własny pomiar do zrobienia.
- **Budzika nie da się ustawić przez MDC (E13, 2026-10-27, firmware
  1130.7).** Każdy zapis `0x25` w formacie `[en, repeat, hh, mm, 01]` (także
  w innych długościach i z AM/PM) kończy się NAK `01`. `0x25` przyjmuje
  tylko jeden bajt `00–05` i tyle samo zwraca przy odczycie, bez godziny.
  Serwer więc nigdy nie ustawił budzika, także dla ciszy nocnej. Aplikacja
  Samsung E-Paper też nie ma pobudki według zegara (tylko tryb uśpienia,
  „Sleep After” 20 min i „uśpij po aktualizacji treści”). **Ramka nie umie
  więc obudzić się sama**; na baterii budzi ją tylko WoL albo przycisk.
  Przełącznik „Tryb pracy” jest w aplikacji ukryty (kod zostaje). Serwer
  po odmowie (`alarm_refused`) nie wyłącza Wi-Fi: ani w nocy, ani w trybie
  Oszczędnym, który działa wtedy jak Online, a aplikacja to mówi. Próbuje
  ponownie raz na dobę.

Jak działa (`power.py`, `PowerManager.enter_deep` i `_economy_tick`):

- **Pobudki** = godziny zmiany, a z „Sprawdzenia” (1, 2, 3, 4 albo
  6 h) także krótkie pobudki o pełnych godzinach doby, licząc od północy
  (co 4 h: 0:00, 4:00, 8:00, 12:00, 16:00, 20:00), `schedule.check_times`.
  Nie ma ich o godzinie zmiany ani w ciszy nocnej trybu Oszczędnego
  (`check_quiet_start`–`check_quiet_end`, domyślnie 22:00–07:00, od 0.27.1);
  zmiany budzą ekran także wtedy. Cisza nocna trybu Online (`quiet_start`,
  do najbliższej zmiany) w tym trybie nie działa.
- **Po każdym obrazie** (90 s na pobranie i odświeżenie) serwer czyta
  baterię, ustawia budzik na najbliższą pobudkę, wyłącza network standby
  i ekran. Na ładowarce nic z tego: działa jak „Online”.
- **Obraz z aplikacji** w czasie snu czeka jako zaległy (`pending_push`),
  a „Teraz” pokazuje „Pojawi się dziś o 19:00 · za 6 h 12 min”
  (`Delivery.asleep_until_at`).
- **Pobudka:** od minuty przed jej godziną przez 15 minut serwer co 15 s
  szuka ekranu. Gdy go znajdzie, wysyła zaległy obraz; zmiana z playlisty
  wypadająca w tej chwili idzie zwykłą drogą; pobudka bez niczego do pokazania
  od razu usypia ekran, bez odświeżania.
- **Pobudka nieudana** (ekran się nie zgłosił w 15 minut): serwer zapisuje
  ją (`missed_wake_at`), „Teraz” mówi „Ramka nie obudziła się o 19:00”
  i czeka na tę samą godzinę następnego dnia (budzik codzienny), a w
  międzyczasie co 2 minuty sprawdza, czy ktoś nie nacisnął przycisku.
- Zalecenie: w aplikacji Samsung E-Paper ustawić „Sleep After” na kilka
  minut, żeby ekran obudzony budzikiem nie został włączony, gdy serwer nie
  odpowie.

Pomiary z 27.10 (E13, Mac w podsieci ekranu, bateria, network standby wł.):
WoL przez Wi-Fi budzi ekran, ale MDC odpowiada dopiero po 60 s do 2,5 min
nadawania pakietu co sekundę. Serwer nadaje więc do 3 minut i przestaje,
gdy ekran odpowie („Obudź ramkę” szuka ekranu 190 s, wysyłka obrazu łączy
się co 5 s w trakcie nadawania). Uśpiony
przez MDC ekran znika z sieci po ok. 20 s, a obudzony przez WoL sam zasypia
po ok. 3 min 10 s.

## E13: plan testu na ekranie

Potrzebny Mac w tej samej sieci co ekran (203.0.113.x) i gałąź z komendą
`frame device timer`. Każdy krok zapisuje godziny i obserwacje.

W osobnym oknie terminala dziennik dostępności ekranu (co 5 s):

```bash
while true; do
  if ping -c1 -t1 203.0.113.152 >/dev/null 2>&1; then s=UP; else s=down; fi
  echo "$(date +%T) $s"; sleep 5
done | tee wake.log
```

0. **Rozpoznanie.** Model z etykiety na tylnej obudowie (`LH32EMDIA…` czy
   `LH32EMDIB…`) i `uv run frame device raw 0x10`. W routerze: z którym
   pasmem (2,4 czy 5 GHz) jest połączony ekran. W aplikacji Samsung E-Paper:
   wartości *Sleep mode* i *Sleep After* (zrzut ekranu).
1. **Budzik, network standby wł.** Na ładowarce:
   `uv run frame device timer HH:MM` (za 5 minut, domyślnie raz). Odczyt
   powinien pokazać `enabled=True` i tę godzinę. Odepnij ładowarkę. Czy o HH:MM
   w `wake.log` pojawia się `UP`? Jak długo ekran zostaje w sieci? Czy pobiera
   sam `content.json` (`data/panel-requests.jsonl`)? Gdy jest w sieci:
   `uv run frame device info` i wysyłka obrazu.
2. **Budzik, network standby wył.** Jak w 1, ale przed odpięciem
   `uv run frame device standby false`. To docelowy, najoszczędniejszy tryb.
3. **Ponowne uśpienie.** Po pobudce z kroku 2: wysyłka obrazu, potem
   `uv run frame device sleep`. Po ilu sekundach ekran znika z sieci?
4. **Budzik codzienny** (w ramach testów 24 h): `--repeat daily` na rano.
   Czy budzi się dwa dni z rzędu bez ponownego ustawiania?
5. **Wi-Fi 2,4 GHz.** Jeśli ekran był w 5 GHz: połącz go z siecią
   2,4 GHz (osobna nazwa sieci albo wyłączony band steering), włącz network
   standby, odepnij ładowarkę, odczekaj 2 minuty i
   `uv run frame device wake --seconds 60` (magic packet co sekundę przez
   minutę, broadcast i unicast). Sprawdź też, czy aplikacja Samsung E-Paper
   potrafi zmienić obraz na uśpionym ekranie na baterii.
6. **Przycisk.** Krótkie naciśnięcie na baterii: po ilu sekundach `UP`,
   jak długo ekran zostaje w sieci?
7. **Ładowarka jako budzik.** Uśpiony ekran na baterii: podłącz ładowarkę.
   Czy wraca do sieci bez przycisku?

Wyniki trafiają do tabeli w [EXPERIMENTS.md](EXPERIMENTS.md) (wiersz E13)
i do tabeli komend w [DEVICE_PROTOCOL.md](DEVICE_PROTOCOL.md).

## Wynik E13 (2026-10-27)

- **Budzik `0x25` nie działa** na firmware 1130.7: przyjmuje tylko jeden bajt
  `00`–`05`, a zapis z godziną kończy się NAK. Aplikacja Samsung E-Paper też
  nie ma godziny pobudki. Część polityki „w ciszy nocnej” oparta na budziku
  w tej formie nie zadziała.
- **WoL na baterii działa** przy network standby wł. i Wi-Fi 2,4 GHz, ale
  potrzebuje długiej serii: ekran wstał po ok. 60 s i ok. 145 s nadawania
  co 1 s. Seria 15 s jest za krótka. Na hoście z dwoma interfejsami
  255.255.255.255 wychodzi trasą domyślną, więc ważny jest broadcast
  skierowany na podsieć ekranu.
- **WoL na baterii bywa zawodny:** w trzeciej próbie (E6, 23:3x) 4 minuty
  nadawania nie obudziły ekranu. Aplikacja przy nieudanym budzeniu i przy
  obrazie czekającym na ramkę podpowiada krótkie naciśnięcie przycisku.
- Po pobudce ekran sam zasypia po ok. 3 min bezczynności, po `0x11 00`
  znika z sieci po ok. 20 s.
- E6: wpisy `schedule` / `start_time` w manifeście ekran pobiera z góry
  i po pobudce sam wybiera obowiązujący wpis, ale **nie budzi się** o jego
  godzinie.
- Dokument Samsunga „E-Paper Setup & Web API's Guide” opisuje tryb
  **Custom** (Custom App URL w aplikacji Samsung E-Paper, aplikacja Tizen
  hostowana np. przez nasz serwer) z API `webapis.epaper`:
  `setScheduleWakeupTime({year, month, day, hour, minute, second})` (do
  604800 s naprzód, zwraca id), `getScheduleWakeupTime(id)`,
  `cancelScheduleWakeupTime(id)`, `goToSleep()`, `setAutoSleepTime("30MIN")`,
  `setNetworkStandby("ON")`, `isScheduledPlayBootReason()`. Aplikacja musi
  mieć w `config.xml` metadane
  `http://samsung.com/tv/metadata/application/epaper.support` = `true`
  i `sssp_config.xml` z polem `size`. Wymagane uprawnienia nie są znane;
  sprawdzi to osobny test aplikacji Custom.

## Źródła

- [Instrukcja EM32DX / EM32DX-A / EM13DX (PDF)](https://media.displaynd.de/media/65/77/76/1775570009/Samsung-EM32DX-A-Benutzerhandbuch.pdf?ts=1775570009): Wi-Fi 2,4 GHz do zdalnego budzenia, Power and Energy Saving, tryb Auto.
- [Karta katalogowa EM32DX-A (Bechtle)](https://media.bechtle.com/asrc/180712/1c4b3d4ee288fc9434f5175bf56070570/c3/-/c5e245e44555491b94d7ac1848dd34e3/samsung-em32dx-a-e-paper-display-datenblatt-1): dwa moduły Wi-Fi.
- [taylorRichie/node-samsung-emdx](https://github.com/taylorRichie/node-samsung-emdx): `docs/MDC-COMMANDS.md` (`0x25`), `web/server.mjs` (budzik, poller, ponowne usypianie).
- [johanneswilm/ha-emdx](https://github.com/johanneswilm/ha-emdx): network standby, deep sleep, budzenie.
- [Samsung Epaper API (Tizen)](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/epaper-api.html?device=signage): `setScheduleWakeupTime`, przywilej Partner.
- [Domino Display: konfiguracja E-Paper (PDF)](https://www.dominodisplay.com/media/catalog/attribute-data/Sch_EPaper_SetUp.pdf): Sleep Time, Network Standby, Custom App URL.
