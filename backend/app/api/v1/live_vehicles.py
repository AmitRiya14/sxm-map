from fastapi import APIRouter, Depends

from app.dependencies import AppSettings, DatabaseSession
from app.schemas.live_vehicle import LiveVehiclesResponseDTO
from app.services.live_vehicle_service import LiveVehicleService

router = APIRouter(prefix="/api/v1", tags=["live-vehicles"])


def service(db: DatabaseSession, settings: AppSettings) -> LiveVehicleService:
    return LiveVehicleService(db, settings)


@router.get("/live-vehicles", response_model=LiveVehiclesResponseDTO)
def live_vehicles(live_vehicle_service: LiveVehicleService = Depends(service)) -> LiveVehiclesResponseDTO:
    return live_vehicle_service.live_vehicles()
