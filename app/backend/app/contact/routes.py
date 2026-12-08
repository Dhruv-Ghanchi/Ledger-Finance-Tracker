from fastapi import APIRouter, Depends, HTTPException, Request, Form, File, UploadFile
from pydantic import BaseModel, EmailStr
from typing import Optional, List
from datetime import datetime, timezone
from html import escape
import uuid
from app.core.models import ContactRecord
from app.auth.firebase import get_current_user, CurrentUser
from app.core.db import db
from app.core.email import send_email
from app.core.config import settings
import logging

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/contact", tags=["contact"])

# Simple in-memory rate limiting (for production, use Redis)
rate_limit_store = {}

RATE_LIMIT_WINDOW = 3600  # 1 hour
RATE_LIMIT_MAX_REQUESTS = 5  # 5 requests per hour per IP

class ContactRequest(BaseModel):
    name: str
    email: EmailStr
    message: str

MAX_FILE_SIZE = 5 * 1024 * 1024 # 5MB per file
MAX_FILES = 3
MAX_NAME_LEN = 100
MAX_MESSAGE_LEN = 5000

def check_rate_limit(ip: str) -> bool:
    now = datetime.now(timezone.utc).timestamp()
    if ip not in rate_limit_store:
        rate_limit_store[ip] = []
    
    # Clean old entries
    rate_limit_store[ip] = [ts for ts in rate_limit_store[ip] if now - ts < RATE_LIMIT_WINDOW]
    
    if len(rate_limit_store[ip]) >= RATE_LIMIT_MAX_REQUESTS:
        return False
    
    rate_limit_store[ip].append(now)
    return True

@router.post("")
async def submit_contact(
    request: Request,
    name: str = Form(...),
    email: EmailStr = Form(...),
    message: str = Form(...),
    files: Optional[List[UploadFile]] = File(None)
):
    # Get client IP
    client_ip = request.client.host if request.client else "unknown"
    forwarded_for = request.headers.get("X-Forwarded-For")
    if forwarded_for:
        # Our own reverse proxy (Caddy) appends the real peer address as the LAST
        # hop; the first hop is whatever the client claimed and is spoofable.
        client_ip = forwarded_for.split(",")[-1].strip() or client_ip

    name = name.strip()
    message = message.strip()
    if not name or len(name) > MAX_NAME_LEN:
        raise HTTPException(status_code=400, detail=f"Name must be 1-{MAX_NAME_LEN} characters")
    if not message or len(message) > MAX_MESSAGE_LEN:
        raise HTTPException(status_code=400, detail=f"Message must be 1-{MAX_MESSAGE_LEN} characters")
    real_files = [f for f in (files or []) if f.filename]
    if len(real_files) > MAX_FILES:
        raise HTTPException(status_code=400, detail=f"Attach at most {MAX_FILES} files")
    
    # Check rate limit
    if not check_rate_limit(client_ip):
        raise HTTPException(
            status_code=429,
            detail="Too many requests. Please try again later."
        )
    
    # Store contact submission
    async with db.session() as session:
        session.add(
            ContactRecord(
                id=str(uuid.uuid4()),
                name=name,
                email=str(email),
                message=message,
                ip=client_ip,
                created_at=datetime.now(timezone.utc),
                status="new",
            )
        )
        await session.commit()
    
    logger.info(f"Contact form submitted by {email} from IP {client_ip}")
    
    # Process attachments
    attachments = []
    if real_files:
        for f in real_files:
            if f.filename: # Ignore empty file inputs
                # Read at most one byte past the limit so huge uploads are not buffered whole
                content = await f.read(MAX_FILE_SIZE + 1)
                if len(content) > MAX_FILE_SIZE:
                    raise HTTPException(status_code=400, detail=f"File {f.filename} exceeds 5MB limit")
                if len(content) > 0:
                    attachments.append((f.filename, content, f.content_type or "application/octet-stream"))
    
    # Notify the site owner by email
    subject = f"New contact message from {name}"
    plain_body = (
        f"New contact form submission on the Ledger landing page.\n\n"
        f"Name: {name}\n"
        f"Email: {email}\n\n"
        f"Message:\n{message}\n"
    )
    html_body = (
        "<h3>New contact form submission on the Ledger landing page</h3>"
        f"<p><strong>Name:</strong> {escape(name)}</p>"
        f"<p><strong>Email:</strong> <a href=\"mailto:{escape(str(email), quote=True)}\">{escape(str(email))}</a></p>"
        f"<p><strong>Message:</strong></p>"
        f"<blockquote>{escape(message)}</blockquote>"
    )
    email_sent = await send_email(subject, settings.CONTACT_EMAIL_TO, plain_body, html_body, attachments=attachments)
    
    return {"ok": True, "message": "Message sent successfully", "email_sent": email_sent}