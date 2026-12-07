import asyncio
from fastapi import APIRouter
from pydantic import BaseModel
from app.config import settings
from app.scheduler.manager import scheduler_manager
from app.agent.tools.gmail_tool import GmailTool, get_gmail_mode
from app.agent.tools.calendar_tool import CalendarTool, get_calendar_mode
from app.agent.tools.telegram_tool import TelegramTool, is_telegram_configured
from app.services.push_service import PushService, is_firebase_configured
from app.services import memory_service

router = APIRouter(prefix="/api/settings", tags=["Settings"])


class VoiceSettingsUpdate(BaseModel):
    elevenlabs_voice_id: str


@router.get("/status")
async def get_system_status():
    gemini_ok = bool(settings.GEMINI_API_KEY and settings.GEMINI_API_KEY.strip())
    elevenlabs_ok = bool(settings.ELEVENLABS_API_KEY and settings.ELEVENLABS_API_KEY.strip())

    gmail_mode = get_gmail_mode()
    calendar_mode = get_calendar_mode()
    gmail_ok = gmail_mode != "demo"
    calendar_ok = calendar_mode != "demo"

    gmail_account = None
    if gmail_mode == "imap":
        gmail_account = (settings.GMAIL_ADDRESS or "").strip() or None
    elif gmail_mode == "oauth":
        gmail_account = (settings.GOOGLE_USER_EMAIL or "").strip() or None

    telegram_ok = is_telegram_configured()
    firebase_ok = is_firebase_configured()

    registered_devices = 0
    try:
        registered_devices = len(await PushService.list_device_tokens())
    except Exception:
        pass

    missing_keys = []
    if not gemini_ok:
        missing_keys.append("GEMINI_API_KEY")
    if not elevenlabs_ok:
        missing_keys.append("ElevenLabs API Key (using Edge-TTS fallback)")
    if not gmail_ok:
        missing_keys.append("Gmail (GMAIL_ADDRESS & GMAIL_APP_PASSWORD)")
    if not calendar_ok:
        missing_keys.append("Calendar (CALENDAR_ICAL_URL)")
    if not telegram_ok:
        missing_keys.append("Telegram Bot Token / Chat ID")
    if not firebase_ok:
        missing_keys.append("Firebase Credentials (Optional Push)")

    return {
        "app_name": settings.APP_NAME,
        "environment": settings.APP_ENV,
        "gemini_api_configured": gemini_ok,
        "gemini_model": settings.GEMINI_MODEL,
        "elevenlabs_configured": elevenlabs_ok,
        "elevenlabs_voice_id": settings.ELEVENLABS_VOICE_ID,
        "gmail_configured": gmail_ok,
        "gmail_mode": gmail_mode,
        "gmail_account": gmail_account,
        "calendar_configured": calendar_ok,
        "calendar_mode": calendar_mode,
        "google_user_email": gmail_account,
        "telegram_configured": telegram_ok,
        "firebase_configured": firebase_ok,
        "registered_push_devices": registered_devices,
        "scheduler_running": scheduler_manager._is_running,
        "read_updates_aloud_default": True,
        "missing_keys": missing_keys,
    }


@router.post("/test/gmail")
async def test_gmail_integration():
    mode = get_gmail_mode()
    if mode == "demo":
        return {
            "ok": False,
            "connected": False,
            "mode": "demo",
            "message": "Gmail not connected. Set GMAIL_ADDRESS and GMAIL_APP_PASSWORD in backend/.env (or optional Google OAuth).",
        }
    try:
        unread = await asyncio.to_thread(GmailTool.read_unread_emails, 3)
        acct = (settings.GMAIL_ADDRESS if mode == "imap" else settings.GOOGLE_USER_EMAIL) or "Gmail"
        return {
            "ok": True,
            "connected": True,
            "mode": mode,
            "unread_count": len(unread),
            "message": f"Gmail connected ({mode.upper()}) for {acct}: {len(unread)} unread email(s) fetched.",
        }
    except Exception as e:
        # Never expose passwords or credentials in error text
        return {
            "ok": False,
            "connected": False,
            "mode": mode,
            "message": f"Gmail check failed ({type(e).__name__}). Verify Gmail address and App Password in backend/.env.",
        }


