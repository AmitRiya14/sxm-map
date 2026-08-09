from typing import Annotated

from fastapi import APIRouter, Depends, Response, status

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.auth import (
    AuthenticatedUserResponse,
    AuthenticationResponse,
    AccountSessionsResponse,
    AccountDeleteRequest,
    LoginRequest,
    LogoutRequest,
    PasswordResetAcceptedResponse,
    PasswordResetConfirmRequest,
    PasswordResetRequest,
    PasswordChangeRequest,
    RefreshTokenRequest,
)
from app.services.auth_service import AuthService

router = APIRouter(prefix="/api/v1/auth", tags=["auth"])


@router.post("/login", response_model=AuthenticationResponse)
def login(request: LoginRequest, db: DatabaseSession, settings: AppSettings) -> AuthenticationResponse:
    return AuthService(db, settings).login(request.email, request.password, request.device_name)


@router.post("/refresh", response_model=AuthenticationResponse)
def refresh(request: RefreshTokenRequest, db: DatabaseSession, settings: AppSettings) -> AuthenticationResponse:
    return AuthService(db, settings).refresh(request.refresh_token)


@router.post("/password-reset/request", response_model=PasswordResetAcceptedResponse)
def request_password_reset(
    request: PasswordResetRequest,
    db: DatabaseSession,
    settings: AppSettings,
) -> PasswordResetAcceptedResponse:
    reset_token = AuthService(db, settings).request_password_reset(request.email)
    development_reset_token = (
        reset_token
        if settings.environment in {"development", "test"}
        and settings.password_reset_delivery_provider == "local_capture"
        else None
    )
    return PasswordResetAcceptedResponse(
        message="If an eligible account exists, password-reset instructions will be sent.",
        development_reset_token=development_reset_token,
    )


@router.post("/password-reset/confirm", response_model=PasswordResetAcceptedResponse)
def confirm_password_reset(
    request: PasswordResetConfirmRequest,
    db: DatabaseSession,
    settings: AppSettings,
) -> PasswordResetAcceptedResponse:
    AuthService(db, settings).reset_password(request.token, request.new_password)
    return PasswordResetAcceptedResponse(message="Password updated. Sign in with your new password.")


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


@router.post("/password/change", status_code=status.HTTP_204_NO_CONTENT)
def change_password(request: PasswordChangeRequest, db: DatabaseSession, settings: AppSettings, access_token: str = Depends(bearer_token)) -> Response:
    AuthService(db, settings).change_password(access_token, request.current_password, request.new_password)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/sessions", response_model=AccountSessionsResponse)
def sessions(db: DatabaseSession, settings: AppSettings, access_token: str = Depends(bearer_token)) -> AccountSessionsResponse:
    return AuthService(db, settings).sessions(access_token)


@router.delete("/sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
def revoke_session(session_id: str, db: DatabaseSession, settings: AppSettings, access_token: str = Depends(bearer_token)) -> Response:
    AuthService(db, settings).revoke_session(access_token, session_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.delete("/account", status_code=status.HTTP_204_NO_CONTENT)
def delete_account(request: AccountDeleteRequest, db: DatabaseSession, settings: AppSettings, access_token: str = Depends(bearer_token)) -> Response:
    AuthService(db, settings).delete_account(access_token, request.password)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
