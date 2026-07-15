from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import func, select, text
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.transit_network import Route
from app.models.user import User, UserRole
from app.schemas.admin import AdminOperationsSummaryDTO, AdminTripsResponseDTO, AdminTripSummaryDTO, ExpireStaleTripResponseDTO
from app.services.auth_service import AuthService
from app.services.live_vehicle_service import LiveVehicleService
from app.services.stale_trip_service import StaleTripService
from app.services.token_service import TokenService


class AdminOperationsService:
    def __init__(self, db: Session, settings: Settings, access_token: str) -> None:
        self.db = db
        self.settings = settings
        self.access_token = access_token
        self.user = self._admin_user()

    def summary(self) -> AdminOperationsSummaryDTO:
        now = datetime.now(timezone.utc)
        recent_cutoff = now - timedelta(minutes=15)
        live_vehicle_count = len(LiveVehicleService(self.db, self.settings).live_vehicles().vehicles)
        fleet_last_location_at = self.db.scalar(select(func.max(VehicleLocation.received_at)))
        return AdminOperationsSummaryDTO(
            server_time=now,
            database_reachable=self._database_reachable(),
            active_trip_count=self._count(select(func.count()).select_from(DriverTrip).where(DriverTrip.status == DriverTripStatus.active)),
            live_vehicle_count=live_vehicle_count,
            stale_trip_count=StaleTripService(self.db, self.settings).stale_trip_count(now=now),
            vehicles_missing_recent_updates_count=self._vehicles_missing_recent_updates_count(now),
            location_events_recent_count=self._count(select(func.count()).select_from(VehicleLocation).where(VehicleLocation.received_at >= recent_cutoff)),
            fleet_last_location_at=fleet_last_location_at,
            active_route_count=self._count(select(func.count()).select_from(Route).where(Route.is_active.is_(True))),
            active_vehicle_count=self._count(select(func.count()).select_from(Vehicle).where(Vehicle.is_active.is_(True))),
        )

    def expire_stale_trip(self, trip_id: str) -> ExpireStaleTripResponseDTO:
        expired = StaleTripService(self.db, self.settings).expire_one_stale_trip(trip_id)
        return ExpireStaleTripResponseDTO(
            trip_id=trip_id,
            expired=expired,
            reason="stale_timeout" if expired else "already_inactive",
        )

    def trips(self, status_filter: str | None = None, vehicle_id: str | None = None, route_id: str | None = None) -> AdminTripsResponseDTO:
        now = datetime.now(timezone.utc)
        statement = select(DriverTrip).order_by(DriverTrip.started_at.desc()).limit(100)
        if vehicle_id:
            statement = statement.where(DriverTrip.vehicle_id == vehicle_id)
        if route_id:
            statement = statement.where(DriverTrip.route_id == route_id)
        trips = self.db.scalars(statement).all()
        summaries = [self._trip_summary(trip, now) for trip in trips]
        if status_filter == "active":
            summaries = [item for item in summaries if item.status == "active"]
        elif status_filter == "stale":
            summaries = [item for item in summaries if item.freshness_status == "stale"]
        return AdminTripsResponseDTO(trips=summaries)

    def _vehicles_missing_recent_updates_count(self, now: datetime) -> int:
        active_vehicles = self.db.scalars(select(Vehicle).where(Vehicle.is_active.is_(True))).all()
        live_cutoff = now - timedelta(seconds=self.settings.live_vehicle_max_age_seconds)
        latest_rows = self.db.execute(
            select(VehicleLocation.vehicle_id, func.max(VehicleLocation.received_at))
            .group_by(VehicleLocation.vehicle_id)
        ).all()
        latest_by_vehicle_id = {vehicle_id: received_at for vehicle_id, received_at in latest_rows}
        return sum(
            1
            for vehicle in active_vehicles
            if latest_by_vehicle_id.get(vehicle.id) is None or self._utc(latest_by_vehicle_id[vehicle.id]) < live_cutoff
        )

    def _database_reachable(self) -> bool:
        try:
            self.db.execute(text("SELECT 1"))
            return True
        except Exception:
            return False

    def _count(self, statement) -> int:
        value = self.db.scalar(statement)
        return int(value or 0)

    def _trip_summary(self, trip: DriverTrip, now: datetime) -> AdminTripSummaryDTO:
        server_last_received_at = self.db.scalar(
            select(func.max(VehicleLocation.received_at)).where(VehicleLocation.trip_id == trip.id)
        )
        age_seconds: int | None = None
        if server_last_received_at is not None:
            age_seconds = max(0, int((now - self._utc(server_last_received_at)).total_seconds()))
        freshness = self._freshness_status(trip, age_seconds)
        return AdminTripSummaryDTO(
            trip_id=trip.id,
            vehicle_id=trip.vehicle_id,
            vehicle_code=trip.vehicle.vehicle_code if trip.vehicle else trip.vehicle_id,
            route_id=trip.route_id,
            route_display_name=trip.route.display_name if trip.route else trip.route_id,
            status=trip.status.value,
            freshness_status=freshness,
            started_at=trip.started_at,
            ended_at=trip.ended_at,
            last_location_at=trip.last_location_at,
            server_last_received_at=server_last_received_at,
            location_age_seconds=age_seconds,
            visible_to_passengers=trip.status == DriverTripStatus.active and freshness in {"fresh", "delayed"},
            expiration_allowed=trip.status == DriverTripStatus.active and freshness == "stale",
            driver_display_identifier=trip.driver.display_name if trip.driver else None,
        )

    def _freshness_status(self, trip: DriverTrip, age_seconds: int | None) -> str:
        if trip.status != DriverTripStatus.active:
            return "ended"
        if age_seconds is None:
            age = int((datetime.now(timezone.utc) - self._utc(trip.started_at)).total_seconds())
        else:
            age = age_seconds
        if age >= self.settings.trip_auto_expire_seconds:
            return "stale"
        if age >= self.settings.trip_stale_warning_seconds:
            return "stale"
        if age >= self.settings.live_vehicle_max_age_seconds:
            return "delayed"
        return "fresh"

    def _admin_user(self) -> User:
        try:
            payload = TokenService(self.settings).decode_access_token(self.access_token)
        except InvalidTokenError:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized.")
        user_id = payload.get("sub")
        if not isinstance(user_id, str):
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized.")
        AuthService(self.db, self.settings).current_user(self.access_token)
        user = self.db.get(User, user_id)
        if user is None:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized.")
        if user.role != UserRole.admin:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admin access required.")
        return user

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)
