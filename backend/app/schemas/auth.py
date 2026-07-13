from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


class LoginRequest(BaseModel):
    email: str = Field(min_length=3, max_length=320)
    password: str = Field(min_length=1)


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(min_length=1)


class LogoutRequest(BaseModel):
    refresh_token: str | None = None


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
