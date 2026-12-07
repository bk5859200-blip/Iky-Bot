import asyncio
import re
from typing import Dict, Any, List, Optional
from app.config import settings
from app.agent.tools.gmail_tool import GmailTool
from app.agent.tools.calendar_tool import CalendarTool
from app.agent.tools.reminders_tool import RemindersTool
from app.agent.tools.search_tool import SearchTool
from app.agent.safety import SafetyInterceptor
from app.services import memory_service

try:
    from google import genai
    from google.genai import types
    _GENAI_AVAILABLE = True
except ImportError:
    _GENAI_AVAILABLE = False

SYSTEM_INSTRUCTION = """
You are Iky, User's personal AI agent mobile assistant.
Your tone is warm, clean, concise, and helpful.

STRICT GROUNDING & TOOL RULES:
1. NEVER output placeholders (such as "[list of events]", "[tasks here]", "[insert summary]") and NEVER invent or guess tasks, reminders, emails, or calendar events.
2. Whenever the user asks about their tasks, automations, plans, schedule, reminders, emails, or calendar, you MUST call the appropriate tool(s) FIRST and base your answer strictly on the returned tool output.
3. If the user asks about "tasks or plans" or "what do I have", call BOTH `list_tasks` and `list_reminders` (and `get_today_agenda` if relevant) before answering.
4. When a user describes a new task or reminder automation in plain language (e.g. "remind me every weekday at 7 to revise DBMS" or "every morning at 8:30 check my emails"), ALWAYS call `create_task` to save it into the database and APScheduler, then confirm the saved title, schedule, and time. For weekday schedules ("every weekday", "Mon-Fri"), set `schedule_type='cron'`, `cron_expression='M H * * 1-5'`, and `time_of_day='HH:MM'`.
5. PERSISTENT MEMORY: Whenever the user states a personal preference, routine, study topic, or recurring instruction (e.g. "I prefer concise replies", "My study topic is DBMS"), call `save_user_preference` so you remember it across sessions.
6. In demo mode, when `gmail` or `calendar` or `telegram` tools indicate `DEMO_SAMPLE_DATA` (because keys are missing in `.env`), clearly tell the user that the returned email/calendar items are demo sample data and that live sync is unavailable until the corresponding keys are added. If `create_calendar_event` returns `ICAL_READONLY` (`unsupported`), clearly explain that creating events is not supported in read-only iCal URL mode.
7. SAFETY: Outgoing messages (`send_email`, `send_telegram_message`) and deletions (`delete_task`, `delete_reminder`) automatically trigger a confirmation card. When a tool returns `confirmation_required`, explain clearly that you prepared the action and ask the user to tap Confirm or Cancel on the card below.
"""

FALLBACK_GEMINI_MODELS = [
    "gemini-3.8-flash",
    "gemini-3.7-flash",
    "gemini-3.5-flash",
    "gemini-3.5-flash-lite",
    "gemini-3.1-flash-lite",
]


