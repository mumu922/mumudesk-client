#!/usr/bin/env python3
"""Migrate users / address books from the previous single-file SQLite backend.

The old database is opened read-only and never modified. A fresh database is
created for the new backend schema (it can be the file the new backend will
use). The script auto-detects the usual table/column layouts; pass --mapping
with an explicit JSON description if the old layout is unusual.

Usage:
    python migrate.py --old-db /path/old.db --new-db /path/mumudesk.db
    python migrate.py --old-db old.db --dump-schema
    python migrate.py --old-db old.db --new-db new.db --mapping mapping.json
    python migrate.py --old-db old.db --new-db new.db --dry-run
"""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from mumudesk import db
from mumudesk.config import Config
from mumudesk.security import hash_password  # noqa: F401  (re-exported for tests)

USERNAME_COLS = ["username", "user_name", "user", "name", "login", "account"]
EMAIL_COLS = ["email", "mail", "email_address", "e_mail"]
PASSWORD_COLS = ["password_hash", "password", "passwd", "pwd", "pass_hash", "password_sha256", "hash", "pass"]
SALT_COLS = ["salt", "password_salt", "pw_salt", "legacy_salt"]
DISPLAY_COLS = ["display_name", "nickname", "nick", "display", "real_name", "alias"]
AVATAR_COLS = ["avatar", "avatar_url", "avatar_path", "photo", "head_img", "headimg"]
ADMIN_COLS = ["is_admin", "admin", "isadmin", "role", "user_type", "level"]
STATUS_COLS = ["status", "state"]
DISABLED_COLS = ["disabled", "banned", "is_disabled"]
ENABLED_COLS = ["enabled", "active", "is_active"]
CREATED_COLS = ["created_at", "created", "created_time", "reg_time", "register_time", "ctime", "create_time", "signup_time", "timestamp"]
AB_DATA_COLS = ["data", "ab", "address_book", "addressbook", "address_book_data", "content", "payload", "json", "body", "ab_data", "ab_json", "peers", "peers_json", "address_book_json"]
AB_LINK_COLS = ["user_id", "uid", "userid", "owner_id", "owner", "username", "user", "email", "account", "name"]
INVITE_NOTE_COLS = ["note", "remark", "comment", "description", "memo"]
INVITE_MAX_COLS = ["max_uses", "max_use", "max_count", "limit", "quota"]
INVITE_USED_COLS = ["used_count", "use_count", "uses", "used", "used_times"]


def qident(name: str) -> str:
    return '"' + str(name).replace('"', '""') + '"'


def table_columns(conn: sqlite3.Connection, table: str) -> List[str]:
    return [r[1] for r in conn.execute(f"PRAGMA table_info({qident(table)})")]


def table_exists(conn: sqlite3.Connection, table: str) -> bool:
    return bool(conn.execute(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)
    ).fetchone())


def list_tables(conn: sqlite3.Connection) -> List[str]:
    return [
        r[0] for r in conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"
        )
    ]


def pick_column(cols: List[str], candidates: List[str], *, fuzzy_part: Optional[str] = None) -> Optional[str]:
    lower = {c.lower(): c for c in cols}
    for cand in candidates:
        if cand in lower:
            return lower[cand]
    for c in cols:
        cl = c.lower()
        for cand in candidates:
            if len(cand) >= 4 and cand in cl:
                return c
    if fuzzy_part:
        for c in cols:
            if fuzzy_part in c.lower():
                return c
    return None


def as_text(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, bytes):
        return value.decode("utf-8", "replace").strip()
    return str(value).strip()


def as_int(value: Any, default: int = 0) -> int:
    if value is None:
        return default
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, (int, float)):
        return int(value)
    text = str(value).strip().lower()
    if text in ("true", "yes", "on"):
        return 1
    if text in ("false", "no", "off", ""):
        return 0
    try:
        return int(float(text))
    except ValueError:
        return default


def as_admin(value: Any) -> int:
    if isinstance(value, (bool, int, float)):
        return 1 if value else 0
    return 1 if str(value).strip().lower() in (
        "1", "true", "yes", "admin", "administrator", "superadmin", "root", "super"
    ) else 0


def parse_ts(value: Any, default: int) -> int:
    if value is None:
        return default
    if isinstance(value, (int, float)):
        ts = int(value)
        if ts > 10_000_000_000:  # milliseconds
            ts //= 1000
        return ts if ts > 0 else default
    text = str(value).strip()
    if not text:
        return default
    if text.isdigit():
        ts = int(text)
        if ts > 10_000_000_000:
            ts //= 1000
        return ts if ts > 0 else default
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d"):
        try:
            return int(time.mktime(time.strptime(text[:19], fmt)))
        except ValueError:
            continue
    return default


