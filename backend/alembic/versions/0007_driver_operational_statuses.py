"""align driver operational statuses with the Driver product"""

from alembic import op


revision = "0007_driver_operational_statuses"
down_revision = "0006_pickup_boarding_metadata"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("ALTER TYPE driver_operational_status RENAME VALUE 'temporarily_unavailable' TO 'breakdown'")
    op.execute("ALTER TYPE driver_operational_status RENAME VALUE 'ending_service' TO 'out_of_service'")
    op.execute("ALTER TYPE driver_operational_status ADD VALUE IF NOT EXISTS 'emergency'")


def downgrade() -> None:
    op.execute("UPDATE driver_trips SET operational_status = 'out_of_service' WHERE operational_status = 'emergency'")
    op.execute("ALTER TYPE driver_operational_status RENAME VALUE 'breakdown' TO 'temporarily_unavailable'")
    op.execute("ALTER TYPE driver_operational_status RENAME VALUE 'out_of_service' TO 'ending_service'")
