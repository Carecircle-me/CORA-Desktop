"""CORA Desktop Guide slice: unmatched Guide asks use an explicit planner.

Default CORA stays local commands. Instant commands still run. Guide and
Dry-run never act. Fakes only: no keys, no network, no real screen.
"""

import asyncio
import json
from contextlib import asynccontextmanager
from io import BytesIO

import pytest
from PIL import Image

from brain_host import as_brain_host
from ws_test_server import APP_OWNER_TOKEN, owner_fields, socket_dir, ws_connection

from freefall.config import Config
from freefall.providers.fake import FakeProvider
from freefall.safety.egress import screen_stays_local
from freefall.server import Hub
from freefall.server.session import HEADER


@pytest.fixture(autouse=True)
def _mac_brain(monkeypatch):
    as_brain_host(monkeypatch, "macos")


GUIDE_SCRIPT = (
    'say "The Search field is at the top."\n'
    'point 40 18 "Search"\n'
    'done "pointed at Search"\n'
)
CLICK_SCRIPT = 'click 40 18\ntype "hello"\ndone "acted"\n'


def _frame(seq=1):
    buf = BytesIO()
    Image.new("RGB", (128, 96), "white").save(buf, "JPEG")
    return HEADER.pack(1, 0.5, seq) + buf.getvalue()


async def _send(ws, kind, **data):
    await ws.send(json.dumps(dict(type=kind, data=data)))


@asynccontextmanager
async def _session(cfg, mode, *, frame=True, modes=None, external=False, guide=None):
    hub = Hub(cfg, owner_token=None if external else APP_OWNER_TOKEN)
    with socket_dir() as tmp:
        async with ws_connection(hub.websocket, tmp + "/ws") as ws:
            await _send(
                ws,
                "session.create",
                mode=mode,
                modes=modes or ["dry-run", "background", "drive", "guide"],
                drive_consent=True,
                **({} if external else owner_fields()),
                **(guide or {}),
            )
            if frame:
                await ws.send(_frame())
            async with asyncio.timeout(5):
                while not hub.sessions:
                    await asyncio.sleep(0.01)
            yield ws, next(iter(hub.sessions))


async def _collect(ws, title, timeout=8):
    said, lines, errors = [], [], []
    async with asyncio.timeout(timeout):
        while True:
            ev = json.loads(await ws.recv())
            d = ev["data"]
            if ev["type"] == "computer.commands":
                for cmd in d["cmds"]:
                    lines.append((cmd["line"], cmd["mode"]))
                    await _send(ws, "computer.command.results", results=[dict(cmd_id=cmd["cmd_id"], at=1, ok=True)])
            elif ev["type"] == "say":
                said.append(d["text"])
            elif ev["type"] == "error":
                errors.append(d)
            elif ev["type"] == "task.updated" and d.get("title") == title and d.get("state") in ("done", "stopped", "error"):
                return dict(state=d["state"], said=said, lines=lines, errors=errors)


def test_cora_default_keeps_the_screen_on_this_mac():
    cfg = Config(provider="cora:deterministic", decider="local")
    assert screen_stays_local(cfg)
    assert not getattr(cfg, "guide_provider", "")


def test_explicit_guide_off_overrides_inherited_config_and_env(tmp_path, monkeypatch):
    from freefall.cli import _config_from_args, build_parser

    cfg_path = tmp_path / "config.toml"
    cfg_path.write_text('guide_provider = "openai:gpt-6-luna"\nguide_remote_opt_in = true\n', encoding="utf-8")
    monkeypatch.setenv("FREEFALL_GUIDE_PROVIDER", "anthropic:claude-haiku-5-5")
    monkeypatch.setenv("FREEFALL_GUIDE_REMOTE_OPT_IN", "true")

    inherited = _config_from_args(build_parser().parse_args(["serve", "--config", str(cfg_path)]))
    assert inherited.guide_provider == "anthropic:claude-haiku-5-5"
    assert inherited.guide_remote_opt_in is True

    off = _config_from_args(
        build_parser().parse_args(
            [
                "serve",
                "--config",
                str(cfg_path),
                "--guide-provider",
                "",
                "--no-guide-remote-opt-in",
            ]
        )
    )
    assert off.guide_provider == ""
    assert off.guide_remote_opt_in is False
    assert screen_stays_local(Config(provider="cora:deterministic", decider="local", guide_provider=off.guide_provider))


