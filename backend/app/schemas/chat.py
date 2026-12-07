from pydantic import BaseModel, Field
from typing import Optional, List, Dict, Any
from datetime import datetime, timezone


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


class ActionConfirmationSchema(BaseModel):
    action_id: str
    action_type: str
    title: str
    summary: str
    payload: Dict[str, Any]
    is_confirmed: bool = False
    is_cancelled: bool = False


class ChatRequest(BaseModel):
    message: str
    conversation_id: Optional[str] = None
    is_voice: bool = False


class ChatResponse(BaseModel):
    reply: str
    conversation_id: str
    tool_calls: Optional[List[str]] = None
    confirmation: Optional[ActionConfirmationSchema] = None
    timestamp: datetime = Field(default_factory=_utcnow)


class ConfirmationRequest(BaseModel):
    action_id: str
    confirmed: bool


class ConfirmationResponse(BaseModel):
    action_id: str
    status: str  # "executed", "cancelled", "not_found"
    reply: str
    result: Optional[Dict[str, Any]] = None


class ConversationSummarySchema(BaseModel):
    id: str
    title: str
    last_message: Optional[str] = None
    message_count: int = 0
    created_at: datetime
    updated_at: datetime


class MessageItemSchema(BaseModel):
    id: str
    conversation_id: str
    is_user: bool
    text: str
    tool_calls: Optional[List[str]] = None
    confirmation: Optional[ActionConfirmationSchema] = None
    is_voice: bool = False
    timestamp: datetime
