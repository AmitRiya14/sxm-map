"""service alerts

Revision ID: 0004_service_alerts
Revises: 0003_driver_trips
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision: str = "0004_service_alerts"
down_revision: Union[str, None] = "0003_driver_trips"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    severity = postgresql.ENUM("info", "warning", "severe", name="service_alert_severity", create_type=False)
    severity.create(op.get_bind(), checkfirst=True)

    op.create_table(
        "service_alerts",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("title", sa.String(160), nullable=False),
        sa.Column("message", sa.Text(), nullable=False),
        sa.Column("severity", severity, nullable=False),
        sa.Column("affected_route_ids", sa.JSON(), nullable=False),
        sa.Column("affected_route_group_ids", sa.JSON(), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_service_alerts_is_active", "service_alerts", ["is_active"])
    op.create_index("ix_service_alerts_starts_at", "service_alerts", ["starts_at"])
    op.create_index("ix_service_alerts_ends_at", "service_alerts", ["ends_at"])


def downgrade() -> None:
    op.drop_index("ix_service_alerts_ends_at", table_name="service_alerts")
    op.drop_index("ix_service_alerts_starts_at", table_name="service_alerts")
    op.drop_index("ix_service_alerts_is_active", table_name="service_alerts")
    op.drop_table("service_alerts")
    sa.Enum(name="service_alert_severity").drop(op.get_bind(), checkfirst=True)
