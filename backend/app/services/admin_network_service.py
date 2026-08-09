from datetime import datetime, timezone

from fastapi import HTTPException, status
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.audit_log import AuditLog
from app.models.driver_admin import NetworkVersion
from app.models.transit_network import Destination, PickupPoint, Route, RouteGeometry, RouteGroup
from app.models.user import User, UserRole
from app.schemas.admin import (
    AdminNetworkPublishRequestDTO,
    AdminNetworkVersionDTO,
    AdminNetworkVersionsResponseDTO,
    AdminPickupPointDTO,
    AdminPickupPointPatchRequestDTO,
    AdminPickupPointReviewRequestDTO,
    AdminPickupPointWriteRequestDTO,
    AdminRouteDTO,
    AdminRouteGeometryDTO,
    AdminRouteGeometryWriteRequestDTO,
    AdminRoutePatchRequestDTO,
    AdminRouteServiceStatusRequestDTO,
    AdminRouteWriteRequestDTO,
)
from app.services.auth_service import AuthService
from app.services.token_service import TokenService


class AdminNetworkService:
    def __init__(self, db: Session, settings: Settings, access_token: str) -> None:
        self.db = db
        self.settings = settings
        self.user = self._admin_user(access_token)

    def routes(self) -> list[AdminRouteDTO]:
        return [self._route_dto(item) for item in self.db.scalars(select(Route).order_by(Route.display_name)).all()]

    def create_route(self, request: AdminRouteWriteRequestDTO) -> AdminRouteDTO:
        if self.db.get(Route, request.id) is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Route ID already exists.")
        self._validate_route_references(request.route_group_id, request.origin_destination_id,
                                        request.destination_destination_id, request.destination_ids,
                                        request.reverse_route_id)
        route = Route(**request.model_dump())
        self.db.add(route)
        self._commit_audit("route.create", "route", route.id, route.display_name)
        self.db.refresh(route)
        return self._route_dto(route)

    def update_route(self, route_id: str, request: AdminRoutePatchRequestDTO) -> AdminRouteDTO:
        route = self._route(route_id)
        values = request.model_dump(exclude_unset=True)
        reverse_id = values.get("reverse_route_id")
        if reverse_id is not None and self.db.get(Route, reverse_id) is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Reverse route does not exist.")
        for key, value in values.items():
            setattr(route, key, value.strip() if isinstance(value, str) else value)
        self._commit_audit("route.update", "route", route.id, ",".join(values.keys()))
        self.db.refresh(route)
        return self._route_dto(route)

    def update_route_service_status(
        self, route_id: str, request: AdminRouteServiceStatusRequestDTO
    ) -> AdminRouteDTO:
        route = self._route(route_id)
        route.service_status = request.status
        route.service_status_reason = request.reason.strip() if request.reason else None
        route.service_status_updated_at = datetime.now(timezone.utc)
        self._commit_audit("route.service_status", "route", route.id, f"{request.status}:{request.reason or ''}")
        self.db.refresh(route)
        return self._route_dto(route)

    def write_geometry(
        self, route_id: str, request: AdminRouteGeometryWriteRequestDTO
    ) -> AdminRouteGeometryDTO:
        self._route(route_id)
        geometry = self.db.get(RouteGeometry, route_id)
        if geometry is None:
            geometry = RouteGeometry(route_id=route_id, coordinates=request.coordinates, version=request.version)
            self.db.add(geometry)
        else:
            geometry.coordinates = request.coordinates
            geometry.version = request.version
            geometry.updated_at = datetime.now(timezone.utc)
        self._commit_audit("route.geometry.update", "route", route_id, request.version)
        self.db.refresh(geometry)
        return self._geometry_dto(geometry)

    def pickup_points(self) -> list[AdminPickupPointDTO]:
        records = self.db.scalars(select(PickupPoint).order_by(PickupPoint.sequence, PickupPoint.name)).all()
        return [self._pickup_dto(item) for item in records]

    def create_pickup_point(self, request: AdminPickupPointWriteRequestDTO) -> AdminPickupPointDTO:
        if self.db.get(PickupPoint, request.id) is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Boarding-area ID already exists.")
        self._validate_pickup_references(request.route_ids, request.route_group_ids, request.destination_id)
        values = request.model_dump()
        pickup = PickupPoint(**values)
        if request.approval_status == "approved":
            pickup.reviewed_by_admin_user_id = self.user.id
            pickup.reviewed_at = datetime.now(timezone.utc)
        self.db.add(pickup)
        self._commit_audit("pickup.create", "pickup_point", pickup.id, pickup.approval_status)
        self.db.refresh(pickup)
        return self._pickup_dto(pickup)

    def update_pickup_point(
        self, pickup_id: str, request: AdminPickupPointPatchRequestDTO
    ) -> AdminPickupPointDTO:
        pickup = self._pickup(pickup_id)
        values = request.model_dump(exclude_unset=True)
        route_ids = values.get("route_ids", pickup.route_ids)
        group_ids = values.get("route_group_ids", pickup.route_group_ids)
        destination_id = values.get("destination_id", pickup.destination_id)
        self._validate_pickup_references(route_ids, group_ids, destination_id)
        for key, value in values.items():
            setattr(pickup, key, value.strip() if isinstance(value, str) else value)
        self._commit_audit("pickup.update", "pickup_point", pickup.id, ",".join(values.keys()))
        self.db.refresh(pickup)
        return self._pickup_dto(pickup)

    def review_pickup_point(
        self, pickup_id: str, request: AdminPickupPointReviewRequestDTO
    ) -> AdminPickupPointDTO:
        pickup = self._pickup(pickup_id)
        pickup.approval_status = request.status
        pickup.reviewed_by_admin_user_id = self.user.id
        pickup.reviewed_at = datetime.now(timezone.utc)
        pickup.review_note = request.note.strip() if request.note else None
        self._commit_audit("pickup.review", "pickup_point", pickup.id, request.status)
        self.db.refresh(pickup)
        return self._pickup_dto(pickup)

    def publish(self, request: AdminNetworkPublishRequestDTO) -> AdminNetworkVersionDTO:
        if self.db.scalar(select(NetworkVersion).where(NetworkVersion.version == request.version)) is not None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Network version already exists.")
        for previous in self.db.scalars(select(NetworkVersion).where(NetworkVersion.status == "published")).all():
            previous.status = "superseded"
        routes = self.db.scalars(select(Route).order_by(Route.id)).all()
        geometries = self.db.scalars(select(RouteGeometry).order_by(RouteGeometry.route_id)).all()
        pickups = self.db.scalars(select(PickupPoint).order_by(PickupPoint.id)).all()
        snapshot = {
            "routes": [self._route_dto(item).model_dump(mode="json") for item in routes],
            "route_geometries": [self._geometry_dto(item).model_dump(mode="json") for item in geometries],
            "pickup_points": [self._pickup_dto(item).model_dump(mode="json") for item in pickups],
        }
        version = NetworkVersion(
            version=request.version, status="published", notes=request.notes,
            snapshot=snapshot, published_by_admin_user_id=self.user.id,
        )
        self.db.add(version)
        self._commit_audit("network.publish", "network_version", request.version, request.notes)
        self.db.refresh(version)
        return self._version_dto(version)

    def versions(self) -> AdminNetworkVersionsResponseDTO:
        records = self.db.scalars(select(NetworkVersion).order_by(NetworkVersion.published_at.desc())).all()
        return AdminNetworkVersionsResponseDTO(versions=[self._version_dto(item) for item in records])

    def _validate_route_references(
        self, group_id: str, origin_id: str, destination_id: str, destination_ids: list[str], reverse_id: str | None
    ) -> None:
        if self.db.get(RouteGroup, group_id) is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Route group does not exist.")
        for item in {origin_id, destination_id, *destination_ids}:
            if self.db.get(Destination, item) is None:
                raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Destination {item} does not exist.")
        if reverse_id and self.db.get(Route, reverse_id) is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Reverse route does not exist.")

    def _validate_pickup_references(
        self, route_ids: list[str], route_group_ids: list[str], destination_id: str | None
    ) -> None:
        if any(self.db.get(Route, item) is None for item in route_ids):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="One or more routes do not exist.")
        if any(self.db.get(RouteGroup, item) is None for item in route_group_ids):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="One or more route groups do not exist.")
        if destination_id and self.db.get(Destination, destination_id) is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Destination does not exist.")

    def _route(self, route_id: str) -> Route:
        route = self.db.get(Route, route_id)
        if route is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Route not found.")
        return route

    def _pickup(self, pickup_id: str) -> PickupPoint:
        pickup = self.db.get(PickupPoint, pickup_id)
        if pickup is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Boarding area not found.")
        return pickup

    def _route_dto(self, item: Route) -> AdminRouteDTO:
        return AdminRouteDTO.model_validate(item, from_attributes=True)

    def _geometry_dto(self, item: RouteGeometry) -> AdminRouteGeometryDTO:
        return AdminRouteGeometryDTO.model_validate(item, from_attributes=True)

    def _pickup_dto(self, item: PickupPoint) -> AdminPickupPointDTO:
        return AdminPickupPointDTO.model_validate(item, from_attributes=True)

    def _version_dto(self, item: NetworkVersion) -> AdminNetworkVersionDTO:
        return AdminNetworkVersionDTO(
            id=item.id, version=item.version, status=item.status, notes=item.notes,
            published_by_admin_user_id=item.published_by_admin_user_id, published_at=item.published_at,
        )

    def _commit_audit(self, action: str, target_type: str, target_id: str, details: str | None) -> None:
        self.db.add(AuditLog(
            actor_user_id=self.user.id, actor_name=self.user.display_name, action=action,
            target_type=target_type, target_id=target_id, details=details,
        ))
        self.db.commit()

    def _admin_user(self, access_token: str) -> User:
        try:
            payload = TokenService(self.settings).decode_access_token(access_token)
        except InvalidTokenError:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized.")
        user_id = payload.get("sub")
        if not isinstance(user_id, str):
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized.")
        AuthService(self.db, self.settings).current_user(access_token)
        user = self.db.get(User, user_id)
        if user is None or user.role != UserRole.admin:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admin access required.")
        return user
