import pytest
import asyncio
from datetime import datetime
from app.scheduler.manager import scheduler_manager
from app.scheduler.triggers import create_trigger
from app.scheduler.tasks import execute_task_job, get_latest_chat_feed
from app.services.push_service import PushService
from app.services.email_poller import email_poller

@pytest.mark.asyncio
async def test_trigger_creation():
    daily_trig = create_trigger("daily", time_of_day="08:30")
    assert daily_trig is not None

    cron_trig = create_trigger("cron", cron_expression="*/15 * * * *")
    assert cron_trig is not None

    weekly_trig = create_trigger("weekly", time_of_day="10:00")
    assert weekly_trig is not None

@pytest.mark.asyncio
async def test_execute_task_job_and_notifications():
    task_id = "test_job_1"
    res = await execute_task_job(task_id, {
        "title": "Daily Morning Briefing",
        "task_type": "briefing",
        "description": "Read unread emails"
    })

    assert res["task_id"] == task_id
    assert "Morning briefing ready" in res["result"]

    # Verify push notification was recorded
    history = PushService.get_notification_history()
    assert len(history) > 0
    assert any("Daily Morning Briefing" in n["title"] for n in history)

    # Verify chat feed was updated with result
    chat_feed = get_latest_chat_feed()
    assert len(chat_feed) > 0
    assert any("Morning briefing ready" in msg["text"] for msg in chat_feed)

@pytest.mark.asyncio
async def test_scheduler_lifecycle():
    scheduler_manager.start()
    assert scheduler_manager._is_running

    # Schedule a task
    scheduled = scheduler_manager.schedule_task(
        task_id="dynamic_task_99",
        schedule_type="daily",
        time_of_day="09:00",
        task_data={"title": "Test Daily Sync"}
    )
    assert scheduled

    # Pause and resume
    assert scheduler_manager.pause_task("dynamic_task_99")
    assert scheduler_manager.resume_task("dynamic_task_99")

    # Run now
    run_res = await scheduler_manager.run_task_now("dynamic_task_99")
    assert run_res["task_id"] == "dynamic_task_99"

    # Remove
    assert scheduler_manager.remove_task("dynamic_task_99")

@pytest.mark.asyncio
async def test_email_event_poller():
    # Register an event task
    email_poller.register_event_task("vip_event_task", {
        "title": "VIP Email Arrival Alert",
        "is_active": True
    })

    # Trigger poll
    dispatched = await email_poller.poll_once()
    assert isinstance(dispatched, list)
    
    # Second poll must return 0 new dispatches because emails are recorded in SQLite
    second_dispatched = await email_poller.poll_once()
    assert len(second_dispatched) == 0
