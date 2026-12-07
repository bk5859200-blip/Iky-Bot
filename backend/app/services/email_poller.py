import asyncio
import sqlite3
from typing import Dict, Any, List
from app.config import settings
from app.agent.tools.gmail_tool import GmailTool, get_gmail_mode
from app.scheduler.tasks import execute_task_job


def _get_db_path() -> str:
    db_url = settings.DATABASE_URL
    if ":///" in db_url:
        return db_url.split(":///")[-1]
    return "iky_bot.db"


class EmailPoller:
    def __init__(self):
        self.interval = settings.EMAIL_POLL_INTERVAL_SECONDS
        self._is_polling = False
        self._event_tasks: Dict[str, Dict[str, Any]] = {}
        self._init_sqlite_table()

    def _init_sqlite_table(self):
        db_path = _get_db_path()
        try:
            with sqlite3.connect(db_path) as conn:
                cursor = conn.cursor()
                cursor.execute("""
                    CREATE TABLE IF NOT EXISTS processed_emails (
                        message_id TEXT PRIMARY KEY,
                        sender TEXT,
                        subject TEXT,
                        processed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
                    )
                """)
                if GmailTool.is_demo_mode():
                    cursor.execute(
                        "INSERT OR IGNORE INTO processed_emails (message_id, sender, subject) VALUES (?, ?, ?)",
                        ("msg_003", "billing@cloudprovider.com", "Monthly Cloud Invoice - November 2026"),
                    )
                conn.commit()
        except Exception as e:
            print(f"[EmailPoller] SQLite table init error: {e}")

    def is_email_processed(self, message_id: str) -> bool:
        db_path = _get_db_path()
        try:
            with sqlite3.connect(db_path) as conn:
                cursor = conn.cursor()
                cursor.execute("SELECT 1 FROM processed_emails WHERE message_id = ?", (message_id,))
                return cursor.fetchone() is not None
        except Exception as e:
            print(f"[EmailPoller] SQLite check error: {e}")
            return False

    def mark_email_processed(self, message_id: str, sender: str = "", subject: str = ""):
        db_path = _get_db_path()
        try:
            with sqlite3.connect(db_path) as conn:
                cursor = conn.cursor()
                cursor.execute(
                    "INSERT OR IGNORE INTO processed_emails (message_id, sender, subject) VALUES (?, ?, ?)",
                    (message_id, sender, subject),
                )
                conn.commit()
        except Exception as e:
            print(f"[EmailPoller] SQLite mark error: {e}")

    def register_event_task(self, task_id: str, task_data: Dict[str, Any]):
        """Registers a task triggered by email arrivals."""
        self._event_tasks[task_id] = task_data

    def unregister_event_task(self, task_id: str):
        self._event_tasks.pop(task_id, None)

    async def poll_once(self) -> List[Dict[str, Any]]:
        """
        Polls real Gmail (or demo inbox when OAuth is absent) for unread emails
        and fires matching event tasks once per message ID (persisted in SQLite).
        """
        unread = await asyncio.to_thread(GmailTool.read_unread_emails, 10)
        dispatched_results = []

        for email in unread:
            msg_id = email["id"]
            if not msg_id or self.is_email_processed(msg_id):
                continue

            self.mark_email_processed(msg_id, email.get("sender", ""), email.get("subject", ""))
            print(
                f"[EmailPoller] Processing new unread email [{msg_id}] from {email.get('sender', '')}: '{email.get('subject', '')}'"
            )

            for task_id, task_data in list(self._event_tasks.items()):
                if task_data.get("is_active", True):
                    task_context = dict(task_data)
                    task_context["title"] = f"Email Trigger: {task_data.get('title')}"
                    task_context["description"] = f"New email from {email['sender']}: '{email['subject']}'"
                    task_context["email_sender"] = email["sender"]
                    task_context["email_subject"] = email["subject"]
                    res = await execute_task_job(task_id, task_context)
                    dispatched_results.append(res)

        return dispatched_results

    async def start_polling_loop(self):
        self._is_polling = True
        gmail_mode = get_gmail_mode()
        mode_label = "LIVE_IMAP" if gmail_mode == "imap" else ("LIVE_OAUTH" if gmail_mode == "oauth" else "DEMO")
        print(f"[EmailPoller] Background Gmail polling started ({mode_label}, interval: {self.interval}s).")
        while self._is_polling:
            try:
                await self.poll_once()
            except Exception as e:
                print(f"[EmailPoller] Polling cycle error: {type(e).__name__}")
            await asyncio.sleep(self.interval)

    def stop(self):
        self._is_polling = False
        print("[EmailPoller] Gmail polling stopped.")


email_poller = EmailPoller()
