from fastapi import APIRouter, Depends, Query

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.walking_directions import WalkingDirectionsResponse
from app.services.walking_directions_service import WalkingDirectionsService

router = APIRouter(prefix="/api/v1", tags=["walking-directions"])


def service(db: DatabaseSession, settings: AppSettings, token: str = Depends(bearer_token)) -> WalkingDirectionsService:
    return WalkingDirectionsService(db, settings, token)


@router.get("/walking-directions", response_model=WalkingDirectionsResponse)
async def walking_directions(
    origin_latitude: float = Query(...),
    origin_longitude: float = Query(...),
    destination_latitude: float = Query(...),
    destination_longitude: float = Query(...),
    pickup_point_id: str | None = Query(default=None),
    walking_service: WalkingDirectionsService = Depends(service),
) -> WalkingDirectionsResponse:
    return await walking_service.walking_directions(
        origin_latitude=origin_latitude,
        origin_longitude=origin_longitude,
        destination_latitude=destination_latitude,
        destination_longitude=destination_longitude,
        pickup_point_id=pickup_point_id,
    )
