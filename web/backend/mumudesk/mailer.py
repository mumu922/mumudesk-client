"""Email delivery for verification codes (SMTP, or dev-mode console logging)."""

from __future__ import annotations

import logging
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formataddr

from .config import Config

log = logging.getLogger("mumudesk.mailer")


class MailError(RuntimeError):
    pass


def smtp_configured(cfg: Config) -> bool:
    return bool(cfg.smtp_host)


def send_email(cfg: Config, to_email: str, subject: str, body: str) -> None:
    """Send a plain-text email. In dev mode without SMTP the message is logged."""
    if not smtp_configured(cfg):
        if cfg.dev_mode:
            log.warning("DEV MAIL (SMTP not configured) to=%s subject=%s\n%s", to_email, subject, body)
            return
        raise MailError("SMTP is not configured")

    msg = EmailMessage()
    msg["From"] = formataddr((cfg.site_name, cfg.smtp_from or cfg.smtp_user))
    msg["To"] = to_email
    msg["Subject"] = subject
    msg.set_content(body)

    try:
        if cfg.smtp_ssl:
            context = ssl.create_default_context()
            with smtplib.SMTP_SSL(cfg.smtp_host, cfg.smtp_port, timeout=15, context=context) as smtp:
                if cfg.smtp_user:
                    smtp.login(cfg.smtp_user, cfg.smtp_pass)
                smtp.send_message(msg)
        else:
            with smtplib.SMTP(cfg.smtp_host, cfg.smtp_port, timeout=15) as smtp:
                smtp.ehlo()
                if cfg.smtp_starttls:
                    smtp.starttls(context=ssl.create_default_context())
                    smtp.ehlo()
                if cfg.smtp_user:
                    smtp.login(cfg.smtp_user, cfg.smtp_pass)
                smtp.send_message(msg)
    except (smtplib.SMTPException, OSError) as exc:
        log.error("SMTP send failed to=%s: %s", to_email, exc)
        raise MailError(str(exc)) from exc


def send_register_code(cfg: Config, to_email: str, code: str) -> None:
    minutes = max(1, cfg.email_code_ttl // 60)
    subject = f"【{cfg.site_name}】注册验证码"
    body = (
        f"你好，\n\n"
        f"你正在注册 {cfg.site_name} 账号，本次邮箱验证码为：\n\n"
        f"    {code}\n\n"
        f"验证码 {minutes} 分钟内有效。如果这不是你本人的操作，请忽略本邮件。\n\n"
        f"{cfg.site_name} 账号服务中心 {cfg.public_url}\n"
    )
    send_email(cfg, to_email, subject, body)
