from fastapi import APIRouter, HTTPException
from typing import List, Optional
from pydantic import BaseModel
from app.schemas.chat import (
    ChatRequest,
    ChatResponse,
    ConfirmationRequest,
    ConfirmationResponse,
    ActionConfirmationSchema,
    ConversationSummarySchema,
    MessageItemSchema,
)
from app.agent.gemini_agent import gemini_agent
from app.agent.safety import SafetyInterceptor
from app.services import chat_store

router = APIRouter(tags=["Chat & Conversations"])


class CreateConversationRequest(BaseModel):
    title: Optional[str] = "New Chat"


@router.post("/api/chat", response_model=ChatResponse)
async def send_chat_message(req: ChatRequest):
    conv = await chat_store.ensure_conversation(req.conversation_id)
    conv_id = conv["id"]

    # Fetch recent history before saving new turn
    prior_messages = await chat_store.get_conversation_messages(conv_id)

    # Persist user message in SQLite
    await chat_store.add_message(
        conversation_id=conv_id,
        is_user=True,
        content=req.message,
        is_voice=req.is_voice,
    )

    # Agent processing with tool calling
    result = await gemini_agent.process_message(
        user_message=req.message,
        conversation_id=conv_id,
        is_voice=req.is_voice,
        history=prior_messages,
    )

    confirmation_dict = result.get("confirmation")
    confirmation_schema = (
        ActionConfirmationSchema(**confirmation_dict) if confirmation_dict else None
    )

    # Persist bot reply in SQLite
    await chat_store.add_message(
        conversation_id=conv_id,
        is_user=False,
        content=result.get("reply", ""),
        tool_calls=result.get("tool_calls"),
        confirmation=confirmation_dict,
    )

    return ChatResponse(
        reply=result.get("reply", ""),
        conversation_id=conv_id,
        tool_calls=result.get("tool_calls"),
        confirmation=confirmation_schema,
    )


@router.post("/api/chat/confirm", response_model=ConfirmationResponse)
async def confirm_action(req: ConfirmationRequest):
    resolution = await SafetyInterceptor.resolve_action(
        action_id=req.action_id,
        confirm=req.confirmed,
    )
    return ConfirmationResponse(
        action_id=req.action_id,
        status=resolution.get("status", "unknown"),
        reply=resolution.get("reply", ""),
        result=resolution.get("result"),
    )


@router.get("/api/conversations", response_model=List[ConversationSummarySchema])
async def get_conversations():
    return await chat_store.list_conversations()


@router.post("/api/conversations", response_model=ConversationSummarySchema)
async def create_conversation(req: Optional[CreateConversationRequest] = None):
    title = (req.title if req and req.title else "New Chat")
    conv = await chat_store.ensure_conversation(None, title=title)
    return ConversationSummarySchema(
        id=conv["id"],
        title=conv["title"],
        last_message=None,
        message_count=0,
        created_at=conv["created_at"],
        updated_at=conv["updated_at"],
    )


@router.get("/api/conversations/{conversation_id}/messages", response_model=List[MessageItemSchema])
async def get_conversation_messages(conversation_id: str):
    return await chat_store.get_conversation_messages(conversation_id)


@router.delete("/api/conversations/{conversation_id}")
async def delete_conversation(conversation_id: str):
    deleted = await chat_store.delete_conversation(conversation_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="Conversation not found")
    return {"status": "deleted", "conversation_id": conversation_id}
