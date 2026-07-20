from datetime import datetime

from pydantic import BaseModel, Field, field_validator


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


class AdminDriverAccountDTO(BaseModel):
    id: str
    email: str
    display_name: str
    account_status: str
    assigned_vehicle_ids: list[str]
    created_at: datetime
    updated_at: datetime
    last_login_at: datetime | None


class AdminDriverAccountsResponseDTO(BaseModel):
    drivers: list[AdminDriverAccountDTO]


class AdminDriverCreateRequestDTO(BaseModel):
    email: str = Field(min_length=3, max_length=320)
    display_name: str = Field(min_length=2, max_length=160)
    assigned_vehicle_ids: list[str] = Field(default_factory=list, max_length=20)

    @field_validator("email")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        normalized = value.strip().lower()
        if normalized.count("@") != 1 or "." not in normalized.split("@", 1)[1]:
            raise ValueError("A valid email address is required.")
        return normalized

    @field_validator("display_name")
    @classmethod
    def clean_display_name(cls, value: str) -> str:
        return " ".join(value.strip().split())


class AdminDriverStatusUpdateRequestDTO(BaseModel):
    account_status: str

    @field_validator("account_status")
    @classmethod
    def supported_status(cls, value: str) -> str:
        if value not in {"active", "disabled", "pending"}:
            raise ValueError("Unsupported Driver account status.")
        return value


class AdminDriverAssignmentsUpdateRequestDTO(BaseModel):
    assigned_vehicle_ids: list[str] = Field(default_factory=list, max_length=20)


class AdminVehicleDTO(BaseModel):
    id: str
    vehicle_code: str
    display_name: str
    assigned_driver_user_id: str | None
    assigned_driver_display_name: str | None
    is_active: bool


class AdminVehiclesResponseDTO(BaseModel):
    vehicles: list[AdminVehicleDTO]


class AdminVehicleWriteRequestDTO(BaseModel):
    id: str = Field(min_length=1, max_length=80)
    vehicle_code: str = Field(min_length=1, max_length=40)
    display_name: str = Field(min_length=1, max_length=120)
    assigned_driver_user_id: str | None = Field(default=None, max_length=36)
    is_active: bool = True


class AdminVehiclePatchRequestDTO(BaseModel):
    vehicle_code: str | None = Field(default=None, min_length=1, max_length=40)
    display_name: str | None = Field(default=None, min_length=1, max_length=120)
    assigned_driver_user_id: str | None = Field(default=None, max_length=36)
    clear_driver_assignment: bool = False
    is_active: bool | None = None


class AdminFleetVehicleDTO(BaseModel):
    vehicle_id: str
    vehicle_code: str
    display_name: str
    fleet_status: str
    operational_status: str | None
    route_id: str | None
    route_display_name: str | None
    latitude: float | None
    longitude: float | None
    last_received_at: datetime | None
    assigned_driver_display_name: str | None


class AdminFleetResponseDTO(BaseModel):
    vehicles: list[AdminFleetVehicleDTO]


class AdminOperationalStatisticsDTO(BaseModel):
    generated_at: datetime
    total_trips: int
    completed_trips: int
    active_trips: int
    total_location_events: int
    active_routes_with_service: int
    active_route_count: int
    route_coverage_percent: float

class AdminAuditLogDTO(BaseModel):
    id: str
    actor_name: str
    action: str
    target_type: str
    target_id: str | None
    details: str | None
    created_at: datetime

class AdminAuditLogsResponseDTO(BaseModel):
    entries: list[AdminAuditLogDTO]
