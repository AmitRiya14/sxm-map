"""link passenger reports to signed-in users

Revision ID: 0009_passenger_report_owners
Revises: 0008_password_reset_tokens
"""

from alembic import op
import sqlalchemy as sa

revision = "0009_passenger_report_owners"
down_revision = "0008_password_reset_tokens"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("passenger_reports", sa.Column("user_id", sa.String(length=36), nullable=True))
    op.create_index("ix_passenger_reports_user_id", "passenger_reports", ["user_id"])
    op.create_foreign_key("fk_passenger_reports_user_id", "passenger_reports", "users", ["user_id"], ["id"], ondelete="SET NULL")


def downgrade() -> None:
    op.drop_constraint("fk_passenger_reports_user_id", "passenger_reports", type_="foreignkey")
    op.drop_index("ix_passenger_reports_user_id", table_name="passenger_reports")
    op.drop_column("passenger_reports", "user_id")
