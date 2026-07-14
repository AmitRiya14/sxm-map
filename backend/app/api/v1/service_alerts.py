from fastapi import APIRouter, Depends

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.service_alert import ServiceAlertDTO, ServiceAlertPatchDTO, ServiceAlertsResponseDTO, ServiceAlertWriteDTO
from app.services.service_alert_service import ServiceAlertService

router = APIRouter(prefix="/api/v1", tags=["service-alerts"])


@router.get("/service-alerts", response_model=ServiceAlertsResponseDTO)
def active_service_alerts(
    db: DatabaseSession,
    settings: AppSettings,
    route_id: str | None = None,
) -> ServiceAlertsResponseDTO:
    return ServiceAlertService(db, settings).active_alerts(route_id=route_id)


@router.get("/admin/service-alerts", response_model=ServiceAlertsResponseDTO)
def admin_service_alerts(
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> ServiceAlertsResponseDTO:
    return ServiceAlertService(db, settings, token).admin_alerts()


@router.post("/admin/service-alerts", response_model=ServiceAlertDTO)
def create_service_alert(
    request: ServiceAlertWriteDTO,
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> ServiceAlertDTO:
    return ServiceAlertService(db, settings, token).create(request)


@router.patch("/admin/service-alerts/{alert_id}", response_model=ServiceAlertDTO)
def update_service_alert(
    alert_id: str,
    request: ServiceAlertPatchDTO,
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> ServiceAlertDTO:
    return ServiceAlertService(db, settings, token).update(alert_id, request)


@router.post("/admin/service-alerts/{alert_id}/activate", response_model=ServiceAlertDTO)
def activate_service_alert(
    alert_id: str,
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> ServiceAlertDTO:
    return ServiceAlertService(db, settings, token).activate(alert_id)


@router.post("/admin/service-alerts/{alert_id}/deactivate", response_model=ServiceAlertDTO)
def deactivate_service_alert(
    alert_id: str,
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> ServiceAlertDTO:
    return ServiceAlertService(db, settings, token).deactivate(alert_id)
