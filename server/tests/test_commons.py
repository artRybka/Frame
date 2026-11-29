from __future__ import annotations

import random

import httpx

from frame_server.library import Item, Library
from frame_server.library.commons import (
    REPAIR_STATE_KEY,
    REPAIR_VERSION,
    commons_html,
    commons_plain,
    commons_year,
    file_title,
    repair_library,
)
from frame_server.library.markup import (
    clean_title,
    commons_rendition,
    strip_artist,
    strip_language_prefix,
    strip_markup,
    tidy_title,
)
from frame_server.library.museums import Openverse, WikimediaCommons

TITLE_HTML = (
    '<div class="description mw-content-ltr pl" dir="ltr" lang="pl">'
    '<span class="language pl" title="Polish"><b>Polish: </b></span> Żniwiarka</div>'
    '<span style="display: none;">title QS:P1476,pl:"Żniwiarka"</span>'
    '<span style="display: none;">label QS:Lpl,"Żniwiarka"</span>'
)
DATE_HTML = (
    '<time class="dtstart" datetime="1879">1879</time>'
    '<div style="display: none;">date QS:P571,+1879-00-00T00:00:00Z/9</div>'
)
DESCRIPTION_HTML = (
    '<div class="description mw-content-ltr en" lang="en">'
    '<span class="language en" title="English"><b>English: </b></span>'
    "The Harvester by <a href='/wiki/Malczewski'>Jacek Malczewski</a></div>"
    '<div class="description mw-content-ltr pl" lang="pl">'
    '<span class="language pl" title="Polish"><b>Polski: </b></span>'
    "Żniwiarka, obraz Jacka Malczewskiego<br>olej na płótnie</div>"
)

# Titles from Wikidata carry an edit icon, inside the QS strings too (as Commons
# sends them, shortened).
EDIT_ICON = (
    '\xa0<span class="mw-valign-text-top noprint" typeof="mw:File/Frameless">'
    '<a href="https://www.wikidata.org/wiki/Q25714750#P1476" title="Edytuj to na Wikidanych">'
    '<img alt="Edytuj to na Wikidanych" src="https://thumb.wikimedia.org/x.svg.png?a=1&amp;b=2"'
    ' width="10" height="10" class="mw-file-element"></a></span>'
)
WIKIDATA_TITLE_HTML = (
    '<div class="fn">\n<div style="font-weight:bold;display:inline-block;">'
    '<div style="display:inline-block" dir="ltr" lang="pl">'
    f"<i>Portret Marii Stawarskiej-Golińskiej{EDIT_ICON}</i></div></div>"
    f'<div style="display: none;">title QS:P1476,pl:"Portret Marii Stawarskiej-Golińskiej'
    f'{EDIT_ICON}"</div>'
    f'<div style="display: none;">label QS:Lpl,"Portret Marii Stawarskiej-Golińskiej'
    f'{EDIT_ICON}"</div>'
    '<div style="display: none;">label QS:Len,"Portrait of Maria Stawarska-Golińska"</div></div>'
)
# What 0.17 stored for it: the QS string cut at the icon's first quote.
STORED_WIKIDATA_TITLE = "Portret Marii Stawarskiej-Golińskiej\xa0<span class="

# What older versions stored after plain tag stripping (seen in the app).
STORED_TITLE = 'Polish:  Żniwiarkatitle QS:P1476,pl:"Żniwiarka"label QS:Lpl,"Żniwiarka"'
STORED_DATE = "1879date QS:P571,+1879-00-00T00:00:00Z/9"


def test_html_values() -> None:
    assert commons_html(TITLE_HTML, title=True) == "Żniwiarka"
    # Without the QS span the visible text is used, minus the language label.
    assert commons_html(TITLE_HTML.split("<span style")[0], title=True) == "Żniwiarka"
    assert commons_html(DATE_HTML) == "1879"
    assert commons_html(DESCRIPTION_HTML) == "Żniwiarka, obraz Jacka Malczewskiego\nolej na płótnie"
    assert commons_html(DESCRIPTION_HTML, prefer=("en",)) == "The Harvester by Jacek Malczewski"
    assert commons_html("Babie lato") == "Babie lato"
    assert commons_html("Portrait &amp; study") == "Portrait & study"
    assert commons_html("") == ""


def test_wikidata_titles_lose_the_edit_icon() -> None:
    assert commons_html(WIKIDATA_TITLE_HTML, title=True) == "Portret Marii Stawarskiej-Golińskiej"
    assert commons_html(WIKIDATA_TITLE_HTML, title=True, prefer=("en",)) == (
        "Portrait of Maria Stawarska-Golińska"
    )
    assert commons_html(f"wrzesień 1927{EDIT_ICON}") == "wrzesień 1927"
    assert commons_plain(STORED_WIKIDATA_TITLE, title=True) == (
        "Portret Marii Stawarskiej-Golińskiej"
    )


