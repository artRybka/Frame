import Foundation

/// A picture the UI wants to display.
enum ImageRef: Hashable, Sendable {
    case thumb(String)  // library item id
    /// The thumbnail cut to the work inside its paper or mount, for the
    /// small cover tiles (an older server sends the whole thumbnail).
    case tile(String)
    case image(String)  // display-size original
    /// The display-size original from a sharper copy (`Item.sharper`);
    /// `version` (the copy's id) keeps it apart from the one before.
    case original(String, version: String)
    /// Simulated look on the e-paper panel, framed with `settings` (saved or
    /// still being edited); nil means the server's saved settings. `framing`
    /// tries crops not saved yet. Without `ownLook` a photo sent once is
    /// framed as the settings frame photos.
    case framePreview(String, settings: FrameSettings? = nil, framing: FramingCrops? = nil, ownLook: Bool = true)
    /// The museum's photograph of the work, whole ("Pełny kadr"), `side`
    /// px long at most; `version` keeps a cut's change apart.
    case museumPhoto(String, side: Int, version: String)
    /// The work in its frame or passe-partout ("W ramie", `Cut.framedKind`):
    /// the museum's photograph cut to the frame's outer edge and set
    /// straight, `side` px long at most; `version` keeps a cut's change apart.
    case framed(String, side: Int, version: String)
    /// The work as it is shown but for its cleaning (`Item.cleaned`): the
    /// picture as it came, for the card's comparison; `version` keeps
    /// another picture apart.
    case beforeCleaning(String, version: String)
    /// The work as it is shown, with the restorer's drawing or its colours'
    /// correction left off (`restored`, `cleaned` false): the full-screen
    /// viewer's buttons; `version` keeps another picture apart.
    /// `made`: how the work is made, for a correction nobody asked for
    /// yet (the server reads it then, `/treated?made=`).
    case treated(String, restored: Bool, cleaned: Bool, version: String, made: String? = nil)
    /// One tile of a work kept larger than its original (`FineView`);
    /// `version` is the tiles' stamp.
    case fine(String, tile: String, version: String)
    case path(String)  // server-relative path, e.g. /api/previews/<id>.png
    case url(URL)  // public URL (museum CDN)
}

/// Everything the app needs from the frame server. Implemented by the live
/// HTTP client and by an in-memory demo used before a server exists.
protocol FrameBackend: Sendable {
    var isDemo: Bool { get }

    func health() async throws -> Health
    func status(refresh: Bool) async throws -> StatusView
    func player() async throws -> PlayerView
    /// The picture on its way to the frame; polled while one is.
    func progress() async throws -> DisplayProgress
    func next() async throws
    func previous() async throws
    func hold(_ spec: HoldSpec) async throws -> PlayerView
    func releaseHold() async throws -> PlayerView

