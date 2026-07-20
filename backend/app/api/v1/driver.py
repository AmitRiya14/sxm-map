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
    EndDriverTripRequestDTO,
    StartDriverTripRequestDTO,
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
    return driver_service.start_trip(vehicle_id=request.vehicle_id, route_id=request.route_id)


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