def test_markup_left_in_short_fields() -> None:
    assert strip_markup("Portret <span class=") == "Portret"
    assert strip_markup("<i>Bitwa</i> pod&nbsp;Grunwaldem") == "Bitwa pod Grunwaldem"
    assert strip_markup("Rock &amp; roll") == "Rock & roll"
    # Not markup: kept.
    assert strip_markup("A < B, 1 <3") == "A < B, 1 <3"
    assert strip_markup("") == ""


def test_titles_lose_language_prefixes() -> None:
    assert strip_language_prefix("en:Night Windows") == "Night Windows"
    assert strip_language_prefix(":fr:Le Pont de l'Europe") == "Le Pont de l'Europe"
    assert strip_language_prefix("w:de:Der Wanderer") == "Der Wanderer"
    assert strip_language_prefix("zh-hant:山水") == "山水"
    assert clean_title('<a href="https://en.wikipedia.org/wiki/X">en:Night Windows</a>') == (
        "Night Windows"
    )
    # Not a language code, a space after the colon, or nothing after it: kept.
    for text in ("Op. 3: Nokturn", "re: list", "XV:Portret", "abcd:Studium", "en:", "Etiuda"):
        assert strip_language_prefix(text) == text


def test_titles_lose_the_artists_name_in_front() -> None:
    cases = {
        ("Tadeusz Makowski Szewc", "Tadeusz Makowski"): "Szewc",
        ("Tadeusz Makowski Skąpiec", "Tadeusz Makowski (1882–1932)"): "Skąpiec",
        # File names without Polish letters, the name the other way round.
        ("Jozef Chelmonski Babie lato", "Józef Chełmoński"): "Babie lato",
        ("Makowski, Tadeusz: Szewc", "Tadeusz Makowski"): "Szewc",
        ("Claude Monet - Water Lilies", "Claude Monet"): "Water Lilies",
        ("Vincent van Gogh Irises", "Vincent van Gogh"): "Irises",
        ("Canaletto – Widok Warszawy", "Canaletto"): "Widok Warszawy",
    }
    for (title, artist), want in cases.items():
        assert strip_artist(title, artist) == want
    # A one-word name without a colon or dash, a title that is only the name,
    # the name in another form or elsewhere in the title: kept.
    for title, artist in (
        ("Rembrandt Laughing", "Rembrandt"),
        ("Jan Matejko", "Jan Matejko"),
        ("Portret Tadeusza Makowskiego", "Tadeusz Makowski"),
        ("Tadeusz Kościuszko", "Tadeusz Makowski"),
        ("Szewc", "Tadeusz Makowski"),
        ("Szewc", ""),
    ):
        assert strip_artist(title, artist) == title


def test_file_names_as_titles() -> None:
    # Commons files whose Artwork template has an empty title.
    assert file_title("File:Tadeusz Makowski Szewc.jpg", "Tadeusz Makowski", 1930) == "Szewc"
    assert file_title("File:Tadeusz_Makowski_Skapiec_1932.jpg", "Tadeusz Makowski", 1932) == (
        "Skapiec"
    )
    # Only the work's own year goes.
    assert file_title("File:Jan Matejko Bitwa 1410.jpg", "Jan Matejko", 1878) == "Bitwa 1410"


def test_plain_repair() -> None:
    assert commons_plain(STORED_TITLE, title=True) == "Żniwiarka"
    assert commons_plain(STORED_DATE) == "1879"
    assert commons_plain("circa 1880date QS:P571,+1880-00-00T00:00:00Z/9,P1480,Q5727902") == (
        "circa 1880"
    )
    assert commons_plain("Polish: ŻniwiarkaEnglish: The Harvester") == "Żniwiarka"
    assert commons_plain("English: The Harvester") == "The Harvester"
    # English title only in QS: the visible text wins over a non-preferred language.
    assert commons_plain('Die Ernte title QS:P1476,de:"Die Ernte"', title=True) == "Die Ernte"
    # Ordinary text is left alone, including a language name inside a sentence.
    for text in ("Babie lato", "Inscribed in French: Adieu", "1875", "Portret żony"):
        assert commons_plain(text, title=True) == text
    assert commons_year(STORED_DATE) == 1879
    assert commons_year("date QS:P571,+1879-00-00T00:00:00Z/9") == 1879
    assert commons_year("unknown") is None


