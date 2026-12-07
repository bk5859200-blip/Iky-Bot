from fastapi import APIRouter, HTTPException
from typing import List, Optional
from app.schemas.task import ScheduledTaskCreate, ScheduledTaskUpdate, ScheduledTaskResponse
from app.scheduler.manager import scheduler_manager
from app.services import task_service

router = APIRouter(prefix="/api/tasks", tags=["Tasks & Automations"])


@router.get("", response_model=List[ScheduledTaskResponse])
async def list_tasks(status: Optional[str] = None):
    await task_service.seed_and_sync_tasks()
    return await task_service.list_tasks(status=status)


@router.post("", response_model=ScheduledTaskResponse)
async def create_task(req: ScheduledTaskCreate):
    return await task_service.create_task(
        title=req.title,
        description=req.description or "",
        trigger_type=req.trigger_type,
        schedule_type=req.schedule_type,
        time_of_day=req.time_of_day,
        day_of_week=req.day_of_week,
        cron_expression=req.cron_expression,
        event_type=req.event_type,
        task_type=req.task_type,
        notify_telegram=req.notify_telegram,
        action_payload=req.action_payload,
    )


@router.get("/{task_id}", response_model=ScheduledTaskResponse)
async def get_task(task_id: str):
    task = await task_service.get_task(task_id)
    if not task:
        raise HTTPException(status_code=404, detail="Task not found")
    return task


@router.patch("/{task_id}", response_model=ScheduledTaskResponse)
async def update_task(task_id: str, req: ScheduledTaskUpdate):
    updated = await task_service.update_task(
        task_id=task_id,
        title=req.title,
        description=req.description,
        trigger_type=req.trigger_type,
        schedule_type=req.schedule_type,
        time_of_day=req.time_of_day,
        day_of_week=req.day_of_week,
        cron_expression=req.cron_expression,
        notify_telegram=req.notify_telegram,
        is_active=req.is_active,
    )
    if not updated:
        raise HTTPException(status_code=404, detail="Task not found")
    return updated


@router.patch("/{task_id}/toggle")
async def toggle_task_status(task_id: str):
    new_status = await task_service.toggle_task(task_id)
    if new_status is None:
        raise HTTPException(status_code=404, detail="Task not found")
    return {"task_id": task_id, "is_active": new_status}


@router.post("/{task_id}/run")
async def run_task_immediately(task_id: str):
    task = await task_service.get_task(task_id)
    if not task:
        raise HTTPException(status_code=404, detail="Task not found")
    result = await scheduler_manager.run_task_now(task_id, task)
    await task_service.mark_task_ran(task_id)
    return result


@router.delete("/{task_id}")
async def delete_task(task_id: str):
    deleted = await task_service.delete_task(task_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="Task not found")
    return {"status": "deleted", "task_id": task_id}
