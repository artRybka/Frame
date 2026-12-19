"""„Namaluj” (frame_server.painting): a photo from the phone painted after a
work of the catalogue, a version of the photo that "Wersje" switches, the
photo itself never lost (Mateusz 2026-12-15)."""

from __future__ import annotations

import io
import time
from collections.abc import Iterator, Sequence
from pathlib import Path
from typing import Any

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image
from test_sharper import OWN, OWN_THUMB, Web, _jpeg, _own, _print, _serve

from frame_server.ai.client import Answer
from frame_server.ai.gemini import MODEL, TEXT, NotDrawn
from frame_server.config import Settings
from frame_server.imaging.layout import load_image
from frame_server.library import Item, ItemKind
from frame_server.library.models import ItemSummary
from frame_server.painting import MANNERS, PLANNER, aspect, card, faces
from frame_server.service import FrameService
from frame_server.web.app import create_app

PHOTO = (1200, 800)


class FakePainter:
    """Google: the manner in words, the photo painted as its negative."""

    def __init__(self) -> None:
        self.described: list[str] = []
        self.painted: list[tuple[str, str, str | None, int]] = []
        self.refuse = False
        self.left = 2.0

    def enabled(self) -> bool:
        return True

    def budget_left(self) -> float:
        return self.left

    def check_budget(self) -> None:
        from frame_server.ai import AiUnavailable

        if self.left <= 0:
            raise AiUnavailable("today's limit for the image model is reached")

    def describe(
        self, kind: str, prompt: str, pictures: Sequence[Image.Image], model: str = TEXT
    ) -> tuple[str, float]:
        self.described.append(prompt)
        return "Thick impasto strokes, cobalt and chrome yellow.", 0.001

    def paint(
        self,
        kind: str,
        prompt: str,
        pictures: Sequence[Image.Image],
        size: str = "1K",
        *,
        model: str = MODEL,
        think: str | None = None,
        aspect: str | None = None,
    ) -> tuple[Image.Image, float]:
        self.painted.append((prompt, size, aspect, len(pictures)))
        if self.refuse:
            raise NotDrawn("Google answered 400", "image_recitation")
        photo = np.asarray(pictures[0].convert("RGB"))
        return Image.fromarray(255 - photo).resize((1800, 1200)), 0.058


class FakeClaude:
    """Claude the painter: a plan with one head in the photo's middle."""

    def __init__(self) -> None:
        self.asked: list[dict[str, Any]] = []
        self.plans: list[dict[str, Any] | None] = []
        self.config = type("Config", (), {"api_key": "sk-test"})()

    def check_budget(self) -> None:
        pass

    def ask(self, kind: str, params: dict[str, Any]) -> Answer:
        self.asked.append(params)
        if self.plans:
            return Answer(self.plans.pop(0), False, 0.04, params["model"])
        plan = {
            "faces": [[300, 400, 600, 600]],
            "people": "a round face, short dark hair",
            "ideas": ["a close portrait", "a walk", "a symbol"],
            "idea": "Maluję Cię z bliska, w ciepłym świetle.",
            "aspect": "4:5",
            "prompt": "A close portrait in thick strokes. PLANNED.",
        }
        return Answer(plan, False, 0.04, params["model"])


@pytest.fixture
def app(tmp_path: Path) -> Iterator[tuple[TestClient, FrameService, FakePainter]]:
    created = create_app(
        Settings(data_dir=tmp_path, seed_library=False, scheduler=False, public_host="127.0.0.1")
    )
    service: FrameService = created.state.service
    with TestClient(created) as client:
        web: Web = {OWN: _jpeg(_print(1, (900, 600)), 90), OWN_THUMB: _jpeg(_print(1, (600, 400)))}
        _serve(service, web)
        service.sharper.commons_file = lambda item: ""
        painter = FakePainter()
        service.painter = painter  # type: ignore[assignment]
        service.paintings.painter = painter  # type: ignore[assignment]
        claude = FakeClaude()
        service.paintings.claude = claude  # type: ignore[assignment]
        service.fake_claude = claude  # type: ignore[attr-defined]
        yield client, service, painter


def _photo(service: FrameService) -> Item:
    img = Image.new("RGB", PHOTO, (200, 40, 30))
    out = io.BytesIO()
    img.save(out, "JPEG", quality=95)
    return service.importer.add_upload(out.getvalue(), kind=ItemKind.PHOTO, title="Spacer")


def _shown(service: FrameService, item_id: str) -> tuple[float, float, float]:
    item = service.library.get(item_id)
    assert item is not None
    img = load_image(service.images.ensure_image(item, urgent=True))
    r, g, b = np.asarray(img.convert("RGB"), np.float32).reshape(-1, 3).mean(axis=0)
    return float(r), float(g), float(b)


