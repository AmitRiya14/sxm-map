"""create transit network tables

Revision ID: 0002_transit_network
Revises: 0001_create_auth_tables
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision: str = "0002_transit_network"
down_revision: Union[str, None] = "0001_create_auth_tables"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "destinations",
        sa.Column("id", sa.String(80), primary_key=True),
        sa.Column("name", sa.String(160), nullable=False),
        sa.Column("aliases", sa.JSON(), nullable=False),
        sa.Column("latitude", sa.Float(), nullable=True),
        sa.Column("longitude", sa.Float(), nullable=True),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("demo_note", sa.Text(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_destinations_is_active", "destinations", ["is_active"])

    op.create_table(
        "route_groups",
        sa.Column("id", sa.String(100), primary_key=True),
        sa.Column("display_name", sa.String(160), nullable=False),
        sa.Column("origin_destination_id", sa.String(80), sa.ForeignKey("destinations.id"), nullable=False),
        sa.Column("destination_destination_id", sa.String(80), sa.ForeignKey("destinations.id"), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("demo_note", sa.Text(), nullable=True),
    )
    for column in ("origin_destination_id", "destination_destination_id", "is_active"):
        op.create_index(f"ix_route_groups_{column}", "route_groups", [column])

    op.create_table(
        "routes",
        sa.Column("id", sa.String(120), primary_key=True),
        sa.Column("route_group_id", sa.String(100), sa.ForeignKey("route_groups.id"), nullable=False),
        sa.Column("name", sa.String(160), nullable=False),
        sa.Column("display_name", sa.String(160), nullable=False),
        sa.Column("origin_name", sa.String(160), nullable=False),
        sa.Column("destination_name", sa.String(160), nullable=False),
        sa.Column("direction", sa.String(40), nullable=False),
        sa.Column("reverse_route_id", sa.String(120), sa.ForeignKey("routes.id"), nullable=True),
        sa.Column("origin_destination_id", sa.String(80), sa.ForeignKey("destinations.id"), nullable=False),
        sa.Column("destination_destination_id", sa.String(80), sa.ForeignKey("destinations.id"), nullable=False),
        sa.Column("destination_ids", sa.JSON(), nullable=False),
        sa.Column("color", sa.String(16), nullable=False),
        sa.Column("loops", sa.Boolean(), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("demo_note", sa.Text(), nullable=True),
    )
    for column in ("route_group_id", "direction", "reverse_route_id", "origin_destination_id", "destination_destination_id", "is_active"):
        op.create_index(f"ix_routes_{column}", "routes", [column])

    op.create_table(
        "route_geometries",
        sa.Column("route_id", sa.String(120), sa.ForeignKey("routes.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("coordinates", sa.JSON(), nullable=False),
        sa.Column("version", sa.String(40), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )

    op.create_table(
        "pickup_points",
        sa.Column("id", sa.String(140), primary_key=True),
        sa.Column("name", sa.String(200), nullable=False),
        sa.Column("landmark", sa.String(240), nullable=False),
        sa.Column("latitude", sa.Float(), nullable=False),
        sa.Column("longitude", sa.Float(), nullable=False),
        sa.Column("direction", sa.String(40), nullable=False),
        sa.Column("route_ids", postgresql.JSONB(), nullable=False),
        sa.Column("route_group_ids", postgresql.JSONB(), nullable=False),
        sa.Column("destination_id", sa.String(80), sa.ForeignKey("destinations.id"), nullable=True),
        sa.Column("sequence", sa.Integer(), nullable=True),
        sa.Column("is_official_stop", sa.Boolean(), nullable=False),
        sa.Column("is_accessible", sa.Boolean(), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("demo_note", sa.Text(), nullable=True),
    )
    for column in ("direction", "destination_id", "is_active"):
        op.create_index(f"ix_pickup_points_{column}", "pickup_points", [column])
    op.create_index("ix_pickup_points_route_ids_gin", "pickup_points", ["route_ids"], postgresql_using="gin")
    op.create_index("ix_pickup_points_route_group_ids_gin", "pickup_points", ["route_group_ids"], postgresql_using="gin")

    op.create_table(
        "route_transfers",
        sa.Column("id", sa.String(180), primary_key=True),
        sa.Column("from_route_id", sa.String(120), sa.ForeignKey("routes.id"), nullable=False),
        sa.Column("to_route_id", sa.String(120), sa.ForeignKey("routes.id"), nullable=False),
        sa.Column("arrival_pickup_point_id", sa.String(140), sa.ForeignKey("pickup_points.id"), nullable=False),
        sa.Column("departure_pickup_point_id", sa.String(140), sa.ForeignKey("pickup_points.id"), nullable=False),
        sa.Column("transfer_destination_id", sa.String(80), sa.ForeignKey("destinations.id"), nullable=False),
        sa.Column("transfer_location_name", sa.String(180), nullable=False),
        sa.Column("walking_distance_meters", sa.Float(), nullable=True),
        sa.Column("minimum_transfer_minutes", sa.Integer(), nullable=False),
        sa.Column("instructions", sa.JSON(), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("demo_note", sa.Text(), nullable=True),
    )
    for column in ("from_route_id", "to_route_id", "arrival_pickup_point_id", "departure_pickup_point_id", "transfer_destination_id", "is_active"):
        op.create_index(f"ix_route_transfers_{column}", "route_transfers", [column])


def downgrade() -> None:
    op.drop_table("route_transfers")
    op.drop_table("pickup_points")
    op.drop_table("route_geometries")
    op.drop_table("routes")
    op.drop_table("route_groups")
    op.drop_table("destinations")
