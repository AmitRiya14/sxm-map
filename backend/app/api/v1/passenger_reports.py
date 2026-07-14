from fastapi import APIRouter, Request

from app.dependencies import AppSettings, DatabaseSession
from app.schemas.passenger_report import PassengerReportCreateDTO, PassengerReportSubmissionResponseDTO
from app.services.passenger_report_service import PassengerReportService

router = APIRouter(prefix="/api/v1/passenger-reports", tags=["passenger-reports"])


@router.post("", response_model=PassengerReportSubmissionResponseDTO)
def submit_passenger_report(
    request: PassengerReportCreateDTO,
    http_request: Request,
    db: DatabaseSession,
    settings: AppSettings,
) -> PassengerReportSubmissionResponseDTO:
    client_host = http_request.client.host if http_request.client else "unknown"
    return PassengerReportService(db, settings).submit(request, client_host)
