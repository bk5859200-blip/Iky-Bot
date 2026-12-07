"""
Run Google OAuth 2.0 Installed App flow from backend/credentials.json
and save GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET, GOOGLE_REFRESH_TOKEN,
and GOOGLE_USER_EMAIL into backend/.env.

Usage:
    cd "d:\\Document\\Iky bot\\backend"
    .\\venv\\Scripts\\python.exe scripts\\google_auth.py
"""
import json
import re
from pathlib import Path
from typing import Dict
from google_auth_oauthlib.flow import InstalledAppFlow
from googleapiclient.discovery import build

BACKEND_DIR = Path(__file__).resolve().parent.parent
CREDENTIALS_PATH = BACKEND_DIR / "credentials.json"
ENV_PATH = BACKEND_DIR / ".env"

SCOPES = [
    "https://www.googleapis.com/auth/gmail.readonly",
    "https://www.googleapis.com/auth/gmail.send",
    "https://www.googleapis.com/auth/gmail.compose",
    "https://www.googleapis.com/auth/calendar.events",
]


def save_google_env_vars(env_path: Path, updates: Dict[str, str]) -> None:
    """Updates or appends key=value pairs in a .env file without exposing values."""
    if env_path.exists():
        content = env_path.read_text(encoding="utf-8")
    else:
        content = ""

    lines = content.splitlines()
    remaining = dict(updates)
    new_lines = []

    for line in lines:
        matched_key = None
        for key in list(remaining.keys()):
            if re.match(rf"^\s*{re.escape(key)}\s*=", line):
                matched_key = key
                break
        if matched_key is not None:
            val = remaining.pop(matched_key).replace('"', '\\"')
            new_lines.append(f'{matched_key}="{val}"')
        else:
            new_lines.append(line)

    if remaining:
        if new_lines and new_lines[-1].strip() != "":
            new_lines.append("")
        for key, val in remaining.items():
            safe_val = val.replace('"', '\\"')
            new_lines.append(f'{key}="{safe_val}"')

    env_path.write_text("\n".join(new_lines) + "\n", encoding="utf-8")


def run_oauth_flow(
    credentials_path: Path = CREDENTIALS_PATH,
    env_path: Path = ENV_PATH,
) -> Dict[str, str]:
    if not credentials_path.exists():
        raise FileNotFoundError(
            f"Missing Google OAuth client file at: {credentials_path}\n"
            "Download your Desktop App OAuth JSON from Google Cloud Console and save it as backend/credentials.json."
        )

    raw_creds = json.loads(credentials_path.read_text(encoding="utf-8"))
    client_section = raw_creds.get("installed") or raw_creds.get("web") or {}
    client_id = client_section.get("client_id", "")
    client_secret = client_section.get("client_secret", "")

    flow = InstalledAppFlow.from_client_secrets_file(str(credentials_path), scopes=SCOPES)
    creds = flow.run_local_server(port=0, prompt="consent", access_type="offline")

    if not creds.refresh_token:
        raise RuntimeError(
            "Google did not return a refresh_token. Revoke previous app access in Google Account settings and re-run."
        )

    # Fetch signed-in user's email address
    gmail_service = build("gmail", "v1", credentials=creds, cache_discovery=False)
    profile = gmail_service.users().getProfile(userId="me").execute()
    user_email = profile.get("emailAddress", "")

    updates = {
        "GOOGLE_CLIENT_ID": creds.client_id or client_id,
        "GOOGLE_CLIENT_SECRET": creds.client_secret or client_secret,
        "GOOGLE_REFRESH_TOKEN": creds.refresh_token,
        "GOOGLE_USER_EMAIL": user_email,
    }
    save_google_env_vars(env_path, updates)
    print(f"[GoogleAuth] OAuth succeeded for {user_email}. Credentials saved to {env_path.name}.")
    return {"user_email": user_email, "env_file": str(env_path)}


if __name__ == "__main__":
    run_oauth_flow()
