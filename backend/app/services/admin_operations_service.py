import secrets
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import func, select, text
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.driver_route_assignment import (
    DriverRouteAssignment,
    DriverRouteAssignmentStatus,
    DriverRouteAssignmentType,
)
from app.models.transit_network import Route
from app.models.user import AccountStatus, User, UserRole
from app.models.audit_log import AuditLog
from app.models.driver_admin import DriverPreTripCheck, DriverRouteChangeRequest, DriverRouteIssue
from app.schemas.admin import (
    AdminDriverAccountDTO,
    AdminDriverAccountsResponseDTO,
    AdminDriverCreateRequestDTO,
    AdminDriverRouteAssignmentCreateRequestDTO,
    AdminDriverRouteAssignmentDTO,
    AdminDriverRouteAssignmentPatchRequestDTO,
    AdminDriverRouteAssignmentsResponseDTO,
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
    AdminDriverContactUpdateRequestDTO,
    AdminDriverDetailDTO,
    AdminDriverPreTripCheckDTO,
    AdminRouteRosterDTO,
    AdminRouteRosterEntryDTO,
    AdminRouteRosterResponseDTO,
    AdminRosterWarningDTO,
    AdminRouteChangeReviewRequestDTO,
    AdminRouteChangeRequestDTO,
    AdminRouteIssuePatchRequestDTO,
    AdminRouteIssueDTO,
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

    def update_driver_contact(
        self, driver_id: str, request: AdminDriverContactUpdateRequestDTO
    ) -> AdminDriverAccountDTO:
        driver = self._driver(driver_id)
        driver.phone_number = request.phone_number.strip() if request.phone_number else None
        driver.preferred_contact_method = request.preferred_contact_method
        self.db.commit()
        self.db.refresh(driver)
        return self._driver_account_dto(driver)

    def driver_detail(self, driver_id: str) -> AdminDriverDetailDTO:
        driver = self._driver(driver_id)
        vehicles = self.db.scalars(
            select(Vehicle).where(Vehicle.assigned_driver_user_id == driver.id).order_by(Vehicle.vehicle_code)
        ).all()
        assignments = self.db.scalars(
            select(DriverRouteAssignment).where(DriverRouteAssignment.driver_user_id == driver.id)
            .order_by(DriverRouteAssignment.effective_from.desc()).limit(50)
        ).all()
        trips = self.db.scalars(
            select(DriverTrip).where(DriverTrip.driver_user_id == driver.id)
            .order_by(DriverTrip.started_at.desc()).limit(25)
        ).all()
        now = datetime.now(timezone.utc)
        active = next((item for item in trips if item.status == DriverTripStatus.active), None)
        latest_pre_trip = self.db.scalar(
            select(DriverPreTripCheck).where(DriverPreTripCheck.driver_user_id == driver.id)
            .order_by(DriverPreTripCheck.completed_at.desc())
        )
        return AdminDriverDetailDTO(
            driver=self._driver_account_dto(driver),
            assigned_vehicles=[self._vehicle_dto(item) for item in vehicles],
            assignments=[self._route_assignment_dto(item) for item in assignments],
            active_trip=self._trip_summary(active, now) if active else None,
            recent_trips=[self._trip_summary(item, now) for item in trips],
            latest_pre_trip_check=AdminDriverPreTripCheckDTO(
                id=latest_pre_trip.id,
                assignment_id=latest_pre_trip.assignment_id,
                vehicle_id=latest_pre_trip.vehicle_id,
                checks=latest_pre_trip.checks,
                passed=latest_pre_trip.passed,
                notes=latest_pre_trip.notes,
                completed_at=latest_pre_trip.completed_at,
            ) if latest_pre_trip else None,
        )

    def driver_route_assignments(
        self,
        driver_id: str | None = None,
        route_id: str | None = None,
        include_closed: bool = False,
    ) -> AdminDriverRouteAssignmentsResponseDTO:
        statement = select(DriverRouteAssignment).order_by(DriverRouteAssignment.effective_from.desc())
        if driver_id:
            statement = statement.where(DriverRouteAssignment.driver_user_id == driver_id)
        if route_id:
            statement = statement.where(DriverRouteAssignment.route_id == route_id)
        if not include_closed:
            statement = statement.where(DriverRouteAssignment.status.in_([
                DriverRouteAssignmentStatus.scheduled,
                DriverRouteAssignmentStatus.active,
            ]))
        records = self.db.scalars(statement.limit(300)).all()
        return AdminDriverRouteAssignmentsResponseDTO(assignments=[self._route_assignment_dto(item) for item in records])

    def create_driver_route_assignment(
        self, request: AdminDriverRouteAssignmentCreateRequestDTO
    ) -> AdminDriverRouteAssignmentDTO:
        self._require_full_admin()
        driver = self._driver(request.driver_user_id)
        if driver.account_status != AccountStatus.active or not driver.is_active:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Driver must have an active account.")
        vehicle = self.db.get(Vehicle, request.vehicle_id)
        if vehicle is None or not vehicle.is_active:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Vehicle is missing or inactive.")
        if vehicle.assigned_driver_user_id != driver.id:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Assign this vehicle to the Driver first.")
        route = self.db.get(Route, request.route_id)
        if route is None or not route.is_active:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Directional route is missing or inactive.")
        effective_from = self._utc(request.effective_from)
        effective_until = self._utc(request.effective_until) if request.effective_until else None
        if effective_until is not None and effective_until <= effective_from:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Assignment end must be after its start.")

        conflicts = self.db.scalars(select(DriverRouteAssignment).where(
            DriverRouteAssignment.status.in_([DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active]),
            (DriverRouteAssignment.driver_user_id == driver.id) | (DriverRouteAssignment.vehicle_id == vehicle.id),
        )).all()
        overlapping = [item for item in conflicts if self._assignments_overlap(item, effective_from, effective_until)]
        active_trip = self.db.scalar(select(DriverTrip).where(
            DriverTrip.driver_user_id == driver.id,
            DriverTrip.status == DriverTripStatus.active,
        ))
        if (
            active_trip is not None
            and request.assignment_type == DriverRouteAssignmentType.emergency.value
            and not request.confirm_emergency_override
        ):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Confirm the emergency override before queuing it.",
            )
        queue_after_active = active_trip is not None and request.queue_after_active
        emergency_override = (
            active_trip is not None
            and request.assignment_type == DriverRouteAssignmentType.emergency.value
            and request.confirm_emergency_override
        )
        if overlapping and not request.replace_current and not queue_after_active and not emergency_override:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Driver or vehicle already has an overlapping assignment. Choose replace current to reassign.",
            )
        replaced_assignment_id: str | None = None
        if overlapping and (queue_after_active or emergency_override):
            if request.replace_current:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Queue the next assignment without replacing the active trip.",
                )
            replaced_assignment_id = active_trip.assignment_id if active_trip else overlapping[0].id
        elif overlapping:
            active_assignment_ids = {item.id for item in overlapping}
            conflicting_active_trip = self.db.scalar(select(DriverTrip).where(
                DriverTrip.status == DriverTripStatus.active,
                DriverTrip.assignment_id.in_(active_assignment_ids),
            ))
            if conflicting_active_trip is not None:
                raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="End the active Driver shift before replacing its assignment.")
            for item in overlapping:
                item.status = DriverRouteAssignmentStatus.cancelled

        assignment = DriverRouteAssignment(
            driver_user_id=driver.id,
            vehicle_id=vehicle.id,
            route_id=route.id,
            assignment_type=DriverRouteAssignmentType(request.assignment_type),
            status=DriverRouteAssignmentStatus.scheduled,
            effective_from=effective_from,
            effective_until=effective_until,
            assigned_by_admin_user_id=self.user.id,
            replaces_assignment_id=replaced_assignment_id,
            override_confirmed_at=datetime.now(timezone.utc) if emergency_override else None,
            admin_notes=request.admin_notes.strip() if request.admin_notes else None,
        )
        self.db.add(assignment)
        self.db.commit()
        self.db.refresh(assignment)
        return self._route_assignment_dto(assignment)

    def route_roster(self) -> AdminRouteRosterResponseDTO:
        now = datetime.now(timezone.utc)
        routes = self.db.scalars(select(Route).where(Route.is_active.is_(True)).order_by(Route.display_name)).all()
        assignments = self.db.scalars(select(DriverRouteAssignment).where(
            DriverRouteAssignment.status.in_([DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active])
        ).order_by(DriverRouteAssignment.effective_from)).all()
        active_trips = self.db.scalars(select(DriverTrip).where(DriverTrip.status == DriverTripStatus.active)).all()
        trips_by_assignment = {trip.assignment_id: trip for trip in active_trips if trip.assignment_id}
        assignment_ids_with_history = set(self.db.scalars(
            select(DriverTrip.assignment_id).where(DriverTrip.assignment_id.is_not(None))
        ).all())
        roster: list[AdminRouteRosterDTO] = []
        warnings: list[AdminRosterWarningDTO] = []
        for assignment in assignments:
            if not assignment.vehicle.is_active or not assignment.route.is_active:
                warnings.append(AdminRosterWarningDTO(
                    code="inactive_assignment_resource",
                    message=f"{assignment.driver.display_name}'s assignment uses an inactive route or vehicle.",
                    route_id=assignment.route_id, driver_user_id=assignment.driver_user_id,
                    vehicle_id=assignment.vehicle_id, assignment_id=assignment.id,
                ))
        for route in routes:
            route_assignments = [item for item in assignments if item.route_id == route.id]
            current_or_upcoming = [
                item for item in route_assignments
                if item.effective_until is None or self._utc(item.effective_until) >= now
            ]
            entries: list[AdminRouteRosterEntryDTO] = []
            for assignment in current_or_upcoming:
                trip = trips_by_assignment.get(assignment.id)
                entries.append(AdminRouteRosterEntryDTO(
                    assignment=self._route_assignment_dto(assignment),
                    trip_status=trip.status.value if trip else None,
                    last_location_at=trip.last_location_at if trip else None,
                ))
                if assignment.driver_acknowledged_at is None:
                    warnings.append(AdminRosterWarningDTO(
                        code="assignment_not_acknowledged",
                        message=f"{assignment.driver.display_name} has not acknowledged {route.display_name}.",
                        route_id=route.id, driver_user_id=assignment.driver_user_id,
                        vehicle_id=assignment.vehicle_id, assignment_id=assignment.id,
                    ))
                if (
                    assignment.status == DriverRouteAssignmentStatus.scheduled
                    and self._utc(assignment.effective_from) <= now - timedelta(minutes=30)
                    and assignment.id not in assignment_ids_with_history
                ):
                    warnings.append(AdminRosterWarningDTO(
                        code="missed_assignment",
                        message=f"{assignment.driver.display_name} has not started the scheduled {route.display_name} assignment.",
                        route_id=route.id, driver_user_id=assignment.driver_user_id,
                        vehicle_id=assignment.vehicle_id, assignment_id=assignment.id,
                    ))
            if not current_or_upcoming:
                warnings.append(AdminRosterWarningDTO(
                    code="route_without_driver",
                    message=f"{route.display_name} has no current or upcoming Driver.",
                    route_id=route.id,
                ))
            roster.append(AdminRouteRosterDTO(
                route_id=route.id, route_display_name=route.display_name, route_direction=route.direction,
                service_status=route.service_status, entries=entries,
            ))

        drivers = self.db.scalars(select(User).where(
            User.role == UserRole.driver, User.account_status == AccountStatus.active
        )).all()
        for driver in drivers:
            if not driver.assigned_vehicle_id_list:
                warnings.append(AdminRosterWarningDTO(
                    code="driver_without_vehicle", message=f"{driver.display_name} has no vehicle.",
                    driver_user_id=driver.id,
                ))
            if not any(item.driver_user_id == driver.id for item in assignments):
                warnings.append(AdminRosterWarningDTO(
                    code="driver_without_route", message=f"{driver.display_name} has no route assignment.",
                    driver_user_id=driver.id,
                ))
        for index, first in enumerate(assignments):
            for second in assignments[index + 1:]:
                second_end = self._utc(second.effective_until) if second.effective_until else None
                if not self._assignments_overlap(first, self._utc(second.effective_from), second_end):
                    continue
                if first.driver_user_id == second.driver_user_id:
                    warnings.append(AdminRosterWarningDTO(
                        code="driver_assignment_overlap",
                        message=f"{first.driver.display_name} has overlapping route assignments.",
                        driver_user_id=first.driver_user_id, assignment_id=second.id,
                    ))
                if first.vehicle_id == second.vehicle_id and first.driver_user_id != second.driver_user_id:
                    warnings.append(AdminRosterWarningDTO(
                        code="vehicle_assignment_overlap",
                        message=f"{first.vehicle.vehicle_code} is assigned to multiple Drivers.",
                        vehicle_id=first.vehicle_id, assignment_id=second.id,
                    ))
        stale_cutoff = now - timedelta(seconds=self.settings.trip_stale_warning_seconds)
        for trip in active_trips:
            if trip.location_sharing_status == "sharing" and (
                trip.last_location_at is None or self._utc(trip.last_location_at) < stale_cutoff
            ):
                warnings.append(AdminRosterWarningDTO(
                    code="driver_not_sending_locations",
                    message=f"{trip.driver.display_name} is not sending current locations.",
                    route_id=trip.route_id, driver_user_id=trip.driver_user_id,
                    vehicle_id=trip.vehicle_id, assignment_id=trip.assignment_id,
                ))
        return AdminRouteRosterResponseDTO(routes=roster, warnings=warnings)

    def route_change_requests(self, status_filter: str | None = None) -> list[AdminRouteChangeRequestDTO]:
        statement = select(DriverRouteChangeRequest).order_by(DriverRouteChangeRequest.created_at.desc())
        if status_filter:
            statement = statement.where(DriverRouteChangeRequest.status == status_filter)
        return [self._route_change_request_dto(item) for item in self.db.scalars(statement.limit(200)).all()]

    def review_route_change_request(
        self, request_id: str, request: AdminRouteChangeReviewRequestDTO
    ) -> AdminRouteChangeRequestDTO:
        item = self.db.get(DriverRouteChangeRequest, request_id)
        if item is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Route-change request not found.")
        if item.status != "pending":
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Route-change request was already reviewed.")
        if request.status == "approved":
            current = self.db.get(DriverRouteAssignment, item.current_assignment_id) if item.current_assignment_id else None
            vehicle_id = request.vehicle_id or (current.vehicle_id if current else None)
            if vehicle_id is None:
                raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Choose a vehicle for the approved assignment.")
            active_trip = self.db.scalar(select(DriverTrip).where(
                DriverTrip.driver_user_id == item.driver_user_id,
                DriverTrip.status == DriverTripStatus.active,
            ))
            created = self.create_driver_route_assignment(AdminDriverRouteAssignmentCreateRequestDTO(
                driver_user_id=item.driver_user_id, vehicle_id=vehicle_id, route_id=item.requested_route_id,
                assignment_type="temporary", effective_from=request.effective_from or datetime.now(timezone.utc),
                effective_until=request.effective_until, admin_notes=request.admin_note,
                replace_current=active_trip is None, queue_after_active=active_trip is not None,
            ))
            item.resulting_assignment_id = created.id
        item.status = request.status
        item.admin_note = request.admin_note
        item.reviewed_by_admin_user_id = self.user.id
        item.reviewed_at = datetime.now(timezone.utc)
        self.db.commit()
        self.db.refresh(item)
        return self._route_change_request_dto(item)

    def route_issues(self, status_filter: str | None = None) -> list[AdminRouteIssueDTO]:
        statement = select(DriverRouteIssue).order_by(DriverRouteIssue.created_at.desc())
        if status_filter:
            statement = statement.where(DriverRouteIssue.status == status_filter)
        return [self._route_issue_dto(item) for item in self.db.scalars(statement.limit(200)).all()]

    def update_route_issue(self, issue_id: str, request: AdminRouteIssuePatchRequestDTO) -> AdminRouteIssueDTO:
        item = self.db.get(DriverRouteIssue, issue_id)
        if item is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Route issue not found.")
        item.status = request.status
        item.admin_note = request.admin_note
        item.reviewed_by_admin_user_id = self.user.id
        item.reviewed_at = datetime.now(timezone.utc)
        self.db.commit()
        self.db.refresh(item)
        return self._route_issue_dto(item)

    def update_driver_route_assignment(
        self, assignment_id: str, request: AdminDriverRouteAssignmentPatchRequestDTO
    ) -> AdminDriverRouteAssignmentDTO:
        self._require_full_admin()
        assignment = self.db.get(DriverRouteAssignment, assignment_id)
        if assignment is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Assignment not found.")
        active_trip = self.db.scalar(select(DriverTrip).where(
            DriverTrip.assignment_id == assignment.id,
            DriverTrip.status == DriverTripStatus.active,
        ))
        if active_trip is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="End the active Driver shift before closing this assignment.")
        assignment.status = DriverRouteAssignmentStatus(request.status)
        self.db.commit()
        self.db.refresh(assignment)
        return self._route_assignment_dto(assignment)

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
        assignment_will_change = request.clear_driver_assignment or (
            request.assigned_driver_user_id is not None
            and request.assigned_driver_user_id != vehicle.assigned_driver_user_id
        )
        if assignment_will_change:
            active_trip = self.db.scalar(select(DriverTrip).where(
                DriverTrip.vehicle_id == vehicle.id,
                DriverTrip.status == DriverTripStatus.active,
            ))
            if active_trip is not None:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="End the active Driver shift before changing this vehicle's Driver.",
                )
            open_route_assignment = self.db.scalar(select(DriverRouteAssignment).where(
                DriverRouteAssignment.vehicle_id == vehicle.id,
                DriverRouteAssignment.status.in_([
                    DriverRouteAssignmentStatus.scheduled,
                    DriverRouteAssignmentStatus.active,
                ]),
            ))
            if open_route_assignment is not None:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Cancel or complete the current route assignment before changing this vehicle's Driver.",
                )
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
        driver = self._driver(driver_id)
        if driver.account_status != AccountStatus.active or not driver.is_active:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Only an active Driver can be assigned a vehicle.")
        return driver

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
            if trip.location_sharing_status == "paused":
                fleet_status = "paused"
            elif trip.operational_status.value in {"out_of_service", "breakdown", "emergency"}:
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
            location_sharing_status=trip.location_sharing_status if trip else None,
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
            phone_number=user.phone_number,
            preferred_contact_method=user.preferred_contact_method,
        )

    def _vehicles_missing_recent_updates_count(self, now: datetime) -> int:
        active_vehicles = self.db.scalars(select(Vehicle).where(Vehicle.is_active.is_(True))).all()
        paused_vehicle_ids = set(self.db.scalars(select(DriverTrip.vehicle_id).where(
            DriverTrip.status == DriverTripStatus.active,
            DriverTrip.location_sharing_status == "paused",
        )).all())
        live_cutoff = now - timedelta(seconds=self.settings.live_vehicle_max_age_seconds)
        latest_rows = self.db.execute(
            select(VehicleLocation.vehicle_id, func.max(VehicleLocation.received_at))
            .group_by(VehicleLocation.vehicle_id)
        ).all()
        latest_by_vehicle_id = {vehicle_id: received_at for vehicle_id, received_at in latest_rows}
        return sum(
            1
            for vehicle in active_vehicles
            if vehicle.id not in paused_vehicle_ids and (
                latest_by_vehicle_id.get(vehicle.id) is None or self._utc(latest_by_vehicle_id[vehicle.id]) < live_cutoff
            )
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
            location_sharing_status=trip.location_sharing_status,
            pause_reason=trip.pause_reason,
        )

    def _freshness_status(self, trip: DriverTrip, age_seconds: int | None) -> str:
        if trip.status != DriverTripStatus.active:
            return "ended"
        if trip.location_sharing_status == "paused":
            return "paused"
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

    def _route_assignment_dto(self, assignment: DriverRouteAssignment) -> AdminDriverRouteAssignmentDTO:
        return AdminDriverRouteAssignmentDTO(
            id=assignment.id,
            driver_user_id=assignment.driver_user_id,
            driver_display_name=assignment.driver.display_name,
            vehicle_id=assignment.vehicle_id,
            vehicle_code=assignment.vehicle.vehicle_code,
            vehicle_display_name=assignment.vehicle.display_name,
            route_id=assignment.route_id,
            route_display_name=assignment.route.display_name,
            route_direction=assignment.route.direction,
            assignment_type=assignment.assignment_type.value,
            status=assignment.status.value,
            effective_from=assignment.effective_from,
            effective_until=assignment.effective_until,
            assigned_at=assignment.assigned_at,
            assigned_by_admin_user_id=assignment.assigned_by_admin_user_id,
            assigned_by_admin_display_name=assignment.assigned_by_admin.display_name,
            driver_acknowledged_at=assignment.driver_acknowledged_at,
            acknowledgement_checks=assignment.acknowledgement_checks,
            replaces_assignment_id=assignment.replaces_assignment_id,
            override_confirmed_at=assignment.override_confirmed_at,
            admin_notes=assignment.admin_notes,
        )

    def _route_change_request_dto(self, item: DriverRouteChangeRequest) -> AdminRouteChangeRequestDTO:
        return AdminRouteChangeRequestDTO(
            id=item.id,
            driver_user_id=item.driver_user_id,
            driver_display_name=item.driver.display_name,
            current_assignment_id=item.current_assignment_id,
            requested_route_id=item.requested_route_id,
            requested_route_display_name=item.requested_route.display_name,
            reason=item.reason,
            driver_note=item.driver_note,
            status=item.status,
            admin_note=item.admin_note,
            resulting_assignment_id=item.resulting_assignment_id,
            created_at=item.created_at,
            reviewed_at=item.reviewed_at,
        )

    def _route_issue_dto(self, item: DriverRouteIssue) -> AdminRouteIssueDTO:
        return AdminRouteIssueDTO(
            id=item.id,
            driver_user_id=item.driver_user_id,
            driver_display_name=item.driver.display_name,
            trip_id=item.trip_id,
            route_id=item.route_id,
            route_display_name=item.route.display_name,
            category=item.category,
            description=item.description,
            latitude=item.latitude,
            longitude=item.longitude,
            status=item.status,
            admin_note=item.admin_note,
            created_at=item.created_at,
            reviewed_at=item.reviewed_at,
        )

    def _assignments_overlap(
        self, assignment: DriverRouteAssignment, starts_at: datetime, ends_at: datetime | None
    ) -> bool:
        existing_start = self._utc(assignment.effective_from)
        existing_end = self._utc(assignment.effective_until) if assignment.effective_until else None
        return (ends_at is None or existing_start < ends_at) and (existing_end is None or starts_at < existing_end)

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

    def _require_full_admin(self) -> None:
        if self.user.role != UserRole.admin:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admin access required.")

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
