from fastapi import APIRouter, Query
from datetime import datetime
from typing import Optional
from app.schemas.briefing import MorningBriefingResponse, BriefingItemSchema
from app.agent.tools.gmail_tool import GmailTool
from app.agent.tools.calendar_tool import CalendarTool
from app.agent.tools.reminders_tool import RemindersTool
from app.scheduler.tasks import get_latest_chat_feed

router = APIRouter(prefix="/api/briefing", tags=["Briefing"])


async def build_morning_briefing_payload() -> MorningBriefingResponse:
    """
    Generates a spoken morning briefing covering unread emails, today's schedule, and reminders.
    Used for on-demand readout and scheduled morning briefings.
    """
    unread_emails = GmailTool.read_unread_emails()
    agenda_events = CalendarTool.get_today_agenda()
    reminders = await RemindersTool.list_reminders()

    items = []
    for evt in agenda_events:
        items.append(
            BriefingItemSchema(
                title=evt["title"],
                time=evt["start_time"],
                category="calendar",
            )
        )

    for mail in unread_emails[:2]:
        items.append(
            BriefingItemSchema(
                title=f"Email: {mail['subject']} from {mail['sender'].split('@')[0]}",
                time=mail["date"],
                category="email",
            )
        )

    for rem in reminders[:2]:
        items.append(
            BriefingItemSchema(
                title=rem["title"],
                time=rem["due_date"],
                category="reminder",
            )
        )

    speech_parts = ["Good morning, User! Here is your daily briefing."]

    if unread_emails:
        top_sender = unread_emails[0]["sender"].split("@")[0].capitalize()
        speech_parts.append(
            f"You have {len(unread_emails)} unread emails, including a note from {top_sender} regarding {unread_emails[0]['subject']}."
        )
    else:
        speech_parts.append("Your inbox is completely clear.")

    if agenda_events:
        speech_parts.append(
            f"Your schedule has {len(agenda_events)} events today. First up is {agenda_events[0]['title']} at {agenda_events[0]['start_time']}."
        )
    else:
        speech_parts.append("You have no calendar meetings scheduled today.")

    if reminders:
        speech_parts.append(f"Remember to {reminders[0]['title']}.")

    speech_parts.append("Have a wonderful, productive day!")
    speech_text = " ".join(speech_parts)

    return MorningBriefingResponse(
        greeting="Hello, User!",
        date_text=datetime.now().strftime("%A, %B %d"),
        unread_emails_count=len(unread_emails),
        schedule_items_count=len(agenda_events),
        reminders_count=len(reminders),
        speech_text=speech_text,
        items=items,
    )


@router.get("/today", response_model=MorningBriefingResponse)
async def get_morning_briefing():
    return await build_morning_briefing_payload()


@router.get("/events")
async def get_scheduled_briefing_events(since: Optional[str] = Query(default=None)):
    """Returns recently executed scheduled task/briefing events so open clients can speak updates aloud."""
    feed = get_latest_chat_feed()
    if not since:
        return {"events": feed[-10:]}
    filtered = [item for item in feed if (item.get("timestamp") or "") > since]
    return {"events": filtered[-10:]}
