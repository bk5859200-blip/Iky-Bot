import asyncio
from contextlib import asynccontextmanager
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from app.config import settings
from app.database import init_db
from app.scheduler.manager import scheduler_manager
from app.services.email_poller import email_poller
from app.services import task_service
from app.agent.tools.reminders_tool import RemindersTool
from app.routers import (
    chat_router,
    tasks_router,
    briefing_router,
    notifications_router,
    settings_router,
    tts_router,
)


@asynccontextmanager
async def lifespan(app: FastAPI):
    print("[IkyBot] Starting up Iky bot backend services...")
    await init_db()
    scheduler_manager.start()
    await task_service.seed_and_sync_tasks()
    await RemindersTool.seed_defaults_if_empty()

    poll_task = asyncio.create_task(email_poller.start_polling_loop())

    yield

    print("[IkyBot] Shutting down Iky bot services...")
    email_poller.stop()
    scheduler_manager.shutdown()
    poll_task.cancel()


app = FastAPI(
    title=settings.APP_NAME,
    description="Backend API for Iky bot - Personal AI Agent mobile app",
    version="1.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=[
        "X-TTS-Engine",
        "X-TTS-Voice",
        "X-TTS-Fallback-Reason",
        "X-TTS-Cache",
        "X-TTS-Truncated",
    ],
)

app.include_router(chat_router)
app.include_router(tasks_router)
app.include_router(briefing_router)
app.include_router(notifications_router)
app.include_router(settings_router)
app.include_router(tts_router)


@app.get("/")
async def root():
    return {
        "status": "online",
        "app": settings.APP_NAME,
        "message": "Iky bot personal AI agent backend is operational.",
        "documentation": "/docs",
    }
