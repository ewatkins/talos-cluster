#!/usr/bin/env python3
"""Send an HTML email over SMTP with implicit TLS (port 465).

Usage: send-email.py SUBJECT_FILE HTML_FILE

Reads SMTP_HOST, SMTP_USERNAME, SMTP_PASSWORD, MAIL_FROM and MAIL_TO from the
environment.
"""

import os
import re
import smtplib
import ssl
import sys
from email.message import EmailMessage
from email.utils import formatdate, make_msgid, parseaddr
from html import unescape
from pathlib import Path


def main(subject_file, html_file):
    names = ("SMTP_HOST", "SMTP_USERNAME", "SMTP_PASSWORD", "MAIL_FROM", "MAIL_TO")
    missing = [name for name in names if not os.environ.get(name)]
    if missing:
        sys.exit(f"Not set: {', '.join(missing)}")
    host, username, password, sender, recipient = (os.environ[name] for name in names)

    html = Path(html_file).read_text()
    text = re.sub(r'<a href="([^"]+)">([^<]+)</a>', r"\2: \1", html)
    text = re.sub(r"</(h2|tr|table|p)>", "\n", text.replace("</td><td", "</td>  <td"))

    message = EmailMessage()
    message["Subject"] = Path(subject_file).read_text().strip()
    message["From"] = sender
    message["To"] = recipient
    message["Date"] = formatdate()
    message["Message-ID"] = make_msgid(domain=parseaddr(sender)[1].split("@")[1])
    message.set_content(unescape(re.sub(r"<[^>]+>", "", text)).strip() + "\n")
    message.add_alternative(html, subtype="html")

    with smtplib.SMTP_SSL(host, 465, timeout=30, context=ssl.create_default_context()) as smtp:
        smtp.login(username, password)
        smtp.send_message(message)
    print("Sent")


if __name__ == "__main__":
    main(*sys.argv[1:])
