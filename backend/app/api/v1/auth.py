from typing import Annotated

from fastapi import APIRouter, Depends, Response, status

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.auth import (
    AuthenticatedUserResponse,
    AuthenticationResponse,
    LoginRequest,
    LogoutRequest,
    RefreshTokenRequest,
)
from app.services.auth_service import AuthService

router = APIRouter(prefix="/api/v1/auth", tags=["auth"])


@router.post("/login", response_model=AuthenticationResponse)
def login(request: LoginRequest, db: DatabaseSession, settings: AppSettings) -> AuthenticationResponse:
    return AuthService(db, settings).login(request.email, request.password)


@router.post("/refresh", response_model=AuthenticationResponse)
def refresh(request: RefreshTokenRequest, db: DatabaseSession, settings: AppSettings) -> AuthenticationResponse:
    return AuthService(db, settings).refresh(request.refresh_token)


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
def logout(
    db: DatabaseSession,
    settings: AppSettings,
    access_token: Annotated[str, Depends(bearer_token)],
    request: LogoutRequest | None = None,
) -> Response:
    refresh_token = request.refresh_token if request else None
    AuthService(db, settings).logout(access_token=access_token, refresh_token=refresh_token)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/me", response_model=AuthenticatedUserResponse)
def me(
    db: DatabaseSession,
    settings: AppSettings,
    access_token: str = Depends(bearer_token),
) -> AuthenticatedUserResponse:
    return AuthService(db, settings).current_user(access_token)
