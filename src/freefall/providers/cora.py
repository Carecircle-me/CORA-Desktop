"""CORA Desktop deterministic commands: no model, no network, no Demo script."""

from __future__ import annotations

import re
from typing import AsyncIterator, Sequence

from .base import Frame, Message, StreamTiming, ToolSpec

HELP = (
    "I can open an app, quit or close it, scroll, and run other short commands. "
    "Try “open Calculator” or “quit Calculator”."
)
UNSUPPORTED = (
    "CORA Desktop cannot do that yet. Try a short command such as "
    "“open Calculator” or “quit Calculator”."
)
GUIDE_NEEDS_PLANNER = (
    "Guide can look at the screen only after you pick a Guide planner in Settings. "
    "Short commands still work. Nothing was sent off this Mac."
)
GUIDE_NEEDS_OPT_IN = (
    "That Guide planner would send your screen off this Mac. "
    "Turn on the Guide planner opt-in in Settings first. Nothing was sent."
)
_HELP = re.compile(
    r"^(?:what can you do|what do you do|help|how can you help)(?:\s+me)?$",
    re.I,
)
_POLITE = re.compile(
    r"^(?:(?:uh+|um+|er+|ah+)[,\s]+|please\s+|hey\s+cora(?:\s+desktop)?[,\s.]+|"
    r"cora(?:\s+desktop)?[,\s.]+|hey[,\s.]+)+",
    re.I,
)


def classify(text: str) -> str:
    """`help` or `unsupported` for text that is not an instant command."""
    s = _POLITE.sub("", (text or "").strip())
    s = s.replace("’", "'").rstrip(" .!?").strip()
    return "help" if _HELP.match(s) else "unsupported"


class CoraProvider:
    supports_images = False
    supports_audio_in = False

    def __init__(self, model: str = "deterministic"):
        self.model = model or "deterministic"
        self.name = f"cora:{self.model}"
        self.timing = StreamTiming()

    async def stream(
        self,
        messages: list[Message],
        *,
        images: Sequence[Frame] = (),
        tools: Sequence[ToolSpec] = (),
        max_tokens: int = 800,
    ) -> AsyncIterator[str]:
        self.timing = StreamTiming()
        self.timing.mark_headers()
        # Session routing answers unmatched CORA text before a planner runs.
        # If a caller still asks this provider, never replay the Demo dry-run.
        yield f'say "{UNSUPPORTED}"\n'
        yield 'done "unsupported"\n'
        self.timing.mark_done()


def create(model: str, config) -> CoraProvider:
    return CoraProvider(model)
