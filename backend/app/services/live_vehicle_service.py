import logging
from datetime import datetime, timedelta, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverTrip, DriverTripStatus, VehicleLocation
from app.schemas.live_vehicle import LiveVehicleDTO, LiveVehiclesResponseDTO

logger = logging.getLogger(__name__)


class LiveVehicleService:
    def __init__(self, db: Session, settings: Settings) -> None:
        self.db = db
        self.settings = settings

    def live_vehicles(self) -> LiveVehiclesResponseDTO:
        now = datetime.now(timezone.utc)
        trips = self.db.scalars(
            select(DriverTrip)
            .where(
                DriverTrip.status == DriverTripStatus.active,
                DriverTrip.ended_at.is_(None),
                DriverTrip.location_sharing_status == "sharing",
            )
            .order_by(DriverTrip.started_at)
        ).all()

        vehicles: list[LiveVehicleDTO] = []
        seen_vehicle_ids: set[str] = set()
        for trip in trips:
            if trip.vehicle_id in seen_vehicle_ids:
                continue
            if not trip.vehicle or not trip.vehicle.is_active or not trip.route or not trip.route.is_active:
                continue

            location = self._latest_valid_location(trip.id)
            if location is None:
                continue
            age = now - self._utc(location.received_at)
            if age > timedelta(seconds=self.settings.live_vehicle_max_age_seconds):
                continue

            seen_vehicle_ids.add(trip.vehicle_id)
            vehicles.append(
                LiveVehicleDTO(
                    vehicle_id=trip.vehicle.id,
                    vehicle_code=trip.vehicle.vehicle_code,
                    display_name=trip.vehicle.display_name,
                    route_id=trip.route.id,
                    latitude=location.latitude,
                    longitude=location.longitude,
                    heading=location.heading,
                    speed_mps=location.speed,
                    location_timestamp=self._safe_client_timestamp(location.recorded_at, now),
                    server_received_at=location.received_at,
                    trip_id=trip.id,
                    status="active",
                    freshness="fresh" if age < timedelta(seconds=self.settings.live_vehicle_max_age_seconds / 2) else "delayed",
                    operational_status=trip.operational_status.value,
                    passenger_note=trip.passenger_note,
                    operational_status_updated_at=trip.operational_status_updated_at,
                )
            )

        logger.info("Active vehicles returned: %s", len(vehicles))
        return LiveVehiclesResponseDTO(vehicles=vehicles)

    def _latest_valid_location(self, trip_id: str) -> VehicleLocation | None:
        locations = self.db.scalars(
            select(VehicleLocation)
            .where(VehicleLocation.trip_id == trip_id)
            .order_by(VehicleLocation.recorded_at.desc(), VehicleLocation.received_at.desc())
        ).all()
        for location in locations:
            if self._valid_coordinate(location.latitude, location.longitude):
                return location
        return None

    def _valid_coordinate(self, latitude: float, longitude: float) -> bool:
        return -90 <= latitude <= 90 and -180 <= longitude <= 180

    def _safe_client_timestamp(self, recorded_at: datetime, now: datetime) -> datetime:
        recorded_at = self._utc(recorded_at)
        return now if recorded_at > now else recorded_at

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)
