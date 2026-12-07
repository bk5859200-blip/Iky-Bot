import base64
import pytest
from unittest.mock import AsyncMock, MagicMock, patch
from httpx import AsyncClient, ASGITransport
from app.main import app
from app.config import settings
from app.database import init_db
from app.agent.tools.gmail_tool import GmailTool
from app.agent.tools.calendar_tool import CalendarTool
from app.agent.tools.telegram_tool import TelegramTool
from app.services.push_service import PushService
from app.services.email_poller import EmailPoller
from app.scheduler.tasks import execute_task_job
from scripts.google_auth import save_google_env_vars


@pytest.fixture(autouse=True)
async def ensure_db():
    await init_db()


def test_save_google_env_vars(tmp_path):
    env_file = tmp_path / ".env"
    env_file.write_text('GEMINI_API_KEY="keep-me"\nGOOGLE_CLIENT_ID=""\n', encoding="utf-8")

    save_google_env_vars(
        env_file,
        {
            "GOOGLE_CLIENT_ID": "cid-123",
            "GOOGLE_CLIENT_SECRET": "csec-456",
            "GOOGLE_REFRESH_TOKEN": "rtok-789",
            "GOOGLE_USER_EMAIL": "user@example.com",
        },
    )

    text = env_file.read_text(encoding="utf-8")
    assert 'GEMINI_API_KEY="keep-me"' in text
    assert 'GOOGLE_CLIENT_ID="cid-123"' in text
    assert 'GOOGLE_CLIENT_SECRET="csec-456"' in text
    assert 'GOOGLE_REFRESH_TOKEN="rtok-789"' in text
    assert 'GOOGLE_USER_EMAIL="user@example.com"' in text


def test_gmail_tool_live_mode_mocked(monkeypatch):
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_ID", "cid")
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_SECRET", "csec")
    monkeypatch.setattr(settings, "GOOGLE_REFRESH_TOKEN", "rtok")
    monkeypatch.setattr(settings, "GOOGLE_USER_EMAIL", "user@example.com")

    encoded_body = base64.urlsafe_b64encode(b"Live email body text").decode("utf-8")
    mock_service = MagicMock()
    mock_service.users().messages().list().execute.return_value = {
        "messages": [{"id": "live_msg_101"}]
    }
    mock_service.users().messages().get().execute.return_value = {
        "id": "live_msg_101",
        "snippet": "Hello from live Gmail",
        "labelIds": ["UNREAD", "INBOX"],
        "payload": {
            "headers": [
                {"name": "From", "value": "alice@company.com"},
                {"name": "Subject", "value": "Quarterly Sync"},
                {"name": "Date", "value": "Thu, 3 Dec 2026 10:00:00 +0530"},
            ],
            "body": {"data": encoded_body},
        },
    }
    mock_service.users().drafts().create().execute.return_value = {"id": "draft_live_1"}
    mock_service.users().messages().send().execute.return_value = {"id": "sent_live_1"}

    with patch("app.agent.tools.gmail_tool.get_gmail_service", return_value=mock_service):
        assert GmailTool.is_demo_mode() is False
        unread = GmailTool.read_unread_emails(max_results=5)
        assert len(unread) == 1
        assert unread[0]["id"] == "live_msg_101"
        assert unread[0]["demo_sample"] is False
        assert unread[0]["body"] == "Live email body text"

        search_res = GmailTool.search_emails("Quarterly")
        assert len(search_res) == 1

        summary = GmailTool.summarize_emails()
        assert "alice@company.com" in summary
        assert "DEMO SAMPLE DATA" not in summary

        draft_res = GmailTool.draft_email("bob@company.com", "Hi", "Body")
        assert draft_res["mode"] == "LIVE"
        assert draft_res["draft"]["draft_id"] == "draft_live_1"

        send_res = GmailTool.send_email_direct("bob@company.com", "Hi", "Body")
        assert send_res["mode"] == "LIVE"
        assert send_res["status"] == "sent"


