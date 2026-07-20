from datetime import datetime, timezone
import re

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.models.passenger_report import PassengerReportCategory, PassengerReportStatus


class PassengerReportCreateDTO(BaseModel):
    model_config = ConfigDict(extra="forbid")

    category: PassengerReportCategory
    description: str = Field(min_length=3, max_length=1_000)
    contact_email: str | None = Field(default=None, max_length=254)
    contact_consent: bool = False
    route_id: str | None = Field(default=None, max_length=120)
    pickup_id: str | None = Field(default=None, max_length=120)
    vehicle_id: str | None = Field(default=None, max_length=80)
    trip_id: str | None = Field(default=None, max_length=36)
    service_alert_id: str | None = Field(default=None, max_length=36)
    source: str | None = Field(default=None, max_length=80)
    app_version: str | None = Field(default=None, max_length=40)
    app_environment: str | None = Field(default=None, max_length=40)
    client_timestamp: datetime | None = None

    @field_validator("description")
    @classmethod
    def clean_description(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("Description cannot be blank.")
        return cleaned

    @field_validator("contact_email")
    @classmethod
    def clean_email(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = value.strip().lower()
        if not cleaned:
            return None
        if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", cleaned):
            raise ValueError("Contact email is invalid.")
        return cleaned

    @field_validator("client_timestamp")
    @classmethod
    def normalize_client_timestamp(cls, value: datetime | None) -> datetime | None:
        if value is None:
            return None
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)


class PassengerReportSubmissionResponseDTO(BaseModel):
    id: str
    status: str


class PassengerReportHistoryDTO(BaseModel):
    id: str
    category: str
    description: str
    status: str
    created_at: datetime
    reviewed_at: datetime | None = None
    resolved_at: datetime | None = None
    resolution_note: str | None = None


class PassengerReportHistoryResponseDTO(BaseModel):
    reports: list[PassengerReportHistoryDTO]


class AdminPassengerReportDTO(BaseModel):
    id: str
    category: str
    description: str
    contact_email: str | None = None
    route_id: str | None = None
    pickup_id: str | None = None
    vehicle_id: str | None = None
    trip_id: str | None = None
    service_alert_id: str | None = None
    source: str | None = None
    app_version: str | None = None
    app_environment: str | None = None
    status: str
    created_at: datetime
    reviewed_at: datetime | None = None
    resolved_at: datetime | None = None
    admin_note: str | None = None


class AdminPassengerReportsResponseDTO(BaseModel):
    reports: list[AdminPassengerReportDTO]


class AdminPassengerReportUpdateDTO(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: PassengerReportStatus | None = None
    admin_note: str | None = Field(default=None, max_length=2_000)

    @field_validator("admin_note")
    @classmethod
    def clean_admin_note(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned or None
