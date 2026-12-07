import uuid
from datetime import datetime, timezone
from typing import List, Dict, Any, Optional
from sqlalchemy import select, delete, func
from app.database import AsyncSessionLocal
from app.models.conversation import ConversationModel, MessageModel


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


async def ensure_conversation(
    conversation_id: Optional[str] = None,
    title: str = "New Chat",
) -> Dict[str, Any]:
    cid = conversation_id or f"conv_{uuid.uuid4().hex[:10]}"
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ConversationModel).where(ConversationModel.id == cid)
        )
        conv = res.scalar_one_or_none()
        if not conv:
            now = _utcnow()
            conv = ConversationModel(
                id=cid,
                title=title,
                created_at=now,
                updated_at=now,
            )
            session.add(conv)
            await session.commit()
            await session.refresh(conv)
        return {
            "id": conv.id,
            "title": conv.title,
            "created_at": conv.created_at,
            "updated_at": conv.updated_at,
        }


async def add_message(
    conversation_id: str,
    is_user: bool,
    content: str,
    tool_calls: Optional[List[str]] = None,
    confirmation: Optional[Dict[str, Any]] = None,
    is_voice: bool = False,
) -> Dict[str, Any]:
    now = _utcnow()
    msg_id = f"msg_{uuid.uuid4().hex[:12]}"

    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ConversationModel).where(ConversationModel.id == conversation_id)
        )
        conv = res.scalar_one_or_none()
        if not conv:
            title = (content[:42] + "...") if (is_user and len(content) > 42) else (content if is_user else "New Chat")
            conv = ConversationModel(
                id=conversation_id,
                title=title or "New Chat",
                created_at=now,
                updated_at=now,
            )
            session.add(conv)
        else:
            conv.updated_at = now
            if is_user and conv.title in ("New Chat", "New Conversation"):
                conv.title = (content[:42] + "...") if len(content) > 42 else content

        msg = MessageModel(
            id=msg_id,
            conversation_id=conversation_id,
            is_user=is_user,
            content=content,
            tool_calls=tool_calls,
            confirmation=confirmation,
            is_voice=is_voice,
            timestamp=now,
        )
        session.add(msg)
        await session.commit()

    return {
        "id": msg_id,
        "conversation_id": conversation_id,
        "is_user": is_user,
        "text": content,
        "tool_calls": tool_calls,
        "confirmation": confirmation,
        "is_voice": is_voice,
        "timestamp": now,
    }


async def update_message_confirmation(
    action_id: str,
    is_confirmed: bool,
    is_cancelled: bool,
):
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(MessageModel).where(MessageModel.confirmation.isnot(None))
        )
        for msg in res.scalars().all():
            conf = msg.confirmation
            if isinstance(conf, dict) and conf.get("action_id") == action_id:
                updated = dict(conf)
                updated["is_confirmed"] = is_confirmed
                updated["is_cancelled"] = is_cancelled
                msg.confirmation = updated
                await session.commit()
                break


async def list_conversations() -> List[Dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ConversationModel).order_by(ConversationModel.updated_at.desc())
        )
        convs = res.scalars().all()
        output = []
        for conv in convs:
            msg_res = await session.execute(
                select(MessageModel)
                .where(MessageModel.conversation_id == conv.id)
                .order_by(MessageModel.timestamp.desc())
            )
            msgs = msg_res.scalars().all()
            last_text = msgs[0].content if msgs else None
            output.append({
                "id": conv.id,
                "title": conv.title,
                "last_message": last_text,
                "message_count": len(msgs),
                "created_at": conv.created_at,
                "updated_at": conv.updated_at,
            })
        return output


async def get_conversation_messages(conversation_id: str) -> List[Dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(MessageModel)
            .where(MessageModel.conversation_id == conversation_id)
            .order_by(MessageModel.timestamp.asc())
        )
        msgs = res.scalars().all()
        return [
            {
                "id": m.id,
                "conversation_id": m.conversation_id,
                "is_user": m.is_user,
                "text": m.content,
                "tool_calls": m.tool_calls,
                "confirmation": m.confirmation,
                "is_voice": bool(m.is_voice),
                "timestamp": m.timestamp,
            }
            for m in msgs
        ]


async def delete_conversation(conversation_id: str) -> bool:
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(ConversationModel).where(ConversationModel.id == conversation_id)
        )
        conv = res.scalar_one_or_none()
        if not conv:
            return False
        await session.execute(
            delete(MessageModel).where(MessageModel.conversation_id == conversation_id)
        )
        await session.delete(conv)
        await session.commit()
        return True
