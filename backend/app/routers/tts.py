import hashlib
from pathlib import Path
from typing import Optional, Tuple
from fastapi import APIRouter, HTTPException
from fastapi.responses import Response
from pydantic import BaseModel
import httpx
import edge_tts
from app.config import settings

router = APIRouter(prefix="/api/tts", tags=["Voice TTS"])

MAX_TTS_CHARS = 600
DEFAULT_EDGE_VOICE = "en-IN-NeerjaNeural"
BUILTIN_FREE_ELEVENLABS_VOICE_ID = "EXAVITQu4vr4xnSDxMaL"
ELEVENLABS_MODEL_ID = "eleven_flash_v2_5"
ELEVENLABS_OUTPUT_FORMAT = "mp3_44100_128"

TTS_CACHE_DIR = Path(__file__).resolve().parent.parent.parent / "tts_cache"
TTS_CACHE_DIR.mkdir(parents=True, exist_ok=True)

SUPPORTED_VOICES = [
    {
        "id": "elevenlabs",
        "label": "ElevenLabs (Primary • Neural)",
        "engine": "elevenlabs",
        "locale": "en-US",
    },
    {
        "id": "en-IN-NeerjaNeural",
        "label": "Neerja (India • Edge-TTS)",
        "engine": "edge-tts",
        "locale": "en-IN",
    },
    {
        "id": "en-US-AriaNeural",
        "label": "Aria (US • Edge-TTS)",
        "engine": "edge-tts",
        "locale": "en-US",
    },
]

EDGE_VOICE_IDS = {"en-IN-NeerjaNeural", "en-US-AriaNeural"}


class TtsRequest(BaseModel):
    text: str
    voice: str = "elevenlabs"
    voice_id: Optional[str] = None
    rate: str = "+0%"


def cap_tts_text(text: str, max_chars: int = MAX_TTS_CHARS) -> Tuple[str, bool]:
    """Caps spoken text length cleanly on a word boundary to save TTS credits."""
    cleaned = " ".join((text or "").strip().split())
    if len(cleaned) <= max_chars:
        return cleaned, False
    truncated = cleaned[: max_chars - 3].rsplit(" ", 1)[0].rstrip(",;:") + "..."
    return truncated, True


def _cache_path(cache_key_raw: str) -> Path:
    digest = hashlib.sha256(cache_key_raw.encode("utf-8")).hexdigest()
    return TTS_CACHE_DIR / f"{digest}.mp3"


def _map_elevenlabs_error(status_code: int, body_text: str = "") -> str:
    low = (body_text or "").lower()
    if status_code == 401:
        return "ElevenLabs API key invalid or unauthorized (401)"
    if status_code == 402:
        return "ElevenLabs credits exhausted or payment required (402)"
    if status_code == 403 or "paid_plan" in low or "paid plan" in low:
        return "ElevenLabs requires a paid plan for this voice (403)"
    if status_code == 429:
        return "ElevenLabs quota or rate limit exceeded (429)"
    return f"ElevenLabs returned HTTP {status_code}"


async def _synthesize_elevenlabs(
    text: str, voice_id: str
) -> Tuple[Optional[bytes], Optional[str], bool, int]:
    """Attempts ElevenLabs synthesis with disk caching. Returns (audio_bytes, fallback_reason, cache_hit, status_code)."""
    api_key = (settings.ELEVENLABS_API_KEY or "").strip()
    if not api_key:
        return None, "ElevenLabs API key is not set in backend/.env", False, 0

    cache_file = _cache_path(f"elevenlabs:{voice_id}:{ELEVENLABS_MODEL_ID}:{text}")
    if cache_file.exists():
        data = cache_file.read_bytes()
        if data:
            return data, None, True, 200

    url = f"https://api.elevenlabs.io/v1/text-to-speech/{voice_id}"
    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            resp = await client.post(
                url,
                params={"output_format": ELEVENLABS_OUTPUT_FORMAT},
                headers={
                    "xi-api-key": api_key,
                    "Accept": "audio/mpeg",
                    "Content-Type": "application/json",
                },
                json={
                    "text": text,
                    "model_id": ELEVENLABS_MODEL_ID,
                },
            )

        if resp.status_code == 200 and resp.content:
            cache_file.write_bytes(resp.content)
            return resp.content, None, False, 200

        reason = _map_elevenlabs_error(resp.status_code, resp.text)
        print(f"[TTS] ElevenLabs voice '{voice_id}' failed: {reason}")
        return None, reason, False, resp.status_code
    except Exception as e:
        print(f"[TTS] ElevenLabs request error, falling back: {type(e).__name__}")
        return None, f"ElevenLabs unreachable ({type(e).__name__})", False, 0


