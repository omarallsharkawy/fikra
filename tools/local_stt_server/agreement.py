"""LocalAgreement-2 stabilizer for Antigravity/Gemini-style live captions.

Words agreed across two consecutive sliding-window decodes lock into
`committed` (solid ink); the trailing unstable tail stays in `tentative`
(dimmed grey) until confirmed or refined by Cohere 2B.
"""

from __future__ import annotations

import re

_ARABIC_DIACRITICS = re.compile(r"[\u064B-\u065F\u0670\u0640]")
_PUNCT_EDGE = re.compile(r"^[\s\.,!?؟،؛:\"'\(\)\[\]{}«»\-—–…]+|[\s\.,!?؟،؛:\"'\(\)\[\]{}«»\-—–…]+$")


def normalize_token(word: str) -> str:
    """Normalizes Arabic diacritics, alef/ya variants, and edge punctuation for matching."""
    cleaned = _PUNCT_EDGE.sub("", word.strip())
    cleaned = _ARABIC_DIACRITICS.sub("", cleaned)
    cleaned = cleaned.replace("أ", "ا").replace("إ", "ا").replace("آ", "ا")
    cleaned = cleaned.replace("ى", "ي").replace("ة", "ه")
    return cleaned.lower()


def split_words(text: str) -> list[str]:
    return [w for w in text.strip().split() if w]


class LocalAgreementStabilizer:
    """Locks longest matching prefix across consecutive hypotheses (LocalAgreement-2)."""

    def __init__(self) -> None:
        self._committed_words: list[str] = []
        self._prev_words: list[str] = []

    @property
    def committed(self) -> str:
        return " ".join(self._committed_words)

    def reset(self) -> None:
        self._committed_words.clear()
        self._prev_words.clear()

    def update(self, hypothesis: str) -> tuple[str, str]:
        """Feeds the latest full-utterance hypothesis and returns (committed, tentative)."""
        current = split_words(hypothesis)
        if not current:
            return self.committed, ""

        prev = self._prev_words
        self._prev_words = current

        # Find longest common normalized prefix between previous and current decode.
        common_len = 0
        for a, b in zip(prev, current):
            if normalize_token(a) == normalize_token(b) and normalize_token(a):
                common_len += 1
            else:
                break

        # Advance committed prefix monotonically only when two passes agree further.
        if common_len > len(self._committed_words):
            self._committed_words = current[:common_len]

        committed_count = len(self._committed_words)
        # Skip already-committed words when extracting tentative tail from current.
        tail_start = committed_count
        if len(current) < committed_count:
            return self.committed, ""
        # Guard against minor rewrites inside the last word boundary.
        tentative = " ".join(current[tail_start:])
        return self.committed, tentative