def test_calendar_tool_live_mode_mocked(monkeypatch):
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_ID", "cid")
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_SECRET", "csec")
    monkeypatch.setattr(settings, "GOOGLE_REFRESH_TOKEN", "rtok")

    mock_cal = MagicMock()
    mock_cal.events().list().execute.return_value = {
        "items": [
            {
                "id": "cal_live_1",
                "summary": "Live Architecture Review",
                "start": {"dateTime": "2026-12-03T15:00:00+05:30"},
                "end": {"dateTime": "2026-12-03T16:00:00+05:30"},
                "attendees": [{"email": "lead@company.com"}],
            }
        ]
    }
    mock_cal.events().insert().execute.return_value = {
        "id": "cal_live_2",
        "summary": "Demo Launch",
        "start": {"dateTime": "2026-12-03T17:00:00+05:30"},
        "end": {"dateTime": "2026-12-03T18:00:00+05:30"},
    }

    with patch("app.agent.tools.calendar_tool.get_calendar_service", return_value=mock_cal):
        assert CalendarTool.is_demo_mode() is False
        agenda = CalendarTool.get_today_agenda()
        assert len(agenda) == 1
        assert agenda[0]["title"] == "Live Architecture Review"
        assert agenda[0]["demo_sample"] is False

        created = CalendarTool.create_event("Demo Launch", "05:00 PM")
        assert created["mode"] == "LIVE"
        assert created["event"]["id"] == "cal_live_2"


@pytest.mark.asyncio
async def test_email_poller_live_deduplication(tmp_path, monkeypatch):
    db_file = tmp_path / "poller_test.db"
    monkeypatch.setattr(settings, "DATABASE_URL", f"sqlite+aiosqlite:///{db_file.as_posix()}")

    poller = EmailPoller()
    poller.register_event_task("evt_task", {"title": "Live Inbox Watch", "is_active": True})

    fake_unread = [
        {"id": "gmail_abc_1", "sender": "ceo@company.com", "subject": "Urgent Update"}
    ]
    with patch("app.services.email_poller.GmailTool.read_unread_emails", return_value=fake_unread):
        first = await poller.poll_once()
        assert len(first) == 1
        assert "ceo@company.com" in first[0]["result"]

        # Second poll with same unread message ID must NOT dispatch again
        second = await poller.poll_once()
        assert len(second) == 0


@pytest.mark.asyncio
async def test_telegram_live_and_error_never_exposes_token(monkeypatch):
    secret_token = "123456:SECRET_TELEGRAM_TOKEN"
    monkeypatch.setattr(settings, "TELEGRAM_BOT_TOKEN", secret_token)
    monkeypatch.setattr(settings, "TELEGRAM_CHAT_ID", "99887766")

    ok_resp = MagicMock(status_code=200)
    ok_resp.json.return_value = {"ok": True, "result": {"message_id": 42}}

    with patch("app.agent.tools.telegram_tool.httpx.AsyncClient") as mock_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(return_value=ok_resp)
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_cls.return_value = mock_client

        res = await TelegramTool.send_message_direct("Hello Telegram!")
        assert res["status"] == "sent"
        assert res["mode"] == "LIVE"
        assert secret_token not in str(res)

    err_resp = MagicMock(status_code=401)
    err_resp.json.return_value = {"ok": False, "description": "Unauthorized"}

    with patch("app.agent.tools.telegram_tool.httpx.AsyncClient") as mock_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(return_value=err_resp)
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_cls.return_value = mock_client

        res_err = await TelegramTool.send_message_direct("Hello Telegram!")
        assert res_err["status"] == "error"
        assert "401" in res_err["error"]
        assert secret_token not in str(res_err)


@pytest.mark.asyncio
async def test_task_reminder_optional_telegram_dispatch(monkeypatch):
    with patch("app.agent.tools.telegram_tool.TelegramTool.send_message_direct", new=AsyncMock(return_value={"status": "sent"})) as mock_tg:
        await execute_task_job("t_no_tg", {"title": "Silent Task", "notify_telegram": False})
        assert mock_tg.call_count == 0

        res = await execute_task_job("t_with_tg", {"title": "Telegram Task", "notify_telegram": True})
        assert mock_tg.call_count == 1
        assert res["telegram_result"]["status"] == "sent"


@pytest.mark.asyncio
async def test_firebase_push_registration_and_mocked_fcm_send(tmp_path, monkeypatch):
    fb_json = tmp_path / "firebase_sa.json"
    fb_json.write_text('{"type": "service_account"}', encoding="utf-8")
    monkeypatch.setattr(settings, "FIREBASE_CREDENTIALS_PATH", str(fb_json))

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        reg_resp = await ac.post(
            "/api/notifications/register-token",
            json={"token": "fcm_device_token_abc123", "platform": "android"},
        )
        assert reg_resp.status_code == 200
        assert reg_resp.json()["status"] == "registered"

    with patch("app.services.push_service._ensure_firebase_app", return_value=None), patch(
        "app.services.push_service.fb_messaging"
    ) as mock_fb_msg:
        mock_fb_msg.Message.side_effect = lambda **kw: kw
        mock_fb_msg.Notification.side_effect = lambda **kw: kw
        mock_fb_msg.send.return_value = "projects/demo/messages/1"

        notif = await PushService.send_push_notification("Test Alert", "Hello FCM!")
        assert notif["mode"] == "FCM_LIVE"
        assert notif["fcm_sent_count"] >= 1
        assert mock_fb_msg.send.called


