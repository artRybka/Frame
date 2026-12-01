"""The judge of copies at night (frame_server.ai.twins_judge.NightJudge):
what the pictures could not settle, Haiku and Haiku as the critic (Mateusz
2026-11-10 13:48)."""

from __future__ import annotations

from types import SimpleNamespace
from typing import Any

from test_ai import FakeAnthropic, _message, fake  # noqa: F401  (fixture)
from test_sharper import _print
from test_twins import _work

from frame_server.ai import AiConfigUpdate
from frame_server.ai.client import HAIKU, SONNET
from frame_server.ai.twins_judge import STATE_KEY, NightJudge
from frame_server.library.twins import pair_key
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


def _strip(service: FrameService) -> str:
    """A painting and a strip of it, both from Commons: neither surely the
    whole, so the pictures leave the pair to the judge."""
    painting = _print(11, (600, 700))
    _work(service, "wmc:1", painting, title="Kobieta czytająca list")
    _work(service, "wmc:2", painting.crop((150, 0, 400, 700)), title="Czytająca")
    service.twins.look()
    return pair_key("wmc:1", "wmc:2")


def test_what_the_pictures_cannot_settle_is_left_to_the_judge(service: FrameService) -> None:
    key = _strip(service)
    assert key in service.twins.suspects()
    for item_id in ("wmc:1", "wmc:2"):
        item = service.library.get(item_id)
        assert item is not None and not item.detail_of and not item.copy_of
    service.twins.drop_suspects([key])
    assert key not in service.twins.suspects()


