import uuid
from pathlib import Path
from typing import Dict, Any, List, Optional
from datetime import datetime, timezone
from sqlalchemy import select
from app.config import settings
from app.database import AsyncSessionLocal
from app.models.conversation import DeviceTokenModel

try:
    import firebase_admin
    from firebase_admin import credentials as fb_credentials, messaging as fb_messaging
    _FIREBASE_ADMIN_AVAILABLE = True
except ImportError:
    firebase_admin = None
    fb_credentials = None
    fb_messaging = None
    _FIREBASE_ADMIN_AVAILABLE = False

_NOTIFICATION_HISTORY: List[Dict[str, Any]] = []


def _utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def is_firebase_configured() -> bool:
    cred_path = (settings.FIREBASE_CREDENTIALS_PATH or "").strip()
    return bool(cred_path and Path(cred_path).exists())


def _ensure_firebase_app() -> Optional[str]:
    """Initializes firebase_admin app once if credentials file exists. Returns error message or None."""
    if not _FIREBASE_ADMIN_AVAILABLE:
        return "firebase-admin package not installed"
    cred_path = (settings.FIREBASE_CREDENTIALS_PATH or "").strip()
    if not cred_path:
        return "FIREBASE_CREDENTIALS_PATH is not set in backend/.env"
    if not Path(cred_path).exists():
        return "Firebase credentials JSON file not found at configured path"

    if not firebase_admin._apps:
        try:
            cred = fb_credentials.Certificate(cred_path)
            firebase_admin.initialize_app(cred)
        except Exception as e:
            return f"Firebase initialization failed ({type(e).__name__})"
    return None


class PushService:
    @staticmethod
    async def register_device_token(token: str, platform: str = "android") -> Dict[str, Any]:
        cleaned = (token or "").strip()
        if not cleaned:
            return {"status": "error", "error": "Empty token"}
        now = _utcnow()
        async with AsyncSessionLocal() as session:
            res = await session.execute(
                select(DeviceTokenModel).where(DeviceTokenModel.token == cleaned)
            )
            existing = res.scalar_one_or_none()
            if existing:
                existing.platform = platform
                existing.updated_at = now
            else:
                session.add(
                    DeviceTokenModel(token=cleaned, platform=platform, updated_at=now)
                )
            await session.commit()
        return {"status": "registered", "platform": platform}

    @staticmethod
    async def list_device_tokens() -> List[str]:
        async with AsyncSessionLocal() as session:
            res = await session.execute(select(DeviceTokenModel.token))
            return [row[0] for row in res.fetchall()]

    @staticmethod
    async def send_push_notification(
        title: str,
        body: str,
        data: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        """
        Sends a push notification via Firebase Cloud Messaging to all registered device tokens
        when FIREBASE_CREDENTIALS_PATH is configured; otherwise logs locally.
        """
        notif_id = f"notif_{uuid.uuid4().hex[:8]}"
        tokens = []
        try:
            tokens = await PushService.list_device_tokens()
        except Exception:
            tokens = []

        fcm_sent = 0
        fcm_failed = 0
        fcm_error: Optional[str] = None
        mode = "LOCAL_ONLY"

        init_err = _ensure_firebase_app()
        if init_err is None:
            mode = "FCM_LIVE"
            if tokens:
                str_data = {str(k): str(v) for k, v in (data or {}).items()}
                for tok in tokens:
                    try:
                        msg = fb_messaging.Message(
                            notification=fb_messaging.Notification(title=title, body=body),
                            data=str_data,
                            token=tok,
                        )
                        fb_messaging.send(msg)
                        fcm_sent += 1
                    except Exception as e:
                        fcm_failed += 1
                        fcm_error = f"FCM send error ({type(e).__name__})"
            else:
                fcm_error = "No device tokens registered yet (open the app on Android/Web to register)"
        else:
            fcm_error = init_err

        notification = {
            "id": notif_id,
            "title": title,
            "body": body,
            "data": data or {},
            "timestamp": datetime.now().isoformat(),
            "status": "delivered" if (mode == "LOCAL_ONLY" or fcm_sent > 0) else "pending_device",
            "mode": mode,
            "fcm_sent_count": fcm_sent,
            "fcm_failed_count": fcm_failed,
            "registered_devices": len(tokens),
            "error": fcm_error,
        }
        _NOTIFICATION_HISTORY.insert(0, notification)
        print(f"[PushNotification] ({mode}) '{title}' -> sent={fcm_sent}/{len(tokens)}")
        return notification

    @staticmethod
    def get_notification_history(limit: int = 20) -> List[Dict[str, Any]]:
        return _NOTIFICATION_HISTORY[:limit]
