from fastapi import APIRouter, Depends

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.admin import AdminOperationsSummaryDTO, ExpireStaleTripResponseDTO
from app.services.admin_operations_service import AdminOperationsService

router = APIRouter(prefix="/api/v1/admin", tags=["admin"])


def operations_service(
    db: DatabaseSession,
    settings: AppSettings,
    token: str = Depends(bearer_token),
) -> AdminOperationsService:
    return AdminOperationsService(db, settings, token)


@router.get("/operations/summary", response_model=AdminOperationsSummaryDTO)
def operations_summary(service: AdminOperationsService = Depends(operations_service)) -> AdminOperationsSummaryDTO:
    return service.summary()


@router.post("/operations/stale-trips/{trip_id}/expire", response_model=ExpireStaleTripResponseDTO)
def expire_stale_trip(
    trip_id: str,
    service: AdminOperationsService = Depends(operations_service),
) -> ExpireStaleTripResponseDTO:
    return service.expire_stale_trip(trip_id)
