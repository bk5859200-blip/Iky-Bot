from datetime import datetime
from typing import Dict, Any, Optional
from app.services.push_service import PushService
from app.agent.tools.gmail_tool import GmailTool
from app.agent.tools.calendar_tool import CalendarTool
from app.agent.tools.reminders_tool import RemindersTool

_EXECUTION_RESULTS: Dict[str, Any] = {}
_CHAT_FEED: list = []


async def execute_task_job(
    task_id: str, task_data: Optional[Dict[str, Any]] = None
) -> Dict[str, Any]:
    """
    Executes a scheduled or event-triggered task.
    Sends push notification + chat message with the task result or reminder.
    """
    title = task_data.get("title", "Automated Task") if task_data else "Scheduled Task"
    task_type = task_data.get("task_type", "automation") if task_data else "automation"
    desc = task_data.get("description", "") if task_data else ""

    result_text = ""
    speech_text = ""

    if "briefing" in task_type or "briefing" in title.lower():
        unread = GmailTool.read_unread_emails()
        agenda = CalendarTool.get_today_agenda()
        reminders = await RemindersTool.list_reminders()
        result_text = (
            f"Morning briefing ready: You have {len(unread)} unread email(s) "
            f"and {len(agenda)} event(s) scheduled for today."
        )
        speech_parts = ["Good morning User! Here is your scheduled briefing."]
        if unread:
            speech_parts.append(
                f"You have {len(unread)} unread emails, top email is {unread[0]['subject']}."
            )
        if agenda:
            speech_parts.append(
                f"You have {len(agenda)} events today, starting with {agenda[0]['title']} at {agenda[0]['start_time']}."
            )
        if reminders:
            speech_parts.append(f"Reminder: {reminders[0]['title']}.")
        speech_text = " ".join(speech_parts)
    elif "email" in title.lower() or "vip" in title.lower():
        if task_data and task_data.get("email_sender"):
            result_text = (
                f"Email Alert: New message from {task_data['email_sender']}: "
                f"'{task_data.get('email_subject', '')}'"
            )
        else:
            unread = GmailTool.read_unread_emails()
            latest = unread[0] if unread else None
            if latest:
                result_text = f"Email Alert: New message from {latest['sender']}: '{latest['subject']}'"
            else:
                result_text = "Email scan completed: No new VIP emails found."
    elif "reminder" in task_type or "remind" in title.lower():
        reminders = await RemindersTool.list_reminders()
        top_rem = reminders[0]["title"] if reminders else "Reminder due"
        result_text = f"Reminder: Don't forget to {top_rem}."
    else:
        result_text = f"Automated Task '{title}' ran successfully. {desc}"

    notif = await PushService.send_push_notification(
        title=f"Iky: {title}",
        body=result_text,
        data={"task_id": task_id, "task_type": task_type},
    )

    telegram_res = None
    if task_data and task_data.get("notify_telegram"):
        from app.agent.tools.telegram_tool import TelegramTool
        telegram_res = await TelegramTool.send_message_direct(f"🔔 {title}\n{result_text}")

    chat_msg = {
        "id": f"msg_sched_{datetime.now().timestamp()}",
        "is_user": False,
        "title": title,
        "text": f"🔔 {result_text}",
        "speech_text": speech_text or result_text,
        "should_speak": "briefing" in task_type or "briefing" in title.lower(),
        "timestamp": datetime.now().isoformat(),
        "task_id": task_id,
    }
    _CHAT_FEED.append(chat_msg)

    exec_record = {
        "task_id": task_id,
        "title": title,
        "result": result_text,
        "executed_at": datetime.now().isoformat(),
        "notification_id": notif["id"],
        "telegram_result": telegram_res,
    }
    _EXECUTION_RESULTS[task_id] = exec_record
    print(f"[TaskExecutor] Completed job {task_id}: {result_text}")
    return exec_record


def get_latest_chat_feed():
    return _CHAT_FEED