    func items(_ query: LibraryQuery) async throws -> ItemPage
    func item(id: String) async throws -> Item
    /// The work's Polish title and texts, asked for now if it has none;
    /// waits up to `wait` seconds for them.
    /// `early`: the wait ends as soon as the Polish title is written, so
    /// the card shows it before the texts.
    func polish(itemID: String, wait: Int, early: Bool) async throws -> PolishView
    /// The card opened: the server asks the model about this item ahead of
    /// everything else (keywords, Polish texts); waits up to `wait` seconds
    /// for the keywords.
    func describe(itemID: String, wait: Int) async throws -> SeenView
    /// The card opened: when the work's picture is poor, the server looks
    /// for a sharper copy in other sources; waits up to `wait` seconds.
    func sharpen(itemID: String, wait: Int) async throws -> SharperView
    /// "Popraw kadr" (the corners of the work as shown) or the paper choice.
    func setCut(itemID: String, update: CutUpdate) async throws -> Item
    /// "Cofnij kadrowanie": the museum's photograph whole, for good.
    func removeCut(itemID: String) async throws -> Item
    /// The card opened on a work whose source gathers pictures (Commons,
    /// Openverse, WikiArt): which museum it is in; waits up to `wait` seconds.
    func holder(itemID: String, wait: Int) async throws -> HolderView
    /// The card opened on a work that names no technique: what it is made
    /// with, from its record, Commons or Wikidata; waits up to `wait` seconds.
    func medium(itemID: String, wait: Int) async throws -> MediumView
    /// Whether the card may offer the work cleaned ("Zdejmij werniks",
    /// "Odżółć papier"); `made`: how the app says it is made ("oil",
    /// "paper", "opaque", `ColourRecovery.made`).
    func recovery(itemID: String, made: String) async throws -> RecoveryView
    /// What the full-screen viewer's colours button switches for this
    /// person, and for a varnish the numbers to take it off with.
    func colours(itemID: String, made: String) async throws -> ColoursView
    /// "Zdejmij werniks" / "Odżółć papier": the work shown cleaned from
    /// now on, everywhere; its colours are measured on the cleaned picture.
    func clean(itemID: String, made: String) async throws -> Item
    /// "Przywróć werniks" / "Przywróć ton papieru": the picture as it came.
    func unclean(itemID: String) async throws -> Item
    /// The work's fragments (a scroll's parts, a Commons tile set): none for most works.
    func fragments(itemID: String) async throws -> FragmentsView
    /// The work's details (pictures of a part of it): none for most works.
    func details(itemID: String) async throws -> DetailsView
    /// "Szukaj lepszej kopii": every copy of the work's picture in the
    /// sources, as they answer.
    func copies(itemID: String) async throws -> AsyncThrowingStream<CopyLine, Error>
    /// The owner's pick for the work's picture: a copy, or (the work's own
    /// id) its own picture again.
    func chooseCopy(itemID: String, copyID: String) async throws -> Item
    /// "Kreatywny restaurator": the work's small picture drawn again larger
    /// by the image model (half a minute) and kept in its place, as a copy
    /// the owner picked. A 422 "refused: …" when the model would not.
    func restore(itemID: String) async throws -> Item
    /// "Restaurator Pro": the work sent to Google's model (within a day);
    /// 429 past this person's day, 409 without Google's key.
    func restorePro(itemID: String) async throws -> ProOrder
    /// Our restorer on the phone (Mateusz 2026-11-27, `PhoneRestorer`):
    /// how the work is drawn (422 for one that is not), the picture it is
    /// drawn from (a PNG), and the drawing sent back, kept in its place.
    func restorePlan(itemID: String) async throws -> RestorePlan
    func restoreSource(itemID: String) async throws -> Data
    func restoreDrawn(itemID: String, jpeg: Data, columns: Int, rows: Int) async throws -> Item
    /// "Namaluj" (Mateusz 2026-12-15): what the sheet offers for a photo,
    /// the photo painted after a work by Google's model (some 20 s; 409
    /// without the key or past the day's limit, 422 "refused" when Google
    /// will not), and "Wersje": a painting shown ("" the photo) or deleted.
    func paintStyles(itemID: String) async throws -> PaintStyles
    func paint(itemID: String, after workID: String) async throws -> Item
    func showPainting(itemID: String, url: String) async throws -> Item
    func dropPainting(itemID: String, url: String) async throws -> Item
    /// Konfiguracja: the works waiting in Google's batches and those drawn.
    func restorer() async throws -> RestorerState
    /// The playlist's "…" → "Kreatywny restaurator": its works under
    /// 1600 px the batch would draw (`items`, about `usd`).
    func restorer(playlistID: Int) async throws -> RestorerState
    /// Those works drawn again through Google's batches (within a day).
    func restorePlaylist(id: Int) async throws -> RestorerState
    /// One spot of the picture shown now and of the copy, at the frame's
    /// scale; the most detailed one without `x` and `y`.
    func copySpot(itemID: String, copyID: String, x: Double?, y: Double?) async throws -> CopySpot
    func setFavorite(id: String, _ favorite: Bool) async throws -> Item
    /// "Ukryj dzieło" and back: a hidden work is never shown, listed or found.
    func setExcluded(id: String, _ excluded: Bool) async throws -> Item
    /// The hidden works ("Ukryte" at the end of Playlisty), the last hidden first.
    func hiddenItems() async throws -> ItemPage
    func show(itemID: String, hold: HoldSpec) async throws
    /// "Dodaj do kolejki": the work goes on the frame at the next change,
    /// before the rest of the queue (a museum work joins the library).
    func queueNext(itemID: String) async throws
    /// "Usuń z kolejki": a work added with `queueNext` is taken back, one
    /// of the playlist leaves this round.
    func dequeue(itemID: String) async throws -> PlayerView
    /// "Następne" in the order its pictures were moved to with a finger.
    func arrangeQueue(_ itemIDs: [String]) async throws -> PlayerView
    /// The work's own way on the frame (`ItemSummary.fit`); nil: as the
    /// settings say.
    func setFit(itemID: String, fit: String?) async throws
    /// "Pomiń": a picture waiting in the queue is not shown this round.
    func skip(itemID: String) async throws -> PlayerView

    /// How a picture is cropped for `orientation`, and what can be adjusted;
    /// with `automatic` the crops the server would choose, ignoring saved ones.
    func framing(itemID: String, orientation: String, automatic: Bool) async throws -> FramingView
    func saveFraming(itemID: String, orientation: String, crops: [Crop]) async throws -> FramingView
    func resetFraming(itemID: String, orientation: String) async throws -> FramingView
    /// The Multi board a preview of `itemID` with `settings` shows, for the
    /// app to draw from thumbnails (every grid, both orientations).
    func board(itemID: String, settings: FrameSettings, ownLook: Bool) async throws -> PhotoBoard