# --------------------------------------------------------------------------- detection


def detect_users(conn: sqlite3.Connection, tables: List[str]) -> Optional[Dict[str, Any]]:
    best = None
    best_score = 0
    for table in tables:
        tl = table.lower()
        if any(k in tl for k in ("invite", "session", "token", "device", "heartbeat", "email_code", "verify")):
            continue
        cols = table_columns(conn, table)
        cl = {c.lower() for c in cols}
        has_password = any(c in cl for c in PASSWORD_COLS) or any("pass" in c for c in cl)
        has_username = any(c in cl for c in USERNAME_COLS)
        has_email = any(c in cl for c in EMAIL_COLS)
        score = 0
        if has_password:
            score += 5
        if has_username:
            score += 3
        if has_email:
            score += 2
        if "user" in tl:
            score += 2
        if not has_password or not (has_username or has_email):
            continue
        if score > best_score:
            best_score = score
            best = table
    if best is None:
        return None
    cols = table_columns(conn, best)
    return {
        "table": best,
        "id": pick_column(cols, ["id", "uid", "user_id"]),
        "username": pick_column(cols, USERNAME_COLS) or pick_column(cols, [], fuzzy_part="user"),
        "email": pick_column(cols, EMAIL_COLS),
        "password": pick_column(cols, PASSWORD_COLS) or pick_column(cols, [], fuzzy_part="pass"),
        "salt": pick_column(cols, SALT_COLS),
        "display_name": pick_column(cols, DISPLAY_COLS),
        "avatar": pick_column(cols, AVATAR_COLS),
        "is_admin": pick_column(cols, ADMIN_COLS),
        "status": pick_column(cols, STATUS_COLS),
        "disabled": pick_column(cols, DISABLED_COLS),
        "enabled": pick_column(cols, ENABLED_COLS),
        "created_at": pick_column(cols, CREATED_COLS),
    }


def _looks_like_ab_json(value: Any) -> bool:
    if value is None:
        return False
    if isinstance(value, bytes):
        try:
            value = value.decode("utf-8", "replace")
        except Exception:
            return False
    if isinstance(value, (dict, list)):
        return True
    text = str(value).strip()
    if not text or text.lower() == "null" or not text.startswith(("{", "[")):
        return False
    try:
        obj = json.loads(text)
    except ValueError:
        return False
    if isinstance(obj, dict):
        return "peers" in obj or "tags" in obj
    if isinstance(obj, list):
        return True
    return False


def detect_address_books(
    conn: sqlite3.Connection, tables: List[str], users_cfg: Dict[str, Any]
) -> List[Dict[str, Any]]:
    """Return a list of sources: {'kind': 'column'|'table', ...}."""
    sources: List[Dict[str, Any]] = []
    users_table = users_cfg["table"]
    table_cols = {t: table_columns(conn, t) for t in tables}

    # 1) address book stored as a column on the users table
    u_cols = table_cols[users_table]
    for col in u_cols:
        if col.lower() in ("id", "username", "email", "password", "password_hash"):
            continue
        try:
            samples = conn.execute(
                f"SELECT {qident(col)} FROM {qident(users_table)} WHERE {qident(col)} IS NOT NULL LIMIT 10"
            ).fetchall()
        except sqlite3.Error:
            continue
        hits = sum(1 for r in samples if _looks_like_ab_json(r[0]))
        if hits > 0 and (col.lower() in AB_DATA_COLS or hits == len(samples)):
            sources.append({
                "kind": "column",
                "table": users_table,
                "user_id": users_cfg.get("id") or "id",
                "column": col,
                "link": None,
                "hits": hits,
            })
            break

    # 2) address book stored in its own table
    for table in tables:
        if table == users_table:
            continue
        tl = table.lower()
        if any(k in tl for k in ("invite", "session", "token", "email_code", "verify")):
            continue
        cols = table_cols[table]
        best_col = None
        best_hits = 0
        for col in cols:
            try:
                samples = conn.execute(
                    f"SELECT {qident(col)} FROM {qident(table)} LIMIT 10"
                ).fetchall()
            except sqlite3.Error:
                continue
            hits = sum(1 for r in samples if _looks_like_ab_json(r[0]))
            if hits > best_hits:
                best_hits = hits
                best_col = col
        if best_col is None or best_hits == 0:
            continue
        link = pick_column(cols, AB_LINK_COLS)
        if link is None and "ab" in tl:
            # Could be keyed by user id without a named link; skip rather than guess.
            continue
        sources.append({
            "kind": "table",
            "table": table,
            "link": link,
            "column": best_col,
            "user_id": None,
            "hits": best_hits,
        })
    return sources


