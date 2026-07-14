"""operational status and passenger reports

Revision ID: 0005_operational_status_and_passenger_reports
Revises: 0004_service_alerts
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision: str = "0005_operational_status_and_passenger_reports"
down_revision: Union[str, None] = "0004_service_alerts"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    operational_status = postgresql.ENUM(
        "in_service",
        "delayed",
        "full",
        "temporarily_unavailable",
        "ending_service",
        name="driver_operational_status",
        create_type=False,
    )
    operational_status.create(op.get_bind(), checkfirst=True)
    report_category = postgresql.ENUM(
        "wrong_route",
        "wrong_pickup_location",
        "unsafe_pickup_area",
        "missing_bus",
        "incorrect_vehicle_location",
        "incorrect_eta",
        "service_alert_issue",
        "app_problem",
        "other",
        name="passenger_report_category",
        create_type=False,
    )
    report_status = postgresql.ENUM(
        "new",
        "reviewing",
        "resolved",
        "dismissed",
        name="passenger_report_status",
        create_type=False,
    )
    report_category.create(op.get_bind(), checkfirst=True)
    report_status.create(op.get_bind(), checkfirst=True)

    op.add_column(
        "driver_trips",
        sa.Column("operational_status", operational_status, nullable=False, server_default="in_service"),
    )
    op.add_column("driver_trips", sa.Column("passenger_note", sa.String(180), nullable=True))
    op.add_column("driver_trips", sa.Column("operational_status_updated_at", sa.DateTime(timezone=True), nullable=True))
    op.alter_column("driver_trips", "operational_status", server_default=None)

    op.create_table(
        "passenger_reports",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("category", report_category, nullable=False),
        sa.Column("description", sa.Text(), nullable=False),
        sa.Column("contact_email", sa.String(254), nullable=True),
        sa.Column("route_id", sa.String(120), nullable=True),
        sa.Column("pickup_id", sa.String(120), nullable=True),
        sa.Column("vehicle_id", sa.String(80), nullable=True),
        sa.Column("trip_id", sa.String(36), nullable=True),
        sa.Column("service_alert_id", sa.String(36), nullable=True),
        sa.Column("source", sa.String(80), nullable=True),
        sa.Column("app_version", sa.String(40), nullable=True),
        sa.Column("app_environment", sa.String(40), nullable=True),
        sa.Column("status", report_status, nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("reviewed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("resolved_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("admin_note", sa.Text(), nullable=True),
    )
    op.create_index("ix_passenger_reports_category", "passenger_reports", ["category"])
    op.create_index("ix_passenger_reports_created_at", "passenger_reports", ["created_at"])
    op.create_index("ix_passenger_reports_route_id", "passenger_reports", ["route_id"])
    op.create_index("ix_passenger_reports_status", "passenger_reports", ["status"])


def downgrade() -> None:
    op.drop_index("ix_passenger_reports_status", table_name="passenger_reports")
    op.drop_index("ix_passenger_reports_route_id", table_name="passenger_reports")
    op.drop_index("ix_passenger_reports_created_at", table_name="passenger_reports")
    op.drop_index("ix_passenger_reports_category", table_name="passenger_reports")
    op.drop_table("passenger_reports")
    op.drop_column("driver_trips", "operational_status_updated_at")
    op.drop_column("driver_trips", "passenger_note")
    op.drop_column("driver_trips", "operational_status")
    sa.Enum(name="passenger_report_status").drop(op.get_bind(), checkfirst=True)
    sa.Enum(name="passenger_report_category").drop(op.get_bind(), checkfirst=True)
    sa.Enum(name="driver_operational_status").drop(op.get_bind(), checkfirst=True)
