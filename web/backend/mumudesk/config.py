"""Environment-driven configuration for the MuMuDesk console backend."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Tuple

BACKEND_DIR = Path(__file__).resolve().parent.parent
WEB_DIR = BACKEND_DIR.parent
DEFAULT_DB_PATH = WEB_DIR / "data" / "mumudesk.db"
DEFAULT_FRONTEND_DIR = WEB_DIR / "frontend"
DEFAULT_REMOTE_DIR = WEB_DIR / "remote"


def _parse_dotenv(path: Path) -> None:
    """Load simple KEY=VALUE pairs from a .env file without overriding the environment."""
    if not path.is_file():
        return
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return
    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[len("export "):].strip()
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
            value = value[1:-1]
        if key and key not in os.environ:
            os.environ[key] = value


def _as_bool(value: str | None, default: bool = False) -> bool:
    if value is None:
        return default
    return value.strip().lower() in ("1", "true", "yes", "on")


def _as_int(value: str | None, default: int) -> int:
    if value is None or value.strip() == "":
        return default
    try:
        return int(value.strip())
    except ValueError:
        return default


@dataclass
class Config:
    host: str = "127.0.0.1"
    port: int = 8080
    db_path: str = str(DEFAULT_DB_PATH)
    frontend_dir: str = str(DEFAULT_FRONTEND_DIR)
    # The remote desktop is deployed as a separate static tree.  Keeping this
    # explicit avoids a production install silently serving the console SPA
    # when the frontend and remote trees are packaged separately.
    remote_dir: str = str(DEFAULT_REMOTE_DIR)
    dev_mode: bool = False

    # Public site
    site_name: str = "MuMuDesk"
    public_url: str = "https://desk.521015.xyz"

    # Cloudflare Turnstile (never hard-code secrets; read from the environment)
    turnstile_site_key: str = ""
    turnstile_secret_key: str = ""
    turnstile_verify_url: str = "https://challenges.cloudflare.com/turnstile/v0/siteverify"

    # SMTP (verification codes). When SMTP is not configured and dev_mode is on,
    # codes are printed to the server log instead of being sent.
    smtp_host: str = ""
    smtp_port: int = 465
    smtp_user: str = ""
    smtp_pass: str = ""
    smtp_from: str = ""
    smtp_ssl: bool = True
    smtp_starttls: bool = False

    # Registration policy
    register_domains: Tuple[str, ...] = ("gmail.com", "qq.com")
    email_code_ttl: int = 600
    email_code_cooldown: int = 60
    email_code_max_attempts: int = 5
    password_min_length: int = 8
    session_days: int = 90
    online_window: int = 60
    official_relays: Tuple[str, ...] = ()
    update_dir: str = ""

    # Contributor relay. The public switch only exposes the setting API. A
    # contributor is considered online only after a trusted hbbr/relay-meter
    # reporter presents the separate report token.
    contributor_enabled: bool = False
    contributor_report_token: str = ""

    # Web remote gateway.  It is deliberately disabled until the deployment supplies a
    # trusted device directory and installs the optional WSS dependency.
    web_gateway_enabled: bool = False
    web_gateway_host: str = "127.0.0.1"
    web_gateway_port: int = 0
    web_device_directory: str = ""
    id_server_public_key: str = ""
    web_ticket_ttl: int = 120
    web_session_ttl: int = 3600

    # Optional admin bootstrap (environment only)
    bootstrap_admin_email: str = ""
    bootstrap_admin_password: str = ""
    bootstrap_invite_code: str = ""

    max_body_bytes: int = 4 * 1024 * 1024
    app_version: str = "1.0.0"

    extra: dict = field(default_factory=dict)

    @classmethod
    def from_env(cls) -> "Config":
        _parse_dotenv(BACKEND_DIR / ".env")
        _parse_dotenv(WEB_DIR / ".env")

        domains_raw = os.environ.get("MUMUDESK_REGISTER_DOMAINS", "gmail.com,qq.com")
        domains = tuple(d.strip().lower() for d in domains_raw.split(",") if d.strip())
        if not domains:
            domains = ("gmail.com", "qq.com")

        smtp_from = os.environ.get("MUMUDESK_SMTP_FROM", "").strip()
        smtp_user = os.environ.get("MUMUDESK_SMTP_USER", "").strip()
        smtp_port = _as_int(os.environ.get("MUMUDESK_SMTP_PORT"), 465)
        smtp_ssl_default = True if "MUMUDESK_SMTP_SSL" not in os.environ else _as_bool(os.environ.get("MUMUDESK_SMTP_SSL"))

        return cls(
            host=os.environ.get("MUMUDESK_HOST", "127.0.0.1"),
            port=_as_int(os.environ.get("MUMUDESK_PORT"), 8080),
            db_path=os.environ.get("MUMUDESK_DB", str(DEFAULT_DB_PATH)),
            frontend_dir=os.environ.get("MUMUDESK_FRONTEND_DIR", str(DEFAULT_FRONTEND_DIR)),
            remote_dir=os.environ.get("MUMUDESK_REMOTE_DIR", str(DEFAULT_REMOTE_DIR)),
            dev_mode=_as_bool(os.environ.get("MUMUDESK_DEV_MODE"), False),
            site_name=os.environ.get("MUMUDESK_SITE_NAME", "MuMuDesk"),
            public_url=os.environ.get("MUMUDESK_PUBLIC_URL", "https://desk.521015.xyz").rstrip("/"),
            turnstile_site_key=os.environ.get("MUMUDESK_TURNSTILE_SITE_KEY", "").strip(),
            turnstile_secret_key=os.environ.get("MUMUDESK_TURNSTILE_SECRET_KEY", "").strip(),
            turnstile_verify_url=os.environ.get(
                "MUMUDESK_TURNSTILE_VERIFY_URL",
                "https://challenges.cloudflare.com/turnstile/v0/siteverify",
            ),
            smtp_host=os.environ.get("MUMUDESK_SMTP_HOST", "").strip(),
            smtp_port=smtp_port,
            smtp_user=smtp_user,
            smtp_pass=os.environ.get("MUMUDESK_SMTP_PASS", ""),
            smtp_from=smtp_from or smtp_user,
            smtp_ssl=smtp_ssl_default,
            smtp_starttls=_as_bool(os.environ.get("MUMUDESK_SMTP_STARTTLS"), False),
            register_domains=domains,
            email_code_ttl=_as_int(os.environ.get("MUMUDESK_EMAIL_CODE_TTL"), 600),
            email_code_cooldown=_as_int(os.environ.get("MUMUDESK_EMAIL_CODE_COOLDOWN"), 60),
            email_code_max_attempts=_as_int(os.environ.get("MUMUDESK_EMAIL_CODE_MAX_ATTEMPTS"), 5),
            password_min_length=_as_int(os.environ.get("MUMUDESK_PASSWORD_MIN_LENGTH"), 8),
            session_days=_as_int(os.environ.get("MUMUDESK_SESSION_DAYS"), 90),
            online_window=_as_int(os.environ.get("MUMUDESK_ONLINE_WINDOW"), 60),
            official_relays=tuple(s.strip() for s in os.environ.get(
                "MUMUDESK_OFFICIAL_RELAYS", "").split(",") if s.strip()),
            update_dir=os.environ.get("MUMUDESK_UPDATE_DIR", "").strip(),
            contributor_enabled=_as_bool(os.environ.get("MUMUDESK_CONTRIBUTOR_ENABLED"), False),
            contributor_report_token=os.environ.get("MUMUDESK_CONTRIBUTOR_REPORT_TOKEN", "").strip(),
            web_gateway_enabled=_as_bool(os.environ.get("MUMUDESK_WEB_GATEWAY_ENABLED"), False),
            web_gateway_host=os.environ.get("MUMUDESK_WEB_GATEWAY_HOST", "127.0.0.1").strip() or "127.0.0.1",
            web_gateway_port=_as_int(os.environ.get("MUMUDESK_WEB_GATEWAY_PORT"), 0),
            web_device_directory=os.environ.get("MUMUDESK_WEB_DEVICE_DIRECTORY", "").strip(),
            id_server_public_key=os.environ.get("MUMUDESK_ID_SERVER_PUBLIC_KEY", "").strip(),
            web_ticket_ttl=_as_int(os.environ.get("MUMUDESK_WEB_TICKET_TTL"), 120),
            web_session_ttl=_as_int(os.environ.get("MUMUDESK_WEB_SESSION_TTL"), 3600),
            bootstrap_admin_email=os.environ.get("MUMUDESK_ADMIN_EMAIL", "").strip(),
            bootstrap_admin_password=os.environ.get("MUMUDESK_ADMIN_PASSWORD", ""),
            bootstrap_invite_code=os.environ.get("MUMUDESK_BOOTSTRAP_INVITE", "").strip(),
            max_body_bytes=_as_int(os.environ.get("MUMUDESK_MAX_BODY_BYTES"), 4 * 1024 * 1024),
            app_version=os.environ.get("MUMUDESK_VERSION", "1.0.0"),
        )
