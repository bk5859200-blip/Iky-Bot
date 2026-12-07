from datetime import datetime, timezone
from typing import Any, Dict, List
from sqlalchemy import select
from app.database import AsyncSessionLocal
from app.models.conversation import UserMemoryModel


def _utcnow() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


async def set_memory(key: str, value: str, category: str = "preference") -> Dict[str, Any]:
    clean_key = (key or "").strip().lower().replace(" ", "_")[:128]
    clean_val = (value or "").strip()
    clean_cat = (category or "preference").strip()[:64]
    if not clean_key or not clean_val:
        return {"status": "error", "message": "Both key and value are required."}

    now = _utcnow()
    async with AsyncSessionLocal() as session:
        existing = await session.get(UserMemoryModel, clean_key)
        if existing:
            existing.value = clean_val
            existing.category = clean_cat
            existing.updated_at = now
        else:
            session.add(
                UserMemoryModel(
                    key=clean_key,
                    value=clean_val,
                    category=clean_cat,
                    updated_at=now,
                )
            )
        await session.commit()

    return {
        "status": "saved",
        "key": clean_key,
        "value": clean_val,
        "category": clean_cat,
        "updated_at": now.isoformat(),
    }


async def get_all_memories() -> List[Dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        res = await session.execute(
            select(UserMemoryModel).order_by(UserMemoryModel.updated_at.desc())
        )
        rows = res.scalars().all()
        return [
            {
                "key": r.key,
                "value": r.value,
                "category": r.category or "preference",
                "updated_at": r.updated_at.isoformat() if r.updated_at else None,
            }
            for r in rows
        ]


async def delete_memory(key: str) -> bool:
    clean_key = (key or "").strip().lower().replace(" ", "_")
    async with AsyncSessionLocal() as session:
        existing = await session.get(UserMemoryModel, clean_key)
        if not existing:
            return False
        await session.delete(existing)
        await session.commit()
        return True


async def format_memories_for_prompt() -> str:
    memories = await get_all_memories()
    if not memories:
        return ""
    lines = ["USER PERSISTENT PREFERENCES & MEMORY (from SQLite):"]
    for m in memories[:25]:
        lines.append(f"- {m['key']} ({m['category']}): {m['value']}")
    return "\n".join(lines)
