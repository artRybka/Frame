"""Thumbnail downloads: throttled answers are tried again, a few per host."""

from __future__ import annotations

import io
import threading
import time
from pathlib import Path

import httpx
import pytest
from PIL import Image

from frame_server.library.hosts import PROBE_EVERY
from frame_server.library.images import GONE_FOR, Gone, HostGate, ImageCache
from frame_server.library.models import Item


def _jpeg() -> bytes:
    out = io.BytesIO()
    Image.new("RGB", (40, 30), (200, 80, 40)).save(out, "JPEG")
    return out.getvalue()


def _item(n: int, host: str = "upload.wikimedia.org") -> Item:
    return Item(
        id=f"commons:{n}",
        source="commons",
        source_id=str(n),
        title=f"Work {n}",
        thumb_url=f"https://{host}/thumb/{n}.jpg",
    )


def test_throttled_thumbnail_is_tried_again(tmp_path: Path) -> None:
    answers = [
        httpx.Response(429, headers={"Retry-After": "1"}),
        httpx.Response(200, content=_jpeg()),
    ]
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        return answers.pop(0)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    waits: list[float] = []
    cache.sleep = waits.append
    path = cache.ensure_thumb(_item(1))
    assert path.is_file()
    assert len(seen) == 2
    assert waits == [1.0]


def test_gives_up_after_a_few_tries(tmp_path: Path) -> None:
    calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(503)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.sleep = lambda _: None
    with pytest.raises(httpx.HTTPStatusError):
        cache.ensure_thumb(_item(2))
    assert calls == 3
    assert not cache.thumb_path(_item(2)).exists()


def test_missing_thumbnail_is_not_retried(tmp_path: Path) -> None:
    calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(404)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    with pytest.raises(Gone):
        cache.ensure_thumb(_item(3))
    assert calls == 1


@pytest.mark.parametrize(
    ("host", "limit"),
    [("upload.wikimedia.org", 2), ("www.artic.edu", 1), ("openaccess-cdn.clevelandart.org", 4)],
)
def test_parallel_downloads_per_host_are_limited(tmp_path: Path, host: str, limit: int) -> None:
    running = 0
    peak = 0
    lock = threading.Lock()
    picture = _jpeg()

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal running, peak
        with lock:
            running += 1
            peak = max(peak, running)
        time.sleep(0.05)
        with lock:
            running -= 1
        return httpx.Response(200, content=picture)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    threads = [
        threading.Thread(target=cache.ensure_thumb, args=(_item(n, host),)) for n in range(10)
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert peak == limit
    assert len(list(cache.thumbs.glob("*.jpg"))) == 10


def test_what_the_owner_looks_at_goes_first() -> None:
    gate = HostGate(limit=1)
    order: list[str] = []

    def download(name: str, urgent: bool) -> None:
        with gate.turn(urgent):
            order.append(name)

    with gate.turn():  # a thumbnail on its way
        waiting = [
            threading.Thread(target=download, args=("thumbnail", False)),
            threading.Thread(target=download, args=("card", True)),
        ]
        for t in waiting:
            t.start()
            time.sleep(0.05)  # in line in this order
    for t in waiting:
        t.join()
    assert order == ["card", "thumbnail"]


def test_what_the_owner_looks_at_has_places_of_its_own() -> None:
    gate = HostGate(limit=1, extra=1)
    with gate.turn():
        done = threading.Event()

        def card() -> None:
            with gate.turn(urgent=True):
                done.set()

        threading.Thread(target=card).start()
        assert done.wait(1)  # without waiting for the thumbnail


def _europeana(n: int) -> Item:
    return Item(
        id=f"europeana:2021672~work_{n}",
        source="europeana",
        source_id=f"2021672~work_{n}",
        title=f"Work {n}",
        image_url=f"https://www.mauritshuis.nl/media/{n}_repro.jpg",
        thumb_url=f"https://api.europeana.eu/thumbnail/v2/url.json?uri=x{n}&size=w400",
    )


def test_refused_original_comes_through_the_mirror(tmp_path: Path) -> None:
    from frame_server.library.museums import europeana_mirrors

    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request.url.host)
        if request.url.host == "www.mauritshuis.nl":  # Cloudflare's "verify you are human"
            return httpx.Response(403, html="<title>Attention Required!</title>")
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.mirrors["europeana"] = europeana_mirrors
    assert cache.ensure_image(_europeana(1)).is_file()
    assert seen == ["www.mauritshuis.nl", "proxy.europeana.eu"]


