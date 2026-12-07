import pytest
from unittest.mock import AsyncMock, MagicMock, patch
from httpx import AsyncClient, ASGITransport
from app.main import app
from app.config import settings
from app.routers import tts as tts_router


@pytest.fixture
def isolated_tts_cache(tmp_path, monkeypatch):
    monkeypatch.setattr(tts_router, "TTS_CACHE_DIR", tmp_path)
    return tmp_path


@pytest.mark.asyncio
async def test_elevenlabs_mocked_success_and_disk_cache(isolated_tts_cache, monkeypatch):
    monkeypatch.setattr(settings, "ELEVENLABS_API_KEY", "test-secret-key-never-exposed")
    monkeypatch.setattr(settings, "ELEVENLABS_VOICE_ID", "56AoDkrOh6qfVPDXZ7Pt")

    fake_mp3 = b"ID3" + b"\xff\xfb\x90\x00" * 200
    mock_resp = MagicMock()
    mock_resp.status_code = 200
    mock_resp.content = fake_mp3
    mock_resp.text = ""

    mock_post = AsyncMock(return_value=mock_resp)

    with patch("app.routers.tts.httpx.AsyncClient") as mock_client_cls:
        mock_client = AsyncMock()
        mock_client.post = mock_post
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_client_cls.return_value = mock_client

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            # First request: cache MISS, hits ElevenLabs
            r1 = await ac.post(
                "/api/tts",
                json={"text": "Hello User, good morning!", "voice": "elevenlabs"},
            )
            assert r1.status_code == 200
            assert r1.content == fake_mp3
            assert r1.headers["x-tts-engine"] == "elevenlabs"
            assert r1.headers["x-tts-voice"] == "56AoDkrOh6qfVPDXZ7Pt"
            assert r1.headers["x-tts-cache"] == "MISS"
            assert mock_post.call_count == 1

            # Verify ElevenLabs request params & model
            call_kwargs = mock_post.call_args
            assert "56AoDkrOh6qfVPDXZ7Pt" in call_kwargs.args[0]
            assert call_kwargs.kwargs["params"]["output_format"] == "mp3_44100_128"
            assert call_kwargs.kwargs["headers"]["xi-api-key"] == "test-secret-key-never-exposed"
            assert call_kwargs.kwargs["json"]["model_id"] == "eleven_flash_v2_5"

            # Second request with identical text: served from disk cache (NOT billed twice)
            r2 = await ac.post(
                "/api/tts",
                json={"text": "Hello User, good morning!", "voice": "elevenlabs"},
            )
            assert r2.status_code == 200
            assert r2.content == fake_mp3
            assert r2.headers["x-tts-engine"] == "elevenlabs"
            assert r2.headers["x-tts-cache"] == "HIT"
            assert mock_post.call_count == 1  # Still 1!


