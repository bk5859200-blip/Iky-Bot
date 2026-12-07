import uuid
from typing import Dict, Any, Optional
from datetime import datetime, timezone
from sqlalchemy import select
from app.database import AsyncSessionLocal
from app.models.conversation import PendingActionModel
from app.agent.tools.gmail_tool import GmailTool
from app.agent.tools.telegram_tool import TelegramTool
from app.agent.tools.reminders_tool import RemindersTool

_PENDING_ACTIONS: Dict[str, Dict[str, Any]] = {}

CRITICAL_ACTIONS = {
    "send_email",
    "send_telegram",
    "delete_task",
    "delete_reminder",
}


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


class SafetyInterceptor:
    @staticmethod
    def is_critical(action_type: str) -> bool:
        return action_type in CRITICAL_ACTIONS

    @staticmethod
    async def create_pending_action_async(
        action_type: str,
        title: str,
        summary: str,
        payload: Dict[str, Any],
    ) -> Dict[str, Any]:
        action_id = f"act_{uuid.uuid4().hex[:10]}"
        now = _utcnow()
        action = {
            "action_id": action_id,
            "action_type": action_type,
            "title": title,
            "summary": summary,
            "payload": payload,
            "is_confirmed": False,
            "is_cancelled": False,
            "created_at": now.isoformat(),
        }
        _PENDING_ACTIONS[action_id] = action
        try:
            async with AsyncSessionLocal() as session:
                session.add(
                    PendingActionModel(
                        action_id=action_id,
                        action_type=action_type,
                        title=title,
                        summary=summary,
                        payload=payload,
                        is_confirmed=False,
                        is_cancelled=False,
                        created_at=now,
                    )
                )
                await session.commit()
        except Exception as e:
            print(f"[SafetyInterceptor] Persist pending action error: {e}")
        return action

    @staticmethod
    def create_pending_action(
        action_type: str,
        title: str,
        summary: str,
        payload: Dict[str, Any],
    ) -> Dict[str, Any]:
        """Synchronous helper creating pending action in memory."""
        action_id = f"act_{uuid.uuid4().hex[:10]}"
        action = {
            "action_id": action_id,
            "action_type": action_type,
            "title": title,
            "summary": summary,
            "payload": payload,
            "is_confirmed": False,
            "is_cancelled": False,
            "created_at": _utcnow().isoformat(),
        }
        _PENDING_ACTIONS[action_id] = action
        return action

    @staticmethod
    async def get_pending_action(action_id: str) -> Optional[Dict[str, Any]]:
        if action_id in _PENDING_ACTIONS:
            return _PENDING_ACTIONS[action_id]
        async with AsyncSessionLocal() as session:
            res = await session.execute(
                select(PendingActionModel).where(PendingActionModel.action_id == action_id)
            )
            row = res.scalar_one_or_none()
            if row:
                action = {
                    "action_id": row.action_id,
                    "action_type": row.action_type,
                    "title": row.title,
                    "summary": row.summary,
                    "payload": row.payload,
                    "is_confirmed": row.is_confirmed,
                    "is_cancelled": row.is_cancelled,
                }
                _PENDING_ACTIONS[action_id] = action
                return action
        return None

    @staticmethod
    async def resolve_action(action_id: str, confirm: bool) -> Dict[str, Any]:
        """Executes or cancels the pending critical action upon user confirmation."""
        from app.services import chat_store, task_service

        action = await SafetyInterceptor.get_pending_action(action_id)
        if not action:
            return {"status": "not_found", "reply": "Action not found or already expired."}

        async with AsyncSessionLocal() as session:
            res = await session.execute(
                select(PendingActionModel).where(PendingActionModel.action_id == action_id)
            )
            row = res.scalar_one_or_none()
            if row:
                row.is_confirmed = bool(confirm)
                row.is_cancelled = not bool(confirm)
                await session.commit()

        await chat_store.update_message_confirmation(
            action_id=action_id,
            is_confirmed=bool(confirm),
            is_cancelled=not bool(confirm),
        )

        if not confirm:
            action["is_cancelled"] = True
            return {
                "status": "cancelled",
                "action_id": action_id,
                "reply": f"Cancelled '{action['title']}'. No action was taken.",
            }

        action["is_confirmed"] = True
        payload = action.get("payload", {})
        action_type = action.get("action_type")

        if action_type == "send_email":
            result = GmailTool.send_email_direct(
                to=payload.get("to", ""),
                subject=payload.get("subject", ""),
                body=payload.get("body", ""),
            )
            return {
                "status": "executed",
                "action_id": action_id,
                "reply": f"Confirmed! {result.get('message', 'Email dispatched.')}",
                "result": result,
            }

        elif action_type == "send_telegram":
            result = await TelegramTool.send_message_direct(
                message=payload.get("message", ""),
                chat_id=payload.get("chat_id"),
            )
            return {
                "status": "executed",
                "action_id": action_id,
                "reply": f"Confirmed! {result.get('message', 'Telegram message dispatched.')}",
                "result": result,
            }

        elif action_type == "delete_reminder":
            result = await RemindersTool.delete_reminder_direct(payload.get("reminder_id", ""))
            return {
                "status": "executed",
                "action_id": action_id,
                "reply": "Confirmed! Reminder has been deleted.",
                "result": result,
            }

        elif action_type == "delete_task":
            task_id = payload.get("task_id", "")
            deleted = await task_service.delete_task(task_id)
            return {
                "status": "executed" if deleted else "not_found",
                "action_id": action_id,
                "reply": (
                    f"Confirmed! Task '{payload.get('task_title', task_id)}' has been deleted."
                    if deleted
                    else f"Task '{task_id}' was not found."
                ),
                "result": {"deleted_task_id": task_id, "deleted": deleted},
            }

        return {
            "status": "executed",
            "action_id": action_id,
            "reply": f"Confirmed! Action '{action['title']}' executed successfully.",
        }
