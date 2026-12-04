"""Haiku at the catalogue's door and in its night audit, and the
background's questions asked at night (Mateusz 2026-11-10: "wdrażamy: K1,
A1, O1, K4"; A1, Szukaj by a sentence, gave way to Szukaj by how a work
looks on 2026-11-13, ``test_looks``)."""

from __future__ import annotations

from types import SimpleNamespace
from typing import Any

from fastapi.testclient import TestClient
from PIL import Image
from test_ai import FakeAnthropic, _message, fake  # noqa: F401  (fixture)

from frame_server.ai import AiConfigUpdate
from frame_server.ai.client import HAIKU
from frame_server.ai.keywords import KIND as KEYWORDS
from frame_server.library.models import Item, ItemKind, PhotoInfo
from frame_server.library.verdict import Place, against
from frame_server.service import FrameService


def _answer(client: FakeAnthropic, data: dict[str, Any]) -> None:
    """Every question of every batch answered with ``data``."""

    def results(batch_id: str) -> list[SimpleNamespace]:
        return [
            SimpleNamespace(
                custom_id=r["custom_id"],
                result=SimpleNamespace(type="succeeded", message=_message(data)),
            )
            for r in client.batches[batch_id]
        ]

    client.messages.batches.results = results


def _work(service: FrameService, item_id: str, **fields: Any) -> Item:
    source, _, source_id = item_id.partition(":")
    fields.setdefault("kind", ItemKind.ARTWORK)
    item = Item(
        id=item_id,
        source=source,
        source_id=source_id,
        thumb_url=f"https://example.org/{source_id}.jpg",
        **fields,
    )
    path = service.images.thumb_path(item)
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.new("RGB", (64, 48), (120, 90, 60)).save(path, "JPEG")
    return service.library.upsert(item)


NOTHING = {
    "why": "A landscape painting",
    "postal": False,
    "diagram": False,
    "text": False,
    "room": False,
    "grey_copy": False,
    "not_art": False,
    "confidence": 0.9,
}
STAMP = {**NOTHING, "why": "A postage stamp with a still life", "postal": True}


# -- K1: the gatekeeper ----------------------------------------------------------------


def test_only_gathering_sources_are_asked_the_owners_first(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "met:1", title="Museum's own")
    _work(service, "europeana:2", title="Martwa natura", pooled=True)
    _work(service, "wmc:3", title="Kept", pooled=False)
    _work(service, "europeana:4", title="Znaczek", classification="stamp", pooled=True)
    asked = [i.id for i in service.gatekeeper.candidates({})]
    assert asked == ["wmc:3", "europeana:2"]  # the rules' stamp is out already


def test_the_critic_confirms_before_a_picture_is_set_aside(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "europeana:2", title="Martwa natura", pooled=True)
    keeper = service.gatekeeper
    assert keeper.collect() is None
    assert keeper.order()
    assert not keeper.order()  # one batch at a time
    asked = fake.batches["batch_1"]
    assert len(asked) == 1 and asked[0]["params"]["model"] == HAIKU
    assert '"postal"' in asked[0]["params"]["system"][0]["text"]
    assert keeper.collect() is False

    fake.ended = True
    _answer(fake, STAMP)
    assert keeper.collect() is True
    assert keeper.state()["claims"]["europeana:2"]["seen_as"] == "postal"
    item = service.library.get("europeana:2")
    assert item is not None and not item.seen_as  # not before the critic

    assert keeper.order()
    critic = fake.batches["batch_2"][0]["params"]
    assert "evidence against the claim" in critic["system"][0]["text"]
    assert "postage stamp" in str(critic["messages"])
    _answer(fake, {"why": "Perforated edges", "verdict": "confirm", "confidence": 0.9})
    assert keeper.collect() is True
    item = service.library.get("europeana:2")
    assert item is not None and item.seen_as == "postal" and against(item, Place.SOUGHT)
    (written,) = keeper.written()
    assert written["id"] == "europeana:2" and written["seen_as"] == "postal"
    assert not keeper.order()  # nothing left
    assert service.claude.spending.by_kind()["gatekeeper"] > 0


