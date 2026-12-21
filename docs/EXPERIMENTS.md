# Eksperymenty z ekranem (Etap 0)

Protokół ekranu jest nieoficjalny. Opisały go projekty społeczności (patrz
[DEVICE_PROTOCOL.md](DEVICE_PROTOCOL.md)), ale wiele szczegółów trzeba
sprawdzić na Twoim egzemplarzu. Wyniki zapisuj w tabeli na dole albo w
`docs/experiments/EXX-*.md`. **Zdjęć nie dodajemy do repo**: zostają u Ciebie, a w tabeli opisujemy, co na nich widać.

## Przygotowanie

```bash
cd server
uv sync
cp .env.example .env      # uzupełnij FRAME_DEVICE_HOST / PIN / MAC
uv run frame device info  # E1
```

Zasady robienia zdjęć ekranu (E5, kalibracja):

- światło dzienne rozproszone (nie bezpośrednie słońce, bez lamp), zawsze to samo miejsce;
- iPhone na wprost ekranu, bez lampy błyskowej, ekspozycja zablokowana (przytrzymaj palec na kadrze);
- obok ekranu, w kadrze, kartka białego papieru do drukarki (wzorzec bieli);
- do zbliżeń teleobiektyw albo makro, z odległości 10–20 cm.

Każde zapytanie ekranu do serwera trafia do `data/panel-requests.jsonl`
(czas, adres, ścieżka, User-Agent, nagłówki).

---

### E1 — Połączenie i informacje o urządzeniu

- `uv run frame device info`. Zapisz model, numer seryjny, wersję firmware i surowe bajty baterii.
- Powtórz przy podłączonej i odłączonej ładowarce oraz przy różnych poziomach baterii. Cel: rozszyfrować bajty statusu baterii (dwie implementacje referencyjne interpretują je różnie).
- Sprawdź, co zwracają komendy, których nie znamy: `uv run frame device raw 0x25` (timer), `raw 0xA7` (zegar), `raw 0x10` (model).

### E2 — Pierwszy obraz z naszego serwera (kamień milowy M0)

- `uv run frame push zdjecie.jpg`. Polecenie uruchamia serwer, wysyła MDC 0xC7, czeka na pobranie i serwuje dalej.
- Zmierz czasy: wysłanie komendy → GET `content.json` → GET obrazu → początek odświeżania → koniec odświeżania.
- Zapisz z logu User-Agent i nagłówki zapytań (np. `Range`, `If-Modified-Since`).

### E3 — Formaty i rozdzielczości

- `--format png` i `--format jpeg` dla tego samego obrazu. Czy oba działają?
- Plik w innej rozdzielczości niż 2560×1440, wysłany bez renderowania (`--raw`), np. 1920×1080 albo 1440×2560. Czy ekran skaluje, kadruje, odrzuca?
- Rozmiar pliku: od jakiego rozmiaru pojawiają się problemy (sprawdzić np. JPEG 10 MB)?

### E4 — Orientacja

- Czy aplikacja Samsunga ma ustawienie orientacji? Czy ekran ma czujnik położenia?
- `uv run frame push obraz.jpg --set layout.orientation='"portrait"'`, a następnie wariant z `--set layout.rotation=270`. Który wariant jest prawidłowy przy Twoim sposobie powieszenia?

### E5 — Czy ekran przetwarza obraz po swojemu? (kluczowy)

1. `uv run frame testchart passthrough pt.png && uv run frame push pt.png --raw`.
   Zrób zbliżenia szachownic 1 px. **Pytanie:** czy wzór jest odtworzony 1:1 (każdy piksel dokładnie jedną farbą), czy jest rozmyty lub zdithowany ponownie?
2. `uv run frame testchart ramps r.png && uv run frame push r.png --raw`.
   Zdjęcie całości i zbliżenia. Jak ekran sam ditheruje gradienty? Jaki ma wzór (szum, raster)?
3. To samo zdjęcie testowe w trzech strategiach, każda z osobnym zdjęciem ekranu w identycznym świetle:
   ```bash
   uv run frame push foto.jpg -s passthrough   # jak aplikacja Samsunga
   uv run frame push foto.jpg -s compensate    # nasza korekta, dithering po stronie ekranu
   uv run frame push foto.jpg -s dither        # pełny pipeline, czyste farby
   ```
   Dla porównania wyślij to samo zdjęcie aplikacją Samsung E-Paper.

**Decyzja:** jeśli punkt 1 jest 1:1, używamy strategii `dither`. W przeciwnym razie `compensate`.

### E6 — Playlista w manifeście

*(Narzędzie przygotujemy po E2.)* Manifest z 2–3 pozycjami w `contents` i różnymi
wartościami `duration`, a także kilka wpisów `schedule` z różnymi `start_time`.
Czy ekran sam zmienia obrazy? W jakich jednostkach jest `duration`? Czy działa
to na baterii, gdy ekran śpi?

### E7 — Kiedy ekran sam pobiera `content.json` ponownie?

- Po wysłaniu obrazu zmień treść na serwerze bez MDC: `POST /api/display` z `push=false`.
- Zostaw ekran na 24 h i przejrzyj `panel-requests.jsonl`. Czy i kiedy ekran pyta ponownie (po wybudzeniu, o stałej godzinie, co N godzin)? Czy pokazuje nową treść?
- To samo po naciśnięciu przycisku zasilania i po restarcie ekranu.

### E8 — Zasilanie, usypianie, budzenie

- Zużycie baterii przez 24 h: network standby **wł.** vs **wył.** (`uv run frame device standby true|false`).
- `uv run frame device sleep`, a następnie `uv run frame device wake`. Po ilu sekundach MDC odpowiada?
- Czy na baterii ekran sam przechodzi w uśpienie? Po jakim czasie? Czy budzi się na WoL?

### E9 — Odświeżanie panelu

- Czas pełnego odświeżenia, ghosting po wielu zmianach, zachowanie „odświeżania co 3 dni” (ochrona panelu).
- Odczytaj `raw 0x25` (on timer). Czy da się ustawić codzienne budzenie lub odświeżanie przez MDC?

### E10 — Błędy i odporność

- Zatrzymaj serwer i wybudź ekran. Co pokazuje: stary obraz czy „Configuration error”?
- Odpowiedź 404 albo 500 dla `content.json` lub obrazu.

### E11 — Limity

- Długość URL (limit 252 znaki wynika z ramki MDC), adres `https://` w `image_url`, wolny serwer (timeouty).

### E12 — Współistnienie z aplikacją Samsung E-Paper

- Czy wysłanie czegoś z aplikacji Samsunga nadpisuje nasz URL? Czy aplikacja zmienia PIN?

### E13 — Budzenie na baterii

