import os
import json
from pathlib import Path
from collections.abc import Generator
from datetime import datetime, timedelta, timezone

os.environ.setdefault("DATABASE_URL", "sqlite+pysqlite:///:memory:")
os.environ.setdefault("JWT_SECRET", "test-secret-that-is-long-enough-for-local-tests")
os.environ.setdefault("ENVIRONMENT", "test")

import jwt
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, select
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.config import Settings, get_settings
from app.database import Base, get_db
from app.main import app
from app.models.driver_trip import DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.refresh_token import RefreshToken
from app.models.transit_network import Destination, PickupPoint, Route, RouteGeometry, RouteGroup, RouteTransfer
from app.models.user import AccountStatus, User, UserRole
from app.services.password_service import PasswordService
from app.services.token_service import TokenService


@pytest.fixture()
def settings() -> Settings:
    return Settings(
        DATABASE_URL="sqlite+pysqlite:///:memory:",
        JWT_SECRET="test-secret-that-is-long-enough-for-local-tests",
        ENVIRONMENT="test",
        ACCESS_TOKEN_LIFETIME_SECONDS=900,
        REFRESH_TOKEN_LIFETIME_SECONDS=2_592_000,
    )


@pytest.fixture()
def db_session(settings: Settings) -> Generator[Session, None, None]:
    engine = create_engine(
        settings.database_url,
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    Base.metadata.create_all(engine)
    TestingSessionLocal = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    password_service = PasswordService()
    with TestingSessionLocal() as db:
        db.add_all(
            [
                User(
                    email="passenger.dev@sxmlivebus.local",
                    display_name="Development Passenger",
                    password_hash=password_service.hash_password("correct-password"),
                    role=UserRole.passenger,
                    account_status=AccountStatus.active,
                    assigned_vehicle_ids="",
                ),
                User(
                    email="driver.dev@sxmlivebus.local",
                    display_name="Development Driver",
                    password_hash=password_service.hash_password("correct-password"),
                    role=UserRole.driver,
                    account_status=AccountStatus.active,
                    assigned_driver_id="dev-driver-1",
                    assigned_vehicle_ids="mock-bus-001,mock-bus-002",
                ),
                User(
                    email="admin.dev@sxmlivebus.local",
                    display_name="Development Admin",
                    password_hash=password_service.hash_password("correct-password"),
                    role=UserRole.admin,
                    account_status=AccountStatus.active,
                    assigned_vehicle_ids="",
                ),
                User(
                    email="disabled.dev@sxmlivebus.local",
                    display_name="Disabled User",
                    password_hash=password_service.hash_password("correct-password"),
                    role=UserRole.passenger,
                    account_status=AccountStatus.disabled,
                    assigned_vehicle_ids="",
                ),
            ]
        )
        db.commit()
        yield db


@pytest.fixture()
def client(db_session: Session, settings: Settings) -> Generator[TestClient, None, None]:
    def override_db() -> Generator[Session, None, None]:
        yield db_session

    app.dependency_overrides[get_db] = override_db
    app.dependency_overrides[get_settings] = lambda: settings
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()


@pytest.fixture()
def network_client(client: TestClient, db_session: Session) -> TestClient:
    seed_test_network(db_session)
    return client


@pytest.fixture()
def driver_client(network_client: TestClient, db_session: Session) -> TestClient:
    seed_test_vehicles(db_session)
    return network_client


def test_valid_passenger_login(client: TestClient) -> None:
    response = login(client, "passenger.dev@sxmlivebus.local")

    assert response.status_code == 200
    body = response.json()
    assert body["user"]["claims"]["role"] == "passenger"
    assert body["user"]["claims"]["account_status"] == "active"
    assert body["access_token"]
    assert body["refresh_token"]
    assert body["expires_in"] == 900


def test_valid_driver_login(client: TestClient) -> None:
    body = login(client, "driver.dev@sxmlivebus.local").json()

    assert body["user"]["claims"]["role"] == "driver"
    assert body["user"]["claims"]["assigned_driver_id"] == "dev-driver-1"
    assert body["user"]["claims"]["assigned_vehicle_ids"] == ["mock-bus-001", "mock-bus-002"]


def test_valid_admin_login(client: TestClient) -> None:
    body = login(client, "admin.dev@sxmlivebus.local").json()

    assert body["user"]["claims"]["role"] == "admin"


def test_wrong_password_is_generic_invalid_credentials(client: TestClient) -> None:
    response = client.post(
        "/api/v1/auth/login",
        json={"email": "passenger.dev@sxmlivebus.local", "password": "wrong"},
    )

    assert response.status_code == 401
    assert response.json()["detail"] == "Invalid email or password."


def test_unknown_email_is_generic_invalid_credentials(client: TestClient) -> None:
    response = login(client, "missing@sxmlivebus.local")

    assert response.status_code == 401
    assert response.json()["detail"] == "Invalid email or password."


def test_disabled_user_rejected(client: TestClient) -> None:
    response = login(client, "disabled.dev@sxmlivebus.local")

    assert response.status_code == 403


def test_access_token_contains_correct_role(client: TestClient, settings: Settings) -> None:
    body = login(client, "admin.dev@sxmlivebus.local").json()
    payload = jwt.decode(body["access_token"], settings.jwt_secret, algorithms=[settings.jwt_algorithm])

    assert payload["role"] == "admin"
    assert payload["typ"] == "access"


def test_me_returns_current_user(client: TestClient) -> None:
    body = login(client, "driver.dev@sxmlivebus.local").json()

    response = client.get("/api/v1/auth/me", headers=auth_header(body["access_token"]))

    assert response.status_code == 200
    assert response.json()["claims"]["role"] == "driver"


def test_expired_access_token_rejected(client: TestClient, db_session: Session, settings: Settings) -> None:
    user = db_session.scalar(select(User).where(User.email == "passenger.dev@sxmlivebus.local"))
    assert user is not None
    expired = jwt.encode(
        {
            "sub": user.id,
            "role": user.role.value,
            "iat": int((datetime.now(timezone.utc) - timedelta(minutes=20)).timestamp()),
            "exp": int((datetime.now(timezone.utc) - timedelta(minutes=5)).timestamp()),
            "typ": "access",
        },
        settings.jwt_secret,
        algorithm=settings.jwt_algorithm,
    )

    response = client.get("/api/v1/auth/me", headers=auth_header(expired))

    assert response.status_code == 401


def test_refresh_succeeds_and_rotates_token(client: TestClient, db_session: Session) -> None:
    body = login(client, "passenger.dev@sxmlivebus.local").json()

    response = client.post("/api/v1/auth/refresh", json={"refresh_token": body["refresh_token"]})

    assert response.status_code == 200
    refreshed = response.json()
    assert refreshed["refresh_token"] != body["refresh_token"]
    revoked_tokens = db_session.scalars(select(RefreshToken).where(RefreshToken.revoked_at.is_not(None))).all()
    assert len(revoked_tokens) == 1


def test_reused_old_refresh_token_rejected(client: TestClient) -> None:
    body = login(client, "passenger.dev@sxmlivebus.local").json()
    first_refresh = client.post("/api/v1/auth/refresh", json={"refresh_token": body["refresh_token"]})
    assert first_refresh.status_code == 200

    reused = client.post("/api/v1/auth/refresh", json={"refresh_token": body["refresh_token"]})

    assert reused.status_code == 401


def test_expired_refresh_token_rejected(client: TestClient, db_session: Session) -> None:
    body = login(client, "passenger.dev@sxmlivebus.local").json()
    stored_token = db_session.scalar(select(RefreshToken).where(RefreshToken.revoked_at.is_(None)))
    assert stored_token is not None
    stored_token.expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
    db_session.commit()

    response = client.post("/api/v1/auth/refresh", json={"refresh_token": body["refresh_token"]})

    assert response.status_code == 401


def test_revoked_refresh_token_rejected(client: TestClient, db_session: Session) -> None:
    body = login(client, "passenger.dev@sxmlivebus.local").json()
    stored_token = db_session.scalar(select(RefreshToken).where(RefreshToken.revoked_at.is_(None)))
    assert stored_token is not None
    stored_token.revoked_at = datetime.now(timezone.utc)
    db_session.commit()

    response = client.post("/api/v1/auth/refresh", json={"refresh_token": body["refresh_token"]})

    assert response.status_code == 401


def test_logout_revokes_token(client: TestClient, db_session: Session) -> None:
    body = login(client, "passenger.dev@sxmlivebus.local").json()

    response = client.post(
        "/api/v1/auth/logout",
        headers=auth_header(body["access_token"]),
        json={"refresh_token": body["refresh_token"]},
    )

    assert response.status_code == 204
    stored_token = db_session.scalar(select(RefreshToken))
    assert stored_token is not None
    assert stored_token.revoked_at is not None


def test_unknown_role_fails_safely(client: TestClient, settings: Settings) -> None:
    token = jwt.encode(
        {
            "sub": "user-id",
            "role": "superuser",
            "iat": int(datetime.now(timezone.utc).timestamp()),
            "exp": int((datetime.now(timezone.utc) + timedelta(minutes=5)).timestamp()),
            "typ": "access",
        },
        settings.jwt_secret,
        algorithm=settings.jwt_algorithm,
    )

    response = client.get("/api/v1/auth/me", headers=auth_header(token))

    assert response.status_code == 401


def test_malformed_token_rejected(client: TestClient) -> None:
    response = client.get("/api/v1/auth/me", headers=auth_header("not-a-jwt"))

    assert response.status_code == 401


def test_response_json_matches_ios_dto_contract(client: TestClient) -> None:
    body = login(client, "passenger.dev@sxmlivebus.local").json()

    assert set(body.keys()) == {"access_token", "refresh_token", "expires_in", "user"}
    assert set(body["user"].keys()) == {"id", "display_name", "email", "claims"}
    assert {"role", "permissions", "account_status", "assigned_driver_id", "assigned_vehicle_ids", "issued_at", "expires_at"}.issubset(
        set(body["user"]["claims"].keys())
    )


def login(client: TestClient, email: str):
    return client.post("/api/v1/auth/login", json={"email": email, "password": "correct-password"})


def auth_header(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def test_passenger_can_read_network(network_client: TestClient) -> None:
    response = network_client.get("/api/v1/network", headers=login_header(network_client, "passenger.dev@sxmlivebus.local"))
    assert response.status_code == 200
    assert response.json()["routes"]


def test_driver_can_read_network(network_client: TestClient) -> None:
    response = network_client.get("/api/v1/network", headers=login_header(network_client, "driver.dev@sxmlivebus.local"))
    assert response.status_code == 200


def test_admin_can_read_network(network_client: TestClient) -> None:
    response = network_client.get("/api/v1/network", headers=login_header(network_client, "admin.dev@sxmlivebus.local"))
    assert response.status_code == 200


def test_network_requires_authentication(network_client: TestClient) -> None:
    assert network_client.get("/api/v1/network").status_code == 401


def test_expired_token_cannot_read_network(network_client: TestClient, settings: Settings) -> None:
    token = jwt.encode({"sub": "user-id", "role": "passenger", "typ": "access", "iat": 1, "exp": 2}, settings.jwt_secret, algorithm=settings.jwt_algorithm)
    assert network_client.get("/api/v1/network", headers=auth_header(token)).status_code == 401


def test_disabled_user_cannot_read_network(network_client: TestClient, db_session: Session, settings: Settings) -> None:
    user = db_session.scalar(select(User).where(User.email == "disabled.dev@sxmlivebus.local"))
    token = jwt.encode({"sub": user.id, "role": "passenger", "typ": "access", "iat": int(datetime.now(timezone.utc).timestamp()), "exp": int((datetime.now(timezone.utc) + timedelta(minutes=5)).timestamp())}, settings.jwt_secret, algorithm=settings.jwt_algorithm)
    assert network_client.get("/api/v1/network", headers=auth_header(token)).status_code == 403


def test_seeded_network_relationships_and_ios_contract(network_client: TestClient) -> None:
    body = network_client.get("/api/v1/network", headers=login_header(network_client, "passenger.dev@sxmlivebus.local")).json()
    assert set(body) == {"schema_version", "data_version", "generated_at", "last_updated_at", "demo_only", "destinations", "route_groups", "routes", "route_geometries", "pickup_points", "transfers"}
    assert len(body["routes"]) == 4
    assert {item["direction"] for item in body["routes"]} == {"westbound", "eastbound", "northbound", "southbound"}
    route_ids = {item["id"] for item in body["routes"]}
    pickup_ids = {item["id"] for item in body["pickup_points"]}
    assert all(item["reverse_route_id"] in route_ids for item in body["routes"])
    assert all(len(item["coordinates"]) >= 2 for item in body["route_geometries"])
    assert all(set(item["route_ids"]).issubset(route_ids) for item in body["pickup_points"])
    assert all(item["from_route_id"] in route_ids and item["to_route_id"] in route_ids for item in body["transfers"])
    assert all(item["arrival_pickup_point_id"] in pickup_ids and item["departure_pickup_point_id"] in pickup_ids for item in body["transfers"])
    assert all(item["is_active"] for item in body["routes"] + body["pickup_points"] + body["transfers"])


def test_route_detail_geometry_pickups_and_lists(network_client: TestClient) -> None:
    headers = login_header(network_client, "passenger.dev@sxmlivebus.local")
    route_id = "demo-philipsburg-maho-westbound"
    assert network_client.get("/api/v1/destinations", headers=headers).status_code == 200
    assert network_client.get("/api/v1/routes", headers=headers).status_code == 200
    assert network_client.get(f"/api/v1/routes/{route_id}", headers=headers).status_code == 200
    assert network_client.get(f"/api/v1/routes/{route_id}/geometry", headers=headers).status_code == 200
    assert network_client.get(f"/api/v1/routes/{route_id}/pickup-points", headers=headers).status_code == 200
    assert network_client.get("/api/v1/pickup-points", headers=headers).status_code == 200
    assert network_client.get("/api/v1/transfers", headers=headers).status_code == 200


def test_inactive_network_data_excluded(network_client: TestClient, db_session: Session) -> None:
    db_session.get(Route, "demo-philipsburg-maho-westbound").is_active = False
    db_session.commit()
    body = network_client.get("/api/v1/routes", headers=login_header(network_client, "passenger.dev@sxmlivebus.local")).json()
    assert "demo-philipsburg-maho-westbound" not in {item["id"] for item in body}


def test_repeated_test_seed_does_not_duplicate(db_session: Session) -> None:
    seed_test_network(db_session)
    seed_test_network(db_session)
    assert len(db_session.scalars(select(Route)).all()) == 4
    assert len(db_session.scalars(select(PickupPoint)).all()) == 14
    assert len(db_session.scalars(select(RouteTransfer)).all()) == 2


def test_driver_can_list_assigned_vehicles(driver_client: TestClient) -> None:
    response = driver_client.get("/api/v1/driver/vehicles", headers=login_header(driver_client, "driver.dev@sxmlivebus.local"))
    assert response.status_code == 200
    assert [item["id"] for item in response.json()] == ["bus-204"]


def test_passenger_and_admin_receive_403_for_driver_vehicles(driver_client: TestClient) -> None:
    assert driver_client.get("/api/v1/driver/vehicles", headers=login_header(driver_client, "passenger.dev@sxmlivebus.local")).status_code == 403
    assert driver_client.get("/api/v1/driver/vehicles", headers=login_header(driver_client, "admin.dev@sxmlivebus.local")).status_code == 403


def test_disabled_driver_rejected(driver_client: TestClient, db_session: Session) -> None:
    password_service = PasswordService()
    db_session.add(User(email="disabled.driver@sxmlivebus.local", display_name="Disabled Driver", password_hash=password_service.hash_password("correct-password"), role=UserRole.driver, account_status=AccountStatus.disabled, assigned_vehicle_ids="bus-204"))
    db_session.commit()
    response = login(driver_client, "disabled.driver@sxmlivebus.local")
    assert response.status_code == 403


def test_valid_trip_start_and_active_trip_restoration(driver_client: TestClient) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    response = start_trip(driver_client, headers)
    assert response.status_code == 200
    trip = response.json()
    assert trip["status"] == "active"
    assert trip["vehicle"]["id"] == "bus-204"
    active = driver_client.get("/api/v1/driver/active-trip", headers=headers)
    assert active.status_code == 200
    assert active.json()["trip"]["id"] == trip["id"]


def test_missing_unauthorized_and_inactive_vehicle_rejected(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    assert start_trip(driver_client, headers, vehicle_id="missing").status_code == 404
    assert start_trip(driver_client, headers, vehicle_id="bus-101").status_code == 403
    db_session.get(Vehicle, "bus-204").is_active = False
    db_session.commit()
    assert start_trip(driver_client, headers).status_code == 400


def test_invalid_and_inactive_route_rejected(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    assert start_trip(driver_client, headers, route_id="missing-route").status_code == 400
    db_session.get(Route, "demo-philipsburg-maho-westbound").is_active = False
    db_session.commit()
    assert start_trip(driver_client, headers).status_code == 400


def test_second_active_trip_and_vehicle_conflict_rejected(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    assert start_trip(driver_client, headers).status_code == 200
    assert start_trip(driver_client, headers).status_code == 409
    other = db_session.scalar(select(User).where(User.email == "passenger.dev@sxmlivebus.local"))
    other.role = UserRole.driver
    other.account_status = AccountStatus.active
    db_session.get(Vehicle, "bus-204").assigned_driver_user_id = other.id
    db_session.commit()
    other_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    assert start_trip(driver_client, other_headers).status_code == 409


def test_valid_location_duplicate_and_invalid_locations(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, headers).json()["id"]
    event = location_event("event-1")
    response = upload_locations(driver_client, headers, trip_id, [event])
    assert response.status_code == 200
    assert response.json()["accepted_event_ids"] == ["event-1"]
    assert db_session.scalar(select(VehicleLocation).where(VehicleLocation.client_event_id == "event-1")) is not None
    duplicate = upload_locations(driver_client, headers, trip_id, [event])
    assert duplicate.json()["duplicate_event_ids"] == ["event-1"]
    assert upload_locations(driver_client, headers, trip_id, [location_event("bad-lat", latitude=91)]).status_code == 422
    assert upload_locations(driver_client, headers, trip_id, [location_event("bad-accuracy", horizontal_accuracy=-1)]).status_code == 422
    assert upload_locations(driver_client, headers, trip_id, [location_event("bad-speed", speed=100)]).status_code == 422
    assert upload_locations(driver_client, headers, trip_id, [location_event("future", recorded_at=datetime.now(timezone.utc) + timedelta(minutes=5))]).status_code == 400
    assert upload_locations(driver_client, headers, trip_id, [location_event("old", recorded_at=datetime.now(timezone.utc) - timedelta(hours=7))]).status_code == 400


def test_location_for_ended_and_another_driver_trip_rejected(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, headers).json()["id"]
    assert driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=headers, json={}).status_code == 200
    assert upload_locations(driver_client, headers, trip_id, [location_event("after-end")]).status_code == 400
    other = db_session.scalar(select(User).where(User.email == "passenger.dev@sxmlivebus.local"))
    other.role = UserRole.driver
    db_session.get(Vehicle, "bus-101").assigned_driver_user_id = other.id
    db_session.commit()
    other_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    other_trip = start_trip(driver_client, other_headers, vehicle_id="bus-101").json()["id"]
    assert upload_locations(driver_client, headers, other_trip, [location_event("wrong-driver")]).status_code == 403


def test_valid_trip_end_twice_and_active_trip_disappears(driver_client: TestClient) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, headers).json()["id"]
    first = driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=headers, json={"final_location": location_event("final")})
    second = driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=headers, json={})
    active = driver_client.get("/api/v1/driver/active-trip", headers=headers)
    assert first.status_code == 200
    assert second.status_code == 200
    assert active.json()["trip"] is None


def login_header(client: TestClient, email: str) -> dict[str, str]:
    return auth_header(login(client, email).json()["access_token"])


def seed_test_vehicles(db: Session) -> None:
    driver = db.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    assert driver is not None
    vehicles = [
        ("bus-101", "BUS 101", "BUS 101", None),
        ("bus-204", "BUS 204", "BUS 204", driver.id),
        ("bus-518", "BUS 518", "BUS 518", None),
    ]
    for vehicle_id, code, display_name, driver_id in vehicles:
        if db.get(Vehicle, vehicle_id) is None:
            db.add(Vehicle(id=vehicle_id, vehicle_code=code, display_name=display_name, assigned_driver_user_id=driver_id, is_active=True))
        else:
            vehicle = db.get(Vehicle, vehicle_id)
            vehicle.vehicle_code = code
            vehicle.display_name = display_name
            vehicle.assigned_driver_user_id = driver_id
            vehicle.is_active = True
    db.commit()


def start_trip(
    client: TestClient,
    headers: dict[str, str],
    vehicle_id: str = "bus-204",
    route_id: str = "demo-philipsburg-maho-westbound",
):
    return client.post("/api/v1/driver/trips/start", headers=headers, json={"vehicle_id": vehicle_id, "route_id": route_id})


def upload_locations(client: TestClient, headers: dict[str, str], trip_id: str, events: list[dict]):
    return client.post(f"/api/v1/driver/trips/{trip_id}/locations", headers=headers, json={"events": events})


def location_event(
    event_id: str,
    latitude: float = 18.0360,
    longitude: float = -63.0784,
    horizontal_accuracy: float = 12,
    speed: float | None = 8,
    heading: float | None = 90,
    recorded_at: datetime | None = None,
) -> dict:
    return {
        "client_event_id": event_id,
        "latitude": latitude,
        "longitude": longitude,
        "horizontal_accuracy": horizontal_accuracy,
        "speed": speed,
        "heading": heading,
        "recorded_at": (recorded_at or datetime.now(timezone.utc)).isoformat(),
    }


def seed_test_network(db: Session) -> None:
    data_root = Path("/demo-data")
    routes_data = json.loads((data_root / "sxm_bus_routes.geojson").read_text())
    pickups_data = json.loads((data_root / "sxm_pickup_points.geojson").read_text())
    transfers_data = json.loads((data_root / "sxm_route_transfers.json").read_text())
    destination_values = [
        ("philipsburg", "Philipsburg", 18.0262, -63.0458), ("maho", "Maho", 18.0391, -63.1267),
        ("simpson-bay", "Simpson Bay", 18.0360, -63.0784), ("cole-bay", "Cole Bay", 18.0319, -63.0661),
        ("dutch-quarter", "Dutch Quarter", 18.0442, -63.0485),
    ]
    for identifier, name, latitude, longitude in destination_values:
        if db.get(Destination, identifier) is None:
            db.add(Destination(id=identifier, name=name, aliases=[], latitude=latitude, longitude=longitude, is_active=True, demo_note="test demo"))
    if db.get(RouteGroup, "demo-philipsburg-maho") is None:
        db.add_all([
            RouteGroup(id="demo-philipsburg-maho", display_name="Philipsburg - Maho Demo", origin_destination_id="philipsburg", destination_destination_id="maho", is_active=True, demo_note="test demo"),
            RouteGroup(id="demo-cole-bay-dutch-quarter", display_name="Cole Bay - Dutch Quarter Demo", origin_destination_id="cole-bay", destination_destination_id="dutch-quarter", is_active=True, demo_note="test demo"),
        ])
    db.flush()
    for feature in routes_data["features"]:
        p = feature["properties"]
        if db.get(Route, p["route_id"]) is None:
            db.add(Route(id=p["route_id"], route_group_id=p["route_group_id"], name=p["name"], display_name=p["display_name"], origin_name=p["origin_name"], destination_name=p["destination_name"], direction=p["direction"], reverse_route_id=None, origin_destination_id=p["origin_destination_id"], destination_destination_id=p["destination_id"], destination_ids=p["destination_ids"], color=p["color"], loops=p["loops"], is_active=p["active"], demo_note="test demo"))
    db.flush()
    for feature in routes_data["features"]:
        p = feature["properties"]
        db.get(Route, p["route_id"]).reverse_route_id = p["reverse_route_id"]
        if db.get(RouteGeometry, p["route_id"]) is None:
            db.add(RouteGeometry(route_id=p["route_id"], coordinates=feature["geometry"]["coordinates"], version="demo-v1"))
    for sequence, feature in enumerate(pickups_data["features"], 1):
        p = feature["properties"]
        if db.get(PickupPoint, p["pickup_point_id"]) is None:
            longitude, latitude = feature["geometry"]["coordinates"]
            db.add(PickupPoint(id=p["pickup_point_id"], name=p["name"], landmark=p["landmark"], latitude=latitude, longitude=longitude, direction=p["direction"], route_ids=p["route_ids"], route_group_ids=p["route_group_ids"], destination_id=None, sequence=sequence, is_official_stop=p["is_official_stop"], is_accessible=p["is_accessible"], is_active=p["active"], demo_note="test demo"))
    db.flush()
    for item in transfers_data:
        if db.get(RouteTransfer, item["id"]) is None:
            db.add(RouteTransfer(id=item["id"], from_route_id=item["fromRouteID"], to_route_id=item["toRouteID"], arrival_pickup_point_id=item["arrivalPickupPointID"], departure_pickup_point_id=item["departurePickupPointID"], transfer_destination_id=item["transferLocationDestinationID"], transfer_location_name=item["transferLocationName"], walking_distance_meters=item["minimumTransferWalkingDistanceMetres"], minimum_transfer_minutes=item["minimumTransferMinutes"], instructions=item["instructions"], is_active=item["isActive"], demo_note=item["demoNote"]))
    db.commit()
