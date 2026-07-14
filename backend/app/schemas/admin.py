from datetime import datetime

from pydantic import BaseModel


class AdminOperationsSummaryDTO(BaseModel):
    server_time: datetime
    database_reachable: bool
    active_trip_count: int
    live_vehicle_count: int
    stale_trip_count: int
    vehicles_missing_recent_updates_count: int
    location_events_recent_count: int
    fleet_last_location_at: datetime | None
    active_route_count: int
    active_vehicle_count: int


class ExpireStaleTripResponseDTO(BaseModel):
    trip_id: str
    expired: bool
    reason: str
