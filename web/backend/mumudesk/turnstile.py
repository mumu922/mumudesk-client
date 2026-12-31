"""Cloudflare Turnstile server-side verification."""

from __future__ import annotations

import json
import logging
import urllib.error
import urllib.parse
import urllib.request

from .config import Config

log = logging.getLogger("mumudesk.turnstile")


class TurnstileError(RuntimeError):
    pass


def turnstile_required(cfg: Config) -> bool:
    """Turnstile is enforced unless running in explicit local dev mode with no secret."""
    if cfg.turnstile_secret_key:
        return True
    return not cfg.dev_mode


def verify_turnstile(cfg: Config, token: str, remote_ip: str = "") -> bool:
    """Verify a Turnstile response token against Cloudflare's siteverify endpoint."""
    if not cfg.turnstile_secret_key:
        if cfg.dev_mode:
            log.warning("Turnstile secret not configured; skipped in dev mode")
            return True
        log.error("Turnstile secret is not configured (MUMUDESK_TURNSTILE_SECRET_KEY)")
        return False
    token = (token or "").strip()
    if not token:
        return False
    form = {
        "secret": cfg.turnstile_secret_key,
        "response": token,
    }
    if remote_ip:
        form["remoteip"] = remote_ip
    data = urllib.parse.urlencode(form).encode("utf-8")
    req = urllib.request.Request(
        cfg.turnstile_verify_url,
        data=data,
        method="POST",
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            payload = json.loads(resp.read().decode("utf-8", "replace"))
    except (urllib.error.URLError, OSError, ValueError) as exc:
        log.error("Turnstile siteverify request failed: %s", exc)
        raise TurnstileError(str(exc)) from exc
    ok = payload.get("success") is True
    if not ok:
        log.info("Turnstile rejected token: %s", payload.get("error-codes"))
    return ok