@pytest.mark.asyncio
async def test_settings_integration_test_endpoints(monkeypatch):
    monkeypatch.setattr(settings, "GMAIL_ADDRESS", "")
    monkeypatch.setattr(settings, "GMAIL_APP_PASSWORD", "")
    monkeypatch.setattr(settings, "CALENDAR_ICAL_URL", "")
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_ID", "")
    monkeypatch.setattr(settings, "TELEGRAM_BOT_TOKEN", "")
    monkeypatch.setattr(settings, "FIREBASE_CREDENTIALS_PATH", "")

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        gm = await ac.post("/api/settings/test/gmail")
        assert gm.status_code == 200
        assert gm.json()["connected"] is False

        cal = await ac.post("/api/settings/test/calendar")
        assert cal.status_code == 200
        assert cal.json()["connected"] is False

        g = await ac.post("/api/settings/test/google")
        assert g.status_code == 200
        assert g.json()["connected"] is False

        t = await ac.post("/api/settings/test/telegram")
        assert t.status_code == 200
        assert t.json()["connected"] is False

        p = await ac.post("/api/settings/test/push")
        assert p.status_code == 200
        assert p.json()["connected"] is False


@pytest.mark.asyncio
async def test_gmail_imap_smtp_mocked_and_never_exposes_password(tmp_path, monkeypatch):
    secret_pw = "abcd efgh ijkl mnop"
    monkeypatch.setattr(settings, "GMAIL_ADDRESS", "user@example.com")
    monkeypatch.setattr(settings, "GMAIL_APP_PASSWORD", secret_pw)
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_ID", "")
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_SECRET", "")
    monkeypatch.setattr(settings, "GOOGLE_REFRESH_TOKEN", "")

    raw_rfc822 = (
        b"From: mentor@university.edu\r\n"
        b"To: user@example.com\r\n"
        b"Subject: DBMS Exam Schedule\r\n"
        b"Date: Thu, 3 Dec 2026 09:00:00 +0530\r\n"
        b"Message-ID: <imap-unique-101@university.edu>\r\n"
        b"Content-Type: text/plain; charset=utf-8\r\n"
        b"\r\n"
        b"Remember to revise DBMS normalization before Friday.\r\n"
    )

    mock_imap = MagicMock()
    mock_imap.uid.side_effect = [
        ("OK", [b"42"]),
        ("OK", [(b"42 (BODY[] {200})", raw_rfc822)]),
        ("OK", [b"42"]),
        ("OK", [(b"42 (BODY[] {200})", raw_rfc822)]),
    ]
    mock_imap.append.return_value = ("OK", [b"APPENDUID 1 99"])

    mock_smtp = MagicMock()

    with (
        patch("app.agent.tools.gmail_tool.imaplib.IMAP4_SSL", return_value=mock_imap),
        patch("app.agent.tools.gmail_tool.smtplib.SMTP", return_value=mock_smtp),
    ):
        assert GmailTool.is_demo_mode() is False
        unread = GmailTool.read_unread_emails(max_results=5)
        assert len(unread) == 1
        assert unread[0]["id"] == "<imap-unique-101@university.edu>"
        assert unread[0]["subject"] == "DBMS Exam Schedule"
        assert "DBMS normalization" in unread[0]["body"]
        assert unread[0]["demo_sample"] is False

        search_res = GmailTool.search_emails("DBMS", max_results=5)
        assert len(search_res) == 1

        draft_res = GmailTool.draft_email("prof@university.edu", "Question", "Quick question on ER diagrams.")
        assert draft_res["status"] == "draft_created"
        assert draft_res["transport"] == "imap"
        assert mock_imap.append.called

        send_res = GmailTool.send_email_direct("prof@university.edu", "Hello", "Sending via STARTTLS.")
        assert send_res["status"] == "sent"
        assert send_res["transport"] == "smtp"
        assert mock_smtp.starttls.called
        assert mock_smtp.send_message.called
        assert secret_pw not in str(send_res)

    # Confirm Settings /test/gmail never leaks password on IMAP failure
    with patch("app.agent.tools.gmail_tool.imaplib.IMAP4_SSL", side_effect=RuntimeError(f"Auth failed for {secret_pw}")):
        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r = await ac.post("/api/settings/test/gmail")
            assert r.status_code == 200
            assert r.json()["connected"] is False
            assert secret_pw not in r.text

    # Confirm EmailPoller deduplicates IMAP messages across polls
    db_file = tmp_path / "imap_poller.db"
    monkeypatch.setattr(settings, "DATABASE_URL", f"sqlite+aiosqlite:///{db_file.as_posix()}")
    poller = EmailPoller()
    poller.register_event_task("evt_imap", {"title": "IMAP Alert", "is_active": True})
    mock_imap2 = MagicMock()
    mock_imap2.uid.side_effect = [
        ("OK", [b"42"]),
        ("OK", [(b"42 (BODY[] {200})", raw_rfc822)]),
        ("OK", [b"42"]),
        ("OK", [(b"42 (BODY[] {200})", raw_rfc822)]),
    ]
    with patch("app.agent.tools.gmail_tool.imaplib.IMAP4_SSL", return_value=mock_imap2):
        first = await poller.poll_once()
        assert len(first) == 1
        second = await poller.poll_once()
        assert len(second) == 0