Budzik ekranu (`uv run frame device timer HH:MM`), Wi-Fi 2,4 GHz i WoL, przycisk,
ładowarka. Plan krok po kroku w [WAKE.md](WAKE.md#e13-plan-testu-na-ekranie).

### E14 — Strojenie na oko (plansze porównawcze)

- Jedna plansza 2560×1440 = sześć kafelków 3×2, każdy to inny wariant tych samych kadrów (dwa obrazy obok siebie), podpisany literą. Wysyłana `--raw`, więc kafelki passthrough ditheruje ekran, a kafelki `dither` zostają w czystych farbach 1:1 (E5). Obok, na ekranie telefonu, wzorzec: te same kadry bez obróbki.
- Ocena subiektywna w świetle pokoju: najlepszy wariant, ewentualnie „za mało / za dużo”, i kolejna plansza wokół zwycięzcy. Obrazy z AIC i Wikimedia Commons, różne style: zdjęcia (portrety, góry), olej, drzeworyt, plakat, miedzioryt, zdjęcie cz-b.

### E15 — Uśpiony ekran w sieci (ARP)

Czy uśpiony ekran z network standby wł. odpowiada na ARP (moduł Wi-Fi w jego
imieniu), choć MDC i ping milczą? Serwer patrzy w tablicę sąsiadów jądra
(`device/presence.py`), bez MDC i bez budzenia. Sprawdzenie musi iść z serwera
albo komputera w **tej samej podsieci** co ekran (192.0.2.x): z innej podsieci
ARP do ekranu nie sięga (Mac w 192.168.0.0/22 widzi tylko router).

1. Ekran na baterii, uśpiony z aplikacji („Uśpij ramkę”), odczekać 3 min.
2. W terminalu kontenera (Container Manager → kontener frame → Akcja → Otwórz
   terminal): `frame device presence`. Oczekiwane: `on the network` i stan `0x02`.
3. W aplikacji: Ramka (wejście w zakładkę albo przeciągnięcie w dół) → kafelek
   Sieć „Czuwanie”, „śpi, ale jest w sieci Wi-Fi”. Ekran nie może się obudzić.
4. Kontrola: ekran w głębokim śnie albo wyłączony → `not on the network`.

Wynik decyduje, czy brak odpowiedzi na ARP może znaczyć „poza siecią”.
2026-10-29: ramka odpięta od zasilacza nie odpowiadała na ARP z NAS-a, WoL jej
nie budził, przycisk tak (jak E8); po kilkunastu sekundach UniFi pokazywał ją
znowu, na „Ch. 0”, a WoL dalej nie działał. Od 0.36.1 brak odpowiedzi znaczy „śpi
głęboko, budzi przycisk”, a odpowiedź nie znaczy „da się obudzić” ([WAKE.md](WAKE.md#aplikacja-frame-na-ramce-2026-10-28)).
Krok 1–3 (sen zlecony z czuwaniem sieci odpowiada na ARP) nadal do potwierdzenia.

### E16 — Aplikacja Custom i budzik `webapis.epaper`

Testowa aplikacja Tizen [WakeProbe](../scripts/wakeprobe/) w trybie Custom:
raportuje na serwer na Macu `getVersion`, przyczynę startu i resztę getterów
`webapis.epaper`, ustawia budzik `setScheduleWakeupTime` za 3–5 min, usypia
ramkę `goToSleep()` i zgłasza każde wznowienie. Opis i wnioski w
[WAKE.md](WAKE.md#aplikacja-custom-budzik-działa-e16-2026-10-28).

### E17 — Aplikacja zamrożona na przytomnej ramce (0.36.2)

Po logach z nocy 29/30.10 ([WAKE.md](WAKE.md#aplikacja-frame-na-ramce-2026-10-28),
„Aplikacja, która przestała działać na przytomnej ramce”). Ramka na baterii,
tryb Online, serwer na 0.36.2. Po każdym kroku log kontenera (Container
Manager → frame → Log → eksport), aplikacja Samsung E-Paper zamknięta.

1. **Zwykła wysyłka po śnie w sieci.** Wysłać obraz, poczekać, aż ramka go
   pokaże i zaśnie (w logu `panel app sleep`), odczekać 5 minut, wysłać
   następny. Oczekiwane: WoL, w ciągu ok. minuty `/panel/next?reason=resume`,
   obraz na ramce. Trzy razy, z czasem od wysłania do obrazu.
2. **Wyjście z zamrożenia.** Jeśli przy 1. aplikacja milczy, a ramka odpowiada
   przez MDC: w logu po dwóch `started it over MDC` powinno pojawić się
   `installing it again as 2.0.x`, pobranie `Frame.wgt` i
   `/panel/next?reason=start`. Zanotować, co pokazuje ekran (ekran instalacji
   launchera?) i ile to trwa.
3. **Przycisk w głębokim śnie.** Na zasilaczu co najmniej 5 minut, odpiąć,
   wysłać obraz (czeka na przycisk), po minucie nacisnąć krótko przycisk.
   Oczekiwane: w ciągu ok. minuty `woke by the button`, potem pytanie
   aplikacji i obraz z paskiem postępu w „Teraz”.
4. **Zapasowy budzik.** Jak w 3., ale bez przycisku: najpóźniej przy
   najbliższym pełnym półgodzinnym budziku ramka wstaje sama, serwer po
   minucie uruchamia aplikację, obraz idzie, a po zaśnięciu krok 1 działa.
5. **Porównanie z VXT Playerem.** W logu po instalacji 0.36.2 raport
   `panel app probe`: skopiować go do wyników (metadane VXT, czy działa w tle).

---

## Wyniki

| Eksp. | Data | Firmware | Wynik / obserwacje | Zdjęcia |
|---|---|---|---|---|
| E1 | 2026-10-25 | 1130.7 | Połączenie z PIN-em działa (otwarcie sesji TLS ok. 5 s). Samsung EMDX 224B, SN `0WMUHNPY900224B`. Bateria `73 00 01 01 64 02 02` z ładowarką, `… 64 02 00` bez: ostatni bajt = zasilanie USB-C, `payload[4]` = %. Przy 100% `payload[1]` = `00` także z ładowarką (ładowania poniżej 100% jeszcze nie sprawdzono). `0x25` → `00`, `0xA7` → zegar (format w DEVICE_PROTOCOL), `0x10` → `02 7a 01`. | – |
| E2 | 2026-10-25 | 1130.7 | **M0 osiągnięty.** `0xC7` → GET `content.json` po 0,25 s → GET obrazu zaraz potem. Odświeżanie (JPEG): pobranie 00:11:56, miganie 00:12:08–00:12:39, czyli ok. 12 s przygotowania i 31 s odświeżania. Brak User-Agenta, tylko `Accept: */*`, bez `Range` / `If-Modified-Since`. | – |
| E3 | 2026-10-25 | 1130.7 | PNG i JPEG działają. JPEG 13 MB działa (miganie od 11 s po pobraniu, 36 s). 1920×1080 `--raw`: skalowany na cały ekran. 1440×2560 `--raw`: wpasowany z zachowaniem proporcji, wąski pas z szarymi bokami, bez obracania. | – |
| E4 | 2026-10-25 | 1130.7 | Ekran nie obraca obrazu sam (E3). Docelowo raczej pion, z przełącznikiem orientacji w aplikacji. Wariantów `orientation` / `rotation` jeszcze nie testowano. | – |
| E5 | 2026-10-25 | 1130.7 | **1. Szachownice 1 px odtworzone 1:1, czyste farby.** 2. Gradienty: ekran sam ditheruje szumem (dyfuzja błędu), mocno przycina kolory spoza farb (cyjan → biały, magenta → czerwień, średnia szarość z fioletowym odcieniem). Kalibracja palety lampą światła dziennego: wbudowana paleta `em32dx` w `server/src/frame_server/imaging/palette.py`, teraz domyślna (czerń granatowa, żółta ciemniejsza, niebieska jaśniejsza niż w palecie domyślnej). 3. Zdjęcie (dziecko w lesie, preset `photo`): `passthrough` wygląda najlepiej; `compensate` odpada (przesycony, twarz czerwona); `dither` ma czystszy raster, ale jest wyprany; `dither` z `saturation=1.7 contrast=1.3 shadows=0.15 gamma=1.0` lepiej, nadal słabiej niż `passthrough`. **Decyzja techniczna: `dither` (piksele 1:1), ale strojenie mapowania tonów i gamutu (1.3/1.4) musi dogonić `passthrough`; do tego czasu `passthrough` jest bezpiecznym domyślnym.** | – |
| E6 | 2026-10-27 | 1130.7 | Manifest z trzema wpisami `schedule` (00:00 A, 23:38 B, 23:48 C), po jednym obrazie, wysłany przez `0xC7` z Maca. Ekran od razu pobrał **wszystkie** obrazy i pokazał A; raport `POST /content-transfer-progress` zawiera `content_id`, `device_id` (SN), `progress`, `status: Successful` dla każdego obrazu. Po `0x11 00` (standby wł., bateria) o 23:38 ekran **sam się nie obudził** (brak ruchu w sieci). Po naciśnięciu przycisku o 23:46 pokazał B, czyli wpis obowiązujący o tej godzinie, z pamięci i bez łączenia się z siecią; C o 23:48 się nie pojawiło. Krótkie naciśnięcie Tryb (następny obraz) nic nie zmieniło. | Harmonogram w manifeście działa jako „co pokazać po pobudce”, ale nie budzi ekranu. Budzenie o godzinie daje tylko API Custom App (`webapis.epaper.setScheduleWakeupTime`), patrz WAKE.md. |
| E7 | 2026-10-25 | 1130.7 | Wstępnie: po wybudzeniu przyciskiem ekran **nie** pobrał ponownie `content.json`. Test 24 h do zrobienia. | – |
| E8 | 2026-10-25 | 1130.7 | Po odłączeniu ładowarki ekran od razu zniknął z sieci (ping i MDC). WoL (network standby wł.) przez Wi-Fi nie obudził go przez 2 min; krótkie naciśnięcie przycisku budzi (miga zielona dioda z tyłu, obraz bez zmian), MDC wraca po kilku sekundach. Pomiar 24 h do zrobienia. 2026-10-29 z aplikacją Custom (0.34.0) to samo: po odpięciu brak odpowiedzi ARP z NAS-a w tej samej podsieci, WoL nie budzi, przycisk tak. Po kilkunastu sekundach UniFi znów ją pokazuje (ten sam MAC i IP, „Ch. 0 (2.4 GHz)”), ale WoL nadal nie budzi. Sen zlecony przez aplikację z czuwaniem sieci budzi się WoL, sen po odpięciu nie. | – |
| E9 | | | | |
| E10 | | | | |
| E11 | | | | |
| E12 | | | | |
| E13 | 2026-10-26 | 1130.7 | Krok 5 (WoL na 2,4 GHz): ekran **na baterii**, uśpiony, z network standby wł., zostaje połączony z Wi-Fi (UniFi go widzi). Aplikacja WoL na iPhonie w tej samej podsieci (broadcast, port 7) go budzi. Serwer nie budził przez błąd w kodzie (uvloop bez `sock_sendto`, zob. WAKE.md). Budzik `0x25` jeszcze niesprawdzony. | – |
| E13 | 2026-10-27 | 1130.7 | Kroki 1–2 z Maca (ramka 192.0.2.20 na baterii, standby wł.): **`0x25` przyjmuje tylko jeden bajt `00`–`05`**, zapis godziny zawsze NAK `01`; odczyt przed testem `00`, więc serwer nigdy nie ustawił budzika. Aplikacja Samsung E-Paper też nie ma godziny pobudki (tylko Sleep mode / Deep sleep / off, Sleep After 00:20, „sleep po aktualizacji”). **WoL na baterii działa**: z Maca (Wi-Fi, ta sama podsieć) budzi po ok. 60 s i ok. 145 s nadawania co 1 s. Po pobudce ekran sam zasypia po ok. 3 min 10 s bezczynności; po `0x11 00` znika z sieci po ok. 20 s. Aplikacja Samsunga, gdy jest otwarta, zajmuje sesję MDC. `0xCB` → `01 20` (kandydat na Sleep After). | Budzenie zegarem przez MDC niemożliwe; tryb oszczędny oprze się na WoL z długą serią albo na harmonogramie w manifeście (E6). |
| E14 | 2026-10-25 | 1130.7 | 12 plansz. **Passthrough z korektą wygrał z naszym ditherem w każdym stylu.** Wyjściowy problem: za dużo niebieskiego i zieleni w jasnych partiach. 1. Jasne partie: odbarwienie do 0.55 (rampa L 0.55–0.9) i punkt bieli 0.93 (L ≥ 0.93 → biel papieru); same ocieplenie pomagało mniej. 2. Zdjęcia: nasycenie i kontrast +5% (+10% już za dużo). 3. Malarstwo: passthrough lepszy niż nasz dither (także z poprawką jasnych), ale bez korekty za ciemny; γ 1.1 i podniesione jasne partie (`highlights` −0.15). 4. Grafika (Hokusai, Toulouse-Lautrec): jak malarstwo, plus nasycenie i kontrast +10%; nasz dither Atkinson/F-S słabszy. 5. Cz-b: nasz dither z czerni i bieli ma dobrą szarość, ale passthrough w szarościach płynniejsze przejścia i głębię; wygrał passthrough, kontrast +10%, wyostrzenie 0.9, szarość przesunięta od zieleni (OKLab a +0.012) i odrobinę chłodniej (b −0.006). 6. Ta sama korekta w kolorze: najlepiej połowa, tylko w szarych miejscach (chroma < 0.06). 7. Białe passe-partout: dolna i prawa faza zlewała się z kartonem; z sześciu linii załamania (plansza 13, wycinki 1:1) wygrała 1 px z co drugim pikselem czarnym, dookoła całego okna i na każdym kartonie. Na czarnym kartonie białe kropki były za mocne; wygrały na przemian biała i niebieska co drugi piksel (plansze 14–15, Vermeer). Wartości są w presetach (`pipeline.py`) i w `mat.py`. | – |
| E16 | 2026-10-28 | 1130.7 | Tryb Custom = SSSP URL Launcher: ramka pobiera `<url>/sssp_config.xml` i `<url>/<widgetname>.wgt`; MDC `0xC7 82 <url>` ustawia adres, `0xC7 81 01` tryb Custom i od razu instalację. Paczki z własnym podpisem, samym podpisem autora i bez podpisu: czarny ekran, sdb: `Check certificate error: Invalid certificate chain`. Z certyfikatem Samsung TV, poziom **Partner**, DUID `<DUID ramki>`: instalacja ok, wszystkie 19 metod `webapis.epaper` dostępne, `getVersion` = `1.0`. Na baterii po `goToSleep()` **ramka budzi się sama** o godzinie z `setScheduleWakeupTime` (4 pobudki, 0–11 s przed czasem), `isScheduledPlayBootReason()` = 1; aplikacja jest wtedy wznawiana, nie przeładowywana. `cancelScheduleWakeupTime` zawsze `UnknownError` 9999. Przy usypianiu launcher czasem reinstaluje i uruchamia aplikację od nowa. Strona aplikacji jest widoczna na ekranie. Noc 28.10: WoL budzi z `goToSleep()` w 2 s; pełny sen (standby OFF) też budzi budzik, ale to zimny start i aplikacja wystartowała sama 1 raz na 3 (`0xC7 81 01` ją uruchamia); bateria z `webapis.deviced`; kod ładowany z serwera działa; strona ma 1920×1080 (nie 1:1). Rano 28.10: obrazu z odtwarzacza (`0xC7 53 80`, 1:1) nie da się łączyć z aplikacją, strona zawsze go przykrywa; działa pełnokolorowy JPEG 1920×1080 w `<img>`, który ramka sama powiększa i dituje (1 px miękko, 2–4 px czysto), po `onload` trzeba szturchnąć styl, żeby e-papier się odświeżył. Wieczór 28.10: z `base_screen_resolution` = `always` w `config.xml` strona ma 2560×1440 i obraz idzie 1:1 (potwierdzone zdjęciem). | Budzik działa tylko z aplikacji Custom podpisanej certyfikatem Samsunga dla tej ramki. |
| E17 | 2026-10-30 | 1130.7 | Z logów serwera 0.36.1 (bez testu na żywo): po starcie przez MDC wysłanym 30 ms po tym, jak aplikacja dostała `sleep` (2 s przed jej `goToSleep()`), aplikacja nie odezwała się już ani razu przez 14 minut, choć ramka po WoL i przycisku odpowiadała przez MDC i potwierdziła kilkanaście startów `0xC7 82`/`81 01` (także „Uruchom aplikację ponownie”); ani jednego pobrania `app.js`, więc strona nie była ładowana od nowa. Wcześniej tej samej nocy WoL wybudził ramkę z płytkiego snu, a aplikacja wznowiona zapytała po 7 s. Hipoteza: aplikacja stoi w tle, bo nasza paczka miała `background-support="disable"` (WakeProbe z E16: `enable`), a start w chwili zasypiania zostawił ją tam na stałe. Od 0.36.2 paczka ma `enable`, serwer nie uruchamia aplikacji w chwili zasypiania, a zamrożoną instaluje od nowa w następnej wersji; plan testu wyżej. | |
| E17 | 2026-10-30 | 1130.7 | Ranek, serwer 0.37.0: ramka od 00:24 do rana w tym samym stanie (ponad 6 h; MDC odpowiada, aplikacja i launcher nie pobierają niczego: ani `/panel/next`, ani `sssp_config.xml`, ani `Frame.wgt`), więc ponowna instalacja 2.0.3 z `background-support="enable"` nie dotarła (na ramce 2.0.0). Starty przez MDC co kilka minut trzymały ją przytomną: bateria 97 % → 58 %. Krótkie naciśnięcie przycisku bez zmian. Z Maca: `0x11 02` (restart) → NAK, zdalnego restartu nie ma. Przytrzymanie przycisku 6 s wyłącza ramkę (biały ekran); krótkie naciśnięcie jej nie włączyło, przytrzymanie 3 s tak (zielona dioda miga), a launcher od razu zainstalował nową paczkę (07:17:03 UTC `sssp_config.xml` + `Frame.wgt`, aplikacja 2.0.3 zapytała o 07:19:19). Przełączenie źródła na zdrowej ramce (`0xC7 81 02` o 07:37:08, `81 01` o 07:37:42, oba ACK) nic nie robi: aplikacja pytała dalej co 20 s bez przerwy i bez `reason=start`, launcher nie pobrał `sssp_config.xml`, ekran bez zmian; nie nadaje się więc na zdalny restart. Probe 2.0.3: metadane VXT Playera to m.in. `background.rendering.support`=5000, `disable.bgtimer.throttle`=true, `prelaunch.support`=true (kandydaci do naszego config.xml). Od 0.37.1 serwer na baterii rozrzedza starty (do 1 h) i po 10 min bez odpowiedzi po reinstalacji usypia ramkę głęboko (`0xB5 00`, `0x11 00`). | |
| E17 | 2026-10-30 | 1130.7 | Test na baterii z aplikacją 2.0.3: odpięta o 07:43 UTC zasnęła od razu (ping 07:43:51, ARP znika po 5 min), serwer o 07:46 rozpoznał głęboki sen. Budzik (zapasowy, 08:00) obudził ją o 07:59:30; launcher pobrał `sssp_config.xml`, ale aplikacji sam nie uruchomił. Serwer uruchomił ją przez MDC o 08:01:03, aplikacja pobrała obraz (1,1 MB w 4,7 s) i pokazała go 08:01:20, ale ekran rysował najpierw instalator Samsunga (do ok. 08:01:30) i obraz zaczął się odświeżać ok. 08:02:30; aplikacja zasnęła 60 s po pokazaniu (08:02:20), ramka zniknęła 08:03:26 i obraz został fioletowy, nie do końca narysowany. Aplikacja nie zamarzła. Od 0.37.2 sen najwcześniej 150 s po załadowaniu strony. | |
| E17 | 2026-10-30 | 1130.7 | Serwer 0.37.2, dalej na baterii: po pobudce z budzika aplikacja sama uśpiła ramkę lekko (Wi-Fi zostaje). Obraz wysłany o 08:34 UTC: serwer obudził ramkę przez sieć bez przycisku (w sieci 08:34:45), bez instalatora; czyszczenie 08:36:00, obraz narysowany do końca w pełnych kolorach o 08:36:56 (kamera Maca), sen ok. 08:37:50. Instalator i ryzyko urwanego odświeżania dotyczą więc tylko pierwszej pobudki po głębokim śnie (po odpięciu, po przycisku). Przy okazji: `content.json` pobrany z Maca serwer wziął za ramkę opuszczającą aplikację (od 0.37.3 liczy się tylko adres ramki). | |
| E16 | 2026-11-02 | 1130.7 | Ranek, serwer 1.73.0, aplikacja 2.0.5, tryb Online na baterii: o 06:48 obudzona po restarcie serwera, aplikacja o 06:49:31 ustawiła budzik na 07:04:31 i zasnęła, potem dwie pobudki (06:50:48, 06:54:47) i dwa razy sen do 07:00 z `alarm: "already set"` (07:00 aplikacja pamiętała z wcześniej, więc nie ustawiła go znowu). Nie zadzwonił ani budzik 07:00, ani 07:04:31: **pobudka kasuje budziki ustawione przed nią** (zgodne z E16: id sprzed pobudki dają UnknownError 9999). Ramka w czuwaniu w sieci, MDC milczy, serwer próbował tylko MDC co 2 min, nowy obraz czekał. Poprawka: aplikacja zapomina budziki po każdym śnie, serwer minutę po przegapionym budziku budzi przez WoL. | – |
| E18 | 2026-11-04 | 1130.7 | Sonda odczytów (serwer 1.94.0, aplikacja 2.0.5, na zasilaczu, 05:48 UTC). Zegar strony dobry (`clock_offset_s` 0,2), ale `webapis.timer.getCurrentTime()` = **2024-01-01 09:20:57** (w E16 dawał czas lokalny), NTP wył. bez adresu, strefa Africa/Casablanca, DST wył. Każdy zapasowy budzik na zasilaczu od wielu godzin kończy się `UnknownError` (343 razy w logu): hipoteza, że budziki liczą się zegarem systemu, a ten po starcie wraca do 2024 (budzik ponad 7 dni naprzód odrzucony). Pamięć 1005 MB / wolne 484 MB, eMMC 4,93 GB / wolne 4,28 GB, CPU 0,04, czujników brak, `DEVICE_ORIENTATION` PORTRAIT_PRIMARY (menu LANDSCAPE), DISPLAY 2560×1440, build TIZEN-B2B-TRUNK2024-RoseE-LFD-RELEASE_20260620.1. Sieć: brama i DNS 192.100.3.1, MAC 28:07:08:ED:0A:F6, zabezpieczenie 3. `webapis` ma `remotepower` (`powerOn`, `powerOff`, `getPowerState`, wirtualny standby), `tvinfo`, `epavplay`, `openvpn`. `captureScreen("wgt-private-tmp")` działa (79 ms, plik `/home/owner/apps_rw/FrmFrame01/tmp/ScreenCapture.jpg`), ale `tizen.filesystem` daje `SecurityError` (brak przywileju). Przycisk i listenery baterii: brak zdarzeń (nikt nie nacisnął, bateria 100 %). | – |
| E18 | 2026-11-04 | 1130.7 | Druga sonda (serwer 1.95.0, 08:17 UTC, na zasilaczu): **budziki liczą się zegarem `webapis.timer`**, który stał na 2024-01-01 11:50 (biegnie w tempie prawdziwego, ok. 2 h 29 min od pierwszej sondy). Budzik 2 h naprzód według prawdziwej godziny: `UnknownError`; 2 h naprzód według zegara ramki: przyjęty (id 7526), odczyt ten sam, odwołany. `remotepower` (`getPowerState`, wirtualny standby, `getRemoteConfiguration`): `NotSupportedError`, więc prawdziwego wyłączenia nie ma. Pełna lista funkcji: `timer.setCurrentTime`, `setNTP`, `epaper.screenRefreshNow`, `network.add*Listener`. Po aktualizacji serwera aplikacja przeładowała stronę (nowy `code`), strona była biała, a obrazu nie narysowała ponownie (`frame.screen` w localStorage), więc ekran był biały ok. 3 min; JS stał ok. 90 s w czasie odświeżania białej strony (zapytania doszły z opóźnieniem, „-92 s” zegara to artefakt). Guziki: „następny” = `keydown` `ArrowRight` (keyCode 39) 08:24:08, Bluetooth nic nie daje stronie. Zrzut ekranu na żądanie 08:52 UTC: prośba przy najbliższym `/panel/next` (11 s), `captureScreen` 69 ms, `tizen.filesystem` `SecurityError`, odczyt przez `XMLHttpRequest` `file://` działa, 263 553 B, **640×360** (1/4 ekranu), to co narysowała strona, bez rastra Spectra 6. | – |
| E18 | 2026-11-04 | 1130.7 | Budzik na baterii (serwer 1.95.3, budziki przesunięte na zegar `webapis.timer`): zasilacz odpięty 16:12 UTC → głęboki sen bez Wi-Fi (serwer: `wifi_lost`); obraz zmieniony 16:15 czeka. Zapasowy budzik 17:30 CET: pierwsze zapytanie 16:31:04 (`sssp_config.xml`, ok. 64 s po budziku, bez wcześniejszego WoL), aplikacja uruchomiona przez MDC, 16:31:16 `shown` nowego obrazu (kamera: zmieniony do 16:33), 16:33:44 sen z czuwaniem do 07:00. Drugi budzik 18:00 CET: 16:59:26 `reason=wake` (34 s wcześniej niż zegar serwera), 2 s później znowu sen, bez rysowania. W czuwaniu na baterii ARP tak, MDC nie. Po aktualizacji serwera 1.95.3 obraz po restarcie aplikacji narysowany (zrzut 09:59); zrzut 33 s po `shown` był jeszcze cały biały. | **Budziki na baterii działają** |
| E18 | 2026-11-04 | 1130.7 | Noc na baterii (serwer 1.99.0, aplikacja 2.0.7 z ustawionym zegarem `setCurrentTime`, tryb oszczędny, zmiany co godzinę). Odpięcie 20:31:30 CET na zasilaczu: panel od razu w głębokim śnie, aplikacja nic nie zgłosiła; w trybie oszczędnym na zasilaczu nie było żadnego budzika, więc próbna zmiana 20:45 przepadła (poprawka 1.100.1: budzik na najbliższą zmianę). Zapasowy budzik 21:00 z trybu online: pobudka, aplikacja przez MDC, nowy obraz 21:01:16, sen 21:03:44 z budzikiem 23:00 (`alarm` ok). 23:00: `sssp_config.xml` 22:59:42, aplikacja milczy, start przez MDC 23:01:02, `shown` 23:01:17, sen 23:03:42 z budzikiem 00:00. 00:00: 23:59:22, MDC 00:01:04, `shown` 00:01:21, sen 00:03:45 z budzikiem 01:00. Kamera: każdy obraz pełny i czysty, mimo snu ok. 2,5 min po `shown`. Budzik z ustawionym zegarem dzwoni 20–40 s przed czasem; **launcher po zimnym starcie nie uruchamia aplikacji**, każdą zmianę ratuje start przez MDC (ok. 80 s po pobudce). Test przerwany po 00:00 na prośbę Mateusza. | **Budziki z ustawionym zegarem działają; autostart aplikacji nie** |
| E19 | 2026-11-05 | 1130.7 | Autostart aplikacji po zimnym starcie (ramka na zasilaczu, aplikacja 2.0.7, serwer 1.99.1, Mac: ping co 1 s, kamera, MDC). **Test 1** (serwer działa, Mac trzyma sesję MDC od 23:34:52 UTC): wył. przyciskiem 6 s 23:31:06, pierwsze 3 s nie włączyło (stała czerwona dioda), drugie 23:34:30 (miga zielona); ping 23:34:51, `sssp_config.xml` 23:35:14,9 (23 s po pingu), serwer mimo sesji Maca uruchomił aplikację przez MDC 23:35:15,0, `app.js` 23:35:25,5, `reason=start` 23:35:25,8: **ramka przyjmuje drugą sesję MDC**, więc blokada z Maca nie działa. Kamera: żółty 23:35:33, granatowy ekran startu Samsunga 23:36:33, biały 23:37:03. **Test 2** (kontener serwera zatrzymany 23:38:28, bez MDC z Maca): wył. 23:39:47, wł. 23:40:35, ping 23:40:37, port 1515 23:40:45; do 23:53:20 stały biały ekran, bez ekranu startu i bez `sssp_config.xml` (serwer wyłączony). Serwer wstał 23:53:19,6, uruchomił aplikację przez MDC 23:53:21,8, `app.js` 23:53:32,5, granatowy ekran startu 23:53:35–23:54:20. W obu testach ekran został biały: `/panel/next` gubił parametr `shown`, więc serwer nigdy nie wysyłał `redraw` (poprawka 1.100.2). Serwer 1.99.1 zaraz po starcie stał 1 min 44 s (23:53:33–23:55:17, po „works regrouped”), stąd fałszywe „zegar ramki −104 s”. | **Launcher sam nie uruchamia aplikacji** po zimnym starcie, z serwerem ani bez (12,5 min, dłużej niż `connectionTimeout` 300 s); start tylko przez `0xC7 81 01` (ok. 10,5 s). |
| E19b | 2026-11-05 | 1130.7 | Instalacja paczki 2.0.8 i noc na baterii (tryb oszczędny, serwer 1.100.4). Restart do instalacji 00:37:38 UTC (`rebootDevice`): ramka wstała z lokalną 2.0.7, bez pobrania `sssp_config.xml` i `Frame.wgt`. Wył./wł. przyciskiem 00:44:47–00:45:34: launcher pobrał oba 00:45:51, aplikacja sama nie wstała (`launch`: `operation/default`, `caller=org.tizen.litewebappservice`, `alarms=[]`, `boot=0`), serwer uruchomił ją przez MDC 00:47:49, obraz na e-papierze ok. 1 min po `shown`. Odpięcie zasilacza 00:56:28: ramka zasnęła od razu (ustawione tylko zapasowe budziki panelu). Noc: 01:45, 03:00 i 05:00 UTC aplikacja **wstała sama z budzika Tizena** (`app.js` ok. 50–100 s po `sssp_config.xml`, `caller` pusty, `boot=1`, „started without a start over MDC”). O 01:45 był nowy obraz i się narysował; o 03:00 i 05:00 bez nowości: `shown` zgodne, bez `redraw`, aplikacja nic nie rysowała, ekran biały rano (FrameCam 06:23). | Budzik Tizena (`tizen.alarm.add` z identyfikatorem aplikacji) uruchamia aplikację po zimnym starcie. Każdy start to nowa, biała strona: zawsze rysować (1.100.6). Restart `rebootDevice` nie instaluje nowej paczki, tylko zimny start przyciskiem. |
| E20 | 2026-11-06 | 1130.7 | Noc 5/6 na baterii z kamerą Maca (zdjęcia co 5 s, ping co 1 s, log serwera; tryb oszczędny, kontrole co godzinę). `setAutoSleepTime`: „2MIN” → `TypeMismatchError`, „3MIN” → `UnknownError`, „5MIN” działa. Pusta kontrola uśpiona przez MDC (`0xB5 00` + `0x11 00`, 1.104.1) o 2:00 CET: obraz cały 1:58:21, MDC 1:58:22, od 1:58:26 odświeżanie z zarysem ekranu ładowania, od 1:58:31 szaro-oliwkowa plama (wcześniej, 5.11 o 21:00, żółta). Pusta kontrola zostawiona ramce (1.104.5) o 3:00: 5 min 8 s z Wi-Fi, launcher pobrał `sssp_config.xml`, ekran bez jednej zmiany przez 166 zdjęć. Zmiany obrazu: start aplikacji = ekran ładowania (ok. 25 s) i potem strona; o 1:00 i 2:20 trzy odświeżenia (ekran ładowania, stary obraz, nowy), bo zegar ramki spieszył się 138 s i serwer odpowiadał `wait` do godziny zmiany; o 2:45 (zegar poprawiony) dwa, 3 min 20 s z Wi-Fi. `goToSleep()` aplikacji ani razu nie uszkodził obrazu. | Usypianie przez MDC samo uruchamia odświeżenie i je przerywa; aplikacja usypia czysto. Najkrótsze samousypianie: 5 min. |
| E20b | 2026-11-06 | 1130.7 | Ranek, serwer 1.104.8, kamera jak w E20. 9:00 CET (plan zmieniony w czasie snu): serwer uruchomił aplikację przez MDC, dwa odświeżenia (ekran ładowania 9:00:25–9:01:35, ten sam obraz do 9:02:05), sen 9:03:03, ok. 3,5 min z Wi-Fi. `autoSleep` w raportach 9:00, 9:30 i 9:45: 3MIN odrzucone, 2× `UnknownError` za każdym razem, zostaje 5MIN. Zmiany 9:30 i 9:45: aplikacja wstała sama z budzika Tizena, po dwa odświeżenia (ekran ładowania, od razu nowy obraz), 3 min 44 s i 3 min 53 s z Wi-Fi. **Test E** o 10:00 (czysta pusta kontrola, ping 9:59:22, `sssp_config.xml` 9:59:28): samo `0x11 00` (bez `0xB5`) 10:00:24 z Maca, ACK; odświeżanie od ok. 10:00:31, ramka znika z sieci 10:00:35, na ekranie blady duch obrazu z zarysem ikony ładowania, jak w E20 o 2:00. | Każde wyłączenie przez MDC przy pustej kontroli rysuje ekran launchera i urywa to rysowanie; puste kontrole zostają przy samousypianiu 5 min. |
| E20c | 2026-11-06 | 1130.7 | Wieczór, serwer 1.110.6, paczka 2.0.9 z własnym przezroczystym `tizen:launch_screen` (`ready_when="custom"`, `window.screen.show()` po wstawieniu obrazu), kamera jak w E20. Start przez MDC po pobudce (20:27 CET): odświeżenie 1 od 20:27:37 (5 s po MDC, przed `app.js` 20:27:42), granatowy ekran z kółkiem i paskiem ok. 20:27:57–20:28:42, odświeżenie 2 od 20:28:44, nowy obraz czysty 20:29:17. Start z budzika Tizena bez MDC (20:45, `caller` pusty): to samo, odświeżenie 1 od 20:45:36 (przed `app.js` 20:45:41), granatowy ekran z ikoną, odświeżenie 2 od 20:46:44, obraz czysty ok. 20:47:15. Drugie odświeżenie zawsze ok. 70 s po pierwszym, niezależnie od `shown`. | Ekran ładowania rysuje system przy każdym starcie aplikacji; własny `launch_screen` go nie zastępuje. |
| E20d | 2026-11-06 | 1130.7 | Noc 6/7, kamera Maca, tryb oszczędny na baterii. **Paczki:** 2.0.10 (wpisy VXT pod `samsung.com/tv`) i 2.0.11 (dokładna kopia wpisów VXT z `probePlayers()`: `tizen.org/metadata/settings/background.rendering.support`=5000, `use.network=false`, `screen/orientation=all`, `discardable.memory.limit=128`, `disable.bgtimer.throttle`, `prelaunch.support`): przy każdym starcie (guzik 21:19, budzik Tizena 21:30, instalacja 22:32) granatowy ekran launchera i dwa odświeżenia, pierwsze ok. 6 s przed wczytaniem `app.js`. 2.0.11 dodatkowo uruchamiała aplikację sama przy każdej pobudce (23:00, pusta kontrola: dwa odświeżenia tego samego obrazu); 2.0.12 bez tych wpisów znowu nie (00:00). VXT Player 4.1.1 i ukryty `com.samsung.ep.epd-cms-client` 0.1.1 bez wpisów; certyfikatów nie da się odczytać. **Hybryda:** przy pobudce bez aplikacji `0xC7 53 80` z Maca: ramka pobiera manifest i obraz w tej samej sekundzie, źródło zostaje `81 01`; 22:00 serwer (`left()`) uruchomił aplikację po 5 s; 00:00 (1.111.10, aplikacja zostawiona) zero odświeżeń, obraz pobrany i nie pokazany; po `81 02` (Mobile) i drugim `53 80` dalej nic (obraz już nie pobierany ponownie). Zimny start przyciskiem w Mobile przy zatrzymanym serwerze: biały ekran, odtwarzacz nic nie pokazuje z pamięci. Po starcie serwera ten od razu przywrócił Custom (`81 01`), zanim poszło `53 80`. Restart do instalacji (`rebootDevice`) tym razem zainstalował paczkę pobraną przy starcie z guzika. | Ekranu startu nie da się pominąć ani wpisami w `config.xml`, ani odtwarzaczem Samsunga przy zainstalowanej aplikacji Custom. Mateusz 2026-11-06 23:17: zostajemy przy dwóch odświeżeniach na zmianę. |
| E8 | 2026-11-03 | 1130.7 | Z logów serwera 1.92.0 (bez zaplanowanego testu): ramka na ładowarce, tryb Online, aplikacja pytała co 10 s. Aktualizacja serwera, serwer niedostępny ok. 50 s (21:56:03 ostatnie pytanie, 21:56:53 start). Aplikacja po 4 nieudanych próbach (`offline`) ustawiła budzik za 15 min i wywołała `goToSleep()` z czuwaniem sieci wł. Potem ramka **na ładowarce** nie odpowiadała na ping ani MDC (z Maca brak wpisu ARP; serwer z NAS-a dalej widział ją w ARP), w UniFi widoczna. Nie obudziły jej: budzik ponownej próby (~22:11 UTC), zapasowe budziki 22:00, 22:30 i 23:00 UTC ani magic packet z Maca o 23:07 UTC. Czyli `goToSleep()` na ładowarce daje sen jak po odpięciu (E8), z którego budzik nie budzi. Od 1.92.1 aplikacja na ładowarce nie zasypia bez serwera. | – |
| E21 | 2026-11-16 | 1130.7 | Z dziennika serwera 1.145.198 (bez zaplanowanego testu): tryb oszczędny, jedna zmiana dziennie o 21:00, bez kontroli, na baterii. Zegar ustawiony 15.11 ok. 20:52 CET; budzik ustawiony na 21:00:30 według zegara ramki zadzwonił 16.11 o 20:49:43 (launcher `sssp_config.xml`); aplikacja przy zaśnięciu 20:52:25 zgłosiła `clock` z `before_s` 654, `after_s` 0. 15.11 pobudka 20:49:41, 14.11 ok. 20:56 po ok. 7,5 h snu. | **Zegar `webapis.timer` spieszy się w głębokim śnie o ok. 0,76 %** (ok. 27 s/h, 11 min na dobę); stąd „20–40 s przed czasem” w E18. Serwer przesuwa budziki (1.145.199). |
| E22 | 2026-12-20 | 1130.7 | Z dziennika serwera 1.145.623/624 i dwóch zdjęć Mateusza (bez zaplanowanego testu): tryb oszczędny na baterii (98%), sprawdzenia co 2 h. Przy pustych sprawdzeniach o 16:00 i 18:00 CET (tylko GET `sssp_config.xml`, aplikacja nieuruchomiona) ramka sama zaczęła rysować ekran ładowania Samsunga ok. 4 min po przebudzeniu (18:04 według Mateusza) i zasnęła w jego trakcie: najpierw płaska żółć ze śladem obrazu, potem przygaszony brązowo-szary ekran z kropkami ładowania. Budziki dzwoniły 135–256 s przed czasem (7:57:xx i 13:57:45 dla 8:00 i 14:00), a serwer z granicą 2 min brał je za przycisk i uruchamiał aplikację; te przerysowania obrazu nie zaszkodziły. Uruchamianie aplikacji przy każdym sprawdzeniu zbudowane i wyłączone (sprawdzenie bez zmiany obrazu nie ma ruszać ekranu); sprawdzanie wyłączone do próby z kamerą (PLAN 3.3zzz813). Tego samego wieczoru budzik 20:00 ze starego planu zadzwonił mimo nowego planu bez sprawdzeń (budzików nie da się skasować). | zdjęcia u Mateusza (prywatne) |

## Ramka paperlesspaper OpenPaper L (od 2026-12-20)

Do sprawdzenia na urządzeniu, wyniki dopisujemy tutaj.

| Eksp. | Data | Firmware | Wynik / obserwacje | Zdjęcia |
|---|---|---|---|---|
| P1 Pierwsze pobranie: BMP 4 bit 1200 × 1600 z `/op/<token>.bmp` rysowany 1:1 (bez ponownego ditheru), czas od przycisku do obrazu | 2026-12-20 | offline 0.1.41 | Działa. Po zapisaniu Wi-Fi i adresu ramka zapytała o 16:46:58 UTC (wakeup `button`, 6548 mV na kablu, RSSI −72 dBm, `usb` true), dostała 200 i narysowała dzieło; log szeregowy: „4-bit BMP detected. Already dithered.”, „Loading Image H: 1200 W: 1600”, odświeżenie 26,7 s, potem „Server-directed wake in 47530 seconds” (serwer podał 47581). **Firmware pyta dwa razy w jednej pobudce** (dwa wpisy serwera 59 ms po sobie, przy drugiej pobudce 0,78 s, oba z nagłówkami ramki): dla adresu `http://` najpierw sprawdza przekierowanie (`getRedirect` w `main.cpp`, bez `If-None-Match`, treści i nagłówka snu nie czyta), potem pobiera obraz. Serwer traktuje pytanie do 10 s po poprzednim jako tę samą pobudkę (`TWICE`: ten sam sen, bez kolejnego stopnia „wróć później”). | |
| P2 Orientacja: ramka leżąca i stojąca, czy obraz stoi prosto przy włączonej autorotacji; kierunek ćwierć obrotu | 2026-12-20 | offline 0.1.41 | Ramka leżąca (pozioma), ustawienie „pozioma” bez obrotu: obraz stoi prosto (Mateusz 16:49 UTC: „ramka poziomo, obraz ok.”); ramka zgłasza przy tym `X-OpenPaper-Orientation: 1`. Kierunek ćwierć obrotu dla tej strony potwierdzony. Niesprawdzone: druga strona leżąca (3) i ramka stojąca (0/2). | |
| P3 Sen: czy ramka wraca o porze z `X-OpenPaper-Sleep-Seconds`, odchyłka zegara po dobie (log „clock”) | | | | |
| P4 Plansza barw: skan z kartą koloru, odczyt farb, porównanie „pola czyste” i „pola mieszane” na tym samym dziele | 2026-12-20 | offline 0.1.41 | Cztery skany planszy (22:18–22:53 UTC, serwer 1.145.624; ostatni jednym zdjęciem). Pola czyste z ostatniego: czerń (67, 56, 70), biel (179, 192, 195), żółć (197, 183, 68), czerwień (144, 45, 55), błękit (24, 85, 158), zieleń (89, 114, 111); trzy ostatnie skany zgodne co do kilku jednostek, pierwszy miał czerń (42, 8, 41). Papier jest chłodny (czerwieni o 14 % mniej niż zieleni), a czerń ma jedną dziesiątą światła bieli i lekko fioletowy odcień. **Pola mieszane (szachownica co piksel) przez aparat telefonu nie mówią, jak mieszają się farby w ditherze**: czerń z bielą wychodzi na nich na 0,5–0,6 średniej i niebieskawo, zieleń z czernią brunatno, a dopasowanie sześciu farb do wszystkich pól (`off` 0,036–0,041) dało czerń (17, 0, 52); obraz rysowany tymi farbami był żółto-brunatny z fioletowymi drzewami (Mateusz 23:01 UTC: „Obraz po kalibracji. Nie wygląda dobrze.”). **Farby czyste mieszane jak światło opisują panel dobrze**: dwa zdjęcia tego samego dzieła na ramce z kartą koloru położoną na szybie (narysowane farbami „mieszanymi” i „czystymi”), sprowadzone do barw karty i nałożone na obraz wysłany do ramki, zgadzają się z przewidywaniem część po części: dla farb czystych różnica w OKLab najwyżej 0,03 w jasności i 0,01 w barwie (niebo, korony, krzewy, woda, piasek, trawa, łódź). Mimo to obraz rysowany farbami czystymi wyglądał źle (23:12 UTC: „Nadal wygląda to źle.”): płaski, z rdzawymi koronami i szaroliliowym piaskiem. Panel pokazał dokładnie to, co serwer zamierzył; zły był zamiar: każda barwa tak, jak zmierzyłaby ją karta koloru (więc biel papieru „odbarwiana” czerwonymi kropkami, 19 % czerwieni w jasnym piasku), a czerń i biel pliku na czerń i biel panelu (korony o jasności 0,36 lądowały na 0,53 przy czerni panelu 0,36). Poprawka 3.3zzz815: farby względem papieru (`inked.seen`), najciemniejsze i najjaśniejsze miejsce obrazu jako czerń i biel panelu (`inked.span`), farby zawsze według pól czystych. Wynik na ramce: P8 (lepiej, ale zielonkawo). | zdjęcia Mateusza w wątku (nie w repo) |
| P5 Bateria: napięcie świeżych 4 × AA i spadek po tygodniu przy jednej zmianie dziennie | | | | |
| P6 Przycisk: jedno i dwa naciśnięcia, czy oba przychodzą z `X-OpenPaper-Wakeup: button` i pokazują następne dzieło; czas do obrazu (po jednym z 30 s czekania na Bluetooth) | | | | |
| P7 Wgranie firmware offline po kablu z Maca (esptool 5.7.0) | 2026-12-20 | 3.0.25 → offline 0.1.41 | ESP32-C6, 4 MB, mostek CP2102N (`/dev/cu.usbserial-210`), bez automatycznego resetu. Firmware producenta 3.0.25 wchodzi w bootloader ROM po bajcie „B” wysyłanym co 100 ms na 115200 przy starcie po jednym naciśnięciu dużego przycisku; dalej esptool z `--before no_reset --after no_reset`. Odczyt przy 460800 się zrywał, przy 115200 bezbłędny (cała pamięć ok. 7 min). Tablica partycji jak w `part.csv` producenta. Kopia: certyfikaty `0x3B0000`/`0x40000` dwa razy (zgodne, zgodne też z kopią całej pamięci), tylko na Macu Mateusza (`~/OpenPaper/backup`), nigdy w repo. Wgrane jak na stronie producenta: `0xE000` 0x2000 × 0xFF i `0x10000` `firmware_offline_epd13.bin` (1 794 176 B), tryb/częstotliwość/rozmiar „keep”; certyfikaty po wgraniu nietknięte. Po jednym naciśnięciu przycisku start z app0, „FW: offline”, ekran odświeżony. Na kablu ramka mierzy 6616 mV (nie jest to stan baterii); czujnik położenia przy starcie podał 1. | |
| P8 Obraz po 1.145.627 (farby względem papieru ramki): zdjęcia ramki w passe-partout z kartą koloru | 2026-12-21 | offline 0.1.41 | Mateusz 16:06 UTC, trzy zdjęcia „Barek przy brzegu” na ramce: „Jest lepiej. Ale na oko - nadal nie jest dobrze.” Tego dnia zeskanował nową planszę siedem razy (15:49–15:52 UTC); ostatnie cztery odczyty zgodne co do kilku jednostek, obowiązuje ostatni: czerń (52, 43, 64), biel (178, 193, 196), żółć (196, 184, 40), czerwień (145, 48, 49), błękit (22, 87, 168), zieleń (78, 110, 103). Dwa z trzech zdjęć dały się sprowadzić do barw karty (`off` 0,042 i 0,067). Nałożone na reprodukcję i porównane część po części: **panel znów pokazuje to, co serwer zamierzył** (farby czyste mieszane jak światło, jedna poprawka jasności na kanał za światło w pokoju: różnice w OKLab do 0,02 w jasności i 0,01 w barwie; udziały farb w odtworzonym rysunku zgodne z plikiem wysłanym do ramki co do 0,5 punktu). Passe-partout ramki jest w tych samych jednostkach neutralne i ok. 2,2 raza jaśniejsze od papieru panelu. **Zły był znowu zamiar**: przy farbach liczonych względem papieru każda jasna i średnia partia wychodzi o 0,01–0,02 w stronę zieleni względem oryginału (piasek: oryginał a +0,019, b +0,065, na ramce a −0,010, b +0,009, czyli chłodna biel; łódź, chmury, trawa, woda zieleńsze), bo oko porównuje papier z passe-partout i nie bierze go za biel. Dodatkowo plansza symulacji pokazana 20.12 była pomniejszana na liczbach zakodowanych, nie w świetle, więc wyszła za ciemna i w innym odcieniu niż ramka. Poprawka 3.3zzz816: barwy jak z karty koloru obok ramki, szarość między odcieniem papieru i czerni, jasne ciepłe barwy oddają część jasności za kolor (piasek: jasność 0,78 → 0,72, barwa a +0,004, b +0,027; łódź, woda, chmury i trawa w granicach 0,005 od oryginału). Czego panel nie pokaże: ciemna oliwkowa zieleń (najciemniejsza neutralna szarość ma jasność ok. 0,44, poniżej zostaje fioletowawa czerń), jasny ciepły kolor przy jasności papieru. Do sprawdzenia na ramce po aktualizacji serwera. | zdjęcia Mateusza w wątku (nie w repo) |
| P9 Obraz po 1.145.628 (barwy jak z karty koloru obok ramki): zdjęcie ramki w passe-partout z kartą koloru, wieczorem przy lampie | 2026-12-21 | offline 0.1.41 | Mateusz 21:35 UTC: „Obraz na ramce nadal zbyt żółto-zielony. Na Samsung wygląda niebo lepiej.”, 21:36: chodzi o cały obraz, nie o samo niebo. Ramka pokazywała rysunek z 1.145.628 (pobrany 21:27 UTC; udziały farb w pliku zgodne z odtworzonym rysunkiem co do 0,5 punktu: czerń 19,8 %, biel 13,3, żółć 14,7, czerwień 19,1, błękit 0,0, zieleń 33,0). Zdjęcie sprowadzone do barw karty (`off` 0,053) i nałożone na reprodukcję: **panel po raz trzeci pokazuje to, co serwer zamierzył** (barwa w OKLab do 0,005, jasność po jednej poprawce na światło do 0,02), a zamiar zgadza się z oryginałem tam, gdzie farby to umieją (łódź, woda, trawa: do 0,01 w barwie). Mimo to obraz wygląda źle. Wniosek: tego, co wygląda dobrze, nie da się wyliczyć z pomiaru średniej barwy; trzy zamiary z pomiarów (P4, P8, P9) nie trafiły. Co widać w liczbach: jedna trzecia obrazu to zielona farba (matowa, średnio jasna, więc dyfuzja błędu bierze ją także do szarości i wyrównuje czerwienią), niebo ma 25 % żółtych, 18 % czerwonych i 15 % zielonych kropek przy 38 % bieli i jasność 0,70 przy papierze 0,80, a sam papier ma ok. połowy jasności passe-partout. Wygląd Samsunga dobierał na oko (E14): jasne partie do bieli papieru i odbarwione, a jego własny raster robi szarość z czerni i bieli (E5). Poprawka 3.3zzz818: kilka sposobów rysowania i plansza próbna na samej ramce (cztery sposoby obok siebie, litery A–D), domyślnie sposób „jak dla Samsunga”. Do rozstrzygnięcia jego okiem na ramce. | zdjęcie Mateusza w wątku (nie w repo) |

