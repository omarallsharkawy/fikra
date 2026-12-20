"""Pause-aware long-recording chunking, RMS fallback VAD, and overlap stitching."""

from __future__ import annotations

import array
import math
import subprocess
import wave
from dataclasses import dataclass
from pathlib import Path

from .agreement import normalize_token, split_words


@dataclass(frozen=True)
class SpeechSpan:
    start_s: float
    end_s: float

    @property
    def duration_s(self) -> float:
        return max(0.0, self.end_s - self.start_s)


@dataclass(frozen=True)
class AudioChunk:
    index: int
    start_s: float
    end_s: float
    gap_before_s: float = 0.0
    overlaps_prev: bool = False


def decode_to_wav_16k_mono(input_path: Path, output_wav: Path, *, sample_rate: int = 16000) -> float:
    """Decodes any ffmpeg-supported audio container to 16 kHz mono PCM16 WAV and returns duration."""
    cmd = [
        "ffmpeg",
        "-y",
        "-hide_banner",
        "-loglevel",
        "error",
        "-i",
        str(input_path),
        "-vn",
        "-ac",
        "1",
        "-ar",
        str(sample_rate),
        "-c:a",
        "pcm_s16le",
        str(output_wav),
    ]
    subprocess.run(cmd, check=True, timeout=300)
    with wave.open(str(output_wav), "rb") as wf:
        return wf.getnframes() / float(wf.getframerate() or sample_rate)


def write_pcm16_wav(pcm_bytes: bytes, output_wav: Path, *, sample_rate: int = 16000) -> float:
    """Writes raw mono PCM16 bytes to a WAV file and returns duration in seconds."""
    with wave.open(str(output_wav), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm_bytes)
    return len(pcm_bytes) / float(sample_rate * 2)


def read_wav_pcm16_slice(wav_path: Path, start_s: float, end_s: float, out_path: Path) -> float:
    """Slices a mono PCM16 WAV cleanly by sample index (zero re-encoding overhead)."""
    with wave.open(str(wav_path), "rb") as src:
        sr = src.getframerate()
        total = src.getnframes()
        start_f = max(0, min(total, int(round(start_s * sr))))
        end_f = max(start_f, min(total, int(round(end_s * sr))))
        src.setpos(start_f)
        frames = src.readframes(end_f - start_f)
    with wave.open(str(out_path), "wb") as dst:
        dst.setnchannels(1)
        dst.setsampwidth(2)
        dst.setframerate(sr)
        dst.writeframes(frames)
    return (end_f - start_f) / float(sr)


def rms_speech_spans(
    wav_path: Path,
    *,
    frame_ms: int = 32,
    min_speech_s: float = 0.25,
    min_silence_s: float = 0.45,
    padding_s: float = 0.15,
    energy_ratio: float = 2.6,
    min_rms_floor: float = 180.0,
) -> list[SpeechSpan]:
    """Adaptive RMS VAD fallback used only when Silero VAD is unavailable."""
    with wave.open(str(wav_path), "rb") as wf:
        sr = wf.getframerate()
        frame_len = max(1, int(sr * frame_ms / 1000))
        total_s = wf.getnframes() / float(sr)
        raw = wf.readframes(wf.getnframes())
    samples = array.array("h")
    samples.frombytes(raw)
    if not samples:
        return []
    energies: list[float] = []
    for i in range(0, len(samples), frame_len):
        window = samples[i : i + frame_len]
        if not window:
            continue
        sq = sum(float(s) * float(s) for s in window) / len(window)
        energies.append(math.sqrt(sq))
    sorted_e = sorted(energies)
    noise_floor = sorted_e[max(0, int(len(sorted_e) * 0.15))]
    threshold = max(min_rms_floor, noise_floor * energy_ratio)

    frame_s = frame_len / float(sr)
    active = [e >= threshold for e in energies]
    spans: list[SpeechSpan] = []
    start_idx: int | None = None
    silence_run = 0
    max_silence_frames = max(1, int(round(min_silence_s / frame_s)))
    for idx, is_speech in enumerate(active):
        if is_speech:
            if start_idx is None:
                start_idx = idx
            silence_run = 0
        elif start_idx is not None:
            silence_run += 1
            if silence_run >= max_silence_frames:
                end_idx = idx - silence_run + 1
                s = max(0.0, start_idx * frame_s - padding_s)
                e = min(total_s, end_idx * frame_s + padding_s)
                if e - s >= min_speech_s:
                    spans.append(SpeechSpan(s, e))
                start_idx = None
                silence_run = 0
    if start_idx is not None:
        s = max(0.0, start_idx * frame_s - padding_s)
        e = total_s
        if e - s >= min_speech_s:
            spans.append(SpeechSpan(s, e))
    return _merge_overlapping(spans)


def _merge_overlapping(spans: list[SpeechSpan]) -> list[SpeechSpan]:
    if not spans:
        return []
    ordered = sorted(spans, key=lambda s: (s.start_s, s.end_s))
    merged = [ordered[0]]
    for cur in ordered[1:]:
        prev = merged[-1]
        if cur.start_s <= prev.end_s:
            merged[-1] = SpeechSpan(prev.start_s, max(prev.end_s, cur.end_s))
        else:
            merged.append(cur)
    return merged


