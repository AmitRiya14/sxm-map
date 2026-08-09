from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


class NetworkDestinationResponse(BaseModel):
    id: str
    name: str
    aliases: list[str]
    latitude: float | None
    longitude: float | None
    supported_route_group_ids: list[str]
    is_active: bool
    demo_note: str | None


class RouteGroupResponse(BaseModel):
    id: str
    display_name: str
    origin_destination_id: str
    destination_destination_id: str
    is_active: bool
    demo_note: str | None


class RouteResponse(BaseModel):
    id: str
    route_group_id: str
    name: str
    display_name: str
    origin_name: str
    destination_name: str
    direction: str
    reverse_route_id: str | None
    origin_destination_id: str
    destination_destination_id: str
    destination_ids: list[str]
    color: str
    loops: bool
    is_active: bool
    demo_note: str | None
    driver_notes: str | None = None
    turnaround_instructions: str | None = None
    service_status: str = "active"
    service_status_reason: str | None = None


class RouteGeometryResponse(BaseModel):
    route_id: str
    coordinates: list[list[float]]
    version: str
    updated_at: datetime


class PickupPointResponse(BaseModel):
    id: str
    name: str
    landmark: str
    side_of_road: str
    boarding_landmark: str | None
    boarding_instructions: str | None
    safety_note: str | None
    latitude: float
    longitude: float
    direction: str
    route_ids: list[str]
    route_group_ids: list[str]
    destination_id: str | None
    sequence: int | None
    is_official_stop: bool
    is_accessible: bool
    is_active: bool
    demo_note: str | None


class RouteTransferResponse(BaseModel):
    id: str
    from_route_id: str
    to_route_id: str
    arrival_pickup_point_id: str
    departure_pickup_point_id: str
    transfer_destination_id: str
    transfer_location_name: str
    walking_distance_meters: float | None
    minimum_transfer_minutes: int
    instructions: list[str]
    is_active: bool
    demo_note: str | None


class NetworkBootstrapResponse(BaseModel):
    model_config = ConfigDict(extra="forbid")

    schema_version: int = 1
    data_version: str
    generated_at: datetime
    last_updated_at: datetime
    demo_only: bool
    destinations: list[NetworkDestinationResponse]
    route_groups: list[RouteGroupResponse]
    routes: list[RouteResponse]
    route_geometries: list[RouteGeometryResponse]
    pickup_points: list[PickupPointResponse]
    transfers: list[RouteTransferResponse]
