"""driver trips

Revision ID: 0003_driver_trips
Revises: 0002_transit_network
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision: str = "0003_driver_trips"
down_revision: Union[str, None] = "0002_transit_network"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    trip_status = postgresql.ENUM("active", "ended", "cancelled", name="driver_trip_status", create_type=False)
    trip_status.create(op.get_bind(), checkfirst=True)

    op.create_table(
        "vehicles",
        sa.Column("id", sa.String(80), primary_key=True),
        sa.Column("vehicle_code", sa.String(40), nullable=False),
        sa.Column("display_name", sa.String(120), nullable=False),
        sa.Column("assigned_driver_user_id", sa.String(36), sa.ForeignKey("users.id"), nullable=True),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_vehicles_vehicle_code", "vehicles", ["vehicle_code"], unique=True)
    op.create_index("ix_vehicles_assigned_driver_user_id", "vehicles", ["assigned_driver_user_id"])
    op.create_index("ix_vehicles_is_active", "vehicles", ["is_active"])
    op.create_index("ix_vehicles_active_assigned_driver", "vehicles", ["assigned_driver_user_id", "is_active"])

    op.create_table(
        "driver_trips",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("driver_user_id", sa.String(36), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("vehicle_id", sa.String(80), sa.ForeignKey("vehicles.id"), nullable=False),
        sa.Column("route_id", sa.String(120), sa.ForeignKey("routes.id"), nullable=False),
        sa.Column("status", trip_status, nullable=False),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ended_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("last_location_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_driver_trips_driver_user_id", "driver_trips", ["driver_user_id"])
    op.create_index("ix_driver_trips_vehicle_id", "driver_trips", ["vehicle_id"])
    op.create_index("ix_driver_trips_route_id", "driver_trips", ["route_id"])
    op.create_index("ix_driver_trips_driver_status", "driver_trips", ["driver_user_id", "status"])
    op.create_index("ix_driver_trips_vehicle_status", "driver_trips", ["vehicle_id", "status"])
    op.create_index(
        "uq_driver_trips_active_driver",
        "driver_trips",
        ["driver_user_id"],
        unique=True,
        postgresql_where=sa.text("status = 'active'"),
    )
    op.create_index(
        "uq_driver_trips_active_vehicle",
        "driver_trips",
        ["vehicle_id"],
        unique=True,
        postgresql_where=sa.text("status = 'active'"),
    )

    op.create_table(
        "vehicle_locations",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("trip_id", sa.String(36), sa.ForeignKey("driver_trips.id", ondelete="CASCADE"), nullable=False),
        sa.Column("vehicle_id", sa.String(80), sa.ForeignKey("vehicles.id"), nullable=False),
        sa.Column("route_id", sa.String(120), sa.ForeignKey("routes.id"), nullable=False),
        sa.Column("client_event_id", sa.String(80), nullable=False),
        sa.Column("latitude", sa.Float(), nullable=False),
        sa.Column("longitude", sa.Float(), nullable=False),
        sa.Column("horizontal_accuracy", sa.Float(), nullable=False),
        sa.Column("speed", sa.Float(), nullable=True),
        sa.Column("heading", sa.Float(), nullable=True),
        sa.Column("recorded_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("received_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.UniqueConstraint("client_event_id", name="uq_vehicle_locations_client_event_id"),
    )
    op.create_index("ix_vehicle_locations_trip_id", "vehicle_locations", ["trip_id"])
    op.create_index("ix_vehicle_locations_vehicle_id", "vehicle_locations", ["vehicle_id"])
    op.create_index("ix_vehicle_locations_route_id", "vehicle_locations", ["route_id"])
    op.create_index("ix_vehicle_locations_trip_recorded_at", "vehicle_locations", ["trip_id", "recorded_at"])
    op.create_index("ix_vehicle_locations_vehicle_received_at", "vehicle_locations", ["vehicle_id", "received_at"])
    op.create_index("ix_vehicle_locations_route_received_at", "vehicle_locations", ["route_id", "received_at"])


def downgrade() -> None:
    op.drop_index("ix_vehicle_locations_route_received_at", table_name="vehicle_locations")
    op.drop_index("ix_vehicle_locations_vehicle_received_at", table_name="vehicle_locations")
    op.drop_index("ix_vehicle_locations_trip_recorded_at", table_name="vehicle_locations")
    op.drop_index("ix_vehicle_locations_route_id", table_name="vehicle_locations")
    op.drop_index("ix_vehicle_locations_vehicle_id", table_name="vehicle_locations")
    op.drop_index("ix_vehicle_locations_trip_id", table_name="vehicle_locations")
    op.drop_table("vehicle_locations")
    op.drop_index("uq_driver_trips_active_vehicle", table_name="driver_trips")
    op.drop_index("uq_driver_trips_active_driver", table_name="driver_trips")
    op.drop_index("ix_driver_trips_vehicle_status", table_name="driver_trips")
    op.drop_index("ix_driver_trips_driver_status", table_name="driver_trips")
    op.drop_index("ix_driver_trips_route_id", table_name="driver_trips")
    op.drop_index("ix_driver_trips_vehicle_id", table_name="driver_trips")
    op.drop_index("ix_driver_trips_driver_user_id", table_name="driver_trips")
    op.drop_table("driver_trips")
    op.drop_index("ix_vehicles_active_assigned_driver", table_name="vehicles")
    op.drop_index("ix_vehicles_is_active", table_name="vehicles")
    op.drop_index("ix_vehicles_assigned_driver_user_id", table_name="vehicles")
    op.drop_index("ix_vehicles_vehicle_code", table_name="vehicles")
    op.drop_table("vehicles")
    sa.Enum(name="driver_trip_status").drop(op.get_bind(), checkfirst=True)