    func playlists() async throws -> [PlaylistSummary]
    func playlist(id: Int) async throws -> PlaylistDetail
    /// A page of a playlist's works after the first its detail lists, in
    /// its order (no limit to a playlist, Mateusz 2026-11-29).
    func playlistItems(id: Int, offset: Int, limit: Int) async throws -> ItemPage
    func savePlaylist(_ playlist: Playlist) async throws -> PlaylistDetail
    /// The cards in Playlisty in this order from now on (each person's own);
    /// the playlists back in it.
    func arrangePlaylists(ids: [Int]) async throws -> [PlaylistSummary]
    /// The cards' order as last put, with `AppModel.ownWorksCard` where
    /// "Kolekcja prywatna" stands (absent until it was moved).
    func playlistOrder() async throws -> [Int]
    func deletePlaylist(id: Int) async throws
    /// The order of the playlist's works, in the app and on the frame.
    func sortPlaylist(id: Int, sort: PlaylistSort) async throws -> PlaylistDetail
    func addToPlaylist(id: Int, itemIDs: [String]) async throws -> PlaylistDetail
    /// Takes one work out; a smart playlist keeps it in `rules.excludeIds`.
    func removeFromPlaylist(id: Int, itemID: String) async throws -> PlaylistDetail
    /// The person's manual playlists holding this work or another copy of it.
    func playlistsHolding(itemID: String) async throws -> [PlaylistHolding]
    func play(playlistID: Int) async throws
    /// Propozycje on the frame: the rotation without a playlist.
    func playSuggestions() async throws
    /// "Kolekcja prywatna" on the frame (the owner's own works).
    func playOwnWorks() async throws
    /// A page of "Kolekcja prywatna" in the order chosen for it, the
    /// frame's too (Mateusz 2026-12-08: "dodaj … sortowania").
    func ownWorksPage(offset: Int, limit: Int) async throws -> ItemPage
    /// The order of "Kolekcja prywatna" ("Sortuj" in its "…").
    func ownWorksSort() async throws -> PlaylistSort
    func sortOwnWorks(_ sort: PlaylistSort) async throws -> PlaylistSort
    /// Propozycje dnia of the asking person (made once a day).
    func daySuggestions() async throws -> DayPicks
    /// The next works of the asking person's Galeria (`GET /api/gallery`):
    /// their hearts, works like them and new ones, none given lately.
    func gallery(count: Int) async throws -> [RemoteItem]
    /// Works like one just looked at long (held whole, its card opened):
    /// Galeria puts them a few works further on (`GET /api/gallery/alike`).
    func galleryAlike(id: String, count: Int) async throws -> [RemoteItem]
    /// How long each work lay on Galeria's whole screen and what was done
    /// with it (`POST /api/gallery/looks`).
    func sendGalleryLooks(_ looks: [GalleryLook]) async throws
    /// The owner's joke in Galeria, as everyone's app plays it (`GET` and
    /// `PUT /api/gallery/joke`; the owner sets it).
    func galleryJoke() async throws -> GalleryJoke
    func saveGalleryJoke(_ joke: GalleryJoke) async throws -> GalleryJoke
    /// Galeria's gesture hints on or off for the household (`GET` and `PUT
    /// /api/gallery/hints`; the owner sets it).
    func galleryHints() async throws -> GalleryHints
    func saveGalleryHints(_ hints: GalleryHints) async throws -> GalleryHints
    /// How long a quick run of swipes brings Galeria's grid, for the
    /// household (`GET` and `PUT /api/gallery/pace`; the owner sets it).
    func galleryPace() async throws -> GalleryPaceSet
    func saveGalleryPace(_ pace: GalleryPaceSet) async throws -> GalleryPaceSet

    func settings() async throws -> FrameSettings
    func saveSettings(_ settings: FrameSettings) async throws -> FrameSettings

