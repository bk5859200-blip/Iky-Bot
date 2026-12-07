import base64
import email
from email.header import decode_header
from email.message import EmailMessage
from email.mime.text import MIMEText
import html
import imaplib
import re
import smtplib
import time
from datetime import datetime, timezone
from typing import List, Dict, Any, Optional
from app.config import settings
from app.agent.tools.google_client import is_google_oauth_configured, get_gmail_service

IMAP_HOST = "imap.gmail.com"
IMAP_PORT = 993
SMTP_HOST = "smtp.gmail.com"
SMTP_PORT = 587

_MOCK_EMAILS = [
    {
        "id": "msg_001",
        "sender": "sarah.lead@innovate.io",
        "subject": "Q4 Project Roadmap & Deliverables Review",
        "snippet": "Hi User, could you please review the updated timeline for our mobile app milestone before the sync tomorrow?",
        "date": "Today, 09:15 AM",
        "is_read": False,
        "body": "Hi User,\n\nWe have updated the deliverables roadmap for Q4. Please check the milestones and let us know if the proposed schedule works for your team.\n\nBest,\nSarah",
    },
    {
        "id": "msg_002",
        "sender": "notifications@github.com",
        "subject": "Pull Request #42: Feature / Agent Scheduler ready for review",
        "snippet": "Review requested on pull request #42 by dev-alex.",
        "date": "Today, 08:30 AM",
        "is_read": False,
        "body": "Dev-alex has requested your review on Pull Request #42: Feature / Agent Scheduler ready for review.",
    },
    {
        "id": "msg_003",
        "sender": "billing@cloudprovider.com",
        "subject": "Monthly Cloud Invoice - November 2026",
        "snippet": "Your monthly statement is ready for viewing. Total charged: $24.50.",
        "date": "Yesterday, 07:00 PM",
        "is_read": False,
        "body": "Your November invoice is ready. Total: $24.50. Automatic payment processed successfully.",
    },
]

_DRAFTS: List[Dict[str, Any]] = []


def is_gmail_imap_configured() -> bool:
    return bool(
        (settings.GMAIL_ADDRESS or "").strip()
        and (settings.GMAIL_APP_PASSWORD or "").strip()
    )


def get_gmail_mode() -> str:
    if is_gmail_imap_configured():
        return "imap"
    if is_google_oauth_configured():
        return "oauth"
    return "demo"


def _decode_mime_header_value(raw_val: Optional[str]) -> str:
    if not raw_val:
        return ""
    parts = []
    for chunk, encoding in decode_header(raw_val):
        if isinstance(chunk, bytes):
            enc = encoding or "utf-8"
            try:
                parts.append(chunk.decode(enc, errors="replace"))
            except LookupError:
                parts.append(chunk.decode("utf-8", errors="replace"))
        else:
            parts.append(str(chunk))
    return "".join(parts).strip()


def _extract_imap_body(msg: email.message.Message) -> str:
    if msg.is_multipart():
        html_fallback = ""
        for part in msg.walk():
            content_type = part.get_content_type()
            disp = str(part.get("Content-Disposition") or "")
            if "attachment" in disp.lower():
                continue
            payload = part.get_payload(decode=True)
            if payload is None:
                continue
            charset = part.get_content_charset() or "utf-8"
            try:
                decoded = payload.decode(charset, errors="replace")
            except LookupError:
                decoded = payload.decode("utf-8", errors="replace")
            if content_type == "text/plain":
                return decoded.strip()
            if content_type == "text/html" and not html_fallback:
                html_fallback = re.sub(r"<[^>]+>", " ", html.unescape(decoded))
                html_fallback = " ".join(html_fallback.split())
        return html_fallback
    payload = msg.get_payload(decode=True)
    if isinstance(payload, bytes):
        charset = msg.get_content_charset() or "utf-8"
        try:
            text = payload.decode(charset, errors="replace")
        except LookupError:
            text = payload.decode("utf-8", errors="replace")
        if msg.get_content_type() == "text/html":
            text = re.sub(r"<[^>]+>", " ", html.unescape(text))
            text = " ".join(text.split())
        return text.strip()
    return str(msg.get_payload() or "").strip()


