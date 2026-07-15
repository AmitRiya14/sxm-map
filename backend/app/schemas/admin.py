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


class AdminTripSummaryDTO(BaseModel):
    trip_id: str
    vehicle_id: str
    vehicle_code: str
    route_id: str
    route_display_name: str
    status: str
    freshness_status: str
    started_at: datetime
    ended_at: datetime | None
    last_location_at: datetime | None
    server_last_received_at: datetime | None
    location_age_seconds: int | None
    visible_to_passengers: bool
    expiration_allowed: bool
    driver_display_identifier: str | None


class AdminTripsResponseDTO(BaseModel):
    trips: list[AdminTripSummaryDTO]
