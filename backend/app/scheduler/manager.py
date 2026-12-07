import asyncio
from apscheduler.schedulers.asyncio import AsyncIOScheduler
from apscheduler.jobstores.sqlalchemy import SQLAlchemyJobStore
from typing import Dict, Any, Optional
from datetime import datetime
from app.config import settings
from app.scheduler.triggers import create_trigger
from app.scheduler.tasks import execute_task_job

class SchedulerManager:
    def __init__(self):
        # Configure SQLite jobstore for persistence
        jobstores = {
            'default': SQLAlchemyJobStore(url=settings.SCHEDULER_JOBSTORE_URL)
        }
        self.scheduler = AsyncIOScheduler(jobstores=jobstores)
        self._is_running = False
        self._tasks_cache: Dict[str, Dict[str, Any]] = {}

    def _ensure_active_loop(self):
        try:
            loop = asyncio.get_running_loop()
            if self.scheduler._eventloop is None or self.scheduler._eventloop.is_closed():
                self.scheduler._eventloop = loop
        except RuntimeError:
            pass

    def start(self):
        self._ensure_active_loop()
        if not self.scheduler.running:
            try:
                self.scheduler.start()
                self._is_running = True
                print("[SchedulerManager] APScheduler started with SQLite JobStore.")
            except Exception as e:
                if "already running" in str(e).lower():
                    self._is_running = True
                else:
                    print(f"[SchedulerManager] Error starting APScheduler: {e}")
        else:
            self._is_running = True

    def shutdown(self):
        if self.scheduler.running:
            self.scheduler.shutdown(wait=False)
            self._is_running = False
            print("[SchedulerManager] APScheduler shut down.")

    def schedule_task(
        self,
        task_id: str,
        schedule_type: str,
        time_of_day: Optional[str] = "08:30",
        cron_expression: Optional[str] = None,
        day_of_week: Optional[str] = None,
        task_data: Optional[Dict[str, Any]] = None
    ) -> bool:
        """Schedules a task in APScheduler."""
        self._ensure_active_loop()
        self._tasks_cache[task_id] = task_data or {}
        if schedule_type == "email_arrival":
            # Event-based triggers are handled via event polling service
            return True

        trigger = create_trigger(
            schedule_type=schedule_type,
            time_of_day=time_of_day,
            cron_expression=cron_expression,
            day_of_week=day_of_week,
        )

        try:
            # Replace existing job if present
            if self.scheduler.get_job(task_id):
                self.scheduler.remove_job(task_id)

            self.scheduler.add_job(
                func=execute_task_job,
                trigger=trigger,
                id=task_id,
                name=task_data.get("title", task_id) if task_data else task_id,
                kwargs={"task_id": task_id, "task_data": task_data},
                replace_existing=True
            )
            print(f"[SchedulerManager] Job '{task_id}' scheduled with trigger {trigger}.")
            return True
        except Exception as e:
            print(f"[SchedulerManager] Failed to schedule job '{task_id}': {e}")
            return False

    def pause_task(self, task_id: str) -> bool:
        try:
            job = self.scheduler.get_job(task_id)
            if job:
                self.scheduler.pause_job(task_id)
                return True
        except Exception as e:
            print(f"[SchedulerManager] Error pausing job: {e}")
        return False

    def resume_task(self, task_id: str) -> bool:
        try:
            job = self.scheduler.get_job(task_id)
            if job:
                self.scheduler.resume_job(task_id)
                return True
        except Exception as e:
            print(f"[SchedulerManager] Error resuming job: {e}")
        return False

    def remove_task(self, task_id: str) -> bool:
        try:
            job = self.scheduler.get_job(task_id)
            if job:
                self.scheduler.remove_job(task_id)
            self._tasks_cache.pop(task_id, None)
            return True
        except Exception as e:
            print(f"[SchedulerManager] Error removing job: {e}")
        return False

    async def run_task_now(self, task_id: str, task_data: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        """Manually trigger immediate execution of a task."""
        data = task_data or self._tasks_cache.get(task_id) or {"title": f"Task {task_id}"}
        return await execute_task_job(task_id, data)

scheduler_manager = SchedulerManager()
