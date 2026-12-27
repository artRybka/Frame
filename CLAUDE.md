# Notes for Claude

Project: home art/photo frame on a Samsung EM32DX colour e-paper panel
(Spectra 6, 2560×1440). Stock firmware, controlled over MDC; the panel pulls
`content.json` + image from our server. Server = Home Assistant add-on.

- Docs are in Polish (`docs/`), code, identifiers and comments in English.
- The plan and its checkboxes live in `docs/PLAN.md`; keep them current.
  Device findings go into `docs/EXPERIMENTS.md` (results table) and
  `docs/DEVICE_PROTOCOL.md`.

## Server (`server/`, Python, uv)

```bash
cd server
uv sync
uv run pytest -q
uv run ruff check src tests && uv run ruff format --check src tests
uv run mypy src
```

- `device/` MDC client (one session at a time, ~0.3 s between commands),
  manifest builder, WoL. Tests use a fake TLS panel (`tests/fake_panel.py`).
- `imaging/` pipeline: linear light + OKLab, tone map, hull-based gamut
  mapping, numba error diffusion. The panel dithers the picture itself
  (passthrough, JPEG); only the mat and its bevels are dithered here, to
  pure inks. Dither against *perceived* ink colours, write *device*
  (nominal) colours. Spectra 6 yellow is lighter than white:
  use `Palette.white_index()` / `neutral_range()`, never "lightest ink".
  When what the scan's merging (`imaging/reflections.py`, `imaging/glare.py`)
  makes of the same photographs changes, raise `MERGING` in `own_works.py`:
  his works scanned in the last two weeks are then made again from their
  kept photographs after the update. Raise `PhoneScan.merging` in the app
  with it once the core merges the same (`tests/test_scan_core.py` holds
  the two): the phone says it with every scan, and a scan made by an app
  that says less is made again on the server after its next start.
  A work of his own is kept without its lens's bend (`imaging/lens.py`):
  only a lens that was measured (`BENDS`, by the photograph's EXIF model),
  and only when the work is added or made again. The waiting photograph
  and a scan's kept ones stay as taken: the phone shows its own copy and
  the corners are set on that (a kept scan notes `lens` and `straight`).
  The app sends the camera's own table of how its lens bent a scan's
  first photograph (`AVCameraCalibrationData`, `OwnLens`; Mateusz
  2026-11-19): the work is straightened by that where it says what
  `BENDS` says of the lens (`lens.chosen`, within `AGREES`), by the
  measured number where it does not. Of a lens not measured the table is
  noted and not gone by while `ALONE` is false: set it only once his own
  scans' log lines ("the camera's table says …") have shown the two
  agree. A work made again is straightened by what its scan noted
  (`straight`: the number or the table), never by another.
  Where the server says what the bend is (`Incoming.straight`), the phone
  takes it out itself (Mateusz 2026-11-19 09:52 UTC: "Czy tego także nie
  lepiej robić na iPhone?"): of what it shows him (`OwnPicture.straight`;
  the corners he sets on that go on as they are on the photograph taken,
  `lens.bent`: corners in `/api/own/*` are always on the photograph as
  taken) and of the scan it made (`/merged` with `straight`). Such a scan
  waits straightened (`STRAIGHT` beside it) and the work is added from it
  as it came; whatever puts a photograph as taken back in its place
  (`single`, a merge here) takes the mark away. The scan's kept
  photographs stay as taken. `lens.straight`, `moved` and `bent` are
  written a second time in the core (`core/scan/src/scan_lens.cpp`): a
  change of one is a change of the other, checked with
  `core/scan/tools/lens.py` and held by the fixture in
  `PhoneScanTests.swift` (`tests/test_scan_core.py`).
  The phone makes every scan of his whole and sends one photograph
  (Mateusz 2026-12-05 13:15 UTC: "Cała obróbka na telefonie. Na serwer
  idzie już połączone, jedno zdjęcie."; 13:46: "serwer nigdy się tym nie
  zajmuje. Wszystko robi telefon."; `OwnHere`, `OwnFinish`,
  `POST /api/own/photos` with `finished`): chart, cut, merge, the lens's
  bend (`OwnLensChoice`, `lens.py`'s numbers held by
  `tests/test_scan_core.py`), white balance (`OwnBalance.levels`, held to
  `balance.apply`) and brightness. Between its steps the pixels go as
  they are (`OwnScanFile`, `.npy`), and the finished scan is the one
  JPEG written of them, its colour whole (`PhoneScan.finished`; Mateusz
  2026-12-06: "Oglądam też skany w powiększeniu na telefonie"). The server keeps it as it came and does
  nothing to it; what the phone cannot merge goes as the one photograph.
  What the phone made a scan of (the DNG, the camera's photographs, the
  side ones, its note) follows it in the background (`OwnSources`,
  `PUT /api/own/photos/{token}/sources/{name}`) and is kept two weeks in
  `scan-sources/` for the scan's making to be tested on (Mateusz
  2026-12-05 17:21 UTC: "Na pewno zbieraj sobie komplet zdjęć na potrzeby
  testów, najwyżej potem to wyłączymy"; `GET /api/debug/own-sources`):
  the server makes nothing of them, ever. The room's light is taken out
  of a scan by the wall about the work (`imaging/evenness.py`, the truth;
  the core's `scan_even.cpp`, checked with `tools/even.py`; the app's
  `OwnEven`, its fixture and number held by `tests/test_scan_core.py`;
  Mateusz 2026-12-05 17:21 UTC): found once he has set the corners (in
  the scan of the three where there is one: reflections on a mount hide
  its light), always
  where it was found (his to turn off on the scan's page until Mateusz
  2026-12-07 21:52 UTC: "przełącznik „światło jak było/wyrownanie” - nie
  pokazuj go, zawsze wyrównane"), taken out after the three are made one
  (a work under glass loses its reflections first) and before the
  balance and the brightness. Where the work has a plain light border
  within its corners (a passe-partout: `evenness._by_border`, looked
  for up to `BORDER_STEPS` steps in, past a frame's shade or its bar,
  and on three sides where his corners cut the fourth away),
  that tells the light and the wall is not asked (his cows under glass of
  2026-12-05, whose wall lay in their deep frame's shade). Where neither
  is there the phone's lamp tells it (Mateusz 2026-12-06 10:02 UTC:
  "Spróbujmy 2"): the scan's pair, the sensor's own light from one place
  beside the work without the lamp and with its flash (`OwnPair`,
  `OwnCameraSession.lampPair`: two ProRAW photographs after the last
  side's, `pair-room.dng` and `-flash`, sent with the sources). The flash
  only adds light and lights evenly within the lens's view, so the room's
  photograph over the flash's light alone, by where the phone stood, is
  how the room's light leans across the work (`evenness.by_lamp`, the
  truth; the core's `frame_scan_even_lamp`, checked with `tools/even.py`;
  the app's `OwnPairLight`, its fixture and numbers held by
  `tests/test_scan_core.py`): a plane and never a bend, only where the
  flash adds as much as the room has (`LAMP_LEAST`) and says the light
  differs by more than it is sure of (`LAMP_WORTH`); on his cows of
  2026-12-06 it was 5–6 % off what their mount said, where nothing done
  left 16 %. The pair is to be left out where the wall told the light in
  the scan's first photograph while he walked round the work
  (`OwnAhead.light`, `spares`; Mateusz 2026-12-06 18:25 UTC: "na pewno 5
  jeżeli zadziała"): a mount's word spares none (under glass the room
  lies on it in that photograph). That light is read at once, in the
  phone's own picture and with the chart kept out by where the camera
  saw it (`OwnShots.chart`), never after the chart's colours (read
  beside the room's tracking the chart takes some 9 s, and no scan of
  1.145.562 had its light before its last side), by the model's corners
  or, where it found no work or one the camera's outline does not bear
  out, by that outline itself (`OwnAhead.reads`: in both his scans of
  1.145.563 the model gave nothing to read by, a colour chart above the
  canvas): it only says whether
  the pair is taken, and where no pair was and the scan made of the
  three tells nothing, or its wall not surely, the first photograph's
  wall is read anew by his corners (`lightFound`). The pair is spared
  only by a wall that tells the light surely
  (Mateusz 2026-12-06 20:26 UTC: "Wolę szybszy skan gdy błysk nie jest
  potrzebny"; `OwnPair.spared`): the pair showed the wall's word wrong
  on his bridge of 2026-12-06 (3.3 times by the wall, 2.15 by the flash;
  the fit has two answers by how near the canvas's shadow the ring
  begins), and a ring begun further out for every wall (`RING_NEAR`
  0.05) made up a light of 2.6 times on his still life's plain wall. So
  a wall is read twice, the second time from a ring begun `RING_OUT`
  further out (`evenness.twice` and `settled`, the truth; the app's
  `OwnEven.twice`, its numbers held by `tests/test_scan_core.py`): sure
  where the two leave the work within `RING_SURE` of each other, the
  further ring's word where they are more than `RING_DOUBT` apart, and
  a mount's word never sure. Beside a wall's
  word the pair is a second witness (`evenness.chosen`, the truth; the
  app's `OwnEven.chosen`, its number and fixture held by
  `tests/test_scan_core.py`): where the two would leave the work more
  than `APART_MOST` apart, the one that changes the scan less is gone
  by; a mount's word is not doubted. A ProRAW's numbers are not the sensor's as they stand: two
  photographs are at one measure by their times, their gains and each
  DNG's baseline exposure (−1.6 to +4.7 stops in his), and in green
  alone (red and blue are kept in each photograph's own white balance).
  The torch has a narrow beam (a third off) and is no longer taken, nor
  are the room tracking's pictures with the lamp (`OwnLamp.measures`:
  that camera makes every picture its own way). Reflections are not
  taken off by the pair: tried on his cows, it came out worse than the
  scan of the three (the pair is from the side, and the lamp's light is
  of another colour than the room's). The brightness goes from dark tones as deep as
  the phone's own photographs have them (−1, `brightness.DEEP_GREYS`)
  through the chart's own light (0) to the phone's light (1), and
  starts a third of the way to the deepest (`brightness.DEFAULT`,
  `OwnBright.middle`, `OwnBrightSlider`; Mateusz 2026-12-07 21:03 UTC,
  of a dark portrait at 0: "wyszedł zdecydowanie zbyt blady"; 21:19:
  "powinno chyba też dotknąć innych, ciemnych tonów"; 21:29, of the
  whole way: "E to za mocno. 1/3 z tego wzmocnienia."; no step of that
  scan was wrong and
  its reflections were not it: on each photograph's own chart's scale
  the hat is at 6 % of the light from the front and from the left, 9
  from the right). It started at the chart's light from 2026-12-06
  (11:47 UTC: half "wychodzi za blade, za jasne"; 12:12: his choice of
  0). The side
  photographs are the room tracking's frames, another camera's way with
  colour than the first's sensor light: the tracking's picture from the
  first's own place (`OwnArSession.same`, `merge`'s `same`) teaches the
  way from their colours to the first's (`reflections._coloured`, the
  core's `coloured`); never a side photograph itself, whose reflections
  are not the first's (tried: a veil went in as the sky's colour). A side
  photograph goes through that way in that picture's white balance,
  brought to it first by the steps of the two (`reflections._gains`, as
  `_even` does; `COLOURED_BALANCE`): the tracking's photographs are not
  always in the white balance its running picture has (his Girl with a
  Pearl of 2026-12-07: "zmieniło kolorystykę i temperaturę barwową", a
  third of the face's blue taken off as a reflection). And the camera
  finds its white balance anew at every scan (`OwnCameraSession.freed`:
  every camera put in the session, the pair's start and end): the room
  tracking holds the first photograph's on the very camera the next
  first photograph is taken with, and from 1.145.558 to 563 it stayed
  held from scan to scan (`white_locked` in a scan's note). The chart's patches in the
  sensor's light are their maker's for charts made since November 2014
  (`rawchart.REFERENCE_LAB`; his is a Calibrite Passport Photo 2; a
  chart counts while its patches come back within `rawchart.LEFT_MOST`,
  0.05 since his Girl with a Pearl of 2026-12-06 was refused at 0.027
  in a warm mixed light, where his thirty before were 0.009 to 0.017
  and nothing but a chart comes within 0.08), the
  older sRGB table (`colorchecker.REFERENCE`) is the photographs' own
  way's alone.
  A work is never photographed nearer than its lens focuses (`OwnReach`;
  Mateusz 2026-12-06 17:13 UTC: small works "wychodzą teraz nieostre"):
  the LiDAR's running depth says how far it is, the camera the least
  distance it focuses at, and near that the helper asks him back and no
  longer nearer, however small the work is in the picture; the first
  photograph waits for its camera's focus to rest. The first photograph
  takes some four seconds, and the phone moving meanwhile gives it up
  (`OwnShotStill`, by the phone's own sense of motion; Mateusz
  2026-12-07 08:34 UTC: "gdy przy pierwszym zdjęciu w trakcie licznika
  ruszę telefonem, to przerwij proces robienia skanu"): he is told and
  it is taken anew. Of several works in the picture the one about its
  middle is the work, the outline does not go to another at once when
  that one slips a look (`OwnCameraSession.kept`, `apart`), and he can
  point at the one he means (`choose`, `pointed`; the same message:
  "Teraz ramka skacze między dziełami"); the room's tracking looks for
  the work where the first photograph had it (`OwnArSession.start`'s
  `near`). Before the first photograph the found work has four corners
  drawn a little way off it, white with a dark edge and of one colour
  throughout, and steadied (`OwnOutlineShown`: only what is drawn, what
  the camera asks of him goes by what it found; Mateusz 2026-12-07
  19:03 UTC, of the whole green line: "Teraz bardzo skacze i nie
  wygląda bardzo czytelnie"; 19:25: "może mogą być odrobinę dalej od
  dzieła? Innego koloru niż zielony?"), and a found colour chart has a
  green line round its patches with a small tick on the line's corner,
  steadied the same way (`OwnChartMark`; 21:03, of a large tick on the
  chart: "mało czytelne. Trzeba jednak zaznaczyć samą kartę"). His lens
  is wide open
  at f/1.48 in every photograph: stopping it down (iOS 27's
  `lensAperture`) needs Xcode 27 on CI.
  The scan is not explained to him before his first one: an animated
  guide of its steps was built (1.145.567) and taken out again (Mateusz
  2026-12-07 19:40 UTC: "Usuń instrukcję / animacje robienia skanu.
  Rezygnujemy z niej."). Galeria's guide over the whole screen went the
  same way (22:04 UTC: "Albo zaprojektuj ją inaczej. Mniej inwazyjnie"):
  Galeria hints at a gesture in a small bubble instead (`GalleryTips`),
  only when the owner has turned the hints on (a single tap on a work
  brings the hold's; the owner's "Test podpowiedzi" plays them all). Its
  icon and the work under it move by one clock (`TipMotion`), and each
  icon ends in what its gesture gives (2026-12-08: a double tap and a hold
  were "zbyt podobne"). While a hint plays, the pages make its gesture by
  their own ways, never a move laid over them (`GalleryView.act`: scrolled
  on through the pages' UIKit scroll view, drawn back by the camera,
  pressed and shown whole, the corner's heart lit without a heart given;
  12:29: "Muszą wykonywać faktyczny ruch kart, a nie udawany"). A hint
  from an edge pours out of that edge as a black drop (`EdgeDrop`), the
  others are a black circle in the
  middle (60 pt) with their words in a capsule of its own under it
  (`TipDrip`; 2026-12-08 18:29: "a-kropla, ale tylko dla bocznych"; the
  words flowing out of the circle on a stalk, then the two as one liquid
  shape, were built and refused, 19:33: "To brzydko wygląda. … Podpis
  jednak jako osobny kształt."), coming and going by one animated
  number (`GalleryView`'s `tipOut`, `GalleryTipShown.out`; a transition
  carrying it never poured on the simulator, the hint came whole), none is given in the grid, and
  any finger on the screen takes a hint away at once (`TouchWatch`;
  17:21: "jakiekolwiek machnięcie czy stuknięcie musi zatrzymywać i
  chować podpowiedzi").
  A side photograph that did not come out (no file, a file that cannot
  be read, one that cannot be laid over the first) is left out and the
  scan is made of the first and the other (Mateusz 2026-12-07 21:52 UTC:
  "jeżeli jedno ze zdjęć bocznych nie wyjdzie, to składaj obraz z 2
  pozostałych"; `PhoneScan.read`'s `unread`, `reflections.merge`'s
  `used`): the scan's page and "Kadr" say "z dwóch zdjęć" then
  (`OwnScanResult.said`), and its note `given` and `unread`.
  What is taken off dark paint is the first photograph's own (Mateusz
  2026-12-07 22:34 UTC, of his three crosses seen from a dark room:
  "Usuwanie odblasków. Jakieś niepokojące plamki i przebarwienie.
  Sprawdź proszę i popraw zasadę działania."; the black wall shone from
  the front and the right, the left view alone told what to take off,
  and in black paint the room tracking's photograph is blocks of brown
  and violet and redder than the first: the wall came out brown and
  blotched). Where a side view is dark (`BORNE_DIM`) and the layer no
  stronger than it (`BORNE_STRONG`) the side views say only how much
  light the layer is: its shape is what goes with the first's own light
  about the place and its colour is the first's (`reflections._borne`,
  the core's `borne`), and how much rougher the first is than they are
  is said there of the place about and of no colour (`_grain`'s
  `borne`). A lamp's or a room's colour over a print behind glass is
  still the side views' to tell. And a sheen on the grain goes down to
  the dark of its furrows (`GRAIN_UNDER`), not to the one darkest pit
  about: each pit in the paint was a round blot. The side photographs
  are written with their colour whole (`PhoneScan.sides`; 22:51 UTC:
  "może skrajne boczne zdjęcia może warto robić w lepszej jakości?"):
  at 0.92 a JPEG kept one colour for sixteen pixels each way. Real
  photographs from the sides (ProRAW as the first) would have the
  room's tracking stopped and begun anew at each, some five seconds a
  side and the work to be found again: not built, his to ask for.
  Where the model finds no work "Kadr" starts with what the camera
  followed before the first photograph, brought to the work's own edges
  in the photograph taken (`imaging/outline.py`, the truth; the app's
  `OwnOutlineDock`, written a second time number for number, its
  fixture and numbers held by `tests/test_outline.py`; Mateusz
  2026-12-08 08:00 UTC: "Czy na ekranie kadru możemy jakoś poprawić
  kadrowanie dzieła? Teraz to chyba ogólny prostokąt złapany przed
  pierwszym zdjęciem?"): each side to the line the light changes most
  across all along it, the four by one kind of edge, a side with no
  edge left where it was. The model's own corners are not moved by it
  (tried on his scans: 1.6 % of the side at most, nothing won).
  A wall lit past the picture's white is read in the photograph's light
  as it was (`evenness.by_light`, `twice_by_light`, the truth; the
  core's `frame_scan_even_light`, checked with `tools/even.py`; the
  app's `PhoneChart.lit` and `OwnEven.twice(light:)`, its fixture and
  numbers held by `tests/test_scan_core.py`; Mateusz 2026-12-08 17:01
  UTC, of two scans of his Girl with a Pearl four minutes apart:
  "Sprawdź dlaczego efekt różni się kolorystycznie, który jest
  prawidłowy i co możemy z tym zrobić"; 17:23: "Spróbuj zadziałać w
  obydwu sytuacjach"). The second lay under a lamp from the left, the
  table 2.2 times lighter left of the canvas than by the chart. A
  picture's white is the chart's, a third of that wall was past it and
  told nothing (`TOP`), no field went through the rest, and the scan
  stayed 1.2 to 1.4 times too light. In the true light before a picture
  is made of it (the chart's matrix times the sensor's, nothing cut off
  at 1, kept small with the chart: `PhoneChart.Made.light`) the same
  wall is 0.063 off a field of 2.7 times, and the work evened by it
  comes within a tenth of his scans in an even light (its white collar
  a fifth). It is asked only where nothing else told the scan's light
  (`OwnWorkFlow.lightFound`, the note's `wall.raw`), of the wall alone
  (a mount is the scan's to read once its reflections are gone) and by
  the corners as on the photograph taken (that light is not
  straightened): in an even light the picture's word stays, the two
  fits lying a hair either side of `LEFT_MOST` on such a table (0.068
  in the picture, 0.080 in the light, of his scan four minutes
  before). Where even that tells nothing and the first photograph's
  wall said the light differs, the scan's page says it stayed
  (`OwnEven.left`, `OwnScanResult.unevened`, the note's `unevened`).
  Tried on that scan and not to be tried again: a field forced through
  what the picture left of the wall, the wall's light carried into the
  work (a membrane: the canvas's light is not its table's), the lamp
  (nothing sure on dark oil paint), and asking him at the camera for
  an even light from 2.5 times (built and taken back the same day: he
  wants both to work).
  The sparks a canvas's weave throws back at the camera stay in a scan:
  taking them out was built and taken out again (Mateusz 2026-12-07
  13:02 UTC: "To niepotrzebna funkcja", on his Girl with a Pearl the
  canvas does show through; and it greyed small white lettering on a
  print behind glass).
  The ways below are what older apps and his scans kept before it use.
  The merge of a scan (`imaging/reflections.py`) is written a second time
  in C++ for the phone (`core/scan`), and the phone makes his scans with
  it (`ios/…/PhoneScan.swift`, sent to `POST /api/own/photos/{token}/merged`;
  Mateusz 2026-11-19). The server's merge is the spare: a scan with no
  corners found, whatever the phone could not make or send, and his kept
  scans made again. Nothing is merged on both to be compared. A colour
  chart beside the work is read here (`imaging/colorchecker.py`), and the
  phone puts its own photographs in its colours before it merges them, by
  what `colorchecker.tables` gives it (`GET /api/own/photos/{token}/chart`,
  `core/scan/src/scan_chart.cpp`): what `_put` goes by is to be in those
  tables, and their head (`TABLES`) is raised when they change (a core
  that knows another head leaves the scan to the server).
  The Python here stays the truth. Its numbers reach the
  core through `core/scan/tools/constants.py` (`tests/test_scan_core.py`
  fails until `constants.hpp` is made again); a changed step of the merge
  is changed in the core by hand, and checked step by step on a kept scan
  with `tools/golden.py` and `tools/check` (his scans never go into the
  repo; `tools/chart.py` and `tools/chart` for the chart's colours). The
  same test holds the phone's own rules to the server's (which side
  photographs, how small, what corners; `PhoneScan`'s numbers), its
  reading of a photograph to `load_image`'s and its putting of a chart's
  colours to `colorchecker.apply`'s (a made-up file and a made-up chart
  gone through by both, `ios/FrameTests/PhoneScanTests.swift`).
  Museum photographs are cut by a model on the phone, with no Claude
  (Mateusz 2026-11-20; `AiConfig.crops_on_phone`): the app's Core ML model
  (`ios/Models/Kadr.mlpackage`, trained on the Mac) gives the masks, and
  what is made of them is `imaging/crop_model.py`, written a second time in
  the core (`core/scan/src/scan_crop.cpp`, checked with `tools/crop.py`;
  its numbers through `tools/constants.py`; the app's numbers and a fixture
  held by `tests/test_scan_core.py`). A new model is a new `MODEL` (both
  sides): its works are looked at again. A print's sheet is cut down
  round its impression where the paper is wide (`crop_model.plate`, the
  core's `frame_crop_plate`, checked with `tools/crop.py … plates`): a
  change of it raises `PLATE`, and the prints cut before are cut again
  once. A print the model left whole or unsure is cut where its paper
  bears it out (`crop_model.sheet_cut`, the app's `MuseumCrop.sheetCut`),
  and the margin is round the impression with its lettering: a cut never
  goes through anything printed or written, nor leaves the drawing's fine
  lines out (`PLATE_DRAWN`: a lithograph's one dark figure is no impression). `phone_crops.py` keeps what the phone found, the owner's list
  "Kadrowane" and the lessons for retraining. The server has the same
  weights in ONNX (`imaging/models/kadr-*.onnx`, `crop_night.py`) and
  looks with them at a new work in its group of ten (`Way.through`) and
  at one somebody just kept (`Way.now`), never at the catalogue that
  waits (Mateusz 2026-12-01: „Zrezygnujemy z kadrowania przez serwer.
  Zostawmy je jedynie dla telefonu i nowoprzychodzących dzieł w ramach
  cyklu »10«”; the night's task of 2026-11-24 is gone): a new model is
  exported there too (its name and the app's weights are held by
  `tests/test_scan_core.py`).
- Our restorer (ArtSR, `restorer.py`) runs on the phone by itself when a
  card of a small picture opens (Mateusz 2026-11-27: „Wszystko.”;
  `PhoneRestorer`, `ios/Models/ArtSR.mlpackage`): `descreen.descreened`
  before the model and `restorer.fit`, `recoloured`, `_given_back` and `_laid` after are
  written a second time in the core (`core/scan/src/scan_restore.cpp`,
  checked with `tools/restore.py`; numbers through `tools/constants.py`,
  the app's held by `tests/test_scan_core.py`): a change of one is a change
  of the other. The server keeps what the phone sends (`/restore/drawn`)
  and still draws what it is asked to (Pro, a playlist's batch). Only
  Google's drawing ("Restauracja", `SharperCopy.pro`) is marked, listed in
  "Restaurator" and switched before/after; our model's (`plain`) is shown
  as the picture was, its low-resolution mark by `SharperCopy.before`
  (Mateusz 2026-11-27).
- "Barwy" in "Podobne do" (`library/palettes.py`): works by their bars'
  palettes. A photograph's palette is made on the phone the same way
  (`ios/…/PhonePalette.swift`); `tests/test_palettes.py` holds the two
  (constants and the fixture rows in `PhonePaletteTests.swift`).
- `web/app.py` FastAPI: `/panel/*` for the panel (no auth, must never 404
  once content exists), `/api/*` for the app (Bearer token).
- The day is the frame's own (`local.today()`, by the time zone in its
  settings), never `date.today()`: the container's clock is UTC
  (`tests/test_local.py` fails on it; a test compares with `local.today()`).
- Never hand-edit `uv.lock`; use `uv add` / `uv lock`.
- The rules that decide which works are shown and which are one work are
  being made one (`docs/RULES.md`, the audit of 2026-11-11 and its plan).
  What every place answers about every kind of work is frozen in
  `tests/test_rules_matrix.py`: a change of a rule that moves a mark there
  is a change of what the owner sees, his to decide.
  Whether a work is shown (or taken on) somewhere is asked of
  `library/verdict.py`: `against(item, Place.X, asked)`, with what each
  place minds in its `MINDS` table. Never put `vocabulary`'s `is_detail`,
  `is_postal`… together anew at a call site; a new reason is a new `Why`.
  The order in which the server proposes works (Odkrywaj's themes,
  Propozycje dnia) is `library/good.py` (`Library.query(sort="good",
  seed=day)`): a changed weight there changes what he sees, too.
- Further frames (`frames/`, Mateusz 2026-12-20: an OpenPaper L beside
  the Samsung, "raczej dodatek i uzupełnienie", more of them to be
  added): each fetches its picture itself (`GET /op/<token>.bmp`, its
  maker's offline firmware) and has its own settings, line and hours
  (`ExtraFrames`, `data/frames.json`, `data/frames/<id>/`). Nothing there
  writes the main frame's state: the main frame loses nothing by them.
  Their pictures are dithered whole here (`frames/inked.py`), against the
  frame's inks as seen (read from a scan of its chart, `frames/chart.py`,
  or its maker's), written in the panel's ink codes as a 4-bit top-down
  BMP of the panel's native size: anything else the firmware dithers
  again its own way. The inks are their chart's plain fields' and mix as
  light (two photographs of his frame with a colour chart on it bore
  that out to a few hundredths, EXPERIMENTS P4; a chequer of two inks
  through a phone's camera does not, and the chart has none: Mateusz
  2026-12-20 23:30 UTC, "może warto je usunąć z tablicy próbnej i
  powiększyć (albo powielić dla uśrednienia gdy światło nie jest
  jednolite na zdjęciu testowym)"). Each ink has four fields in pairs
  across the chart's middle and the paper five (`chart._inks`): the
  light across the chart is taken out by the paper's and an ink is the
  two of its fields in the middle (`_leaning`, `_middle`). A chart of
  another layout has other markers (`MARKERS`; `OLD_MARKERS` is told
  of, never read). What a picture is aimed at is the look, not
  the measure (Mateusz 2026-12-20 23:01 UTC: "Obraz po kalibracji. Nie
  wygląda dobrze."; 23:12: "Nadal wygląda to źle."): the picture's own
  darkest and lightest parts for the panel's black and white
  (`inked.span`), and every colour as a colour chart beside the panel
  would measure it wherever its inks can mix it (`tone.map_to_inks`,
  `gamut.within`): a grey is a grey between the paper's cool tone and
  the black ink's violet one (`gamut.greys`), white is the bare paper,
  and a light colour the inks cannot mix gives some of its lightness
  up for its colour (`gamut.GIVEN`). The inks taken as beside the
  frame's own paper, as if the eye took that paper for white, were
  built (1.145.627) and taken out again (2026-12-21 16:06 UTC: "Jest
  lepiej. Ale na oko - nadal nie jest dobrze."; the frame hangs in a
  mat, its paper is a cool grey there, and everything light and middle
  came out towards green, his picture's sand a cold white). A picture
  of a dither is made smaller in light, never in its coded numbers
  (the sheet he was shown on 2026-12-20 was, and was too dark and off
  its hue). That aim did not look right either (2026-12-21 21:35 UTC,
  of 1.145.628: "Obraz na ramce nadal zbyt żółto-zielony. Na Samsung
  wygląda niebo lepiej."; 21:36: the whole picture), though his
  photograph with the colour chart had the panel showing the picture's
  own colours within 0.01: three aims were built from measures and none
  looked right, so the look is no longer guessed at. There are several
  manners (`inked.MANNERS`: what a grey is, how light the light parts
  are and how much colour they keep, which dither), a frame shows the
  work it has in four of them side by side with a letter on each,
  the manner's own on every sheet
  (`inked.trial`, `inked.LETTERED`, `ExtraFrames.show_trial`,
  `POST /api/frames/{id}/trial`; its button brings the work back), and
  the one he says looks right is kept with the frame
  (`ExtraFrame.manner`, `PATCH /api/frames/{id}`). None of that is in
  the app (Mateusz 2026-12-22 13:00 UTC, of a button for the sheet and
  a choice of the manner there: "Nie, nie dodawaj tego do aplikacji.
  Zróbmy to z mąką.", from the Mac): a sheet is put on and what he
  chose is kept through the API from his Mac, when he asks. An update that
  brings manners to try shows that sheet by itself, once, on a frame
  with no manner chosen, also in place of an earlier sheet it still
  shows (`inked.TRIAL`, `TRIAL_FIRST`). Of the first (A room, B paper,
  C pure, D warm) he said (2026-12-21 23:08 UTC): "Najlepiej wygląda
  B. Optymalne byłoby coś pomiędzy B a C", so the second is B and
  three steps from it towards C (E "fine", F "mid", G "crisp":
  `Manner.fewest` 0.25, 0.5, 0.75). Of those (13:03 UTC, his Little
  Street): "Najlepiej E albo F, ale zbyt zielono. A może masz lepszy
  pomysł na kalibrację? Np. Wrzucasz z maca wersje i na telefonie
  pokazujesz mi wzorzec." The green is the aim's own (a grey is the
  black ink and the paper mixed, and the paper is cool; B's dither
  hid some of it), so a frame has a tint found by his eye as the main
  frame's look was (E14): every colour moved by so much of OKLab's a
  and b (`inked.Tint`, `ExtraFrame.tint`, `tone.map_to_inks`), less
  and less over the lightest parts (`tone.TINT_BARE`: the bare paper
  stays bare, a warmer white would be yellow dots in it), kept apart
  from the app's sliders (`look`). A sheet's field can have a tint of
  its own ("mid:0.012,-0.01", `inked.spec`); more than four fields, or
  any with a tint, are three by three, numbered, three plain greys
  under each picture (`inked.GREYS`: a cast shows there first), and
  the pattern is shown to him in the thread beside every sheet. Of the
  first such sheet (13:56 UTC): "8? Ale w ciemnych partiach mało
  kontrastu. Nie jest idealnie."; 13:58: "Na chmurach trochę za dużo
  czerwieni. Zieleń koninie za mało niebieskiego. W czerni drzwi za
  dużo czerwonego." One tint for every tone is not it (the aim's
  green is in the middle and light greys alone, and the black ink is
  violet by itself): a tint has the dark and the light tones' shifts
  apart from the middle ones' (`Tint.dark`, `light`, `three`;
  `tone.TINT_DARK`, `HIGHLIGHT_RAMP`), and a sheet's field can have
  them ("mid:0,0/0.012,-0.008/0.006,0") and a look of its own after a
  second colon ("mid:0.012,0:-0.4,0.5,0": the frame's `look` for that
  field), so that a further round needs no release. Of the second
  (16:30 UTC): "Niebo i chmury - 8; kamienica jednak zbyt czerwona.
  Chyba lepiej wygląda na 2. Tak małe obrazki jak teraz utrudniają
  ocenę. Może po 2 na raz (w poziomie jeden obok drugiego. Na różnych
  dziełach.": a sheet can show further works under the frame's own
  (`items` of the trial's request, `FrameState.trial_with`,
  `inked.trial`'s `further`), a row a work and the ways side by side
  under one number in every row: two ways on two works is the size to
  judge by. A sheet put in place of a sheet stays until its own button
  (`ExtraFrames.answer`: the button on a sheet brings the work back
  only while no further sheet waits or is being drawn). A sheet is
  drawn on his Mac, not here (Mateusz 2026-12-22 16:50 UTC: "Po co
  wydajemy serwer co chwilę? Ograj to tak, żeby mac sam wysyłał
  obraz."): the server says how a work is drawn for the frame and
  gives its picture (`GET /api/frames/{id}/drawing/{item}`, its
  `/original`), `scripts/frame_sheet.py` makes the sheet of them with
  the code as the branch checked out there has it (`frames/given.py`,
  held to `ExtraFrames.render` by a test) and hands the panel's file
  over (`POST /api/frames/{id}/given`, `ExtraFrames.give`: shown as a
  trial drawn here is, `Drawn.given`, never drawn again here). A new
  kind of sheet, a new manner to try, is a change on the branch and
  no release: only what he chose in the end is released. A look has
  the darkest parts' lift too (`InkLook.shadows`, a field's fourth
  number, "mid::-0.2,0.35,-0.2,0.35"; 19:02 UTC, of a sheet with more
  contrast: "2, ale za ciemno w cieniach. Twarz zbyt różowa."), of
  those alone (`ToneSettings.toe`: by the preset's wider `shadows`
  the next sheet's sky went grey with them): not
  among the app's sliders, so what the app sends of a look must leave
  it as it was once a frame keeps one. Of that sheet (19:24 UTC):
  "twarz nadal jest zbyt blada, na dodatek brakuje jej rysunku
  twarzy. Np. Oczy są mdłe i giną."; 19:25: "czerwony kubrak też
  jest zbyt wybielony." A lit face went to the bare paper ("mid"
  gives no lightness up for a colour): "glow" is "mid" with a light
  colour that has colour drawn a little darker in its own colour,
  and one nearly without (a cloud) left the paper (`Manner.given`,
  `coloured`; `gamut.within`). Of two steps of that (21:41 UTC):
  "Moim zdaniem 2. Na chuście (kubraku) z przodu i twarzy brakuje
  trochę pomarańczu. W pejzażu na ścieżce także." (the nearer step,
  "hale", is gone).
  The aim had the path's orange and the frame showed a pale pink (a
  few yellow dots in the paper show less than the red ones among
  them), so a tint can turn the warm colours towards yellow by so
  much of their own colour (`Tint.warm`, a field's fourth stroke,
  ".../0.25"; `tone.WARM_AT`): a grey, a sky and a green stay; of 0.25
  and 0.5 he chose the second (22:38 UTC). His Little Street whole
  in that look (22:49 UTC): "Jest zdecydowanie zbyt pomarańczowo na
  cegle. … A może pokaż jeszcze pasy gradientów. Albo inny obraz
  testowy, wzór który pozwoli na ocenę. Wskazanie słabych punktów."
  So only the light warm colours are turned (`tone.WARM_LIGHT`: a
  brick is red ink with little paper between), and a look is judged
  on a test pattern too (`frames/pattern.py`: the colour chart's
  patches, he has the chart to hold beside the frame, and ramps;
  `frame_sheet.py --pattern`, drawn whole, `given.whole`). Of the pattern
  (23:07 UTC): "cegła nadal zbyt czerwona. Powinna być bardziej
  stonowana. Niebo - odrobinę za mało niebieskie? … [pasy] powinny się
  równiej kończyć urwanie powinno być bardziej na 10, może nawet 6%.
  Widać że żółty się dziwnie składa w połowie. [pomarańcz karty] chyba
  ma dziwne składowe. To powinien być mocny pomarańcz." Measured on
  the pattern: the orange was the paper with some red and yellow, a
  brick took the black ink's violet with the grey's tone and was a
  red, a light yellow took the paper's cyan and called for green ink,
  and everything over 0.93 was the bare paper. So a manner can draw a
  colour of much chroma down where its hue is strong
  (`Manner.strong`, `gamut.tips`, `reach`: looked for from the
  palette's own grey, the true one is not among the inks' mixes above
  the yellow ink), leave the grey's tone out of a colour (`tinged`),
  take colour from what is lifted with the panel's black (`muted`,
  `tone.map_to_inks`), and a sheet's field can change a manner's
  numbers for itself ("glow+strong=0.6+muted=1", `inked.manner`: a
  round needs no new manner, and only a manner by its name is kept
  with a frame). Of that (23:35 UTC): "2. Chyba błękit kończy się za
  wcześnie."; of a lower number for every light colour (23:50): "2
  wygląda lepiej. na bieli są kropki? Chyba powinno być czysto.
  szeleści chmur zbyt ciemne. gradient czerwony chyba za daleko
  sięga?" The paper is a pale blue itself, a light blue of little
  chroma is the paper with a few dots long before a light red is: a
  cool colour has its own number for giving its lightness up
  (`Manner.cool`, `gamut.COOL_AT`). The chart's white patch is not the
  file's white and had black dots (`white_point` 0.97 has it bare),
  and the lightest parts under the paper can be lifted alone
  (`Manner.lights`, `ToneSettings.shoulder`): a cloud's shade and a
  pale sky are one colour to the inks, lighter clouds are a sky that
  ends sooner. He then asked for a series (2026-12-23 00:02 UTC:
  "przygotuj serię slajdów z porównaniem 2 opcji. Obrazy na ramce
  poziomo, jeden obok drugiego. Tak dobierz testy i porównania żeby
  dojść do perfekcji"): `scripts/frame_series.py` draws a list of
  sheets, a question each (two ways side by side, a work whole over a
  part of it as large as the frame shows it, `given.detail`; the
  lightest tones and the greys alone, `pattern.lights`, `greys`), and
  hands each over once the frame took the one before: his button
  brings the next, and each has its number in its corner
  (`inked.trial`'s `titled`). The left is what he chose so far, the
  right one change of it. Of the first series (2026-12-23 08:16–09:04
  UTC) he kept the lighter clouds (`lights` 0.25), `white_point` 0.97,
  the middle tones with no tint, `muted` 2.4 ("zdecydowanie 2"), the
  warm turn 0.4, the shadows' lift 0.2, the dither and the saturation
  as they were, and said what is still wrong: the clouds' shades
  "zielonkawe", brick and street "zbyt czerwono/pomaranczowo", the
  pale fields "zauważalne od 4 lub 5 pola", the dark grey steps
  "ciepła/brązowa" and the light ones cool, "więcej czerni" in the
  darkest places; of the finer dither (`fewest` 0) "płynniejsza …
  ale lekko wpada w zieleń", and "z większej odległości 1 wygląda
  lepiej. Wyraźniej." Measured: the usual dither mixes a grey of
  green, red and blue dots (5–32 % green ink in the grey steps) and
  a brick of red and green, pairs that measure a grey and do not
  look one to him. So a manner can have a grey of black and white
  alone while a colour is dithered as it was (`Manner.grey`,
  `inked.shared`, `GREY_INKS`): to be chosen by his eye, as all of
  it. Of the second series (15:10 UTC) the fewest inks for every
  colour won ("opcja 2 wygrywa zdecydowanie!"), of the third (15:36)
  the step back to three quarters of the way for its finer grain. A
  pale sky and a cloud's shade lie between the green ink and the
  blue and kept green dots ("nadal zostało trochę zieleni w cieniach
  chmur"): a manner can turn the light cool colours towards blue by
  so much of their own colour (`Manner.blue`, `tone.BLUE_AT`,
  `BLUE_LIGHT`); of a half "robi się fioletowo" (red dots come with
  it), a quarter he kept. More contrast he chose on one sheet and
  took back on the next three ("chyba zbyt kontrastowo"). What the
  four series settled on is the manner "tuned" (EXPERIMENTS P16),
  with the light tones' tint and the look kept with the frame; a
  series' slide of one work in one way is that work whole
  (`frame_series.py`), looked at before it is kept. Whole works
  showed what sheets of half-size works had not (EXPERIMENTS P17;
  a look is judged on whole works, and on others than it was tuned
  on). 16:42 UTC, of a portrait and a landscape: "trochę za mało
  zieleni w tle (za ciemne tło) i kubrak za mało czerwony?", "za
  ciemno w cieniach": a dark colour is drawn a little lighter for
  its colour and a dark grey stays (`Manner.deep`, `tone.DEEP_*`),
  and a colour of much chroma is not muted with the brick
  (`spared`). 20:55, of five dark works: "dół obrazu to prawie
  ciemna plama", "Nic nie widać": a picture whose darkest tenth
  lies in the panel's lowest tones has its dark tones opened
  (`Manner.opened`, `inked.opening`, `ToneSettings.opened`): the
  dark tones alone, up to half the scale (opened over most of it,
  21:57: "homar stracił na czerwieni. Jest za blady i płaski",
  "trochę brakuje kontrastu?"), the dark tenth to `OPEN_TO` and
  never more than `OPEN_TIMES` lighter (of a portrait opened all
  the way: "2 jest zbyt jasne"), and his Little Street not at all.
  Of a boulevard in the sun "rysunku ginie w jasnych partiach":
  `given` and `strong` bring every tone of a light warm wall to one
  lightness. Drawn as light as it is, it was pale (23:10: "na
  chuście brakuje pomarańczu. Podobnie na karcie. Za blado."), so a
  colour gives of its lightness what the place about it gives, where
  it is of that place's colour (`Manner.drawn`, `gamut.within`'s
  `about`, `gamut.ABOUT`; the picture blurred goes through
  `by_rows` beside it): the wall as coloured as it was, its strokes
  as far apart as in the picture (23:38, of four sheets: "wyraźnie
  lepsza", "wygrywa"). The middle tones' tint is a +0.006 (a sea
  and its sky less green). The look found on the
  sheets is kept with the frame apart from the app's sliders
  (`ExtraFrame.grade`, `PATCH` from his Mac; `inked.both`): the
  sliders start from it and "Przywróć ustawienia domyślne" goes back
  to it, never past it. Until he chose a
  frame is drawn as the main frame's pictures are made for its own
  dither, found by his eye there (E14: light parts to the bare paper
  and muted; `inked.MANNER` "paper"). A new manner is a new name, never
  another meaning for a name a frame may have kept. `dither.coverage`
  and `covered` are the dither of the fewest inks (black, white and the
  two coloured inks a hue lies between: no green and red dots in a
  grey, coarser), a manner's to ask for (`Manner.fewest`, 1). Between
  that and the nearest ink with its error carried on (0) the shares of
  the two are mixed: the second's are measured, flat fields of every
  colour dithered once for a set of inks and the inks counted
  (`dither.habit`; no rule says what it mixes a colour of, and it is
  not quite the colour asked for: dark warm parts come out cooler, by
  up to 0.018 of OKLab in his picture). Tried and not the way between
  them: the nearest ink among the fewest alone (its error has nowhere
  to go, the colour is 0.02 off) and the inks nearest each other in
  lightness by a rule (a third of the way at most). A change of how pictures are drawn there raises
  `inked.WAY`: what a frame shows and has waiting is drawn again. A frame that asks without `X-OpenPaper-*` headers is
  somebody looking: nothing of the frame's state changes. In the app every
  frame is alike (Mateusz 2026-12-26 19:59 UTC: "Chciałbym aby wszystkie
  ramki były traktowane w ten sam sposób", his choice "A: ramki jedna pod
  drugą"): one whole block under another on "Ramka", made of the same
  parts (`Views/Now/FrameParts.swift`, `QueueRow`; `NowView` for the main
  one, `ExtraFrameModule`), all of a frame on one card of its own (his
  choice "A: jedna karta na ramkę", 23:42 UTC: `FrameCard`, the name and the
  picture on its wall, the title and its colours, the line; nothing of a
  frame lies on the page beside it; the wall and, for the frame on the
  screen, the page's glow are in its work's colours, 2026-12-27 09:48 UTC:
  `FrameLight.swift`, and "Następne" lies on a darker ground lit by the works
  that wait, `QueueShelf`, by day only a hint of them (12:56 UTC: "W trybie
  jasnym zdecydowanie bardziej stonowane"); a frame is drawn as it hangs on his
  wall, `FrameMoulding`: white, light wood with a mount or thin black, chosen on
  its page and kept by the server as `moulding`, which draws nothing by it;
  every `FramedArtwork` is told whose look it has; a tap alone crops a work
  there, and a finger moving
  up or down is the page's: no hold and no SwiftUI drag on these pictures),
  a page of its own behind the arrow by its
  name, and wherever a work is sent to the frame any of them can be chosen
  (`FramesMenu`, `FrameTarget`). A change of the one block is a change of
  the other. A frame is called by its place, never by its product
  (`FrameNames`: "Ramka 2" without one), and its pictures in the app are in
  the work's own colours (`look=own`), never in its inks'. A frame's inks are not measured in the app
  (Mateusz 2026-12-24 08:35 UTC, of its "Kalibracja farb", where the
  chart was put on the frame, photographed and the maker's inks brought
  back: "Może je usuń? Bo chyba mogą popsuć całą kalibrację."; 08:42,
  his choice on the card: out of the app altogether, for every frame):
  that page, its row in the frame's "Barwy", the camera's one
  photograph of a chart (`OwnWorkFlow`'s `chart`, built on 2026-12-20)
  and the app's three calls are gone, and the tile "Farby" on the
  frame's page only tells them. They are measured from his Mac, when a
  frame is new: the chart on the frame (`POST /api/frames/{id}/chart`),
  photographed with the colour chart beside it (a scan of his made in
  the app, read by its `item_id` and taken out of his collection then;
  or a finished photograph sent with `no_work` and read by its token,
  `OwnWorks.given`), found in the photograph by the markers in its
  corners (`chart._found`) and read (`ExtraFrames.read_inks`). A frame
  whose look was found by his eye (a manner is kept with it:
  `ExtraFrames.settled`) has that look for the inks it has: the server
  neither reads them anew nor gives them up while it is kept (409,
  which an app before this is told too), and to measure them again the
  manner is taken off first.
  A further frame shows works as the main one does (Mateusz 2026-12-26
  21:34 UTC: "Dla małych ramek daj opcje wyświetlania jak przy ramce
  Samsung (passe-partout, wypełnij i opis) dla opisu samo dzieło w całości
  + opis)"): its "Opis" is the whole work and its text and never a
  close-up (`layout._plan_work_and_text`, `LayoutSettings.close_ups`), its
  letters `extra.TEXT_SCALE` times the main frame's for their canvas, and
  a work of about the frame's shape is never made smaller for its text
  (23:44 UTC: "większe dzielo, nawet gdyby zostać miał sam tytuł i autor.
  (Ta sama zasada context ramce Samsung)"; `_nearly_its_shape`: its title
  and author in a strip a slight cut opens, or on a card on it); the
  demo's `DemoFraming.planWorkAndText` is the same plan. The app offers it
  where the server says so (`FrameView.modes`).
  A work has a cut of its own for a further frame's shape
  (Mateusz 2026-12-20 17:42 UTC: "Brakuje mi opcji kadrowania pod te
  proporcje ramki."): kept with the work by the canvas's shape
  (`frames.extra.shape`: "3x4", "4x3") beside the main frame's cuts in
  `Item.framing` and never in their place, gone by before the main
  frame's (still read where he set none), and what such a frame shows
  or has waiting of the work is drawn again (`ExtraFrames.cut`).
  `/api/frames/{id}/framing/{item}` answers as the main frame's
  `/framing` does, so the app's crop screen is the same one
  (`CropScreen` under `ExtraFrameCrop`, asked through
  `AppModel.extraCrop`); its preview is the framed picture in its own
  colours (`inked.framed`, held to `Inked.original` by a test). What a device showed goes into
  `docs/EXPERIMENTS.md` (P1…, I1…) and `docs/DEVICE_PROTOCOL.md`.
  A work over the whole of such a frame ("Wypełnij") is cut about its
  subject as Galeria's full screen cuts it (Mateusz 2026-12-25 13:04 UTC),
  which is Apple's Vision's to say: the app looks at the works the frames
  show soon while it is open (`AppModel.aimExtraFrames`, `GET/POST
  /api/frames/aims`), the server keeps the points by the canvas's shape
  and the picture they were found on (`frames/aims.py`) and draws what
  waits again, never what a frame shows. Before a phone looked, the
  server's own `imaging/interest.py` picks; his own cut goes first. The
  tiles of a frame's line are the server's (`ExtraFrames.tile`,
  `FrameView.tiles`): the app does not guess how a work lies on a frame.
  An InkJoy (Mateusz 2026-12-24: "Mam jeszcze ramkę InkJoy", 13.3")
  fetches nothing: it is a further frame whose kind is `pushed`, its line,
  hours and drawing are the others', and the server hands its picture to
  InkJoy's cloud at its hour (`frames/push.py`, `keep_sent`) and follows it
  until the frame says it is shown (`Drawn.taken_at`). What is sent is the
  drawn picture's `.png`: in its own colours, dithered by the cloud, or
  (`ExtraFrame.dots`) our dots in the inks' pure colours. Never ask such
  a frame's `answer`, wakes or button. The account is entered in the app
  alone (`frames/inkjoy.py`); its password never leaves the server but to
  InkJoy, nor is it logged. The community's own server for these frames
  (fayep/Joyous) is AGPL: none of its code goes in here.
- Museum requests go through `library/hosts.py` with the rules in
  `library/policy.py`. Search pages are kept on disk for days and survive
  releases: when you change how one museum's answers become `Item`s, raise
  its number in `library/pages.py` `READINGS` so its pages are asked again.

## iOS (`ios/`)

XcodeGen (`project.yml`); the `.xcodeproj` and `Info.plist` are generated and
git-ignored. iOS 26+, SwiftUI, `@Observable`, Liquid Glass. CI builds and tests on macOS
(`.github/workflows/ios.yml`): it is the only compile check when working
from Linux.
Screenshots are not part of CI: when a branch changes the look, dispatch
`ios-screenshots.yml` on that branch (`workflow_dispatch`, ref = branch) and
take the `screenshots` artifact (input `only`: a regex of shot names, e.g.
`^confirm-`, to capture just those).
Galeria's ways between the whole screen and the grid are looked at on film
before a release: `only: gallery-probe` (a finger on the simulator,
`FrameUITests/GalleryProbeTests.swift`; the artifact has the `.mov`, the
app's `GalleryLog` and the steps' times). The grid's tiles lie where
`GridMetrics` says and are cut as their pages are (`Fill`, `closer`): keep
the two one picture, or the way between them jumps again. A page born
under the grid starts with its tile's picture, and the point a work is cut
about is whichever of the two found one first (`GridStock.focus`). The
camera's zooms are one geometry effect ignored by layout (`Seen`): with
`scaleEffect` and `offset` the pages' scroll view took safe-area insets
while it lay near the screen's edges and was scrolled out of place. The
probe's logs trace every frame of a way (`-galleryTrace YES`): read them
beside the film, which drops frames. A work's thumbnail and full picture
are one cut: Galeria asks for both by the picture's version
(`GalleryView.thumb(of:)`, `Item.originalRef`) and drops its stock when a
work is cut down (`taken`); a page looked at never changes its picture
(`GalleryPage`'s `Recut`), and two pictures of different shapes are never
laid out as one (`arrived`). What a page looks like pressed and on
the way to the whole work is drawn from two animated numbers and nothing
else (`CardScene`, `press` and `way`; Mateusz 2026-11-28): never a task
with a wait, a state or an animation of its own for a part of it, and a
change there is looked at on film with `ios/scripts/film-jumps.py`. The point a work is cut about
(`SubjectFocus`, `subject: true`): of a subject much wider than the screen
it is the part Vision's attention map is heaviest in (`telling`), not the
middle of its box (Mateusz 2026-11-26). The simulator on CI gives one and
the same map for every picture: what Vision finds in a work is asked of
the runner's own Mac (a Swift script run with `swift`), never of a test.
`.confirmationDialog` goes on the button (or menu, or card) that asks, never
on a page or section: on iOS 26 it is a popover pointing at that view.
Polish line breaking (no "i", "w" left at a line's end, `Design/Typography.swift`):
show text with `Text(bound: value)`, also a sentence written in the code
(`Text(bound: "…")`; SwiftUI's `Text("…")` cannot be bound from one place),
and `value.bound` for a `Label`, `Button`… Never a bare `Text(value)`. Only on what is shown, never on what is
typed, edited, searched or sent. The frame's "Opis" page does the same on the
server (`imaging/breaks.py`); keep the two rule sets in step.
`ios/Vendor/Scan` (the scan's core and OpenCV, static) is built by
`scripts/build-scan.sh` like `Vendor/Tailscale`; CI keeps both in its cache
(`.github/actions/scan-core`), and building OpenCV anew takes some twenty
minutes: raise `BUILD` in `build-opencv.sh` only when its options change.
OpenCV is built there without `-ffast-math` and with `-ffp-contract=off`
(its own iOS build sets the first; with either, the phone's scan was a
level off the server's in 8% of its numbers): never take them back out.
Pages: `.paperPage()` on the ScrollView (never a bare `.background(Theme.paper)`,
`PageLayoutTests` fails on it) and `.pageWidth()` on its content. A vertical
ScrollView is only as wide as its content, so a page holding just a spinner or
an empty list was a narrow beige strip on white (`Design/Page.swift`).

## CI

Workflows run on branch pushes only (no `pull_request` trigger; a PR shows
the push checks). On `main` only `testflight` and `publish` (plus `server`)
run. `server` runs its tests in parallel (`pytest -n auto`, so a test must not
lean on another's files or timing) and skips a merge into `main` whose
`server/` is the merged branch's, already passed there.
`publish` on a non-main branch tags only `sha-<commit>`, never `latest`.

## Deployment

One image, two ways to run it (the user decides later): HA add-on on HA Green
(aarch64, `ha-addon/`) or a plain container on Synology next to HA Container
(amd64, `deploy/synology/docker-compose.yml`, image `ghcr.io/artrybka/frame`
published by `.github/workflows/publish.yml` on `main`).

## Add-on (`ha-addon/`)

Debian-based (numba has no musl wheels). `scripts/bundle-addon.sh` copies
`server/` in for local/CI builds; otherwise the Dockerfile installs from git.
Bump `version` in `ha-addon/config.yaml` and `CHANGELOG.md` on release.
