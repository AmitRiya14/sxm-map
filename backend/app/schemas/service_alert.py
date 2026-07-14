from datetime import datetime, timezone

from pydantic import BaseModel, Field, field_validator, model_validator

from app.models.service_alert import ServiceAlertSeverity


class ServiceAlertDTO(BaseModel):
    id: str
    title: str
    message: str
    severity: ServiceAlertSeverity
    affected_route_ids: list[str]
    affected_route_group_ids: list[str]
    starts_at: datetime
    ends_at: datetime | None
    is_active: bool
    created_at: datetime
    updated_at: datetime


class ServiceAlertsResponseDTO(BaseModel):
    alerts: list[ServiceAlertDTO]


class ServiceAlertWriteDTO(BaseModel):
    title: str = Field(min_length=1, max_length=160)
    message: str = Field(min_length=1)
    severity: ServiceAlertSeverity
    affected_route_ids: list[str] = Field(default_factory=list)
    affected_route_group_ids: list[str] = Field(default_factory=list)
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    is_active: bool = True

    @field_validator("title", "message")
    @classmethod
    def not_blank(cls, value: str) -> str:
        stripped = value.strip()
        if not stripped:
            raise ValueError("Value cannot be blank.")
        return stripped

    @model_validator(mode="after")
    def valid_date_range(self) -> "ServiceAlertWriteDTO":
        starts_at = self.starts_at or datetime.now(timezone.utc)
        if self.ends_at is not None and self._utc(self.ends_at) < self._utc(starts_at):
            raise ValueError("ends_at cannot be before starts_at.")
        return self

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)


class ServiceAlertPatchDTO(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=160)
    message: str | None = Field(default=None, min_length=1)
    severity: ServiceAlertSeverity | None = None
    affected_route_ids: list[str] | None = None
    affected_route_group_ids: list[str] | None = None
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    is_active: bool | None = None

    @field_validator("title", "message")
    @classmethod
    def optional_not_blank(cls, value: str | None) -> str | None:
        if value is None:
            return None
        stripped = value.strip()
        if not stripped:
            raise ValueError("Value cannot be blank.")
        return stripped
