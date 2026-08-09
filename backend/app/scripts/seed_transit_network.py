import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

from sqlalchemy import select

from app.config import get_settings
from app.database import SessionLocal
from app.models.driver_trip import DriverTrip, DriverTripStatus, Vehicle
from app.models.driver_route_assignment import DriverRouteAssignment, DriverRouteAssignmentStatus
from app.models.service_alert import ServiceAlert
from app.models.transit_network import Destination, PickupPoint, Route, RouteGeometry, RouteGroup, RouteTransfer
from app.models.user import User
from app.services.provisional_route_service import load_and_validate_route

PROVISIONAL_DATA_ROOT = Path(__file__).resolve().parents[2] / "data/provisional_routes"
ROUTE_PATH = PROVISIONAL_DATA_ROOT / "philipsburg_to_maho_provisional.geojson"
LANDMARK_PATH = PROVISIONAL_DATA_ROOT / "philipsburg_to_maho_landmark_candidates.geojson"

ROUTE_GROUP_ID = "provisional-philipsburg-maho"
ROUTE_ID = "provisional-philipsburg-maho-outbound"
DESTINATION_ID = "mullet-bay-provisional"
LEGACY_DEMO_PREFIX = "demo-"
PROVISIONAL_NOTE = (
    "Provisional community-mapped route based on Visit St. Maarten information and a community route map; "
    "pending field verification. Exact road path, boarding availability and endpoint may vary by driver."
)

SUPPORTED_DESTINATIONS = [
    ("philipsburg", "Philipsburg", ["Town"], 18.0262, -63.0458),
    ("cole-bay", "Cole Bay", ["Causeway"], 18.0319, -63.0661),
    ("simpson-bay", "Simpson Bay", ["Lagoon"], 18.0360, -63.0784),
    ("maho", "Maho", ["Airport"], 18.0391, -63.1267),
]


def upsert(db, model, identifier: str, values: dict) -> object:
    record = db.get(model, identifier)
    if record is None:
        record = model(id=identifier, **values)
        db.add(record)
    else:
        for key, value in values.items():
            setattr(record, key, value)
    return record


def load_landmarks() -> list[dict]:
    collection = json.loads(LANDMARK_PATH.read_text(encoding="utf-8"))
    if collection.get("type") != "FeatureCollection" or len(collection.get("features", [])) != 8:
        raise RuntimeError("Approved landmark file must contain exactly eight features.")
    landmarks = sorted(collection["features"], key=lambda feature: feature["properties"]["sequence"])
    if [item["properties"]["sequence"] for item in landmarks] != list(range(1, 9)):
        raise RuntimeError("Approved landmark sequence must be contiguous from 1 through 8.")
    return landmarks


