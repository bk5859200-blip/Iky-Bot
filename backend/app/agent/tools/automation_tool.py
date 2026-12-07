import uuid
from typing import Dict, Any, Optional
from datetime import datetime, timedelta

class AutomationTool:
    @staticmethod
    def create_automation_task(
        title: str,
        description: str,
        trigger_type: str = "time",
        schedule_type: str = "daily",
        time_of_day: Optional[str] = "08:30",
        event_type: Optional[str] = None,
        cron_expression: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        Turns a user description in plain language into a saved automation.
        Examples:
        - "Summarize unread emails every morning at 8:30 AM" -> time-based daily
        - "Notify me whenever an email from Sarah arrives" -> event-based email_arrival
        """
        task_id = f"task_{uuid.uuid4().hex[:8]}"
        task = {
            "id": task_id,
            "title": title,
            "description": description,
            "trigger_type": trigger_type,
            "schedule_type": schedule_type,
            "time_of_day": time_of_day if trigger_type == "time" else None,
            "event_type": event_type if trigger_type == "event" else None,
            "cron_expression": cron_expression,
            "is_active": True,
            "created_at": datetime.utcnow().isoformat(),
            "next_run": (datetime.utcnow() + timedelta(hours=12)).isoformat()
        }
        return {"status": "automation_created", "task": task}
