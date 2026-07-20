import logging
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverOperationalStatus, DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.transit_network import Route
from app.models.user import User, UserRole
from app.schemas.driver import (
    DriverLocationEventDTO,
    DriverLocationUploadResponseDTO,
    DriverOperationalStatusUpdateRequestDTO,
    DriverRouteDTO,
    DriverShiftSummaryDTO,
    DriverTripDTO,
    DriverTripHistoryResponseDTO,
    DriverVehicleDTO,
)
from app.services.auth_service import AuthService
from app.services.token_service import TokenService

logger = logging.getLogger(__name__)


class DriverService:
    max_location_age = timedelta(hours=6)
    max_future_skew = timedelta(seconds=60)

    def __init__(self, db: Session, settings: Settings, access_token: str) -> None:
        self.db = db
        self.settings = settings
        self.access_token = access_token
        self.user = self._driver_user()

    def vehicles(self) -> list[DriverVehicleDTO]:
        records = self.db.scalars(
            select(Vehicle)
            .where(Vehicle.is_active.is_(True), Vehicle.assigned_driver_user_id == self.user.id)
            .order_by(Vehicle.vehicle_code)
        ).all()
        return [self._vehicle_dto(item) for item in records]

    def routes(self) -> list[DriverRouteDTO]:
        records = self.db.scalars(select(Route).where(Route.is_active.is_(True)).order_by(Route.id)).all()
        return [self._route_dto(item) for item in records]

    def active_trip(self) -> DriverTripDTO | None:
        trip = self.db.scalar(
            select(DriverTrip).where(
                DriverTrip.driver_user_id == self.user.id,
                DriverTrip.status == DriverTripStatus.active,
            )
        )
        return self._trip_dto(trip) if trip else None

    def trip_history(self, limit: int = 20) -> DriverTripHistoryResponseDTO:
        trips = list(self.db.scalars(
            select(DriverTrip)
            .where(DriverTrip.driver_user_id == self.user.id)
            .order_by(DriverTrip.started_at.desc())
            .limit(limit)
        ).all())
        completed = [trip for trip in trips if trip.ended_at is not None]
        total_seconds = sum(
            max(0, int((trip.ended_at - trip.started_at).total_seconds()))
            for trip in completed
        )
        return DriverTripHistoryResponseDTO(
            trips=[self._trip_dto(trip) for trip in trips],
            summary=DriverShiftSummaryDTO(
                trip_count=len(trips),
                completed_trip_count=len(completed),
                total_service_seconds=total_seconds,
                last_trip_ended_at=max((trip.ended_at for trip in completed), default=None),
            ),
        )

    def start_trip(self, vehicle_id: str, route_id: str) -> DriverTripDTO:
        existing = self.active_trip()
        if existing is not None:
            raise self._conflict("Driver already has an active trip.")

        vehicle = self.db.get(Vehicle, vehicle_id)
        if vehicle is None:
            raise self._not_found("Vehicle not found.")
        if not vehicle.is_active:
            raise self._bad_request("Vehicle is inactive.")
        if vehicle.assigned_driver_user_id != self.user.id:
            raise self._forbidden()

        route = self.db.get(Route, route_id)
        if route is None or not route.is_active:
            raise self._bad_request("Route is inactive or missing.")

        vehicle_trip = self.db.scalar(
            select(DriverTrip).where(
                DriverTrip.vehicle_id == vehicle.id,
                DriverTrip.status == DriverTripStatus.active,
            )
        )
        if vehicle_trip is not None:
            raise self._conflict("Vehicle already has an active trip.")

        trip = DriverTrip(
            driver_user_id=self.user.id,
            vehicle_id=vehicle.id,
            route_id=route.id,
            status=DriverTripStatus.active,
            operational_status=DriverOperationalStatus.in_service,
            passenger_note=None,
            operational_status_updated_at=datetime.now(timezone.utc),
            started_at=datetime.now(timezone.utc),
        )
        self.db.add(trip)
        self.db.commit()
        self.db.refresh(trip)
        logger.info("Driver trip started: trip_id=%s vehicle_id=%s route_id=%s", trip.id, vehicle.id, route.id)
        return self._trip_dto(trip)

    def upload_locations(self, trip_id: str, events: list[DriverLocationEventDTO]) -> DriverLocationUploadResponseDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            raise self._bad_request("Trip is not active.")

        accepted: list[str] = []
        duplicates: list[str] = []
        now = datetime.now(timezone.utc)
        logger.info("Location batch received: trip_id=%s count=%s", trip.id, len(events))
        for event in events:
            self._validate_location_time(event.recorded_at, now)
            existing = self.db.scalar(select(VehicleLocation).where(VehicleLocation.client_event_id == event.client_event_id))
            if existing is not None:
                duplicates.append(event.client_event_id)
                continue
            self.db.add(
                VehicleLocation(
                    trip_id=trip.id,
                    vehicle_id=trip.vehicle_id,
                    route_id=trip.route_id,
                    client_event_id=event.client_event_id,
                    latitude=event.latitude,
                    longitude=event.longitude,
                    horizontal_accuracy=event.horizontal_accuracy,
                    speed=event.speed,
                    heading=event.heading,
                    recorded_at=self._utc(event.recorded_at),
                )
            )
            trip.last_location_at = self._utc(event.recorded_at)
            accepted.append(event.client_event_id)
        self.db.commit()
        logger.info("Location batch processed: trip_id=%s accepted=%s duplicates=%s", trip.id, len(accepted), len(duplicates))
        return DriverLocationUploadResponseDTO(accepted_event_ids=accepted, duplicate_event_ids=duplicates)

    def end_trip(self, trip_id: str, final_location: DriverLocationEventDTO | None = None) -> DriverTripDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            return self._trip_dto(trip)
        if final_location is not None:
            self.upload_locations(trip.id, [final_location])
            trip = self._owned_trip(trip_id)
        trip.status = DriverTripStatus.ended
        trip.ended_at = datetime.now(timezone.utc)
        self.db.commit()
        self.db.refresh(trip)
        logger.info("Driver trip ended: trip_id=%s vehicle_id=%s", trip.id, trip.vehicle_id)
        return self._trip_dto(trip)

    def update_operational_status(self, trip_id: str, request: DriverOperationalStatusUpdateRequestDTO) -> DriverTripDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            raise self._bad_request("Trip is not active.")

        trip.operational_status = request.status
        trip.passenger_note = request.passenger_note
        trip.operational_status_updated_at = datetime.now(timezone.utc)
        self.db.commit()
        self.db.refresh(trip)
        logger.info("Driver operational status updated: trip_id=%s status=%s", trip.id, request.status.value)
        return self._trip_dto(trip)

    def _driver_user(self) -> User:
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
        if user.role != UserRole.driver:
            raise self._forbidden()
        return user

    def _owned_trip(self, trip_id: str) -> DriverTrip:
        trip = self.db.get(DriverTrip, trip_id)
        if trip is None:
            raise self._not_found("Trip not found.")
        if trip.driver_user_id != self.user.id:
            raise self._forbidden()
        return trip

    def _validate_location_time(self, recorded_at: datetime, now: datetime) -> None:
        recorded_at = self._utc(recorded_at)
        if recorded_at > now + self.max_future_skew:
            raise self._bad_request("Location timestamp is too far in the future.")
        if recorded_at < now - self.max_location_age:
            raise self._bad_request("Location timestamp is too old.")

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)

    def _trip_dto(self, trip: DriverTrip) -> DriverTripDTO:
        return DriverTripDTO(
            id=trip.id,
            driver_user_id=trip.driver_user_id,
            vehicle=self._vehicle_dto(trip.vehicle),
            route=self._route_dto(trip.route),
            status=trip.status.value,
            started_at=trip.started_at,
            ended_at=trip.ended_at,
            last_location_at=trip.last_location_at,
            operational_status=trip.operational_status.value,
            passenger_note=trip.passenger_note,
            operational_status_updated_at=trip.operational_status_updated_at,
        )

    def _vehicle_dto(self, vehicle: Vehicle) -> DriverVehicleDTO:
        return DriverVehicleDTO(id=vehicle.id, vehicle_code=vehicle.vehicle_code, display_name=vehicle.display_name)

    def _route_dto(self, route: Route) -> DriverRouteDTO:
        return DriverRouteDTO(
            id=route.id,
            display_name=route.display_name,
            origin_name=route.origin_name,
            destination_name=route.destination_name,
            direction=route.direction,
            color=route.color,
            is_active=route.is_active,
        )

    def _bad_request(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=detail)

    def _conflict(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_409_CONFLICT, detail=detail)

    def _forbidden(self) -> HTTPException:
        return HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Driver access required.")

    def _not_found(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=detail)