    /// Discover's rows: picked for the frame, because you like…, theme of
    /// the day.
    func suggestions() async throws -> [SuggestionRow]
    func themes() async throws -> [ArtTheme]
    func themePage(key: String, page: Int) async throws -> ArtThemePage
    /// The same from `page`, several of the theme's searches at once, each
    /// one's works as it answers, then a last line with the page that follows.
    func themeLines(key: String, page: Int) async throws -> AsyncThrowingStream<ThemeLine, Error>
    /// The work of the day (`day`: a past one, "2026-10-30"); waits up to
    /// `wait` seconds for Claude's page being written. Without `lists`: the
    /// page without the lists under its text (`DailyWork.partial`), at once:
    /// all Discover's tile needs (older servers send the whole page).
    func daily(day: String?, wait: Int, lists: Bool) async throws -> DailyWork
    /// Another work of the day for today, drawn now (Konfiguracja, the
    /// owner only); its page is asked for at once. 409: nothing else fits.
    func dailyAgain() async throws -> DailyWork.Brief
    /// Another artist of the week, drawn now (Konfiguracja, the owner
    /// only), as its card in Discover. 409: nobody else fits.
    func weekArtistAgain() async throws -> ArtTheme
    /// The work's study as far as it is; waits up to `wait` seconds for one
    /// on its way to get a step further. Without `lists`: its page without
    /// the lists under the text (`DailyWork.partial`), which the server
    /// needs a while for: the text at once, the lists asked for next.
    func study(itemID: String, wait: Int, lists: Bool) async throws -> StudyView
    /// Every work with a study, the last asked for first.
    func studies() async throws -> [StudyBrief]
    /// Asks Claude for the work's study (`again`: a new one, though there is one).
    /// `later`: for less, through Anthropic's batches ("Przygotuj na
    /// później"); a study ordered so and asked for without it is made now.
    func prepareStudy(itemID: String, again: Bool, later: Bool) async throws -> StudyView
    /// The owner's "Wykonaj ponowną analizę": the work's analysis of the
    /// composition asked for anew (minutes); the one its page shows is kept
    /// among its versions. 409: no key, or no page yet.
    func compositionAgain(itemID: String) async throws -> CompositionAgain
    /// Whether the analysis asked for anew is still being made.
    func compositionState(itemID: String) async throws -> CompositionAgain
    /// The owner's pick among the page's analyses (`DailyWork.compositionVersions`).
    func pickComposition(itemID: String, shown: Int) async throws -> CompositionAgain
    /// The owner's "Popraw detale": each of the page's details checked over
    /// its cut, a box that misses drawn anew (a minute or two). 409: no
    /// key, or no page with details yet.
    func detailsAgain(itemID: String) async throws -> DetailsAgain
    /// Whether the details' check is still on its way, and what it moved.
    func detailsState(itemID: String) async throws -> DetailsAgain
    /// The push token of the Lock Screen card following the work's study:
    /// the server pushes each step to it.
    func followStudy(itemID: String, activityToken: String, sandbox: Bool) async throws
    /// The send bar's push token: the server moves it on and ends it.
    func followSend(title: String, activityToken: String, sandbox: Bool) async throws
    /// The smart playlist made from a theme (made now if there is none);
    /// `play` also puts it on the frame.
    func themePlaylist(key: String, play: Bool) async throws -> ThemePlaylist
    /// Every style, subject, period and technique, with Polish names.
    func vocabulary() async throws -> [TermInfo]
    /// What typed words could mean: artists, terms and the words themselves;
    /// with `playlist`, counted in that playlist's works (those it has none
    /// of left out, but the words).
    func terms(_ text: String, playlist: Int?) async throws -> [TermHit]
    /// Whether Szukaj may search by how works look (`GET /api/looks`).
    func looksStatus() async throws -> LooksStatus
    /// A photograph (JPEG) to search by how it looks: the key Szukaj asks
    /// as `PlaylistRules.like`; the server keeps its numbers, not it.
    func lookPhoto(_ picture: Data) async throws -> LooksPhoto
    /// Works that look like this one ("Podobne wyglądem"), `limit` at most
    /// (60 the server's most); none while it has no numbers.
    func looksLike(itemID: String, limit: Int) async throws -> LooksAnswer
    /// What the museums have for words the catalogue does not know.
    func museumHint(_ text: String) async throws -> MuseumHint
    /// The museums' works for a search's words, artists, terms, colours and
    /// years, from the museums of `sources` (every museum when empty).
    func searchMuseums(_ rules: PlaylistRules, sources: [String], page: Int) async throws -> RemotePage
    /// The same, a page of one museum at a time as each answers (with
    /// colours, several pages of each); each museum's `next` is the page to
    /// ask it for more.
    func museumAnswers(_ rules: PlaylistRules, sources: [String], page: Int) async throws
        -> AsyncThrowingStream<MuseumAnswer, Error>

    func museums() async throws -> [Museum]
    /// Szukaj's "Muzeum": the museums of the catalogue's works, ours, and
    /// with `query` (3 letters or more) those Wikidata knows by it.
    func places(query: String) async throws -> [PlaceHit]
    /// A picture of a work in a museum with none in the catalogue.
    func placePicture(key: String) async throws -> PlacePicture
    func importArtwork(source: String, sourceID: String) async throws -> Item
    /// Adds museum works a smart playlist with `rules` would pick; returns the job id.
    func fillLibrary(rules: PlaylistRules, count: Int) async throws -> String
    func job(id: String) async throws -> JobStatus

    /// A shared iCloud album's name and number of photos; fails on a bad link.
    func checkAlbum(url: String) async throws -> AlbumCheck
    /// Syncs an album playlist with its album now; returns the job id.
    func syncAlbum(playlistID: Int) async throws -> String

