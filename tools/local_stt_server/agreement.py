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

    def force_commit_all(self, fallback_text: str = "") -> str:
        """Locks the latest hypothesis words when a natural pause finishes an utterance."""
        source = self._prev_words or split_words(fallback_text)
        if len(source) > len(self._committed_words):
            self._committed_words = list(source)
        return self.committed

    def update(self, hypothesis: str) -> tuple[str, str]:
        """Feeds the latest full-utterance hypothesis and returns (committed, tentative)."""
        current = split_words(hypothesis)
        if not current:
            return self.committed, ""

        prev = self._prev_words
        self._prev_words = current

        # Find longest common normalized prefix across consecutive passes,
        # allowing a single minor spelling/prefix drift when the following word agrees
        # so Arabic hamza/prefix tweaks do not freeze the whole sentence as tentative.
        common_len = 0
        limit = min(len(prev), len(current))
        i = 0
        while i < limit:
            na = normalize_token(prev[i])
            nb = normalize_token(current[i])
            if na and na == nb:
                common_len = i + 1
                i += 1
                continue
            if i + 1 < limit:
                next_a = normalize_token(prev[i + 1])
                next_b = normalize_token(current[i + 1])
                if next_a and next_a == next_b and (na.endswith(nb) or nb.endswith(na)):
                    common_len = i + 2
                    i += 2
                    continue
            break

        # Advance committed prefix monotonically only when two passes agree further.
        if common_len > len(self._committed_words):
            self._committed_words = current[:common_len]

        committed_count = len(self._committed_words)
        if len(current) < committed_count:
            return self.committed, ""
        tentative = " ".join(current[committed_count:])
        return self.committed, tentative
