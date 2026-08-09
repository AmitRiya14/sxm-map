"""admin and driver control center; remove operations role

Revision ID: 0012_admin_driver_control
Revises: 0011_driver_assignments
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision: str = "0012_admin_driver_control"
down_revision: Union[str, None] = "0011_driver_assignments"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # Operations was a temporary role. Its duties now belong to Admin.
    op.execute("UPDATE users SET role = 'admin' WHERE role::text = 'operations'")
    op.execute("ALTER TYPE user_role RENAME TO user_role_with_operations")
    postgresql.ENUM("passenger", "driver", "admin", name="user_role").create(op.get_bind())
    op.execute("ALTER TABLE users ALTER COLUMN role TYPE user_role USING role::text::user_role")
    op.execute("DROP TYPE user_role_with_operations")

    op.add_column("users", sa.Column("phone_number", sa.String(40), nullable=True))
    op.add_column("users", sa.Column("preferred_contact_method", sa.String(40), nullable=True))

    op.add_column("driver_route_assignments", sa.Column("acknowledgement_checks", postgresql.JSONB(), nullable=True))
    op.add_column("driver_route_assignments", sa.Column("replaces_assignment_id", sa.String(36), nullable=True))
    op.add_column("driver_route_assignments", sa.Column("override_confirmed_at", sa.DateTime(timezone=True), nullable=True))
    op.create_foreign_key(
        "fk_driver_route_assignments_replaces", "driver_route_assignments", "driver_route_assignments",
        ["replaces_assignment_id"], ["id"], ondelete="SET NULL",
    )
    op.create_index("ix_driver_route_assignments_replaces_assignment_id", "driver_route_assignments", ["replaces_assignment_id"])

    op.add_column("driver_trips", sa.Column("operational_reason", sa.String(80), nullable=True))

    op.add_column("routes", sa.Column("driver_notes", sa.Text(), nullable=True))
    op.add_column("routes", sa.Column("turnaround_instructions", sa.Text(), nullable=True))
    op.add_column("routes", sa.Column("service_status", sa.String(32), nullable=False, server_default="active"))
    op.add_column("routes", sa.Column("service_status_reason", sa.Text(), nullable=True))
    op.add_column("routes", sa.Column("service_status_updated_at", sa.DateTime(timezone=True), nullable=True))
    op.create_index("ix_routes_service_status", "routes", ["service_status"])
    op.alter_column("routes", "service_status", server_default=None)

    op.add_column("pickup_points", sa.Column("approval_status", sa.String(24), nullable=False, server_default="approved"))
    op.add_column("pickup_points", sa.Column("reviewed_by_admin_user_id", sa.String(36), nullable=True))
    op.add_column("pickup_points", sa.Column("reviewed_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("pickup_points", sa.Column("review_note", sa.Text(), nullable=True))
    op.create_foreign_key(
        "fk_pickup_points_reviewed_by_admin", "pickup_points", "users", ["reviewed_by_admin_user_id"], ["id"]
    )
    op.create_index("ix_pickup_points_approval_status", "pickup_points", ["approval_status"])
    op.alter_column("pickup_points", "approval_status", server_default=None)

    op.create_table(
        "driver_pre_trip_checks",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("driver_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("assignment_id", sa.String(36), sa.ForeignKey("driver_route_assignments.id", ondelete="CASCADE"), nullable=False),
        sa.Column("vehicle_id", sa.String(80), sa.ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("checks", postgresql.JSONB(), nullable=False),
        sa.Column("passed", sa.Boolean(), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("completed_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    for column in ("driver_user_id", "assignment_id", "vehicle_id", "passed"):
        op.create_index(f"ix_driver_pre_trip_checks_{column}", "driver_pre_trip_checks", [column])
    op.create_index("ix_driver_pre_trip_driver_assignment", "driver_pre_trip_checks", ["driver_user_id", "assignment_id"])

    op.create_table(
        "driver_route_change_requests",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("driver_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("current_assignment_id", sa.String(36), sa.ForeignKey("driver_route_assignments.id", ondelete="SET NULL"), nullable=True),
        sa.Column("requested_route_id", sa.String(120), sa.ForeignKey("routes.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("reason", sa.String(80), nullable=False),
        sa.Column("driver_note", sa.Text(), nullable=True),
        sa.Column("status", sa.String(24), nullable=False),
        sa.Column("reviewed_by_admin_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
        sa.Column("admin_note", sa.Text(), nullable=True),
        sa.Column("resulting_assignment_id", sa.String(36), sa.ForeignKey("driver_route_assignments.id", ondelete="SET NULL"), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("reviewed_at", sa.DateTime(timezone=True), nullable=True),
    )
    for column in ("driver_user_id", "requested_route_id", "status"):
        op.create_index(f"ix_driver_route_change_requests_{column}", "driver_route_change_requests", [column])
    op.create_index("ix_driver_route_change_requests_driver_status", "driver_route_change_requests", ["driver_user_id", "status"])

    op.create_table(
        "driver_route_issues",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("driver_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("trip_id", sa.String(36), sa.ForeignKey("driver_trips.id", ondelete="SET NULL"), nullable=True),
        sa.Column("route_id", sa.String(120), sa.ForeignKey("routes.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("category", sa.String(60), nullable=False),
        sa.Column("description", sa.Text(), nullable=False),
        sa.Column("latitude", sa.Float(), nullable=True),
        sa.Column("longitude", sa.Float(), nullable=True),
        sa.Column("status", sa.String(24), nullable=False),
        sa.Column("reviewed_by_admin_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
        sa.Column("admin_note", sa.Text(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("reviewed_at", sa.DateTime(timezone=True), nullable=True),
    )
    for column in ("driver_user_id", "trip_id", "route_id", "category", "status"):
        op.create_index(f"ix_driver_route_issues_{column}", "driver_route_issues", [column])
    op.create_index("ix_driver_route_issues_route_status", "driver_route_issues", ["route_id", "status"])

    op.create_table(
        "network_versions",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("version", sa.String(80), nullable=False),
        sa.Column("status", sa.String(24), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("snapshot", postgresql.JSONB(), nullable=False),
        sa.Column("published_by_admin_user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("published_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_network_versions_version", "network_versions", ["version"], unique=True)
    op.create_index("ix_network_versions_status", "network_versions", ["status"])


def downgrade() -> None:
    op.drop_table("network_versions")
    op.drop_table("driver_route_issues")
    op.drop_table("driver_route_change_requests")
    op.drop_table("driver_pre_trip_checks")

    op.drop_index("ix_pickup_points_approval_status", table_name="pickup_points")
    op.drop_constraint("fk_pickup_points_reviewed_by_admin", "pickup_points", type_="foreignkey")
    op.drop_column("pickup_points", "review_note")
    op.drop_column("pickup_points", "reviewed_at")
    op.drop_column("pickup_points", "reviewed_by_admin_user_id")
    op.drop_column("pickup_points", "approval_status")

    op.drop_index("ix_routes_service_status", table_name="routes")
    op.drop_column("routes", "service_status_updated_at")
    op.drop_column("routes", "service_status_reason")
    op.drop_column("routes", "service_status")
    op.drop_column("routes", "turnaround_instructions")
    op.drop_column("routes", "driver_notes")
    op.drop_column("driver_trips", "operational_reason")

    op.drop_index("ix_driver_route_assignments_replaces_assignment_id", table_name="driver_route_assignments")
    op.drop_constraint("fk_driver_route_assignments_replaces", "driver_route_assignments", type_="foreignkey")
    op.drop_column("driver_route_assignments", "override_confirmed_at")
    op.drop_column("driver_route_assignments", "replaces_assignment_id")
    op.drop_column("driver_route_assignments", "acknowledgement_checks")
    op.drop_column("users", "preferred_contact_method")
    op.drop_column("users", "phone_number")

    op.execute("ALTER TYPE user_role RENAME TO user_role_without_operations")
    postgresql.ENUM("passenger", "driver", "admin", "operations", name="user_role").create(op.get_bind())
    op.execute("ALTER TABLE users ALTER COLUMN role TYPE user_role USING role::text::user_role")
    op.execute("DROP TYPE user_role_without_operations")