@router.post("/test/calendar")
async def test_calendar_integration():
    mode = get_calendar_mode()
    if mode == "demo":
        return {
            "ok": False,
            "connected": False,
            "mode": "demo",
            "message": "Calendar not connected. Set CALENDAR_ICAL_URL in backend/.env (or optional Google OAuth).",
        }
    try:
        today_events = await asyncio.to_thread(CalendarTool.get_today_agenda)
        upcoming = await asyncio.to_thread(CalendarTool.list_events, 7)
        note = " (read-only iCal feed)" if mode == "ical" else ""
        return {
            "ok": True,
            "connected": True,
            "mode": mode,
            "today_count": len(today_events),
            "upcoming_count": len(upcoming),
            "message": f"Calendar connected ({mode.upper()}{note}): {len(today_events)} today, {len(upcoming)} upcoming (7d).",
        }
    except Exception as e:
        # Never log or expose secret iCal URL in responses
        return {
            "ok": False,
            "connected": False,
            "mode": mode,
            "message": f"Calendar fetch failed ({type(e).__name__}). Check CALENDAR_ICAL_URL in backend/.env.",
        }


@router.post("/test/google")
async def test_google_integration():
    gmail_res = await test_gmail_integration()
    cal_res = await test_calendar_integration()
    ok = bool(gmail_res.get("ok") or cal_res.get("ok"))
    connected = bool(gmail_res.get("connected") or cal_res.get("connected"))
    return {
        "ok": ok,
        "connected": connected,
        "gmail": gmail_res,
        "calendar": cal_res,
        "message": f"Gmail: {gmail_res['message']}\nCalendar: {cal_res['message']}",
    }


@router.post("/test/telegram")
async def test_telegram_integration():
    if not is_telegram_configured():
        return {
            "ok": False,
            "connected": False,
            "message": "Telegram not connected. Set TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID in backend/.env.",
        }
    res = await TelegramTool.send_message_direct(
        "Iky bot test notification: Telegram integration is connected!"
    )
    if res.get("status") == "sent":
        return {
            "ok": True,
            "connected": True,
            "message": res.get("message", "Test Telegram message sent!"),
        }
    return {
        "ok": False,
        "connected": False,
        "message": res.get("error", "Telegram test failed."),
    }


@router.post("/test/push")
async def test_push_integration():
    notif = await PushService.send_push_notification(
        title="Iky bot Test Push",
        body="Push notification delivery test from Settings.",
        data={"type": "test"},
    )
    is_live = notif.get("mode") == "FCM_LIVE"
    sent = notif.get("fcm_sent_count", 0)
    devs = notif.get("registered_devices", 0)
    err = notif.get("error")

    if is_live and sent > 0:
        return {
            "ok": True,
            "connected": True,
            "message": f"Firebase FCM push sent to {sent}/{devs} registered device(s).",
        }
    if is_live and devs == 0:
        return {
            "ok": False,
            "connected": True,
            "message": "Firebase Admin is configured, but 0 device tokens are registered yet. Open the app on Android/Web with Firebase configured.",
        }
    return {
        "ok": False,
        "connected": False,
        "message": err or "Firebase credentials missing in backend/.env; dispatched locally only.",
    }


@router.patch("/voice")
async def update_voice_settings(req: VoiceSettingsUpdate):
    vid = (req.elevenlabs_voice_id or "").strip()
    if vid:
        settings.ELEVENLABS_VOICE_ID = vid
        await memory_service.set_memory("elevenlabs_voice_id", vid, category="system")
    return {"ok": True, "elevenlabs_voice_id": settings.ELEVENLABS_VOICE_ID}


@router.get("/memory")
async def list_memories():
    return {"memories": await memory_service.get_all_memories()}


@router.delete("/memory/{key}")
async def remove_memory(key: str):
    deleted = await memory_service.delete_memory(key)
    return {"deleted": deleted, "key": key}