def test_a_photo_painted_after_a_work_is_a_version_of_it(app: Any) -> None:
    client, service, painter = app
    work = _own(service)
    photo = _photo(service)

    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 200, resp.text
    item = resp.json()
    assert item["id"] == photo.id and item["kind"] == "photo"
    assert item["sharper"]["painted"] == work.id
    assert item["sharper"]["museum"] == "Namalowane według: Camille Corot"
    assert [p["after"] for p in item["paintings"]] == [work.id]
    assert item["paintings"][0]["url"] == item["sharper"]["url"]
    assert item["painted_photo"].startswith("owned:")
    # A painter's plan first (19.12): Claude sees the photo, the work and
    # its detail, with the manner in words (Corot has no card: the text
    # model's); the image model paints its words, in its shape, at 2K,
    # with the head it found as a close-up; nothing added.
    claude = service.fake_claude
    asked = claude.asked[0]
    assert asked["model"] == PLANNER
    words = asked["messages"][0]["content"][0]["text"]
    assert "Thick impasto strokes" in words and "Camille Corot" in words
    assert "Never add anything that is not in the photograph" in words
    assert sum(b["type"] == "image" for b in asked["messages"][0]["content"]) == 3
    prompt, size, shape, pictures = painter.painted[0]
    assert (size, shape, pictures) == ("2K", "4:5", 4)  # photo, work, detail, a face
    assert prompt.startswith("A close portrait in thick strokes. PLANNED.")
    assert "Images 4 to 4 are close-ups of the faces" in prompt
    assert "Do not add any person" in prompt
    assert item["paintings"][0]["idea"] == "Maluję Cię z bliska, w ciepłym świetle."
    assert item["paintings"][0]["usd"] == pytest.approx(0.098)
    assert _shown(service, photo.id)[0] < 100  # the painting (the negative) is shown

    stored = service.library.get(photo.id)
    assert stored is not None and ItemSummary.of(stored).painted

    # The manner is asked once per work, the plan every time.
    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 200, resp.text
    assert len(painter.described) == 1 and len(painter.painted) == 2
    assert len(claude.asked) == 2
    assert len(resp.json()["paintings"]) == 2
    # The second is painted from the photo, not from the first painting.
    assert _shown(service, photo.id)[0] < 100


def test_wersje_switch_back_to_the_photo_and_on(app: Any) -> None:
    client, service, _painter = app
    work = _own(service)
    photo = _photo(service)
    painted = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id}).json()
    url = painted["paintings"][0]["url"]

    resp = client.put(f"/api/library/items/{photo.id}/paint/shown", json={"url": ""})
    assert resp.status_code == 200, resp.text
    assert resp.json()["sharper"] is None
    assert _shown(service, photo.id)[0] > 150  # the photo as it came, not lost
    stored = service.library.get(photo.id)
    assert stored is not None and not ItemSummary.of(stored).painted

    resp = client.put(f"/api/library/items/{photo.id}/paint/shown", json={"url": url})
    assert resp.status_code == 200, resp.text
    assert resp.json()["sharper"]["painted"] == work.id
    assert _shown(service, photo.id)[0] < 100

    # "Wróć do własnego" of the card brings the photo back too.
    stored = service.library.get(photo.id)
    assert stored is not None
    service.sharper.keep_own(stored)
    assert _shown(service, photo.id)[0] > 150

    resp = client.put(f"/api/library/items/{photo.id}/paint/shown", json={"url": "owned:x.jpg"})
    assert resp.status_code == 404


def test_a_painting_deleted(app: Any) -> None:
    client, service, _painter = app
    work = _own(service)
    photo = _photo(service)
    painted = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id}).json()
    url = painted["paintings"][0]["url"]
    kept = service.images.owned / url.removeprefix("owned:")
    assert kept.is_file()

    resp = client.post(f"/api/library/items/{photo.id}/paint/drop", json={"url": url})
    assert resp.status_code == 200, resp.text
    assert resp.json()["paintings"] == [] and resp.json()["sharper"] is None
    assert not kept.exists()
    assert _shown(service, photo.id)[0] > 150


def test_what_is_not_painted(app: Any) -> None:
    client, service, painter = app
    work = _own(service)
    photo = _photo(service)

    resp = client.post(f"/api/library/items/{work.id}/paint", json={"after": work.id})
    assert resp.status_code == 422 and "not_photo" in resp.text

    painter.refuse = True
    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 422 and "refused" in resp.text
    stored = service.library.get(photo.id)
    assert stored is not None and stored.sharper is None and stored.paintings == []

    painter.refuse, painter.left = False, 0.0
    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 409


