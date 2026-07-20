from fastapi import APIRouter, Depends

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.models.passenger_report import PassengerReportCategory, PassengerReportStatus
from app.models.user import AccountStatus
from app.schemas.admin import (
    AdminDriverAccountDTO,
    AdminDriverAccountsResponseDTO,
    AdminDriverAssignmentsUpdateRequestDTO,
    AdminDriverCreateRequestDTO,
    AdminDriverStatusUpdateRequestDTO,
    AdminFleetResponseDTO,
    AdminOperationsSummaryDTO,
    AdminOperationalStatisticsDTO,
    AdminTripsResponseDTO,
    ExpireStaleTripResponseDTO,
    AdminVehicleDTO,
    AdminVehiclesResponseDTO,
    AdminVehicleWriteRequestDTO,
    AdminVehiclePatchRequestDTO,
    AdminAuditLogsResponseDTO,
)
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


@router.get("/operations/fleet", response_model=AdminFleetResponseDTO)
def operations_fleet(service: AdminOperationsService = Depends(operations_service)) -> AdminFleetResponseDTO:
    return service.fleet()


@router.get("/operations/statistics", response_model=AdminOperationalStatisticsDTO)
def operations_statistics(service: AdminOperationsService = Depends(operations_service)) -> AdminOperationalStatisticsDTO:
    return service.operational_statistics()

@router.get("/audit-logs", response_model=AdminAuditLogsResponseDTO)
def audit_logs(service: AdminOperationsService = Depends(operations_service)) -> AdminAuditLogsResponseDTO:
    return service.audit_logs()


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


@router.get("/drivers", response_model=AdminDriverAccountsResponseDTO)
def driver_accounts(
    service: AdminOperationsService = Depends(operations_service),
    status: AccountStatus | None = None,
) -> AdminDriverAccountsResponseDTO:
    return service.driver_accounts(status_filter=status)


@router.post("/drivers", response_model=AdminDriverAccountDTO)
def create_driver(
    request: AdminDriverCreateRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverAccountDTO:
    result = service.create_driver(request)
    service.audit_action("driver.create", "driver", result.id, result.email)
    return result


@router.patch("/drivers/{driver_id}/status", response_model=AdminDriverAccountDTO)
def update_driver_status(
    driver_id: str,
    request: AdminDriverStatusUpdateRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverAccountDTO:
    result = service.update_driver_status(driver_id, AccountStatus(request.account_status))
    service.audit_action("driver.status", "driver", driver_id, request.account_status)
    return result


@router.patch("/drivers/{driver_id}/assignments", response_model=AdminDriverAccountDTO)
def update_driver_assignments(
    driver_id: str,
    request: AdminDriverAssignmentsUpdateRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverAccountDTO:
    result = service.update_driver_assignments(driver_id, request.assigned_vehicle_ids)
    service.audit_action("driver.assignments", "driver", driver_id, ",".join(request.assigned_vehicle_ids))
    return result


@router.get("/vehicles", response_model=AdminVehiclesResponseDTO)
def vehicles(service: AdminOperationsService = Depends(operations_service)) -> AdminVehiclesResponseDTO:
    return service.vehicles()


@router.post("/vehicles", response_model=AdminVehicleDTO)
def create_vehicle(
    request: AdminVehicleWriteRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminVehicleDTO:
    result = service.create_vehicle(request)
    service.audit_action("vehicle.create", "vehicle", result.id, result.vehicle_code)
    return result


@router.patch("/vehicles/{vehicle_id}", response_model=AdminVehicleDTO)
def update_vehicle(
    vehicle_id: str,
    request: AdminVehiclePatchRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminVehicleDTO:
    result = service.update_vehicle(vehicle_id, request)
    service.audit_action("vehicle.update", "vehicle", vehicle_id, "assignment/status updated")
    return result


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
