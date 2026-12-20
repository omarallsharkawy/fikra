"""Unit tests for LocalAgreement-2 stabilization and VAD chunking/stitching."""

from __future__ import annotations

import math
import struct
import sys
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from tools.local_stt_server.agreement import LocalAgreementStabilizer, normalize_token
from tools.local_stt_server.chunker import (
    AudioChunk,
    SpeechSpan,
    pack_speech_chunks,
    rms_speech_spans,
    stitch_chunks,
)


def test_normalize_token_arabic_and_english():
    assert normalize_token("إعادة،") == normalize_token("اعاده")
    assert normalize_token("API.") == "api"
    assert normalize_token("مُهمّ") == "مهم"


def test_local_agreement_locks_prefix_monotonically():
    stab = LocalAgreementStabilizer()
    assert stab.update("النهارده عملت") == ("", "النهارده عملت")
    assert stab.update("النهارده عملت refactor للـ") == ("النهارده عملت", "refactor للـ")
    assert stab.update("النهارده عملت refactor للـ API") == (
        "النهارده عملت refactor للـ",
        "API",
    )
    stab.reset()
    assert stab.committed == ""


def test_pack_speech_chunks_splits_long_continuous_speech_with_overlap():
    chunks = pack_speech_chunks(
        [SpeechSpan(0.0, 65.0)],
        target_sec=22.0,
        max_sec=28.0,
        overlap_sec=0.4,
    )
    assert len(chunks) == 3
    assert chunks[0].start_s == 0.0 and chunks[0].end_s == 28.0
    assert chunks[1].overlaps_prev is True
    assert abs(chunks[1].start_s - 27.6) < 0.01
    assert chunks[2].overlaps_prev is True
    assert chunks[-1].end_s == 65.0


def test_pack_speech_chunks_respects_pause_boundaries():
    spans = [SpeechSpan(0.0, 12.0), SpeechSpan(13.0, 24.0), SpeechSpan(27.0, 35.0)]
    chunks = pack_speech_chunks(spans, target_sec=22.0, max_sec=28.0, overlap_sec=0.4)
    assert len(chunks) == 2
    assert chunks[0].end_s == 24.0
    assert chunks[1].start_s == 27.0
    assert chunks[1].gap_before_s == 3.0
    assert chunks[1].overlaps_prev is False


def test_stitch_chunks_deduplicates_arabic_english_overlap_and_adds_paragraph():
    c0 = AudioChunk(0, 0.0, 28.0, gap_before_s=0.0, overlaps_prev=False)
    c1 = AudioChunk(1, 27.6, 55.6, gap_before_s=0.0, overlaps_prev=True)
    c2 = AudioChunk(2, 59.0, 70.0, gap_before_s=3.4, overlaps_prev=False)
    merged = stitch_chunks(
        [
            (c0, "النهارده عملت refactor للـ API"),
            (c1, "للـ API باستخدام Riverpod"),
            (c2, "الخطوة الجاية اختبار"),
        ]
    )
    assert merged == "النهارده عملت refactor للـ API باستخدام Riverpod\n\nالخطوة الجاية اختبار"


