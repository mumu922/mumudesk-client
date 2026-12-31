#!/usr/bin/env python3
"""Small admin CLI for the MuMuDesk console database.

Examples:
    python manage.py create-admin --email admin@mumudesk.test --password 'secret-pass'
    python manage.py create-invite --note 测试邀请码 --max-uses 1
    python manage.py create-invite --owner-email user@gmail.com --count 2
    python manage.py set-password --email user@gmail.com --password 'new-pass'
    python manage.py list-users
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from mumudesk import db, security
from mumudesk.config import Config

USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{3,20}$")


def _db_path(args) -> str:
    return args.db or Config.from_env().db_path


def _derive_username(conn, email: str) -> str:
    base = email.split("@", 1)[0]
    base = re.sub(r"[^A-Za-z0-9_.-]", "_", base).strip("._-") or "user"
    base = base[:16]
    candidate = base
    n = 1
    while conn.execute("SELECT 1 FROM users WHERE username = ? COLLATE NOCASE", (candidate,)).fetchone():
        n += 1
        candidate = f"{base}{n}"
    return candidate


def cmd_create_admin(args) -> int:
    email = args.email.strip().lower()
    if "@" not in email:
        print("邮箱格式不正确", file=sys.stderr)
        return 2
    if len(args.password) < 8:
        print("密码长度至少 8 位", file=sys.stderr)
        return 2
    conn = db.connect(_db_path(args))
    try:
        now = db.now_ts()
        existing = db.user_by_email(conn, email)
        if existing is not None:
            conn.execute(
                "UPDATE users SET is_admin = 1, password_hash = ?, password_scheme = 'pbkdf2_sha256',"
                " legacy_salt = '', updated_at = ? WHERE id = ?",
                (security.hash_password(args.password), now, existing["id"]),
            )
            conn.commit()
            print(f"已将 {email} 设为管理员并更新密码（username={existing['username']}）")
            return 0
        username = args.username.strip() if args.username else _derive_username(conn, email)
        if not USERNAME_RE.match(username):
            print("用户名仅支持 3–20 位字母、数字、下划线、点或短横线", file=sys.stderr)
            return 2
        conn.execute(
            "INSERT INTO users(username, email, password_hash, display_name, status, is_admin, created_at, updated_at)"
            " VALUES(?,?,?,?,?,?,?,?)",
            (
                username, email, security.hash_password(args.password), args.display_name or username,
                1, 1, now, now,
            ),
        )
        conn.commit()
        print(f"管理员已创建：email={email} username={username}")
        return 0
    finally:
        conn.close()


def cmd_set_password(args) -> int:
    email = args.email.strip().lower()
    if len(args.password) < 8:
        print("密码长度至少 8 位", file=sys.stderr)
        return 2
    conn = db.connect(_db_path(args))
    try:
        user = db.user_by_email(conn, email)
        if user is None:
            print(f"用户不存在：{email}", file=sys.stderr)
            return 1
        conn.execute(
            "UPDATE users SET password_hash = ?, password_scheme = 'pbkdf2_sha256', legacy_salt = '',"
            " updated_at = ? WHERE id = ?",
            (security.hash_password(args.password), db.now_ts(), user["id"]),
        )
        conn.execute("DELETE FROM sessions WHERE user_id = ?", (user["id"],))
        conn.commit()
        print(f"已重置 {email} 的密码")
        return 0
    finally:
        conn.close()


def cmd_create_invite(args) -> int:
    conn = db.connect(_db_path(args))
    try:
        now = db.now_ts()
        owner_id = None
        if args.owner_email:
            owner = db.user_by_email(conn, args.owner_email.strip().lower())
            if owner is None:
                print(f"归属用户不存在：{args.owner_email}", file=sys.stderr)
                return 1
            owner_id = owner["id"]
        expires_at = None
        if args.expires_days:
            expires_at = now + args.expires_days * 86400
        created = []
        for _ in range(args.count):
            code = security.new_invite_code()
            conn.execute(
                "INSERT INTO invite_codes(code, owner_user_id, note, max_uses, expires_at, created_at)"
                " VALUES(?,?,?,?,?,?)",
                (code, owner_id, args.note or "", args.max_uses, expires_at, now),
            )
            created.append(code)
        conn.commit()
        for code in created:
            print(code)
        return 0
    finally:
        conn.close()


def cmd_list_users(args) -> int:
    conn = db.connect(_db_path(args))
    try:
        rows = conn.execute("SELECT * FROM users ORDER BY id").fetchall()
        if not rows:
            print("（暂无用户）")
            return 0
        for r in rows:
            print(
                f"#{r['id']} username={r['username']} email={r['email']} "
                f"admin={bool(r['is_admin'])} status={r['status']}"
            )
        return 0
    finally:
        conn.close()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="MuMuDesk console admin CLI")
    parser.add_argument("--db", help="SQLite path (default: MUMUDESK_DB)")
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("create-admin", help="create an admin (or promote an existing user)")
    p.add_argument("--email", required=True)
    p.add_argument("--password", required=True)
    p.add_argument("--username")
    p.add_argument("--display-name")
    p.set_defaults(func=cmd_create_admin)

    p = sub.add_parser("set-password", help="reset a user's password")
    p.add_argument("--email", required=True)
    p.add_argument("--password", required=True)
    p.set_defaults(func=cmd_set_password)

    p = sub.add_parser("create-invite", help="create invite codes")
    p.add_argument("--note", default="")
    p.add_argument("--max-uses", type=int, default=1)
    p.add_argument("--owner-email")
    p.add_argument("--count", type=int, default=1)
    p.add_argument("--expires-days", type=int)
    p.set_defaults(func=cmd_create_invite)

    p = sub.add_parser("list-users", help="list accounts")
    p.set_defaults(func=cmd_list_users)

    args = parser.parse_args(argv)
    cfg = Config.from_env()
    db.init_db(_db_path(args))
    return args.func(args) or 0


if __name__ == "__main__":
    raise SystemExit(main())
