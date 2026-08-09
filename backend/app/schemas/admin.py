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
    location_sharing_status: str
    pause_reason: str | None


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
    phone_number: str | None = None
    preferred_contact_method: str | None = None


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


class AdminDriverRouteAssignmentDTO(BaseModel):
    id: str
    driver_user_id: str
    driver_display_name: str
    vehicle_id: str
    vehicle_code: str
    vehicle_display_name: str
    route_id: str
    route_display_name: str
    route_direction: str
    assignment_type: str
    status: str
    effective_from: datetime
    effective_until: datetime | None
    assigned_at: datetime
    assigned_by_admin_user_id: str
    assigned_by_admin_display_name: str
    driver_acknowledged_at: datetime | None
    acknowledgement_checks: dict[str, bool] | None = None
    replaces_assignment_id: str | None = None
    override_confirmed_at: datetime | None = None
    admin_notes: str | None


class AdminDriverRouteAssignmentsResponseDTO(BaseModel):
    assignments: list[AdminDriverRouteAssignmentDTO]


class AdminDriverRouteAssignmentCreateRequestDTO(BaseModel):
    driver_user_id: str = Field(min_length=1, max_length=36)
    vehicle_id: str = Field(min_length=1, max_length=80)
    route_id: str = Field(min_length=1, max_length=120)
    assignment_type: str = "regular"
    effective_from: datetime
    effective_until: datetime | None = None
    admin_notes: str | None = Field(default=None, max_length=500)
    replace_current: bool = False
    queue_after_active: bool = False
    confirm_emergency_override: bool = False

    @field_validator("assignment_type")
    @classmethod
    def supported_assignment_type(cls, value: str) -> str:
        if value not in {"regular", "temporary", "relief", "emergency"}:
            raise ValueError("Unsupported assignment type.")
        return value


class AdminDriverRouteAssignmentPatchRequestDTO(BaseModel):
    status: str

    @field_validator("status")
    @classmethod
    def supported_assignment_status(cls, value: str) -> str:
        if value not in {"cancelled", "completed"}:
            raise ValueError("Assignment can only be cancelled or completed.")
        return value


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
    location_sharing_status: str | None = None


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


class AdminDriverContactUpdateRequestDTO(BaseModel):
    phone_number: str | None = Field(default=None, max_length=40)
    preferred_contact_method: str | None = Field(default=None, max_length=40)

    @field_validator("preferred_contact_method")
    @classmethod
    def supported_contact_method(cls, value: str | None) -> str | None:
        if value is not None and value not in {"phone", "sms", "whatsapp", "email", "radio"}:
            raise ValueError("Unsupported contact method.")
        return value


class AdminDriverPreTripCheckDTO(BaseModel):
    id: str
    assignment_id: str
    vehicle_id: str
    checks: dict[str, bool]
    passed: bool
    notes: str | None
    completed_at: datetime


class AdminDriverDetailDTO(BaseModel):
    driver: AdminDriverAccountDTO
    assigned_vehicles: list[AdminVehicleDTO]
    assignments: list[AdminDriverRouteAssignmentDTO]
    active_trip: AdminTripSummaryDTO | None
    recent_trips: list[AdminTripSummaryDTO]
    latest_pre_trip_check: AdminDriverPreTripCheckDTO | None


class AdminRosterWarningDTO(BaseModel):
    code: str
    message: str
    route_id: str | None = None
    driver_user_id: str | None = None
    vehicle_id: str | None = None
    assignment_id: str | None = None


class AdminRouteRosterEntryDTO(BaseModel):
    assignment: AdminDriverRouteAssignmentDTO
    trip_status: str | None
    last_location_at: datetime | None


class AdminRouteRosterDTO(BaseModel):
    route_id: str
    route_display_name: str
    route_direction: str
    service_status: str
    entries: list[AdminRouteRosterEntryDTO]


class AdminRouteRosterResponseDTO(BaseModel):
    routes: list[AdminRouteRosterDTO]
    warnings: list[AdminRosterWarningDTO]


