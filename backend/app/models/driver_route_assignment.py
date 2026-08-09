import enum
import uuid
from datetime import datetime

from sqlalchemy import JSON, DateTime, Enum, ForeignKey, Index, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database import Base


class DriverRouteAssignmentStatus(str, enum.Enum):
    scheduled = "scheduled"
    active = "active"
    completed = "completed"
    cancelled = "cancelled"


class DriverRouteAssignmentType(str, enum.Enum):
    regular = "regular"
    temporary = "temporary"
    relief = "relief"
    emergency = "emergency"


class DriverRouteAssignment(Base):
    __tablename__ = "driver_route_assignments"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    driver_user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    vehicle_id: Mapped[str] = mapped_column(
        String(80), ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    route_id: Mapped[str] = mapped_column(
        String(120), ForeignKey("routes.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    assignment_type: Mapped[DriverRouteAssignmentType] = mapped_column(
        Enum(DriverRouteAssignmentType, name="driver_route_assignment_type"),
        nullable=False,
        default=DriverRouteAssignmentType.regular,
    )
    status: Mapped[DriverRouteAssignmentStatus] = mapped_column(
        Enum(DriverRouteAssignmentStatus, name="driver_route_assignment_status"),
        nullable=False,
        default=DriverRouteAssignmentStatus.scheduled,
        index=True,
    )
    effective_from: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, index=True)
    effective_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True, index=True)
    assigned_by_admin_user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    assigned_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    driver_acknowledged_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    acknowledgement_checks: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    replaces_assignment_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("driver_route_assignments.id", ondelete="SET NULL"), nullable=True, index=True
    )
    override_confirmed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    admin_notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False
    )

    driver = relationship("User", foreign_keys=[driver_user_id])
    vehicle = relationship("Vehicle")
    route = relationship("Route")
    assigned_by_admin = relationship("User", foreign_keys=[assigned_by_admin_user_id])


Index(
    "ix_driver_route_assignments_driver_status_effective",
    DriverRouteAssignment.driver_user_id,
    DriverRouteAssignment.status,
    DriverRouteAssignment.effective_from,
)
Index(
    "ix_driver_route_assignments_vehicle_status_effective",
    DriverRouteAssignment.vehicle_id,
    DriverRouteAssignment.status,
    DriverRouteAssignment.effective_from,
)