def test_the_sheet_offers_the_nine_styles(app: Any) -> None:
    client, service, painter = app
    photo = _photo(service)
    for n, manner in enumerate(MANNERS):
        for k, title in enumerate(("Another work", manner.titles[0].title())):
            service.library.upsert(
                Item(
                    id=f"aic:{9000 + 10 * n + k}",
                    kind=ItemKind.ARTWORK,
                    source="aic",
                    source_id=str(9000 + 10 * n + k),
                    title=title,
                    artist=manner.artist,
                    medium=manner.made[0] if manner.made else "",
                    image_url=OWN,
                    thumb_url=OWN_THUMB,
                )
            )
    resp = client.get(f"/api/library/items/{photo.id}/paint/styles")
    assert resp.status_code == 200, resp.text
    found = resp.json()
    assert found["enabled"] and found["usd"] == 0.15
    assert found["alike"] == []
    assert found["manners"] == [m.name for m in MANNERS]
    # Each style by its own work, the one its title names.
    assert [w["title"] for w in found["other"]] == [m.titles[0].title() for m in MANNERS]
    assert found["focus"] == [list(m.focus) for m in MANNERS]
    # Each style's artist has a card written by hand (19.12): nothing is
    # asked of the text model behind the sheet.
    assert all(card(w) for w in [service.library.get(o["id"]) for o in found["other"]] if w)
    time.sleep(0.2)
    assert painter.described == []


def _wait(done: Any, seconds: float = 10) -> bool:
    end = time.monotonic() + seconds
    while not done():
        assert time.monotonic() < end, "not done in time"
        time.sleep(0.05)
    return True


def test_a_style_s_technique_goes_before_its_title(app: Any) -> None:
    """Munch's Scream as a lithograph is no expressionist colour (16.12)."""
    _client, service, _painter = app
    for n, (title, medium) in enumerate((("The Scream", "lithograph"), ("Melancholy", "oil"))):
        service.library.upsert(
            Item(
                id=f"aic:{9500 + n}",
                kind=ItemKind.ARTWORK,
                source="aic",
                source_id=str(9500 + n),
                title=title,
                artist="Edvard Munch",
                medium=medium,
                image_url=OWN,
                thumb_url=OWN_THUMB,
            )
        )
    munch = next(m for m in MANNERS if m.artist == "Edvard Munch")
    found = service.paintings._work(munch)
    assert found is not None and found.title == "Melancholy"


def test_the_photo_s_shape() -> None:
    assert aspect(1200, 800) == "3:2"
    assert aspect(3024, 4032) == "3:4"
    assert aspect(1000, 1000) == "1:1"
    assert aspect(4000, 1800) == "21:9"


def test_a_plan_unread_is_asked_again_then_not_painted(app: Any) -> None:
    client, service, painter = app
    work = _own(service)
    photo = _photo(service)
    claude = service.fake_claude
    claude.plans = [None, {"prompt": "Paint it. PLANNED.", "aspect": "9:7", "faces": [[1, 2]]}]
    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 200, resp.text
    # An unknown shape is the photo's; a box that is no box is no face.
    prompt, _size, shape, pictures = painter.painted[0]
    assert (shape, pictures) == ("3:2", 3) and "close-ups" not in prompt
    assert len(claude.asked) == 2

    claude.plans = [None, None]
    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 422 and "failed" in resp.text


def test_without_claude_nothing_is_painted(app: Any) -> None:
    client, service, _painter = app
    work = _own(service)
    photo = _photo(service)
    service.paintings.claude = None
    resp = client.post(f"/api/library/items/{photo.id}/paint", json={"after": work.id})
    assert resp.status_code == 409 and "Anthropic" in resp.text
    resp = client.get(f"/api/library/items/{photo.id}/paint/styles")
    assert resp.json()["enabled"] is False


def test_the_faces_are_cut_with_a_margin() -> None:
    photo = Image.new("RGB", (1000, 500))
    cut = faces(photo, [(0.4, 0.2, 0.6, 0.6), (0.0, 0.0, 0.001, 0.001)])
    # 200×200 px and a quarter of it round each side.
    assert len(cut) == 1 and abs(cut[0].width - 300) <= 1 and cut[0].height == 300


def test_the_artists_cards() -> None:
    def by(artist: str) -> Item:
        return Item(id="x:1", kind=ItemKind.ARTWORK, source="x", source_id="1", artist=artist)

    assert card(by("Vincent van Gogh")) and card(by("Albrecht Dürer"))
    assert card(by("Henri de Toulouse-Lautrec")) and card(by("Paul Cézanne"))
    assert card(by("Camille Corot")) is None and card(by("")) is None