def _build_tool_declarations() -> List[Any]:
    if not _GENAI_AVAILABLE:
        return []

    S = types.Schema
    T = types.Type

    return [
        types.FunctionDeclaration(
            name="list_tasks",
            description="List saved scheduled tasks and automations from the database.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "status": S(
                        type=T.STRING,
                        description="Optional filter: 'all', 'active', or 'paused'. Defaults to 'all'.",
                    ),
                },
            ),
        ),
        types.FunctionDeclaration(
            name="create_task",
            description="Create and save a new scheduled task or event-triggered automation.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "title": S(type=T.STRING, description="Short task title."),
                    "description": S(type=T.STRING, description="What the task does."),
                    "trigger_type": S(
                        type=T.STRING,
                        description="'time' for scheduled tasks or 'event' for email arrival triggers.",
                    ),
                    "schedule_type": S(
                        type=T.STRING,
                        description="'daily', 'weekly', 'cron', 'one_off', or 'email_arrival'.",
                    ),
                    "time_of_day": S(type=T.STRING, description="Time in HH:MM 24h format, e.g. '08:30'."),
                    "day_of_week": S(type=T.STRING, description="Day of week for weekly tasks, e.g. 'mon', 'fri'."),
                    "cron_expression": S(type=T.STRING, description="5-field cron string if schedule_type is 'cron'."),
                    "notify_telegram": S(type=T.BOOLEAN, description="Set true to also send reminders/results to Telegram."),
                },
                required=["title", "description"],
            ),
        ),
        types.FunctionDeclaration(
            name="update_task",
            description="Update an existing scheduled task's title, description, time, or active status.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "task_id": S(type=T.STRING, description="The ID of the task to update."),
                    "title": S(type=T.STRING, description="New title."),
                    "description": S(type=T.STRING, description="New description."),
                    "time_of_day": S(type=T.STRING, description="New time HH:MM."),
                    "notify_telegram": S(type=T.BOOLEAN, description="Enable or disable Telegram notifications for this task."),
                    "is_active": S(type=T.BOOLEAN, description="True to activate, False to pause."),
                },
                required=["task_id"],
            ),
        ),
        types.FunctionDeclaration(
            name="delete_task",
            description="Request deletion of a scheduled task (requires user safety confirmation).",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "task_id": S(type=T.STRING, description="The ID of the task to delete."),
                },
                required=["task_id"],
            ),
        ),
        types.FunctionDeclaration(
            name="list_reminders",
            description="List personal reminders saved in the database.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "include_completed": S(type=T.BOOLEAN, description="Include completed reminders."),
                },
            ),
        ),
        types.FunctionDeclaration(
            name="create_reminder",
            description="Create and save a personal reminder.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "title": S(type=T.STRING, description="Reminder text."),
                    "due_date": S(type=T.STRING, description="Due date/time description, e.g. 'Today, 5:00 PM'."),
                },
                required=["title"],
            ),
        ),
        types.FunctionDeclaration(
            name="delete_reminder",
            description="Request deletion of a reminder (requires user safety confirmation).",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "reminder_id": S(type=T.STRING, description="The ID of the reminder to delete."),
                },
                required=["reminder_id"],
            ),
        ),
        types.FunctionDeclaration(
            name="read_unread_emails",
            description="Read unread emails from Gmail (returns demo sample data when Google OAuth is not configured).",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "max_results": S(type=T.INTEGER, description="Maximum number of emails to return."),
                },
            ),
        ),
        types.FunctionDeclaration(
            name="search_emails",
            description="Search emails by sender, subject, or keyword.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "query": S(type=T.STRING, description="Search keyword or sender."),
                    "max_results": S(type=T.INTEGER, description="Maximum number of results."),
                },
                required=["query"],
            ),
        ),
        types.FunctionDeclaration(
            name="summarize_emails",
            description="Summarize unread emails.",
            parameters=S(type=T.OBJECT, properties={}),
        ),
        types.FunctionDeclaration(
            name="draft_email",
            description="Create an email draft without sending it.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "to": S(type=T.STRING, description="Recipient email address."),
                    "subject": S(type=T.STRING, description="Email subject."),
                    "body": S(type=T.STRING, description="Email body text."),
                },
                required=["to", "subject", "body"],
            ),
        ),
        types.FunctionDeclaration(
            name="send_email",
            description="Prepare sending an email (always intercepted for safety confirmation before sending).",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "to": S(type=T.STRING, description="Recipient email address."),
                    "subject": S(type=T.STRING, description="Email subject."),
                    "body": S(type=T.STRING, description="Email body text."),
                },
                required=["to", "subject", "body"],
            ),
        ),
        types.FunctionDeclaration(
            name="get_today_agenda",
            description="Get today's Google Calendar events (returns demo sample data when Google OAuth is not configured).",
            parameters=S(type=T.OBJECT, properties={}),
        ),
        types.FunctionDeclaration(
            name="list_calendar_events",
            description="List upcoming Google Calendar events.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "days_ahead": S(type=T.INTEGER, description="Number of days ahead to check."),
                },
            ),
        ),
        types.FunctionDeclaration(
            name="create_calendar_event",
            description="Create a new calendar event.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "title": S(type=T.STRING, description="Event title."),
                    "start_time": S(type=T.STRING, description="Start time, e.g. '04:00 PM'."),
                    "end_time": S(type=T.STRING, description="End time."),
                    "event_date": S(type=T.STRING, description="YYYY-MM-DD date."),
                },
                required=["title", "start_time"],
            ),
        ),
        types.FunctionDeclaration(
            name="web_search",
            description="Search the web for current information or facts.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "query": S(type=T.STRING, description="Search query."),
                },
                required=["query"],
            ),
        ),
        types.FunctionDeclaration(
            name="send_telegram_message",
            description="Send a message via Telegram bot (always intercepted for safety confirmation).",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "message": S(type=T.STRING, description="Message text to send."),
                },
                required=["message"],
            ),
        ),
        types.FunctionDeclaration(
            name="save_user_preference",
            description="Save a persistent user preference, routine, or personal fact into SQLite memory.",
            parameters=S(
                type=T.OBJECT,
                properties={
                    "key": S(type=T.STRING, description="Short snake_case memory key, e.g. 'study_focus'."),
                    "value": S(type=T.STRING, description="Preference or fact value."),
                    "category": S(type=T.STRING, description="Category such as 'preference', 'routine', or 'fact'."),
                },
                required=["key", "value"],
            ),
        ),
        types.FunctionDeclaration(
            name="get_user_preferences",
            description="Retrieve saved persistent preferences and personal facts from SQLite memory.",
            parameters=S(type=T.OBJECT, properties={}),
        ),
    ]


