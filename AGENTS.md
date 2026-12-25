# AGENTS.md — CORA-Desktop

Python desktop app that starts and stops CORA screen sessions. Pairing comes from the Front-CORA Manage screen.

## Commands (from CORA-Desktop/)

```sh
uv sync
uv run pytest
```

Lint and typecheck follow `pyproject.toml` and the `Makefile` targets.

## Conventions
- The desktop app is the click engine; the web Assist page only starts and stops sessions.
- No model API keys are entered or stored here.
- Make tests deterministic and offline by default.
