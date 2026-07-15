import json
from pathlib import Path

from sqlalchemy import select

from app.config import get_settings
from app.database import SessionLocal
from app.models.transit_network import Destination, PickupPoint, Route, RouteGeometry, RouteGroup, RouteTransfer

DATA_ROOT = Path("/demo-data")
DEMO_NOTE = "Demo-only network data imported from the bundled iOS resources."

DESTINATIONS = [
    ("philipsburg", "Philipsburg", ["Town"], 18.0262, -63.0458, True),
    ("maho", "Maho", ["Airport"], 18.0391, -63.1267, True),
    ("simpson-bay", "Simpson Bay", ["Lagoon"], 18.0360, -63.0784, True),
    ("cole-bay", "Cole Bay", ["Causeway"], 18.0319, -63.0661, True),
    ("dutch-quarter", "Dutch Quarter", ["Dutch Quarter Demo"], 18.0442, -63.0485, True),
    ("marigot", "Marigot", [], None, None, False),
    ("french-quarter", "French Quarter", [], None, None, False),
]

ROUTE_GROUPS = [
    ("demo-philipsburg-maho", "Philipsburg - Maho Demo", "philipsburg", "maho"),
    ("demo-cole-bay-dutch-quarter", "Cole Bay - Dutch Quarter Demo", "cole-bay", "dutch-quarter"),
]


def load_json(name: str) -> object:
    with (DATA_ROOT / name).open(encoding="utf-8") as handle:
        return json.load(handle)


def upsert(db, model, identifier: str, values: dict) -> object:
    record = db.get(model, identifier)
    if record is None:
        record = model(id=identifier, **values)
        db.add(record)
    else:
        for key, value in values.items():
            setattr(record, key, value)
    return record


def main() -> None:
    if get_settings().environment not in {"development", "test"}:
        raise RuntimeError("Demo network data can only be seeded in development or test environments.")

    route_collection = load_json("sxm_bus_routes.geojson")
    pickup_collection = load_json("sxm_pickup_points.geojson")
    transfers = load_json("sxm_route_transfers.json")

    with SessionLocal() as db:
        for identifier, name, aliases, latitude, longitude, is_active in DESTINATIONS:
            upsert(db, Destination, identifier, {
                "name": name, "aliases": aliases, "latitude": latitude, "longitude": longitude,
                "is_active": is_active, "demo_note": DEMO_NOTE,
            })
        db.flush()

        for identifier, display_name, origin_id, destination_id in ROUTE_GROUPS:
            upsert(db, RouteGroup, identifier, {
                "display_name": display_name, "origin_destination_id": origin_id,
                "destination_destination_id": destination_id, "is_active": True, "demo_note": DEMO_NOTE,
            })
        db.flush()

        route_features = route_collection["features"]
        route_ids = {feature["properties"]["route_id"] for feature in route_features}
        for feature in route_features:
            properties = feature["properties"]
            route_id = properties["route_id"]
            destination_ids = properties.get("destination_ids", [])
            if not set(destination_ids).issubset({item[0] for item in DESTINATIONS}):
                raise RuntimeError(f"Route {route_id} references an unknown destination.")
            upsert(db, Route, route_id, {
                "route_group_id": properties["route_group_id"], "name": properties["name"],
                "display_name": properties["display_name"], "origin_name": properties["origin_name"],
                "destination_name": properties["destination_name"], "direction": properties["direction"],
                "reverse_route_id": None, "origin_destination_id": properties["origin_destination_id"],
                "destination_destination_id": properties["destination_id"], "destination_ids": destination_ids,
                "color": properties["color"], "loops": properties.get("loops", False),
                "is_active": properties.get("active", True), "demo_note": DEMO_NOTE,
            })
        db.flush()

        for feature in route_features:
            properties = feature["properties"]
            route_id = properties["route_id"]
            reverse_id = properties.get("reverse_route_id")
            if reverse_id not in route_ids:
                raise RuntimeError(f"Route {route_id} has an unknown reverse route.")
            db.get(Route, route_id).reverse_route_id = reverse_id
            coordinates = feature["geometry"]["coordinates"]
            if feature["geometry"]["type"] != "LineString" or len(coordinates) < 2:
                raise RuntimeError(f"Route {route_id} has invalid geometry.")
            geometry = db.get(RouteGeometry, route_id)
            values = {"coordinates": coordinates, "version": "demo-v1"}
            if geometry is None:
                db.add(RouteGeometry(route_id=route_id, **values))
            else:
                geometry.coordinates = coordinates
                geometry.version = "demo-v1"
        db.flush()

        pickup_ids: set[str] = set()
        for sequence, feature in enumerate(pickup_collection["features"], start=1):
            properties = feature["properties"]
            pickup_id = properties["pickup_point_id"]
            pickup_ids.add(pickup_id)
            referenced_routes = set(properties.get("route_ids", []))
            if not referenced_routes.issubset(route_ids):
                raise RuntimeError(f"Pickup {pickup_id} references an unknown route.")
            longitude, latitude = feature["geometry"]["coordinates"][:2]
            upsert(db, PickupPoint, pickup_id, {
                "name": properties["name"], "landmark": properties.get("landmark", ""),
                "side_of_road": properties.get("side_of_road", "unknown"),
                "boarding_landmark": properties.get("boarding_landmark"),
                "boarding_instructions": properties.get("boarding_instructions"),
                "safety_note": properties.get("safety_note"),
                "latitude": latitude, "longitude": longitude, "direction": properties["direction"],
                "route_ids": properties.get("route_ids", []), "route_group_ids": properties.get("route_group_ids", []),
                "destination_id": None, "sequence": sequence,
                "is_official_stop": properties.get("is_official_stop", False),
                "is_accessible": properties.get("is_accessible", False),
                "is_active": properties.get("active", True), "demo_note": DEMO_NOTE,
            })
        db.flush()

        for item in transfers:
            if item["fromRouteID"] not in route_ids or item["toRouteID"] not in route_ids:
                raise RuntimeError(f"Transfer {item['id']} references an unknown route.")
            if item["arrivalPickupPointID"] not in pickup_ids or item["departurePickupPointID"] not in pickup_ids:
                raise RuntimeError(f"Transfer {item['id']} references an unknown pickup point.")
            upsert(db, RouteTransfer, item["id"], {
                "from_route_id": item["fromRouteID"], "to_route_id": item["toRouteID"],
                "arrival_pickup_point_id": item["arrivalPickupPointID"],
                "departure_pickup_point_id": item["departurePickupPointID"],
                "transfer_destination_id": item["transferLocationDestinationID"],
                "transfer_location_name": item["transferLocationName"],
                "walking_distance_meters": item.get("minimumTransferWalkingDistanceMetres"),
                "minimum_transfer_minutes": item["minimumTransferMinutes"],
                "instructions": item.get("instructions", []), "is_active": item.get("isActive", True),
                "demo_note": item.get("demoNote") or DEMO_NOTE,
            })
        db.commit()


if __name__ == "__main__":
    main()
