import enum
import uuid
from datetime import datetime

from sqlalchemy import DateTime, Enum, ForeignKey, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column

from app.database import Base


class PassengerReportCategory(str, enum.Enum):
    wrong_route = "wrong_route"
    wrong_pickup_location = "wrong_pickup_location"
    unsafe_pickup_area = "unsafe_pickup_area"
    missing_bus = "missing_bus"
    incorrect_vehicle_location = "incorrect_vehicle_location"
    incorrect_eta = "incorrect_eta"
    service_alert_issue = "service_alert_issue"
    app_problem = "app_problem"
    other = "other"


class PassengerReportStatus(str, enum.Enum):
    new = "new"
    reviewing = "reviewing"
    resolved = "resolved"
    dismissed = "dismissed"


class PassengerReport(Base):
    __tablename__ = "passenger_reports"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str | None] = mapped_column(String(36), ForeignKey("users.id", ondelete="SET NULL"), nullable=True, index=True)
    category: Mapped[PassengerReportCategory] = mapped_column(
        Enum(PassengerReportCategory, name="passenger_report_category"),
        nullable=False,
        index=True,
    )
    description: Mapped[str] = mapped_column(Text, nullable=False)
    contact_email: Mapped[str | None] = mapped_column(String(254), nullable=True)
    route_id: Mapped[str | None] = mapped_column(String(120), nullable=True, index=True)
    pickup_id: Mapped[str | None] = mapped_column(String(120), nullable=True)
    vehicle_id: Mapped[str | None] = mapped_column(String(80), nullable=True)
    trip_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    service_alert_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    source: Mapped[str | None] = mapped_column(String(80), nullable=True)
    app_version: Mapped[str | None] = mapped_column(String(40), nullable=True)
    app_environment: Mapped[str | None] = mapped_column(String(40), nullable=True)
    status: Mapped[PassengerReportStatus] = mapped_column(
        Enum(PassengerReportStatus, name="passenger_report_status"),
        nullable=False,
        default=PassengerReportStatus.new,
        index=True,
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False, index=True)
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    resolved_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    admin_note: Mapped[str | None] = mapped_column(Text, nullable=True)