class AdminRouteWriteRequestDTO(BaseModel):
    id: str = Field(min_length=1, max_length=120)
    route_group_id: str = Field(min_length=1, max_length=100)
    name: str = Field(min_length=1, max_length=160)
    display_name: str = Field(min_length=1, max_length=160)
    origin_name: str = Field(min_length=1, max_length=160)
    destination_name: str = Field(min_length=1, max_length=160)
    direction: str = Field(min_length=1, max_length=40)
    reverse_route_id: str | None = Field(default=None, max_length=120)
    origin_destination_id: str = Field(min_length=1, max_length=80)
    destination_destination_id: str = Field(min_length=1, max_length=80)
    destination_ids: list[str] = Field(default_factory=list)
    color: str = Field(default="#5B5FEF", min_length=4, max_length=16)
    loops: bool = False
    is_active: bool = True
    driver_notes: str | None = Field(default=None, max_length=2000)
    turnaround_instructions: str | None = Field(default=None, max_length=2000)


class AdminRoutePatchRequestDTO(BaseModel):
    display_name: str | None = Field(default=None, min_length=1, max_length=160)
    direction: str | None = Field(default=None, min_length=1, max_length=40)
    reverse_route_id: str | None = Field(default=None, max_length=120)
    color: str | None = Field(default=None, min_length=4, max_length=16)
    loops: bool | None = None
    is_active: bool | None = None
    driver_notes: str | None = Field(default=None, max_length=2000)
    turnaround_instructions: str | None = Field(default=None, max_length=2000)


class AdminRouteDTO(BaseModel):
    id: str
    route_group_id: str
    name: str
    display_name: str
    origin_name: str
    destination_name: str
    direction: str
    reverse_route_id: str | None
    origin_destination_id: str
    destination_destination_id: str
    destination_ids: list[str]
    color: str
    loops: bool
    is_active: bool
    driver_notes: str | None
    turnaround_instructions: str | None
    service_status: str
    service_status_reason: str | None
    service_status_updated_at: datetime | None


class AdminRouteGeometryWriteRequestDTO(BaseModel):
    coordinates: list[list[float]] = Field(min_length=2)
    version: str = Field(min_length=1, max_length=40)

    @field_validator("coordinates")
    @classmethod
    def valid_coordinates(cls, value: list[list[float]]) -> list[list[float]]:
        if any(len(item) != 2 or item[0] < -180 or item[0] > 180 or item[1] < -90 or item[1] > 90 for item in value):
            raise ValueError("Each route coordinate must be [longitude, latitude].")
        return value


class AdminRouteGeometryDTO(BaseModel):
    route_id: str
    coordinates: list[list[float]]
    version: str
    updated_at: datetime


class AdminPickupPointWriteRequestDTO(BaseModel):
    id: str = Field(min_length=1, max_length=140)
    name: str = Field(min_length=1, max_length=200)
    landmark: str = Field(default="", max_length=240)
    side_of_road: str = Field(default="unknown", max_length=40)
    boarding_landmark: str | None = Field(default=None, max_length=240)
    boarding_instructions: str | None = Field(default=None, max_length=2000)
    safety_note: str | None = Field(default=None, max_length=2000)
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    direction: str = Field(min_length=1, max_length=40)
    route_ids: list[str] = Field(default_factory=list)
    route_group_ids: list[str] = Field(default_factory=list)
    destination_id: str | None = None
    sequence: int | None = None
    is_official_stop: bool = False
    is_accessible: bool = False
    is_active: bool = True
    approval_status: str = "provisional"

    @field_validator("approval_status")
    @classmethod
    def supported_approval(cls, value: str) -> str:
        if value not in {"provisional", "approved", "rejected"}:
            raise ValueError("Unsupported boarding-area approval status.")
        return value


