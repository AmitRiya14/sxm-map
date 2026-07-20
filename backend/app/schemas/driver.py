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
    operational_status_updated_at: datetime | None = None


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
    vehicle_id: str = Field(min_length=1)
    route_id: str = Field(min_length=1)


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
    passenger_note: str | None = Field(default=None, max_length=180)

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