def test_a_claim_about_a_work_gone_since_does_not_stop_the_gatekeeper(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    # The night of 2026-12-02 on his NAS: "gatekeeper in 0.0 s", nothing
    # asked with 32 252 works waiting, and 0.0001 USD in the whole period.
    # A claim waited for the critic, its work was trimmed from the catalogue
    # meanwhile, and the claim was dropped only in passing, never written:
    # every round after that was "the critic's, with nothing to ask".
    _work(service, "europeana:2", title="Martwa natura", pooled=True)
    _work(service, "europeana:3", title="Pejzaż", pooled=True)
    keeper = service.gatekeeper
    assert keeper.order()
    fake.ended = True
    _answer(fake, STAMP)
    assert keeper.collect() is True
    assert set(keeper.state()["claims"]) == {"europeana:2", "europeana:3"}
    service.library.delete("europeana:2")
    service.library.delete("europeana:3")
    _work(service, "europeana:4", title="Portret", pooled=True)
    _work(service, "europeana:5", title="Akt", pooled=True)
    # The claims of works that are gone are forgotten for good, and the
    # judge is asked about what waits.
    assert keeper.order()
    order = keeper.state()["order"]
    assert not order["critic"] and set(order["ids"].values()) == {"europeana:4", "europeana:5"}
    assert not keeper.state().get("claims")
    # One gone among claims that stand: the critic is asked about the rest.
    assert keeper.collect() is True
    assert set(keeper.state()["claims"]) == {"europeana:4", "europeana:5"}
    service.library.delete("europeana:4")
    assert keeper.order()
    order = keeper.state()["order"]
    assert order["critic"] and set(order["ids"].values()) == {"europeana:5"}
    assert set(keeper.state()["claims"]) == {"europeana:5"}


def test_a_round_of_thousands_goes_as_several_batches(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
    monkeypatch: Any,
) -> None:
    # Mateusz 2026-12-02: "Podnieś." A round asks about 5000 works, and a
    # question carries its picture: one batch of them all would be over what
    # the Batch API takes (256 MB), so the round is sent a thousand at a time.
    for n in range(1, 6):
        _work(service, f"europeana:{n}", title=f"Pejzaż {n}", pooled=True)
    keeper = service.gatekeeper
    assert keeper.per_night == 5000 and keeper.chunk == 1000
    keeper.chunk = 2
    assert keeper.order()
    assert [len(b) for b in fake.batches.values()] == [2, 2, 1]
    order = keeper.state()["order"]
    assert [order["batch"], *order["more"]] == list(fake.batches)
    assert len(set(order["ids"])) == 5 and len(set(order["ids"].values())) == 5
    assert not keeper.order()  # one round at a time
    # The round is put in whole, once every batch of it ended.
    ended = {"batch_1"}
    monkeypatch.setattr(
        fake.messages.batches,
        "retrieve",
        lambda batch_id: SimpleNamespace(
            processing_status="ended" if batch_id in ended else "in_progress",
            request_counts=SimpleNamespace(succeeded=0, errored=0, canceled=0, expired=0),
        ),
    )
    _answer(fake, NOTHING)
    assert keeper.collect() is False and not keeper.state().get("asked")
    ended.update(fake.batches)
    assert keeper.collect() is True
    assert len(keeper.asked()) == 5 and keeper.tally["nothing"] == 5
    assert not keeper.state().get("order")


def test_a_batch_that_could_not_go_leaves_the_rest_for_the_next_round(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
    monkeypatch: Any,
) -> None:
    for n in range(1, 6):
        _work(service, f"europeana:{n}", title=f"Pejzaż {n}", pooled=True)
    keeper = service.gatekeeper
    keeper.chunk = 2
    send = keeper.send
    went: list[int] = []

    def second_fails(requests: list[dict[str, Any]]) -> str | None:
        went.append(len(requests))
        return None if len(went) == 2 else send(requests)

    monkeypatch.setattr(keeper, "send", second_fails)
    assert keeper.order()
    order = keeper.state()["order"]
    assert went == [2, 2] and order["more"] == [] and len(order["ids"]) == 2
    fake.ended = True
    _answer(fake, NOTHING)
    assert keeper.collect() is True and len(keeper.asked()) == 2
    assert keeper.order()  # the other three
    assert len(keeper.state()["order"]["ids"]) == 3


def test_new_works_are_asked_about_along_the_way(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    # Mateusz 2026-12-01: „batch przecież też możemy puszczać co 10 dzieł”.
    import threading
    import time

    from frame_server.night import Night

    _work(service, "europeana:1", title="Waited before", pooled=True)
    _work(service, "europeana:2", title="Martwa natura", pooled=True)
    _work(service, "met:3", title="Museum's own", pooled=True)
    keeper = service.gatekeeper
    night = Night(threading.Event(), time.monotonic() + 60, asked=True)
    # The first ten: only they are asked about, and of them what the
    # gatekeeper looks at; what waited before is the night's own round's.
    came = {"europeana:2", "met:3"}
    assert keeper.along(came, night)
    assert set(keeper.state()["order"]["ids"].values()) == {"europeana:2"}
    # The next ten come while the answer is on its way: nothing is waited
    # for, and one batch goes at a time.
    _work(service, "europeana:4", title="Pejzaż", pooled=True)
    came |= {"europeana:4"}
    assert not keeper.along(came, night)
    assert len(fake.batches) == 1
    # The answer is there: put in, and its claim goes to the critic; the
    # new works wait their turn.
    fake.ended = True
    _answer(fake, STAMP)
    assert not keeper.along(came, night)
    order = keeper.state()["order"]
    assert order["critic"] and set(order["ids"].values()) == {"europeana:2"}
    _answer(fake, {"why": "Perforated edges", "verdict": "confirm", "confidence": 0.9})
    # Then the works that came meanwhile.
    assert keeper.along(came, night)
    item = service.library.get("europeana:2")
    assert item is not None and item.seen_as == "postal"
    order = keeper.state()["order"]
    assert not order["critic"] and set(order["ids"].values()) == {"europeana:4"}
    _answer(fake, NOTHING)
    assert keeper.along(came, night)  # put in, nothing more to ask
    assert not keeper.state().get("order")
    assert keeper.tally == {"nothing": 1, "claims": 1, "written": 1, "rejected": 0}
    assert "europeana:1" not in keeper.state()["asked"]
    # The night's own round after the draws keeps what was counted along.
    keeper.at_night(night)
    assert "europeana:1" in keeper.state()["asked"]
    assert keeper.tally["written"] == 1 and keeper.tally["nothing"] == 2


def test_a_rejected_claim_and_an_artwork_change_nothing(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "wmc:1", pooled=True)
    _work(service, "wmc:2", pooled=True)
    keeper = service.gatekeeper
    fake.ended = True

    def results(batch_id: str) -> list[SimpleNamespace]:
        data = {"w0": STAMP, "w1": NOTHING}
        return [
            SimpleNamespace(
                custom_id=r["custom_id"],
                result=SimpleNamespace(
                    type="succeeded",
                    message=_message(
                        data.get(r["custom_id"], NOTHING)
                        if batch_id == "batch_1"
                        else {"why": "A painting", "verdict": "reject", "confidence": 0.7}
                    ),
                ),
            )
            for r in fake.batches[batch_id]
        ]

    fake.messages.batches.results = results
    assert keeper.order() and keeper.collect()
    assert len(keeper.state()["claims"]) == 1
    assert keeper.order() and keeper.collect()
    for item_id in ("wmc:1", "wmc:2"):
        item = service.library.get(item_id)
        assert item is not None and not item.seen_as and not against(item, Place.SOUGHT)
    assert keeper.written() == []
    assert not keeper.order()  # both asked, neither again


def test_the_owner_brings_a_work_back_for_good(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "wmc:1", pooled=True)
    service.library.update("wmc:1", seen_as="text")
    service.gatekeeper.state()  # nothing else known
    assert service.gatekeeper.bring_back("wmc:1")
    item = service.library.get("wmc:1")
    assert item is not None and not item.seen_as and not against(item, Place.SOUGHT)
    assert service.gatekeeper.candidates({}) == []  # never asked again


def test_a_reimported_work_keeps_what_was_seen(service: FrameService) -> None:
    item = _work(service, "wmc:1", pooled=True, image_url="https://example.org/1.jpg")
    service.library.update("wmc:1", seen_as="room")
    service.library.upsert(item.model_copy(update={"title": "Again"}))
    again = service.library.get("wmc:1")
    assert again is not None and again.seen_as == "room"


def test_the_switch_and_no_key_ask_nothing(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "wmc:1", pooled=True)
    service.ai_config.update(AiConfigUpdate(gatekeeper=False))
    assert not service.gatekeeper.order()
    service.ai_config.update(AiConfigUpdate(gatekeeper=True))
    service.ai_config.set_key(None)
    assert not service.gatekeeper.order()
    assert fake.batches == {}


def test_the_review_list_in_the_app(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    from frame_server.web import create_app

    app = create_app(service.settings)
    app.state.service = service
    _work(service, "wmc:1", title="Bekendmaking", pooled=True)
    service.library.update("wmc:1", seen_as="text")
    state = service.gatekeeper.state()
    state["written"] = [{"id": "wmc:1", "at": "2026-11-10T02:00:00+00:00", "seen_as": "text"}]
    service.gatekeeper._save(state)
    with TestClient(app) as client:
        review = client.get("/api/ai/review").json()
        (entry,) = review["set_aside"]
        assert entry["item"]["id"] == "wmc:1"
        assert entry["seen_as_name"] == "Strona z tekstem albo dokument"
        assert client.get("/api/ai").json()["review_count"] == 1
        summary = client.get("/api/ai/summary").json()  # Konfiguracja's list
        assert summary["review_count"] == 1 and summary["running"] is None
        after = client.post("/api/ai/review/wmc:1/bring-back").json()
        assert after["set_aside"] == []
    item = service.library.get("wmc:1")
    assert item is not None and not item.seen_as


def test_one_choice_for_many_works_of_the_review_list(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    """Mateusz 2026-12-04: „W »do sprawdzenia« potrzebuje opcji grupowego
    oznaczania decyzji”."""
    from frame_server.web import create_app

    app = create_app(service.settings)
    app.state.service = service
    for n in range(1, 6):
        _work(service, f"louvre:{n}", title=f"Tył {n}", pooled=True)
        service.library.update(f"louvre:{n}", seen_as="back")
    state = service.gatekeeper.state()
    state["written"] = [
        {"id": f"louvre:{n}", "at": "2026-12-02T11:24:00+00:00", "seen_as": "back"}
        for n in range(1, 6)
    ]
    service.gatekeeper._save(state)
    _work(service, "met:9", title="Pejzaż")
    service.audit.state()  # the audit's list: one finding
    audit = service.audit.state()
    audit["written"] = [{"id": "met:9", "at": "2026-12-02T03:00:00+00:00", "problems": []}]
    service.audit._save(audit)
    with TestClient(app) as client:
        ask = {"action": "dismiss", "item_ids": ["louvre:1", "louvre:2", "met:9"]}
        after = client.post("/api/ai/review/many", json=ask).json()
        assert [e["item"]["id"] for e in after["set_aside"]] == ["louvre:3", "louvre:4", "louvre:5"]
        assert after["findings"] == []
        ask = {"action": "bring_back", "item_ids": ["louvre:3", "louvre:3", "gone:1"]}
        after = client.post("/api/ai/review/many", json=ask).json()
        assert [e["item"]["id"] for e in after["set_aside"]] == ["louvre:4", "louvre:5"]
        after = client.post(
            "/api/ai/review/many", json={"action": "hide", "item_ids": ["louvre:4"]}
        ).json()
        assert [e["item"]["id"] for e in after["set_aside"]] == ["louvre:5"]
        bad = client.post("/api/ai/review/many", json={"action": "eat", "item_ids": []})
        assert bad.status_code == 422
    dismissed, back, hidden = (service.library.get(f"louvre:{n}") for n in (1, 3, 4))
    assert dismissed is not None and dismissed.seen_as == "back"  # the call stands
    assert back is not None and not back.seen_as
    assert "louvre:3" in service.gatekeeper.kept_by_owner()  # never asked again
    assert hidden is not None and hidden.excluded


# -- O1: the background's questions at night ---------------------------------------------------


def test_keywords_nobody_waits_for_go_at_night_for_half_the_price(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "met:kept")
    _work(service, "icloud:1", kind=ItemKind.PHOTO, photo=PhotoInfo(caption="Zakopane"))
    assert service.ai.progress(KEYWORDS).waiting == 2
    assert service.ai.sweep() == 0  # not one at a time by day
    assert service.ai.order_night() == 2
    (requests,) = fake.batches.values()
    assert len(requests) == 2
    assert service.ai.order_night() == 0  # already in a batch
    fake.ended = True
    assert service.ai.poll_batches() == 2
    assert service.ai.progress(KEYWORDS).waiting == 0
    assert fake.asked == []  # nothing asked at full price


def test_a_batch_ordered_ahead_is_collected_when_the_turn_comes(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    """The night orders the gatekeeper's batch before the pictures are
    looked at (40 minutes) and puts the answers in afterwards, without
    another wait: then the critic, in the same night."""
    import threading
    import time

    from frame_server.night import Night

    _work(service, "europeana:2", title="Martwa natura", pooled=True)
    keeper = service.gatekeeper
    keeper.ahead()
    assert list(fake.batches) == ["batch_1"]
    keeper.ahead()  # again: one batch at a time
    assert list(fake.batches) == ["batch_1"]

    # Meanwhile the batch ended.
    fake.ended = True
    _answer(fake, STAMP)
    slept: list[float] = []

    class Quick(Night):
        def quiet(self) -> bool:
            return True

        def sleep(self, seconds: float) -> bool:
            slept.append(seconds)
            _answer(fake, {"why": "Perforated edges", "verdict": "confirm", "confidence": 0.9})
            return True

    keeper.at_night(Quick(threading.Event(), time.monotonic() + 600))
    item = service.library.get("europeana:2")
    assert item is not None and item.seen_as == "postal"
    assert len(slept) == 1  # waited for the critic only
    assert keeper.tally["claims"] == 1 and keeper.tally["written"] == 1


def test_the_judge_is_not_asked_about_what_the_gatekeeper_set_aside(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
    monkeypatch: Any,
) -> None:
    _work(service, "openverse:1", title="Symbol", artist="A")
    _work(service, "openverse:2", title="Symbol, bold", artist="A")
    _work(service, "wmc:3", title="Pejzaż", artist="B")
    _work(service, "wikiart:4", title="Landscape", artist="B")
    suspects = {"openverse:1|openverse:2": {"why": "hash"}, "wikiart:4|wmc:3": {"why": "fit"}}
    service.library.set_state("twins_suspects", suspects)
    assert len(service.twins_judge._pairs({})) == 2
    service.library.update("openverse:2", seen_as="not_art")
    assert [key for key, *_ in service.twins_judge._pairs({})] == ["wikiart:4|wmc:3"]
    assert list(service.twins.suspects()) == ["wikiart:4|wmc:3"]  # forgotten for good


# -- covers, bindings and empty pages of the museums (Mateusz 2026-11-14) -------------

COVER = {"why": "A closed cloth cover of a sketchbook", "blank": True, "confidence": 0.9}


def test_a_museums_bound_object_is_asked_only_whether_it_is_a_cover(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "mnk:1", title="Szkicownik nr 8 - informacje ogólne", pooled=True)
    _work(service, "mnw:2", title="Pejzaż", credit="MNW, Rys.Pol. 16134/1-24", pooled=True)
    _work(service, "met:3", title="Wheat Field", classification="Painting", pooled=True)
    _work(service, "europeana:4", title="Martwa natura", pooled=True)
    keeper = service.gatekeeper
    assert sorted(i.id for i in keeper.candidates({})) == ["europeana:4", "mnk:1", "mnw:2"]
    assert [i.id for i in keeper.candidates({})][:2] in (["mnk:1", "mnw:2"], ["mnw:2", "mnk:1"])
    assert keeper.order()
    by_id = {r["custom_id"]: r["params"] for r in fake.batches["batch_1"]}
    museum_text = next(
        p["system"][0]["text"] for p in by_id.values() if "Szkicownik" in str(p["messages"])
    )
    assert '"blank"' in museum_text and '"postal"' not in museum_text
    gathering = next(p for p in by_id.values() if "Martwa natura" in str(p["messages"]))
    assert all(f'"{key}"' in gathering["system"][0]["text"] for key in ("postal", "blank"))


def test_a_museums_work_is_set_aside_as_a_cover_and_nothing_else(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "mnk:1", title="Szkicownik nr 8", classification="Drawing", pooled=True)
    _work(service, "mnk:2", title="Album z rysunkami", classification="Drawing", pooled=True)
    keeper = service.gatekeeper
    fake.ended = True

    def results(batch_id: str) -> list[SimpleNamespace]:
        judge = {"w0": {**COVER, "postal": True}, "w1": {**STAMP, "blank": False}}
        out = []
        for r in fake.batches[batch_id]:
            if batch_id == "batch_1":
                data = judge[r["custom_id"]]
            else:
                data = {"why": "A plain closed cover", "verdict": "confirm", "confidence": 0.9}
            out.append(
                SimpleNamespace(
                    custom_id=r["custom_id"],
                    result=SimpleNamespace(type="succeeded", message=_message(data)),
                )
            )
        return out

    fake.messages.batches.results = results
    first = [i.id for i in keeper.candidates({})]
    assert keeper.order() and keeper.collect()
    claims = keeper.state()["claims"]
    assert list(claims) == [first[0]]  # a stamp is never claimed of a museum's work
    assert claims[first[0]]["seen_as"] == "blank"
    assert keeper.order()
    critic = fake.batches["batch_2"][0]["params"]
    assert "closed cover, binding" in str(critic["messages"])
    assert keeper.collect()
    item = service.library.get(first[0])
    assert item is not None and item.seen_as == "blank"
    for place in (Place.LISTED, Place.FOUND, Place.PROPOSED, Place.SOUGHT, Place.STUDIED):
        assert against(item, place)
    # had the owner kept it, his lists and Szukaj would still show it
    assert not against(item, Place.LISTED, kept=True)
    assert not against(item, Place.FOUND, kept=True)
    assert against(item, Place.PROPOSED, kept=True)
    (written,) = keeper.written()
    assert written["seen_as"] == "blank"
    other = service.library.get(first[1])
    assert other is not None and not other.seen_as
    # a museum's work is never written as anything else
    assert not keeper.write(other, {"seen_as": "postal"})


def test_works_that_look_like_a_cover_set_aside_are_asked_too(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "mnw:1", title="Starannie wydane ilustracje", classification="Print")
    _work(service, "mnw:2", title="Pejzaż zimowy", classification="Print", pooled=True)
    keeper = service.gatekeeper
    assert keeper.candidates({}) == []  # no word names a bound object
    state = keeper.state()
    state["written"] = [{"id": "mnw:9", "seen_as": "blank"}, {"id": "wmc:8", "seen_as": "postal"}]
    keeper._save(state)
    asked: list[str] = []

    def alike(item_id: str, limit: int) -> list[str]:
        asked.append(item_id)
        return ["mnw:1"]

    keeper.alike = alike
    assert [i.id for i in keeper.candidates({})] == ["mnw:1"]
    assert asked == ["mnw:9"]  # only covers' look-alikes


def test_the_gatekeeper_asks_szukaj_wygladem_for_look_alikes(service: FrameService) -> None:
    assert service.gatekeeper.alike == service.looks.near_ids


# -- diagrams, plans and maps (Mateusz 2026-11-14) ---------------------------------------

PLAN = {"why": "A floor plan with coloured circles and a legend", "diagram": True}


def test_works_asked_before_are_asked_only_about_diagrams(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _work(service, "europeana:1", title="Martwa natura", pooled=True)
    _work(service, "openverse:2", title="Lageplan Wolfsschanze", pooled=True)
    _work(service, "europeana:3", title="Pejzaż", pooled=True)
    _work(service, "mnk:4", title="Szkicownik nr 8", classification="Drawing", pooled=True)
    keeper = service.gatekeeper
    state = keeper.state()
    state["asked"] = {
        "europeana:1": {"v": 1, "at": "2026-11-12"},
        "openverse:2": {"v": 1, "at": "2026-11-12"},
        "mnk:4": {"v": 1, "at": "2026-11-14"},  # nothing new to ask a museum's
    }
    keeper._save(state)
    # what may be a plan first; a museum's work asked before is not asked again
    assert [i.id for i in keeper.candidates(keeper.asked())][:1] == ["openverse:2"]
    assert sorted(i.id for i in keeper.candidates(keeper.asked())) == [
        "europeana:1",
        "europeana:3",
        "openverse:2",
    ]
    assert keeper.order()
    texts = {
        str(r["params"]["messages"]): r["params"]["system"][0]["text"]
        for r in fake.batches["batch_1"]
    }
    asked_before = next(t for m, t in texts.items() if "Martwa natura" in m)
    assert '"diagram"' in asked_before and '"postal"' not in asked_before
    never = next(t for m, t in texts.items() if "Pejzaż" in m)
    assert all(f'"{key}"' in never for key in ("postal", "diagram", "blank"))

    fake.ended = True
    _answer(fake, PLAN)
    assert keeper.collect()
    assert set(keeper.state()["claims"]) == {"europeana:1", "europeana:3", "openverse:2"}
    assert keeper.asked()["europeana:1"]["v"] == keeper.version
    _answer(fake, {"why": "A plan with a legend", "verdict": "confirm", "confidence": 0.9})
    assert keeper.order() and keeper.collect()
    item = service.library.get("openverse:2")
    assert item is not None and item.seen_as == "diagram"
    for place in (Place.LISTED, Place.FOUND, Place.PROPOSED, Place.SOUGHT, Place.STUDIED):
        assert against(item, place)
    assert not keeper.order()  # nothing left: the museum's work stays asked


def test_a_museums_work_is_never_set_aside_as_a_plan(service: FrameService) -> None:
    item = _work(service, "rijks:1", title="Map of Amsterdam", classification="map", pooled=True)
    assert not service.gatekeeper.write(item, {"seen_as": "diagram"})
    assert "diagram" not in service.gatekeeper.question(item)["system"][0]["text"]


# -- the back of a painting (Mateusz 2026-12-01) ----------------------------------------

BACK = {"why": "The bare back of a wooden panel with two butterfly keys", "back": True}


def test_the_back_of_a_painting_is_asked_only_of_works_that_may_be_one(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    lucan = (
        "https://commons.wikimedia.org/wiki/File:Leonardo_da_Vinci_LUCAN_self-portrait_REVERSE.jpg"
    )
    _work(service, "wmc:1", title="Lucan portrait of Leonardo da Vinci", url=lucan, pooled=True)
    _work(service, "wmc:2", title="Pejzaż", pooled=True)
    _work(
        service, "louvre:3", title="Femme tenant une coupe", classification="Painting", pooled=True
    )
    _work(service, "mnw:4", title="Ikona", classification="Painting", pooled=True)
    keeper = service.gatekeeper
    state = keeper.state()
    # asked by version 2: nothing new to ask but the back, and only of a
    # work whose words or look say it may be one
    state["asked"] = {k: {"v": 2, "at": "2026-11-30"} for k in ("wmc:1", "wmc:2")}
    keeper._save(state)
    assert [i.id for i in keeper.candidates(keeper.asked())] == ["wmc:1"]
    looked: list[tuple[str, int]] = []

    def described(text: str, limit: int) -> list[str]:
        looked.append((text, limit))
        return ["louvre:3", "wmc:2"]

    keeper.described = described
    found = [i.id for i in keeper.candidates(keeper.asked())]
    assert found[:2] in (["louvre:3", "wmc:2"], ["wmc:2", "louvre:3"]) and "wmc:1" in found
    assert "mnw:4" not in found  # a museum's painting nothing points to
    assert {t for t, _ in looked} == set(keeper.BACK_WORDS)
    assert keeper.order()
    texts = {
        str(r["params"]["messages"]): r["params"]["system"][0]["text"]
        for r in fake.batches["batch_1"]
    }
    pejzaz = next(t for m, t in texts.items() if "Pejzaż" in m)
    assert '"back"' in pejzaz and '"postal"' not in pejzaz
    louvre = next(t for m, t in texts.items() if "Femme" in m)
    assert '"back"' in louvre and '"postal"' not in louvre

    fake.ended = True
    _answer(fake, BACK)
    assert keeper.collect()
    assert set(keeper.state()["claims"]) == {"louvre:3", "wmc:1", "wmc:2"}
    _answer(fake, {"why": "Bare wood, no picture", "verdict": "confirm", "confidence": 0.9})
    assert keeper.order() and keeper.collect()
    item = service.library.get("louvre:3")
    assert item is not None and item.seen_as == "back"  # a museum's too
    assert against(item, Place.LISTED)


def test_the_gatekeeper_asks_siglip_for_backs(service: FrameService) -> None:
    assert service.gatekeeper.described == service.looks.described_ids
