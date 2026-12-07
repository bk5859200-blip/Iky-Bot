import pytest
from app.database import init_db
from app.agent.gemini_agent import GeminiAgent
from app.agent.safety import SafetyInterceptor
from app.agent.tools.gmail_tool import GmailTool
from app.agent.tools.calendar_tool import CalendarTool
from app.services import task_service


@pytest.fixture(autouse=True)
async def setup_db():
    await init_db()
    await task_service.seed_and_sync_tasks()


@pytest.mark.asyncio
async def test_gmail_tools():
    unread = GmailTool.read_unread_emails()
    assert isinstance(unread, list)
    assert len(unread) > 0
    assert unread[0]["demo_sample"] is True

    summary = GmailTool.summarize_emails()
    assert "Found" in summary or "unread" in summary

    draft = GmailTool.draft_email("test@example.com", "Test Subject", "Test Body")
    assert draft["status"] == "draft_created"


@pytest.mark.asyncio
async def test_calendar_tools():
    agenda = CalendarTool.get_today_agenda()
    assert isinstance(agenda, list)
    assert len(agenda) > 0

    new_evt = CalendarTool.create_event("Product Review", "04:00 PM")
    assert new_evt["status"] == "created"


@pytest.mark.asyncio
async def test_what_are_my_tasks_returns_real_saved_tasks():
    # Create a distinct task in SQLite
    created = await task_service.create_task(
        title="Verify Quarterly Tax Filing",
        description="Check tax documents and send reminder",
        trigger_type="time",
        schedule_type="daily",
        time_of_day="11:15",
    )
    try:
        agent = GeminiAgent()
        res = await agent.process_message("what are my tasks right now?")
        reply = res["reply"]
        assert "Verify Quarterly Tax Filing" in reply
        assert "[list of" not in reply.lower()
    finally:
        await task_service.delete_task(created["id"])


@pytest.mark.asyncio
async def test_safety_interception_for_email():
    agent = GeminiAgent()
    res = await agent.process_message("send email to sarah.lead@innovate.io saying the code is ready")
    assert res["confirmation"] is not None
    action_id = res["confirmation"]["action_id"]
    assert res["confirmation"]["action_type"] == "send_email"

    resolve_res = await SafetyInterceptor.resolve_action(action_id, confirm=True)
    assert resolve_res["status"] == "executed"
    assert "Confirmed" in resolve_res["reply"]


@pytest.mark.asyncio
async def test_safety_interception_cancellation():
    agent = GeminiAgent()
    res = await agent.process_message("send telegram message to my team saying deploy is live")
    assert res["confirmation"] is not None
    action_id = res["confirmation"]["action_id"]

    resolve_res = await SafetyInterceptor.resolve_action(action_id, confirm=False)
    assert resolve_res["status"] == "cancelled"


@pytest.mark.asyncio
async def test_natural_weekday_reminder_creates_task():
    agent = GeminiAgent()
    res = await agent.process_message("remind me every weekday at 7 to revise DBMS")
    reply = res["reply"]
    assert "dbms" in reply.lower()
    assert "[list" not in reply.lower()

    tasks = await task_service.list_tasks()
    matching = [t for t in tasks if "dbms" in (t["title"] + " " + t["description"]).lower()]
    assert len(matching) >= 1
    task = matching[0]
    assert task["time_of_day"] in ("07:00", "7:00")
    await task_service.delete_task(task["id"])


@pytest.mark.asyncio
async def test_persistent_memory_and_429_model_fallback(monkeypatch):
    from unittest.mock import MagicMock
    from app.services import memory_service

    await memory_service.set_memory("study_subject", "Distributed Systems", "preference")
    prompt_block = await memory_service.format_memories_for_prompt()
    assert "Distributed Systems" in prompt_block

    agent = GeminiAgent()
    if agent._client is None:
        pytest.skip("google-genai client not initialized without key")

    calls = []

    def fake_generate_content(**kwargs):
        model = kwargs["model"]
        calls.append(model)
        # First model raises 429 on every attempt -> triggers backoff retry then falls back to next model
        if model == calls[0] and len([c for c in calls if c == model]) <= 3:
            raise RuntimeError("429 RESOURCE_EXHAUSTED quota exceeded")
        part = MagicMock()
        content = MagicMock()
        content.parts = [part]
        cand = MagicMock()
        cand.content = content
        resp = MagicMock()
        resp.candidates = [cand]
        resp.function_calls = []
        resp.text = f"Remembered your focus on Distributed Systems (answered by {model})."
        return resp

    # Speed up asyncio.sleep during backoff test
    import asyncio
    async def fast_sleep(_sec):
        return None

    monkeypatch.setattr(asyncio, "sleep", fast_sleep)
    monkeypatch.setattr(agent._client.models, "generate_content", fake_generate_content)

    res = await agent.process_message("what am I studying?")
    assert "Distributed Systems" in res["reply"]
    assert len(set(calls)) >= 2  # Retried 429 then switched to fallback model!
    await memory_service.delete_memory("study_subject")
