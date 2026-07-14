import logging

from app.config import get_settings
from app.database import SessionLocal
from app.services.stale_trip_service import StaleTripService

logger = logging.getLogger(__name__)


def main() -> None:
    settings = get_settings()
    logging.basicConfig(level=settings.log_level.upper())
    with SessionLocal() as db:
        expired_count = StaleTripService(db, settings).expire_eligible_trips()
    logger.info("Stale trip maintenance complete: expired=%s", expired_count)


if __name__ == "__main__":
    main()
