from typing import List, Dict, Any, Optional
from datetime import date, datetime, timedelta, timezone
import httpx
from icalendar import Calendar
import recurring_ical_events
from app.config import settings
from app.agent.tools.google_client import is_google_oauth_configured, get_calendar_service

_CALENDAR_EVENTS = [
    {
        "id": "evt_001",
        "title": "Team Standup & Daily Sync",
        "start_time": "10:00 AM",
        "end_time": "10:30 AM",
        "date": date.today().isoformat(),
        "attendees": ["team@innovate.io"],
    },
    {
        "id": "evt_002",
        "title": "Product Architecture & Sprint Review",
        "start_time": "02:30 PM",
        "end_time": "03:30 PM",
        "date": date.today().isoformat(),
        "attendees": ["sarah@innovate.io", "alex@innovate.io"],
    },
]


def is_ical_configured() -> bool:
    return bool((settings.CALENDAR_ICAL_URL or "").strip())


def get_calendar_mode() -> str:
    if is_ical_configured():
        return "ical"
    if is_google_oauth_configured():
        return "oauth"
    return "demo"


def _local_tz():
    return datetime.now().astimezone().tzinfo or timezone.utc


def _fetch_ics_bytes() -> bytes:
    url = (settings.CALENDAR_ICAL_URL or "").strip()
    if not url:
        raise ValueError("CALENDAR_ICAL_URL is not configured")
    with httpx.Client(timeout=15.0, follow_redirects=True) as client:
        resp = client.get(url)
        resp.raise_for_status()
        return resp.content


def _format_ical_dt(val: Any) -> tuple[str, str, datetime]:
    tz = _local_tz()
    if isinstance(val, datetime):
        dt = val if val.tzinfo else val.replace(tzinfo=tz)
        local_dt = dt.astimezone(tz)
        return local_dt.strftime("%I:%M %p").lstrip("0"), local_dt.date().isoformat(), local_dt
    if isinstance(val, date):
        dt_midnight = datetime.combine(val, datetime.min.time(), tzinfo=tz)
        return "All day", val.isoformat(), dt_midnight
    now_dt = datetime.now(tz)
    return str(val), now_dt.date().isoformat(), now_dt


def _parse_ics_window(raw_bytes: bytes, start_dt: datetime, end_dt: datetime) -> List[Dict[str, Any]]:
    cal = Calendar.from_ical(raw_bytes)
    events = recurring_ical_events.of(cal).between(start_dt, end_dt)
    parsed: List[tuple[datetime, Dict[str, Any]]] = []

    for idx, comp in enumerate(events):
        uid = str(comp.get("UID") or f"ics_evt_{idx}")
        title = str(comp.get("SUMMARY") or "(Untitled event)")

        dtstart_prop = comp.get("DTSTART")
        dtend_prop = comp.get("DTEND")
        start_val = dtstart_prop.dt if dtstart_prop else start_dt
        end_val = dtend_prop.dt if dtend_prop else start_val

        start_str, evt_date, sort_dt = _format_ical_dt(start_val)
        end_str, _, _ = _format_ical_dt(end_val)
        if isinstance(start_val, date) and not isinstance(start_val, datetime):
            end_str = "All day"

        raw_attendees = comp.get("ATTENDEE")
        attendees: List[str] = []
        if raw_attendees:
            items = raw_attendees if isinstance(raw_attendees, list) else [raw_attendees]
            for a in items:
                s = str(a)
                if s.lower().startswith("mailto:"):
                    s = s[7:]
                attendees.append(s)

        parsed.append(
            (
                sort_dt,
                {
                    "id": uid,
                    "title": title,
                    "start_time": start_str,
                    "end_time": end_str,
                    "date": evt_date,
                    "attendees": attendees,
                    "demo_sample": False,
                },
            )
        )

    parsed.sort(key=lambda pair: pair[0])
    return [item for _, item in parsed]


# ------------------------------------------------------------------
# Optional Google OAuth Helpers
# ------------------------------------------------------------------
def _format_live_event(item: Dict[str, Any]) -> Dict[str, Any]:
    start_obj = item.get("start", {})
    end_obj = item.get("end", {})
    start_raw = start_obj.get("dateTime") or start_obj.get("date") or ""
    end_raw = end_obj.get("dateTime") or end_obj.get("date") or ""

    start_display = start_raw
    evt_date = start_raw[:10] if len(start_raw) >= 10 else date.today().isoformat()
    if "T" in start_raw:
        try:
            dt = datetime.fromisoformat(start_raw.replace("Z", "+00:00"))
            start_display = dt.strftime("%I:%M %p").lstrip("0")
        except Exception:
            pass

    end_display = end_raw
    if "T" in end_raw:
        try:
            dt_e = datetime.fromisoformat(end_raw.replace("Z", "+00:00"))
            end_display = dt_e.strftime("%I:%M %p").lstrip("0")
        except Exception:
            pass

    attendees = [a.get("email", "") for a in (item.get("attendees") or []) if a.get("email")]
    return {
        "id": item.get("id", ""),
        "title": item.get("summary") or "(Untitled event)",
        "start_time": start_display,
        "end_time": end_display,
        "date": evt_date,
        "attendees": attendees,
        "demo_sample": False,
    }