    /// Adds a photo to the library without showing it (e.g. for a playlist),
    /// or with `upload.look`, a photo sent once to be shown or queued.
    func uploadPhoto(_ upload: PhotoUpload) async throws -> Item
    /// A photo sent once, shown another way.
    func setLook(itemID: String, _ look: Look) async throws -> Item
    func deleteItem(id: String) async throws
    /// "Dodaj własne dzieło": the photograph kept a day on the server.
    /// `lens`: what the camera said of its lens for it (`OwnLens`), by
    /// which the server keeps the work straight where it agrees with what
    /// was measured of that lens. `chart`: a colour chart the phone read
    /// in the sensor's light and put the photograph in the colours of
    /// (`PhoneChart.Made.told`): the server looks for none then.
    func sendOwnPhoto(_ data: Data, lens: OwnLens?, chart: Data?) async throws -> OwnIncoming
    /// The scan the phone made whole itself, the one photograph the work
    /// is made of (`finished`: `Finished` in `own_works.py`, as JSON;
    /// Mateusz 2026-12-05 13:15 UTC: "Cała obróbka na telefonie").
    func sendOwnFinished(_ data: Data, finished: Data) async throws -> OwnIncoming
    /// A file the phone made that scan of (`OwnSources`: the sensor's
    /// light, the camera's photographs, what was noted), kept by the
    /// server as it comes for the scan's making to be tested on (Mateusz
    /// 2026-12-05 17:21 UTC: "Na pewno zbieraj sobie komplet zdjęć na
    /// potrzeby testów"). `name`: `_SOURCE_FILE` in `own_works.py`.
    func sendOwnSource(token: String, name: String, _ data: Data) async throws
    /// The work found in it (Opus, a few seconds); 503 without a key. A
    /// server that leaves it to the phone (`phoneCuts`) finds none.
    func findOwnWork(token: String) async throws -> OwnIncoming
    /// What the phone found in it itself (`OwnLocalCut`), kept by the
    /// server: its merge goes by it, the work keeps its frame from it.
    /// `owner`: what he set in "Kadr" ("Dzieło / Rama"), kept over even
    /// what Opus found.
    func ownFound(token: String, corners: [[Double]]?, surround: [[Double]]?, owner: Bool) async throws
    /// A photograph of the same work from the side (the scan), and from
    /// how far to the side the phone counted it (degrees; negative: from
    /// the work's left): of several from one side the server makes the
    /// scan of the one nearest 30°.
    func sendOwnSide(token: String, _ data: Data, angle: Double?) async throws
    /// The glare taken out of the first photograph by the side ones.
    /// `trace`: what the camera noted of the scan as it went, kept with
    /// its photographs.
    func mergeOwnPhotos(token: String, outline: [[Double]]?, trace: [String: Double]) async throws -> OwnMerged
    /// The scan the phone made of its own photographs (`PhoneScan`), for
    /// the server to keep in the first photograph's place as it keeps its
    /// own: `note` what it came to (`PhoneScan.told`), `picture` the first
    /// photograph without its reflections (a JPEG; nil where nothing was
    /// taken off). Refused (422) where the server is to make it itself.
    func sendOwnScan(token: String, note: Data, picture: Data?) async throws -> OwnMerged
    /// What the server goes by to put a photograph in the colours of the
    /// colour chart it found in it (`colorchecker.tables`, some 70 kB):
    /// the phone puts its own photographs of the scan through the same
    /// before it merges them (`ScanCore.chart`). 404 where no chart was
    /// found.
    func ownChartTables(token: String) async throws -> Data
    /// "Na wprost" on "Skan gotowy": the first photograph as it was
    /// taken waits again, in the scan's stead.
    func keepOwnFirstPhoto(token: String) async throws
    /// The photograph as it waits (merged), for "Kadr", `side` px long at most.
    func ownPhoto(token: String, side: Int) async throws -> Data
    /// A work of his own at the size his photograph has it, in tiles for
    /// the full-screen viewer; no tiles for any other work.
    func fine(itemID: String) async throws -> FineView
    /// Signature, date, technique, a plain title read off the work (Sonnet).
    func ownHints(token: String, corners: [[Double]]?) async throws -> OwnHints
    func addOwnWork(_ work: NewOwnWork) async throws -> Item
    /// "Edytuj opis".
    func describeOwnWork(itemID: String, _ text: OwnDescription) async throws -> Item
    /// "Zrób zdjęcie ponownie": the new photograph, cut; the text stays.
    func retakeOwnWork(itemID: String, _ photo: OwnPhotoCut) async throws -> Item
    /// The panel's address, PIN and MAC as the server uses them.
    func panelConfig() async throws -> PanelConfig
    func savePanelConfig(_ update: PanelConfigUpdate) async throws -> PanelConfig
    /// Back to the values in frame.env or the add-on options.
    func resetPanelConfig() async throws -> PanelConfig
    /// The Frame app on the panel, and switching the panel to it or back.
    func panelApp() async throws -> PanelAppView
    func installPanelApp() async throws -> PanelAppView
    /// Renewed Samsung certificates (author.p12, distributor.p12, their
    /// password); the server signs the app with them. Another author key
    /// than the stored one is 409 unless `newAuthor`.
    func uploadPanelCertificates(_ upload: PanelCertificatesUpload) async throws -> PanelAppView
    /// The last screenshot of the frame's screen, and one asked for.
    func panelScreenshot() async throws -> PanelScreenshot
    /// A new screenshot: the frame's app takes it at its next question on
    /// the charger (`/api/device/screenshot.jpg` once `takenAt` changes).
    func askPanelScreenshot() async throws -> PanelScreenshot
    /// How much disk the library takes on the server, and its limits.
    func libraryStorage() async throws -> LibraryStorage
    /// Requests to each art source lately, and the refusals (the owner's).
    func sourceRequests() async throws -> SourceRequests
    /// The scans of three kept on the server (two weeks), newest first
    /// (the owner's): what the phone merges in its trial (`ScanTrial`).
    func keptScans() async throws -> [KeptScan]
    /// A kept scan's photograph ("first.jpg", "side1.jpg"…) as the server's
    /// merge reads it: a `.npy` file of rows × columns × RGB.
    func keptScanPixels(token: String, name: String) async throws -> Data
    /// What the phone made of a kept scan itself ("phone.npy") or noted of
    /// that ("phone.json"), to stay beside the scan on the server.
    func sendPhoneScan(token: String, name: String, _ data: Data) async throws
    /// Museum photographs cut by the phone's model (`MuseumCrop`, the
    /// owner's): whether to look at a work's photograph now.
    func phoneCropAsk(itemID: String) async throws -> PhoneCropAsk
    /// What the model found about a work's photograph; the work cut when it was sure.
    func phoneCropFound(itemID: String, _ found: PhoneCropFound) async throws -> PhoneCropResult
    /// The museum's photograph of a work, whole, `side` px long at most.
    func museumPhoto(itemID: String, side: Int) async throws -> Data
    /// "Sprawdź kadry": what the model cut and what it left to him.
    func cropReview() async throws -> CropReview
    /// "Dobrze": the model's cut is right; off the list.
    func cropFine(itemID: String) async throws -> CropReview
    /// "Cofnij": the approval taken back; the work is on the list again.
    func cropUnfine(itemID: String) async throws -> CropReview
    /// "Ucz kadrowania": catalogue photographs of `kind` (0 painting, 1
    /// drawing, 2 print) for his word.
    func cropTeach(kind: Int, limit: Int) async throws -> CropTeach
    /// His word on a photograph; nil takes it back.
    func cropTell(itemID: String, _ answer: CropTeach.Answer?) async throws -> CropTeach
    /// How many works the server has gathered, and in large pictures.
    func catalogueCounts() async throws -> CatalogueCounts
    /// The night's tasks and how each last went (the owner's).
    func nightTasks() async throws -> NightTasks
    /// The night's tasks started now (all of them for nil); 409 while a run goes on.
    func startNightTasks(_ start: NightStart) async throws -> NightTasks
    /// Stops the tasks started from the app after the current step.
    func stopNightTasks() async throws -> NightTasks
    /// The night's hours; 422 when the night is not 2 to 12 hours long.
    func setNightHours(_ hours: NightHours) async throws -> NightTasks
    /// Which of its steps a work has behind it (the owner's).
    func itemWay(id: String) async throws -> ItemWay
    /// "Przeprowadź teraz": the work through the steps it waits for, in
    /// the background; its way as it stands is the answer.
    func runItemWay(id: String) async throws -> ItemWay
    /// A limit equal to its default goes back to frame.env or the add-on options.
    func saveLibraryLimits(_ update: LibraryStorageUpdate) async throws -> LibraryStorage
    /// The further frames (ones that fetch their picture themselves,
    /// beside the main frame): none on a server that knows none.
    func extraFrames() async throws -> [ExtraFrameView]
    func extraFrame(id: String) async throws -> ExtraFrameView
    /// "Dodaj ramkę" (the owner's).
    func addExtraFrame(_ new: NewExtraFrame) async throws -> ExtraFrameView
    func updateExtraFrame(id: String, _ update: ExtraFrameUpdate) async throws -> ExtraFrameView
    func removeExtraFrame(id: String) async throws
    /// The work on an InkJoy by halves, its maker's cloud's dots and ours.
    func compareDotsOnExtraFrame(id: String, on: Bool) async throws -> ExtraFrameView
    /// His InkJoy account (the owner's): checked by a login before it is kept.
    func inkjoyAccount() async throws -> InkjoyAccount
    func saveInkjoyAccount(_ update: InkjoyAccountUpdate) async throws -> InkjoyAccount
    func deleteInkjoyAccount() async throws -> InkjoyAccount
    func inkjoyDevices() async throws -> [InkjoyDevice]
    /// A work on a further frame: at its next wake (`now`), or next in
    /// its line at its change.
    func showOnExtraFrame(id: String, itemID: String, now: Bool) async throws -> ExtraFrameView
    func unqueueOnExtraFrame(id: String, itemID: String) async throws -> ExtraFrameView
    /// The works of its line in the order they were moved to.
    func arrangeOnExtraFrame(id: String, itemIDs: [String]) async throws -> ExtraFrameView
    /// A work's own way on that frame ("fit", "fill"; nil: its settings').
    func setFitOnExtraFrame(id: String, itemID: String, fit: String?) async throws -> ExtraFrameView
    /// The next work of its line at the frame's next wake.
    func nextOnExtraFrame(id: String) async throws -> ExtraFrameView
    /// The works the further frames show soon that no phone looked at yet
    /// (`itemID`: that one alone), and where their subjects are.
    func wantedAims(itemID: String?) async throws -> [AimWanted]
    func saveAims(_ found: [AimFound]) async throws
    /// How a work is cut on a further frame's own canvas, as `framing`
    /// says it for the main frame's (`automatic`: as it would be with no
    /// cut of that frame's own; nothing changes).
    func extraFrameFraming(id: String, itemID: String, automatic: Bool) async throws -> FramingView
    /// The work's cut for frames of that one's shape kept: one crop, the
    /// part shown over the whole frame or the passe-partout's window.
    func saveExtraFrameFraming(id: String, itemID: String, crops: [Crop]) async throws -> FramingView
    func resetExtraFrameFraming(id: String, itemID: String) async throws -> FramingView
    /// The newest server image next to the running one (Synology).
    func serverUpdate() async throws -> ServerUpdate
    /// The helper looks for a new image now.
    func checkServerUpdate() async throws -> ServerUpdate
    /// The helper replaces the server's container: about a minute without a server.
    func updateServer() async throws -> ServerUpdate
    /// Claude's settings, spending and progress.
    /// Notifications on the phone: the APNs key, this phone (`device`: its token) and its kinds.
    func notifications(device: String?) async throws -> NotificationSettings
    func registerPush(token: String, _ update: PushDeviceUpdate) async throws -> NotificationSettings
    func uploadPushKey(filename: String, data: Data, device: String?) async throws -> NotificationSettings
    func deletePushKey(device: String?) async throws -> NotificationSettings
    /// A notification to this phone now; Apple's answer if it fails.
    func testPush(device: String) async throws -> PushTestResult
    func aiSettings() async throws -> AiSettings
    /// Konfiguracja's list (`AiSummary`).
    func aiSummary() async throws -> AiSummary
    func saveAiSettings(_ update: AiSettingsUpdate) async throws -> AiSettings
    /// A use of the month's rest run now for `usd`, at the full price
    /// ("Uruchom teraz"); 409 with the reason when it cannot.
    func startOnDemand(key: String, usd: Double) async throws -> AiSettings
    /// The run stops after the works it is asking about.
    func stopOnDemand(key: String) async throws -> AiSettings
    /// One task's when, number a night, amounts and mode (Zadania).
    func saveTask(key: String, update: TaskUpdate) async throws -> AiSettings
    /// "Do sprawdzenia": the gatekeeper's and the night audit's lists.
    func aiReview() async throws -> AiReview
    /// A work the gatekeeper set aside back in the catalogue, for good.
    func bringBack(itemID: String) async throws -> AiReview
    /// Off the list.
    func dismissReview(itemID: String) async throws -> AiReview
    /// "Do sprawdzenia": the corrected title, maker or date of a finding
    /// written before the audit gave them (Haiku, now).
    func suggestReviewFixes(itemID: String) async throws -> AiReview
    /// "Popraw": the value on the work (a title with its Polish title).
    func applyReviewFix(itemID: String, field: String, value: String, valuePl: String?) async throws -> AiReview
    /// One problem done elsewhere (a better copy picked).
    func dropReviewProblem(itemID: String, field: String) async throws -> AiReview
    /// "Ukryj": the work out of the catalogue and off the list.
    func hideReviewed(itemID: String) async throws -> AiReview
    /// One choice for many works of "Do sprawdzenia" at once (Mateusz
    /// 2026-12-04): `bringBack`, `dismiss` or `hide`.
    func reviewMany(_ choice: ReviewChoice, itemIDs: [String]) async throws -> AiReview
    /// "Popraw opis": the Polish texts mended by Claude, not kept yet.
    func proposePolish(itemID: String) async throws -> PolishDraft
    /// The Polish texts kept as the owner accepted or wrote them.
    func savePolish(itemID: String, draft: PolishDraft) async throws -> AiReview
    /// The server checks the key with Anthropic before keeping it.
    func saveAiKey(_ key: String) async throws -> AiSettings
    func deleteAiKey() async throws -> AiSettings
    /// The curator's notes in the old styles, a random 500 written anew
    /// (409: no key, the month's limit, an order under way, none left).
    func rewriteOldNotes() async throws -> AiSettings
    /// Google's key for the image model; the server checks it with Google
    /// before keeping it.
    func saveGeminiKey(_ key: String) async throws -> AiSettings
    func deleteGeminiKey() async throws -> AiSettings
    /// Keys of art sources; the server checks a key with its source before keeping it.
    func sourceKeys() async throws -> [SourceKey]
    func saveSourceKey(_ source: String, key: String) async throws -> [SourceKey]
    func deleteSourceKey(_ source: String) async throws -> [SourceKey]
    /// The household's Tailscale key for the app's own Tailscale node: every
    /// phone reads it, the owner sets it.
    func tailnet() async throws -> TailnetKey
    func saveTailnetKey(_ key: String) async throws -> TailnetKey
    func deleteTailnetKey() async throws -> TailnetKey
    func saveTailnetAddress(_ address: String) async throws -> TailnetKey
    /// `sleepAfter`: woken only to check its state, so on battery it goes back to light sleep.
    func wake(sleepAfter: Bool) async throws -> WakeResult
    /// The current picture to the panel again; waits until it is downloaded.
    func pushAgain() async throws -> DisplayResponse
    func sleep() async throws
    /// "Uruchom ponownie": the frame's app reboots the panel (woken for it
    /// when asleep in the network, started again when it hung).
    func restart() async throws -> WakeResult
    /// "Głęboki sen" for `hours` (1–72) with the Wi-Fi off, or with `hours`
    /// nil "Wyłącz ramkę": no alarm, only the button wakes it.
    func rest(hours: Int?) async throws -> RestResult

