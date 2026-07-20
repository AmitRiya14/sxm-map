import secrets
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import func, select, text
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.transit_network import Route
from app.models.user import AccountStatus, User, UserRole
from app.models.audit_log import AuditLog
from app.schemas.admin import (
    AdminDriverAccountDTO,
    AdminDriverAccountsResponseDTO,
    AdminDriverCreateRequestDTO,
    AdminFleetResponseDTO,
    AdminFleetVehicleDTO,
    AdminOperationsSummaryDTO,
    AdminOperationalStatisticsDTO,
    AdminTripsResponseDTO,
    AdminTripSummaryDTO,
    ExpireStaleTripResponseDTO,
    AdminVehicleDTO,
    AdminVehiclesResponseDTO,
    AdminVehicleWriteRequestDTO,
    AdminVehiclePatchRequestDTO,
    AdminAuditLogDTO,
    AdminAuditLogsResponseDTO,
)
from app.services.auth_service import AuthService
from app.services.live_vehicle_service import LiveVehicleService
from app.services.password_service import PasswordService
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
        self.audit_action("trip.expire", "trip", trip_id, "expired" if expired else "already inactive")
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

    def driver_accounts(self, status_filter: AccountStatus | None = None) -> AdminDriverAccountsResponseDTO:
        statement = select(User).where(User.role == UserRole.driver).order_by(User.created_at.desc())
        if status_filter is not None:
            statement = statement.where(User.account_status == status_filter)
        return AdminDriverAccountsResponseDTO(
            drivers=[self._driver_account_dto(user) for user in self.db.scalars(statement).all()]
        )

    def create_driver(self, request: AdminDriverCreateRequestDTO) -> AdminDriverAccountDTO:
        self._require_full_admin()
        existing = self.db.scalar(select(User).where(User.email == request.email))
        if existing is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="An account with this email already exists.")
        vehicles = self._validated_vehicles(request.assigned_vehicle_ids)
        user = User(
            email=request.email,
            display_name=request.display_name,
            password_hash=PasswordService().hash_password(secrets.token_urlsafe(48)),
            role=UserRole.driver,
            account_status=AccountStatus.pending,
            assigned_driver_id=None,
            assigned_vehicle_ids=",".join(vehicle.id for vehicle in vehicles),
            is_active=True,
        )
        self.db.add(user)
        self.db.flush()
        user.assigned_driver_id = user.id
        self._apply_vehicle_assignments(user, vehicles)
        self.db.commit()
        self.db.refresh(user)
        return self._driver_account_dto(user)

    def update_driver_status(self, driver_id: str, account_status: AccountStatus) -> AdminDriverAccountDTO:
        self._require_full_admin()
        user = self._driver(driver_id)
        user.account_status = account_status
        if account_status == AccountStatus.disabled:
            user.is_active = False
        else:
            user.is_active = True
        self.db.commit()
        self.db.refresh(user)
        return self._driver_account_dto(user)

    def update_driver_assignments(self, driver_id: str, vehicle_ids: list[str]) -> AdminDriverAccountDTO:
        self._require_full_admin()
        user = self._driver(driver_id)
        vehicles = self._validated_vehicles(vehicle_ids)
        user.assigned_vehicle_ids = ",".join(vehicle.id for vehicle in vehicles)
        self._apply_vehicle_assignments(user, vehicles)
        self.db.commit()
        self.db.refresh(user)
        return self._driver_account_dto(user)

    def vehicles(self) -> AdminVehiclesResponseDTO:
        records = self.db.scalars(select(Vehicle).order_by(Vehicle.vehicle_code)).all()
        return AdminVehiclesResponseDTO(vehicles=[self._vehicle_dto(vehicle) for vehicle in records])

    def create_vehicle(self, request: AdminVehicleWriteRequestDTO) -> AdminVehicleDTO:
        self._require_full_admin()
        if self.db.get(Vehicle, request.id) is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Vehicle ID already exists.")
        if self.db.scalar(select(Vehicle).where(Vehicle.vehicle_code == request.vehicle_code.strip())) is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Vehicle code already exists.")
        driver = self._optional_driver(request.assigned_driver_user_id)
        vehicle = Vehicle(
            id=request.id.strip(),
            vehicle_code=request.vehicle_code.strip(),
            display_name=request.display_name.strip(),
            assigned_driver_user_id=driver.id if driver else None,
            is_active=request.is_active,
        )
        self.db.add(vehicle)
        if driver is not None:
            self._sync_user_vehicle_list(driver)
        self.db.commit()
        self.db.refresh(vehicle)
        if driver is not None:
            self._sync_user_vehicle_list(driver)
            self.db.commit()
        return self._vehicle_dto(vehicle)

    def update_vehicle(self, vehicle_id: str, request: AdminVehiclePatchRequestDTO) -> AdminVehicleDTO:
        self._require_full_admin()
        vehicle = self.db.get(Vehicle, vehicle_id)
        if vehicle is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vehicle not found.")
        previous_driver = vehicle.assigned_driver
        if request.vehicle_code is not None:
            conflict = self.db.scalar(select(Vehicle).where(Vehicle.vehicle_code == request.vehicle_code.strip(), Vehicle.id != vehicle.id))
            if conflict is not None:
                raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Vehicle code already exists.")
            vehicle.vehicle_code = request.vehicle_code.strip()
        if request.display_name is not None:
            vehicle.display_name = request.display_name.strip()
        if request.clear_driver_assignment:
            vehicle.assigned_driver_user_id = None
        elif request.assigned_driver_user_id is not None:
            vehicle.assigned_driver_user_id = self._optional_driver(request.assigned_driver_user_id).id
        if request.is_active is not None:
            vehicle.is_active = request.is_active
        self.db.commit()
        self.db.refresh(vehicle)
        drivers_by_id = {driver.id: driver for driver in [previous_driver, vehicle.assigned_driver] if driver is not None}
        for driver in drivers_by_id.values():
            self._sync_user_vehicle_list(driver)
        self.db.commit()
        return self._vehicle_dto(vehicle)

    def fleet(self) -> AdminFleetResponseDTO:
        now = datetime.now(timezone.utc)
        vehicles = self.db.scalars(select(Vehicle).order_by(Vehicle.vehicle_code)).all()
        return AdminFleetResponseDTO(vehicles=[self._fleet_vehicle_dto(vehicle, now) for vehicle in vehicles])

    def operational_statistics(self) -> AdminOperationalStatisticsDTO:
        active_route_count = self._count(select(func.count()).select_from(Route).where(Route.is_active.is_(True)))
        covered_route_count = self._count(
            select(func.count(func.distinct(DriverTrip.route_id))).where(DriverTrip.status == DriverTripStatus.active)
        )
        return AdminOperationalStatisticsDTO(
            generated_at=datetime.now(timezone.utc),
            total_trips=self._count(select(func.count()).select_from(DriverTrip)),
            completed_trips=self._count(select(func.count()).select_from(DriverTrip).where(DriverTrip.status == DriverTripStatus.ended)),
            active_trips=self._count(select(func.count()).select_from(DriverTrip).where(DriverTrip.status == DriverTripStatus.active)),
            total_location_events=self._count(select(func.count()).select_from(VehicleLocation)),
            active_routes_with_service=covered_route_count,
            active_route_count=active_route_count,
            route_coverage_percent=round((covered_route_count / active_route_count * 100) if active_route_count else 0, 1),
        )

    def _driver(self, driver_id: str) -> User:
        user = self.db.get(User, driver_id)
        if user is None or user.role != UserRole.driver:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Driver account not found.")
        return user

    def _optional_driver(self, driver_id: str | None) -> User | None:
        if driver_id is None:
            return None
        return self._driver(driver_id)

    def _sync_user_vehicle_list(self, user: User) -> None:
        vehicle_ids = self.db.scalars(
            select(Vehicle.id).where(Vehicle.assigned_driver_user_id == user.id).order_by(Vehicle.vehicle_code)
        ).all()
        user.assigned_vehicle_ids = ",".join(vehicle_ids)

    def _vehicle_dto(self, vehicle: Vehicle) -> AdminVehicleDTO:
        return AdminVehicleDTO(
            id=vehicle.id,
            vehicle_code=vehicle.vehicle_code,
            display_name=vehicle.display_name,
            assigned_driver_user_id=vehicle.assigned_driver_user_id,
            assigned_driver_display_name=vehicle.assigned_driver.display_name if vehicle.assigned_driver else None,
            is_active=vehicle.is_active,
        )

    def _fleet_vehicle_dto(self, vehicle: Vehicle, now: datetime) -> AdminFleetVehicleDTO:
        trip = self.db.scalar(select(DriverTrip).where(DriverTrip.vehicle_id == vehicle.id, DriverTrip.status == DriverTripStatus.active))
        location = None
        if trip is not None:
            location = self.db.scalar(
                select(VehicleLocation).where(VehicleLocation.trip_id == trip.id).order_by(VehicleLocation.received_at.desc()).limit(1)
            )
        fleet_status = "offline"
        if not vehicle.is_active:
            fleet_status = "out_of_service"
        elif trip is not None:
            if trip.operational_status.value in {"out_of_service", "breakdown", "emergency"}:
                fleet_status = "out_of_service"
            elif location is None:
                fleet_status = "offline"
            else:
                age = (now - self._utc(location.received_at)).total_seconds()
                if age >= self.settings.trip_stale_warning_seconds:
                    fleet_status = "stale"
                elif age >= self.settings.live_vehicle_max_age_seconds or trip.operational_status.value == "delayed":
                    fleet_status = "delayed"
                else:
                    fleet_status = "active"
        return AdminFleetVehicleDTO(
            vehicle_id=vehicle.id,
            vehicle_code=vehicle.vehicle_code,
            display_name=vehicle.display_name,
            fleet_status=fleet_status,
            operational_status=trip.operational_status.value if trip else None,
            route_id=trip.route_id if trip else None,
            route_display_name=trip.route.display_name if trip and trip.route else None,
            latitude=location.latitude if location else None,
            longitude=location.longitude if location else None,
            last_received_at=location.received_at if location else None,
            assigned_driver_display_name=vehicle.assigned_driver.display_name if vehicle.assigned_driver else None,
        )

    def _validated_vehicles(self, vehicle_ids: list[str]) -> list[Vehicle]:
        unique_ids = list(dict.fromkeys(vehicle_ids))
        vehicles = [self.db.get(Vehicle, vehicle_id) for vehicle_id in unique_ids]
        if any(vehicle is None or not vehicle.is_active for vehicle in vehicles):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="One or more vehicles are missing or inactive.")
        return [vehicle for vehicle in vehicles if vehicle is not None]

    def _apply_vehicle_assignments(self, user: User, vehicles: list[Vehicle]) -> None:
        selected_ids = {vehicle.id for vehicle in vehicles}
        currently_assigned = self.db.scalars(select(Vehicle).where(Vehicle.assigned_driver_user_id == user.id)).all()
        for vehicle in currently_assigned:
            if vehicle.id not in selected_ids:
                vehicle.assigned_driver_user_id = None
        for vehicle in vehicles:
            if vehicle.assigned_driver_user_id not in {None, user.id}:
                raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=f"Vehicle {vehicle.vehicle_code} is assigned to another Driver.")
            vehicle.assigned_driver_user_id = user.id

    def _driver_account_dto(self, user: User) -> AdminDriverAccountDTO:
        return AdminDriverAccountDTO(
            id=user.id,
            email=user.email,
            display_name=user.display_name,
            account_status=user.account_status.value,
            assigned_vehicle_ids=user.assigned_vehicle_id_list,
            created_at=user.created_at,
            updated_at=user.updated_at,
            last_login_at=user.last_login_at,
        )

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
        if user.role not in {UserRole.admin, UserRole.operations}:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admin access required.")
        return user

    def _require_full_admin(self) -> None:
        if self.user.role != UserRole.admin:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Full-admin permission required.")

    def audit_action(self, action: str, target_type: str, target_id: str | None, details: str | None = None) -> None:
        self.db.add(AuditLog(actor_user_id=self.user.id, actor_name=self.user.display_name, action=action, target_type=target_type, target_id=target_id, details=details))
        self.db.commit()

    def audit_logs(self) -> AdminAuditLogsResponseDTO:
        self._require_full_admin()
        records = self.db.scalars(select(AuditLog).order_by(AuditLog.created_at.desc()).limit(300)).all()
        return AdminAuditLogsResponseDTO(entries=[AdminAuditLogDTO(id=item.id, actor_name=item.actor_name, action=item.action, target_type=item.target_type, target_id=item.target_id, details=item.details, created_at=item.created_at) for item in records])

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)