@pytest.mark.asyncio
async def test_elevenlabs_caps_long_text_to_600_chars(isolated_tts_cache, monkeypatch):
    monkeypatch.setattr(settings, "ELEVENLABS_API_KEY", "test-secret-key")
    monkeypatch.setattr(settings, "ELEVENLABS_VOICE_ID", "56AoDkrOh6qfVPDXZ7Pt")

    fake_mp3 = b"ID3" + b"\x00" * 150
    mock_resp = MagicMock(status_code=200, content=fake_mp3, text="")
    mock_post = AsyncMock(return_value=mock_resp)

    long_text = ("This is a long morning briefing sentence. " * 30).strip()
    assert len(long_text) > 600

    with patch("app.routers.tts.httpx.AsyncClient") as mock_client_cls:
        mock_client = AsyncMock()
        mock_client.post = mock_post
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_client_cls.return_value = mock_client

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r = await ac.post("/api/tts", json={"text": long_text, "voice": "elevenlabs"})
            assert r.status_code == 200
            assert r.headers["x-tts-truncated"] == "true"
            sent_text = mock_post.call_args.kwargs["json"]["text"]
            assert len(sent_text) <= 600


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "status_code,body,expected_substr",
    [
        (401, "unauthorized", "401"),
        (402, "payment required", "402"),
        (403, "paid_plan_required", "403"),
        (429, "quota exceeded", "429"),
    ],
)
async def test_elevenlabs_fallback_to_edge_tts_on_error(
    isolated_tts_cache, monkeypatch, status_code, body, expected_substr
):
    secret = "sk-super-secret-elevenlabs-key"
    monkeypatch.setattr(settings, "ELEVENLABS_API_KEY", secret)
    monkeypatch.setattr(settings, "ELEVENLABS_VOICE_ID", "56AoDkrOh6qfVPDXZ7Pt")

    mock_resp = MagicMock(status_code=status_code, content=b"", text=body)
    mock_post = AsyncMock(return_value=mock_resp)
    fake_edge_audio = b"ID3" + b"\x00" * 600

    with (
        patch("app.routers.tts.httpx.AsyncClient") as mock_client_cls,
        patch(
            "app.routers.tts._synthesize_edge_tts",
            new=AsyncMock(return_value=(fake_edge_audio, False)),
        ),
    ):
        mock_client = AsyncMock()
        mock_client.post = mock_post
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_client_cls.return_value = mock_client

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r = await ac.post(
                "/api/tts",
                json={"text": f"Fallback check {status_code}", "voice": "elevenlabs"},
            )
            assert r.status_code == 200
            assert r.headers["content-type"].startswith("audio/mpeg")
            assert r.headers["x-tts-engine"] == "edge-tts"
            assert expected_substr in r.headers["x-tts-fallback-reason"]
            # Never expose API key in headers
            for h_val in r.headers.values():
                assert secret not in h_val
            assert len(r.content) > 500


@pytest.mark.asyncio
async def test_elevenlabs_fallback_when_key_missing(isolated_tts_cache, monkeypatch):
    monkeypatch.setattr(settings, "ELEVENLABS_API_KEY", "")
    fake_edge_audio = b"ID3" + b"\x00" * 600
    with patch(
        "app.routers.tts._synthesize_edge_tts",
        new=AsyncMock(return_value=(fake_edge_audio, False)),
    ):
        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r = await ac.post(
                "/api/tts",
                json={"text": "Testing missing key fallback", "voice": "elevenlabs"},
            )
            assert r.status_code == 200
            assert r.headers["x-tts-engine"] == "edge-tts"
            assert "not set" in r.headers["x-tts-fallback-reason"].lower()
            assert len(r.content) > 500


@pytest.mark.asyncio
async def test_elevenlabs_custom_voice_402_auto_tries_builtin_voice(
    isolated_tts_cache, monkeypatch
):
    monkeypatch.setattr(settings, "ELEVENLABS_API_KEY", "sk-test-secret")
    monkeypatch.setattr(settings, "ELEVENLABS_VOICE_ID", "EXAVITQu4vr4xnSDxMaL")

    fake_mp3 = b"ID3" + b"\x00" * 600
    paid_resp = MagicMock(status_code=402, content=b"", text="payment required")
    free_resp = MagicMock(status_code=200, content=fake_mp3, text="")

    called_urls = []

    async def fake_post(url, **kwargs):
        called_urls.append(url)
        if "56AoDkrOh6qfVPDXZ7Pt" in url:
            return paid_resp
        return free_resp

    with patch("app.routers.tts.httpx.AsyncClient") as mock_client_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(side_effect=fake_post)
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_client_cls.return_value = mock_client

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r = await ac.post(
                "/api/tts",
                json={
                    "text": "Test custom paid voice auto switch",
                    "voice": "elevenlabs",
                    "voice_id": "56AoDkrOh6qfVPDXZ7Pt",
                },
            )
            assert r.status_code == 200
            assert r.headers["x-tts-engine"] == "elevenlabs"
            assert r.headers["x-tts-voice"] == "EXAVITQu4vr4xnSDxMaL"
            assert "built-in" in r.headers["x-tts-fallback-reason"].lower()
            assert r.content == fake_mp3
            assert any("56AoDkrOh6qfVPDXZ7Pt" in u for u in called_urls)
            assert any("EXAVITQu4vr4xnSDxMaL" in u for u in called_urls)
