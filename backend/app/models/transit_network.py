from datetime import datetime

from sqlalchemy import Boolean, DateTime, Float, ForeignKey, Index, Integer, JSON, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database import Base


class Destination(Base):
    __tablename__ = "destinations"

    id: Mapped[str] = mapped_column(String(80), primary_key=True)
    name: Mapped[str] = mapped_column(String(160), nullable=False)
    aliases: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    latitude: Mapped[float | None] = mapped_column(Float, nullable=True)
    longitude: Mapped[float | None] = mapped_column(Float, nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False, index=True)
    demo_note: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)


class RouteGroup(Base):
    __tablename__ = "route_groups"

    id: Mapped[str] = mapped_column(String(100), primary_key=True)
    display_name: Mapped[str] = mapped_column(String(160), nullable=False)
    origin_destination_id: Mapped[str] = mapped_column(ForeignKey("destinations.id"), nullable=False, index=True)
    destination_destination_id: Mapped[str] = mapped_column(ForeignKey("destinations.id"), nullable=False, index=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False, index=True)
    demo_note: Mapped[str | None] = mapped_column(Text, nullable=True)

    routes = relationship("Route", back_populates="route_group")


class Route(Base):
    __tablename__ = "routes"

    id: Mapped[str] = mapped_column(String(120), primary_key=True)
    route_group_id: Mapped[str] = mapped_column(ForeignKey("route_groups.id"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(160), nullable=False)
    display_name: Mapped[str] = mapped_column(String(160), nullable=False)
    origin_name: Mapped[str] = mapped_column(String(160), nullable=False)
    destination_name: Mapped[str] = mapped_column(String(160), nullable=False)
    direction: Mapped[str] = mapped_column(String(40), nullable=False, index=True)
    reverse_route_id: Mapped[str | None] = mapped_column(ForeignKey("routes.id"), nullable=True, index=True)
    origin_destination_id: Mapped[str] = mapped_column(ForeignKey("destinations.id"), nullable=False, index=True)
    destination_destination_id: Mapped[str] = mapped_column(ForeignKey("destinations.id"), nullable=False, index=True)
    destination_ids: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    color: Mapped[str] = mapped_column(String(16), nullable=False)
    loops: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False, index=True)
    demo_note: Mapped[str | None] = mapped_column(Text, nullable=True)
    driver_notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    turnaround_instructions: Mapped[str | None] = mapped_column(Text, nullable=True)
    service_status: Mapped[str] = mapped_column(String(32), default="active", nullable=False, index=True)
    service_status_reason: Mapped[str | None] = mapped_column(Text, nullable=True)
    service_status_updated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    route_group = relationship("RouteGroup", back_populates="routes")
    geometry = relationship("RouteGeometry", back_populates="route", uselist=False, cascade="all, delete-orphan")


class RouteGeometry(Base):
    __tablename__ = "route_geometries"

    route_id: Mapped[str] = mapped_column(ForeignKey("routes.id", ondelete="CASCADE"), primary_key=True)
    coordinates: Mapped[list[list[float]]] = mapped_column(JSON, nullable=False)
    version: Mapped[str] = mapped_column(String(40), nullable=False, default="demo-v1")
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)

    route = relationship("Route", back_populates="geometry")


class PickupPoint(Base):
    __tablename__ = "pickup_points"

    id: Mapped[str] = mapped_column(String(140), primary_key=True)
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    landmark: Mapped[str] = mapped_column(String(240), nullable=False, default="")
    side_of_road: Mapped[str] = mapped_column(String(40), nullable=False, default="unknown")
    boarding_landmark: Mapped[str | None] = mapped_column(String(240), nullable=True)
    boarding_instructions: Mapped[str | None] = mapped_column(Text, nullable=True)
    safety_note: Mapped[str | None] = mapped_column(Text, nullable=True)
    latitude: Mapped[float] = mapped_column(Float, nullable=False)
    longitude: Mapped[float] = mapped_column(Float, nullable=False)
    direction: Mapped[str] = mapped_column(String(40), nullable=False, index=True)
    route_ids: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    route_group_ids: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    destination_id: Mapped[str | None] = mapped_column(ForeignKey("destinations.id"), nullable=True, index=True)
    sequence: Mapped[int | None] = mapped_column(Integer, nullable=True)
    is_official_stop: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    is_accessible: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False, index=True)
    approval_status: Mapped[str] = mapped_column(String(24), default="approved", nullable=False, index=True)
    reviewed_by_admin_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    review_note: Mapped[str | None] = mapped_column(Text, nullable=True)
    demo_note: Mapped[str | None] = mapped_column(Text, nullable=True)


class RouteTransfer(Base):
    __tablename__ = "route_transfers"

    id: Mapped[str] = mapped_column(String(180), primary_key=True)
    from_route_id: Mapped[str] = mapped_column(ForeignKey("routes.id"), nullable=False, index=True)
    to_route_id: Mapped[str] = mapped_column(ForeignKey("routes.id"), nullable=False, index=True)
    arrival_pickup_point_id: Mapped[str] = mapped_column(ForeignKey("pickup_points.id"), nullable=False, index=True)
    departure_pickup_point_id: Mapped[str] = mapped_column(ForeignKey("pickup_points.id"), nullable=False, index=True)
    transfer_destination_id: Mapped[str] = mapped_column(ForeignKey("destinations.id"), nullable=False, index=True)
    transfer_location_name: Mapped[str] = mapped_column(String(180), nullable=False)
    walking_distance_meters: Mapped[float | None] = mapped_column(Float, nullable=True)
    minimum_transfer_minutes: Mapped[int] = mapped_column(Integer, nullable=False)
    instructions: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False, index=True)
    demo_note: Mapped[str | None] = mapped_column(Text, nullable=True)


Index("ix_pickup_points_route_ids_gin", PickupPoint.route_ids, postgresql_using="gin")
Index("ix_pickup_points_route_group_ids_gin", PickupPoint.route_group_ids, postgresql_using="gin")
