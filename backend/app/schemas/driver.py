from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.models.driver_trip import DriverOperationalStatus


class DriverVehicleDTO(BaseModel):
    id: str
    vehicle_code: str
    display_name: str


class DriverRouteDTO(BaseModel):
    id: str
    display_name: str
    origin_name: str
    destination_name: str
    direction: str
    color: str
    is_active: bool
    driver_notes: str | None = None
    turnaround_instructions: str | None = None
    service_status: str = "active"
    service_status_reason: str | None = None


class DriverTripDTO(BaseModel):
    id: str
    driver_user_id: str
    vehicle: DriverVehicleDTO
    route: DriverRouteDTO
    status: str
    started_at: datetime
    ended_at: datetime | None = None
    last_location_at: datetime | None = None
    operational_status: str = DriverOperationalStatus.in_service.value
    passenger_note: str | None = None
    operational_reason: str | None = None
    operational_status_updated_at: datetime | None = None
    assignment_id: str | None = None
    location_sharing_status: str = "sharing"
    paused_at: datetime | None = None
    pause_reason: str | None = None
    total_paused_seconds: int = 0


class DriverAssignmentDTO(BaseModel):
    id: str
    driver_user_id: str
    driver_display_name: str
    vehicle: DriverVehicleDTO
    route: DriverRouteDTO
    assignment_type: str
    status: str
    effective_from: datetime
    effective_until: datetime | None = None
    assigned_at: datetime
    assigned_by_admin_user_id: str
    assigned_by_admin_display_name: str
    driver_acknowledged_at: datetime | None = None
    acknowledgement_checks: dict[str, bool] | None = None
    admin_notes: str | None = None


class DriverAssignmentAcknowledgementRequestDTO(BaseModel):
    correct_vehicle: bool
    correct_route: bool
    correct_direction: bool
    destination_sign: bool
    starting_point: bool
    notes_reviewed: bool

    def checks(self) -> dict[str, bool]:
        return self.model_dump()


class ActiveDriverTripResponseDTO(BaseModel):
    trip: DriverTripDTO | None


class DriverShiftSummaryDTO(BaseModel):
    trip_count: int
    completed_trip_count: int
    total_service_seconds: int
    last_trip_ended_at: datetime | None = None


class DriverTripHistoryResponseDTO(BaseModel):
    trips: list[DriverTripDTO]
    summary: DriverShiftSummaryDTO


class StartDriverTripRequestDTO(BaseModel):
    assignment_id: str = Field(min_length=1)


class PauseDriverTripRequestDTO(BaseModel):
    reason: str = Field(default="lunch", min_length=1, max_length=80)

    @field_validator("reason")
    @classmethod
    def clean_reason(cls, value: str) -> str:
        return " ".join(value.strip().split())


class DriverLocationEventDTO(BaseModel):
    client_event_id: str = Field(min_length=1, max_length=80)
    latitude: float
    longitude: float
    horizontal_accuracy: float
    speed: float | None = None
    heading: float | None = None
    recorded_at: datetime

    @field_validator("latitude")
    @classmethod
    def latitude_in_range(cls, value: float) -> float:
        if value < -90 or value > 90:
            raise ValueError("Latitude is out of range.")
        return value

    @field_validator("longitude")
    @classmethod
    def longitude_in_range(cls, value: float) -> float:
        if value < -180 or value > 180:
            raise ValueError("Longitude is out of range.")
        return value

    @field_validator("horizontal_accuracy")
    @classmethod
    def accuracy_non_negative(cls, value: float) -> float:
        if value < 0:
            raise ValueError("Horizontal accuracy cannot be negative.")
        return value

    @field_validator("speed")
    @classmethod
    def speed_reasonable(cls, value: float | None) -> float | None:
        if value is not None and (value < 0 or value > 70):
            raise ValueError("Speed is invalid.")
        return value

    @field_validator("heading")
    @classmethod
    def heading_valid(cls, value: float | None) -> float | None:
        if value is not None and (value < 0 or value > 360):
            raise ValueError("Heading is invalid.")
        return value