def _parse_event_datetimes(
    start_time: str,
    end_time: Optional[str] = None,
    event_date: Optional[str] = None,
) -> tuple[str, str]:
    local_tz = _local_tz()
    target_date = date.fromisoformat(event_date) if event_date else date.today()

    parsed_start: Optional[datetime] = None
    for fmt in ("%I:%M %p", "%H:%M", "%I %p"):
        try:
            t = datetime.strptime(start_time.strip().upper(), fmt).time()
            parsed_start = datetime.combine(target_date, t, tzinfo=local_tz)
            break
        except ValueError:
            continue

    if parsed_start is None:
        parsed_start = datetime.combine(target_date, datetime.min.time().replace(hour=10), tzinfo=local_tz)

    parsed_end: Optional[datetime] = None
    if end_time:
        for fmt in ("%I:%M %p", "%H:%M", "%I %p"):
            try:
                t = datetime.strptime(end_time.strip().upper(), fmt).time()
                parsed_end = datetime.combine(target_date, t, tzinfo=local_tz)
                break
            except ValueError:
                continue
    if parsed_end is None:
        parsed_end = parsed_start + timedelta(hours=1)

    return parsed_start.isoformat(), parsed_end.isoformat()


class CalendarTool:
    @staticmethod
    def is_demo_mode() -> bool:
        return get_calendar_mode() == "demo"

    @staticmethod
    def get_today_agenda() -> List[Dict[str, Any]]:
        """Retrieves today's calendar events via iCal URL, optional Google OAuth, or labelled demo data."""
        mode = get_calendar_mode()
        local_tz = _local_tz()
        now_local = datetime.now(local_tz)
        start_day = now_local.replace(hour=0, minute=0, second=0, microsecond=0)
        end_day = now_local.replace(hour=23, minute=59, second=59, microsecond=0)

        if mode == "ical":
            raw_bytes = _fetch_ics_bytes()
            return _parse_ics_window(raw_bytes, start_day, end_day)

        if mode == "oauth":
            service = get_calendar_service()
            resp = service.events().list(
                calendarId="primary",
                timeMin=start_day.isoformat(),
                timeMax=end_day.isoformat(),
                singleEvents=True,
                orderBy="startTime",
            ).execute()
            return [_format_live_event(e) for e in (resp.get("items") or [])]

        today_str = date.today().isoformat()
        return [
            dict(evt, demo_sample=True)
            for evt in _CALENDAR_EVENTS
            if evt["date"] == today_str
        ]

    @staticmethod
    def list_events(days_ahead: int = 7) -> List[Dict[str, Any]]:
        """Lists upcoming calendar events via iCal URL, optional Google OAuth, or demo data."""
        mode = get_calendar_mode()
        local_tz = _local_tz()
        now_local = datetime.now(local_tz)
        end_dt = now_local + timedelta(days=days_ahead)

        if mode == "ical":
            raw_bytes = _fetch_ics_bytes()
            return _parse_ics_window(raw_bytes, now_local, end_dt)[:25]

        if mode == "oauth":
            service = get_calendar_service()
            resp = service.events().list(
                calendarId="primary",
                timeMin=now_local.isoformat(),
                timeMax=end_dt.isoformat(),
                singleEvents=True,
                orderBy="startTime",
                maxResults=25,
            ).execute()
            return [_format_live_event(e) for e in (resp.get("items") or [])]

        return [dict(evt, demo_sample=True) for evt in _CALENDAR_EVENTS]

    @staticmethod
    def create_event(
        title: str,
        start_time: str,
        end_time: Optional[str] = None,
        event_date: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Creates an event if OAuth is configured, explains unsupported in iCal mode, or uses demo data."""
        mode = get_calendar_mode()
        if mode == "ical":
            return {
                "status": "unsupported",
                "mode": "ICAL_READONLY",
                "message": "Creating calendar events is not supported when using a read-only iCal URL (CALENDAR_ICAL_URL). Add events directly in Google Calendar or configure optional Google OAuth credentials.",
            }

        if mode == "oauth":
            service = get_calendar_service()
            start_iso, end_iso = _parse_event_datetimes(start_time, end_time, event_date)
            created = service.events().insert(
                calendarId="primary",
                body={
                    "summary": title,
                    "start": {"dateTime": start_iso},
                    "end": {"dateTime": end_iso},
                },
            ).execute()
            return {
                "status": "created",
                "mode": "LIVE",
                "event": _format_live_event(created),
            }

        evt_date = event_date or date.today().isoformat()
        event_id = f"evt_{len(_CALENDAR_EVENTS) + 1}"
        new_event = {
            "id": event_id,
            "title": title,
            "start_time": start_time,
            "end_time": end_time or "1 hour after start",
            "date": evt_date,
            "attendees": [settings.GMAIL_ADDRESS or settings.GOOGLE_USER_EMAIL or "user@example.com"],
            "demo_sample": True,
        }
        _CALENDAR_EVENTS.append(new_event)
        return {
            "status": "created",
            "mode": "DEMO_SAMPLE_DATA",
            "event": new_event,
        }
