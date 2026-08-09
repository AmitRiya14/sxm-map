from fastapi import APIRouter, Depends

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.models.passenger_report import PassengerReportCategory, PassengerReportStatus
from app.models.user import AccountStatus
from app.schemas.admin import (
    AdminDriverAccountDTO,
    AdminDriverAccountsResponseDTO,
    AdminDriverAssignmentsUpdateRequestDTO,
    AdminDriverCreateRequestDTO,
    AdminDriverRouteAssignmentCreateRequestDTO,
    AdminDriverRouteAssignmentDTO,
    AdminDriverRouteAssignmentPatchRequestDTO,
    AdminDriverRouteAssignmentsResponseDTO,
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
    AdminDriverContactUpdateRequestDTO,
    AdminDriverDetailDTO,
    AdminRouteRosterResponseDTO,
    AdminRouteChangeReviewRequestDTO,
    AdminRouteChangeRequestDTO,
    AdminRouteIssuePatchRequestDTO,
    AdminRouteIssueDTO,
    AdminRouteWriteRequestDTO,
    AdminRoutePatchRequestDTO,
    AdminRouteDTO,
    AdminRouteGeometryWriteRequestDTO,
    AdminRouteGeometryDTO,
    AdminPickupPointWriteRequestDTO,
    AdminPickupPointPatchRequestDTO,
    AdminPickupPointReviewRequestDTO,
    AdminPickupPointDTO,
    AdminRouteServiceStatusRequestDTO,
    AdminNetworkPublishRequestDTO,
    AdminNetworkVersionDTO,
    AdminNetworkVersionsResponseDTO,
)
from app.schemas.passenger_report import AdminPassengerReportDTO, AdminPassengerReportUpdateDTO, AdminPassengerReportsResponseDTO
from app.services.admin_operations_service import AdminOperationsService
from app.services.admin_network_service import AdminNetworkService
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


