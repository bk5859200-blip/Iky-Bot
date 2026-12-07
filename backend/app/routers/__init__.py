from app.routers.chat import router as chat_router
from app.routers.tasks import router as tasks_router
from app.routers.briefing import router as briefing_router
from app.routers.notifications import router as notifications_router
from app.routers.settings import router as settings_router
from app.routers.tts import router as tts_router

__all__ = [
    "chat_router",
    "tasks_router",
    "briefing_router",
    "notifications_router",
    "settings_router",
    "tts_router",
]
