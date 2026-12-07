from pathlib import Path
from typing import Optional
from pydantic_settings import BaseSettings, SettingsConfigDict

_BACKEND_DIR = Path(__file__).resolve().parent.parent
_ENV_FILE = _BACKEND_DIR / ".env"


class Settings(BaseSettings):
    APP_NAME: str = "Iky bot API"
    APP_ENV: str = "development"
    DEBUG: bool = True
    PORT: int = 8000
    HOST: str = "0.0.0.0"

    # Gemini API
    GEMINI_API_KEY: Optional[str] = ""
    GEMINI_MODEL: str = "gemini-3.8-flash"

    # ElevenLabs TTS
    ELEVENLABS_API_KEY: Optional[str] = ""
    ELEVENLABS_VOICE_ID: str = "EXAVITQu4vr4xnSDxMaL"

    # Gmail IMAP / SMTP (Simple path, no OAuth needed)
    GMAIL_ADDRESS: Optional[str] = ""
    GMAIL_APP_PASSWORD: Optional[str] = ""

    # Calendar iCal Feed (.ics URL)
    CALENDAR_ICAL_URL: Optional[str] = ""

    # Google OAuth / APIs (Optional)
    GOOGLE_CLIENT_ID: Optional[str] = ""
    GOOGLE_CLIENT_SECRET: Optional[str] = ""
    GOOGLE_REFRESH_TOKEN: Optional[str] = ""
    GOOGLE_USER_EMAIL: str = "user@example.com"

    # Telegram
    TELEGRAM_BOT_TOKEN: Optional[str] = ""
    TELEGRAM_CHAT_ID: Optional[str] = ""

    # Firebase
    FIREBASE_CREDENTIALS_PATH: Optional[str] = ""
    FIREBASE_PROJECT_ID: Optional[str] = ""

    # Database & Scheduler
    DATABASE_URL: str = f"sqlite+aiosqlite:///{(_BACKEND_DIR / 'iky_bot.db').as_posix()}"
    SCHEDULER_JOBSTORE_URL: str = f"sqlite:///{(_BACKEND_DIR / 'iky_scheduler.db').as_posix()}"
    EMAIL_POLL_INTERVAL_SECONDS: int = 60

    model_config = SettingsConfigDict(
        env_file=str(_ENV_FILE),
        extra="ignore",
    )


settings = Settings()