def test_wikimedia_import_cleans_markup() -> None:
    page = {
        "pageid": 7,
        "title": "File:Jacek Malczewski - Żniwiarka.jpg",
        "imageinfo": [
            {
                "url": "https://upload/full.jpg",
                "extmetadata": {
                    "ObjectName": {"value": TITLE_HTML},
                    "DateTimeOriginal": {"value": DATE_HTML},
                    "ImageDescription": {"value": DESCRIPTION_HTML},
                    "LicenseShortName": {"value": "Public domain"},
                },
            }
        ],
    }
    sent: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(request)
        return httpx.Response(200, json={"query": {"pages": {"7": page}}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = WikimediaCommons(http).search("Category:Paintings by Jacek Malczewski")
    item = items[0]
    assert item.title == "Żniwiarka" and item.date_text == "1879" and item.year == 1879
    assert item.description.startswith("Żniwiarka, obraz")
    assert sent[0].url.params["iiextmetadatalanguage"] == "pl"


def test_wikimedia_import_drops_language_prefix() -> None:
    # A Commons title written as a bare interwiki link shows its target.
    link = (
        '<a href="https://en.wikipedia.org/wiki/Night_Windows" class="extiw">en:Night Windows</a>'
    )
    page = {
        "pageid": 9,
        "title": "File:Night Windows by Edward Hopper.jpg",
        "imageinfo": [
            {
                "url": "https://upload/full.jpg",
                "extmetadata": {
                    "ObjectName": {"value": link},
                    "LicenseShortName": {"value": "Public domain"},
                },
            }
        ],
    }

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"query": {"pages": {"9": page}}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = WikimediaCommons(http).search("Category:Paintings by Edward Hopper")
    assert items[0].title == "Night Windows"


def test_wikimedia_file_without_a_title_is_named_without_the_artist() -> None:
    page = {
        "pageid": 11,
        "title": "File:Tadeusz Makowski Skapiec 1932.jpg",
        "imageinfo": [
            {
                "url": "https://upload/full.jpg",
                "extmetadata": {
                    "Artist": {"value": '<bdi><a href="/wiki/x">Tadeusz Makowski</a></bdi>'},
                    "DateTimeOriginal": {"value": "1932"},
                    "LicenseShortName": {"value": "Public domain"},
                },
            }
        ],
    }

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"query": {"pages": {"11": page}}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        item = WikimediaCommons(http).fetch("11")
    assert item is not None
    assert (item.title, item.artist, item.year) == ("Skapiec", "Tadeusz Makowski", 1932)


def test_wikimedia_unknown_author_shows_only_the_visible_name() -> None:
    """{{Unknown|author}} hides its English name next to the Polish one:
    "NieznanyUnknown author" on the tile (Mateusz 2026-11-07)."""
    page = {
        "pageid": 12,
        "title": "File:Kraków, most Krakusa, finalny widok ogólny.jpg",
        "imageinfo": [
            {
                "url": "https://upload/full.jpg",
                "width": 1500,
                "height": 574,
                "extmetadata": {
                    "Artist": {
                        "value": '<div class="fn value">\nNieznany'
                        '<span style="display: none;">Unknown author</span></div>'
                    },
                    "DateTimeOriginal": {"value": "1913"},
                    "LicenseShortName": {"value": "Public domain"},
                },
            }
        ],
    }

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"query": {"pages": {"12": page}}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = WikimediaCommons(http).search_kind("kraków", "photograph")
    assert items[0].artist == "Nieznany"


def test_glued_unknown_artists_kept_before_are_repaired(tmp_path) -> None:
    lib = Library(tmp_path / "lib.db")
    lib.upsert(Item(id="wmc:20", source="wmc", source_id="20", artist="NieznanyUnknown author"))
    lib.upsert(Item(id="wmc:21", source="wmc", source_id="21", artist="AnonimowyAnonymous"))
    lib.upsert(Item(id="wmc:22", source="wmc", source_id="22", artist="Unknown author"))
    lib.upsert(Item(id="met:20", source="met", source_id="20", artist="NieznanyUnknown author"))
    repair_library(lib)
    assert [lib.get(i).artist for i in ("wmc:20", "wmc:21", "wmc:22", "met:20")] == [
        "Nieznany",
        "Anonimowy",
        "Unknown author",
        "NieznanyUnknown author",
    ]


def test_repair_stored_items(tmp_path) -> None:
    lib = Library(tmp_path / "lib.db")
    broken = Item(
        id="wmc:7",
        source="wmc",
        source_id="7",
        title=STORED_TITLE,
        date_text=STORED_DATE,
        favorite=True,
    )
    other = Item(id="met:1", source="met", source_id="1", title="English: kept as is")
    wikidata = Item(id="wmc:8", source="wmc", source_id="8", title=STORED_WIKIDATA_TITLE)
    tagged = Item(id="europeana:1", source="europeana", source_id="1", title="<i>Pejzaż</i>")
    svg = "https://upload.wikimedia.org/wikipedia/commons/f/f1/Mondrian_SVG_kleeblatt.svg"
    drawing = Item(
        id="openverse:1",
        source="openverse",
        source_id="1",
        image_url=svg,
        thumb_url="https://api.openverse.org/v1/images/1/thumb/",
        width=610,
    )
    prefixed = Item(id="wmc:9", source="wmc", source_id="9", title="en:Night Windows")
    linked = Item(id="openverse:2", source="openverse", source_id="2", title=":fr:Le Pont")
    photo = Item(id="upload:1", source="upload", source_id="", title="pl:moja notatka")
    named = Item(
        id="wmc:10",
        source="wmc",
        source_id="10",
        title="Tadeusz Makowski Skapiec 1932",
        artist="Tadeusz Makowski",
        year=1932,
        url="https://commons.wikimedia.org/wiki/File:Tadeusz_Makowski_Skapiec_1932.jpg",
    )
    catalogued = Item(
        id="europeana:2",
        source="europeana",
        source_id="2",
        title="Jozef Chelmonski - Babie lato",
        artist="Józef Chełmoński",
    )
    selfie = Item(
        id="upload:2",
        source="upload",
        source_id="",
        title="Jan Kowalski w ogrodzie",
        artist="Jan Kowalski",
    )
    iiif = "https://www.artic.edu/iiif/2/abc/full"
    aic = Item(
        id="aic:1",
        source="aic",
        source_id="1",
        title="Snow",
        image_url=f"{iiif}/full/0/default.jpg",
        thumb_url=f"{iiif}/full/0/default.jpg",
        width=562,
    )
    # Stored at the API's widest before 2026-11-05: the download size now.
    wide = aic.model_copy(
        update={
            "id": "aic:2",
            "source_id": "2",
            "image_url": f"{iiif}/1686,/0/default.jpg",
            "thumb_url": f"{iiif}/843,/0/default.jpg",
            "width": 2975,
            "height": 2250,
        }
    )
    scan = "https://gallerycollections.courtauld.ac.uk/iiif/3/134252"
    small = Item(
        id="courtauld:p-1966-gp-264-2",
        source="courtauld",
        source_id="p-1966-gp-264-2",
        image_url=f"{scan}/full/!2560,2560/0/default.jpg",
        width=1797,
        height=1564,
    )
    large = small.model_copy(update={"id": "courtauld:p-1", "source_id": "p-1", "width": 7506})
    items = (
        *(broken, other, wikidata, tagged, drawing, prefixed, linked, photo, named, catalogued),
        *(aic, wide, small, large),
    )
    for item in (*items, selfie):
        lib.upsert(item)

    assert repair_library(lib) == 11
    assert lib.get(small.id).image_url == f"{scan}/full/max/0/default.jpg"
    assert lib.get(large.id).image_url == large.image_url
    assert lib.get("aic:1").image_url == f"{iiif}/400,/0/default.jpg"
    assert lib.get("aic:1").thumb_url == f"{iiif}/400,/0/default.jpg"
    assert lib.get("aic:2").image_url == f"{iiif}/!3000,3000/0/default.jpg"
    assert lib.get("aic:2").thumb_url == wide.thumb_url
    assert lib.get("wmc:10").title == "Skapiec"
    assert lib.get("europeana:2").title == "Babie lato"
    assert lib.get("upload:2").title == selfie.title
    fixed = lib.get("wmc:7")
    assert fixed is not None
    assert (fixed.title, fixed.date_text, fixed.year) == ("Żniwiarka", "1879", 1879)
    assert fixed.favorite
    assert lib.get("met:1").title == other.title
    assert lib.get("wmc:8").title == "Portret Marii Stawarskiej-Golińskiej"
    assert lib.get("europeana:1").title == "Pejzaż"
    assert lib.get("openverse:1").image_url == commons_rendition(svg, 3840)
    assert lib.get("openverse:1").thumb_url.endswith("/500px-Mondrian_SVG_kleeblatt.svg.png")
    assert lib.get("wmc:9").title == "Night Windows"
    assert lib.get("openverse:2").title == "Le Pont"
    assert lib.get("upload:1").title == photo.title
    assert lib.get_state(REPAIR_STATE_KEY) == REPAIR_VERSION

    # Runs once: later imports are already clean.
    lib.update("wmc:7", title=STORED_TITLE)
    assert repair_library(lib) == 0
    assert Library(tmp_path / "lib.db").get("wmc:7").title == STORED_TITLE


def test_wikimedia_search_leaves_photographs_out() -> None:
    def page(n: int, categories: str) -> dict:
        info = {
            "url": f"https://upload/{n}.jpg",
            "extmetadata": {
                "ObjectName": {"value": f"Work {n}"},
                "LicenseShortName": {"value": "Public domain"},
                "Categories": {"value": categories},
            },
        }
        return {"pageid": n, "title": f"File:{n}.jpg", "imageinfo": [info]}

    pages = {
        "1": page(1, "Paintings by Claude Monet|Seascapes"),
        "2": page(2, "Photographs taken on 2019-07-14|Taken with Canon EOS 5D"),
        "3": page(3, "Self-published work|Beaches of Normandy"),
    }
    sent: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(request)
        return httpx.Response(200, json={"query": {"pages": pages}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = WikimediaCommons(http).search("sea")
    assert [i.title for i in items] == ["Work 1"]
    assert "hastemplate:Artwork" in sent[0].url.params["gsrsearch"]


def test_wikimedia_search_leaves_archives_papers_and_diagrams_out() -> None:
    """Szukaj "bednarski" showed the US National Archives' scanned forms,
    a dog tag and a chemical synthesis (Mateusz 2026-11-07)."""

    def page(n: int, categories: str, credit: str = "") -> dict:
        info = {
            "url": f"https://upload/{n}.jpg",
            "extmetadata": {
                "ObjectName": {"value": f"Work {n}"},
                "LicenseShortName": {"value": "Public domain"},
                "Categories": {"value": categories},
                "Credit": {"value": credit},
            },
        }
        return {"pageid": n, "title": f"File:{n}.jpg", "imageinfo": [info]}

    pages = {
        "1": page(1, "Paintings by Kazimierz Bednarski|Portraits"),
        "2": page(2, "Missing Air Crew Reports", "National Archives and Records Administration"),
        "3": page(3, "Files from the National Archives at College Park - Textual Reference"),
        "4": page(4, "Dog tags|World War II"),
        "5": page(5, "Organic synthesis|Chemical diagrams"),
    }

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"query": {"pages": pages}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = WikimediaCommons(http).search("bednarski")
        # A chosen collection is taken as it is.
        _, chosen = WikimediaCommons(http).search("Category:Dog tags")
    assert [i.title for i in items] == ["Work 1"]
    assert len(chosen) == 5


def test_wikimedia_leaves_printed_copies_of_paintings_out() -> None:
    def page(n: int, categories: str) -> dict:
        info = {
            "url": f"https://upload/{n}.jpg",
            "extmetadata": {
                "ObjectName": {"value": f"Work {n}"},
                "LicenseShortName": {"value": "Public domain"},
                "Categories": {"value": categories},
            },
        }
        return {"pageid": n, "title": f"File:{n}.jpg", "imageinfo": [info]}

    pages = {
        "1": page(1, "Paintings by Józef Chełmoński|Babie lato by Józef Chełmoński"),
        "2": page(2, "Files from Polona|Paintings by Józef Chełmoński|PD-anon-expired"),
        "3": page(3, "Glass slides in the Leuven University Libraries|PD-anon-70-EU"),
    }

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"query": {"pages": pages}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, paintings = WikimediaCommons(http).search("Category:Paintings by Józef Chełmoński")
        _, prints = WikimediaCommons(http).search("Category:Prints by Józef Chełmoński")
    assert [i.title for i in paintings] == ["Work 1"]
    assert paintings[0].artist == "Józef Chełmoński"
    # Prints from a library are originals.
    assert len(prints) == 3 and {i.classification for i in prints} == {"Print"}


SVG = "https://upload.wikimedia.org/wikipedia/commons/f/f1/Mondrian_SVG_kleeblatt.svg"
TIFF = "https://upload.wikimedia.org/wikipedia/commons/a/ab/Wilki.tif"


def test_commons_renders_what_no_app_reads() -> None:
    thumbs = "https://upload.wikimedia.org/wikipedia/commons/thumb"
    assert commons_rendition(SVG, 3840) == (
        f"{thumbs}/f/f1/Mondrian_SVG_kleeblatt.svg/3840px-Mondrian_SVG_kleeblatt.svg.png"
    )
    # Only the widths Commons renders; drawings at any of them.
    assert "/1920px-" in commons_rendition(SVG, 2560, 610)
    # Bitmaps never past their own width.
    assert commons_rendition(TIFF, 3840, 3000) == (
        f"{thumbs}/a/ab/Wilki.tif/lossy-page1-1920px-Wilki.tif.jpg"
    )
    assert commons_rendition("https://example.org/drawing.svg", 3840) == ""


def test_openverse_leaves_out_vector_files() -> None:
    # Commons' SVGs on Openverse are diagrams, plans, maps, crests and
    # pictograms (Mateusz 2026-11-14: the plan of the room of 20 July 1944).
    def result(n: int, url: str, filetype: str | None) -> dict:
        return {
            "id": f"uuid-{n}",
            "title": f"Work {n}",
            "url": url,
            "filetype": filetype,
            "thumbnail": f"https://api.openverse.org/v1/images/uuid-{n}/thumb/",
            "license": "cc0",
            "license_version": "1.0",
            "width": 610,
            "height": 610,
        }

    results = [
        result(1, SVG, "svg"),
        result(2, "https://example.org/icons/brush.svg", None),
        result(3, "https://images.example.org/painting.jpg", "jpg"),
    ]

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"result_count": 3, "results": results})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = Openverse(http).search("Mondrian")
    assert [i.title for i in items] == ["Work 3"]
    (painting,) = items
    assert painting.image_url == results[2]["url"]
    assert painting.thumb_url == results[2]["thumbnail"]


def test_wikimedia_files_no_app_reads_come_rendered() -> None:
    def page(n: int, url: str, width: int) -> dict:
        info = {
            "url": url,
            "thumburl": f"https://upload.wikimedia.org/thumb/{n}/500px-x.png",
            "width": width,
            "extmetadata": {
                "ObjectName": {"value": f"Work {n}"},
                "LicenseShortName": {"value": "Public domain"},
            },
        }
        return {"pageid": n, "title": f"File:{n}", "imageinfo": [info]}

    pages = {
        "1": page(1, SVG, 610),
        "2": page(2, TIFF, 6000),
        "3": page(3, "https://upload.wikimedia.org/wikipedia/commons/b/b6/Wilki.jpg", 6000),
    }

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"query": {"pages": pages}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        _, items = WikimediaCommons(http).search("Category:Paintings by Piet Mondrian")
    urls = {i.title: i.image_url for i in items}
    assert urls["Work 1"].endswith("/3840px-Mondrian_SVG_kleeblatt.svg.png")
    assert urls["Work 2"].endswith("/lossy-page1-3840px-Wilki.tif.jpg")
    assert urls["Work 3"] == pages["3"]["imageinfo"][0]["url"]


def _photo(
    n: int,
    date: str,
    licence: str = "Public domain",
    size: tuple[int, int] = (3600, 2700),
    categories: str = "Photographs by Eugène Atget",
    title: str = "",
) -> dict:
    info = {
        "url": f"https://upload/{n}.jpg",
        "width": size[0],
        "height": size[1],
        "extmetadata": {
            "ObjectName": {"value": title or f"Photo {n}"},
            "DateTimeOriginal": {"value": date},
            "LicenseShortName": {"value": licence},
            "Categories": {"value": categories},
        },
    }
    return {"pageid": n, "title": f"File:{n}.jpg", "imageinfo": [info]}


def test_old_photographs_come_from_all_of_commons() -> None:
    """Fotografia (Mateusz 2026-11-07): files described as photographs, old,
    in the public domain and big enough for the frame; today's snapshots,
    small scans of cabinet cards and free licences are left out."""
    pages = {
        "1": _photo(1, "1899"),
        "2": _photo(2, "2019", licence="CC BY-SA 4.0", categories="Taken with Canon EOS 5D"),
        "3": _photo(3, "ca. 1890", size=(396, 600)),
        "4": _photo(4, "1952"),
        "5": _photo(5, "", categories="Photographs by unknown"),
        "6": _photo(6, "1890–1900", categories="Photochrom prints collection (Holland)"),
    }
    sent: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(request)
        return httpx.Response(200, json={"query": {"pages": pages}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        commons = WikimediaCommons(http, private_use=True)
        _, items = commons.search_kind("Paris", "photograph")
        assert [i.title for i in items] == ["Photo 1", "Photo 6"]
        assert {i.classification for i in items} == {"Photograph"}
        assert [i.medium for i in items] == ["Photograph", "Photochrom print"]
        assert "hastemplate:Photograph" in sent[0].url.params["gsrsearch"]
        # Commons says nothing of sculpture: not asked at all.
        assert commons.search_kind("Rodin", "sculpture") == (0, [])
        assert len(sent) == 1
        # Without Fotografia: works of art only, as before.
        commons.search("Paris")
        assert "hastemplate:Artwork" in sent[-1].url.params["gsrsearch"]


def test_photo_categories_are_read_as_photographs() -> None:
    """ "Pierwsze kolory" draws from the Library of Congress's collections as
    Commons keeps them: a category or a category tree (deepcat:)."""
    pages = {
        "1": _photo(1, "1905–1915", categories="Photographs by Sergey Prokudin-Gorsky"),
        "2": _photo(
            2, "1942", categories="Color photographs from the Farm Security Administration"
        ),
    }
    sent: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(request)
        return httpx.Response(200, json={"query": {"pages": pages}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        commons = WikimediaCommons(http)
        _, items = commons.search('deepcat:"Photographs by Sergey Prokudin-Gorsky"')
        assert sent[-1].url.params["gsrsearch"] == (
            'deepcat:"Photographs by Sergey Prokudin-Gorsky" filetype:bitmap'
        )
        # A chosen collection: its 1940s colour slides too.
        assert [(i.title, i.medium) for i in items] == [
            ("Photo 1", "Three-colour photograph"),
            ("Photo 2", "Kodachrome transparency"),
        ]
        _, items = commons.search(
            "Category:Color photographs from the Farm Security Administration"
        )
        assert sent[-1].url.params["gcmtitle"].startswith("Category:Color photographs")
        # A painting category is read as before.
        _, items = commons.search("Category:Paintings by Claude Monet")
        assert [i.classification for i in items] == ["Painting"]  # the snapshot is left out
        # A photograph shown in a search is found again by its id.
        assert commons.fetch("1") is not None
        assert commons.fetch("1").classification == "Photograph"


def test_old_photographs_are_drawn_without_words() -> None:
    """Fotografia with Wikimedia Commons alone found nothing (Mateusz
    2026-11-07): Commons draws old photographs too, from the Library of
    Congress's uploads and photographs whose US copyright ran out, without
    the prints and posters among them."""
    from frame_server.library.museums import Discovery

    pages = {
        "1": _photo(1, "1862", categories="Civil War photographs"),
        "2": _photo(2, "1801", categories="Political cartoons"),
        "3": _photo(3, "1910", categories="Lithographs in the Library of Congress"),
        "4": _photo(4, "1910", categories="National Child Labor Committee"),
    }
    sent: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(request)
        return httpx.Response(200, json={"query": {"pages": pages}, "continue": {}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        commons = WikimediaCommons(http)
        photos = Discovery(kind="photograph")
        total, items = commons.discover(photos, limit=24, page=1)
        assert [i.title for i in items] == ["Photo 1", "Photo 4"]
        assert total > 10_000
        assert 'hastemplate:"LOC-image"' in sent[-1].url.params["gsrsearch"]
        commons.discover(photos, limit=24, page=2)
        assert 'hastemplate:"PD-US-expired"' in sent[-1].url.params["gsrsearch"]
        assert sent[-1].url.params["gsroffset"] == "0"
        commons.discover(photos, limit=24, page=3)
        assert sent[-1].url.params["gsroffset"] == "24"
        # Paintings are drawn from elsewhere.
        assert commons.discover(Discovery(), limit=24) == (0, [])
        drawn = commons.random_draw(photos, random.Random(1))
        assert next(drawn).classification == "Photograph"


def test_a_title_that_is_a_file_s_name_is_tidied() -> None:
    """Commons files named "Van_gogh_digger_f866_jh54.jpg" (Mateusz
    2026-11-22: "dziwne tytuły"): no catalogue numbers, no surname in front."""
    gogh = "Vincent van Gogh"
    cases = {
        "Van gogh digger f866 jh54": "Digger",
        "Van gogh digger f1656 jh262": "Digger",
        "Vincent_van_Gogh_-_Wheatfield_with_Crows.jpg": "Wheatfield with Crows",
        "Worn Out (F997)": "Worn Out",
        "Autoportret (F 345)": "Autoportret",
        "Digger (F866, JH54)": "Digger",
    }
    for title, want in cases.items():
        assert tidy_title(title, gogh) == want, title
    # Titles: a surname written as a name, an F that is no number, another's name.
    for title, artist in (
        ("Van Gogh's Chair", gogh),
        ("Van Gogh A Paris", "anonymous"),
        ("Portret Vincenta van Gogha", "Anonymous Artist"),
        ("Formula F1", "Jan Kowalski"),
        ("Sonata (F)", gogh),
        ("Van Gogh", gogh),
    ):
        assert tidy_title(title, artist) == title, title


def test_stored_file_titles_are_tidied_once(tmp_path) -> None:
    library = Library(tmp_path / "lib.db")
    library.upsert(
        Item(
            id="wmc:82506311",
            source="wmc",
            source_id="82506311",
            title="Van gogh digger f866 jh54",
            artist="Vincent van Gogh",
            image_url="https://upload.wikimedia.org/a/b/Van_gogh_digger_f866_jh54.jpg",
            thumb_url="",
        )
    )
    library.set_state(REPAIR_STATE_KEY, REPAIR_VERSION - 1)
    assert repair_library(library) == 1
    assert library.get("wmc:82506311").title == "Digger"


def test_wikimedia_files_come_in_one_request_by_the_names_asked() -> None:
    def page(n: int, title: str) -> dict[str, object]:
        return {
            "pageid": n,
            "title": title,
            "imageinfo": [
                {
                    "url": f"https://upload/{n}.jpg",
                    "extmetadata": {
                        "Artist": {"value": "Józef Chełmoński"},
                        "DateTimeOriginal": {"value": "1900"},
                        "LicenseShortName": {"value": "Public domain"},
                    },
                }
            ],
        }

    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.params["titles"])
        query = {
            "normalized": [{"from": "File:Bociany_1900.jpg", "to": "File:Bociany 1900.jpg"}],
            "pages": {
                "1": page(1, "File:Bociany 1900.jpg"),
                "2": page(2, "File:Babie lato.jpg"),
                "-1": {"title": "File:Gone.jpg", "missing": ""},
            },
        }
        return httpx.Response(200, json={"query": query})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        found = WikimediaCommons(http).files(
            {"Q1": "Bociany_1900.jpg", "Q2": "Babie lato.jpg", "Q3": "Gone.jpg"}
        )
    assert len(asked) == 1
    assert sorted(found) == ["Q1", "Q2"]
    assert found["Q1"].artist == "Józef Chełmoński"


def test_a_known_paintings_reproduction_is_no_ones_photograph() -> None:
    """The classics: Wikidata's picture of a painting, a museum's
    reproduction in "Taken with Hasselblad H6D" (2026-11-29), is taken."""
    info = {
        "url": "https://upload/1.jpg",
        "extmetadata": {
            "Artist": {"value": "Francisco Goya"},
            "LicenseShortName": {"value": "Public domain"},
            "Categories": {"value": "Taken with Hasselblad H6D-400c MS|Unsupported object"},
        },
    }

    def handler(request: httpx.Request) -> httpx.Response:
        page = {"pageid": 1, "title": "File:Maja.jpg", "imageinfo": [info]}
        return httpx.Response(200, json={"query": {"pages": {"1": page}}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        commons = WikimediaCommons(http)
        assert commons.files({"Q1": "Maja.jpg"}) == {}
        assert list(commons.files({"Q1": "Maja.jpg"}, known=True)) == ["Q1"]
        assert commons.file("Maja.jpg") is not None  # a museum work's Wikidata picture


def test_a_file_wikidata_uses_is_no_ones_photograph() -> None:
    """Szukaj (2026-11-29): a museum's scan "Uploaded with pattypan" that
    Wikidata gives as a painting's picture is found; one it does not, not."""
    info = {
        "url": "https://upload/1.jpg",
        "extmetadata": {
            "Artist": {"value": "Johannes Vermeer"},
            "LicenseShortName": {"value": "Public domain"},
            "Categories": {"value": "Uploaded with pattypan"},
        },
    }
    used = [{"title": "Q1", "wiki": "www.wikidata.org"}]
    commons = WikimediaCommons(httpx.Client())
    page = {"pageid": 1, "title": "File:A Lady Writing.jpg", "imageinfo": [info]}
    assert commons._map(page) is None
    assert commons._map({**page, "globalusage": used}) is not None
    assert commons._params()["gusite"] == "wikidatawiki"


def test_copies_of_a_work_held_take_files_described_as_photographs() -> None:
    """Kopie dzieła (Mateusz 2026-11-29: "Kopie z porównaniem obrazu"): a
    file "Taken with" a camera is asked as a copy, laid over the work's
    picture afterwards, and told apart as such; a search still leaves it."""
    info = {
        "url": "https://upload/1.jpg",
        "extmetadata": {
            "Artist": {"value": "Jan Matejko"},
            "LicenseShortName": {"value": "Public domain"},
            "Categories": {"value": "Taken with Sony A7"},
        },
    }

    def handler(request: httpx.Request) -> httpx.Response:
        page = {"pageid": 7, "title": "File:Bitwa pod Grunwaldem.jpg", "imageinfo": [info]}
        return httpx.Response(200, json={"query": {"pages": {"7": page}}})

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        commons = WikimediaCommons(http)
        assert commons.search("Matejko Grunwald")[1] == []
        found = commons.search_copies("Matejko Grunwald")[1]
    assert [i.id for i in found] == ["wmc:7"]
    assert commons.photographed == {"wmc:7"}
