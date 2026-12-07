import uuid
from datetime import datetime, timezone
from typing import List, Dict, Any, Optional
from sqlalchemy import select
from app.database import AsyncSessionLocal
from app.models.task import ScheduledTaskModel
from app.services.email_poller import email_poller


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _task_to_dict(model: ScheduledTaskModel) -> Dict[str, Any]:
    return {
        "id": model.id,
        "title": model.title,
        "description": model.description or "",
        "trigger_type": model.trigger_type,
        "schedule_type": model.schedule_type,
        "cron_expression": model.cron_expression,
        "time_of_day": model.time_of_day,
        "day_of_week": model.day_of_week,
        "event_type": model.event_type,
        "is_active": bool(model.is_active),
        "notify_telegram": bool(model.notify_telegram),
        "last_run": model.last_run.isoformat() if model.last_run else None,
        "next_run": model.next_run.isoformat() if model.next_run else None,
        "task_type": model.task_type or "automation",
        "action_payload": model.action_payload,
        "created_at": model.created_at.isoformat() if model.created_at else _utcnow().isoformat(),
    }


def _register_with_scheduler(task_dict: Dict[str, Any]):
    from app.scheduler.manager import scheduler_manager
    tid = task_dict["id"]
    if not task_dict.get("is_active", True):
        return
    if task_dict["schedule_type"] == "email_arrival" or task_dict["trigger_type"] == "event":
        email_poller.register_event_task(tid, task_dict)
    else:
        scheduler_manager.schedule_task(
            task_id=tid,
            schedule_type=task_dict["schedule_type"],
            time_of_day=task_dict.get("time_of_day"),
            cron_expression=task_dict.get("cron_expression"),
            day_of_week=task_dict.get("day_of_week"),
            task_data=task_dict,
        )


async def seed_and_sync_tasks():
    """Seeds default tasks if table is empty, and registers all active tasks with APScheduler/EmailPoller."""
    async with AsyncSessionLocal() as session:
        res = await session.execute(select(ScheduledTaskModel))
        existing = res.scalars().all()

        if not existing:
            now = _utcnow()
            defaults = [
                ScheduledTaskModel(
                    id="task_1",
                    title="Daily Morning Briefing",
                    description="Reads unread emails and calendar agenda via spoken voice and push notification",
                    trigger_type="time",
                    schedule_type="daily",
                    time_of_day="08:30",
                    cron_expression="30 8 * * *",
                    task_type="briefing",
                    is_active=True,
                    last_run=now,
                    next_run=now,
                    created_at=now,
                ),
                ScheduledTaskModel(
                    id="task_2",
                    title="VIP Email Monitor",
                    description="Immediate push alert whenever new email arrives from Sarah or project leads",
                    trigger_type="event",
                    schedule_type="email_arrival",
                    event_type="new_email",
                    task_type="automation",
                    is_active=True,
                    last_run=now,
                    created_at=now,
                ),
                ScheduledTaskModel(
                    id="task_3",
                    title="Weekly Progress Summary",
                    description="Generates weekly activity report and sends notification to Telegram",
                    trigger_type="time",
                    schedule_type="weekly",
                    time_of_day="18:00",
                    day_of_week="fri",
                    cron_expression="0 18 * * 5",
                    task_type="automation",
                    is_active=False,
                    next_run=now,
                    created_at=now,
                ),
            ]
            session.add_all(defaults)
            await session.commit()
            existing = defaults

        for model in existing:
            _register_with_scheduler(_task_to_dict(model))


async def list_tasks(status: Optional[str] = None) -> List[Dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        stmt = select(ScheduledTaskModel).order_by(ScheduledTaskModel.created_at.desc())
        if status == "active":
            stmt = stmt.where(ScheduledTaskModel.is_active.is_(True))
        elif status == "paused":
            stmt = stmt.where(ScheduledTaskModel.is_active.is_(False))
        res = await session.execute(stmt)
        return [_task_to_dict(m) for m in res.scalars().all()]


async def get_task(task_id: str) -> Optional[Dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ScheduledTaskModel).where(ScheduledTaskModel.id == task_id)
        )
        m = res.scalar_one_or_none()
        return _task_to_dict(m) if m else None