    func request(for image: ImageRef) -> URLRequest?

    // People (Model/People.swift; the demo's are there too).
    /// Who this phone is on the server: a member sees no Konfiguracja.
    func me() async throws -> Me
    /// "Odłącz ten telefon": this phone's own token stops working.
    func leave() async throws
    /// Konfiguracja → Domownicy (the owner's).
    func people() async throws -> People
    func invite(_ request: InviteRequest) async throws -> NewInvite
    func cancelInvite(id: String) async throws -> People
    /// "Odbierz dostęp": that phone's token stops working at once.
    func removeDevice(id: String) async throws -> People
    func removePerson(id: String) async throws -> People
    func renamePerson(id: String, name: String) async throws -> People
    func savePeopleSettings(_ settings: PeopleSettings) async throws -> People
    /// Member or guest, and studies a day (server 1.145.271).
    func setAccess(id: String, _ access: PersonAccess) async throws -> People
}

/// A choice in "Do sprawdzenia" for many works at once.
enum ReviewChoice: String, Codable, Sendable {
    case bringBack = "bring_back"
    case dismiss
    case hide
}

extension FrameBackend {
    /// `reviewMany` one work after another: a server before 1.145.534, the demo.
    func reviewOneByOne(_ choice: ReviewChoice, itemIDs: [String]) async throws -> AiReview {
        var last: AiReview?
        for id in itemIDs {
            switch choice {
            case .bringBack: last = try await bringBack(itemID: id)
            case .dismiss: last = try await dismissReview(itemID: id)
            case .hide: last = try await hideReviewed(itemID: id)
            }
        }
        if let last { return last }
        return try await aiReview()
    }
}