def test_rms_speech_spans_detects_two_utterances(tmp_path: Path):
    wav = tmp_path / "sample.wav"
    sr = 16000
    samples = []
    # 0.5s silence, 1.0s tone, 0.8s silence, 1.0s tone, 0.5s silence
    for dur, amp in [(0.5, 0), (1.0, 6000), (0.8, 0), (1.0, 6000), (0.5, 0)]:
        for i in range(int(sr * dur)):
            val = int(amp * math.sin(2 * math.pi * 440 * i / sr)) if amp else 0
            samples.append(struct.pack("<h", val))
    with wave.open(str(wav), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(b"".join(samples))
    spans = rms_speech_spans(wav)
    assert len(spans) == 2


def test_clean_transcript_strips_cohere_silence_markers():
    from tools.local_stt_server.engine import clean_transcript

    assert clean_transcript("@@@فراغ") == ""
    assert clean_transcript("النهارده @@@فراغ عملت   refactor") == "النهارده عملت refactor"


def test_token_ok_enforces_token_when_configured(monkeypatch):
    from tools.local_stt_server import server

    monkeypatch.setattr(server, "cfg", server.cfg.__class__(**{**server.cfg.__dict__, "auth_token": "secret123"}))
    assert server._token_ok("secret123") is True
    assert server._token_ok(" secret123 ") is True
    assert server._token_ok("wrong") is False
    assert server._token_ok(None) is False
    monkeypatch.setattr(server, "cfg", server.cfg.__class__(**{**server.cfg.__dict__, "auth_token": ""}))
    assert server._token_ok(None) is True


def test_health_reports_token_valid_without_leaking_secret(monkeypatch):
    import asyncio
    from types import SimpleNamespace
    from tools.local_stt_server import server

    monkeypatch.setattr(server, "cfg", server.cfg.__class__(**{**server.cfg.__dict__, "auth_token": "secret123", "host": "0.0.0.0"}))
    monkeypatch.setattr(server.engine, "health", lambda: {"ok": True})

    def make_req(host: str, headers: dict[str, str] | None = None, query: dict[str, str] | None = None):
        return SimpleNamespace(
            client=SimpleNamespace(host=host),
            headers=headers or {},
            query_params=query or {},
        )

    lan_missing = asyncio.run(server.health(make_req("192.168.1.3"), token=""))
    lan_wrong = asyncio.run(server.health(make_req("192.168.1.3"), token="nope"))
    lan_ok = asyncio.run(server.health(make_req("192.168.1.3"), token="secret123"))
    lan_hdr = asyncio.run(server.health(make_req("192.168.1.3", headers={"x-fikrah-token": "secret123"}), token=""))
    usb_ok = asyncio.run(server.health(make_req("127.0.0.1"), token=""))

    assert lan_missing["token_valid"] is False
    assert lan_wrong["token_valid"] is False
    assert lan_ok["token_valid"] is True
    assert lan_hdr["token_valid"] is True
    assert usb_ok["token_valid"] is True
    assert "secret123" not in str(lan_missing) and "secret123" not in str(lan_ok)


def test_ensure_full_audio_coverage_recovers_song_gaps_and_skips_silence(tmp_path):
    import array
    import math
    import wave
    from tools.local_stt_server.chunker import SpeechSpan, ensure_full_audio_coverage, pack_speech_chunks

    sr = 16000
    duration_s = 240  # 4-minute simulated song
    wav_path = tmp_path / "song.wav"
    # 0..120s tone (singing/music), 120..180s dead silence, 180..240s tone
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        for sec in range(duration_s):
            if 120 <= sec < 180:
                wf.writeframes(bytes(sr * 2))
            else:
                frame = array.array(
                    "h",
                    (int(3000 * math.sin(2 * math.pi * 220 * i / sr)) for i in range(sr)),
                )
                wf.writeframes(frame.tobytes())

    # Simulate Silero VAD catching only 0..60s of the song.
    covered = ensure_full_audio_coverage([SpeechSpan(0.0, 60.0)], wav_path, float(duration_s))
    assert any(s.start_s <= 60.0 and s.end_s >= 119.5 for s in covered)
    assert any(s.start_s <= 180.5 and s.end_s >= 239.5 for s in covered)
    assert not any(s.start_s < 150.0 < s.end_s for s in covered)

    chunks = pack_speech_chunks(covered, target_sec=16.0, max_sec=20.0, overlap_sec=1.0)
    assert chunks[-1].end_s >= 239.5
    assert len(chunks) >= 9


def test_pack_speech_chunks_keeps_short_leading_span_before_long_span():
    spans = [SpeechSpan(0.0, 0.7), SpeechSpan(2.0, 45.0)]
    chunks = pack_speech_chunks(spans, target_sec=16.0, max_sec=20.0, overlap_sec=1.0)
    assert chunks[0].start_s == 0.0 and chunks[0].end_s == 0.7
    assert chunks[-1].end_s == 45.0


def test_run_chunked_transcription_auto_splits_repetition_and_keeps_all_chunks(tmp_path, monkeypatch):
    import threading
    import wave
    from tools.local_stt_server import server

    wav_path = tmp_path / "long.wav"
    sr = 16000
    duration_s = 60.0
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(bytes(int(sr * duration_s) * 2))

    calls: list[float] = []

    def fake_detect(_path):
        return [SpeechSpan(0.0, duration_s)]

    def fake_transcribe(slice_wav: Path, mode: str = "hybrid"):
        with wave.open(str(slice_wav), "rb") as wf:
            dur = wf.getnframes() / float(wf.getframerate())
        calls.append(round(dur, 1))
        # Simulate Cohere hitting repetition on full 20s first chunk, succeeding on 10s halves.
        if len(calls) == 1 and dur > 15.0:
            return "كرر", "repetition"
        return f"جزء_{len(calls)}", None

    monkeypatch.setattr(server.engine, "detect_speech_spans", fake_detect)
    monkeypatch.setattr(server.engine, "transcribe_refine_wav_with_status", fake_transcribe, raising=False)
    monkeypatch.setattr(server, "cfg", server.cfg.__class__(**{**server.cfg.__dict__, "chunk_target_sec": 16.0, "chunk_max_sec": 20.0, "chunk_overlap_sec": 1.0}))

    text, count = server._run_chunked_transcription(
        wav_path, duration_s, tmp_path, threading.Event(), mode="hybrid", vad_mode="off", job_id="test1234"
    )
    assert count >= 3
    assert any(d < 12.0 for d in calls)
    assert "جزء_2" in text and "جزء_3" in text