async def create_task(
    title: str,
    description: str = "",
    trigger_type: str = "time",
    schedule_type: str = "daily",
    time_of_day: Optional[str] = "08:30",
    day_of_week: Optional[str] = None,
    cron_expression: Optional[str] = None,
    event_type: Optional[str] = None,
    task_type: str = "automation",
    notify_telegram: bool = False,
    action_payload: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    task_id = f"task_{uuid.uuid4().hex[:8]}"
    now = _utcnow()
    model = ScheduledTaskModel(
        id=task_id,
        title=title,
        description=description or "",
        trigger_type=trigger_type,
        schedule_type=schedule_type,
        time_of_day=time_of_day if trigger_type == "time" else None,
        day_of_week=day_of_week,
        cron_expression=cron_expression,
        event_type=event_type or ("new_email" if trigger_type == "event" else None),
        task_type=task_type,
        notify_telegram=bool(notify_telegram),
        action_payload=action_payload,
        is_active=True,
        next_run=now if trigger_type == "time" else None,
        created_at=now,
    )
    async with AsyncSessionLocal() as session:
        session.add(model)
        await session.commit()
        await session.refresh(model)

    task_dict = _task_to_dict(model)
    _register_with_scheduler(task_dict)
    return task_dict


async def update_task(
    task_id: str,
    title: Optional[str] = None,
    description: Optional[str] = None,
    trigger_type: Optional[str] = None,
    schedule_type: Optional[str] = None,
    time_of_day: Optional[str] = None,
    day_of_week: Optional[str] = None,
    cron_expression: Optional[str] = None,
    notify_telegram: Optional[bool] = None,
    is_active: Optional[bool] = None,
) -> Optional[Dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ScheduledTaskModel).where(ScheduledTaskModel.id == task_id)
        )
        model = res.scalar_one_or_none()
        if not model:
            return None

        if title is not None and title != "":
            model.title = title
        if description is not None and description != "":
            model.description = description
        if trigger_type is not None and trigger_type != "":
            model.trigger_type = trigger_type
        if schedule_type is not None and schedule_type != "":
            model.schedule_type = schedule_type
        if time_of_day is not None and time_of_day != "":
            model.time_of_day = time_of_day
        if day_of_week is not None and day_of_week != "":
            model.day_of_week = day_of_week
        if cron_expression is not None and cron_expression != "":
            model.cron_expression = cron_expression
        if notify_telegram is not None:
            model.notify_telegram = bool(notify_telegram)
        if is_active is not None:
            model.is_active = is_active

        await session.commit()
        await session.refresh(model)
        task_dict = _task_to_dict(model)

    # Resync scheduler
    from app.scheduler.manager import scheduler_manager
    email_poller.unregister_event_task(task_id)
    scheduler_manager.remove_task(task_id)
    if task_dict["is_active"]:
        _register_with_scheduler(task_dict)
    return task_dict


async def toggle_task(task_id: str) -> Optional[bool]:
    from app.scheduler.manager import scheduler_manager
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ScheduledTaskModel).where(ScheduledTaskModel.id == task_id)
        )
        model = res.scalar_one_or_none()
        if not model:
            return None
        new_status = not bool(model.is_active)
        model.is_active = new_status
        await session.commit()
        task_dict = _task_to_dict(model)

    if task_dict["schedule_type"] == "email_arrival" or task_dict["trigger_type"] == "event":
        if new_status:
            email_poller.register_event_task(task_id, task_dict)
        else:
            email_poller.unregister_event_task(task_id)
    else:
        if new_status:
            if not scheduler_manager.resume_task(task_id):
                _register_with_scheduler(task_dict)
        else:
            scheduler_manager.pause_task(task_id)
    return new_status


async def mark_task_ran(task_id: str):
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ScheduledTaskModel).where(ScheduledTaskModel.id == task_id)
        )
        model = res.scalar_one_or_none()
        if model:
            model.last_run = _utcnow()
            await session.commit()


async def delete_task(task_id: str) -> bool:
    from app.scheduler.manager import scheduler_manager
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ScheduledTaskModel).where(ScheduledTaskModel.id == task_id)
        )
        model = res.scalar_one_or_none()
        if not model:
            return False
        sched_type = model.schedule_type
        trig_type = model.trigger_type
        await session.delete(model)
        await session.commit()

    if sched_type == "email_arrival" or trig_type == "event":
        email_poller.unregister_event_task(task_id)
    else:
        scheduler_manager.remove_task(task_id)
    return True
