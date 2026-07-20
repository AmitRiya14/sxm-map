from datetime import datetime, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.service_alert import ServiceAlert
from app.models.transit_network import Route, RouteGroup
from app.models.user import User, UserRole
from app.models.audit_log import AuditLog
from app.schemas.service_alert import ServiceAlertDTO, ServiceAlertPatchDTO, ServiceAlertsResponseDTO, ServiceAlertWriteDTO
from app.services.auth_service import AuthService
from app.services.token_service import TokenService


class ServiceAlertService:
    def __init__(self, db: Session, settings: Settings, access_token: str | None = None) -> None:
        self.db = db
        self.settings = settings
        self.access_token = access_token

    def active_alerts(self, route_id: str | None = None) -> ServiceAlertsResponseDTO:
        now = datetime.now(timezone.utc)
        alerts = self.db.scalars(
            select(ServiceAlert)
            .where(ServiceAlert.is_active.is_(True), ServiceAlert.starts_at <= now)
            .order_by(ServiceAlert.starts_at.desc())
        ).all()
        visible = [
            alert for alert in alerts
            if (alert.ends_at is None or self._utc(alert.ends_at) >= now)
            and (route_id is None or self._affects_route(alert, route_id))
        ]
        return ServiceAlertsResponseDTO(alerts=[self._dto(alert) for alert in visible])

    def admin_alerts(self) -> ServiceAlertsResponseDTO:
        self._require_admin()
        alerts = self.db.scalars(select(ServiceAlert).order_by(ServiceAlert.starts_at.desc())).all()
        return ServiceAlertsResponseDTO(alerts=[self._dto(alert) for alert in alerts])

    def create(self, request: ServiceAlertWriteDTO) -> ServiceAlertDTO:
        actor = self._require_admin()
        self._validate_routes(request.affected_route_ids)
        self._validate_route_groups(request.affected_route_group_ids)
        starts_at = request.starts_at or datetime.now(timezone.utc)
        alert = ServiceAlert(
            title=request.title,
            message=request.message,
            severity=request.severity,
            affected_route_ids=request.affected_route_ids,
            affected_route_group_ids=request.affected_route_group_ids,
            starts_at=self._utc(starts_at),
            ends_at=self._utc(request.ends_at) if request.ends_at else None,
            is_active=request.is_active,
        )
        self.db.add(alert)
        self.db.flush(); self.db.add(AuditLog(actor_user_id=actor.id, actor_name=actor.display_name, action="service_alert.create", target_type="service_alert", target_id=alert.id, details=alert.title)); self.db.commit()
        self.db.refresh(alert)
        return self._dto(alert)

    def update(self, alert_id: str, request: ServiceAlertPatchDTO) -> ServiceAlertDTO:
        actor = self._require_admin()
        alert = self._alert(alert_id)
        if request.title is not None:
            alert.title = request.title
        if request.message is not None:
            alert.message = request.message
        if request.severity is not None:
            alert.severity = request.severity
        if request.affected_route_ids is not None:
            self._validate_routes(request.affected_route_ids)
            alert.affected_route_ids = request.affected_route_ids
        if request.affected_route_group_ids is not None:
            self._validate_route_groups(request.affected_route_group_ids)
            alert.affected_route_group_ids = request.affected_route_group_ids
        if request.starts_at is not None:
            alert.starts_at = self._utc(request.starts_at)
        if request.ends_at is not None:
            alert.ends_at = self._utc(request.ends_at)
        if request.is_active is not None:
            alert.is_active = request.is_active
        if alert.ends_at is not None and self._utc(alert.ends_at) < self._utc(alert.starts_at):
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="ends_at cannot be before starts_at.")
        self.db.add(AuditLog(actor_user_id=actor.id, actor_name=actor.display_name, action="service_alert.update", target_type="service_alert", target_id=alert.id, details=alert.title)); self.db.commit()
        self.db.refresh(alert)
        return self._dto(alert)

    def activate(self, alert_id: str) -> ServiceAlertDTO:
        actor = self._require_admin()
        alert = self._alert(alert_id)
        alert.is_active = True
        self.db.add(AuditLog(actor_user_id=actor.id, actor_name=actor.display_name, action="service_alert.activate", target_type="service_alert", target_id=alert.id)); self.db.commit()
        self.db.refresh(alert)
        return self._dto(alert)

    def deactivate(self, alert_id: str) -> ServiceAlertDTO:
        actor = self._require_admin()
        alert = self._alert(alert_id)
        alert.is_active = False
        self.db.add(AuditLog(actor_user_id=actor.id, actor_name=actor.display_name, action="service_alert.deactivate", target_type="service_alert", target_id=alert.id)); self.db.commit()
        self.db.refresh(alert)
        return self._dto(alert)

    def _affects_route(self, alert: ServiceAlert, route_id: str) -> bool:
        if not alert.affected_route_ids and not alert.affected_route_group_ids:
            return True
        if route_id in alert.affected_route_ids:
            return True
        route = self.db.get(Route, route_id)
        return route is not None and route.route_group_id in alert.affected_route_group_ids

    def _validate_routes(self, route_ids: list[str]) -> None:
        for route_id in route_ids:
            if self.db.get(Route, route_id) is None:
                raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=f"Route not found: {route_id}")

    def _validate_route_groups(self, route_group_ids: list[str]) -> None:
        for route_group_id in route_group_ids:
            if self.db.get(RouteGroup, route_group_id) is None:
                raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=f"Route group not found: {route_group_id}")

    def _alert(self, alert_id: str) -> ServiceAlert:
        alert = self.db.get(ServiceAlert, alert_id)
        if alert is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Service alert not found.")
        return alert

    def _require_admin(self) -> User:
        if self.access_token is None:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized.")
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

    def _dto(self, alert: ServiceAlert) -> ServiceAlertDTO:
        return ServiceAlertDTO(
            id=alert.id,
            title=alert.title,
            message=alert.message,
            severity=alert.severity,
            affected_route_ids=alert.affected_route_ids,
            affected_route_group_ids=alert.affected_route_group_ids,
            starts_at=alert.starts_at,
            ends_at=alert.ends_at,
            is_active=alert.is_active,
            created_at=alert.created_at,
            updated_at=alert.updated_at,
        )

    def _utc(self, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)