def test_original_refused_everywhere_is_unavailable_for_a_while(tmp_path: Path) -> None:
    from frame_server.library.images import FAILED_FOR, Unavailable

    calls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(request.url.host)
        if "thumbnail" in str(request.url):
            return httpx.Response(200, content=_jpeg())
        return httpx.Response(200, html="<p>Verify that you are a human</p>")  # not a picture

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    now = [1000.0]
    cache.clock = lambda: now[0]
    item = _europeana(2)
    with pytest.raises(Unavailable):
        cache.ensure_image(item)
    assert cache.unavailable(item)
    calls.clear()
    with pytest.raises(Unavailable):
        cache.ensure_image(item)  # not asked again
    assert calls == []
    # The app still gets something to show: the thumbnail.
    path, original = cache.picture(item)
    assert path == cache.thumb_path(item) and not original
    now[0] += FAILED_FOR + 1
    assert not cache.unavailable(item)


COMMONS_ORIGINAL = (
    "https://upload.wikimedia.org/wikipedia/commons/4/4c/"
    "Le_Gar%C3%A7on_au_gilet_rouge%2C_par_Paul_C%C3%A9zanne%2C_National_Gallery_of_Art.jpg"
)


def _commons_scan(width: int) -> Item:
    return Item(
        id="wmc:149057",
        source="wmc",
        source_id="149057",
        title="Le Garçon au gilet rouge",
        image_url=COMMONS_ORIGINAL,
        thumb_url=COMMONS_ORIGINAL.replace("/4/4c/", "/thumb/4/4c/") + "/500px-x.jpg",
        width=width,
        height=width * 5 // 4,
    )


def test_a_huge_commons_scan_comes_as_commons_rendition(tmp_path: Path) -> None:
    """A 100 MB, 200-megapixel museum scan: Commons' 3840 px copy is
    downloaded instead, for the card, the preview and the frame alike."""
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    # As the Commons API gives its links now.
    linked = COMMONS_ORIGINAL + "?utm_source=commons.wikimedia.org&utm_content=original"
    huge = _commons_scan(12560).model_copy(update={"image_url": linked})
    assert cache.ensure_image(huge).is_file()
    assert len(seen) == 1
    assert "/thumb/4/4c/" in seen[0] and "/3840px-" in seen[0]
    # A file the frame's size is downloaded as it is.
    seen.clear()
    small = _commons_scan(2536).model_copy(update={"id": "wmc:149054", "source_id": "149054"})
    cache.ensure_image(small)
    assert seen == [COMMONS_ORIGINAL]


