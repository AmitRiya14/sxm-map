from collections import defaultdict, deque
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.passenger_report import PassengerReport, PassengerReportCategory, PassengerReportStatus
from app.models.user import User, UserRole
from app.models.audit_log import AuditLog
from app.schemas.passenger_report import (
    AdminPassengerReportDTO,
    AdminPassengerReportUpdateDTO,
    AdminPassengerReportsResponseDTO,
    PassengerReportCreateDTO,
    PassengerReportHistoryDTO,
    PassengerReportHistoryResponseDTO,
    PassengerReportSubmissionResponseDTO,
)
from app.services.auth_service import AuthService
from app.services.token_service import TokenService

_report_attempts_by_client: dict[str, deque[datetime]] = defaultdict(deque)


class PassengerReportService:
    max_reports_per_minute = 8

    def __init__(self, db: Session, settings: Settings) -> None:
        self.db = db
        self.settings = settings

    def submit(self, request: PassengerReportCreateDTO, client_key: str, user_id: str | None = None) -> PassengerReportSubmissionResponseDTO:
        self._rate_limit(client_key)
        if request.contact_email and not request.contact_consent:
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Contact consent is required when email is provided.")

        report = PassengerReport(
            user_id=user_id,
            category=request.category,
            description=request.description,
            contact_email=request.contact_email,
            route_id=request.route_id,
            pickup_id=request.pickup_id,
            vehicle_id=request.vehicle_id,
            trip_id=request.trip_id,
            service_alert_id=request.service_alert_id,
            source=request.source,
            app_version=request.app_version,
            app_environment=request.app_environment,
            status=PassengerReportStatus.new,
        )
        self.db.add(report)
        self.db.commit()
        self.db.refresh(report)
        return PassengerReportSubmissionResponseDTO(id=report.id, status="received")

    def history(self, user_id: str) -> PassengerReportHistoryResponseDTO:
        records = self.db.scalars(
            select(PassengerReport)
            .where(PassengerReport.user_id == user_id)
            .order_by(PassengerReport.created_at.desc())
            .limit(100)
        ).all()
        return PassengerReportHistoryResponseDTO(reports=[
            PassengerReportHistoryDTO(
                id=report.id,
                category=report.category.value,
                description=report.description,
                status=report.status.value,
                created_at=report.created_at,
                reviewed_at=report.reviewed_at,
                resolved_at=report.resolved_at,
                resolution_note=report.admin_note if report.status in {PassengerReportStatus.resolved, PassengerReportStatus.dismissed} else None,
            ) for report in records
        ])

    def _rate_limit(self, client_key: str) -> None:
        now = datetime.now(timezone.utc)
        cutoff = now - timedelta(minutes=1)
        attempts = _report_attempts_by_client[client_key]
        while attempts and attempts[0] < cutoff:
            attempts.popleft()
        if len(attempts) >= self.max_reports_per_minute:
            raise HTTPException(status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail="Too many reports submitted. Try again later.")
        attempts.append(now)


class AdminPassengerReportService:
    def __init__(self, db: Session, settings: Settings, access_token: str) -> None:
        self.db = db
        self.settings = settings
        self.access_token = access_token
        self.user = self._admin_user()

    def reports(
        self,
        status_filter: PassengerReportStatus | None = None,
        category: PassengerReportCategory | None = None,
        route_id: str | None = None,
    ) -> AdminPassengerReportsResponseDTO:
        statement = select(PassengerReport).order_by(PassengerReport.created_at.desc()).limit(200)
        if status_filter is not None:
            statement = statement.where(PassengerReport.status == status_filter)
        if category is not None:
            statement = statement.where(PassengerReport.category == category)
        if route_id:
            statement = statement.where(PassengerReport.route_id == route_id)
        records = self.db.scalars(statement).all()
        return AdminPassengerReportsResponseDTO(reports=[self._dto(report) for report in records])

    def report(self, report_id: str) -> AdminPassengerReportDTO:
        return self._dto(self._report(report_id))

    def update(self, report_id: str, request: AdminPassengerReportUpdateDTO) -> AdminPassengerReportDTO:
        report = self._report(report_id)
        now = datetime.now(timezone.utc)
        if request.status is not None:
            report.status = request.status
            if request.status == PassengerReportStatus.reviewing and report.reviewed_at is None:
                report.reviewed_at = now
            if request.status in {PassengerReportStatus.resolved, PassengerReportStatus.dismissed}:
                if report.reviewed_at is None:
                    report.reviewed_at = now
                report.resolved_at = now
        if request.admin_note is not None:
            report.admin_note = request.admin_note
        self.db.add(AuditLog(actor_user_id=self.user.id, actor_name=self.user.display_name, action="passenger_report.update", target_type="passenger_report", target_id=report.id, details=report.status.value))
        self.db.commit()
        self.db.refresh(report)
        return self._dto(report)

    def _report(self, report_id: str) -> PassengerReport:
        report = self.db.get(PassengerReport, report_id)
        if report is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Report not found.")
        return report

    def _dto(self, report: PassengerReport) -> AdminPassengerReportDTO:
        return AdminPassengerReportDTO(
            id=report.id,
            category=report.category.value,
            description=report.description,
            contact_email=report.contact_email,
            route_id=report.route_id,
            pickup_id=report.pickup_id,
            vehicle_id=report.vehicle_id,
            trip_id=report.trip_id,
            service_alert_id=report.service_alert_id,
            source=report.source,
            app_version=report.app_version,
            app_environment=report.app_environment,
            status=report.status.value,
            created_at=report.created_at,
            reviewed_at=report.reviewed_at,
            resolved_at=report.resolved_at,
            admin_note=report.admin_note,
        )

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
