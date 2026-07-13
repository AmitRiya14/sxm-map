from fastapi import APIRouter, Depends, HTTPException, status

from app.dependencies import AppSettings, DatabaseSession, bearer_token
from app.schemas.network import (
    NetworkBootstrapResponse, NetworkDestinationResponse, PickupPointResponse, RouteGeometryResponse,
    RouteResponse, RouteTransferResponse,
)
from app.services.network_service import NetworkService

router = APIRouter(prefix="/api/v1", tags=["network"])


def service(db: DatabaseSession, settings: AppSettings, token: str = Depends(bearer_token)) -> NetworkService:
    return NetworkService(db, settings, token)


@router.get("/network", response_model=NetworkBootstrapResponse)
def network(network_service: NetworkService = Depends(service)) -> NetworkBootstrapResponse:
    return network_service.network()


@router.get("/destinations", response_model=list[NetworkDestinationResponse])
def destinations(network_service: NetworkService = Depends(service)) -> list[NetworkDestinationResponse]:
    return network_service.destinations()


@router.get("/routes", response_model=list[RouteResponse])
def routes(network_service: NetworkService = Depends(service)) -> list[RouteResponse]:
    return network_service.routes()


@router.get("/routes/{route_id}", response_model=RouteResponse)
def route(route_id: str, network_service: NetworkService = Depends(service)) -> RouteResponse:
    result = network_service.route(route_id)
    if result is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Route not found.")
    return result


@router.get("/routes/{route_id}/geometry", response_model=RouteGeometryResponse)
def route_geometry(route_id: str, network_service: NetworkService = Depends(service)) -> RouteGeometryResponse:
    geometries = network_service.route_geometries({route_id})
    if not geometries:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Route geometry not found.")
    return geometries[0]


@router.get("/routes/{route_id}/pickup-points", response_model=list[PickupPointResponse])
def route_pickups(route_id: str, network_service: NetworkService = Depends(service)) -> list[PickupPointResponse]:
    if network_service.route(route_id) is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Route not found.")
    return network_service.pickup_points(route_id)


@router.get("/pickup-points", response_model=list[PickupPointResponse])
def pickup_points(network_service: NetworkService = Depends(service)) -> list[PickupPointResponse]:
    return network_service.pickup_points()


@router.get("/transfers", response_model=list[RouteTransferResponse])
def transfers(network_service: NetworkService = Depends(service)) -> list[RouteTransferResponse]:
    return network_service.transfers()