def test_a_picture_too_large_to_open_falls_back_to_the_thumbnail(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Pillow refuses to open it (a decompression bomb to it): the preview
    and the full screen get the thumbnail instead of an error."""
    from frame_server.library.images import Unavailable

    monkeypatch.setattr(Image, "MAX_IMAGE_PIXELS", 100)  # every picture "too large"
    big = _jpeg()
    out = io.BytesIO()
    Image.new("RGB", (8, 6), (200, 80, 40)).save(out, "JPEG")
    small = out.getvalue()

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, content=small if "500px" in str(request.url) else big)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    item = _commons_scan(3000)
    path, original = cache.picture(item, urgent=True)
    assert path == cache.thumb_path(item) and not original
    with pytest.raises(Unavailable):  # not downloaded again for a while
        cache.ensure_image(item)


def test_host_down_is_not_remembered(tmp_path: Path) -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(503)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.sleep = lambda _: None
    with pytest.raises(httpx.HTTPStatusError):
        cache.ensure_image(_item(5))
    assert not cache.unavailable(_item(5))


def _aic(n: int) -> Item:
    iiif = f"https://www.artic.edu/iiif/2/id{n}"
    return Item(
        id=f"aic:{n}",
        source="aic",
        source_id=str(n),
        title=f"Work {n}",
        image_url=f"{iiif}/full/1686,/0/default.jpg",
        thumb_url=f"{iiif}/full/600,/0/default.jpg",
    )


def _challenge(request: httpx.Request) -> httpx.Response:
    """Cloudflare's "Just a moment..." page, as the AIC's image server gives it."""
    return httpx.Response(
        403,
        headers={"server": "cloudflare", "cf-mitigated": "challenge", "content-type": "text/html"},
        text="<title>Just a moment...</title>",
        request=request,
    )


def test_a_thumbnail_refused_by_the_museum_comes_from_a_copy(tmp_path: Path) -> None:
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request.url.host)
        if request.url.host == "www.artic.edu":
            return _challenge(request)
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.mirrors["aic"] = lambda item, thumb: [
        f"https://commons.wikimedia.org/{item.source_id}?thumb={thumb}"
    ]
    assert cache.ensure_thumb(_aic(1)).is_file()
    assert seen == ["www.artic.edu", "www.artic.edu", "commons.wikimedia.org"]
    assert not cache.gone("aic:1")


def test_mirrors_are_asked_only_once_the_own_address_fails(tmp_path: Path) -> None:
    """A mirror may ask Wikidata: no business of a download that works."""
    asked: list[bool] = []

    def mirror(item: Item, thumb: bool) -> list[str]:
        asked.append(thumb)
        return [f"https://commons.wikimedia.org/{item.source_id}"]

    cache = ImageCache(
        tmp_path,
        lambda: httpx.Client(
            transport=httpx.MockTransport(lambda r: httpx.Response(200, content=_jpeg()))
        ),
    )
    cache.mirrors["aic"] = mirror
    assert cache.ensure_thumb(_aic(1)).is_file()
    assert cache.ensure_image(_aic(1)).is_file()
    assert asked == []


def test_a_polish_museums_work_is_found_on_wikidata_by_its_inventory_number() -> None:
    """The MNK's image server failed every original (2026-11-08); Wikidata
    knows its works by inventory number (P217), not by the record id."""
    from frame_server.library.wikidata import CommonsCopies, inventory_number

    searched: list[str] = []
    number = "MNK XII-209"

    def handler(request: httpx.Request) -> httpx.Response:
        params = request.url.params
        if params.get("action") == "query":
            searched.append(params["srsearch"])
            return httpx.Response(200, json={"query": {"search": [{"title": "Q474338"}]}})
        claims = {
            "P217": [{"mainsnak": {"datavalue": {"value": number}}}],
            "P18": [{"mainsnak": {"datavalue": {"value": "Lady with an Ermine.jpg"}}}],
        }
        return httpx.Response(200, json={"entities": {"Q474338": {"claims": claims}}})

    def mnk(n: int, credit: str) -> Item:
        return Item(id=f"mnk:{n}", source="mnk", source_id=str(n), credit=credit)

    lady = mnk(1, "Muzeum Narodowe w Krakowie, MNK XII-209")
    assert inventory_number(lady) == "MNK XII-209"
    assert inventory_number(mnk(2, "Muzeum Narodowe w Krakowie, XII-209")) == ""  # whose?
    assert inventory_number(mnk(3, "")) == ""
    warsaw = Item(id="mnw:1", source="mnw", source_id="1", credit="Muzeum Narodowe, MP 431 MNW")
    assert inventory_number(warsaw) == "MP 431 MNW"
    copies = CommonsCopies(lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    assert copies.file(lady) == "Lady with an Ermine.jpg"
    assert searched == ['haswbstatement:"P217=MNK XII-209"']
    # A search that matched part of another number is not the work.
    number = "MNK XII-2090"
    assert copies.file(mnk(4, "Muzeum Narodowe w Krakowie, MNK XII-209")) == ""


def test_every_museum_wikidata_knows_has_a_commons_mirror() -> None:
    """Mateusz, 2026-11-08: the mirror as a rule, for every museum whose
    works Wikidata can name exactly (checked on the query service)."""
    from frame_server.library.wikidata import MIRRORED, commons_ref

    def work(source: str, source_id: str, credit: str = "") -> Item:
        return Item(id=f"{source}:{source_id}", source=source, source_id=source_id, credit=credit)

    assert commons_ref(work("nga", "1158")) == ("P4683", "1158")
    assert commons_ref(work("paris", "151109")) == ("P6246", "151109")
    assert commons_ref(work("vam", "O115274")) == ("P3929", "O115274")
    assert commons_ref(work("yale", "yuag-25955")) == ("P8583", "25955")
    assert commons_ref(work("yale", "ycba-10038")) == ("P9789", "10038")
    assert commons_ref(work("yale", "peabody-1")) is None
    assert commons_ref(work("si", "edanmdm-saam_1909.7.35")) == ("P7851", "saam_1909.7.35")
    assert commons_ref(work("si", "ld1-123")) is None
    assert commons_ref(work("smk", "KMS1620")) == ("P217", "KMS1620")
    courtauld = work("courtauld", "p-1934-sc-234", "Samuel Courtauld Trust, P.1934.SC.234")
    assert commons_ref(courtauld) == ("P217", "P.1934.SC.234")
    assert commons_ref(work("met", "436535")) == ("P3634", "436535")
    assert commons_ref(work("getty", "1")) is None  # Wikidata has none of its ids
    assert commons_ref(work("wellcome", "abc")) is None
    assert {"nga", "paris", "vam", "yale", "si", "smk", "courtauld", "mnk", "aic"} <= MIRRORED
    assert "wikiart" not in MIRRORED and "getty" not in MIRRORED


def test_an_inventory_number_counts_only_in_its_museum() -> None:
    """SMK's numbers carry no mark: the statement must name the SMK."""
    from frame_server.library.wikidata import CommonsCopies

    searched: list[str] = []
    collection = ["Q671384"]

    def handler(request: httpx.Request) -> httpx.Response:
        params = request.url.params
        if params.get("action") == "query":
            searched.append(params["srsearch"])
            return httpx.Response(200, json={"query": {"search": [{"title": "Q1"}]}})
        number = {
            "mainsnak": {"datavalue": {"value": "KKS1984-23/366"}},
            "qualifiers": {"P195": [{"datavalue": {"value": {"id": collection[0]}}}]},
        }
        file = {"mainsnak": {"datavalue": {"value": "Print.jpg"}}}
        return httpx.Response(
            200, json={"entities": {"Q1": {"claims": {"P217": [number], "P18": [file]}}}}
        )

    copies = CommonsCopies(lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    smk = Item(id="smk:KKS1984-23/366", source="smk", source_id="KKS1984-23/366")
    assert copies.file(smk) == "Print.jpg"
    assert searched == ['haswbstatement:"P217=KKS1984-23/366"']
    collection[0] = "Q190804"  # another museum's work of that number
    other = smk.model_copy(update={"id": "smk:KKS1984-23/366b"})
    assert copies.file(other) == ""


def test_a_bot_wall_does_not_make_a_work_gone(tmp_path: Path) -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        return _challenge(request)

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    with pytest.raises(httpx.HTTPStatusError) as caught:
        cache.ensure_thumb(_aic(2))
    assert not isinstance(caught.value, Gone)
    assert not cache.gone("aic:2")


def test_a_work_with_no_picture_anywhere_is_gone_for_a_while(tmp_path: Path) -> None:
    answer = [httpx.Response(404)]

    def handler(request: httpx.Request) -> httpx.Response:
        return answer[0]

    def make() -> ImageCache:
        cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
        cache.wall = lambda: now[0]
        return cache

    now = [1_000_000.0]
    cache = make()
    item = _aic(3)
    with pytest.raises(Gone):
        cache.ensure_thumb(item)
    assert cache.gone(item.id) and cache.unavailable(item)
    # Remembered across a restart, and left out of the frame's queue.
    again = make()
    assert again.gone(item.id)
    with pytest.raises(Gone):
        again.picture(item)
    # Asked again after a while; a picture found ends it.
    now[0] += GONE_FOR + 1
    assert not again.gone(item.id)
    answer[0] = httpx.Response(200, content=_jpeg())
    assert again.ensure_thumb(item).is_file()
    assert not again.gone(item.id)


def test_the_commons_copy_is_found_through_wikidata() -> None:
    from frame_server.library.wikidata import CommonsCopies

    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        params = request.url.params
        asked.append(params.get("action", ""))
        if params.get("action") == "query":
            hits = [{"title": "Q1"}] if "P4610=3" in params["srsearch"] else []
            return httpx.Response(200, json={"query": {"search": hits}})
        file = {"mainsnak": {"datavalue": {"value": "Corot - Bathing Nymphs.jpg"}}}
        return httpx.Response(200, json={"entities": {"Q1": {"claims": {"P18": [file]}}}})

    copies = CommonsCopies(lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    assert copies(_aic(3), True) == [
        "https://commons.wikimedia.org/wiki/Special:FilePath/Corot%20-%20Bathing%20Nymphs.jpg?width=960"
    ]
    assert copies(_aic(3))[0].endswith("?width=2560")  # remembered: not asked again
    assert asked == ["query", "wbgetentities"]
    assert copies(_aic(4)) == []  # Wikidata has no copy
    assert copies(_aic(4)) == []
    assert asked == ["query", "wbgetentities", "query"]


def test_works_with_no_picture_are_left_out_of_lists(service) -> None:
    from fastapi.testclient import TestClient

    from frame_server.web import create_app
    from frame_server.web.library_api import remote_items

    app = create_app(service.settings)
    svc = app.state.service
    # Every address answers 404, as AIC does for a work it no longer has;
    # the live site sometimes answers with a bot wall instead (502, not 410).
    missing = httpx.MockTransport(lambda request: httpx.Response(404))
    svc.images.http = lambda: httpx.Client(transport=missing)
    gone, kept = _aic(5), _aic(6)
    svc.images._mark_gone(gone)
    assert [r.item.id for r in remote_items(svc, [gone, kept])] == [kept.id]
    with TestClient(app) as client:
        svc.library.upsert(gone)
        svc.library.upsert(kept)
        page = client.get("/api/library/items", params={"source": "aic"}).json()
        assert [i["id"] for i in page["items"]] == [kept.id] and page["total"] == 1
        # The app is told, and leaves the tile out at once.
        assert client.get(f"/api/library/items/{gone.id}/thumb").status_code == 410


def test_works_whose_museum_rests_are_left_out_until_it_answers(service) -> None:
    """The AIC's wall turned us away (2026-11-04, "Zima i śnieg"): a work
    whose thumbnail the server does not have is left out of lists while the
    host rests, instead of an empty tile; one whose thumbnail is here stays.
    The app, asking for a thumbnail meanwhile, is told when to ask again."""
    from fastapi.testclient import TestClient

    from frame_server.library.hosts import HostGuard
    from frame_server.web import create_app
    from frame_server.web.library_api import remote_items

    app = create_app(service.settings)
    svc = app.state.service
    guard = HostGuard({"www.artic.edu": 0.0})
    answer = [_challenge]
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request.url.host)
        if request.url.host == "commons.wikimedia.org":
            return httpx.Response(404, request=request)
        return answer[0](request)

    svc.images.http = lambda: httpx.Client(
        transport=httpx.MockTransport(handler), event_hooks=guard.hooks()
    )
    svc.images.hosts = guard
    svc.images.mirrors["aic"] = lambda item, thumb: [f"https://commons.wikimedia.org/{item.id}"]
    here, waiting = _aic(7), _aic(8)
    svc.images.thumb_path(here).write_bytes(_jpeg())
    assert [r.item.id for r in remote_items(svc, [here, waiting])] == [here.id, waiting.id]
    with TestClient(app) as client:
        svc.library.upsert(waiting)
        thumb = client.get(f"/api/library/items/{waiting.id}/thumb")
        # The wall, then its Commons copy (none): not gone, not now.
        assert thumb.status_code == 503 and int(thumb.headers["retry-after"]) > 60
        assert seen == ["www.artic.edu", "commons.wikimedia.org"]
        assert not svc.images.gone(waiting.id)
        svc.library.delete(waiting.id)
    assert [r.item.id for r in remote_items(svc, [here, waiting])] == [here.id]
    # A study or the day's work is never left out.
    assert remote_items(svc, [waiting], keep_hidden=True)[0].item.id == waiting.id
    # The host answers again: the work is listed again.
    answer[0] = lambda request: httpx.Response(200, content=_jpeg(), request=request)
    guard.clock = lambda: time.monotonic() + PROBE_EVERY
    assert svc.images.ensure_thumb(waiting).is_file()
    assert [r.item.id for r in remote_items(svc, [here, waiting])] == [here.id, waiting.id]


def test_an_aic_original_refused_in_the_download_size_comes_at_1686(tmp_path: Path) -> None:
    """The website's download size (``!3000,3000``) first; if the IIIF server
    ever refuses it, the API's widest width (1686), not the thumbnail."""
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        if "!3000,3000" in str(request.url):
            return httpx.Response(400, text="size not allowed")
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    iiif = "https://www.artic.edu/iiif/2/id7"
    item = _aic(7).model_copy(
        update={"image_url": f"{iiif}/full/!3000,3000/0/default.jpg", "width": 2975}
    )
    assert cache.ensure_image(item).is_file()
    assert seen == [f"{iiif}/full/!3000,3000/0/default.jpg", f"{iiif}/full/1686,/0/default.jpg"]


def test_a_work_without_an_address_has_no_original(tmp_path: Path) -> None:
    """Not an error that ends the thread fetching kept works' originals
    (2026-11-06: an AssertionError did, and it never ran again)."""
    from frame_server.library.images import Unavailable

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(_refuse)))
    item = _item(7).model_copy(update={"thumb_url": "", "image_url": ""})
    with pytest.raises(Unavailable):
        cache.ensure_image(item)