class GeminiAgent:
    def __init__(self):
        self.api_key = settings.GEMINI_API_KEY
        self.model_name = settings.GEMINI_MODEL or "gemini-3-flash-preview"
        self._client = None
        self._active_model_name: Optional[str] = None
        self._tool_declarations = _build_tool_declarations()

        if _GENAI_AVAILABLE and self.api_key:
            try:
                self._client = genai.Client(
                    api_key=self.api_key,
                    http_options=types.HttpOptions(
                        timeout=15000,
                        retry_options=types.HttpRetryOptions(attempts=1),
                    ),
                )
                self._active_model_name = self.model_name
            except Exception as e:
                print(f"[GeminiAgent] Error initializing google-genai Client: {e}")

    async def _execute_tool(
        self,
        name: str,
        args: Dict[str, Any],
        pending_confirmations: List[Dict[str, Any]],
    ) -> Dict[str, Any]:
        """Executes a tool call and returns real grounded output for Gemini."""
        from app.services import task_service
        if name == "list_tasks":
            status = args.get("status", "all")
            status_arg = None if status == "all" else status
            tasks = await task_service.list_tasks(status=status_arg)
            return {"count": len(tasks), "tasks": tasks}

        if name == "create_task":
            created = await task_service.create_task(
                title=args.get("title", "New Automation"),
                description=args.get("description", ""),
                trigger_type=args.get("trigger_type", "time"),
                schedule_type=args.get("schedule_type", "daily"),
                time_of_day=args.get("time_of_day", "08:30"),
                day_of_week=args.get("day_of_week"),
                cron_expression=args.get("cron_expression"),
                notify_telegram=bool(args.get("notify_telegram", False)),
            )
            return {"status": "created", "task": created}

        if name == "update_task":
            updated = await task_service.update_task(
                task_id=args.get("task_id", ""),
                title=args.get("title"),
                description=args.get("description"),
                time_of_day=args.get("time_of_day"),
                notify_telegram=args.get("notify_telegram"),
                is_active=args.get("is_active"),
            )
            if not updated:
                return {"status": "not_found", "task_id": args.get("task_id")}
            return {"status": "updated", "task": updated}

        if name == "delete_task":
            tid = args.get("task_id", "")
            task = await task_service.get_task(tid)
            title = task["title"] if task else tid
            conf = await SafetyInterceptor.create_pending_action_async(
                action_type="delete_task",
                title=f"Delete task '{title}'?",
                summary=f"This will permanently remove scheduled task '{title}'.",
                payload={"task_id": tid, "task_title": title},
            )
            pending_confirmations.append(conf)
            return {
                "status": "confirmation_required",
                "action_id": conf["action_id"],
                "message": "Ask user to tap Confirm or Cancel on the safety card.",
            }

        if name == "list_reminders":
            rems = await RemindersTool.list_reminders(
                include_completed=bool(args.get("include_completed", False))
            )
            return {"count": len(rems), "reminders": rems}

        if name == "create_reminder":
            res = await RemindersTool.create_reminder(
                title=args.get("title", "Reminder"),
                due_date=args.get("due_date"),
            )
            return res

        if name == "delete_reminder":
            rid = args.get("reminder_id", "")
            rems = await RemindersTool.list_reminders(include_completed=True)
            match = next((r for r in rems if r["id"] == rid), None)
            if not match and rems:
                match = rems[0]
                rid = match["id"]
            title = match["title"] if match else rid
            conf = await SafetyInterceptor.create_pending_action_async(
                action_type="delete_reminder",
                title=f"Delete reminder '{title}'?",
                summary=f"This will permanently remove reminder '{title}'.",
                payload={"reminder_id": rid, "title": title},
            )
            pending_confirmations.append(conf)
            return {
                "status": "confirmation_required",
                "action_id": conf["action_id"],
                "message": "Ask user to tap Confirm or Cancel on the safety card.",
            }

        if name == "read_unread_emails":
            emails = GmailTool.read_unread_emails(max_results=int(args.get("max_results", 5)))
            return {
                "mode": "DEMO_SAMPLE_DATA" if GmailTool.is_demo_mode() else "LIVE",
                "note": "Gmail credentials missing in .env; returning sample demo emails." if GmailTool.is_demo_mode() else "Live Gmail",
                "count": len(emails),
                "emails": emails,
            }

        if name == "search_emails":
            emails = GmailTool.search_emails(
                query=args.get("query", ""),
                max_results=int(args.get("max_results", 5)),
            )
            return {
                "mode": "DEMO_SAMPLE_DATA" if GmailTool.is_demo_mode() else "LIVE",
                "count": len(emails),
                "emails": emails,
            }

        if name == "summarize_emails":
            return {
                "mode": "DEMO_SAMPLE_DATA" if GmailTool.is_demo_mode() else "LIVE",
                "summary": GmailTool.summarize_emails(),
            }

        if name == "draft_email":
            return GmailTool.draft_email(
                to=args.get("to", ""),
                subject=args.get("subject", ""),
                body=args.get("body", ""),
            )

        if name == "send_email":
            to = args.get("to", "recipient@example.com")
            subject = args.get("subject", "Message from User")
            body = args.get("body", "")
            conf = await SafetyInterceptor.create_pending_action_async(
                action_type="send_email",
                title=f"Send email to {to}?",
                summary=f"Subject: '{subject}'\nPreview: {body}",
                payload={"to": to, "subject": subject, "body": body},
            )
            pending_confirmations.append(conf)
            return {
                "status": "confirmation_required",
                "mode": "DEMO_SAMPLE_DATA" if GmailTool.is_demo_mode() else "LIVE",
                "action_id": conf["action_id"],
                "message": "Safety confirmation card created. Ask user to confirm or cancel.",
            }

        if name == "get_today_agenda":
            events = CalendarTool.get_today_agenda()
            return {
                "mode": "DEMO_SAMPLE_DATA" if CalendarTool.is_demo_mode() else "LIVE",
                "note": "Calendar iCal URL / OAuth missing in .env; returning sample demo calendar events." if CalendarTool.is_demo_mode() else "Live Calendar",
                "count": len(events),
                "events": events,
            }

        if name == "list_calendar_events":
            events = CalendarTool.list_events(days_ahead=int(args.get("days_ahead", 7)))
            return {
                "mode": "DEMO_SAMPLE_DATA" if CalendarTool.is_demo_mode() else "LIVE",
                "count": len(events),
                "events": events,
            }

        if name == "create_calendar_event":
            return CalendarTool.create_event(
                title=args.get("title", "New Event"),
                start_time=args.get("start_time", "10:00 AM"),
                end_time=args.get("end_time"),
                event_date=args.get("event_date"),
            )

        if name == "web_search":
            return await SearchTool.search_web(args.get("query", ""))

        if name == "send_telegram_message":
            msg = args.get("message", "")
            conf = await SafetyInterceptor.create_pending_action_async(
                action_type="send_telegram",
                title="Send Telegram notification?",
                summary=f'Message: "{msg}"',
                payload={"message": msg},
            )
            pending_confirmations.append(conf)
            has_tg = bool(settings.TELEGRAM_BOT_TOKEN and settings.TELEGRAM_CHAT_ID)
            return {
                "status": "confirmation_required",
                "mode": "LIVE" if has_tg else "DEMO_SAMPLE_DATA",
                "action_id": conf["action_id"],
                "message": "Safety confirmation card created. Ask user to confirm or cancel.",
            }

        if name == "save_user_preference":
            return await memory_service.set_memory(
                key=args.get("key", "note"),
                value=args.get("value", ""),
                category=args.get("category", "preference"),
            )

        if name == "get_user_preferences":
            mems = await memory_service.get_all_memories()
            return {"count": len(mems), "memories": mems}

        return {"error": f"Unknown tool '{name}'"}

    @staticmethod
    def _is_retryable_error(exc: Exception) -> bool:
        msg = str(exc).upper()
        return any(
            token in msg
            for token in ("429", "RESOURCE_EXHAUSTED", "503", "UNAVAILABLE", "TIMEOUT")
        )

    async def _generate_with_backoff(self, model_candidate: str, contents: List[Any], config: Any):
        backoff_delays = [0.8, 1.6]
        for attempt in range(len(backoff_delays) + 1):
            try:
                return await asyncio.to_thread(
                    self._client.models.generate_content,
                    model=model_candidate,
                    contents=contents,
                    config=config,
                )
            except Exception as exc:
                if attempt < len(backoff_delays) and self._is_retryable_error(exc):
                    await asyncio.sleep(backoff_delays[attempt])
                    continue
                raise

    async def _run_genai_tool_loop(
        self,
        user_message: str,
        history: Optional[List[Dict[str, Any]]] = None,
    ) -> Optional[Dict[str, Any]]:
        if not (self._client and _GENAI_AVAILABLE):
            return None

        candidates = []
        for m in [self._active_model_name, self.model_name, *FALLBACK_GEMINI_MODELS]:
            if m and m not in candidates:
                candidates.append(m)

        mem_block = await memory_service.format_memories_for_prompt()
        full_instruction = (
            f"{SYSTEM_INSTRUCTION}\n\n{mem_block}" if mem_block else SYSTEM_INSTRUCTION
        )

        tool_cfg = types.GenerateContentConfig(
            system_instruction=full_instruction,
            tools=[types.Tool(function_declarations=self._tool_declarations)],
            temperature=0.3,
        )

        # Build conversation contents from recent history
        base_contents: List[Any] = []
        if history:
            for item in history[-8:]:
                role = "user" if item.get("is_user") else "model"
                text = item.get("text") or ""
                if text:
                    base_contents.append(
                        types.Content(role=role, parts=[types.Part.from_text(text=text)])
                    )
        base_contents.append(
            types.Content(role="user", parts=[types.Part.from_text(text=user_message)])
        )

        for model_candidate in candidates:
            contents = list(base_contents)
            tool_calls_executed: List[str] = []
            pending_confirmations: List[Dict[str, Any]] = []

            try:
                for _ in range(6):
                    response = await self._generate_with_backoff(
                        model_candidate=model_candidate,
                        contents=contents,
                        config=tool_cfg,
                    )

                    if not response.candidates:
                        break

                    model_content = response.candidates[0].content
                    contents.append(model_content)

                    fn_calls = response.function_calls or []
                    if not fn_calls:
                        reply_text = (response.text or "").strip()
                        if reply_text:
                            self._active_model_name = model_candidate
                            return {
                                "reply": reply_text,
                                "tool_calls": tool_calls_executed + [f"gemini:{model_candidate}"],
                                "confirmation": pending_confirmations[0] if pending_confirmations else None,
                            }
                        break

                    # Execute all requested function calls and send results back to Gemini
                    response_parts = []
                    for fc in fn_calls:
                        fn_name = fc.name
                        fn_args = dict(fc.args) if fc.args else {}
                        tool_calls_executed.append(fn_name)
                        tool_result = await self._execute_tool(
                            fn_name, fn_args, pending_confirmations
                        )
                        response_parts.append(
                            types.Part.from_function_response(
                                name=fn_name,
                                response={"result": tool_result},
                            )
                        )

                    contents.append(types.Content(role="user", parts=response_parts))

                # If loop ended with confirmations or text
                if pending_confirmations:
                    self._active_model_name = model_candidate
                    return {
                        "reply": "Please confirm or cancel the action below before I proceed.",
                        "tool_calls": tool_calls_executed,
                        "confirmation": pending_confirmations[0],
                    }
            except Exception as e:
                print(f"[GeminiAgent] google-genai call on '{model_candidate}' failed: {e}")

        return None

    async def process_message(
        self,
        user_message: str,
        conversation_id: str = "default",
        is_voice: bool = False,
        history: Optional[List[Dict[str, Any]]] = None,
    ) -> Dict[str, Any]:
        """
        Processes user query through google-genai tool calling loop, with real-DB fallback.
        """
        # 1. Try real Gemini tool-calling loop first
        genai_result = await self._run_genai_tool_loop(user_message, history=history)
        if genai_result is not None:
            return genai_result

        # 2. Grounded deterministic fallback (if Gemini API is unavailable/rate-limited)
        low = user_message.lower().strip()
        tool_calls_executed: List[str] = []

        # Natural preference saving fallback
        pref_match = re.match(r"^(?:remember(?:\s+that)?|save preference)\s+(.+)$", user_message.strip(), re.I)
        if pref_match:
            pref_val = pref_match.group(1).strip()
            saved = await memory_service.set_memory("user_note", pref_val, "preference")
            return {
                "reply": f"Got it — I've saved that to your memory: \"{saved['value']}\".",
                "tool_calls": ["save_user_preference"],
            }

        # Natural recurring task fallback (e.g. "remind me every weekday at 7 to revise DBMS")
        if ("remind me" in low or "every weekday" in low or "every day" in low or "create task" in low) and (
            " to " in low or " at " in low
        ):
            from app.services import task_service
            hour, minute = 8, 30
            t_match = re.search(r"\bat\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b", low)
            if t_match:
                hour = int(t_match.group(1))
                minute = int(t_match.group(2) or 0)
                ampm = t_match.group(3)
                if ampm == "pm" and hour < 12:
                    hour += 12
                elif ampm == "am" and hour == 12:
                    hour = 0
            time_str = f"{hour:02d}:{minute:02d}"
            is_weekdays = "weekday" in low
            sched_type = "cron" if is_weekdays else "daily"
            cron_expr = f"{minute} {hour} * * 1-5" if is_weekdays else None
            to_match = re.search(r"\bto\s+(.+)$", user_message.strip(), re.I)
            action_title = to_match.group(1).strip().rstrip(".") if to_match else user_message.strip()
            title = action_title[:60].capitalize()
            created = await task_service.create_task(
                title=title,
                description=user_message.strip(),
                trigger_type="time",
                schedule_type=sched_type,
                time_of_day=time_str,
                day_of_week="mon-fri" if is_weekdays else None,
                cron_expression=cron_expr,
            )
            freq_label = "every weekday (Mon–Fri)" if is_weekdays else "daily"
            return {
                "reply": f"Done! I've scheduled '{created['title']}' {freq_label} at {time_str}.",
                "tool_calls": ["create_task"],
            }

        if "send email" in low or ("send" in low and "to" in low and "@" in low):
            to = "sarah.lead@innovate.io" if "sarah" in low else "recipient@example.com"
            conf = await SafetyInterceptor.create_pending_action_async(
                action_type="send_email",
                title=f"Send email to {to}?",
                summary="Subject: 'Project Update'\nPreview: Hi, here is the requested update.",
                payload={"to": to, "subject": "Project Update", "body": "Hi, here is the requested update."},
            )
            return {
                "reply": f"I've prepared the email to {to}. Please confirm below to send.",
                "tool_calls": ["send_email"],
                "confirmation": conf,
            }

        if "telegram" in low and any(w in low for w in ["send", "message", "notify", "ping"]):
            conf = await SafetyInterceptor.create_pending_action_async(
                action_type="send_telegram",
                title="Send Telegram notification?",
                summary=f'Message: "{user_message.strip()}"',
                payload={"message": user_message.strip()},
            )
            return {
                "reply": "I've prepared the Telegram message. Please confirm below to send.",
                "tool_calls": ["send_telegram_message"],
                "confirmation": conf,
            }

        if any(w in low for w in ["task", "plan", "schedule", "automation"]):
            from app.services import task_service
            tasks = await task_service.list_tasks()
            rems = await RemindersTool.list_reminders()
            tool_calls_executed.extend(["list_tasks", "list_reminders"])
            lines = ["Here are your saved tasks and automations:"]
            for t in tasks:
                status_str = "Active" if t["is_active"] else "Paused"
                when = t["time_of_day"] or t["schedule_type"]
                lines.append(f"• {t['title']} ({status_str}, {when})")
            if rems:
                lines.append("\nAnd your active reminders:")
                for r in rems:
                    lines.append(f"• {r['title']} ({r['due_date']})")
            return {"reply": "\n".join(lines), "tool_calls": tool_calls_executed}

        if any(w in low for w in ["email", "gmail", "inbox"]):
            summary = GmailTool.summarize_emails()
            return {"reply": summary, "tool_calls": ["summarize_emails"]}

        if any(w in low for w in ["agenda", "calendar", "meeting"]):
            events = CalendarTool.get_today_agenda()
            lines = ["[Demo Mode - Google OAuth not configured] Today's sample calendar events:"]
            for e in events:
                lines.append(f"• {e['title']} at {e['start_time']}")
            return {"reply": "\n".join(lines), "tool_calls": ["get_today_agenda"]}

        return {
            "reply": "I'm here, User! Ask me about your tasks, reminders, emails, or calendar.",
            "tool_calls": tool_calls_executed,
        }


gemini_agent = GeminiAgent()