def network_admin_service(
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> AdminNetworkService:
    return AdminNetworkService(db, settings, token)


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


@router.get("/drivers/{driver_id}/detail", response_model=AdminDriverDetailDTO)
def driver_detail(
    driver_id: str,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverDetailDTO:
    return service.driver_detail(driver_id)


@router.patch("/drivers/{driver_id}/contact", response_model=AdminDriverAccountDTO)
def update_driver_contact(
    driver_id: str,
    request: AdminDriverContactUpdateRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverAccountDTO:
    result = service.update_driver_contact(driver_id, request)
    service.audit_action("driver.contact", "driver", driver_id, request.preferred_contact_method)
    return result


@router.get("/driver-route-assignments", response_model=AdminDriverRouteAssignmentsResponseDTO)
def driver_route_assignments(
    driver_id: str | None = None,
    route_id: str | None = None,
    include_closed: bool = False,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverRouteAssignmentsResponseDTO:
    return service.driver_route_assignments(driver_id=driver_id, route_id=route_id, include_closed=include_closed)


@router.post("/driver-route-assignments", response_model=AdminDriverRouteAssignmentDTO)
def create_driver_route_assignment(
    request: AdminDriverRouteAssignmentCreateRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverRouteAssignmentDTO:
    result = service.create_driver_route_assignment(request)
    service.audit_action("driver.route_assignment.create", "driver_route_assignment", result.id, f"{result.driver_user_id}:{result.vehicle_id}:{result.route_id}")
    return result


@router.patch("/driver-route-assignments/{assignment_id}", response_model=AdminDriverRouteAssignmentDTO)
def update_driver_route_assignment(
    assignment_id: str,
    request: AdminDriverRouteAssignmentPatchRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminDriverRouteAssignmentDTO:
    result = service.update_driver_route_assignment(assignment_id, request)
    service.audit_action("driver.route_assignment.status", "driver_route_assignment", result.id, result.status)
    return result


@router.get("/route-roster", response_model=AdminRouteRosterResponseDTO)
def route_roster(service: AdminOperationsService = Depends(operations_service)) -> AdminRouteRosterResponseDTO:
    return service.route_roster()


@router.get("/route-change-requests", response_model=list[AdminRouteChangeRequestDTO])
def route_change_requests(
    status: str | None = None,
    service: AdminOperationsService = Depends(operations_service),
) -> list[AdminRouteChangeRequestDTO]:
    return service.route_change_requests(status_filter=status)


@router.patch("/route-change-requests/{request_id}", response_model=AdminRouteChangeRequestDTO)
def review_route_change_request(
    request_id: str,
    request: AdminRouteChangeReviewRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminRouteChangeRequestDTO:
    result = service.review_route_change_request(request_id, request)
    service.audit_action("driver.route_change.review", "driver_route_change_request", request_id, request.status)
    if result.resulting_assignment_id:
        service.audit_action(
            "driver.route_assignment.create",
            "driver_route_assignment",
            result.resulting_assignment_id,
            f"approved route-change request:{request_id}",
        )
    return result


@router.get("/route-issues", response_model=list[AdminRouteIssueDTO])
def route_issues(
    status: str | None = None,
    service: AdminOperationsService = Depends(operations_service),
) -> list[AdminRouteIssueDTO]:
    return service.route_issues(status_filter=status)


@router.patch("/route-issues/{issue_id}", response_model=AdminRouteIssueDTO)
def update_route_issue(
    issue_id: str,
    request: AdminRouteIssuePatchRequestDTO,
    service: AdminOperationsService = Depends(operations_service),
) -> AdminRouteIssueDTO:
    result = service.update_route_issue(issue_id, request)
    service.audit_action("driver.route_issue.update", "driver_route_issue", issue_id, request.status)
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


@router.get("/network/routes", response_model=list[AdminRouteDTO])
def admin_routes(service: AdminNetworkService = Depends(network_admin_service)) -> list[AdminRouteDTO]:
    return service.routes()


@router.post("/network/routes", response_model=AdminRouteDTO)
def create_route(
    request: AdminRouteWriteRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminRouteDTO:
    return service.create_route(request)


@router.patch("/network/routes/{route_id}", response_model=AdminRouteDTO)
def update_route(
    route_id: str,
    request: AdminRoutePatchRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminRouteDTO:
    return service.update_route(route_id, request)


@router.patch("/network/routes/{route_id}/service-status", response_model=AdminRouteDTO)
def update_route_service_status(
    route_id: str,
    request: AdminRouteServiceStatusRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminRouteDTO:
    return service.update_route_service_status(route_id, request)


@router.put("/network/routes/{route_id}/geometry", response_model=AdminRouteGeometryDTO)
def write_route_geometry(
    route_id: str,
    request: AdminRouteGeometryWriteRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminRouteGeometryDTO:
    return service.write_geometry(route_id, request)


@router.get("/network/pickup-points", response_model=list[AdminPickupPointDTO])
def admin_pickup_points(service: AdminNetworkService = Depends(network_admin_service)) -> list[AdminPickupPointDTO]:
    return service.pickup_points()


@router.post("/network/pickup-points", response_model=AdminPickupPointDTO)
def create_pickup_point(
    request: AdminPickupPointWriteRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminPickupPointDTO:
    return service.create_pickup_point(request)


@router.patch("/network/pickup-points/{pickup_id}", response_model=AdminPickupPointDTO)
def update_pickup_point(
    pickup_id: str,
    request: AdminPickupPointPatchRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminPickupPointDTO:
    return service.update_pickup_point(pickup_id, request)


@router.post("/network/pickup-points/{pickup_id}/review", response_model=AdminPickupPointDTO)
def review_pickup_point(
    pickup_id: str,
    request: AdminPickupPointReviewRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminPickupPointDTO:
    return service.review_pickup_point(pickup_id, request)


@router.get("/network/versions", response_model=AdminNetworkVersionsResponseDTO)
def network_versions(
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminNetworkVersionsResponseDTO:
    return service.versions()


@router.post("/network/versions/publish", response_model=AdminNetworkVersionDTO)
def publish_network_version(
    request: AdminNetworkPublishRequestDTO,
    service: AdminNetworkService = Depends(network_admin_service),
) -> AdminNetworkVersionDTO:
    return service.publish(request)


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