def detect_invites(conn: sqlite3.Connection, tables: List[str]) -> Optional[Dict[str, Any]]:
    for table in tables:
        tl = table.lower()
        if "invite" not in tl:
            continue
        cols = table_columns(conn, table)
        lower = {c.lower(): c for c in cols}
        if "code" not in lower:
            continue
        return {
            "table": table,
            "code": lower["code"],
            "note": pick_column(cols, INVITE_NOTE_COLS),
            "max_uses": pick_column(cols, INVITE_MAX_COLS),
            "used": pick_column(cols, INVITE_USED_COLS),
            "created_at": pick_column(cols, CREATED_COLS),
            "owner": pick_column(cols, ["owner_user_id", "owner_id", "owner", "created_by", "user_id"]),
        }
    return None


# --------------------------------------------------------------------------- migration


def _normalize_ab_value(raw: Any) -> Optional[str]:
    if raw is None:
        return None
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8", "replace")
    if isinstance(raw, (dict, list)):
        obj = raw
        text = json.dumps(raw, ensure_ascii=False)
    else:
        text = str(raw).strip()
        if not text or text.lower() == "null":
            return None
        try:
            obj = json.loads(text)
        except ValueError:
            return None
    if obj is None:
        return None
    if isinstance(obj, list):
        return json.dumps({"tags": [], "peers": obj, "tag_colors": "{}"}, ensure_ascii=False)
    if isinstance(obj, dict):
        return json.dumps(obj, ensure_ascii=False)
    return None


def migrate_users(old: sqlite3.Connection, new: sqlite3.Connection, cfg: Dict[str, Any], report: Dict[str, Any]) -> Dict[str, int]:
    table = cfg["table"]
    cols = table_columns(old, table)
    id_col = cfg.get("id") or "id"
    select_cols = [c for c in cols]
    rows = old.execute(f"SELECT * FROM {qident(table)}").fetchall()
    old_to_new: Dict[str, int] = {}
    old_to_new_str: Dict[str, int] = {}
    now = int(time.time())
    for row in rows:
        row = dict(row)
        raw_id = row.get(id_col) if id_col in row else None
        username = as_text(row.get(cfg["username"])) if cfg.get("username") else ""
        email = as_text(row.get(cfg["email"])).lower() if cfg.get("email") else ""
        password = as_text(row.get(cfg["password"])) if cfg.get("password") else ""
        if not username and email:
            username = email.split("@", 1)[0]
        if not username:
            report["users_skipped"].append({"old_id": raw_id, "reason": "missing username"})
            continue
        # Ensure unique username in the new DB.
        unique_username = username
        suffix = 1
        while new.execute("SELECT 1 FROM users WHERE username = ? COLLATE NOCASE", (unique_username,)).fetchone():
            suffix += 1
            unique_username = f"{username}_{suffix}"
        if email and new.execute("SELECT 1 FROM users WHERE email = ? COLLATE NOCASE", (email,)).fetchone():
            report["warnings"].append(f"duplicate email {email} for old user {raw_id}; stored without email")
            email = ""
        display_name = as_text(row.get(cfg["display_name"])) if cfg.get("display_name") else ""
        avatar = as_text(row.get(cfg["avatar"])) if cfg.get("avatar") else ""
        admin = 0
        if cfg.get("is_admin"):
            admin = as_admin(row.get(cfg["is_admin"]))
        scheme = "pbkdf2_sha256" if password.startswith("pbkdf2_sha256$") else "legacy"
        legacy_salt = as_text(row.get(cfg.get("salt"))) if cfg.get("salt") else ""
        status = 1
        if cfg.get("status"):
            raw_status = row.get(cfg["status"])
            text_status = as_text(raw_status).lower()
            if text_status in ("0", "disabled", "banned", "locked", "inactive"):
                status = 0
            elif text_status in ("-1", "unverified", "pending"):
                status = -1
            else:
                status = 1
        elif cfg.get("disabled"):
            status = 0 if as_int(row.get(cfg["disabled"])) else 1
        elif cfg.get("enabled"):
            status = 1 if as_int(row.get(cfg["enabled"])) else 0
        created_at = parse_ts(row.get(cfg.get("created_at")), now) if cfg.get("created_at") else now
        cur = new.execute(
            "INSERT INTO users(username, email, password_hash, password_scheme, legacy_salt,"
            " display_name, avatar, status, is_admin, created_at, updated_at)"
            " VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            (
                unique_username, email, password or "", scheme, legacy_salt,
                display_name, avatar, status, admin, created_at, created_at,
            ),
        )
        new_id = cur.lastrowid
        if raw_id is not None:
            old_to_new[str(raw_id)] = new_id
            old_to_new_str[str(raw_id).strip().lower()] = new_id
        report["users_migrated"] += 1
        if not password:
            report["warnings"].append(f"old user {username} had no password hash; login requires reset")
    return old_to_new