def test_the_critic_confirms_before_a_picture_is_hidden(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _strip(service)
    judge: NightJudge = service.twins_judge
    assert judge.collect() is None  # nothing ordered yet

    assert judge.order()
    assert not judge.order()  # one batch at a time
    asked = next(iter(fake.batches.values()))
    assert len(asked) == 1 and asked[0]["params"]["model"] == HAIKU
    assert "Picture A" in str(asked[0]["params"]["messages"])
    assert judge.collect() is False  # still running

    fake.ended = True
    _answer(fake, {"why": "B is a strip of A", "kind": "part", "whole": "A", "confidence": 0.9})
    assert judge.collect() is True
    assert judge.state()["claims"] == {key: "b_detail_of_a"}
    strip = service.library.get("wmc:2")
    assert strip is not None and not strip.detail_of  # not before the critic

    assert judge.order()  # the critic's question
    critic = fake.batches["batch_2"][0]["params"]
    assert critic["model"] == HAIKU
    assert "B lies within A" in str(critic["messages"])
    assert "evidence against the claim" in critic["system"][0]["text"]
    _answer(fake, {"why": "Figures match", "verdict": "confirm", "confidence": 0.9})
    assert judge.collect() is True
    strip = service.library.get("wmc:2")
    assert strip is not None and strip.detail_of == "wmc:1"
    judged = judge.state()["judged"][key]
    assert judged["critic"] == "confirm" and judged["written"] is True
    assert key not in service.twins.suspects()
    assert not judge.order()  # nothing left
    assert service.claude.spending.by_kind()["twins.judge"] > 0


def test_a_claim_the_critic_rejects_changes_nothing(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _strip(service)
    judge: NightJudge = service.twins_judge
    fake.ended = True
    _answer(fake, {"why": "one painting", "kind": "same", "whole": "none", "confidence": 0.8})
    assert judge.order() and judge.collect()
    _answer(fake, {"why": "B is a fragment of its own", "verdict": "reject", "confidence": 0.8})
    assert judge.order() and judge.collect()
    for item_id in ("wmc:1", "wmc:2"):
        item = service.library.get(item_id)
        assert item is not None and not item.detail_of and not item.copy_of
    assert judge.state()["judged"][key]["critic"] == "reject"
    assert key not in service.twins.suspects()


def test_new_works_pairs_are_asked_along_the_way(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    # Mateusz 2026-12-01: „batch przecież też możemy puszczać co 10 dzieł”.
    import threading
    import time

    from frame_server.night import Night

    key = _strip(service)
    judge: NightJudge = service.twins_judge
    # A pair kept apart before waits for its second opinion: the night's
    # own round's (a dearer model), never asked along the way.
    state = judge.state()
    state["second"] = {"wmc:8|wmc:9": "different"}
    judge._save(state)
    night = Night(threading.Event(), time.monotonic() + 60, asked=True)
    # Pairs of other works wait for the night's own round.
    assert judge.along({"wmc:7"}, night)  # nothing of it to ask
    assert not fake.batches
    # A pair with a work that just came is asked at once, by Haiku.
    assert judge.along({"wmc:2"}, night)
    order = judge.state()["order"]
    assert list(order["pairs"].values()) == [key] and not order["second"]
    assert fake.batches["batch_1"][0]["params"]["model"] == HAIKU
    assert not judge.along({"wmc:2"}, night)  # on its way: not waited for
    fake.ended = True
    _answer(fake, {"why": "B is a strip of A", "kind": "part", "whole": "A", "confidence": 0.9})
    assert not judge.along({"wmc:2"}, night)  # put in, and the critic asked
    assert judge.state()["order"]["critic"]
    _answer(fake, {"why": "Figures match", "verdict": "confirm", "confidence": 0.9})
    assert judge.along({"wmc:2"}, night)
    assert not judge.state().get("order")
    strip = service.library.get("wmc:2")
    assert strip is not None and strip.detail_of == "wmc:1"
    assert "wmc:8|wmc:9" in judge.state()["second"]


def test_two_works_kept_apart_are_never_asked_again(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _strip(service)
    judge: NightJudge = service.twins_judge
    fake.ended = True
    _answer(fake, {"why": "two works", "kind": "different", "whole": "none", "confidence": 0.9})
    assert judge.order() and judge.collect()
    assert judge.state()["judged"][key]["judge"] == "different"
    assert not judge.state().get("claims")
    assert not judge.order()
    assert len(fake.batches) == 1


def test_the_switch_and_no_key_ask_nothing(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    _strip(service)
    service.ai_config.update(AiConfigUpdate(twins_judge=False))
    assert not service.twins_judge.order()
    service.ai_config.update(AiConfigUpdate(twins_judge=True))
    service.ai_config.set_key(None)
    assert not service.twins_judge.order()
    assert fake.batches == {}
    assert service.library.get_state(STATE_KEY) is None


def test_the_judge_never_hides_a_museums_work(service: FrameService) -> None:
    painting = _print(12, (600, 700))
    _work(service, "met:1", painting, title="A")
    _work(service, "rijks:2", painting, title="B", artist="Gerard ter Borch")
    _work(service, "wmc:3", painting.crop((100, 0, 400, 700)), title="C", artist="Unknown")
    twins = service.twins
    assert not twins.apply("met:1", "rijks:2", "same")  # two museums' works
    assert not twins.apply("wmc:3", "met:1", "b_detail_of_a")  # a museum's work set aside
    assert not twins.apply("met:1", "wmc:3", "different")
    assert twins.apply("wmc:3", "met:1", "a_detail_of_b")  # wmc:3 is the part
    part = service.library.get("wmc:3")
    assert part is not None and part.detail_of == "met:1"
    for item_id in ("met:1", "rijks:2"):
        item = service.library.get(item_id)
        assert item is not None and not item.detail_of and not item.copy_of


def _near(service: FrameService, key: str) -> None:
    """The pair's thumbnails hashed as one picture (a faded photograph and a
    clean one of van Gogh's "Poppy Flowers", 35 bits apart)."""
    first = service.library.get("wmc:1")
    assert first is not None and first.picture_hash
    service.library.update("wmc:2", picture_hash=first.picture_hash)


def test_kept_apart_though_hashed_near_sonnet_is_asked(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _strip(service)
    _near(service, key)
    judge: NightJudge = service.twins_judge
    fake.ended = True
    _answer(fake, {"why": "yellow against cream", "kind": "different", "whole": "none"})
    assert judge.order() and judge.collect()
    assert judge.state()["second"] == {key: "different"}
    assert key not in judge.state().get("judged", {})
    assert key not in service.twins.suspects()

    assert judge.order()  # the second opinion
    asked = fake.batches["batch_2"][0]["params"]
    assert asked["model"] == SONNET and "cast over the whole picture" in str(asked["system"])
    _answer(fake, {"why": "one painting, faded photo", "kind": "same", "whole": "none"})
    assert judge.collect()
    assert judge.state()["claims"] == {key: "same"}
    assert judge.state()["claim_models"] == {key: SONNET}

    assert judge.order()  # Sonnet as the critic of its own claim
    assert fake.batches["batch_3"][0]["params"]["model"] == SONNET
    _answer(fake, {"why": "figure for figure", "verdict": "confirm", "confidence": 0.9})
    assert judge.collect()
    assert len(_groups(service)) == 1
    assert not judge.state()["second"] and not judge.state()["claim_models"]
    assert not judge.order()


def test_sonnet_keeping_them_apart_is_the_last_word(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _strip(service)
    _near(service, key)
    judge: NightJudge = service.twins_judge
    fake.ended = True
    _answer(fake, {"why": "two works", "kind": "different", "whole": "none"})
    assert judge.order() and judge.collect()
    assert judge.order() and judge.collect()
    said = judge.state()["judged"][key]
    assert said["judge"] == "different" and said["second"] == "different"
    assert not judge.order()
    assert len(_groups(service)) == 2


def test_pairs_kept_apart_before_are_asked_again_once(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _strip(service)
    _near(service, key)
    service.twins.drop_suspects([key])
    service.library.set_state(
        STATE_KEY, {"judged": {key: {"judge": "different", "at": "2026-11-10"}}}
    )
    judge: NightJudge = service.twins_judge
    assert judge.order()
    assert fake.batches["batch_1"][0]["params"]["model"] == SONNET
    fake.ended = True
    _answer(fake, {"why": "two works", "kind": "different", "whole": "none"})
    assert judge.collect()
    assert judge.state()["judged"][key]["second"] == "different"
    assert not judge.order()  # once


def _groups(service: FrameService) -> set[int | None]:
    grouped = service.library.works()
    return {grouped.group_index(i) for i in ("wmc:1", "wmc:2")}


def _near_by_look(service: FrameService) -> str:
    """Two paintings by one artist the pictures tell apart, very near by
    look: the pair goes to the judge at once (Mateusz 2026-12-01)."""
    _work(service, "wmc:1", _print(41, (600, 700)), title="Vase with Cornflowers")
    _work(service, "wikiart:2", _print(42, (600, 700)), title="Still Life with Poppies")
    service.twins.near = lambda item, count: [
        ({"wmc:1": "wikiart:2", "wikiart:2": "wmc:1"}[item.id], 0.97)
    ]
    return pair_key("wmc:1", "wikiart:2")


def _answers(fake: FakeAnthropic, *data: dict[str, Any]) -> list[str]:  # noqa: F811
    """Questions asked now answered with ``data`` in turn; their models."""
    left = list(data)
    models: list[str] = []

    def create(**params: Any) -> Any:
        models.append(params["model"])
        return _message(left.pop(0))

    fake.messages.create = create
    return models


def test_pairs_near_by_look_are_judged_at_once(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _near_by_look(service)
    models = _answers(
        fake,
        {"why": "one painting", "kind": "same", "whole": "none", "confidence": 0.9},
        {"why": "same brushwork", "verdict": "confirm", "confidence": 0.9},
    )
    service.twins.look()
    assert models == [HAIKU, HAIKU]  # the judge and its critic, not a batch
    joined = {service.library.get(i).copy_of for i in ("wmc:1", "wikiart:2")}  # type: ignore[union-attr]
    assert joined != {""}
    said = service.twins_judge.state()["judged"][key]
    assert said["written"] is True and said["now"] is True
    assert key not in service.twins.suspects()
    assert not fake.batches  # nothing left for the night


def test_a_pair_kept_apart_now_waits_for_the_night(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
) -> None:
    key = _near_by_look(service)
    models = _answers(
        fake, {"why": "two versions", "kind": "different", "whole": "none", "confidence": 0.8}
    )
    service.twins.look()
    assert models == [HAIKU]
    for item_id in ("wmc:1", "wikiart:2"):
        item = service.library.get(item_id)
        assert item is not None and not item.copy_of
    # Asked again at night, with the second opinion when hashed near.
    assert key in service.twins.suspects()
    assert key not in (service.twins_judge.state().get("judged") or {})


def test_pairs_judged_now_have_a_daily_limit(
    service: FrameService,
    fake: FakeAnthropic,  # noqa: F811
    monkeypatch: Any,
) -> None:
    from frame_server.ai import twins_judge

    monkeypatch.setattr(twins_judge, "QUICK_A_DAY", 0)
    _near_by_look(service)
    models = _answers(fake)
    service.twins.look()
    assert models == []
