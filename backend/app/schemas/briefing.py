from pydantic import BaseModel
from typing import List

class BriefingItemSchema(BaseModel):
    title: str
    time: str
    category: str # "calendar", "email", "reminder"

class MorningBriefingResponse(BaseModel):
    greeting: str
    date_text: str
    unread_emails_count: int
    schedule_items_count: int
    reminders_count: int
    speech_text: str
    items: List[BriefingItemSchema]