def pack_speech_chunks(
    spans: list[SpeechSpan],
    *,
    target_sec: float = 22.0,
    max_sec: float = 28.0,
    overlap_sec: float = 0.4,
) -> list[AudioChunk]:
    """Packs VAD speech spans into 20-25s chunks with forced-split overlap."""
    ordered = _merge_overlapping([s for s in spans if s.duration_s > 0.05])
    if not ordered:
        return []

    raw_chunks: list[tuple[float, float, float, bool]] = []
    cur_start: float | None = None
    cur_end: float = 0.0
    cur_gap: float = 0.0
    cur_overlap = False
    prev_global_end = 0.0

    for span in ordered:
        # Split any single continuous speech span longer than max_sec with overlap.
        pos = span.start_s
        first_piece = True
        while pos < span.end_s - 0.05:
            remaining = span.end_s - pos
            if cur_start is not None:
                gap = max(0.0, pos - cur_end)
                projected = (pos + min(remaining, max_sec)) - cur_start
                if remaining <= max_sec and projected <= max_sec:
                    # Wait: flush if already past target_sec and there is a clear pause.
                    if cur_end - cur_start >= target_sec and gap >= 0.35:
                        raw_chunks.append((cur_start, cur_end, cur_gap, cur_overlap))
                        cur_start = pos
                        cur_end = span.end_s
                        cur_gap = gap
                        cur_overlap = False
                        pos = span.end_s
                    else:
                        cur_end = span.end_s
                        pos = span.end_s
                    continue
                if cur_end - cur_start >= 1.0:
                    raw_chunks.append((cur_start, cur_end, cur_gap, cur_overlap))
                    prev_global_end = cur_end
                    cur_start = None

            piece_end = span.end_s if remaining <= max_sec else pos + max_sec
            overlapped = not first_piece
            gap_before = 0.0 if overlapped else max(0.0, pos - prev_global_end)
            if remaining > max_sec:
                raw_chunks.append((pos, piece_end, gap_before, overlapped))
                prev_global_end = piece_end
                pos = piece_end - overlap_sec
                first_piece = False
            else:
                cur_start = pos
                cur_end = piece_end
                cur_gap = gap_before
                cur_overlap = overlapped
                pos = span.end_s

    if cur_start is not None:
        raw_chunks.append((cur_start, cur_end, cur_gap, cur_overlap))

    return [
        AudioChunk(
            index=i,
            start_s=round(s, 3),
            end_s=round(e, 3),
            gap_before_s=round(g, 3),
            overlaps_prev=ov,
        )
        for i, (s, e, g, ov) in enumerate(raw_chunks)
    ]


def stitch_chunks(
    pieces: list[tuple[AudioChunk, str]],
    *,
    paragraph_gap_sec: float = 2.0,
    max_overlap_words: int = 8,
) -> str:
    """Merges chunk transcripts with overlap suffix-prefix dedup and pause paragraphs."""
    result_parts: list[str] = []
    prev_words: list[str] = []

    for chunk, raw_text in pieces:
        words = split_words(raw_text)
        if not words:
            continue
        if not result_parts:
            result_parts.append(" ".join(words))
            prev_words = words
            continue

        if chunk.overlaps_prev and prev_words:
            # Find longest normalized suffix of prev matching prefix of current.
            max_k = min(max_overlap_words, len(prev_words), len(words))
            matched = 0
            for k in range(max_k, 0, -1):
                suf = [normalize_token(w) for w in prev_words[-k:]]
                pre = [normalize_token(w) for w in words[:k]]
                if all(suf) and suf == pre:
                    matched = k
                    break
            words = words[matched:]
            if not words:
                continue

        sep = "\n\n" if chunk.gap_before_s >= paragraph_gap_sec else " "
        result_parts.append(sep + " ".join(words))
        prev_words = words

    return "".join(result_parts).strip()


def wav_slice_rms(wav_path: Path, start_s: float, end_s: float) -> float:
    """Computes PCM16 RMS amplitude for [start_s, end_s] of a mono WAV without loading full file."""
    if end_s <= start_s:
        return 0.0
    with wave.open(str(wav_path), "rb") as src:
        sr = src.getframerate() or 16000
        total = src.getnframes()
        start_f = max(0, min(total, int(round(start_s * sr))))
        end_f = max(start_f, min(total, int(round(end_s * sr))))
        if end_f <= start_f:
            return 0.0
        src.setpos(start_f)
        # Sample up to 60s evenly across huge gaps to stay instant.
        count = end_f - start_f
        raw = src.readframes(count)
    samples = array.array("h")
    samples.frombytes(raw[: len(raw) - (len(raw) % 2)])
    if not samples:
        return 0.0
    step = max(1, len(samples) // 96000)
    picked = samples[::step]
    return math.sqrt(sum(float(s) * float(s) for s in picked) / len(picked))


def ensure_full_audio_coverage(
    spans: list[SpeechSpan],
    wav_path: Path,
    duration_s: float,
    *,
    min_gap_sec: float = 8.0,
    window_sec: float = 4.0,
    min_rms: float = 120.0,
) -> list[SpeechSpan]:
    """Recovers non-silent intervals skipped by Silero VAD (e.g., singing or music in songs)."""
    if duration_s <= 0.0:
        return spans
    merged = _merge_overlapping([s for s in spans if s.duration_s > 0.05])
    recovered: list[SpeechSpan] = list(merged)

    def _check_gap(start_s: float, end_s: float) -> None:
        if end_s - start_s < min_gap_sec:
            return
        pos = start_s
        while pos < end_s - 0.1:
            nxt = min(end_s, pos + window_sec)
            if wav_slice_rms(wav_path, pos, nxt) >= min_rms:
                recovered.append(SpeechSpan(pos, nxt))
            pos = nxt

    cursor = 0.0
    for span in merged:
        _check_gap(cursor, span.start_s)
        cursor = max(cursor, span.end_s)
    _check_gap(cursor, duration_s)
    return _merge_overlapping(recovered)
