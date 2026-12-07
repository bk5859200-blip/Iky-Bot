from sqlalchemy import Column, String, Boolean, DateTime, Text
from datetime import datetime, timezone
from app.database import Base


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


class ReminderModel(Base):
    __tablename__ = "reminders"

    id = Column(String(64), primary_key=True, index=True)
    title = Column(String(255), nullable=False)
    description = Column(Text, nullable=True)
    due_date = Column(String(64), nullable=True)
    is_completed = Column(Boolean, default=False)
    created_at = Column(DateTime, default=_utcnow)
