from fastapi import APIRouter, Depends

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.models.passenger_report import PassengerReportCategory, PassengerReportStatus
from app.schemas.admin import AdminOperationsSummaryDTO, AdminTripsResponseDTO, ExpireStaleTripResponseDTO
from app.schemas.passenger_report import AdminPassengerReportDTO, AdminPassengerReportUpdateDTO, AdminPassengerReportsResponseDTO
from app.services.admin_operations_service import AdminOperationsService
from app.services.passenger_report_service import AdminPassengerReportService

router = APIRouter(prefix="/api/v1/admin", tags=["admin"])


def operations_service(
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> AdminOperationsService:
    return AdminOperationsService(db, settings, token)


def report_service(
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> AdminPassengerReportService:
    return AdminPassengerReportService(db, settings, token)


@router.get("/operations/summary", response_model=AdminOperationsSummaryDTO)
def operations_summary(service: AdminOperationsService = Depends(operations_service)) -> AdminOperationsSummaryDTO:
    return service.summary()


@router.post("/operations/stale-trips/{trip_id}/expire", response_model=ExpireStaleTripResponseDTO)
def expire_stale_trip(
    trip_id: str,
    service: AdminOperationsService = Depends(operations_service),
) -> ExpireStaleTripResponseDTO:
    return service.expire_stale_trip(trip_id)


@router.get("/operations/trips", response_model=AdminTripsResponseDTO)
def operations_trips(
    service: AdminOperationsService = Depends(operations_service),
    status: str | None = None,
    vehicle_id: str | None = None,
    route_id: str | None = None,
) -> AdminTripsResponseDTO:
    return service.trips(status_filter=status, vehicle_id=vehicle_id, route_id=route_id)


@router.get("/passenger-reports", response_model=AdminPassengerReportsResponseDTO)
def passenger_reports(
    service: AdminPassengerReportService = Depends(report_service),
    status: PassengerReportStatus | None = None,
    category: PassengerReportCategory | None = None,
    route_id: str | None = None,
) -> AdminPassengerReportsResponseDTO:
    return service.reports(status_filter=status, category=category, route_id=route_id)


@router.get("/passenger-reports/{report_id}", response_model=AdminPassengerReportDTO)
def passenger_report(
    report_id: str,
    service: AdminPassengerReportService = Depends(report_service),
) -> AdminPassengerReportDTO:
    return service.report(report_id)


@router.patch("/passenger-reports/{report_id}", response_model=AdminPassengerReportDTO)
def update_passenger_report(
    report_id: str,
    request: AdminPassengerReportUpdateDTO,
    service: AdminPassengerReportService = Depends(report_service),
) -> AdminPassengerReportDTO:
    return service.update(report_id, request)