def test_explicit_guide_off_keeps_unmatched_guide_local(tmp_path, monkeypatch):
    from freefall.cli import _config_from_args, build_parser

    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)
    cfg_path = tmp_path / "config.toml"
    cfg_path.write_text('guide_provider = "fake:guide"\n', encoding="utf-8")
    cfg = _config_from_args(
        build_parser().parse_args(
            ["serve", "--config", str(cfg_path), "--provider", "cora:deterministic", "--decider", "local",
             "--guide-provider", "", "--no-guide-remote-opt-in"]
        )
    )

    async def run():
        async with _session(cfg, "guide") as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert planner.calls == []
            assert result["lines"] == []
            assert result["errors"][0]["code"] == "cora_unsupported"

    asyncio.run(run())


def test_unmatched_guide_without_a_planner_is_unsupported():
    async def run():
        async with _session(Config(provider="cora:deterministic", decider="local"), "guide") as (ws, s):
            text = "Where do I turn on dark mode?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert result["state"] == "stopped"
            assert result["lines"] == []
            assert result["errors"] and result["errors"][0]["code"] == "cora_unsupported"
            assert s.mode == "guide"

    asyncio.run(run())


def test_unmatched_background_stays_unsupported_even_with_a_guide_planner(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "background") as (ws, s):
            text = "Where do I turn on dark mode?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert result["lines"] == []
            assert result["errors"][0]["code"] == "cora_unsupported"
            assert planner.calls == []
            assert s.mode == "background"

    asyncio.run(run())


def test_unmatched_dry_run_stays_non_acting_even_with_a_guide_planner(monkeypatch):
    planner = FakeProvider(script=CLICK_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "dry-run") as (ws, _s):
            text = "Where do I turn on dark mode?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert result["lines"] == []
            assert not any(line.startswith(("click", "type", "press", "open")) for line, _ in result["lines"])
            assert planner.calls == []

    asyncio.run(run())


def test_guide_unmatched_uses_the_explicit_planner_and_never_acts(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "guide") as (ws, s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert result["state"] == "done"
            assert planner.calls and planner.calls[0]["images"] >= 1
            assert all(mode == "guide" for _, mode in result["lines"])
            assert any(line.startswith("point ") for line, _ in result["lines"])
            assert not any(line.startswith(("click", "type", "press", "open")) for line, _ in result["lines"])
            assert s.mode == "guide"

    asyncio.run(run())


def test_guide_planner_click_and_type_are_refused(monkeypatch):
    planner = FakeProvider(script=CLICK_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "guide") as (ws, s):
            text = "Click Search and type hello"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            acting = [line for line, _ in result["lines"] if line.startswith(("click", "type", "press"))]
            assert acting == []
            assert all(mode == "guide" for _, mode in result["lines"])
            assert s.mode == "guide"

    asyncio.run(run())


def test_instant_open_still_runs_when_a_guide_planner_is_selected():
    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "background") as (ws, _s):
            await _send(ws, "input.text.append", text="Can you open WhatsApp?")
            result = await _collect(ws, "Can you open WhatsApp?")
            assert result["lines"] == [('open "WhatsApp"', "background")]
            assert result["state"] == "done"

    asyncio.run(run())


