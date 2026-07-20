from fastapi import APIRouter, Depends, Header, Request

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.passenger_report import PassengerReportCreateDTO, PassengerReportHistoryResponseDTO, PassengerReportSubmissionResponseDTO
from app.services.auth_service import AuthService
from app.services.passenger_report_service import PassengerReportService

router = APIRouter(prefix="/api/v1/passenger-reports", tags=["passenger-reports"])


@router.post("", response_model=PassengerReportSubmissionResponseDTO)
def submit_passenger_report(
    request: PassengerReportCreateDTO,
    http_request: Request,
    db: DatabaseSession,
    settings: AppSettings,
    authorization: str | None = Header(default=None),
) -> PassengerReportSubmissionResponseDTO:
    client_host = http_request.client.host if http_request.client else "unknown"
    user_id = None
    if authorization:
        scheme, _, token = authorization.partition(" ")
        if scheme.lower() == "bearer" and token:
            user_id = AuthService(db, settings).current_user(token).id
    return PassengerReportService(db, settings).submit(request, client_host, user_id=user_id)


@router.get("/mine", response_model=PassengerReportHistoryResponseDTO)
def passenger_report_history(
    db: DatabaseSession,
    settings: AppSettings,
    access_token: str = Depends(bearer_token),
) -> PassengerReportHistoryResponseDTO:
    user = AuthService(db, settings).current_user(access_token)
    return PassengerReportService(db, settings).history(user.id)
