from pydantic import BaseModel, ConfigDict
from typing import Optional, Dict, Any
from datetime import datetime


class ScheduledTaskBase(BaseModel):
    title: str
    description: Optional[str] = None
    trigger_type: str = "time"  # "time" or "event"
    schedule_type: str = "daily"  # "daily", "weekly", "cron", "one_off", "email_arrival"
    cron_expression: Optional[str] = None
    time_of_day: Optional[str] = "08:30"
    day_of_week: Optional[str] = None
    event_type: Optional[str] = None
    task_type: str = "automation"
    notify_telegram: bool = False
    action_payload: Optional[Dict[str, Any]] = None


class ScheduledTaskCreate(ScheduledTaskBase):
    pass


class ScheduledTaskUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    trigger_type: Optional[str] = None
    schedule_type: Optional[str] = None
    time_of_day: Optional[str] = None
    day_of_week: Optional[str] = None
    cron_expression: Optional[str] = None
    notify_telegram: Optional[bool] = None
    is_active: Optional[bool] = None


class ScheduledTaskResponse(ScheduledTaskBase):
    id: str
    is_active: bool
    last_run: Optional[datetime] = None
    next_run: Optional[datetime] = None
    created_at: datetime

    model_config = ConfigDict(from_attributes=True)