def _parse_raw_rfc822(raw_bytes: bytes, uid_str: str, is_read: bool = False) -> Dict[str, Any]:
    msg = email.message_from_bytes(raw_bytes)
    sender = _decode_mime_header_value(msg.get("From")) or "Unknown sender"
    subject = _decode_mime_header_value(msg.get("Subject")) or "(No subject)"
    date_hdr = _decode_mime_header_value(msg.get("Date")) or ""
    msg_id_hdr = (msg.get("Message-ID") or "").strip()
    body = _extract_imap_body(msg)
    snippet = " ".join(body.split())[:180]
    stable_id = msg_id_hdr or f"imap_uid_{uid_str}"
    return {
        "id": stable_id,
        "uid": uid_str,
        "sender": sender,
        "subject": subject,
        "snippet": snippet,
        "date": date_hdr,
        "is_read": is_read,
        "body": body or snippet,
        "demo_sample": False,
    }


def _imap_connect() -> imaplib.IMAP4_SSL:
    addr = (settings.GMAIL_ADDRESS or "").strip()
    pwd = (settings.GMAIL_APP_PASSWORD or "").strip()
    client = imaplib.IMAP4_SSL(IMAP_HOST, IMAP_PORT)
    client.login(addr, pwd)
    return client


def _fetch_imap_messages(criteria: str, search_arg: Optional[str], max_results: int, default_is_read: bool = False) -> List[Dict[str, Any]]:
    client = None
    try:
        client = _imap_connect()
        client.select("INBOX", readonly=True)
        if search_arg:
            status, data = client.uid("search", None, criteria, f'"{search_arg}"')
        else:
            status, data = client.uid("search", None, criteria)
        if status != "OK" or not data or not data[0]:
            return []

        uid_bytes_list = data[0].split()
        # Most recent first
        selected_uids = list(reversed(uid_bytes_list))[:max_results]
        results: List[Dict[str, Any]] = []
        for uid_b in selected_uids:
            uid_str = uid_b.decode("utf-8", errors="ignore")
            f_status, msg_data = client.uid("fetch", uid_str, "(BODY.PEEK[])")
            if f_status != "OK" or not msg_data:
                continue
            raw_bytes = None
            for item in msg_data:
                if isinstance(item, tuple) and len(item) >= 2 and isinstance(item[1], bytes):
                    raw_bytes = item[1]
                    break
            if raw_bytes:
                results.append(_parse_raw_rfc822(raw_bytes, uid_str, is_read=default_is_read))
        return results
    finally:
        if client is not None:
            try:
                client.logout()
            except Exception:
                pass


def _append_imap_draft(to: str, subject: str, body: str) -> Dict[str, Any]:
    addr = (settings.GMAIL_ADDRESS or "").strip()
    msg = EmailMessage()
    msg["From"] = addr
    msg["To"] = to
    msg["Subject"] = subject
    msg.set_content(body or "")

    client = None
    try:
        client = _imap_connect()
        ts = imaplib.Time2Internaldate(time.time())
        status, resp = client.append("[Gmail]/Drafts", "\\Draft", ts, msg.as_bytes())
        if status != "OK":
            # Fallback to standard "Drafts" folder name if localized/non-standard
            status, resp = client.append("Drafts", "\\Draft", ts, msg.as_bytes())
        if status != "OK":
            raise RuntimeError("IMAP server rejected draft append")
        return {
            "status": "draft_created",
            "mode": "LIVE",
            "transport": "imap",
            "draft": {
                "draft_id": f"imap_draft_{int(time.time())}",
                "to": to,
                "subject": subject,
                "body": body,
                "created_at": datetime.now(timezone.utc).isoformat(),
                "demo_sample": False,
            },
        }
    finally:
        if client is not None:
            try:
                client.logout()
            except Exception:
                pass


def _send_smtp_message(to: str, subject: str, body: str) -> Dict[str, Any]:
    addr = (settings.GMAIL_ADDRESS or "").strip()
    pwd = (settings.GMAIL_APP_PASSWORD or "").strip()
    now = datetime.now(timezone.utc)

    msg = EmailMessage()
    msg["From"] = addr
    msg["To"] = to
    msg["Subject"] = subject
    msg.set_content(body or "")

    smtp_client = None
    try:
        smtp_client = smtplib.SMTP(SMTP_HOST, SMTP_PORT, timeout=15)
        smtp_client.ehlo()
        smtp_client.starttls()
        smtp_client.ehlo()
        smtp_client.login(addr, pwd)
        smtp_client.send_message(msg)
        return {
            "status": "sent",
            "mode": "LIVE",
            "transport": "smtp",
            "message": f"Email successfully sent to {to}",
            "details": {
                "id": f"smtp_{int(now.timestamp())}",
                "sender": addr,
                "to": to,
                "subject": subject,
                "date": now.strftime("%Y-%m-%d %H:%M:%S"),
            },
        }
    finally:
        if smtp_client is not None:
            try:
                smtp_client.quit()
            except Exception:
                pass


