from sqlalchemy.ext.asyncio import create_async_engine, async_sessionmaker, AsyncSession
from sqlalchemy.orm import declarative_base
from sqlalchemy import text
from app.config import settings

engine = create_async_engine(
    settings.DATABASE_URL,
    echo=False,
    connect_args={"check_same_thread": False},
)

AsyncSessionLocal = async_sessionmaker(
    bind=engine,
    class_=AsyncSession,
    expire_on_commit=False,
    autocommit=False,
    autoflush=False,
)

Base = declarative_base()


async def get_db():
    async with AsyncSessionLocal() as session:
        try:
            yield session
        finally:
            await session.close()


async def init_db():
    import app.models  # noqa: F401 - ensures all ORM models are registered

    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

        # Lightweight column migrations for existing SQLite DBs
        migrations = [
            ("messages", "confirmation", "ALTER TABLE messages ADD COLUMN confirmation JSON"),
            ("scheduled_tasks", "day_of_week", "ALTER TABLE scheduled_tasks ADD COLUMN day_of_week VARCHAR(16)"),
            ("scheduled_tasks", "notify_telegram", "ALTER TABLE scheduled_tasks ADD COLUMN notify_telegram BOOLEAN DEFAULT 0"),
        ]
        for table, col, ddl in migrations:
            res = await conn.execute(text(f"PRAGMA table_info({table})"))
            cols = [row[1] for row in res.fetchall()]
            if col not in cols:
                await conn.execute(text(ddl))