def _resolve_user(new: sqlite3.Connection, value: Any, old_map: Dict[str, int]) -> Optional[int]:
    if value is None:
        return None
    key = str(value).strip()
    if not key:
        return None
    if key in old_map:
        return old_map[key]
    if key.lower() in old_map:
        return old_map[key.lower()]
    row = new.execute(
        "SELECT id FROM users WHERE username = ? COLLATE NOCASE OR email = ? COLLATE NOCASE LIMIT 1",
        (key, key),
    ).fetchone()
    return row["id"] if row else None


def migrate_address_books(
    old: sqlite3.Connection, new: sqlite3.Connection,
    sources: List[Dict[str, Any]], old_map: Dict[str, int], report: Dict[str, Any]
) -> None:
    now = int(time.time())
    for src in sources:
        table = src["table"]
        try:
            rows = old.execute(f"SELECT * FROM {qident(table)}").fetchall()
        except sqlite3.Error as exc:
            report["warnings"].append(f"could not read address book table {table}: {exc}")
            continue
        for row in rows:
            row = dict(row)
            raw_data = row.get(src["column"])
            data = _normalize_ab_value(raw_data)
            if data is None:
                if raw_data not in (None, "", b"", "null"):
                    report["ab_skipped"].append({"table": table, "reason": "unparseable data"})
                continue
            link_value = row.get(src.get("user_id")) if src["kind"] == "column" else row.get(src.get("link"))
            user_id = _resolve_user(new, link_value, old_map)
            if user_id is None:
                report["ab_skipped"].append({"table": table, "link": str(link_value), "reason": "user not found"})
                continue
            new.execute(
                "INSERT INTO address_books(user_id, data, updated_at) VALUES(?,?,?)"
                " ON CONFLICT(user_id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at",
                (user_id, data, now),
            )
            report["address_books_migrated"] += 1


def migrate_invites(
    old: sqlite3.Connection, new: sqlite3.Connection, cfg: Dict[str, Any],
    old_map: Dict[str, int], report: Dict[str, Any]
) -> None:
    now = int(time.time())
    table = cfg["table"]
    try:
        rows = old.execute(f"SELECT * FROM {qident(table)}").fetchall()
    except sqlite3.Error as exc:
        report["warnings"].append(f"could not read invite table {table}: {exc}")
        return
    for row in rows:
        row = dict(row)
        code = as_text(row.get(cfg["code"])).upper()
        if not code:
            continue
        note = as_text(row.get(cfg["note"])) if cfg.get("note") else ""
        max_uses = max(1, as_int(row.get(cfg["max_uses"]), 1)) if cfg.get("max_uses") else 1
        used = as_int(row.get(cfg["used"]), 0) if cfg.get("used") else 0
        used = max(0, min(used, max_uses))
        owner = _resolve_user(new, row.get(cfg.get("owner")), old_map) if cfg.get("owner") else None
        created_at = parse_ts(row.get(cfg.get("created_at")), now) if cfg.get("created_at") else now
        try:
            new.execute(
                "INSERT INTO invite_codes(code, owner_user_id, note, max_uses, used_count, created_at)"
                " VALUES(?,?,?,?,?,?) ON CONFLICT(code) DO NOTHING",
                (code, owner, note, max_uses, used, created_at),
            )
            report["invite_codes_migrated"] += 1
        except sqlite3.Error as exc:
            report["warnings"].append(f"invite code {code} skipped: {exc}")