class AdminPickupPointPatchRequestDTO(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=200)
    landmark: str | None = Field(default=None, max_length=240)
    side_of_road: str | None = Field(default=None, max_length=40)
    boarding_landmark: str | None = Field(default=None, max_length=240)
    boarding_instructions: str | None = Field(default=None, max_length=2000)
    safety_note: str | None = Field(default=None, max_length=2000)
    latitude: float | None = Field(default=None, ge=-90, le=90)
    longitude: float | None = Field(default=None, ge=-180, le=180)
    direction: str | None = Field(default=None, max_length=40)
    route_ids: list[str] | None = None
    route_group_ids: list[str] | None = None
    destination_id: str | None = None
    sequence: int | None = None
    is_official_stop: bool | None = None
    is_accessible: bool | None = None
    is_active: bool | None = None


class AdminPickupPointReviewRequestDTO(BaseModel):
    status: str
    note: str | None = Field(default=None, max_length=1000)

    @field_validator("status")
    @classmethod
    def supported_review(cls, value: str) -> str:
        if value not in {"approved", "rejected", "provisional"}:
            raise ValueError("Unsupported boarding-area review status.")
        return value


class AdminPickupPointDTO(BaseModel):
    id: str
    name: str
    landmark: str
    side_of_road: str
    boarding_landmark: str | None
    boarding_instructions: str | None
    safety_note: str | None
    latitude: float
    longitude: float
    direction: str
    route_ids: list[str]
    route_group_ids: list[str]
    destination_id: str | None
    sequence: int | None
    is_official_stop: bool
    is_accessible: bool
    is_active: bool
    approval_status: str
    reviewed_at: datetime | None
    review_note: str | None


class AdminRouteServiceStatusRequestDTO(BaseModel):
    status: str
    reason: str | None = Field(default=None, max_length=1000)

    @field_validator("status")
    @classmethod
    def supported_service_status(cls, value: str) -> str:
        if value not in {"active", "delayed", "suspended", "detour"}:
            raise ValueError("Unsupported route service status.")
        return value


class AdminNetworkPublishRequestDTO(BaseModel):
    version: str = Field(min_length=1, max_length=80)
    notes: str | None = Field(default=None, max_length=2000)


class AdminNetworkVersionDTO(BaseModel):
    id: str
    version: str
    status: str
    notes: str | None
    published_by_admin_user_id: str
    published_at: datetime


class AdminNetworkVersionsResponseDTO(BaseModel):
    versions: list[AdminNetworkVersionDTO]


class AdminRouteChangeReviewRequestDTO(BaseModel):
    status: str
    admin_note: str | None = Field(default=None, max_length=500)
    vehicle_id: str | None = Field(default=None, max_length=80)
    effective_from: datetime | None = None
    effective_until: datetime | None = None

    @field_validator("status")
    @classmethod
    def supported_status(cls, value: str) -> str:
        if value not in {"approved", "rejected"}:
            raise ValueError("Request must be approved or rejected.")
        return value


class AdminRouteChangeRequestDTO(BaseModel):
    id: str
    driver_user_id: str
    driver_display_name: str
    current_assignment_id: str | None
    requested_route_id: str
    requested_route_display_name: str
    reason: str
    driver_note: str | None
    status: str
    admin_note: str | None
    resulting_assignment_id: str | None
    created_at: datetime
    reviewed_at: datetime | None


class AdminRouteIssuePatchRequestDTO(BaseModel):
    status: str
    admin_note: str | None = Field(default=None, max_length=1000)

    @field_validator("status")
    @classmethod
    def supported_issue_status(cls, value: str) -> str:
        if value not in {"new", "reviewing", "resolved", "dismissed"}:
            raise ValueError("Unsupported issue status.")
        return value


class AdminRouteIssueDTO(BaseModel):
    id: str
    driver_user_id: str
    driver_display_name: str
    trip_id: str | None
    route_id: str
    route_display_name: str
    category: str
    description: str
    latitude: float | None
    longitude: float | None
    status: str
    admin_note: str | None
    created_at: datetime
    reviewed_at: datetime | None
