"""pickup boarding metadata

Revision ID: 0006_pickup_boarding_metadata
Revises: 0005_ops_status_reports
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

revision: str = "0006_pickup_boarding_metadata"
down_revision: Union[str, None] = "0005_ops_status_reports"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column("pickup_points", sa.Column("side_of_road", sa.String(40), nullable=False, server_default="unknown"))
    op.add_column("pickup_points", sa.Column("boarding_landmark", sa.String(240), nullable=True))
    op.add_column("pickup_points", sa.Column("boarding_instructions", sa.Text(), nullable=True))
    op.add_column("pickup_points", sa.Column("safety_note", sa.Text(), nullable=True))
    op.alter_column("pickup_points", "side_of_road", server_default=None)


def downgrade() -> None:
    op.drop_column("pickup_points", "safety_note")
    op.drop_column("pickup_points", "boarding_instructions")
    op.drop_column("pickup_points", "boarding_landmark")
    op.drop_column("pickup_points", "side_of_road")