extension FrameBackend {
    /// What typed words could mean in the whole catalogue.
    func terms(_ text: String) async throws -> [TermHit] { try await terms(text, playlist: nil) }
}

extension FrameBackend {
    /// The work of the day with its whole page.
    func daily(day: String?, wait: Int) async throws -> DailyWork {
        try await daily(day: day, wait: wait, lists: true)
    }

    /// The work's study with its whole page.
    func study(itemID: String, wait: Int) async throws -> StudyView {
        try await study(itemID: itemID, wait: wait, lists: true)
    }
}

extension FrameBackend {
    /// Only the server keeps scans: elsewhere there is none to merge.
    func keptScans() async throws -> [KeptScan] { [] }

    func keptScanPixels(token: String, name: String) async throws -> Data {
        throw BackendError.notFound
    }

    func sendPhoneScan(token: String, name: String, _ data: Data) async throws {
        throw BackendError.notFound
    }
}

extension FrameBackend {
    func ownFound(token: String, corners: [[Double]]?, surround: [[Double]]?, owner: Bool) async throws {}
}

extension FrameBackend {
    /// Only the server's museum works are cut by the phone: elsewhere none waits.
    func phoneCropAsk(itemID: String) async throws -> PhoneCropAsk {
        PhoneCropAsk(look: false, kind: 4, model: MuseumCrop.model, picture: "", side: MuseumCrop.photoSide)
    }

