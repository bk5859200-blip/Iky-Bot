import httpx
from typing import Dict, Any, Optional
from app.config import settings


def is_telegram_configured() -> bool:
    return bool(
        (settings.TELEGRAM_BOT_TOKEN or "").strip()
        and (settings.TELEGRAM_CHAT_ID or "").strip()
    )


class TelegramTool:
    @staticmethod
    async def send_message_direct(
        message: str, chat_id: Optional[str] = None
    ) -> Dict[str, Any]:
        """
        Sends a message via Telegram Bot API when TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID exist.
        Never logs or exposes the bot token.
        """
        target_chat = (chat_id or settings.TELEGRAM_CHAT_ID or "").strip()
        token = (settings.TELEGRAM_BOT_TOKEN or "").strip()

        if token and target_chat:
            try:
                async with httpx.AsyncClient(timeout=10.0) as client:
                    resp = await client.post(
                        f"https://api.telegram.org/bot{token}/sendMessage",
                        json={"chat_id": target_chat, "text": message},
                    )
                if resp.status_code == 200:
                    payload = resp.json()
                    if payload.get("ok"):
                        return {
                            "status": "sent",
                            "mode": "LIVE",
                            "telegram_status": 200,
                            "message": f"Telegram message sent to chat {target_chat}.",
                            "text": message,
                        }
                    desc = payload.get("description", "Telegram API returned ok=false")
                    return {
                        "status": "error",
                        "mode": "LIVE",
                        "telegram_status": resp.status_code,
                        "error": desc,
                    }

                err_desc = f"Telegram HTTP {resp.status_code}"
                try:
                    err_json = resp.json()
                    if err_json.get("description"):
                        err_desc = f"{err_desc}: {err_json['description']}"
                except Exception:
                    pass
                return {
                    "status": "error",
                    "mode": "LIVE",
                    "telegram_status": resp.status_code,
                    "error": err_desc,
                }
            except Exception as e:
                return {
                    "status": "error",
                    "mode": "LIVE",
                    "error": f"Telegram network error ({type(e).__name__})",
                }

        return {
            "status": "simulated_sent",
            "mode": "DEMO_SAMPLE_DATA",
            "message": "[Demo Mode - Telegram Bot Token or Chat ID not set in backend/.env]",
            "text": message,
        }
