from apscheduler.triggers.cron import CronTrigger
from apscheduler.triggers.date import DateTrigger
from apscheduler.triggers.interval import IntervalTrigger
from datetime import datetime
from typing import Optional, Any

def create_trigger(
    schedule_type: str,
    time_of_day: Optional[str] = "08:30",
    cron_expression: Optional[str] = None,
    day_of_week: Optional[str] = None,
    one_off_date: Optional[datetime] = None,
    interval_seconds: Optional[int] = None
) -> Any:
    """
    Constructs APScheduler trigger based on schedule type.
    Supported: cron, daily, weekly, weekdays, one_off, interval.
    """
    if schedule_type == "cron" and cron_expression:
        parts = cron_expression.strip().split()
        if len(parts) == 5:
            return CronTrigger.from_crontab(cron_expression)
        return CronTrigger(minute="*/30")

    elif schedule_type == "daily":
        hour, minute = 8, 30
        if time_of_day and ":" in time_of_day:
            h_str, m_str = time_of_day.split(":")
            hour, minute = int(h_str), int(m_str)
        return CronTrigger(hour=hour, minute=minute)

    elif schedule_type in ("weekly", "weekdays"):
        hour, minute = 9, 0
        if time_of_day and ":" in time_of_day:
            h_str, m_str = time_of_day.split(":")
            hour, minute = int(h_str), int(m_str)
        dow = "mon-fri" if (schedule_type == "weekdays" or day_of_week == "weekdays") else (day_of_week or "mon")
        return CronTrigger(day_of_week=dow, hour=hour, minute=minute)

    elif schedule_type == "one_off":
        run_date = one_off_date or datetime.now()
        return DateTrigger(run_date=run_date)

    elif schedule_type == "interval":
        sec = interval_seconds or 60
        return IntervalTrigger(seconds=sec)

    # Default fallback trigger
    return CronTrigger(hour=8, minute=30)
