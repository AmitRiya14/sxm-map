from fastapi import APIRouter, Depends, Query

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.driver import (
    ActiveDriverTripResponseDTO,
    DriverLocationUploadRequestDTO,
    DriverLocationUploadResponseDTO,
    DriverOperationalStatusUpdateRequestDTO,
    DriverRouteDTO,
    DriverTripHistoryResponseDTO,
    DriverTripDTO,
    DriverVehicleDTO,
    DriverAssignmentDTO,
    PauseDriverTripRequestDTO,
    EndDriverTripRequestDTO,
    StartDriverTripRequestDTO,
    DriverAssignmentAcknowledgementRequestDTO,
    DriverPreTripCheckRequestDTO,
    DriverPreTripCheckDTO,
    DriverRouteChangeRequestCreateDTO,
    DriverRouteChangeRequestDTO,
    DriverRouteIssueCreateDTO,
    DriverRouteIssueDTO,
)
from app.services.driver_service import DriverService

router = APIRouter(prefix="/api/v1/driver", tags=["driver"])


def service(db: DatabaseSession, settings: AppSettings, token: str = Depends(bearer_token)) -> DriverService:
    return DriverService(db, settings, token)


@router.get("/vehicles", response_model=list[DriverVehicleDTO])
def vehicles(driver_service: DriverService = Depends(service)) -> list[DriverVehicleDTO]:
    return driver_service.vehicles()


@router.get("/routes", response_model=list[DriverRouteDTO])
def routes(driver_service: DriverService = Depends(service)) -> list[DriverRouteDTO]:
    return driver_service.routes()


@router.get("/assignments/current", response_model=list[DriverAssignmentDTO])
def current_assignments(driver_service: DriverService = Depends(service)) -> list[DriverAssignmentDTO]:
    return driver_service.current_assignments()


@router.post("/assignments/{assignment_id}/acknowledge", response_model=DriverAssignmentDTO)
def acknowledge_assignment(
    assignment_id: str,
    request: DriverAssignmentAcknowledgementRequestDTO,
    driver_service: DriverService = Depends(service),
) -> DriverAssignmentDTO:
    return driver_service.acknowledge_assignment(assignment_id, request.checks())


@router.post("/assignments/{assignment_id}/pre-trip-check", response_model=DriverPreTripCheckDTO)
def complete_pre_trip_check(
    assignment_id: str,
    request: DriverPreTripCheckRequestDTO,
    driver_service: DriverService = Depends(service),
) -> DriverPreTripCheckDTO:
    return driver_service.complete_pre_trip_check(assignment_id, request)


@router.get("/assignments/{assignment_id}/pre-trip-check", response_model=DriverPreTripCheckDTO | None)
def latest_pre_trip_check(
    assignment_id: str,
    driver_service: DriverService = Depends(service),
) -> DriverPreTripCheckDTO | None:
    return driver_service.latest_pre_trip_check(assignment_id)


@router.get("/active-trip", response_model=ActiveDriverTripResponseDTO)
def active_trip(driver_service: DriverService = Depends(service)) -> ActiveDriverTripResponseDTO:
    return ActiveDriverTripResponseDTO(trip=driver_service.active_trip())


@router.get("/trips/history", response_model=DriverTripHistoryResponseDTO)
def trip_history(
    limit: int = Query(default=20, ge=1, le=100),
    driver_service: DriverService = Depends(service),
) -> DriverTripHistoryResponseDTO:
    return driver_service.trip_history(limit=limit)


@router.post("/trips/start", response_model=DriverTripDTO)
def start_trip(request: StartDriverTripRequestDTO, driver_service: DriverService = Depends(service)) -> DriverTripDTO:
    return driver_service.start_trip(assignment_id=request.assignment_id)


@router.post("/trips/{trip_id}/pause", response_model=DriverTripDTO)
def pause_trip(trip_id: str, request: PauseDriverTripRequestDTO, driver_service: DriverService = Depends(service)) -> DriverTripDTO:
    return driver_service.pause_trip(trip_id=trip_id, reason=request.reason)


@router.post("/trips/{trip_id}/resume", response_model=DriverTripDTO)
def resume_trip(trip_id: str, driver_service: DriverService = Depends(service)) -> DriverTripDTO:
    return driver_service.resume_trip(trip_id=trip_id)


@router.post("/trips/{trip_id}/locations", response_model=DriverLocationUploadResponseDTO)
def upload_locations(
    trip_id: str,
    request: DriverLocationUploadRequestDTO,
    driver_service: DriverService = Depends(service),
) -> DriverLocationUploadResponseDTO:
    return driver_service.upload_locations(trip_id=trip_id, events=request.events)


@router.post("/trips/{trip_id}/end", response_model=DriverTripDTO)
def end_trip(
    trip_id: str,
    request: EndDriverTripRequestDTO | None = None,
    driver_service: DriverService = Depends(service),
) -> DriverTripDTO:
    return driver_service.end_trip(trip_id=trip_id, final_location=request.final_location if request else None)


@router.patch("/trips/{trip_id}/operational-status", response_model=DriverTripDTO)
def update_operational_status(
    trip_id: str,
    request: DriverOperationalStatusUpdateRequestDTO,
    driver_service: DriverService = Depends(service),
) -> DriverTripDTO:
    return driver_service.update_operational_status(trip_id=trip_id, request=request)


@router.get("/route-change-requests", response_model=list[DriverRouteChangeRequestDTO])
def route_change_requests(driver_service: DriverService = Depends(service)) -> list[DriverRouteChangeRequestDTO]:
    return driver_service.route_change_requests()


@router.post("/route-change-requests", response_model=DriverRouteChangeRequestDTO)
def create_route_change_request(
    request: DriverRouteChangeRequestCreateDTO,
    driver_service: DriverService = Depends(service),
) -> DriverRouteChangeRequestDTO:
    return driver_service.create_route_change_request(request)


@router.post("/route-issues", response_model=DriverRouteIssueDTO)
def report_route_issue(
    request: DriverRouteIssueCreateDTO,
    driver_service: DriverService = Depends(service),
) -> DriverRouteIssueDTO:
    return driver_service.report_route_issue(request)
