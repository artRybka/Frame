"""The classics: paintings the world knows, brought in at night (classics.py)."""

from __future__ import annotations

from test_pools import museums as museums

from frame_server import classics as classics_module
from frame_server.classics import KEY, Classics
from frame_server.library import Item, ItemKind


def _commons(n: int) -> Item:
    url = f"https://wmc.invalid/{n % 4}.jpg"
    return Item(
        id=f"wmc:{1000 + n}",
        kind=ItemKind.ARTWORK,
        source="wmc",
        source_id=str(1000 + n),
        title=f"Famous painting {n}",
        artist=f"Famous Painter {n}",
        classification="Painting",
        image_url=url,
        thumb_url=url,
        width=3200,
        height=2400,
        year=1500 + n,
    )


def test_classics_come_in_the_most_known_first_and_known_ones_are_marked(
    museums,
    monkeypatch,
) -> None:
    service = museums
    library = service.library
    have = library.upsert(
        Item(
            id="met:1",
            kind=ItemKind.ARTWORK,
            source="met",
            source_id="1",
            title="The Harvesters",
            artist="Pieter Bruegel the Elder",
            classification="Painting",
            work_qid="Q1",
            pooled=True,
        )
    )
    listed = {
        "Q1": (40, "Bruegel Harvesters.jpg"),
        "Q2": (90, "Famous 2.jpg"),
        "Q3": (12, "Famous 3.jpg"),
        "Q4": (30, ""),  # no picture on Commons
    }
    monkeypatch.setattr(classics_module, "read", lambda http: listed)
    asked: list[list[str]] = []

    def files(self, names: dict[str, str]) -> dict[str, Item]:
        asked.append(list(names))
        return {q: _commons(int(q[1:])) for q in names}

    monkeypatch.setattr(Classics, "_files", files)
    monkeypatch.setattr(classics_module, "A_NIGHT", 1)
    classics = Classics(library, service.importer)

    marked, brought = classics.at_night()
    assert (marked, brought) == (1, 1)
    assert library.get(have.id).highlight
    assert asked == [["Q2"]]  # the most known first, a night's share
    taken = library.get("wmc:1002")
    assert taken is not None and taken.highlight and taken.work_qid == "Q2" and taken.pooled

    assert classics.at_night() == (0, 1)  # the next night the next one
    assert asked[-1] == ["Q3"]
    assert classics.at_night() == (0, 0)  # Q4 has no picture: left out
    assert sorted(library.get_state(KEY)["done"]) == ["Q1", "Q2", "Q3"]


def test_a_full_catalogue_takes_no_classics(museums, monkeypatch) -> None:
    monkeypatch.setattr(classics_module, "read", lambda http: {"Q2": (90, "x.jpg")})
    classics = Classics(museums.library, museums.importer, full=lambda: True)
    assert classics.at_night() == (0, 0)
    assert museums.library.get_state(KEY) is None


def test_a_part_of_the_list_cut_off_is_asked_again() -> None:
    import httpx

    from frame_server.classics import QUERIES, read

    whole = (
        "?w\t?n\t?img\n"
        "<http://www.wikidata.org/entity/Q12418>\t146\t"
        "<http://commons.wikimedia.org/wiki/Special:FilePath/Mona%20Lisa.jpg>\n"
        "<http://www.wikidata.org/entity/Q9>\t9\t\n"
    )
    answers = iter([whole[:60], *[whole] * len(QUERIES)])
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.params["query"])
        return httpx.Response(200, text=next(answers))

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        works = read(http, sleep=lambda s: None)
    assert len(asked) == len(QUERIES) + 1 and asked[0] == asked[1]
    assert works == {"Q12418": (146, "Mona Lisa.jpg"), "Q9": (9, "")}