async def _synthesize_edge_tts(text: str, voice_id: str, rate: str) -> Tuple[bytes, bool]:
    """Synthesizes speech using free edge-tts with disk caching."""
    cache_file = _cache_path(f"edge:{voice_id}:{rate}:{text}")
    if cache_file.exists():
        data = cache_file.read_bytes()
        if data:
            return data, True

    last_exc: Exception | None = None
    audio_chunks = bytearray()
    for attempt in range(2):
        audio_chunks = bytearray()
        try:
            communicate = edge_tts.Communicate(text=text, voice=voice_id, rate=rate)
            async for chunk in communicate.stream():
                if chunk["type"] == "audio":
                    audio_chunks.extend(chunk["data"])
            if audio_chunks:
                break
        except Exception as exc:
            last_exc = exc
            if attempt == 0:
                continue

    if not audio_chunks:
        detail = f"No audio generated by edge-tts ({last_exc})" if last_exc else "No audio generated by edge-tts"
        raise HTTPException(status_code=502, detail=detail)

    audio_bytes = bytes(audio_chunks)
    cache_file.write_bytes(audio_bytes)
    return audio_bytes, False


@router.get("/voices")
async def list_tts_voices():
    elevenlabs_ok = bool(settings.ELEVENLABS_API_KEY and settings.ELEVENLABS_API_KEY.strip())
    return {
        "voices": SUPPORTED_VOICES,
        "default": "elevenlabs",
        "elevenlabs_configured": elevenlabs_ok,
        "elevenlabs_voice_id": settings.ELEVENLABS_VOICE_ID,
    }


@router.post("")
async def synthesize_speech(req: TtsRequest):
    raw_text = (req.text or "").strip()
    if not raw_text:
        raise HTTPException(status_code=400, detail="Text must not be empty")

    capped_text, was_truncated = cap_tts_text(raw_text, MAX_TTS_CHARS)
    requested_voice = (req.voice or "elevenlabs").strip()

    # 1. Try ElevenLabs if primary engine selected
    if requested_voice in ("elevenlabs", "", settings.ELEVENLABS_VOICE_ID) or (
        requested_voice not in EDGE_VOICE_IDS
    ):
        custom_id = (req.voice_id or "").strip()
        voice_id = custom_id or (settings.ELEVENLABS_VOICE_ID or "").strip() or BUILTIN_FREE_ELEVENLABS_VOICE_ID
        audio_bytes, fallback_reason, cache_hit, status_code = await _synthesize_elevenlabs(
            capped_text, voice_id
        )

        # If a custom/paid voice returns 402/403, auto-try the built-in free voice before Edge-TTS
        switched_note = ""
        if (
            audio_bytes is None
            and status_code in (402, 403)
            and voice_id != BUILTIN_FREE_ELEVENLABS_VOICE_ID
        ):
            orig_reason = fallback_reason or f"HTTP {status_code}"
            (
                audio_bytes,
                fallback_reason,
                cache_hit,
                status_code,
            ) = await _synthesize_elevenlabs(capped_text, BUILTIN_FREE_ELEVENLABS_VOICE_ID)
            if audio_bytes is not None:
                voice_id = BUILTIN_FREE_ELEVENLABS_VOICE_ID
                switched_note = f"{orig_reason}; auto-switched to built-in free voice"

        if audio_bytes is not None:
            return Response(
                content=audio_bytes,
                media_type="audio/mpeg",
                headers={
                    "Content-Disposition": "inline; filename=iky_speech.mp3",
                    "X-TTS-Engine": "elevenlabs",
                    "X-TTS-Voice": voice_id,
                    "X-TTS-Fallback-Reason": switched_note,
                    "X-TTS-Cache": "HIT" if cache_hit else "MISS",
                    "X-TTS-Truncated": "true" if was_truncated else "false",
                },
            )

        # Automatic fallback to Edge-TTS
        edge_bytes, edge_cache_hit = await _synthesize_edge_tts(
            capped_text, DEFAULT_EDGE_VOICE, req.rate
        )
        return Response(
            content=edge_bytes,
            media_type="audio/mpeg",
            headers={
                "Content-Disposition": "inline; filename=iky_speech.mp3",
                "X-TTS-Engine": "edge-tts",
                "X-TTS-Voice": DEFAULT_EDGE_VOICE,
                "X-TTS-Fallback-Reason": fallback_reason or "ElevenLabs unavailable",
                "X-TTS-Cache": "HIT" if edge_cache_hit else "MISS",
                "X-TTS-Truncated": "true" if was_truncated else "false",
            },
        )

    # 2. Direct Edge-TTS voice selected (Neerja or Aria)
    edge_voice = requested_voice if requested_voice in EDGE_VOICE_IDS else DEFAULT_EDGE_VOICE
    try:
        edge_bytes, edge_cache_hit = await _synthesize_edge_tts(
            capped_text, edge_voice, req.rate
        )
        return Response(
            content=edge_bytes,
            media_type="audio/mpeg",
            headers={
                "Content-Disposition": "inline; filename=iky_speech.mp3",
                "X-TTS-Engine": "edge-tts",
                "X-TTS-Voice": edge_voice,
                "X-TTS-Fallback-Reason": "",
                "X-TTS-Cache": "HIT" if edge_cache_hit else "MISS",
                "X-TTS-Truncated": "true" if was_truncated else "false",
            },
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"TTS generation error: {type(e).__name__}")
