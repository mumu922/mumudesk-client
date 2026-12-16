"""Password hashing, tokens and verification-code helpers."""

from __future__ import annotations

import hashlib
import hmac
import re
import secrets

PBKDF2_ITERATIONS = 200_000
INVITE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, PBKDF2_ITERATIONS)
    return f"pbkdf2_sha256${PBKDF2_ITERATIONS}${salt.hex()}${dk.hex()}"


def verify_password(
    password: str,
    stored: str,
    scheme: str = "pbkdf2_sha256",
    legacy_salt: str = "",
) -> bool:
    if not stored:
        return False
    if scheme == "legacy":
        return verify_legacy_password(password, stored, legacy_salt)
    try:
        algo, iterations, salt_hex, dk_hex = stored.split("$", 3)
        if algo != "pbkdf2_sha256":
            return False
        dk = hashlib.pbkdf2_hmac(
            "sha256", password.encode("utf-8"), bytes.fromhex(salt_hex), int(iterations)
        )
        return hmac.compare_digest(dk.hex(), dk_hex)
    except (ValueError, TypeError):
        return False


_HEX_RE = re.compile(r"^[0-9a-fA-F]{16,256}$")


def verify_legacy_password(password: str, stored: str, salt: str = "") -> bool:
    """Best-effort verification for password hashes imported from the old backend.

    The old backend is a single-file stdlib server; common formats are covered:
    passlib/werkzeug pbkdf2 strings, `salt$hash` / `hash$salt` pairs, a raw
    salted or unsalted sha256/sha1/md5/sha512 hex digest. On a match the caller
    re-hashes the password with the current scheme.
    """
    stored = (stored or "").strip()
    if not stored:
        return False
    pwd = password.encode("utf-8")

    # pbkdf2:sha256:200000$salt$hex , pbkdf2_sha256$200000$salt$hex
    m = re.match(
        r"^(?:pbkdf2[:_](sha256|sha1|sha512))[:$](\d+)\$([^$]+)\$([0-9a-fA-F]+)$",
        stored,
    )
    if m:
        digest, iters, salt_s, target = m.group(1), int(m.group(2)), m.group(3), m.group(4).lower()
        try:
            calc = hashlib.pbkdf2_hmac(digest, pwd, salt_s.encode("utf-8"), iters).hex()
            return hmac.compare_digest(calc, target)
        except (ValueError, TypeError):
            return False

    # werkzeug: pbkdf2:sha256:200000$salt$hex (already matched) or scrypt:...
    targets = []
    salts = []
    if salt:
        salts.append(salt.encode("utf-8"))
    if _HEX_RE.match(stored):
        targets.append(stored.lower())
    parts = stored.split("$")
    if len(parts) == 2:
        a, b = parts
        if _HEX_RE.match(a):
            targets.append(a.lower())
            salts.append(b.encode("utf-8"))
        elif _HEX_RE.match(b):
            targets.append(b.lower())
            salts.append(a.encode("utf-8"))
    if not targets:
        return False
    seen = set()
    for salt_b in salts or [b""]:
        for msg in (pwd + salt_b, salt_b + pwd, pwd):
            for algo in ("sha256", "sha512", "sha1", "md5"):
                calc = hashlib.new(algo, msg).hexdigest()
                if calc in seen:
                    continue
                seen.add(calc)
                for target in targets:
                    if hmac.compare_digest(calc, target):
                        return True
    return False


def new_token() -> str:
    return secrets.token_urlsafe(32)


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def new_email_code() -> str:
    return f"{secrets.randbelow(1_000_000):06d}"


def hash_email_code(salt: str, email: str, code: str) -> str:
    material = f"{salt}:{email.strip().lower()}:{code.strip()}".encode("utf-8")
    return hashlib.sha256(material).hexdigest()


def new_invite_code() -> str:
    def chunk(n: int) -> str:
        return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(n))

    return f"MUMU-{chunk(4)}-{chunk(4)}"
