from fastapi import APIRouter, HTTPException
from pydantic import BaseModel
from app.services.push_service import PushService
from app.scheduler.tasks import get_latest_chat_feed

router = APIRouter(prefix="/api/notifications", tags=["Notifications"])


class RegisterTokenRequest(BaseModel):
    token: str
    platform: str = "android"


@router.get("")
async def get_notifications():
    tokens = await PushService.list_device_tokens()
    return {
        "notifications": PushService.get_notification_history(),
        "chat_feed": get_latest_chat_feed(),
        "registered_devices": len(tokens),
    }


@router.post("/register-token")
async def register_fcm_token(req: RegisterTokenRequest):
    if not (req.token or "").strip():
        raise HTTPException(status_code=400, detail="Token must not be empty")
    return await PushService.register_device_token(req.token, req.platform)
