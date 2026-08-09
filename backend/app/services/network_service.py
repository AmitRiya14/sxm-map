from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.transit_network import Destination, PickupPoint, Route, RouteGeometry, RouteGroup, RouteTransfer
from app.schemas.network import (
    NetworkBootstrapResponse, NetworkDestinationResponse, PickupPointResponse, RouteGeometryResponse,
    RouteGroupResponse, RouteResponse, RouteTransferResponse,
)
from app.services.auth_service import AuthService


class NetworkService:
    def __init__(self, db: Session, settings: Settings, access_token: str) -> None:
        self.db = db
        AuthService(db, settings).current_user(access_token)

    def network(self) -> NetworkBootstrapResponse:
        routes = self.routes()
        route_ids = {route.id for route in routes}
        route_groups = self.route_groups()
        route_group_ids = {group.id for group in route_groups}
        pickups = self.pickup_points()
        pickup_ids = {pickup.id for pickup in pickups}
        destinations = self.destinations()
        destination_ids = {destination.id for destination in destinations}
        geometries = self.route_geometries(route_ids)
        transfers = self.transfers(route_ids, pickup_ids, destination_ids)

        for route in routes:
            if route.route_group_id not in route_group_ids or (
                route.reverse_route_id is not None and route.reverse_route_id not in route_ids
            ):
                raise RuntimeError("Invalid route network relationship.")
            if not set(route.destination_ids).issubset(destination_ids):
                raise RuntimeError("Invalid route destination relationship.")
        for pickup in pickups:
            if not set(pickup.route_ids).issubset(route_ids) or not set(pickup.route_group_ids).issubset(route_group_ids):
                raise RuntimeError("Invalid pickup network relationship.")

        last_updated = max((geometry.updated_at for geometry in geometries), default=datetime.now(timezone.utc))
        return NetworkBootstrapResponse(
            data_version="community-provisional-v1", generated_at=datetime.now(timezone.utc), last_updated_at=last_updated,
            demo_only=False, destinations=destinations, route_groups=route_groups, routes=routes,
            route_geometries=geometries, pickup_points=pickups, transfers=transfers,
        )

    def destinations(self) -> list[NetworkDestinationResponse]:
        groups = self.db.scalars(select(RouteGroup).where(RouteGroup.is_active.is_(True))).all()
        supported: dict[str, set[str]] = {}
        for group in groups:
            supported.setdefault(group.origin_destination_id, set()).add(group.id)
            supported.setdefault(group.destination_destination_id, set()).add(group.id)
        for route in self.db.scalars(select(Route).where(Route.is_active.is_(True))).all():
            for destination_id in route.destination_ids:
                supported.setdefault(destination_id, set()).add(route.route_group_id)
        records = self.db.scalars(select(Destination).where(Destination.is_active.is_(True)).order_by(Destination.id)).all()
        return [NetworkDestinationResponse(
            id=item.id, name=item.name, aliases=item.aliases, latitude=item.latitude, longitude=item.longitude,
            supported_route_group_ids=sorted(supported.get(item.id, set())), is_active=item.is_active, demo_note=item.demo_note,
        ) for item in records]

    def route_groups(self) -> list[RouteGroupResponse]:
        records = self.db.scalars(select(RouteGroup).where(RouteGroup.is_active.is_(True)).order_by(RouteGroup.id)).all()
        return [RouteGroupResponse.model_validate(item, from_attributes=True) for item in records]

    def routes(self) -> list[RouteResponse]:
        records = self.db.scalars(select(Route).where(Route.is_active.is_(True)).order_by(Route.id)).all()
        return [RouteResponse.model_validate(item, from_attributes=True) for item in records]

    def route(self, route_id: str) -> RouteResponse | None:
        item = self.db.scalar(select(Route).where(Route.id == route_id, Route.is_active.is_(True)))
        return RouteResponse.model_validate(item, from_attributes=True) if item else None

    def route_geometries(self, route_ids: set[str] | None = None) -> list[RouteGeometryResponse]:
        query = select(RouteGeometry).join(Route).where(Route.is_active.is_(True)).order_by(RouteGeometry.route_id)
        records = self.db.scalars(query).all()
        if route_ids is not None:
            records = [item for item in records if item.route_id in route_ids]
        return [RouteGeometryResponse.model_validate(item, from_attributes=True) for item in records]

    def pickup_points(self, route_id: str | None = None) -> list[PickupPointResponse]:
        records = self.db.scalars(
            select(PickupPoint).where(
                PickupPoint.is_active.is_(True),
                PickupPoint.approval_status == "approved",
            ).order_by(PickupPoint.sequence, PickupPoint.id)
        ).all()
        if route_id is not None:
            records = [item for item in records if route_id in item.route_ids]
        return [PickupPointResponse.model_validate(item, from_attributes=True) for item in records]

    def transfers(self, route_ids: set[str] | None = None, pickup_ids: set[str] | None = None, destination_ids: set[str] | None = None) -> list[RouteTransferResponse]:
        records = self.db.scalars(select(RouteTransfer).where(RouteTransfer.is_active.is_(True)).order_by(RouteTransfer.id)).all()
        if route_ids is not None and pickup_ids is not None and destination_ids is not None:
            records = [item for item in records if item.from_route_id in route_ids and item.to_route_id in route_ids
                       and item.arrival_pickup_point_id in pickup_ids and item.departure_pickup_point_id in pickup_ids
                       and item.transfer_destination_id in destination_ids]
        return [RouteTransferResponse.model_validate(item, from_attributes=True) for item in records]