class DriverLocationUploadRequestDTO(BaseModel):
    events: list[DriverLocationEventDTO] = Field(min_length=1, max_length=25)


class DriverLocationUploadResponseDTO(BaseModel):
    accepted_event_ids: list[str]
    duplicate_event_ids: list[str]


class EndDriverTripRequestDTO(BaseModel):
    final_location: DriverLocationEventDTO | None = None


class DriverOperationalStatusUpdateRequestDTO(BaseModel):
    status: DriverOperationalStatus
    reason: str | None = Field(default=None, max_length=80)
    passenger_note: str | None = Field(default=None, max_length=180)

    @field_validator("reason")
    @classmethod
    def supported_reason(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = value.strip().lower().replace(" ", "_")
        supported = {
            "traffic", "road_closure", "passenger_loading", "police_activity", "weather", "other",
            "break", "end_of_shift", "vehicle_issue", "fuel", "admin_instruction",
            "mechanical_issue", "tire_issue", "overheating", "collision",
        }
        if cleaned not in supported:
            raise ValueError("Unsupported operational reason.")
        return cleaned

    @field_validator("passenger_note")
    @classmethod
    def clean_note(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = " ".join(value.strip().split())
        if not cleaned:
            return None
        if "<" in cleaned or ">" in cleaned:
            raise ValueError("Passenger note cannot contain markup.")
        return cleaned


class ErrorResponseDTO(BaseModel):
    model_config = ConfigDict(extra="forbid")

    detail: str


class DriverPreTripCheckRequestDTO(BaseModel):
    correct_assigned_vehicle: bool
    gps_permission_available: bool
    mobile_data_connected: bool
    phone_charging: bool
    vehicle_operational: bool
    destination_sign_displayed: bool
    emergency_contact_available: bool
    notes: str | None = Field(default=None, max_length=500)

    def checks(self) -> dict[str, bool]:
        return self.model_dump(exclude={"notes"})


class DriverPreTripCheckDTO(BaseModel):
    id: str
    assignment_id: str
    vehicle_id: str
    checks: dict[str, bool]
    passed: bool
    notes: str | None
    completed_at: datetime


class DriverRouteChangeRequestCreateDTO(BaseModel):
    requested_route_id: str = Field(min_length=1, max_length=120)
    reason: str
    driver_note: str | None = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def supported_change_reason(cls, value: str) -> str:
        cleaned = value.strip().lower().replace(" ", "_")
        if cleaned not in {"admin_instruction", "road_closure", "relief_coverage", "route_unavailable", "other"}:
            raise ValueError("Unsupported route-change reason.")
        return cleaned


class DriverRouteChangeRequestDTO(BaseModel):
    id: str
    current_assignment_id: str | None
    requested_route: DriverRouteDTO
    reason: str
    driver_note: str | None
    status: str
    admin_note: str | None
    resulting_assignment_id: str | None
    created_at: datetime
    reviewed_at: datetime | None


class DriverRouteIssueCreateDTO(BaseModel):
    trip_id: str | None = Field(default=None, max_length=36)
    route_id: str = Field(min_length=1, max_length=120)
    category: str
    description: str = Field(min_length=3, max_length=1000)
    latitude: float | None = None
    longitude: float | None = None

    @field_validator("category")
    @classmethod
    def supported_issue_category(cls, value: str) -> str:
        cleaned = value.strip().lower().replace(" ", "_")
        if cleaned not in {"road_closure", "detour", "unsafe_boarding_area", "route_geometry", "traffic", "other"}:
            raise ValueError("Unsupported route issue category.")
        return cleaned


class DriverRouteIssueDTO(BaseModel):
    id: str
    trip_id: str | None
    route_id: str
    category: str
    description: str
    latitude: float | None
    longitude: float | None
    status: str
    admin_note: str | None
    created_at: datetime
    reviewed_at: datetime | None
