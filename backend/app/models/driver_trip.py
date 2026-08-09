import enum
import uuid
from datetime import datetime

from sqlalchemy import Boolean, DateTime, Enum, Float, ForeignKey, Index, Integer, String, UniqueConstraint, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database import Base


class DriverTripStatus(str, enum.Enum):
    active = "active"
    ended = "ended"
    cancelled = "cancelled"


class DriverOperationalStatus(str, enum.Enum):
    in_service = "in_service"
    delayed = "delayed"
    full = "full"
    breakdown = "breakdown"
    out_of_service = "out_of_service"
    emergency = "emergency"


class Vehicle(Base):
    __tablename__ = "vehicles"

    id: Mapped[str] = mapped_column(String(80), primary_key=True)
    vehicle_code: Mapped[str] = mapped_column(String(40), nullable=False, unique=True, index=True)
    display_name: Mapped[str] = mapped_column(String(120), nullable=False)
    assigned_driver_user_id: Mapped[str | None] = mapped_column(String(36), ForeignKey("users.id"), nullable=True, index=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)

    assigned_driver = relationship("User")


class DriverTrip(Base):
    __tablename__ = "driver_trips"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    driver_user_id: Mapped[str] = mapped_column(String(36), ForeignKey("users.id"), nullable=False, index=True)
    vehicle_id: Mapped[str] = mapped_column(String(80), ForeignKey("vehicles.id"), nullable=False, index=True)
    route_id: Mapped[str] = mapped_column(String(120), ForeignKey("routes.id"), nullable=False, index=True)
    assignment_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("driver_route_assignments.id", ondelete="SET NULL"), nullable=True, index=True
    )
    status: Mapped[DriverTripStatus] = mapped_column(Enum(DriverTripStatus, name="driver_trip_status"), nullable=False, default=DriverTripStatus.active)
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_location_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    operational_status: Mapped[DriverOperationalStatus] = mapped_column(
        Enum(DriverOperationalStatus, name="driver_operational_status"),
        nullable=False,
        default=DriverOperationalStatus.in_service,
    )
    passenger_note: Mapped[str | None] = mapped_column(String(180), nullable=True)
    operational_reason: Mapped[str | None] = mapped_column(String(80), nullable=True)
    operational_status_updated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    location_sharing_status: Mapped[str] = mapped_column(String(24), nullable=False, default="sharing", index=True)
    paused_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    pause_reason: Mapped[str | None] = mapped_column(String(80), nullable=True)
    total_paused_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)

    driver = relationship("User")
    vehicle = relationship("Vehicle")
    route = relationship("Route")
    assignment = relationship("DriverRouteAssignment")


class VehicleLocation(Base):
    __tablename__ = "vehicle_locations"
    __table_args__ = (
        UniqueConstraint("client_event_id", name="uq_vehicle_locations_client_event_id"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    trip_id: Mapped[str] = mapped_column(String(36), ForeignKey("driver_trips.id", ondelete="CASCADE"), nullable=False, index=True)
    vehicle_id: Mapped[str] = mapped_column(String(80), ForeignKey("vehicles.id"), nullable=False, index=True)
    route_id: Mapped[str] = mapped_column(String(120), ForeignKey("routes.id"), nullable=False, index=True)
    client_event_id: Mapped[str] = mapped_column(String(80), nullable=False)
    latitude: Mapped[float] = mapped_column(Float, nullable=False)
    longitude: Mapped[float] = mapped_column(Float, nullable=False)
    horizontal_accuracy: Mapped[float] = mapped_column(Float, nullable=False)
    speed: Mapped[float | None] = mapped_column(Float, nullable=True)
    heading: Mapped[float | None] = mapped_column(Float, nullable=True)
    recorded_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    received_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)

    trip = relationship("DriverTrip")
    vehicle = relationship("Vehicle")
    route = relationship("Route")


Index("ix_driver_trips_driver_status", DriverTrip.driver_user_id, DriverTrip.status)
Index("ix_driver_trips_vehicle_status", DriverTrip.vehicle_id, DriverTrip.status)
Index("ix_vehicle_locations_trip_recorded_at", VehicleLocation.trip_id, VehicleLocation.recorded_at)
Index("ix_vehicle_locations_vehicle_received_at", VehicleLocation.vehicle_id, VehicleLocation.received_at)
Index("ix_vehicle_locations_route_received_at", VehicleLocation.route_id, VehicleLocation.received_at)
