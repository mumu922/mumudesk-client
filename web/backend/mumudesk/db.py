"""SQLite storage for the MuMuDesk console backend."""

from __future__ import annotations

import os
import sqlite3
import time
from typing import Optional

SCHEMA_VERSION = 1

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS schema_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL COLLATE NOCASE UNIQUE,
  email TEXT NOT NULL DEFAULT '' COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  password_scheme TEXT NOT NULL DEFAULT 'pbkdf2_sha256',
  legacy_salt TEXT NOT NULL DEFAULT '',
  display_name TEXT NOT NULL DEFAULT '',
  avatar TEXT NOT NULL DEFAULT '',
  note TEXT NOT NULL DEFAULT '',
  status INTEGER NOT NULL DEFAULT 1,
  is_admin INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_users_email_unique
  ON users(email) WHERE email != '';

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL,
  info TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);

CREATE TABLE IF NOT EXISTS address_books (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  data TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS address_book_groups (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL,
  data TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS address_book_vaults (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  revision TEXT NOT NULL,
  vault TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS devices (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  uuid TEXT NOT NULL DEFAULT '',
  device_ref TEXT NOT NULL DEFAULT '',
  source_ip TEXT NOT NULL DEFAULT '',
  policy TEXT NOT NULL DEFAULT 'active',
  hbbs_enforced INTEGER,
  revision INTEGER NOT NULL DEFAULT 0,
  hostname TEXT NOT NULL DEFAULT '',
  os TEXT NOT NULL DEFAULT '',
  version TEXT NOT NULL DEFAULT '',
  cpu TEXT NOT NULL DEFAULT '',
  memory TEXT NOT NULL DEFAULT '',
  conns INTEGER NOT NULL DEFAULT 0,
  last_seen INTEGER,
  last_sysinfo INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS idx_devices_id ON devices(id);
CREATE INDEX IF NOT EXISTS idx_devices_last_seen ON devices(last_seen);

CREATE TABLE IF NOT EXISTS device_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  device_ref TEXT NOT NULL,
  event TEXT NOT NULL,
  old_id TEXT NOT NULL DEFAULT '',
  device_id TEXT NOT NULL DEFAULT '',
  source_ip TEXT NOT NULL DEFAULT '',
  result TEXT NOT NULL DEFAULT '',
  at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_device_events_ref ON device_events(device_ref, at DESC);

CREATE TABLE IF NOT EXISTS connection_history (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  record_id TEXT NOT NULL,
  started INTEGER NOT NULL,
  payload TEXT NOT NULL,
  PRIMARY KEY(user_id, record_id)
);

CREATE TABLE IF NOT EXISTS relay_nodes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  label TEXT NOT NULL,
  endpoint TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending',
  report_hash TEXT NOT NULL,
  transferred INTEGER NOT NULL DEFAULT 0,
  last_report INTEGER,
  hbbr_reachable INTEGER,
  region TEXT NOT NULL DEFAULT '',
  carrier TEXT NOT NULL DEFAULT '',
  bandwidth_mbps INTEGER,
  weight INTEGER NOT NULL DEFAULT 50,
  public_key TEXT NOT NULL DEFAULT '',
  config_revision INTEGER NOT NULL DEFAULT 1,
  created_at INTEGER NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_relay_endpoint ON relay_nodes(endpoint)
  WHERE status != 'withdrawn';

CREATE TABLE IF NOT EXISTS contributor_nodes (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  node_id TEXT NOT NULL UNIQUE,
  device_uuid TEXT NOT NULL DEFAULT '',
  enabled INTEGER NOT NULL DEFAULT 0,
  effective TEXT NOT NULL DEFAULT 'stopped',
  upload_limit_mbps INTEGER NOT NULL DEFAULT 0,
  monthly_limit_bytes INTEGER NOT NULL DEFAULT 0,
  cpu_limit_percent INTEGER NOT NULL DEFAULT 0,
  schedule TEXT NOT NULL DEFAULT '{}',
  revision INTEGER NOT NULL DEFAULT 0,
  today_bytes INTEGER NOT NULL DEFAULT 0,
  month_bytes INTEGER NOT NULL DEFAULT 0,
  today_points INTEGER NOT NULL DEFAULT 0,
  month_points INTEGER NOT NULL DEFAULT 0,
  active_users INTEGER NOT NULL DEFAULT 0,
  last_heartbeat INTEGER,
  online_until INTEGER,
  last_error TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS invite_codes (
  code TEXT PRIMARY KEY COLLATE NOCASE,
  owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
  note TEXT NOT NULL DEFAULT '',
  max_uses INTEGER NOT NULL DEFAULT 1,
  used_count INTEGER NOT NULL DEFAULT 0,
  expires_at INTEGER,
  disabled INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS invite_redemptions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  redeemed_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS points_ledger (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  delta INTEGER NOT NULL,
  balance_after INTEGER NOT NULL,
  reason TEXT NOT NULL,
  route TEXT NOT NULL DEFAULT '',
  actor_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  request_id TEXT NOT NULL DEFAULT '',
  product_id TEXT,
  rule_version INTEGER,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_points_ledger_user ON points_ledger(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS relay_session_usage (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  session_id TEXT NOT NULL,
  role TEXT NOT NULL,
  seq INTEGER NOT NULL,
  tx_bytes INTEGER NOT NULL,
  rx_bytes INTEGER NOT NULL,
  route TEXT NOT NULL,
  node_id TEXT NOT NULL DEFAULT '',
  anomaly TEXT NOT NULL DEFAULT '',
  observed_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY(user_id, session_id, role, seq)
);
CREATE INDEX IF NOT EXISTS idx_relay_usage_session
  ON relay_session_usage(user_id, session_id, role, seq DESC);

CREATE TABLE IF NOT EXISTS console_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS announcements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  message TEXT NOT NULL,
  created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL,
  published INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS feedback_reports (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  device_id TEXT NOT NULL DEFAULT '',
  product_version TEXT NOT NULL DEFAULT '',
  channel TEXT NOT NULL DEFAULT '',
  summary TEXT NOT NULL DEFAULT '',
  payload TEXT NOT NULL,
  source TEXT NOT NULL DEFAULT 'client',
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_feedback_created ON feedback_reports(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feedback_device ON feedback_reports(device_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feedback_version ON feedback_reports(product_version, created_at DESC);

CREATE TABLE IF NOT EXISTS email_codes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  email TEXT NOT NULL COLLATE NOCASE,
  purpose TEXT NOT NULL,
  salt TEXT NOT NULL,
  code_hash TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  consumed INTEGER NOT NULL DEFAULT 0,
  ip TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_email_codes_email ON email_codes(email, purpose);
CREATE INDEX IF NOT EXISTS idx_email_codes_ip ON email_codes(ip, created_at);
"""


def connect(db_path: str) -> sqlite3.Connection:
    """Open a connection with row access by name and foreign keys enabled."""
    parent = os.path.dirname(os.path.abspath(db_path))
    if parent and not os.path.isdir(parent):
        os.makedirs(parent, exist_ok=True)
    conn = sqlite3.connect(db_path, timeout=15.0)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.execute("PRAGMA busy_timeout = 15000")
    return conn


def init_db(db_path: str, *, wal: bool = True) -> None:
    """Create the schema if needed. Safe to call repeatedly."""
    conn = connect(db_path)
    try:
        if wal:
            try:
                conn.execute("PRAGMA journal_mode = WAL")
            except sqlite3.Error:
                pass
        conn.executescript(SCHEMA_SQL)
        conn.execute("BEGIN IMMEDIATE")
        try:
            conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_points_ledger_request "
                         "ON points_ledger(user_id, request_id, route) WHERE request_id != ''")
        except sqlite3.IntegrityError as exc:
            raise RuntimeError("积分流水存在重复请求编号，请先备份数据库，按用户、请求编号和路线人工对账后再迁移") from exc
        ledger_columns = {col["name"] for col in conn.execute("PRAGMA table_info(points_ledger)")}
        if "product_id" not in ledger_columns:
            conn.execute("ALTER TABLE points_ledger ADD COLUMN product_id TEXT")
        if "rule_version" not in ledger_columns:
            conn.execute("ALTER TABLE points_ledger ADD COLUMN rule_version INTEGER")
        device_columns = {col["name"] for col in conn.execute("PRAGMA table_info(devices)")}
        migrations = {
            "device_ref": "ALTER TABLE devices ADD COLUMN device_ref TEXT NOT NULL DEFAULT ''",
            "source_ip": "ALTER TABLE devices ADD COLUMN source_ip TEXT NOT NULL DEFAULT ''",
            "policy": "ALTER TABLE devices ADD COLUMN policy TEXT NOT NULL DEFAULT 'active'",
            "hbbs_enforced": "ALTER TABLE devices ADD COLUMN hbbs_enforced INTEGER",
            "revision": "ALTER TABLE devices ADD COLUMN revision INTEGER NOT NULL DEFAULT 0",
        }
        for name, statement in migrations.items():
            if name not in device_columns:
                conn.execute(statement)
        # Old databases may have been created before policy was introduced or
        # contain an empty value from an interrupted migration.  A registered
        # device without an explicit restriction is active by default.
        conn.execute("UPDATE devices SET policy = 'active' WHERE policy IS NULL OR TRIM(policy) = ''")
        conn.execute("UPDATE devices SET device_ref = 'local-' || lower(hex(randomblob(8))) WHERE device_ref = ''")
        conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_devices_ref ON devices(device_ref)")
        if not any(col["name"] == "hbbr_reachable" for col in conn.execute("PRAGMA table_info(relay_nodes)")):
            conn.execute("ALTER TABLE relay_nodes ADD COLUMN hbbr_reachable INTEGER")
        relay_columns = {col["name"] for col in conn.execute("PRAGMA table_info(relay_nodes)")}
        relay_migrations = {
            "region": "ALTER TABLE relay_nodes ADD COLUMN region TEXT NOT NULL DEFAULT ''",
            "carrier": "ALTER TABLE relay_nodes ADD COLUMN carrier TEXT NOT NULL DEFAULT ''",
            "bandwidth_mbps": "ALTER TABLE relay_nodes ADD COLUMN bandwidth_mbps INTEGER",
            "weight": "ALTER TABLE relay_nodes ADD COLUMN weight INTEGER NOT NULL DEFAULT 50",
            "public_key": "ALTER TABLE relay_nodes ADD COLUMN public_key TEXT NOT NULL DEFAULT ''",
            "config_revision": "ALTER TABLE relay_nodes ADD COLUMN config_revision INTEGER NOT NULL DEFAULT 1",
        }
        for name, statement in relay_migrations.items():
            if name not in relay_columns:
                conn.execute(statement)
        row = conn.execute(
            "SELECT value FROM schema_meta WHERE key = 'schema_version'"
        ).fetchone()
        if row is None:
            conn.execute(
                "INSERT INTO schema_meta(key, value) VALUES('schema_version', ?)",
                (str(SCHEMA_VERSION),),
            )
        conn.commit()
    finally:
        conn.close()


def now_ts() -> int:
    return int(time.time())


def user_by_identifier(conn: sqlite3.Connection, identifier: str) -> Optional[sqlite3.Row]:
    """Look up a user by email first (if it looks like one), then by username."""
    ident = identifier.strip()
    if not ident:
        return None
    if "@" in ident:
        row = conn.execute(
            "SELECT * FROM users WHERE email = ? COLLATE NOCASE", (ident,)
        ).fetchone()
        if row is not None:
            return row
    row = conn.execute(
        "SELECT * FROM users WHERE username = ? COLLATE NOCASE", (ident,)
    ).fetchone()
    if row is not None:
        return row
    return conn.execute(
        "SELECT * FROM users WHERE email = ? COLLATE NOCASE", (ident,)
    ).fetchone()


def user_by_email(conn: sqlite3.Connection, email: str) -> Optional[sqlite3.Row]:
    return conn.execute(
        "SELECT * FROM users WHERE email = ? COLLATE NOCASE", (email.strip(),)
    ).fetchone()
