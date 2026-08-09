import logging
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.driver_trip import DriverOperationalStatus, DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.driver_route_assignment import DriverRouteAssignment, DriverRouteAssignmentStatus
from app.models.driver_admin import DriverPreTripCheck, DriverRouteChangeRequest, DriverRouteIssue
from app.models.transit_network import Route
from app.models.user import User, UserRole
from app.schemas.driver import (
    DriverLocationEventDTO,
    DriverLocationUploadResponseDTO,
    DriverAssignmentDTO,
    DriverOperationalStatusUpdateRequestDTO,
    DriverRouteDTO,
    DriverShiftSummaryDTO,
    DriverTripDTO,
    DriverTripHistoryResponseDTO,
    DriverVehicleDTO,
    DriverPreTripCheckRequestDTO,
    DriverPreTripCheckDTO,
    DriverRouteChangeRequestCreateDTO,
    DriverRouteChangeRequestDTO,
    DriverRouteIssueCreateDTO,
    DriverRouteIssueDTO,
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
        assignments = self.current_assignments()
        seen: set[str] = set()
        records = []
        for assignment in assignments:
            route = self.db.get(Route, assignment.route.id)
            if route is not None and route.id not in seen:
                records.append(route)
                seen.add(route.id)
        return [self._route_dto(item) for item in records]

    def current_assignments(self) -> list[DriverAssignmentDTO]:
        now = datetime.now(timezone.utc)
        upcoming_cutoff = now + timedelta(days=30)
        records = self.db.scalars(
            select(DriverRouteAssignment).where(
                DriverRouteAssignment.driver_user_id == self.user.id,
                DriverRouteAssignment.status.in_([DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active]),
                DriverRouteAssignment.effective_from <= upcoming_cutoff,
                (DriverRouteAssignment.effective_until.is_(None) | (DriverRouteAssignment.effective_until >= now)),
            ).order_by(DriverRouteAssignment.effective_from)
        ).all()
        return [self._assignment_dto(item) for item in records]

    def acknowledge_assignment(self, assignment_id: str, checks: dict[str, bool]) -> DriverAssignmentDTO:
        assignment = self.db.get(DriverRouteAssignment, assignment_id)
        if assignment is None:
            raise self._not_found("Assignment not found.")
        if assignment.driver_user_id != self.user.id:
            raise self._forbidden()
        if assignment.status not in {DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active}:
            raise self._bad_request("Assignment is no longer available.")
        if not checks or not all(checks.values()):
            raise self._bad_request("Confirm every assignment item before acknowledging.")
        assignment.driver_acknowledged_at = datetime.now(timezone.utc)
        assignment.acknowledgement_checks = checks
        self.db.commit()
        self.db.refresh(assignment)
        return self._assignment_dto(assignment)

    def complete_pre_trip_check(
        self, assignment_id: str, request: DriverPreTripCheckRequestDTO
    ) -> DriverPreTripCheckDTO:
        assignment = self._owned_assignment(assignment_id)
        checks = request.checks()
        record = DriverPreTripCheck(
            driver_user_id=self.user.id,
            assignment_id=assignment.id,
            vehicle_id=assignment.vehicle_id,
            checks=checks,
            passed=all(checks.values()),
            notes=request.notes.strip() if request.notes else None,
        )
        self.db.add(record)
        self.db.commit()
        self.db.refresh(record)
        return self._pre_trip_dto(record)

    def latest_pre_trip_check(self, assignment_id: str) -> DriverPreTripCheckDTO | None:
        self._owned_assignment(assignment_id)
        record = self.db.scalar(select(DriverPreTripCheck).where(
            DriverPreTripCheck.driver_user_id == self.user.id,
            DriverPreTripCheck.assignment_id == assignment_id,
        ).order_by(DriverPreTripCheck.completed_at.desc()))
        return self._pre_trip_dto(record) if record else None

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
            max(0, int((trip.ended_at - trip.started_at).total_seconds()) - trip.total_paused_seconds)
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

    def start_trip(self, assignment_id: str) -> DriverTripDTO:
        existing = self.active_trip()
        if existing is not None:
            raise self._conflict("Driver already has an active trip.")

        assignment = self._owned_assignment(assignment_id)
        now = datetime.now(timezone.utc)
        if assignment.status not in {DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active}:
            raise self._bad_request("Assignment is no longer available.")
        if self._utc(assignment.effective_from) > now or (
            assignment.effective_until is not None and self._utc(assignment.effective_until) < now
        ):
            raise self._forbidden_detail("This Admin assignment is not currently effective.")
        vehicle = assignment.vehicle
        if vehicle is None:
            raise self._not_found("Vehicle not found.")
        if not vehicle.is_active:
            raise self._bad_request("Vehicle is inactive.")
        if vehicle.assigned_driver_user_id != self.user.id:
            raise self._forbidden()

        route = assignment.route
        if route is None or not route.is_active:
            raise self._bad_request("Route is inactive or missing.")
        if route.service_status == "suspended":
            raise self._conflict("This route is suspended by Admin.")

        vehicle_trip = self.db.scalar(
            select(DriverTrip).where(
                DriverTrip.vehicle_id == vehicle.id,
                DriverTrip.status == DriverTripStatus.active,
            )
        )
        if vehicle_trip is not None:
            raise self._conflict("Vehicle already has an active trip.")

        if assignment.driver_acknowledged_at is None:
            raise self._conflict("Acknowledge the Admin assignment before starting your shift.")
        if assignment.acknowledgement_checks is not None:
            pre_trip = self.db.scalar(select(DriverPreTripCheck).where(
                DriverPreTripCheck.driver_user_id == self.user.id,
                DriverPreTripCheck.assignment_id == assignment.id,
                DriverPreTripCheck.passed.is_(True),
            ).order_by(DriverPreTripCheck.completed_at.desc()))
            if pre_trip is None:
                raise self._conflict("Complete the pre-trip vehicle check before starting your shift.")

        trip = DriverTrip(
            driver_user_id=self.user.id,
            vehicle_id=vehicle.id,
            route_id=route.id,
            assignment_id=assignment.id,
            status=DriverTripStatus.active,
            operational_status=DriverOperationalStatus.in_service,
            passenger_note=None,
            operational_status_updated_at=datetime.now(timezone.utc),
            location_sharing_status="sharing",
            started_at=now,
        )
        assignment.status = DriverRouteAssignmentStatus.active
        if assignment.replaces_assignment_id:
            replaced = self.db.get(DriverRouteAssignment, assignment.replaces_assignment_id)
            if replaced is not None and replaced.status in {
                DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active
            }:
                replaced.status = DriverRouteAssignmentStatus.cancelled
        self.db.add(trip)
        self.db.commit()
        self.db.refresh(trip)
        logger.info("Driver trip started: trip_id=%s vehicle_id=%s route_id=%s", trip.id, vehicle.id, route.id)
        return self._trip_dto(trip)

    def upload_locations(self, trip_id: str, events: list[DriverLocationEventDTO]) -> DriverLocationUploadResponseDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            raise self._bad_request("Trip is not active.")
        if trip.location_sharing_status != "sharing":
            raise self._conflict("Location sharing is paused. Resume the shift before uploading location.")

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
        if final_location is not None and trip.location_sharing_status == "sharing":
            self.upload_locations(trip.id, [final_location])
            trip = self._owned_trip(trip_id)
        now = datetime.now(timezone.utc)
        if trip.paused_at is not None:
            trip.total_paused_seconds += max(0, int((now - self._utc(trip.paused_at)).total_seconds()))
        trip.status = DriverTripStatus.ended
        trip.ended_at = now
        trip.location_sharing_status = "stopped"
        trip.paused_at = None
        trip.pause_reason = None
        if trip.assignment is not None:
            trip.assignment.status = DriverRouteAssignmentStatus.scheduled
        self.db.commit()
        self.db.refresh(trip)
        logger.info("Driver trip ended: trip_id=%s vehicle_id=%s", trip.id, trip.vehicle_id)
        return self._trip_dto(trip)

    def pause_trip(self, trip_id: str, reason: str) -> DriverTripDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            raise self._bad_request("Shift is not active.")
        if trip.location_sharing_status == "paused":
            return self._trip_dto(trip)
        trip.location_sharing_status = "paused"
        trip.paused_at = datetime.now(timezone.utc)
        trip.pause_reason = reason
        self.db.commit()
        self.db.refresh(trip)
        return self._trip_dto(trip)

    def resume_trip(self, trip_id: str) -> DriverTripDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            raise self._bad_request("Shift is not active.")
        if trip.location_sharing_status != "paused" or trip.paused_at is None:
            raise self._conflict("Shift is not paused.")
        now = datetime.now(timezone.utc)
        trip.total_paused_seconds += max(0, int((now - self._utc(trip.paused_at)).total_seconds()))
        trip.location_sharing_status = "sharing"
        trip.paused_at = None
        trip.pause_reason = None
        self.db.commit()
        self.db.refresh(trip)
        return self._trip_dto(trip)

    def update_operational_status(self, trip_id: str, request: DriverOperationalStatusUpdateRequestDTO) -> DriverTripDTO:
        trip = self._owned_trip(trip_id)
        if trip.status != DriverTripStatus.active:
            raise self._bad_request("Trip is not active.")
        if request.status in {
            DriverOperationalStatus.delayed,
            DriverOperationalStatus.breakdown,
            DriverOperationalStatus.out_of_service,
        } and request.reason is None:
            raise self._bad_request("Choose a structured reason for this operational status.")

        trip.operational_status = request.status
        trip.operational_reason = request.reason
        trip.passenger_note = request.passenger_note
        trip.operational_status_updated_at = datetime.now(timezone.utc)
        self.db.commit()
        self.db.refresh(trip)
        logger.info("Driver operational status updated: trip_id=%s status=%s", trip.id, request.status.value)
        return self._trip_dto(trip)

    def create_route_change_request(
        self, request: DriverRouteChangeRequestCreateDTO
    ) -> DriverRouteChangeRequestDTO:
        route = self.db.get(Route, request.requested_route_id)
        if route is None or not route.is_active:
            raise self._bad_request("Requested route is inactive or missing.")
        active_trip = self.db.scalar(select(DriverTrip).where(
            DriverTrip.driver_user_id == self.user.id,
            DriverTrip.status == DriverTripStatus.active,
        ))
        current_assignment_id = active_trip.assignment_id if active_trip else None
        if current_assignment_id is None:
            current = self.db.scalar(select(DriverRouteAssignment).where(
                DriverRouteAssignment.driver_user_id == self.user.id,
                DriverRouteAssignment.status.in_([
                    DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active,
                ]),
            ).order_by(DriverRouteAssignment.effective_from.desc()))
            current_assignment_id = current.id if current else None
        duplicate = self.db.scalar(select(DriverRouteChangeRequest).where(
            DriverRouteChangeRequest.driver_user_id == self.user.id,
            DriverRouteChangeRequest.status == "pending",
        ))
        if duplicate is not None:
            raise self._conflict("A route-change request is already awaiting Admin review.")
        item = DriverRouteChangeRequest(
            driver_user_id=self.user.id,
            current_assignment_id=current_assignment_id,
            requested_route_id=route.id,
            reason=request.reason,
            driver_note=request.driver_note.strip() if request.driver_note else None,
        )
        self.db.add(item)
        self.db.commit()
        self.db.refresh(item)
        return self._route_change_dto(item)

    def route_change_requests(self) -> list[DriverRouteChangeRequestDTO]:
        records = self.db.scalars(select(DriverRouteChangeRequest).where(
            DriverRouteChangeRequest.driver_user_id == self.user.id
        ).order_by(DriverRouteChangeRequest.created_at.desc()).limit(50)).all()
        return [self._route_change_dto(item) for item in records]

    def report_route_issue(self, request: DriverRouteIssueCreateDTO) -> DriverRouteIssueDTO:
        route = self.db.get(Route, request.route_id)
        if route is None:
            raise self._not_found("Route not found.")
        if request.trip_id:
            trip = self._owned_trip(request.trip_id)
            if trip.route_id != request.route_id:
                raise self._bad_request("Issue route does not match the active shift.")
        item = DriverRouteIssue(
            driver_user_id=self.user.id,
            trip_id=request.trip_id,
            route_id=request.route_id,
            category=request.category,
            description=request.description.strip(),
            latitude=request.latitude,
            longitude=request.longitude,
        )
        self.db.add(item)
        self.db.commit()
        self.db.refresh(item)
        return self._route_issue_dto(item)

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

    def _owned_assignment(self, assignment_id: str) -> DriverRouteAssignment:
        assignment = self.db.get(DriverRouteAssignment, assignment_id)
        if assignment is None:
            raise self._not_found("Assignment not found.")
        if assignment.driver_user_id != self.user.id:
            raise self._forbidden()
        return assignment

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
            operational_reason=trip.operational_reason,
            passenger_note=trip.passenger_note,
            operational_status_updated_at=trip.operational_status_updated_at,
            assignment_id=trip.assignment_id,
            location_sharing_status=trip.location_sharing_status,
            paused_at=trip.paused_at,
            pause_reason=trip.pause_reason,
            total_paused_seconds=trip.total_paused_seconds,
        )

    def _assignment_dto(self, assignment: DriverRouteAssignment) -> DriverAssignmentDTO:
        return DriverAssignmentDTO(
            id=assignment.id,
            driver_user_id=assignment.driver_user_id,
            driver_display_name=assignment.driver.display_name,
            vehicle=self._vehicle_dto(assignment.vehicle),
            route=self._route_dto(assignment.route),
            assignment_type=assignment.assignment_type.value,
            status=assignment.status.value,
            effective_from=assignment.effective_from,
            effective_until=assignment.effective_until,
            assigned_at=assignment.assigned_at,
            assigned_by_admin_user_id=assignment.assigned_by_admin_user_id,
            assigned_by_admin_display_name=assignment.assigned_by_admin.display_name,
            driver_acknowledged_at=assignment.driver_acknowledged_at,
            acknowledgement_checks=assignment.acknowledgement_checks,
            admin_notes=assignment.admin_notes,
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
            driver_notes=route.driver_notes,
            turnaround_instructions=route.turnaround_instructions,
            service_status=route.service_status,
            service_status_reason=route.service_status_reason,
        )

    def _pre_trip_dto(self, item: DriverPreTripCheck) -> DriverPreTripCheckDTO:
        return DriverPreTripCheckDTO(
            id=item.id, assignment_id=item.assignment_id, vehicle_id=item.vehicle_id,
            checks=item.checks, passed=item.passed, notes=item.notes, completed_at=item.completed_at,
        )

    def _route_change_dto(self, item: DriverRouteChangeRequest) -> DriverRouteChangeRequestDTO:
        return DriverRouteChangeRequestDTO(
            id=item.id, current_assignment_id=item.current_assignment_id,
            requested_route=self._route_dto(item.requested_route), reason=item.reason,
            driver_note=item.driver_note, status=item.status, admin_note=item.admin_note,
            resulting_assignment_id=item.resulting_assignment_id, created_at=item.created_at,
            reviewed_at=item.reviewed_at,
        )

    def _route_issue_dto(self, item: DriverRouteIssue) -> DriverRouteIssueDTO:
        return DriverRouteIssueDTO(
            id=item.id, trip_id=item.trip_id, route_id=item.route_id, category=item.category,
            description=item.description, latitude=item.latitude, longitude=item.longitude,
            status=item.status, admin_note=item.admin_note, created_at=item.created_at,
            reviewed_at=item.reviewed_at,
        )

    def _bad_request(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=detail)

    def _conflict(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_409_CONFLICT, detail=detail)

    def _forbidden(self) -> HTTPException:
        return HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Driver access required.")

    def _forbidden_detail(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=detail)

    def _not_found(self, detail: str) -> HTTPException:
        return HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=detail)
