import hashlib
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any

import jwt
from jwt import InvalidTokenError

from app.config import Settings
from app.models.user import User


class TokenService:
    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    def create_access_token(self, user: User) -> tuple[str, datetime]:
        issued_at = datetime.now(timezone.utc)
        expires_at = issued_at + timedelta(seconds=self.settings.access_token_lifetime_seconds)
        payload: dict[str, Any] = {
            "sub": user.id,
            "role": user.role.value,
            "iat": int(issued_at.timestamp()),
            "exp": int(expires_at.timestamp()),
            "typ": "access",
        }
        token = jwt.encode(payload, self.settings.jwt_secret, algorithm=self.settings.jwt_algorithm)
        return token, expires_at

    def decode_access_token(self, token: str) -> dict[str, Any]:
        payload = jwt.decode(token, self.settings.jwt_secret, algorithms=[self.settings.jwt_algorithm])
        if payload.get("typ") != "access":
            raise InvalidTokenError("Invalid token type.")
        return payload

    def create_refresh_token(self) -> tuple[str, str, datetime, datetime]:
        raw_token = secrets.token_urlsafe(48)
        issued_at = datetime.now(timezone.utc)
        expires_at = issued_at + timedelta(seconds=self.settings.refresh_token_lifetime_seconds)
        return raw_token, self.hash_refresh_token(raw_token), issued_at, expires_at

    def hash_refresh_token(self, token: str) -> str:
        return hashlib.sha256(token.encode("utf-8")).hexdigest()
