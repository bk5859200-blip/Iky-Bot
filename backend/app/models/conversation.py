from sqlalchemy import Column, String, Boolean, DateTime, Text, JSON
from datetime import datetime, timezone
from app.database import Base


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


class ConversationModel(Base):
    __tablename__ = "conversations"

    id = Column(String(64), primary_key=True, index=True)
    title = Column(String(255), nullable=False, default="New Conversation")
    created_at = Column(DateTime, default=_utcnow)
    updated_at = Column(DateTime, default=_utcnow)


class MessageModel(Base):
    __tablename__ = "messages"

    id = Column(String(64), primary_key=True, index=True)
    conversation_id = Column(String(64), index=True, default="default")
    is_user = Column(Boolean, default=False)
    content = Column(Text, nullable=False)
    tool_calls = Column(JSON, nullable=True)
    confirmation = Column(JSON, nullable=True)
    is_voice = Column(Boolean, default=False)
    timestamp = Column(DateTime, default=_utcnow)


class PendingActionModel(Base):
    __tablename__ = "pending_actions"

    action_id = Column(String(64), primary_key=True, index=True)
    action_type = Column(String(64), nullable=False)  # "send_email", "send_telegram", "delete_task", "delete_reminder"
    title = Column(String(255), nullable=False)
    summary = Column(Text, nullable=False)
    payload = Column(JSON, nullable=False)
    is_confirmed = Column(Boolean, default=False)
    is_cancelled = Column(Boolean, default=False)
    created_at = Column(DateTime, default=_utcnow)


class ProcessedEmailModel(Base):
    __tablename__ = "processed_emails"

    message_id = Column(String(128), primary_key=True, index=True)
    sender = Column(String(255), nullable=True)
    subject = Column(String(512), nullable=True)
    processed_at = Column(DateTime, default=_utcnow)


class DeviceTokenModel(Base):
    __tablename__ = "device_tokens"

    token = Column(String(512), primary_key=True, index=True)
    platform = Column(String(32), default="android")
    updated_at = Column(DateTime, default=_utcnow)


class UserMemoryModel(Base):
    __tablename__ = "user_memories"

    key = Column(String(128), primary_key=True, index=True)
    value = Column(Text, nullable=False)
    category = Column(String(64), default="preference")
    updated_at = Column(DateTime, default=_utcnow)
