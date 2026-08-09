from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field, field_validator


class LoginRequest(BaseModel):
    email: str = Field(min_length=3, max_length=320)
    password: str = Field(min_length=1)
    device_name: str | None = Field(default=None, max_length=160)


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(min_length=1)


class LogoutRequest(BaseModel):
    refresh_token: str | None = None


class PasswordResetRequest(BaseModel):
    email: str = Field(min_length=3, max_length=320)


class PasswordResetConfirmRequest(BaseModel):
    token: str = Field(min_length=32, max_length=512)
    new_password: str = Field(min_length=12, max_length=256)

    @field_validator("new_password")
    @classmethod
    def validate_password(cls, value: str) -> str:
        if not any(character.isupper() for character in value):
            raise ValueError("Password must include an uppercase letter.")
        if not any(character.islower() for character in value):
            raise ValueError("Password must include a lowercase letter.")
        if not any(character.isdigit() for character in value):
            raise ValueError("Password must include a number.")
        return value


class PasswordResetAcceptedResponse(BaseModel):
    message: str
    development_reset_token: str | None = None


class PasswordChangeRequest(BaseModel):
    current_password: str = Field(min_length=1, max_length=256)
    new_password: str = Field(min_length=12, max_length=256)

    @field_validator("new_password")
    @classmethod
    def validate_password(cls, value: str) -> str:
        if not any(character.isupper() for character in value) or not any(character.islower() for character in value) or not any(character.isdigit() for character in value):
            raise ValueError("Password must include uppercase, lowercase, and a number.")
        return value


class AccountDeleteRequest(BaseModel):
    password: str = Field(min_length=1, max_length=256)


class AccountSessionResponse(BaseModel):
    id: str
    device_name: str
    issued_at: datetime
    expires_at: datetime


class AccountSessionsResponse(BaseModel):
    sessions: list[AccountSessionResponse]


class UserClaimsResponse(BaseModel):
    role: str
    permissions: list[str] = []
    account_status: str
    assigned_driver_id: str | None = None
    assigned_vehicle_ids: list[str] = []
    issued_at: datetime | None = None
    expires_at: datetime | None = None


class AuthenticatedUserResponse(BaseModel):
    id: str
    display_name: str
    email: str
    claims: UserClaimsResponse


class AuthenticationResponse(BaseModel):
    access_token: str
    refresh_token: str
    expires_in: int
    user: AuthenticatedUserResponse


class ErrorResponse(BaseModel):
    detail: str


class HealthResponse(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: str
