"""driver route assignments and shift location pause

Revision ID: 0011_driver_assignments
Revises: 0010_operations_role_and_audit
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision: str = "0011_driver_assignments"
down_revision: Union[str, None] = "0010_operations_role_and_audit"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    assignment_type = postgresql.ENUM(
        "regular", "temporary", "relief", "emergency",
        name="driver_route_assignment_type",
        create_type=False,
    )
    assignment_status = postgresql.ENUM(
        "scheduled", "active", "completed", "cancelled",
        name="driver_route_assignment_status",
        create_type=False,
    )
    assignment_type.create(op.get_bind(), checkfirst=True)
    assignment_status.create(op.get_bind(), checkfirst=True)

    op.create_table(
        "driver_route_assignments",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("driver_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("vehicle_id", sa.String(80), sa.ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("route_id", sa.String(120), sa.ForeignKey("routes.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("assignment_type", assignment_type, nullable=False),
        sa.Column("status", assignment_status, nullable=False),
        sa.Column("effective_from", sa.DateTime(timezone=True), nullable=False),
        sa.Column("effective_until", sa.DateTime(timezone=True), nullable=True),
        sa.Column("assigned_by_admin_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("assigned_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("driver_acknowledged_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("admin_notes", sa.Text(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    for column in ("driver_user_id", "vehicle_id", "route_id", "status", "effective_from", "effective_until", "assigned_by_admin_user_id"):
        op.create_index(f"ix_driver_route_assignments_{column}", "driver_route_assignments", [column])
    op.create_index(
        "ix_driver_route_assignments_driver_status_effective",
        "driver_route_assignments", ["driver_user_id", "status", "effective_from"],
    )
    op.create_index(
        "ix_driver_route_assignments_vehicle_status_effective",
        "driver_route_assignments", ["vehicle_id", "status", "effective_from"],
    )

    op.add_column("driver_trips", sa.Column("assignment_id", sa.String(36), nullable=True))
    op.create_foreign_key(
        "fk_driver_trips_assignment_id", "driver_trips", "driver_route_assignments", ["assignment_id"], ["id"], ondelete="SET NULL"
    )
    op.create_index("ix_driver_trips_assignment_id", "driver_trips", ["assignment_id"])
    op.add_column("driver_trips", sa.Column("location_sharing_status", sa.String(24), nullable=False, server_default="sharing"))
    op.add_column("driver_trips", sa.Column("paused_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("driver_trips", sa.Column("pause_reason", sa.String(80), nullable=True))
    op.add_column("driver_trips", sa.Column("total_paused_seconds", sa.Integer(), nullable=False, server_default="0"))
    op.create_index("ix_driver_trips_location_sharing_status", "driver_trips", ["location_sharing_status"])
    op.alter_column("driver_trips", "location_sharing_status", server_default=None)
    op.alter_column("driver_trips", "total_paused_seconds", server_default=None)


def downgrade() -> None:
    op.drop_index("ix_driver_trips_location_sharing_status", table_name="driver_trips")
    op.drop_column("driver_trips", "total_paused_seconds")
    op.drop_column("driver_trips", "pause_reason")
    op.drop_column("driver_trips", "paused_at")
    op.drop_column("driver_trips", "location_sharing_status")
    op.drop_index("ix_driver_trips_assignment_id", table_name="driver_trips")
    op.drop_constraint("fk_driver_trips_assignment_id", "driver_trips", type_="foreignkey")
    op.drop_column("driver_trips", "assignment_id")
    op.drop_table("driver_route_assignments")
    postgresql.ENUM(name="driver_route_assignment_status").drop(op.get_bind(), checkfirst=True)
    postgresql.ENUM(name="driver_route_assignment_type").drop(op.get_bind(), checkfirst=True)
