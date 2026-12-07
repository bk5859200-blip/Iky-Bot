from sqlalchemy import Column, String, Boolean, DateTime, Text, JSON
from datetime import datetime, timezone
from app.database import Base


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


class ScheduledTaskModel(Base):
    __tablename__ = "scheduled_tasks"

    id = Column(String(64), primary_key=True, index=True)
    title = Column(String(255), nullable=False)
    description = Column(Text, nullable=True)
    trigger_type = Column(String(32), default="time")  # "time" or "event"
    schedule_type = Column(String(32), default="daily")  # "daily", "weekly", "cron", "one_off", "email_arrival"
    cron_expression = Column(String(64), nullable=True)
    time_of_day = Column(String(16), nullable=True)  # "HH:MM"
    day_of_week = Column(String(16), nullable=True)  # "mon", "tue", etc.
    event_type = Column(String(64), nullable=True)  # "new_email"
    is_active = Column(Boolean, default=True)
    notify_telegram = Column(Boolean, default=False)
    last_run = Column(DateTime, nullable=True)
    next_run = Column(DateTime, nullable=True)
    task_type = Column(String(32), default="automation")  # "briefing", "reminder", "automation"
    action_payload = Column(JSON, nullable=True)
    created_at = Column(DateTime, default=_utcnow)