def test_missing_or_demo_guide_planner_does_not_plan(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        for spec in ("", "cora:deterministic", "fake:demo", "not-a-provider"):
            cfg = Config(provider="cora:deterministic", decider="local", guide_provider=spec)
            async with _session(cfg, "guide") as (ws, _s):
                text = "Where is Search?"
                await _send(ws, "input.text.append", text=text)
                result = await _collect(ws, text)
                assert result["lines"] == []
                assert planner.calls == []
                assert result["errors"]

    asyncio.run(run())


def test_remote_guide_planner_without_opt_in_sends_nothing(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)
    monkeypatch.setenv("OPENAI_API_KEY", "sk-test-not-a-real-key")

    async def run():
        cfg = Config(
            provider="cora:deterministic",
            decider="local",
            guide_provider="openai:gpt-6-luna",
            guide_remote_opt_in=False,
        )
        async with _session(cfg, "guide") as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert result["lines"] == []
            assert planner.calls == []
            assert result["errors"]
            assert "opt" in (result["errors"][0].get("message") or "").lower() or result["errors"][0]["code"] in {
                "cora_unsupported",
                "cora_guide_opt_in",
            }

    asyncio.run(run())
    assert not screen_stays_local(
        Config(provider="cora:deterministic", decider="local", guide_provider="openai:gpt-6-luna", guide_remote_opt_in=True)
    )


def test_guide_planner_waits_for_a_fresh_frame(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide", max_seconds=2)
        async with _session(cfg, "guide", frame=False) as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text, timeout=8)
            assert planner.calls == []
            assert result["lines"] == []
            assert result["state"] in ("stopped", "error")

    asyncio.run(run())


def test_guide_planner_does_not_use_a_stale_held_frame(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "guide") as (ws, s):
            await _send(
                ws,
                "client.state",
                held=[],
                frames_held="frame held: Accessibility is off, so password fields cannot be hidden",
                frames_held_since=1.0,
            )
            await asyncio.sleep(0.05)
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            await asyncio.sleep(0.3)
            assert planner.calls == []
            await s.stop()
            result = await _collect(ws, text)
            assert planner.calls == []
            assert result["lines"] == []
            assert result["state"] == "stopped"

    asyncio.run(run())


def test_loopback_self_hosted_guide_planner_stays_local(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(
            provider="cora:deterministic",
            decider="local",
            guide_provider="ollama:qwen3-vl:4b-instruct",
            base_urls={"ollama": "http://127.0.0.1:11434/v1"},
        )
        assert screen_stays_local(cfg)
        async with _session(cfg, "guide") as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert result["state"] == "done"
            assert planner.calls
            assert not any(line.startswith(("click", "type")) for line, _ in result["lines"])

    asyncio.run(run())


def test_remote_self_hosted_guide_planner_without_opt_in_sends_nothing(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(
            provider="cora:deterministic",
            decider="local",
            guide_provider="ollama:qwen3-vl:4b-instruct",
            guide_remote_opt_in=False,
            base_urls={"ollama": "http://gpu-box.lan:11434/v1"},
        )
        assert not screen_stays_local(cfg)
        async with _session(cfg, "guide") as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert planner.calls == []
            assert result["lines"] == []
            assert result["errors"][0]["code"] == "cora_guide_opt_in"

    asyncio.run(run())


def test_cloud_tagged_guide_planner_without_opt_in_sends_nothing(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(
            provider="cora:deterministic",
            decider="local",
            guide_provider="ollama:gemma4:cloud",
            guide_remote_opt_in=False,
            base_urls={"ollama": "http://127.0.0.1:11434/v1"},
        )
        assert not screen_stays_local(cfg)
        async with _session(cfg, "guide") as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert planner.calls == []
            assert result["errors"][0]["code"] == "cora_guide_opt_in"

    asyncio.run(run())


def test_ambiguous_guide_endpoint_fails_closed(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(
            provider="cora:deterministic",
            decider="local",
            guide_provider="ollama:qwen3-vl:4b-instruct",
            guide_remote_opt_in=False,
            base_urls={"ollama": "not-a-url"},
        )
        assert not screen_stays_local(cfg)
        async with _session(cfg, "guide") as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            result = await _collect(ws, text)
            assert planner.calls == []
            assert result["lines"] == []

    asyncio.run(run())


def test_remote_guide_planner_without_a_key_sends_nothing(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)
    monkeypatch.delenv("OPENAI_API_KEY", raising=False)

    async def run():
        cfg = Config(
            provider="cora:deterministic",
            decider="local",
            guide_provider="openai:gpt-6-luna",
            guide_remote_opt_in=True,
        )
        agreed = {"guide_provider": cfg.guide_provider, "guide_endpoint": "https://api.openai.com/v1"}
        async with _session(cfg, "guide", guide=agreed) as (ws, _s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            async with asyncio.timeout(5):
                while True:
                    ev = json.loads(await ws.recv())
                    if ev["type"] == "error":
                        assert ev["data"]["code"] == "missing_key"
                        break
                    if ev["type"] == "computer.commands":
                        raise AssertionError("Guide must not act when the planner key is missing")
            assert planner.calls == []

    asyncio.run(run())


def test_stop_cancels_a_guide_plan(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT, delay_s=0.2)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "guide") as (ws, s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            await asyncio.sleep(0.05)
            await s.stop()
            result = await _collect(ws, text)
            assert result["state"] == "stopped"
            assert not any(line.startswith(("click", "type")) for line, _ in result["lines"])
            assert s.current is None

    asyncio.run(run())


def test_session_created_names_the_guide_planner_and_matches_the_protocol(monkeypatch):
    from test_protocol_spec import envelope, errors

    planner = FakeProvider(script=GUIDE_SCRIPT)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        hub = Hub(cfg, owner_token=APP_OWNER_TOKEN)
        with socket_dir() as tmp:
            async with ws_connection(hub.websocket, tmp + "/ws") as ws:
                await _send(
                    ws,
                    "session.create",
                    mode="guide",
                    modes=["dry-run", "background", "drive", "guide"],
                    drive_consent=True,
                    **owner_fields(),
                )
                created = None
                async with asyncio.timeout(5):
                    while created is None:
                        ev = json.loads(await ws.recv())
                        if ev["type"] == "session.created":
                            created = ev
                assert created["data"]["guide_provider"] == "fake:guide"
                assert not errors(created), errors(created)
                assert not errors(envelope("session.created", created["data"]))

    asyncio.run(run())


def test_reactivating_a_guide_task_still_uses_the_explicit_planner(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT)
    specs: list[str] = []

    def tracking_provider(spec, cfg=None):
        specs.append(spec)
        return planner

    monkeypatch.setattr("freefall.server.session.get_provider", tracking_provider)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "guide") as (ws, s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            first = await _collect(ws, text)
            assert first["state"] == "done"
            assert "fake:guide" in specs
            task_id = next(iter(s.user_tasks))
            specs.clear()
            planner.calls.clear()
            await _send(ws, "task.activate", task_id=task_id)
            second = await _collect(ws, text)
            assert second["state"] == "done"
            assert specs == ["fake:guide"], f"re-activate used {specs!r}, not the Guide planner"
            assert planner.calls
            assert all(mode == "guide" for _, mode in second["lines"])
            assert not any(line.startswith(("click", "type", "press", "open")) for line, _ in second["lines"])
            assert s.mode == "guide"

    asyncio.run(run())


def test_user_takeover_nack_stops_a_guide_plan(monkeypatch):
    planner = FakeProvider(script=GUIDE_SCRIPT, delay_s=0.2)
    monkeypatch.setattr("freefall.server.session.get_provider", lambda spec, cfg=None: planner)

    async def run():
        cfg = Config(provider="cora:deterministic", decider="local", guide_provider="fake:guide")
        async with _session(cfg, "guide") as (ws, s):
            text = "Where is Search?"
            await _send(ws, "input.text.append", text=text)
            await asyncio.sleep(0.05)
            await _send(ws, "computer.input.nack", scope="user-input", cmd_ids=[])
            result = await _collect(ws, text)
            assert result["state"] == "stopped"
            assert not any(line.startswith(("click", "type")) for line, _ in result["lines"])
            assert s.current is None

    asyncio.run(run())