def _refuse(request: httpx.Request) -> httpx.Response:
    raise AssertionError(f"asked {request.url}")


def test_the_owner_does_not_wait_for_the_backgrounds_download(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The background's download of a thumbnail may wait out the app's use
    with the thumbnail's lock held: a Szukaj tile asked for the same one
    waited with no end (2026-11-07). It downloads its own after a moment."""
    from frame_server.library import images
    from frame_server.library.hosts import HostGuard, urgently

    monkeypatch.setattr(images, "URGENT_LOCK_WAIT", 0.1)
    stuck = threading.Event()
    release = threading.Event()

    def handler(request: httpx.Request) -> httpx.Response:
        if not stuck.is_set():
            stuck.set()
            release.wait(10)  # the background's, held up
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.hosts = HostGuard(pace={}, limits={})
    item = _item(30)
    background = threading.Thread(target=cache.ensure_thumb, args=(item,), name="job-catalogue")
    background.start()
    try:
        assert stuck.wait(5)
        started = time.monotonic()
        with urgently():
            path = cache.ensure_thumb(item)
        assert path.is_file()
        assert time.monotonic() - started < 5
    finally:
        release.set()
        background.join(5)
    assert cache.thumb_path(item).is_file()


def test_the_app_waits_for_its_own_download_of_a_picture(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Behind another of the app's requests, an urgent asker waits for its
    file instead of downloading the same picture again: ten copies of one
    slow Wellcome original at once took the NAS's memory (2026-11-20)."""
    from frame_server.library import images
    from frame_server.library.hosts import HostGuard, urgently

    monkeypatch.setattr(images, "URGENT_LOCK_WAIT", 0.05)
    stuck = threading.Event()
    release = threading.Event()
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(str(request.url))
        if not stuck.is_set():
            stuck.set()
            release.wait(10)  # the first urgent download, slow
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.hosts = HostGuard(pace={}, limits={})
    item = _item(32)

    def first() -> None:
        with urgently():
            cache.ensure_thumb(item)

    owner = threading.Thread(target=first)
    owner.start()
    try:
        assert stuck.wait(5)
        second = threading.Thread(target=first)
        second.start()
        time.sleep(0.3)  # well past URGENT_LOCK_WAIT
        assert len(asked) == 1
        release.set()
        second.join(5)
    finally:
        release.set()
        owner.join(5)
    assert len(asked) == 1
    assert cache.thumb_path(item).is_file()


def test_the_background_waits_for_the_app_before_it_holds_a_picture(tmp_path: Path) -> None:
    from frame_server.library.hosts import HostGuard, urgently

    using = threading.Event()
    using.set()
    guard = HostGuard(pace={}, limits={})
    guard.app_in_use = using.is_set
    guard.sleep = lambda _: time.sleep(0.01)
    cache = ImageCache(
        tmp_path,
        lambda: httpx.Client(
            transport=httpx.MockTransport(lambda _: httpx.Response(200, content=_jpeg()))
        ),
    )
    cache.hosts = guard
    item = _item(31)
    background = threading.Thread(target=cache.ensure_thumb, args=(item,), name="job-catalogue")
    background.start()
    time.sleep(0.05)
    lock = cache._lock(f"t:{item.id}")
    assert lock.acquire(timeout=0.5)  # not held while the background waits
    lock.release()
    with urgently():
        assert cache.ensure_thumb(item).is_file()
    using.clear()
    background.join(5)
    assert not background.is_alive()


def _cut_off_jpeg() -> bytes:
    """A museum's thumbnail made from a file that ends early: the top of
    the picture, the rest the decoder's grey (MNW's Podoliński, 2026-11-16)."""
    img = Image.new("RGB", (390, 640), (128, 128, 128))
    img.paste((180, 110, 70), (0, 0, 390, 45))
    out = io.BytesIO()
    img.save(out, "JPEG", quality=85)
    return out.getvalue()


def test_a_picture_the_museum_keeps_cut_off_is_no_picture(tmp_path: Path) -> None:
    """Every address gives the grey board: the work is gone, as one whose
    addresses answer 404, and its card shows no grey board."""
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        return httpx.Response(200, content=_cut_off_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    item = _aic(7)
    with pytest.raises(Gone):
        cache.ensure_thumb(item)
    assert not cache.thumb_path(item).exists()
    assert cache.gone(item.id)
    with pytest.raises(Gone):
        cache.picture(item)
    assert seen


def test_a_copy_chosen_during_the_download_of_the_picture_before_stays(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Van Gogh's "Woman Sitting by a Cradle" (2026-11-29): the card asked
    for the book's scan from Commons, waited behind the background's
    download and went for its own; the museum's photograph was chosen
    meanwhile, and the scan, come 18 s later, was kept over it. The lists
    showed the museum's photograph, the card the scan."""
    from frame_server.library import images
    from frame_server.library.hosts import HostGuard, urgently

    monkeypatch.setattr(images, "URGENT_LOCK_WAIT", 0.05)
    asked = threading.Event()
    release = threading.Event()

    def handler(request: httpx.Request) -> httpx.Response:
        asked.set()
        release.wait(10)  # the scan, slow
        return httpx.Response(200, content=_jpeg())

    cache = ImageCache(tmp_path, lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    cache.hosts = HostGuard(pace={}, limits={})
    item = _item(33)
    background = cache._lock(f"i:{item.id}")
    background.acquire()  # the background's download of the same picture
    got: list[Path | BaseException] = []

    def card() -> None:
        try:
            with urgently():
                got.append(cache.ensure_image(item))
        except BaseException as err:
            got.append(err)

    owner = threading.Thread(target=card)
    owner.start()
    try:
        assert asked.wait(5)
        background.release()
        chosen = Image.new("RGB", (300, 400), (20, 40, 200))
        cache.adopt(item, chosen)
    finally:
        release.set()
        owner.join(5)
    assert got == [cache.image_path(item)]
    with Image.open(cache.image_path(item)) as kept:
        assert kept.size == (300, 400)
        assert kept.convert("RGB").getpixel((150, 200))[2] > 150  # the copy chosen
