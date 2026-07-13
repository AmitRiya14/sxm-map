from datetime import datetime, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.refresh_token import RefreshToken
from app.models.user import AccountStatus, User, UserRole
from app.schemas.auth import AuthenticatedUserResponse, AuthenticationResponse, UserClaimsResponse
from app.services.password_service import PasswordService
from app.services.token_service import TokenService


class AuthService:
    def __init__(self, db: Session, settings: Settings) -> None:
        self.db = db
        self.settings = settings
        self.password_service = PasswordService()
        self.token_service = TokenService(settings)

    def login(self, email: str, password: str) -> AuthenticationResponse:
        user = self._find_user_by_email(email)
        if user is None or not self.password_service.verify_password(password, user.password_hash):
            raise self._invalid_credentials()
        self._ensure_user_can_authenticate(user)

        if self.password_service.needs_rehash(user.password_hash):
            user.password_hash = self.password_service.hash_password(password)

        user.mark_logged_in()
        response = self._issue_session(user)
        self.db.commit()
        return response

    def refresh(self, refresh_token: str) -> AuthenticationResponse:
        token_hash = self.token_service.hash_refresh_token(refresh_token)
        stored_token = self.db.scalar(select(RefreshToken).where(RefreshToken.token_hash == token_hash))
        if stored_token is None:
            raise self._unauthorized("Invalid refresh token.")

        now = datetime.now(timezone.utc)
        if stored_token.revoked_at is not None:
            raise self._unauthorized("Invalid refresh token.")
        if self._is_expired(stored_token.expires_at, now):
            stored_token.revoked_at = now
            self.db.commit()
            raise self._unauthorized("Expired refresh token.")

        user = stored_token.user
        self._ensure_user_can_authenticate(user)

        stored_token.revoked_at = now
        response = self._issue_session(user)
        replacement_hash = self.token_service.hash_refresh_token(response.refresh_token)
        replacement = self.db.scalar(select(RefreshToken).where(RefreshToken.token_hash == replacement_hash))
        if replacement is not None:
            stored_token.replaced_by_token_id = replacement.id
        self.db.commit()
        return response

    def logout(self, access_token: str | None = None, refresh_token: str | None = None) -> None:
        if refresh_token:
            token_hash = self.token_service.hash_refresh_token(refresh_token)
            stored_token = self.db.scalar(select(RefreshToken).where(RefreshToken.token_hash == token_hash))
            if stored_token is not None and stored_token.revoked_at is None:
                stored_token.revoked_at = datetime.now(timezone.utc)
                self.db.commit()
            return

        if access_token:
            try:
                payload = self.token_service.decode_access_token(access_token)
            except InvalidTokenError:
                return
            user_id = payload.get("sub")
            if isinstance(user_id, str):
                active_tokens = self.db.scalars(
                    select(RefreshToken).where(
                        RefreshToken.user_id == user_id,
                        RefreshToken.revoked_at.is_(None),
                    )
                ).all()
                now = datetime.now(timezone.utc)
                for token in active_tokens:
                    token.revoked_at = now
                self.db.commit()

    def current_user(self, access_token: str) -> AuthenticatedUserResponse:
        try:
            payload = self.token_service.decode_access_token(access_token)
        except InvalidTokenError:
            raise self._unauthorized("Unauthorized.")

        user_id = payload.get("sub")
        role = payload.get("role")
        if not isinstance(user_id, str) or role not in {item.value for item in UserRole}:
            raise self._unauthorized("Unauthorized.")

        user = self.db.get(User, user_id)
        if user is None:
            raise self._unauthorized("Unauthorized.")
        self._ensure_user_can_authenticate(user)
        return self._user_response(user)

    def _issue_session(self, user: User) -> AuthenticationResponse:
        access_token, expires_at = self.token_service.create_access_token(user)
        raw_refresh_token, refresh_hash, issued_at, refresh_expires_at = self.token_service.create_refresh_token()
        self.db.add(
            RefreshToken(
                user_id=user.id,
                token_hash=refresh_hash,
                issued_at=issued_at,
                expires_at=refresh_expires_at,
            )
        )
        self.db.flush()
        return AuthenticationResponse(
            access_token=access_token,
            refresh_token=raw_refresh_token,
            expires_in=self.settings.access_token_lifetime_seconds,
            user=self._user_response(user, issued_at=issued_at, expires_at=expires_at),
        )

    def _user_response(
        self,
        user: User,
        issued_at: datetime | None = None,
        expires_at: datetime | None = None,
    ) -> AuthenticatedUserResponse:
        role = user.role.value
        if role not in {item.value for item in UserRole}:
            raise self._unauthorized("Unauthorized.")
        return AuthenticatedUserResponse(
            id=user.id,
            display_name=user.display_name,
            email=user.email,
            claims=UserClaimsResponse(
                role=role,
                permissions=self._permissions_for_role(user.role),
                account_status=user.account_status.value,
                assigned_driver_id=user.assigned_driver_id,
                assigned_vehicle_ids=user.assigned_vehicle_id_list,
                issued_at=issued_at,
                expires_at=expires_at,
            ),
        )

    def _find_user_by_email(self, email: str) -> User | None:
        return self.db.scalar(select(User).where(User.email == email.strip().lower()))

    def _is_expired(self, expires_at: datetime, now: datetime) -> bool:
        if expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        return expires_at <= now

    def _ensure_user_can_authenticate(self, user: User) -> None:
        if not user.is_active or user.account_status != AccountStatus.active:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Account is disabled.")
        if user.role not in set(UserRole):
            raise self._unauthorized("Unauthorized.")

    def _permissions_for_role(self, role: UserRole) -> list[str]:
        if role == UserRole.passenger:
            return ["passenger:view"]
        if role == UserRole.driver:
            return ["driver:trip-demo"]
        if role == UserRole.admin:
            return ["admin:local-demo"]
        return []

    def _invalid_credentials(self) -> HTTPException:
        return HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid email or password.")

    def _unauthorized(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=detail)
