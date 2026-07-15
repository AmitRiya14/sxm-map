from datetime import datetime

from pydantic import BaseModel


class LiveVehicleDTO(BaseModel):
    vehicle_id: str
    vehicle_code: str
    display_name: str
    route_id: str
    latitude: float
    longitude: float
    heading: float | None = None
    speed_mps: float | None = None
    location_timestamp: datetime
    server_received_at: datetime
    trip_id: str
    status: str
    freshness: str
    operational_status: str = "in_service"
    passenger_note: str | None = None
    operational_status_updated_at: datetime | None = None


class LiveVehiclesResponseDTO(BaseModel):
    vehicles: list[LiveVehicleDTO]