def run_migration(
    old_db: str,
    new_db: str,
    *,
    mapping: Optional[Dict[str, Any]] = None,
    dry_run: bool = False,
    include_invites: bool = True,
) -> Dict[str, Any]:
    mapping = mapping or {}
    old_uri = Path(old_db).resolve().as_uri() + "?mode=ro"
    old = sqlite3.connect(old_uri, uri=True)
    old.row_factory = sqlite3.Row
    try:
        tables = list_tables(old)
        users_cfg = mapping.get("users") or detect_users(old, tables)
        if not users_cfg:
            raise RuntimeError("无法识别旧库中的用户表，请通过 --mapping 指定 users 映射")
        if mapping.get("users"):
            detected = detect_users(old, tables) or {}
            merged = dict(detected)
            merged.update(mapping["users"])
            users_cfg = merged
        ab_sources = mapping.get("address_books")
        if ab_sources is None:
            ab_sources = detect_address_books(old, tables, users_cfg)
        invites_cfg = mapping.get("invite_codes")
        if invites_cfg is None and include_invites:
            invites_cfg = detect_invites(old, tables)

        report: Dict[str, Any] = {
            "old_db": str(Path(old_db).resolve()),
            "detected": {
                "users": users_cfg,
                "address_books": [
                    {k: v for k, v in s.items() if k != "hits"} for s in ab_sources
                ],
                "invite_codes": invites_cfg,
            },
            "users_migrated": 0,
            "address_books_migrated": 0,
            "invite_codes_migrated": 0,
            "users_skipped": [],
            "ab_skipped": [],
            "warnings": [],
        }

        target_db = ":memory:" if dry_run else new_db
        if not dry_run:
            target = Path(new_db)
            if target.exists() and target.stat().st_size > 0:
                probe = sqlite3.connect(str(target))
                try:
                    has_users = False
                    try:
                        has_users = probe.execute("SELECT COUNT(*) FROM users").fetchone()[0] > 0
                    except sqlite3.Error:
                        pass
                finally:
                    probe.close()
                if has_users:
                    raise RuntimeError(
                        f"目标数据库 {new_db} 已有用户数据；如确认覆盖请先备份并删除该文件，或指定 --new-db 新路径"
                    )
        if dry_run:
            new = db.connect(":memory:")
            new.executescript(db.SCHEMA_SQL)
        else:
            db.init_db(target_db)
            new = db.connect(target_db)
        try:
            old_map = migrate_users(old, new, users_cfg, report)
            migrate_address_books(old, new, ab_sources, old_map, report)
            if invites_cfg:
                migrate_invites(old, new, invites_cfg, old_map, report)
            if dry_run:
                new.rollback()
            else:
                new.commit()
        finally:
            new.close()
        return report
    finally:
        old.close()


def dump_schema(old_db: str) -> None:
    old = sqlite3.connect(Path(old_db).resolve().as_uri() + "?mode=ro", uri=True)
    try:
        for table in list_tables(old):
            cols = table_columns(old, table)
            count = old.execute(f"SELECT COUNT(*) FROM {qident(table)}").fetchone()[0]
            print(f"{table} ({count} rows): {', '.join(cols)}")
    finally:
        old.close()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Migrate old MuMuDesk SQLite data to the new console DB")
    parser.add_argument("--old-db", required=True, help="path to the existing old SQLite database (read-only)")
    parser.add_argument("--new-db", help="path for the new database (default: MUMUDESK_DB)")
    parser.add_argument("--mapping", help="JSON mapping file overriding auto-detection")
    parser.add_argument("--dry-run", action="store_true", help="detect and validate only; do not write")
    parser.add_argument("--dump-schema", action="store_true", help="print old database tables/columns and exit")
    parser.add_argument("--skip-invites", action="store_true", help="do not migrate invite codes")
    args = parser.parse_args(argv)

    if not Path(args.old_db).is_file():
        print(f"旧数据库不存在：{args.old_db}", file=sys.stderr)
        return 2
    if args.dump_schema:
        dump_schema(args.old_db)
        return 0
    mapping = None
    if args.mapping:
        mapping = json.loads(Path(args.mapping).read_text(encoding="utf-8"))
    new_db = args.new_db or Config.from_env().db_path
    try:
        report = run_migration(
            args.old_db, new_db, mapping=mapping, dry_run=args.dry_run,
            include_invites=not args.skip_invites,
        )
    except Exception as exc:  # noqa: BLE001 - CLI report
        print(f"迁移失败：{exc}", file=sys.stderr)
        return 1
    print(json.dumps(report, ensure_ascii=False, indent=2))
    if args.dry_run:
        print("（dry-run：未写入任何数据）")
    else:
        print(f"迁移完成 → {new_db}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