@pytest.mark.asyncio
async def test_calendar_ical_mocked_recurring_and_readonly_never_exposes_url(monkeypatch):
    from datetime import datetime, timedelta
    secret_url = "https://calendar.google.com/calendar/ical/private-secret-token-xyz/basic.ics"
    monkeypatch.setattr(settings, "CALENDAR_ICAL_URL", secret_url)
    monkeypatch.setattr(settings, "GOOGLE_CLIENT_ID", "")

    now_local = datetime.now().astimezone()
    start_dt = (now_local - timedelta(days=1)).replace(hour=10, minute=0, second=0, microsecond=0)
    end_dt = start_dt + timedelta(minutes=45)
    dtstart_str = start_dt.astimezone().strftime("%Y%m%dT%H%M%S")
    dtend_str = end_dt.astimezone().strftime("%Y%m%dT%H%M%S")

    sample_ics = (
        "BEGIN:VCALENDAR\r\n"
        "VERSION:2.0\r\n"
        "PRODID:-//IkyBotTest//EN\r\n"
        "BEGIN:VEVENT\r\n"
        "UID:daily-standup-001@iky\r\n"
        f"DTSTART:{dtstart_str}\r\n"
        f"DTEND:{dtend_str}\r\n"
        "RRULE:FREQ=DAILY;COUNT=10\r\n"
        "SUMMARY:Daily Systems Standup\r\n"
        "ATTENDEE:mailto:team@innovate.io\r\n"
        "END:VEVENT\r\n"
        "END:VCALENDAR\r\n"
    ).encode("utf-8")

    with patch("app.agent.tools.calendar_tool._fetch_ics_bytes", return_value=sample_ics):
        assert CalendarTool.is_demo_mode() is False
        today_agenda = CalendarTool.get_today_agenda()
        assert len(today_agenda) >= 1
        assert today_agenda[0]["title"] == "Daily Systems Standup"
        assert today_agenda[0]["demo_sample"] is False

        upcoming = CalendarTool.list_events(days_ahead=5)
        assert len(upcoming) >= 4

        created = CalendarTool.create_event("Blocked Write", "05:00 PM")
        assert created["status"] == "unsupported"
        assert created["mode"] == "ICAL_READONLY"
        assert "not supported" in created["message"].lower()

        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r_ok = await ac.post("/api/settings/test/calendar")
            assert r_ok.status_code == 200
            assert r_ok.json()["connected"] is True
            assert secret_url not in r_ok.text

    # Confirm Settings /test/calendar never leaks secret iCal URL on fetch error
    with patch("app.agent.tools.calendar_tool._fetch_ics_bytes", side_effect=RuntimeError(f"Failed fetching {secret_url}")):
        transport = ASGITransport(app=app)
        async with AsyncClient(transport=transport, base_url="http://test") as ac:
            r_err = await ac.post("/api/settings/test/calendar")
            assert r_err.status_code == 200
            assert r_err.json()["connected"] is False
            assert secret_url not in r_err.text
