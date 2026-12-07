import pytest
from httpx import AsyncClient, ASGITransport
from app.main import app
from app.database import init_db
from app.scheduler.manager import scheduler_manager
from app.services import task_service


@pytest.fixture(autouse=True)
async def ensure_ready():
    await init_db()
    scheduler_manager.start()
    await task_service.seed_and_sync_tasks()
    yield


@pytest.mark.asyncio
async def test_health_root():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp = await ac.get("/")
        assert resp.status_code == 200
        data = resp.json()
        assert data["status"] == "online"


@pytest.mark.asyncio
async def test_morning_briefing_endpoint():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp = await ac.get("/api/briefing/today")
        assert resp.status_code == 200
        data = resp.json()
        assert "greeting" in data
        assert "speech_text" in data
        assert len(data["speech_text"]) > 20


@pytest.mark.asyncio
async def test_chat_and_conversations_persistence():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        # Create conversation
        resp_new = await ac.post("/api/conversations", json={"title": "Test Persistence Chat"})
        assert resp_new.status_code == 200
        conv_id = resp_new.json()["id"]

        # Send 2 messages
        r1 = await ac.post("/api/chat", json={"message": "Hi Iky, remember the code word is Mango42.", "conversation_id": conv_id})
        assert r1.status_code == 200

        r2 = await ac.post("/api/chat", json={"message": "What are my tasks?", "conversation_id": conv_id})
        assert r2.status_code == 200
        assert "Daily Morning Briefing" in r2.json()["reply"]

        # Confirm listed in GET /api/conversations
        convs_resp = await ac.get("/api/conversations")
        assert convs_resp.status_code == 200
        convs = convs_resp.json()
        assert any(c["id"] == conv_id and c["message_count"] == 4 for c in convs)

        # Confirm messages returned in GET /api/conversations/{id}/messages
        msgs_resp = await ac.get(f"/api/conversations/{conv_id}/messages")
        assert msgs_resp.status_code == 200
        msgs = msgs_resp.json()
        assert len(msgs) == 4
        assert msgs[0]["text"] == "Hi Iky, remember the code word is Mango42."

        # Delete conversation
        del_resp = await ac.delete(f"/api/conversations/{conv_id}")
        assert del_resp.status_code == 200


@pytest.mark.asyncio
async def test_tasks_crud_api():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp_list = await ac.get("/api/tasks")
        assert resp_list.status_code == 200
        assert len(resp_list.json()) >= 2

        new_task_payload = {
            "title": "Evening Hydration Check",
            "description": "Remind User to drink water",
            "trigger_type": "time",
            "schedule_type": "daily",
            "time_of_day": "19:30",
        }
        resp_create = await ac.post("/api/tasks", json=new_task_payload)
        assert resp_create.status_code == 200
        created = resp_create.json()
        task_id = created["id"]
        assert created["title"] == "Evening Hydration Check"

        # Verify agent's "what are my tasks" includes the newly created task
        resp_chat = await ac.post("/api/chat", json={"message": "what are my tasks?"})
        assert resp_chat.status_code == 200
        assert "Evening Hydration Check" in resp_chat.json()["reply"]

        # Toggle, update, run, delete
        resp_toggle = await ac.patch(f"/api/tasks/{task_id}/toggle")
        assert resp_toggle.status_code == 200
        assert resp_toggle.json()["is_active"] is False

        resp_upd = await ac.patch(f"/api/tasks/{task_id}", json={"title": "Evening Water Check"})
        assert resp_upd.status_code == 200
        assert resp_upd.json()["title"] == "Evening Water Check"

        resp_run = await ac.post(f"/api/tasks/{task_id}/run")
        assert resp_run.status_code == 200

        resp_del = await ac.delete(f"/api/tasks/{task_id}")
        assert resp_del.status_code == 200


@pytest.mark.asyncio
async def test_tts_endpoint():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        voices_resp = await ac.get("/api/tts/voices")
        assert voices_resp.status_code == 200
        voices = voices_resp.json()["voices"]
        assert any(v["id"] == "en-IN-NeerjaNeural" for v in voices)
        assert any(v["id"] == "en-US-AriaNeural" for v in voices)

        tts_resp = await ac.post(
            "/api/tts",
            json={"text": "Hello User, good morning!", "voice": "en-IN-NeerjaNeural"},
        )
        assert tts_resp.status_code == 200
        assert tts_resp.headers["content-type"].startswith("audio/mpeg")
        assert len(tts_resp.content) > 500


@pytest.mark.asyncio
async def test_system_settings_status():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp = await ac.get("/api/settings/status")
        assert resp.status_code == 200
        status_data = resp.json()
        assert "app_name" in status_data
        assert status_data["scheduler_running"] is True
