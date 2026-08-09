import logging
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverTrip, DriverTripStatus, VehicleLocation

logger = logging.getLogger(__name__)


class StaleTripService:
    def __init__(self, db: Session, settings: Settings) -> None:
        self.db = db
        self.settings = settings

    def expire_eligible_trips(self, *, now: datetime | None = None) -> int:
        now = now or datetime.now(timezone.utc)
        expired = 0
        for trip in self.eligible_stale_trips(now=now):
            self._expire(trip, now)
            expired += 1
        self.db.commit()
        if expired:
            logger.warning("Stale driver trips expired: count=%s reason=stale_timeout", expired)
        return expired

    def expire_one_stale_trip(self, trip_id: str, *, now: datetime | None = None) -> bool:
        now = now or datetime.now(timezone.utc)
        trip = self.db.get(DriverTrip, trip_id)
        if trip is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Trip not found.")
        if trip.status != DriverTripStatus.active:
            return False
        if not self._is_auto_expire_eligible(trip, now):
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Trip is not stale enough to expire.")

        self._expire(trip, now)
        self.db.commit()
        logger.warning("Stale driver trip expired: trip_id=%s reason=stale_timeout", trip.id)
        return True

    def eligible_stale_trips(self, *, now: datetime | None = None) -> list[DriverTrip]:
        now = now or datetime.now(timezone.utc)
        trips = self.db.scalars(select(DriverTrip).where(
            DriverTrip.status == DriverTripStatus.active,
            DriverTrip.location_sharing_status == "sharing",
        )).all()
        return [trip for trip in trips if self._is_auto_expire_eligible(trip, now)]

    def stale_trip_count(self, *, now: datetime | None = None) -> int:
        now = now or datetime.now(timezone.utc)
        cutoff = now - timedelta(seconds=self.settings.trip_stale_warning_seconds)
        trips = self.db.scalars(select(DriverTrip).where(
            DriverTrip.status == DriverTripStatus.active,
            DriverTrip.location_sharing_status == "sharing",
        )).all()
        return sum(1 for trip in trips if self._last_activity_at(trip) < cutoff)

    def _is_auto_expire_eligible(self, trip: DriverTrip, now: datetime) -> bool:
        if trip.location_sharing_status != "sharing":
            return False
        cutoff = now - timedelta(seconds=self.settings.trip_auto_expire_seconds)
        return self._last_activity_at(trip) < cutoff

    def _last_activity_at(self, trip: DriverTrip) -> datetime:
        latest_received_at = self.db.scalar(
            select(func.max(VehicleLocation.received_at)).where(VehicleLocation.trip_id == trip.id)
        )
        values = [value for value in [latest_received_at, trip.last_location_at, trip.started_at] if value is not None]
        return max(self._utc(value) for value in values)

    def _expire(self, trip: DriverTrip, now: datetime) -> None:
        trip.status = DriverTripStatus.ended
        trip.ended_at = now

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)