# ------------------------------------------------------------------
# Optional Google OAuth Helpers
# ------------------------------------------------------------------
def _extract_header(headers: List[Dict[str, str]], name: str) -> str:
    target = name.lower()
    for h in headers:
        if h.get("name", "").lower() == target:
            return h.get("value", "")
    return ""


def _extract_body(payload: Dict[str, Any]) -> str:
    if not payload:
        return ""
    body_data = payload.get("body", {}).get("data")
    if body_data:
        try:
            return base64.urlsafe_b64decode(body_data.encode("utf-8")).decode("utf-8", errors="replace")
        except Exception:
            pass
    for part in payload.get("parts", []) or []:
        if part.get("mimeType") == "text/plain" and part.get("body", {}).get("data"):
            try:
                return base64.urlsafe_b64decode(part["body"]["data"].encode("utf-8")).decode("utf-8", errors="replace")
            except Exception:
                pass
        nested = _extract_body(part)
        if nested:
            return nested
    return ""


def _format_live_message(msg: Dict[str, Any]) -> Dict[str, Any]:
    payload = msg.get("payload", {})
    headers = payload.get("headers", [])
    labels = msg.get("labelIds", []) or []
    return {
        "id": msg.get("id", ""),
        "sender": _extract_header(headers, "From") or "Unknown sender",
        "subject": _extract_header(headers, "Subject") or "(No subject)",
        "snippet": msg.get("snippet", ""),
        "date": _extract_header(headers, "Date") or "",
        "is_read": "UNREAD" not in labels,
        "body": _extract_body(payload) or msg.get("snippet", ""),
        "demo_sample": False,
    }


def _fetch_gmail_oauth_messages(query: str, max_results: int) -> List[Dict[str, Any]]:
    service = get_gmail_service()
    if service is None:
        return []
    resp = service.users().messages().list(
        userId="me", q=query, maxResults=max_results
    ).execute()
    msg_refs = resp.get("messages", []) or []
    results = []
    for ref in msg_refs:
        full_msg = service.users().messages().get(
            userId="me", id=ref["id"], format="full"
        ).execute()
        results.append(_format_live_message(full_msg))
    return results


def _build_raw_mime(to: str, subject: str, body: str) -> str:
    mime = MIMEText(body or "", "plain", "utf-8")
    mime["to"] = to
    mime["subject"] = subject
    if settings.GOOGLE_USER_EMAIL:
        mime["from"] = settings.GOOGLE_USER_EMAIL
    return base64.urlsafe_b64encode(mime.as_bytes()).decode("utf-8")


