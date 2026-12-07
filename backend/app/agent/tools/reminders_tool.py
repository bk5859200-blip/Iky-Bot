from typing import List, Dict, Any, Optional
import uuid
from datetime import datetime, timezone
from sqlalchemy import select
from app.database import AsyncSessionLocal
from app.models.reminder import ReminderModel


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _to_dict(m: ReminderModel) -> Dict[str, Any]:
    return {
        "id": m.id,
        "title": m.title,
        "description": m.description or "",
        "due_date": m.due_date or "Today",
        "is_completed": bool(m.is_completed),
    }


class RemindersTool:
    @staticmethod
    async def seed_defaults_if_empty():
        async with AsyncSessionLocal() as session:
            res = await session.execute(select(ReminderModel))
            if not res.scalars().first():
                now = _utcnow()
                session.add_all([
                    ReminderModel(
                        id="rem_1",
                        title="Submit weekly engineering progress update",
                        due_date="Today, 5:00 PM",
                        is_completed=False,
                        created_at=now,
                    ),
                    ReminderModel(
                        id="rem_2",
                        title="Review cloud billing budget thresholds",
                        due_date="Tomorrow, 11:00 AM",
                        is_completed=False,
                        created_at=now,
                    ),
                ])
                await session.commit()

    @staticmethod
    async def list_reminders(include_completed: bool = False) -> List[Dict[str, Any]]:
        """Lists user reminders from SQLite."""
        await RemindersTool.seed_defaults_if_empty()
        async with AsyncSessionLocal() as session:
            stmt = select(ReminderModel).order_by(ReminderModel.created_at.desc())
            if not include_completed:
                stmt = stmt.where(ReminderModel.is_completed.is_(False))
            res = await session.execute(stmt)
            return [_to_dict(r) for r in res.scalars().all()]

    @staticmethod
    async def create_reminder(title: str, due_date: Optional[str] = None) -> Dict[str, Any]:
        """Creates a new personal reminder in SQLite."""
        new_id = f"rem_{uuid.uuid4().hex[:6]}"
        model = ReminderModel(
            id=new_id,
            title=title,
            due_date=due_date or "Today",
            is_completed=False,
            created_at=_utcnow(),
        )
        async with AsyncSessionLocal() as session:
            session.add(model)
            await session.commit()
            await session.refresh(model)
        return {"status": "created", "reminder": _to_dict(model)}

    @staticmethod
    async def delete_reminder_direct(reminder_id: str) -> Dict[str, Any]:
        """Deletes a reminder from SQLite (called after safety confirmation)."""
        async with AsyncSessionLocal() as session:
            res = await session.execute(
                select(ReminderModel).where(ReminderModel.id == reminder_id)
            )
            model = res.scalar_one_or_none()
            if not model:
                return {"status": "not_found", "reminder_id": reminder_id}
            await session.delete(model)
            await session.commit()
            return {"status": "deleted", "reminder_id": reminder_id}