    func phoneCropFound(itemID: String, _ found: PhoneCropFound) async throws -> PhoneCropResult {
        throw BackendError.notFound
    }

    func museumPhoto(itemID: String, side: Int) async throws -> Data { throw BackendError.notFound }

    /// Only the server draws on the phone's behalf: elsewhere nothing is drawn there.
    func restorePlan(itemID: String) async throws -> RestorePlan { throw BackendError.notFound }
    func restoreSource(itemID: String) async throws -> Data { throw BackendError.notFound }
    func restoreDrawn(itemID: String, jpeg: Data, columns: Int, rows: Int) async throws -> Item {
        throw BackendError.notFound
    }

    func cropReview() async throws -> CropReview { CropReview(cut: [], unsure: []) }

    func aiSummary() async throws -> AiSummary { AiSummary(try await aiSettings()) }

    func cropFine(itemID: String) async throws -> CropReview { throw BackendError.notFound }

    func cropUnfine(itemID: String) async throws -> CropReview { throw BackendError.notFound }

    func cropTeach(kind: Int, limit: Int) async throws -> CropTeach { CropTeach(works: [], told: 0) }

    func cropTell(itemID: String, _ answer: CropTeach.Answer?) async throws -> CropTeach {
        throw BackendError.notFound
    }
}

extension FrameBackend {
    /// Only the server has the photos' crops: elsewhere the sketch stays.
    func board(itemID: String, settings: FrameSettings, ownLook: Bool) async throws -> PhotoBoard {
        throw BackendError.notFound
    }

    func framing(itemID: String, orientation: String) async throws -> FramingView {
        try await framing(itemID: itemID, orientation: orientation, automatic: false)
    }
}

enum BackendError: LocalizedError {
    case http(status: Int, body: String)
    case invalidResponse
    case notFound
    /// A change sent as the app went to the background, cut short there:
    /// it may or may not have reached the server.
    case interrupted

    var errorDescription: String? {
        switch self {
        case let .http(status, body):
            let detail = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?[
                "detail"]
            return "Serwer odpowiedział \(status)" + (detail.map { ": \($0)" } ?? "")
        case .invalidResponse: return "Nieprawidłowa odpowiedź serwera"
        case .notFound: return "Nie znaleziono"
        case .interrupted: return "Przerwane, gdy aplikacja była w tle"
        }
    }
}

extension FrameBackend {
    /// The work's Polish texts, waited for whole.
    func polish(itemID: String, wait: Int) async throws -> PolishView {
        try await polish(itemID: itemID, wait: wait, early: false)
    }
}

extension FrameBackend {
    /// A photograph whose camera said nothing of its lens (one picked
    /// from Photos, the demo's).
    func sendOwnPhoto(_ data: Data) async throws -> OwnIncoming {
        try await sendOwnPhoto(data, lens: nil, chart: nil)
    }

    func sendOwnPhoto(_ data: Data, lens: OwnLens?) async throws -> OwnIncoming {
        try await sendOwnPhoto(data, lens: lens, chart: nil)
    }
}