class GmailTool:
    @staticmethod
    def is_demo_mode() -> bool:
        return get_gmail_mode() == "demo"

    @staticmethod
    def read_unread_emails(max_results: int = 5) -> List[Dict[str, Any]]:
        """Reads unread emails via IMAP (preferred), optional OAuth, or returns demo sample data."""
        mode = get_gmail_mode()
        if mode == "imap":
            return _fetch_imap_messages("UNSEEN", None, max_results=max_results, default_is_read=False)
        if mode == "oauth":
            return _fetch_gmail_oauth_messages("is:unread", max_results=max_results)

        unread = [dict(email_item, demo_sample=True) for email_item in _MOCK_EMAILS if not email_item["is_read"]]
        return unread[:max_results]

    @staticmethod
    def search_emails(query: str, max_results: int = 5) -> List[Dict[str, Any]]:
        """Searches emails via IMAP, optional OAuth, or demo sample data."""
        mode = get_gmail_mode()
        if mode == "imap":
            clean_q = (query or "").replace('"', "").strip()
            if not clean_q:
                return _fetch_imap_messages("ALL", None, max_results=max_results, default_is_read=True)
            return _fetch_imap_messages("TEXT", clean_q, max_results=max_results, default_is_read=True)
        if mode == "oauth":
            return _fetch_gmail_oauth_messages(query, max_results=max_results)

        q = (query or "").lower()
        results = []
        for email_item in _MOCK_EMAILS:
            if (
                q in email_item["subject"].lower()
                or q in email_item["sender"].lower()
                or q in email_item["body"].lower()
            ):
                results.append(dict(email_item, demo_sample=True))
        return results[:max_results]

    @staticmethod
    def summarize_emails(email_ids: Optional[List[str]] = None) -> str:
        """Summarizes unread or specified emails into concise bullet points."""
        mode = get_gmail_mode()
        if mode in ("imap", "oauth"):
            targets: List[Dict[str, Any]]
            if email_ids and mode == "oauth":
                service = get_gmail_service()
                targets = []
                if service is not None:
                    for eid in email_ids:
                        m = service.users().messages().get(userId="me", id=eid, format="full").execute()
                        targets.append(_format_live_message(m))
            else:
                targets = GmailTool.read_unread_emails(max_results=5)
                if email_ids:
                    targets = [e for e in targets if e.get("id") in email_ids]

            if not targets:
                return "You have no unread emails right now."
            lines = [f"Found {len(targets)} unread email(s):"]
            for idx, email_item in enumerate(targets, 1):
                lines.append(
                    f"{idx}. From {email_item['sender']} - '{email_item['subject']}': {email_item['snippet']}"
                )
            return "\n".join(lines)

        if email_ids:
            targets = [e for e in _MOCK_EMAILS if e["id"] in email_ids]
        else:
            targets = [e for e in _MOCK_EMAILS if not e["is_read"]]

        if not targets:
            return "You have no unread emails right now."

        summary_lines = [
            f"[DEMO SAMPLE DATA - Gmail not configured] Found {len(targets)} email(s):"
        ]
        for idx, email_item in enumerate(targets, 1):
            summary_lines.append(
                f"{idx}. From {email_item['sender']} - '{email_item['subject']}': {email_item['snippet']}"
            )
        return "\n".join(summary_lines)

    @staticmethod
    def draft_email(to: str, subject: str, body: str) -> Dict[str, Any]:
        """Creates a draft in Gmail via IMAP (or optional OAuth), or saves a demo draft."""
        mode = get_gmail_mode()
        if mode == "imap":
            return _append_imap_draft(to, subject, body)
        if mode == "oauth":
            service = get_gmail_service()
            raw = _build_raw_mime(to, subject, body)
            created = service.users().drafts().create(
                userId="me", body={"message": {"raw": raw}}
            ).execute()
            return {
                "status": "draft_created",
                "mode": "LIVE",
                "transport": "oauth",
                "draft": {
                    "draft_id": created.get("id", ""),
                    "to": to,
                    "subject": subject,
                    "body": body,
                    "created_at": datetime.now(timezone.utc).isoformat(),
                    "demo_sample": False,
                },
            }

        draft_id = f"draft_{len(_DRAFTS) + 1}"
        draft = {
            "draft_id": draft_id,
            "to": to,
            "subject": subject,
            "body": body,
            "created_at": datetime.now(timezone.utc).isoformat(),
            "demo_sample": True,
        }
        _DRAFTS.append(draft)
        return {
            "status": "draft_created",
            "mode": "DEMO_SAMPLE_DATA",
            "draft": draft,
        }

    @staticmethod
    def send_email_direct(to: str, subject: str, body: str) -> Dict[str, Any]:
        """Sends an email directly (called ONLY after SafetyInterceptor confirmation)."""
        mode = get_gmail_mode()
        if mode == "imap":
            return _send_smtp_message(to, subject, body)
        now = datetime.now(timezone.utc)
        if mode == "oauth":
            service = get_gmail_service()
            raw = _build_raw_mime(to, subject, body)
            sent = service.users().messages().send(
                userId="me", body={"raw": raw}
            ).execute()
            return {
                "status": "sent",
                "mode": "LIVE",
                "transport": "oauth",
                "message": f"Email successfully sent to {to}",
                "details": {
                    "id": sent.get("id", ""),
                    "sender": settings.GOOGLE_USER_EMAIL,
                    "to": to,
                    "subject": subject,
                    "date": now.strftime("%Y-%m-%d %H:%M:%S"),
                },
            }

        sent_email = {
            "id": f"sent_{now.timestamp()}",
            "sender": settings.GMAIL_ADDRESS or settings.GOOGLE_USER_EMAIL or "user@example.com",
            "to": to,
            "subject": subject,
            "body": body,
            "date": now.strftime("%Y-%m-%d %H:%M:%S"),
        }
        return {
            "status": "simulated_sent",
            "mode": "DEMO_SAMPLE_DATA",
            "message": f"[DEMO MODE] Simulated sending email to {to}. Configure GMAIL_ADDRESS & GMAIL_APP_PASSWORD (or Google OAuth) to send real emails.",
            "details": sent_email,
        }