def seed(db) -> None:
    route = load_and_validate_route(ROUTE_PATH)
    landmarks = load_landmarks()

    for identifier, name, aliases, latitude, longitude in SUPPORTED_DESTINATIONS:
        upsert(db, Destination, identifier, {
            "name": name, "aliases": aliases, "latitude": latitude, "longitude": longitude,
            "is_active": True, "demo_note": None,
        })
    upsert(db, Destination, DESTINATION_ID, {
        "name": "Maho / Mullet Bay route endpoint — Provisional", "aliases": ["Maho", "Mullet Bay"],
        "latitude": route.coordinates[-1][1], "longitude": route.coordinates[-1][0],
        "is_active": True, "demo_note": PROVISIONAL_NOTE,
    })
    db.flush()

    upsert(db, RouteGroup, ROUTE_GROUP_ID, {
        "display_name": "Philipsburg–Maho", "origin_destination_id": "philipsburg",
        "destination_destination_id": DESTINATION_ID, "is_active": True, "demo_note": PROVISIONAL_NOTE,
    })
    db.flush()
    upsert(db, Route, ROUTE_ID, {
        "route_group_id": ROUTE_GROUP_ID, "name": "philipsburg-to-maho",
        "display_name": "Philipsburg to Maho — Provisional", "origin_name": "Philipsburg",
        "destination_name": "Maho / Mullet Bay", "direction": "outbound", "reverse_route_id": None,
        "origin_destination_id": "philipsburg", "destination_destination_id": DESTINATION_ID,
        "destination_ids": ["cole-bay", "simpson-bay", "maho", DESTINATION_ID],
        "color": "#8E44AD", "loops": False, "is_active": True, "demo_note": PROVISIONAL_NOTE,
    })
    geometry = db.get(RouteGeometry, ROUTE_ID)
    if geometry is None:
        db.add(RouteGeometry(route_id=ROUTE_ID, coordinates=route.coordinates, version="community-provisional-v1"))
    else:
        geometry.coordinates = route.coordinates
        geometry.version = "community-provisional-v1"

    approved_pickup_ids: set[str] = set()
    for feature in landmarks:
        properties = feature["properties"]
        longitude, latitude = feature["geometry"]["coordinates"]
        pickup_id = f"boarding-area-{properties['candidate_id']}"
        approved_pickup_ids.add(pickup_id)
        upsert(db, PickupPoint, pickup_id, {
            "name": properties["name"],
            "landmark": f"Recommended boarding area — {properties['general_area']}",
            "side_of_road": "unknown",
            "boarding_landmark": f"Board near {properties['name']}",
            "boarding_instructions": "Recommended boarding area only. Confirm the destination sign and boarding location with the driver.",
            "safety_note": "Roadside safety, crossing conditions and exact boarding side are pending field verification.",
            "latitude": latitude, "longitude": longitude, "direction": "outbound",
            "route_ids": [ROUTE_ID], "route_group_ids": [ROUTE_GROUP_ID],
            "destination_id": DESTINATION_ID if properties["sequence"] == 8 else None,
            "sequence": properties["sequence"], "is_official_stop": False, "is_accessible": False,
            "is_active": True,
            "demo_note": f"{properties['notes']} Source: {properties['source']} Pending field verification.",
        })
    db.flush()

    demo_route_ids = set(db.scalars(select(Route.id).where(Route.id.like(f"{LEGACY_DEMO_PREFIX}%"))).all())
    demo_group_ids = set(db.scalars(select(RouteGroup.id).where(RouteGroup.id.like(f"{LEGACY_DEMO_PREFIX}%"))).all())
    for transfer in db.scalars(select(RouteTransfer)).all():
        if transfer.id.startswith(LEGACY_DEMO_PREFIX) or transfer.from_route_id in demo_route_ids or transfer.to_route_id in demo_route_ids:
            db.delete(transfer)
    db.flush()
    for pickup in db.scalars(select(PickupPoint)).all():
        if pickup.id.startswith(LEGACY_DEMO_PREFIX):
            db.delete(pickup)
    for demo_route_id in demo_route_ids:
        route_record = db.get(Route, demo_route_id)
        route_record.is_active = False
        route_record.reverse_route_id = None
        if route_record.geometry is not None:
            db.delete(route_record.geometry)
    for demo_group_id in demo_group_ids:
        db.get(RouteGroup, demo_group_id).is_active = False
    for destination in db.scalars(select(Destination)).all():
        if destination.id not in {item[0] for item in SUPPORTED_DESTINATIONS} | {DESTINATION_ID} and destination.demo_note:
            destination.is_active = False

    now = datetime.now(timezone.utc)
    for trip in db.scalars(select(DriverTrip).where(DriverTrip.route_id.in_(demo_route_ids), DriverTrip.status == DriverTripStatus.active)).all():
        trip.status = DriverTripStatus.cancelled
        trip.ended_at = now
    for alert in db.scalars(select(ServiceAlert)).all():
        alert.affected_route_ids = [item for item in alert.affected_route_ids if item not in demo_route_ids]
        alert.affected_route_group_ids = [item for item in alert.affected_route_group_ids if item not in demo_group_ids]

    db.flush()
    active_routes = db.scalars(select(Route).where(Route.is_active.is_(True))).all()
    if {item.id for item in active_routes} != {ROUTE_ID}:
        raise RuntimeError("Transit seed must leave exactly one active outbound route.")
    if db.scalars(select(RouteTransfer).where(RouteTransfer.is_active.is_(True))).first() is not None:
        raise RuntimeError("Transit seed must not leave active transfers.")
    if set(db.scalars(select(PickupPoint.id).where(PickupPoint.is_active.is_(True))).all()) != approved_pickup_ids:
        raise RuntimeError("Transit seed must leave exactly the eight approved boarding areas.")

    driver = db.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    admin = db.scalar(select(User).where(User.email == "admin.dev@sxmlivebus.local"))
    vehicle = db.get(Vehicle, "bus-204")
    if driver and admin and vehicle:
        assignment = db.scalar(select(DriverRouteAssignment).where(
            DriverRouteAssignment.driver_user_id == driver.id,
            DriverRouteAssignment.vehicle_id == vehicle.id,
            DriverRouteAssignment.route_id == ROUTE_ID,
            DriverRouteAssignment.status.in_([DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active]),
        ))
        if assignment is None:
            db.add(DriverRouteAssignment(
                driver_user_id=driver.id, vehicle_id=vehicle.id, route_id=ROUTE_ID,
                status=DriverRouteAssignmentStatus.scheduled,
                effective_from=now - timedelta(minutes=5), effective_until=None,
                assigned_by_admin_user_id=admin.id, driver_acknowledged_at=now,
                admin_notes="Development Driver assignment",
            ))


def main() -> None:
    if get_settings().environment not in {"development", "test"}:
        raise RuntimeError("Local transit seeding is restricted to development and test environments.")
    with SessionLocal() as db:
        seed(db)
        db.commit()


if __name__ == "__main__":
    main()
