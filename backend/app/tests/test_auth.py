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
from pydantic import ValidationError
from sqlalchemy import create_engine, select
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.config import Settings, get_settings
from app.database import Base, get_db
from app.main import app
from app.models.driver_trip import DriverOperationalStatus, DriverTrip, DriverTripStatus, Vehicle, VehicleLocation
from app.models.driver_route_assignment import DriverRouteAssignment, DriverRouteAssignmentStatus
from app.models.passenger_report import PassengerReport
from app.models.password_reset_token import PasswordResetToken
from app.models.refresh_token import RefreshToken
from app.models.service_alert import ServiceAlert, ServiceAlertSeverity
from app.models.transit_network import Destination, PickupPoint, Route, RouteGeometry, RouteGroup, RouteTransfer
from app.models.user import AccountStatus, User, UserRole
from app.services.password_service import PasswordService
from app.services.password_reset_delivery import development_password_reset_outbox
from app.services.stale_trip_service import StaleTripService
from app.services.token_service import TokenService
from app.services.walking_directions_service import clear_walking_directions_cache


@pytest.fixture()
def settings() -> Settings:
    return Settings(
        DATABASE_URL="sqlite+pysqlite:///:memory:",
        JWT_SECRET="test-secret-that-is-long-enough-for-local-tests",
        ENVIRONMENT="test",
        ACCESS_TOKEN_LIFETIME_SECONDS=900,
        REFRESH_TOKEN_LIFETIME_SECONDS=2_592_000,
        PASSWORD_RESET_DELIVERY_PROVIDER="local_capture",
    )


@pytest.fixture()
def db_session(settings: Settings) -> Generator[Session, None, None]:
    development_password_reset_outbox.clear()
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


def test_admin_creates_pending_driver_approves_and_assigns_vehicle(driver_client: TestClient, db_session: Session) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    created = driver_client.post(
        "/api/v1/admin/drivers",
        headers=admin_headers,
        json={
            "email": "new.driver@sxmlivebus.local",
            "display_name": "New Driver",
            "assigned_vehicle_ids": ["bus-101"],
        },
    )

    assert created.status_code == 200
    driver = created.json()
    assert driver["account_status"] == "pending"
    assert driver["assigned_vehicle_ids"] == ["bus-101"]
    assert db_session.get(Vehicle, "bus-101").assigned_driver_user_id == driver["id"]
    assert driver_client.get("/api/v1/admin/drivers?status=pending", headers=admin_headers).json()["drivers"][0]["id"] == driver["id"]

    approved = driver_client.patch(
        f"/api/v1/admin/drivers/{driver['id']}/status",
        headers=admin_headers,
        json={"account_status": "active"},
    )
    assert approved.status_code == 200
    assert approved.json()["account_status"] == "active"


def test_admin_driver_creation_rejects_duplicate_and_conflicting_vehicle(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    duplicate = driver_client.post(
        "/api/v1/admin/drivers",
        headers=admin_headers,
        json={"email": "driver.dev@sxmlivebus.local", "display_name": "Duplicate"},
    )
    conflicting = driver_client.post(
        "/api/v1/admin/drivers",
        headers=admin_headers,
        json={
            "email": "other.driver@sxmlivebus.local",
            "display_name": "Other Driver",
            "assigned_vehicle_ids": ["bus-204"],
        },
    )

    assert duplicate.status_code == 409
    assert conflicting.status_code == 409


def test_admin_creates_assigns_and_deactivates_vehicle(driver_client: TestClient, db_session: Session) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    driver = db_session.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    created = driver_client.post(
        "/api/v1/admin/vehicles",
        headers=admin_headers,
        json={
            "id": "bus-777",
            "vehicle_code": "BUS 777",
            "display_name": "Airport Bus 777",
            "assigned_driver_user_id": driver.id,
            "is_active": True,
        },
    )

    assert created.status_code == 200
    assert created.json()["assigned_driver_display_name"] == driver.display_name
    assert "bus-777" in db_session.get(User, driver.id).assigned_vehicle_id_list
    listed = driver_client.get("/api/v1/admin/vehicles", headers=admin_headers)
    assert any(vehicle["id"] == "bus-777" for vehicle in listed.json()["vehicles"])

    unassigned = driver_client.patch(
        "/api/v1/admin/vehicles/bus-777",
        headers=admin_headers,
        json={"clear_driver_assignment": True, "is_active": True},
    )
    assert unassigned.status_code == 200
    assert unassigned.json()["assigned_driver_user_id"] is None
    assert "bus-777" not in db_session.get(User, driver.id).assigned_vehicle_id_list

    replacement = User(
        email="replacement.driver@sxmlivebus.local",
        display_name="Replacement Driver",
        password_hash=PasswordService().hash_password("ReplacementPassword123"),
        role=UserRole.driver,
        account_status=AccountStatus.active,
        assigned_vehicle_ids="",
        is_active=True,
    )
    db_session.add(replacement)
    db_session.commit()
    reassigned = driver_client.patch(
        "/api/v1/admin/vehicles/bus-777",
        headers=admin_headers,
        json={"assigned_driver_user_id": replacement.id, "is_active": True},
    )
    assert reassigned.status_code == 200
    assert reassigned.json()["assigned_driver_user_id"] == replacement.id
    assert "bus-777" in db_session.get(User, replacement.id).assigned_vehicle_id_list

    protected = driver_client.patch(
        "/api/v1/admin/vehicles/bus-204",
        headers=admin_headers,
        json={"assigned_driver_user_id": replacement.id},
    )
    assert protected.status_code == 409

    updated = driver_client.patch(
        "/api/v1/admin/vehicles/bus-777",
        headers=admin_headers,
        json={"clear_driver_assignment": True, "is_active": False},
    )
    assert updated.status_code == 200
    assert updated.json()["assigned_driver_user_id"] is None
    assert updated.json()["is_active"] is False


def test_admin_fleet_feed_classifies_active_offline_and_out_of_service(driver_client: TestClient, db_session: Session) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("fleet-active")]).status_code == 200

    fleet = driver_client.get("/api/v1/admin/operations/fleet", headers=admin_headers)
    statuses = {vehicle["vehicle_id"]: vehicle["fleet_status"] for vehicle in fleet.json()["vehicles"]}
    assert fleet.status_code == 200
    assert statuses["bus-204"] == "active"
    assert statuses["bus-101"] == "offline"

    assert driver_client.patch(
        f"/api/v1/driver/trips/{trip_id}/operational-status",
        headers=driver_headers,
        json={"status": "out_of_service", "reason": "vehicle_issue"},
    ).status_code == 200
    fleet = driver_client.get("/api/v1/admin/operations/fleet", headers=admin_headers).json()["vehicles"]
    assert next(vehicle for vehicle in fleet if vehicle["vehicle_id"] == "bus-204")["fleet_status"] == "out_of_service"


def test_admin_operational_statistics_reports_provisional_route_coverage(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    start_trip(driver_client, driver_headers)

    response = driver_client.get("/api/v1/admin/operations/statistics", headers=admin_headers)

    assert response.status_code == 200
    assert response.json()["active_trips"] == 1
    assert response.json()["active_routes_with_service"] == 1
    assert 0 < response.json()["route_coverage_percent"] <= 100


def test_password_reset_is_generic_single_use_and_revokes_sessions(client: TestClient, db_session: Session) -> None:
    old_session = login(client, "passenger.dev@sxmlivebus.local").json()
    requested = client.post(
        "/api/v1/auth/password-reset/request",
        json={"email": "passenger.dev@sxmlivebus.local"},
    )

    assert requested.status_code == 200
    assert "eligible account" in requested.json()["message"]
    assert requested.json()["development_reset_token"]
    assert len(development_password_reset_outbox) == 1
    reset_url = development_password_reset_outbox[0].reset_url
    raw_token = reset_url.split("token=", 1)[1]
    stored = db_session.scalar(select(PasswordResetToken))
    assert stored is not None
    assert raw_token not in stored.token_hash

    confirmed = client.post(
        "/api/v1/auth/password-reset/confirm",
        json={"token": raw_token, "new_password": "NewSecurePassword123"},
    )
    assert confirmed.status_code == 200
    assert login(client, "passenger.dev@sxmlivebus.local", password="correct-password").status_code == 401
    assert login(client, "passenger.dev@sxmlivebus.local", password="NewSecurePassword123").status_code == 200
    assert client.post("/api/v1/auth/refresh", json={"refresh_token": old_session["refresh_token"]}).status_code == 401
    assert client.post(
        "/api/v1/auth/password-reset/confirm",
        json={"token": raw_token, "new_password": "AnotherSecurePassword123"},
    ).status_code == 400


def test_password_reset_unknown_email_does_not_enumerate_account(client: TestClient) -> None:
    response = client.post(
        "/api/v1/auth/password-reset/request",
        json={"email": "missing@sxmlivebus.local"},
    )

    assert response.status_code == 200
    assert "eligible account" in response.json()["message"]
    assert response.json()["development_reset_token"] is None
    assert development_password_reset_outbox == []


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


def test_production_config_rejects_placeholder_jwt_secret() -> None:
    with pytest.raises(ValidationError):
        Settings(
            APP_ENV="production",
            DATABASE_URL="postgresql+psycopg://user:password@db.example.com:5432/sxmlivebus",
            JWT_SECRET="replace-with-a-long-random-development-secret",
            ALLOWED_CORS_ORIGINS="https://admin.sxmlivebus.example",
            PASSWORD_RESET_DELIVERY_PROVIDER="disabled",
        )


def test_production_config_rejects_wildcard_cors() -> None:
    with pytest.raises(ValidationError):
        Settings(
            APP_ENV="production",
            DATABASE_URL="postgresql+psycopg://user:password@db.example.com:5432/sxmlivebus",
            JWT_SECRET="a-production-secret-value-that-is-long-enough",
            ALLOWED_CORS_ORIGINS="*",
            PASSWORD_RESET_DELIVERY_PROVIDER="disabled",
        )


def test_staging_and_production_do_not_enable_demo_seed_defaults() -> None:
    staging = Settings(
        APP_ENV="staging",
        DATABASE_URL="postgresql+psycopg://user:password@staging-db.example.com:5432/sxmlivebus",
        JWT_SECRET="a-staging-secret-value-that-is-long-enough",
        ALLOWED_CORS_ORIGINS="https://staging.sxmlivebus.example",
        PASSWORD_RESET_DELIVERY_PROVIDER="disabled",
    )
    production = Settings(
        APP_ENV="production",
        DATABASE_URL="postgresql+psycopg://user:password@db.example.com:5432/sxmlivebus",
        JWT_SECRET="a-production-secret-value-that-is-long-enough",
        ALLOWED_CORS_ORIGINS="https://admin.sxmlivebus.example",
        PASSWORD_RESET_DELIVERY_PROVIDER="disabled",
    )

    assert staging.demo_seed_enabled is False
    assert production.demo_seed_enabled is False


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


def login(client: TestClient, email: str, password: str = "correct-password"):
    return client.post("/api/v1/auth/login", json={"email": email, "password": password})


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
    assert body["demo_only"] is False
    assert len(body["routes"]) == 1
    assert {item["direction"] for item in body["routes"]} == {"outbound"}
    route_ids = {item["id"] for item in body["routes"]}
    pickup_ids = {item["id"] for item in body["pickup_points"]}
    assert all(item["reverse_route_id"] is None for item in body["routes"])
    assert all(len(item["coordinates"]) >= 2 for item in body["route_geometries"])
    assert all(set(item["route_ids"]).issubset(route_ids) for item in body["pickup_points"])
    assert {"side_of_road", "boarding_landmark", "boarding_instructions", "safety_note"}.issubset(body["pickup_points"][0])
    assert len(body["pickup_points"]) == 8
    assert all(item["side_of_road"] == "unknown" for item in body["pickup_points"])
    assert all(not item["is_official_stop"] for item in body["pickup_points"])
    assert all(item["from_route_id"] in route_ids and item["to_route_id"] in route_ids for item in body["transfers"])
    assert all(item["arrival_pickup_point_id"] in pickup_ids and item["departure_pickup_point_id"] in pickup_ids for item in body["transfers"])
    assert all(item["is_active"] for item in body["routes"] + body["pickup_points"] + body["transfers"])
    assert body["transfers"] == []


def test_route_detail_geometry_pickups_and_lists(network_client: TestClient) -> None:
    headers = login_header(network_client, "passenger.dev@sxmlivebus.local")
    route_id = "provisional-philipsburg-maho-outbound"
    assert network_client.get("/api/v1/destinations", headers=headers).status_code == 200
    assert network_client.get("/api/v1/routes", headers=headers).status_code == 200
    assert network_client.get(f"/api/v1/routes/{route_id}", headers=headers).status_code == 200
    assert network_client.get(f"/api/v1/routes/{route_id}/geometry", headers=headers).status_code == 200
    assert network_client.get(f"/api/v1/routes/{route_id}/pickup-points", headers=headers).status_code == 200
    assert network_client.get("/api/v1/pickup-points", headers=headers).status_code == 200
    assert network_client.get("/api/v1/transfers", headers=headers).status_code == 200


def test_network_allows_active_route_without_reverse_route(
    network_client: TestClient,
    db_session: Session,
) -> None:
    response = network_client.get(
        "/api/v1/network",
        headers=login_header(network_client, "passenger.dev@sxmlivebus.local"),
    )
    assert response.status_code == 200
    route = next(item for item in response.json()["routes"] if item["id"] == "provisional-philipsburg-maho-outbound")
    assert route["reverse_route_id"] is None
    assert route["loops"] is False


def test_inactive_network_data_excluded(network_client: TestClient, db_session: Session) -> None:
    db_session.get(Route, "provisional-philipsburg-maho-outbound").is_active = False
    db_session.commit()
    body = network_client.get("/api/v1/routes", headers=login_header(network_client, "passenger.dev@sxmlivebus.local")).json()
    assert "provisional-philipsburg-maho-outbound" not in {item["id"] for item in body}


def test_repeated_test_seed_does_not_duplicate(db_session: Session) -> None:
    seed_test_network(db_session)
    seed_test_network(db_session)
    assert len(db_session.scalars(select(Route)).all()) == 1
    assert len(db_session.scalars(select(PickupPoint)).all()) == 8
    assert len(db_session.scalars(select(RouteTransfer)).all()) == 0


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
    assert start_trip(driver_client, headers, vehicle_id="bus-101").status_code == 404
    db_session.get(Vehicle, "bus-204").is_active = False
    db_session.commit()
    assert start_trip(driver_client, headers).status_code == 400


def test_invalid_and_inactive_route_rejected(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    assert start_trip(driver_client, headers, route_id="missing-route").status_code == 404
    db_session.get(Route, "provisional-philipsburg-maho-outbound").is_active = False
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
    create_test_assignment(db_session, other, "bus-204")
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
    create_test_assignment(db_session, other, "bus-101")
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


def test_live_vehicles_empty_before_trip(driver_client: TestClient) -> None:
    response = driver_client.get("/api/v1/live-vehicles")

    assert response.status_code == 200
    assert response.json() == {"vehicles": []}


def test_live_vehicles_returns_active_vehicle_with_latest_location(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    older = location_event("event-older", latitude=18.03, longitude=-63.07, recorded_at=datetime.now(timezone.utc) - timedelta(seconds=10))
    latest = location_event("event-latest", latitude=18.04, longitude=-63.08, recorded_at=datetime.now(timezone.utc))
    assert upload_locations(driver_client, driver_headers, trip_id, [older, latest]).status_code == 200

    response = driver_client.get("/api/v1/live-vehicles", headers=passenger_headers)

    assert response.status_code == 200
    body = response.json()
    assert len(body["vehicles"]) == 1
    vehicle = body["vehicles"][0]
    assert vehicle["vehicle_id"] == "bus-204"
    assert vehicle["vehicle_code"] == "BUS 204"
    assert vehicle["display_name"] == "BUS 204"
    assert vehicle["route_id"] == "provisional-philipsburg-maho-outbound"
    assert vehicle["latitude"] == 18.04
    assert vehicle["longitude"] == -63.08
    assert vehicle["trip_id"] == trip_id
    assert vehicle["status"] == "active"
    assert vehicle["freshness"] == "fresh"
    assert "location_timestamp" in vehicle
    assert "server_received_at" in vehicle


def test_live_vehicles_excludes_old_locations(driver_client: TestClient, db_session: Session, settings: Settings) -> None:
    settings.live_vehicle_max_age_seconds = 120
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("old-live-event")]).status_code == 200
    location = db_session.scalar(select(VehicleLocation).where(VehicleLocation.client_event_id == "old-live-event"))
    location.received_at = datetime.now(timezone.utc) - timedelta(seconds=180)
    db_session.commit()

    response = driver_client.get("/api/v1/live-vehicles", headers=passenger_headers)

    assert response.status_code == 200
    assert response.json()["vehicles"] == []


def test_recent_active_vehicle_remains_visible(driver_client: TestClient, settings: Settings) -> None:
    settings.live_vehicle_max_age_seconds = 120
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("recent-live-event")]).status_code == 200

    response = driver_client.get("/api/v1/live-vehicles", headers=passenger_headers)

    assert response.status_code == 200
    vehicles = response.json()["vehicles"]
    assert len(vehicles) == 1
    assert vehicles[0]["trip_id"] == trip_id


def test_live_vehicles_excludes_ended_trips_and_trips_without_locations(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"] == []
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("event-1")]).status_code == 200
    assert driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"]

    assert driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=driver_headers, json={}).status_code == 200

    assert driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"] == []


def test_live_vehicles_does_not_expose_driver_private_fields(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("event-1")]).status_code == 200

    vehicle = driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"][0]

    assert "driver_user_id" not in vehicle
    assert "driver_name" not in vehicle
    assert "driver_email" not in vehicle
    assert "access_token" not in vehicle
    assert "authorization" not in vehicle


def test_live_vehicles_deduplicates_same_vehicle(driver_client: TestClient, db_session: Session) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    first_trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, first_trip_id, [location_event("event-1")]).status_code == 200
    driver = db_session.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    duplicate_trip = DriverTrip(
        driver_user_id=driver.id,
        vehicle_id="bus-204",
        route_id="provisional-philipsburg-maho-outbound",
        status=DriverTripStatus.active,
        started_at=datetime.now(timezone.utc),
    )
    db_session.add(duplicate_trip)
    db_session.flush()
    db_session.add(
        VehicleLocation(
            trip_id=duplicate_trip.id,
            vehicle_id="bus-204",
            route_id="provisional-philipsburg-maho-outbound",
            client_event_id="manual-duplicate",
            latitude=18.05,
            longitude=-63.09,
            horizontal_accuracy=8,
            speed=8,
            heading=90,
            recorded_at=datetime.now(timezone.utc),
        )
    )
    db_session.commit()

    vehicles = driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"]

    assert len([vehicle for vehicle in vehicles if vehicle["vehicle_id"] == "bus-204"]) == 1


def test_live_vehicles_excludes_invalid_coordinates(driver_client: TestClient, db_session: Session) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    trip = db_session.get(DriverTrip, trip_id)
    db_session.add(
        VehicleLocation(
            trip_id=trip.id,
            vehicle_id=trip.vehicle_id,
            route_id=trip.route_id,
            client_event_id="manual-invalid",
            latitude=91,
            longitude=-63.08,
            horizontal_accuracy=8,
            speed=8,
            heading=90,
            recorded_at=datetime.now(timezone.utc),
        )
    )
    db_session.commit()

    response = driver_client.get("/api/v1/live-vehicles", headers=passenger_headers)

    assert response.status_code == 200
    assert response.json()["vehicles"] == []


def test_duplicate_location_upload_does_not_create_additional_row(driver_client: TestClient, db_session: Session) -> None:
    headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, headers).json()["id"]
    event = location_event("event-1")
    assert upload_locations(driver_client, headers, trip_id, [event]).json()["accepted_event_ids"] == ["event-1"]

    duplicate = upload_locations(driver_client, headers, trip_id, [event])

    assert duplicate.status_code == 200
    assert duplicate.json()["accepted_event_ids"] == []
    assert duplicate.json()["duplicate_event_ids"] == ["event-1"]
    rows = db_session.scalars(select(VehicleLocation).where(VehicleLocation.client_event_id == "event-1")).all()
    assert len(rows) == 1


def test_ending_trip_removes_vehicle_from_live_vehicles(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("event-1")]).status_code == 200
    assert driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"]

    assert driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=driver_headers, json={}).status_code == 200

    assert driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"] == []


def test_unauthorized_driver_write_endpoints_rejected(driver_client: TestClient) -> None:
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]

    assert start_trip(driver_client, passenger_headers).status_code == 403
    assert upload_locations(driver_client, passenger_headers, trip_id, [location_event("passenger-write")]).status_code == 403
    assert driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=passenger_headers, json={}).status_code == 403


def test_stale_maintenance_expires_eligible_trip(driver_client: TestClient, db_session: Session, settings: Settings) -> None:
    settings.trip_auto_expire_seconds = 1_800
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    trip = db_session.get(DriverTrip, trip_id)
    trip.started_at = datetime.now(timezone.utc) - timedelta(seconds=2_000)
    db_session.commit()

    expired_count = StaleTripService(db_session, settings).expire_eligible_trips()
    db_session.refresh(trip)

    assert expired_count == 1
    assert trip.status == DriverTripStatus.ended
    assert trip.ended_at is not None
    assert driver_client.get("/api/v1/driver/active-trip", headers=driver_headers).json()["trip"] is None


def test_stale_maintenance_does_not_expire_healthy_trip(driver_client: TestClient, db_session: Session, settings: Settings) -> None:
    settings.trip_auto_expire_seconds = 1_800
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]

    expired_count = StaleTripService(db_session, settings).expire_eligible_trips()
    trip = db_session.get(DriverTrip, trip_id)

    assert expired_count == 0
    assert trip.status == DriverTripStatus.active


def test_upload_to_expired_trip_is_rejected(driver_client: TestClient, db_session: Session, settings: Settings) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    trip = db_session.get(DriverTrip, trip_id)
    trip.status = DriverTripStatus.ended
    trip.ended_at = datetime.now(timezone.utc)
    db_session.commit()

    response = upload_locations(driver_client, driver_headers, trip_id, [location_event("after-expire")])

    assert response.status_code == 400


def test_admin_summary_requires_admin_role(driver_client: TestClient) -> None:
    assert driver_client.get("/api/v1/admin/operations/summary").status_code == 401


def test_passenger_and_driver_cannot_access_admin_summary(driver_client: TestClient) -> None:
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")

    assert driver_client.get("/api/v1/admin/operations/summary", headers=passenger_headers).status_code == 403
    assert driver_client.get("/api/v1/admin/operations/summary", headers=driver_headers).status_code == 403


def test_admin_summary_aggregate_counts_are_correct(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("admin-counts")]).status_code == 200

    response = driver_client.get("/api/v1/admin/operations/summary", headers=admin_headers)

    assert response.status_code == 200
    body = response.json()
    assert body["database_reachable"] is True
    assert body["active_trip_count"] == 1
    assert body["live_vehicle_count"] == 1
    assert body["active_vehicle_count"] == 3
    assert body["active_route_count"] > 0
    assert "driver_email" not in body


def test_stale_only_admin_action_refuses_healthy_trip(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]

    response = driver_client.post(f"/api/v1/admin/operations/stale-trips/{trip_id}/expire", headers=admin_headers)

    assert response.status_code == 409


def test_passenger_service_alerts_returns_active_current_alerts(driver_client: TestClient, db_session: Session) -> None:
    alert = service_alert(route_ids=["provisional-philipsburg-maho-outbound"])
    db_session.add(alert)
    db_session.commit()

    response = driver_client.get("/api/v1/service-alerts")

    assert response.status_code == 200
    body = response.json()
    assert len(body["alerts"]) == 1
    assert body["alerts"][0]["title"] == "Route delay"
    assert "driver_email" not in body["alerts"][0]


def test_service_alerts_exclude_inactive_and_expired(driver_client: TestClient, db_session: Session) -> None:
    db_session.add(service_alert(alert_id="inactive-alert", is_active=False))
    db_session.add(service_alert(alert_id="expired-alert", starts_at=datetime.now(timezone.utc) - timedelta(hours=2), ends_at=datetime.now(timezone.utc) - timedelta(hours=1)))
    db_session.commit()

    response = driver_client.get("/api/v1/service-alerts")

    assert response.status_code == 200
    assert response.json()["alerts"] == []


def test_service_alert_route_filtering(driver_client: TestClient, db_session: Session) -> None:
    db_session.add(service_alert(route_ids=["provisional-philipsburg-maho-outbound"]))
    db_session.commit()

    matching = driver_client.get("/api/v1/service-alerts?route_id=provisional-philipsburg-maho-outbound")
    nonmatching = driver_client.get("/api/v1/service-alerts?route_id=nonexistent-route")

    assert len(matching.json()["alerts"]) == 1
    assert nonmatching.json()["alerts"] == []


def test_admin_can_create_and_edit_service_alert(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    payload = {
        "title": "Route advisory",
        "message": "Expect short delays.",
        "severity": "warning",
        "affected_route_ids": ["provisional-philipsburg-maho-outbound"],
        "affected_route_group_ids": [],
        "starts_at": datetime.now(timezone.utc).isoformat(),
        "ends_at": None,
        "is_active": True,
    }

    created = driver_client.post("/api/v1/admin/service-alerts", headers=admin_headers, json=payload)
    alert_id = created.json()["id"]
    updated = driver_client.patch("/api/v1/admin/service-alerts/" + alert_id, headers=admin_headers, json={"title": "Updated advisory"})

    assert created.status_code == 200
    assert updated.status_code == 200
    assert updated.json()["title"] == "Updated advisory"


def test_driver_and_passenger_cannot_use_admin_alert_endpoints(driver_client: TestClient) -> None:
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")

    assert driver_client.get("/api/v1/admin/service-alerts", headers=passenger_headers).status_code == 403
    assert driver_client.get("/api/v1/admin/service-alerts", headers=driver_headers).status_code == 403


def test_invalid_service_alert_route_and_date_range_rejected(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    base = {
        "title": "Route advisory",
        "message": "Expect short delays.",
        "severity": "warning",
        "affected_route_group_ids": [],
        "starts_at": datetime.now(timezone.utc).isoformat(),
        "ends_at": None,
        "is_active": True,
    }
    invalid_route = {**base, "affected_route_ids": ["missing-route"]}
    invalid_dates = {
        **base,
        "affected_route_ids": [],
        "starts_at": datetime.now(timezone.utc).isoformat(),
        "ends_at": (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat(),
    }

    assert driver_client.post("/api/v1/admin/service-alerts", headers=admin_headers, json=invalid_route).status_code == 422
    assert driver_client.post("/api/v1/admin/service-alerts", headers=admin_headers, json=invalid_dates).status_code == 422


def test_admin_trip_list_requires_admin_and_shows_active_trip(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("trip-list")]).status_code == 200

    assert driver_client.get("/api/v1/admin/operations/trips").status_code == 401
    assert driver_client.get("/api/v1/admin/operations/trips", headers=passenger_headers).status_code == 403
    response = driver_client.get("/api/v1/admin/operations/trips?status=active", headers=admin_headers)

    assert response.status_code == 200
    trip = response.json()["trips"][0]
    assert trip["trip_id"] == trip_id
    assert trip["vehicle_code"] == "BUS 204"
    assert trip["freshness_status"] in {"fresh", "delayed"}
    assert "driver_email" not in trip


def test_admin_trip_list_classifies_stale_and_excludes_ended_from_active(driver_client: TestClient, db_session: Session, settings: Settings) -> None:
    settings.trip_stale_warning_seconds = 60
    settings.trip_auto_expire_seconds = 120
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    trip = db_session.get(DriverTrip, trip_id)
    trip.started_at = datetime.now(timezone.utc) - timedelta(seconds=90)
    db_session.commit()

    stale = driver_client.get("/api/v1/admin/operations/trips?status=stale", headers=admin_headers)
    assert stale.status_code == 200
    assert stale.json()["trips"][0]["freshness_status"] == "stale"

    trip.status = DriverTripStatus.ended
    trip.ended_at = datetime.now(timezone.utc)
    db_session.commit()
    active = driver_client.get("/api/v1/admin/operations/trips?status=active", headers=admin_headers)
    assert active.json()["trips"] == []


def test_driver_operational_status_updates_live_vehicle_response(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("status-live")]).status_code == 200

    response = driver_client.patch(
        f"/api/v1/driver/trips/{trip_id}/operational-status",
        headers=driver_headers,
        json={"status": "delayed", "reason": "traffic", "passenger_note": "Traffic near Simpson Bay"},
    )
    live = driver_client.get("/api/v1/live-vehicles").json()["vehicles"][0]

    assert response.status_code == 200
    assert response.json()["operational_status"] == "delayed"
    assert live["operational_status"] == "delayed"
    assert live["passenger_note"] == "Traffic near Simpson Bay"
    assert "driver_user_id" not in live


def test_operational_status_rejects_invalid_other_driver_and_ended_trip(driver_client: TestClient, db_session: Session) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]

    passenger = db_session.scalar(select(User).where(User.email == "passenger.dev@sxmlivebus.local"))
    passenger.role = UserRole.driver
    db_session.commit()

    assert driver_client.patch(
        f"/api/v1/driver/trips/{trip_id}/operational-status",
        headers=passenger_headers,
        json={"status": "full"},
    ).status_code == 403
    assert driver_client.patch(
        f"/api/v1/driver/trips/{trip_id}/operational-status",
        headers=driver_headers,
        json={"status": "not_real"},
    ).status_code == 422

    assert driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=driver_headers, json={}).status_code == 200
    assert driver_client.patch(
        f"/api/v1/driver/trips/{trip_id}/operational-status",
        headers=driver_headers,
        json={"status": "full"},
    ).status_code == 400


def test_new_trip_defaults_to_in_service_and_old_note_does_not_carry(driver_client: TestClient, db_session: Session) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    first_trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert driver_client.patch(
        f"/api/v1/driver/trips/{first_trip_id}/operational-status",
        headers=driver_headers,
        json={"status": "full", "passenger_note": "First note"},
    ).status_code == 200
    assert driver_client.post(f"/api/v1/driver/trips/{first_trip_id}/end", headers=driver_headers, json={}).status_code == 200

    second = start_trip(driver_client, driver_headers).json()
    assert second["operational_status"] == DriverOperationalStatus.in_service.value
    assert second["passenger_note"] is None


def test_driver_trip_history_returns_owned_trips_and_shift_summary(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip = start_trip(driver_client, driver_headers).json()
    assert driver_client.patch(
        f"/api/v1/driver/trips/{trip['id']}/operational-status",
        headers=driver_headers,
        json={"status": "emergency", "passenger_note": "Emergency stop"},
    ).status_code == 200
    assert driver_client.post(f"/api/v1/driver/trips/{trip['id']}/end", headers=driver_headers, json={}).status_code == 200

    response = driver_client.get("/api/v1/driver/trips/history?limit=5", headers=driver_headers)

    assert response.status_code == 200
    assert response.json()["trips"][0]["id"] == trip["id"]
    assert response.json()["trips"][0]["operational_status"] == "emergency"
    assert response.json()["summary"]["trip_count"] == 1
    assert response.json()["summary"]["completed_trip_count"] == 1
    assert response.json()["summary"]["total_service_seconds"] >= 0
    assert response.json()["summary"]["last_trip_ended_at"] is not None


def test_driver_trip_history_requires_driver_and_valid_limit(driver_client: TestClient) -> None:
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")

    assert driver_client.get("/api/v1/driver/trips/history", headers=passenger_headers).status_code == 403
    assert driver_client.get("/api/v1/driver/trips/history?limit=0", headers=driver_headers).status_code == 422


def test_valid_unauthenticated_passenger_report_and_admin_review(driver_client: TestClient, db_session: Session) -> None:
    payload = {
        "category": "missing_bus",
        "description": "The listed bus never arrived.",
        "route_id": "provisional-philipsburg-maho-outbound",
        "source": "active_journey",
        "app_environment": "localDevelopment",
    }
    submitted = driver_client.post("/api/v1/passenger-reports", json=payload)
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    listed = driver_client.get("/api/v1/admin/passenger-reports?status=new", headers=admin_headers)
    report_id = submitted.json()["id"]
    updated = driver_client.patch(
        f"/api/v1/admin/passenger-reports/{report_id}",
        headers=admin_headers,
        json={"status": "reviewing", "admin_note": "Checking live vehicle history."},
    )

    assert submitted.status_code == 200
    assert submitted.json()["status"] == "received"
    assert db_session.get(PassengerReport, report_id) is not None
    assert listed.status_code == 200
    assert listed.json()["reports"][0]["id"] == report_id
    assert updated.status_code == 200
    assert updated.json()["status"] == "reviewing"
    assert updated.json()["description"] == payload["description"]


def test_passenger_report_validation_and_admin_authorization(driver_client: TestClient) -> None:
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")

    assert driver_client.post("/api/v1/passenger-reports", json={"category": "bad", "description": "abc"}).status_code == 422
    assert driver_client.post("/api/v1/passenger-reports", json={"category": "other", "description": "x" * 1001}).status_code == 422
    assert driver_client.post(
        "/api/v1/passenger-reports",
        json={"category": "other", "description": "Need help", "contact_email": "not-an-email", "contact_consent": True},
    ).status_code == 422
    assert driver_client.get("/api/v1/admin/passenger-reports", headers=passenger_headers).status_code == 403
    assert driver_client.get("/api/v1/admin/passenger-reports", headers=driver_headers).status_code == 403


def test_walking_directions_valid_request_returns_route_steps_and_uses_lon_lat_order(
    network_client: TestClient,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    fake_client = install_fake_walking_provider(monkeypatch)
    configure_walking_settings(settings)
    clear_walking_directions_cache()

    response = walking_request(network_client)

    assert response.status_code == 200
    body = response.json()
    assert body["source"] == "openrouteservice"
    assert body["availability"] == "available"
    assert body["distance_metres"] == 421.6
    assert body["duration_seconds"] == 360.0
    assert body["coordinates"][0] == {"latitude": 18.02985, "longitude": -63.06673}
    assert body["coordinates"][1] == {"latitude": 18.0302, "longitude": -63.068}
    assert body["steps"][0]["maneuver"] == "start"
    assert body["steps"][1]["maneuver"] == "turnLeft"
    assert body["steps"][2]["maneuver"] == "turnRight"
    assert body["steps"][3]["maneuver"] == "continueStraight"
    assert body["steps"][4]["maneuver"] == "arrive"
    assert fake_client.calls[0]["json"]["coordinates"] == [[-63.06673, 18.02985], [-63.07, 18.0315]]
    assert fake_client.calls[0]["headers"]["Authorization"] == "test-openrouteservice-key"


def test_walking_directions_invalid_coordinate_ranges(network_client: TestClient, settings: Settings) -> None:
    configure_walking_settings(settings)
    response = walking_request(network_client, origin_latitude=91)

    assert response.status_code == 422
    assert response.json()["detail"] == "origin_latitude is out of range."


def test_walking_directions_rejects_nan_and_infinite_values(network_client: TestClient, settings: Settings) -> None:
    configure_walking_settings(settings)

    nan_response = walking_request(network_client, origin_latitude="nan")
    infinite_response = walking_request(network_client, origin_latitude="inf")

    assert nan_response.status_code == 422
    assert nan_response.json()["detail"] == "origin_latitude must be finite."
    assert infinite_response.status_code == 422
    assert infinite_response.json()["detail"] == "origin_latitude must be finite."


def test_walking_directions_rejects_identical_origin_destination(network_client: TestClient, settings: Settings) -> None:
    configure_walking_settings(settings)
    response = walking_request(
        network_client,
        destination_latitude=18.02985,
        destination_longitude=-63.06673,
    )

    assert response.status_code == 422
    assert response.json()["detail"] == "Origin and destination must be different."


def test_walking_directions_rejects_excessive_distance(network_client: TestClient, settings: Settings) -> None:
    configure_walking_settings(settings)
    settings.walking_directions_max_distance_metres = 100

    response = walking_request(network_client)

    assert response.status_code == 422
    assert response.json()["detail"] == "Requested walking route is too long."


def test_walking_directions_pickup_point_validation(
    network_client: TestClient,
    db_session: Session,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    install_fake_walking_provider(monkeypatch)
    configure_walking_settings(settings)
    clear_walking_directions_cache()
    pickup = db_session.scalar(select(PickupPoint).where(PickupPoint.is_active.is_(True)))
    assert pickup is not None

    valid_response = walking_request(
        network_client,
        destination_latitude=pickup.latitude,
        destination_longitude=pickup.longitude,
        pickup_point_id=pickup.id,
    )
    missing_response = walking_request(network_client, pickup_point_id="missing-pickup")
    mismatch_response = walking_request(
        network_client,
        destination_latitude=pickup.latitude + 0.02,
        destination_longitude=pickup.longitude,
        pickup_point_id=pickup.id,
    )

    assert valid_response.status_code == 200
    assert missing_response.status_code == 404
    assert missing_response.json()["detail"] == "Pickup point not found."
    assert mismatch_response.status_code == 422
    assert mismatch_response.json()["detail"] == "Destination does not match pickup point coordinates."


def test_walking_directions_missing_api_key_returns_service_unavailable(network_client: TestClient, settings: Settings) -> None:
    configure_walking_settings(settings, api_key="")

    response = walking_request(network_client)

    assert response.status_code == 503
    assert response.json()["detail"] == "Walking directions are temporarily unavailable."


def test_walking_directions_timeout_rate_limit_and_auth_failures(
    network_client: TestClient,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    configure_walking_settings(settings)
    clear_walking_directions_cache()
    install_fake_walking_provider(monkeypatch, timeout=True)
    assert walking_request(network_client).status_code == 504

    clear_walking_directions_cache()
    install_fake_walking_provider(monkeypatch, status_code=429)
    assert walking_request(network_client).status_code == 429

    clear_walking_directions_cache()
    install_fake_walking_provider(monkeypatch, status_code=401)
    response = walking_request(network_client)
    assert response.status_code == 502
    assert response.json()["detail"] == "Walking directions provider authentication failed."


def test_walking_directions_malformed_provider_response_and_empty_geometry(
    network_client: TestClient,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    configure_walking_settings(settings)
    clear_walking_directions_cache()
    install_fake_walking_provider(monkeypatch, payload={"features": []})
    assert walking_request(network_client).status_code == 502

    clear_walking_directions_cache()
    payload = walking_provider_payload()
    payload["features"][0]["geometry"]["coordinates"] = []
    install_fake_walking_provider(monkeypatch, payload=payload)
    response = walking_request(network_client)
    assert response.status_code == 502
    assert response.json()["detail"] == "Walking directions provider returned empty geometry."


def test_walking_directions_cache_prevents_duplicate_provider_calls(
    network_client: TestClient,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    fake_client = install_fake_walking_provider(monkeypatch)
    configure_walking_settings(settings)
    clear_walking_directions_cache()

    first = walking_request(network_client)
    second = walking_request(network_client, origin_latitude=18.0298501, origin_longitude=-63.0667301)

    assert first.status_code == 200
    assert second.status_code == 200
    assert len(fake_client.calls) == 1


def test_walking_directions_response_does_not_expose_api_key(
    network_client: TestClient,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    install_fake_walking_provider(monkeypatch, status_code=401)
    configure_walking_settings(settings, api_key="super-secret-openrouteservice-key")
    clear_walking_directions_cache()

    response = walking_request(network_client)

    assert response.status_code == 502
    assert "super-secret-openrouteservice-key" not in response.text
    assert "super-secret-openrouteservice-key" not in caplog.text


def test_admin_network_crud_approval_service_status_and_publish(driver_client: TestClient) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    route_payload = {
        "id": "admin-test-route-outbound", "route_group_id": "provisional-philipsburg-maho",
        "name": "Admin Test Route", "display_name": "Philipsburg → Test Endpoint",
        "origin_name": "Philipsburg", "destination_name": "Test Endpoint", "direction": "outbound",
        "origin_destination_id": "philipsburg", "destination_destination_id": "maho",
        "destination_ids": ["maho"], "color": "#3366FF",
        "driver_notes": "Use the signed turnaround.", "turnaround_instructions": "Turn only at the terminal.",
    }
    created_route = driver_client.post("/api/v1/admin/network/routes", headers=admin_headers, json=route_payload)
    assert created_route.status_code == 200
    geometry = driver_client.put(
        "/api/v1/admin/network/routes/admin-test-route-outbound/geometry", headers=admin_headers,
        json={"coordinates": [[-63.0458, 18.0262], [-63.0600, 18.0310]], "version": "admin-test-v1"},
    )
    assert geometry.status_code == 200
    detour = driver_client.patch(
        "/api/v1/admin/network/routes/admin-test-route-outbound/service-status", headers=admin_headers,
        json={"status": "detour", "reason": "Road closure near the waterfront"},
    )
    assert detour.status_code == 200
    assert detour.json()["service_status"] == "detour"
    pickup_payload = {
        "id": "admin-test-pickup", "name": "Admin Test Boarding Area", "landmark": "Near the blue building",
        "side_of_road": "right", "latitude": 18.027, "longitude": -63.047, "direction": "outbound",
        "route_ids": ["admin-test-route-outbound"], "route_group_ids": ["provisional-philipsburg-maho"],
        "approval_status": "provisional",
    }
    assert driver_client.post("/api/v1/admin/network/pickup-points", headers=admin_headers, json=pickup_payload).status_code == 200
    before = driver_client.get("/api/v1/network", headers=passenger_headers).json()
    assert "admin-test-pickup" not in {item["id"] for item in before["pickup_points"]}
    reviewed = driver_client.post(
        "/api/v1/admin/network/pickup-points/admin-test-pickup/review", headers=admin_headers,
        json={"status": "approved", "note": "Association verified"},
    )
    assert reviewed.status_code == 200
    after = driver_client.get("/api/v1/network", headers=passenger_headers).json()
    assert "admin-test-pickup" in {item["id"] for item in after["pickup_points"]}
    published = driver_client.post(
        "/api/v1/admin/network/versions/publish", headers=admin_headers,
        json={"version": "test-2026.08.1", "notes": "Association review"},
    )
    assert published.status_code == 200
    assert driver_client.get("/api/v1/admin/network/versions", headers=admin_headers).json()["versions"][0]["version"] == "test-2026.08.1"


def test_driver_route_request_issue_and_admin_review(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    reverse_route = "provisional-philipsburg-maho-outbound"
    requested = driver_client.post(
        "/api/v1/driver/route-change-requests", headers=driver_headers,
        json={"requested_route_id": reverse_route, "reason": "road_closure", "driver_note": "Outbound road is blocked"},
    )
    assert requested.status_code == 200
    request_id = requested.json()["id"]
    approved = driver_client.patch(
        f"/api/v1/admin/route-change-requests/{request_id}", headers=admin_headers,
        json={"status": "approved", "admin_note": "Use inbound route", "vehicle_id": "bus-204"},
    )
    assert approved.status_code == 200
    assert approved.json()["resulting_assignment_id"]
    issue = driver_client.post(
        "/api/v1/driver/route-issues", headers=driver_headers,
        json={"route_id": reverse_route, "category": "road_closure", "description": "Tree blocking the lane"},
    )
    assert issue.status_code == 200
    issue_id = issue.json()["id"]
    resolved = driver_client.patch(
        f"/api/v1/admin/route-issues/{issue_id}", headers=admin_headers,
        json={"status": "resolved", "admin_note": "Road authority notified"},
    )
    assert resolved.status_code == 200
    assert resolved.json()["status"] == "resolved"


def test_admin_driver_detail_contact_and_roster(driver_client: TestClient, db_session: Session) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    driver = db_session.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    updated = driver_client.patch(
        f"/api/v1/admin/drivers/{driver.id}/contact", headers=admin_headers,
        json={"phone_number": "+1 721 555 0101", "preferred_contact_method": "whatsapp"},
    )
    assert updated.status_code == 200
    assert updated.json()["preferred_contact_method"] == "whatsapp"
    detail = driver_client.get(f"/api/v1/admin/drivers/{driver.id}/detail", headers=admin_headers)
    assert detail.status_code == 200
    assert detail.json()["driver"]["phone_number"] == "+1 721 555 0101"
    roster = driver_client.get("/api/v1/admin/route-roster", headers=admin_headers)
    assert roster.status_code == 200
    assert roster.json()["routes"]
    assert isinstance(roster.json()["warnings"], list)


def login_header(client: TestClient, email: str) -> dict[str, str]:
    return auth_header(login(client, email).json()["access_token"])


def configure_walking_settings(settings: Settings, api_key: str = "test-openrouteservice-key") -> None:
    settings.walking_directions_provider = "openrouteservice"
    settings.walking_directions_base_url = "https://provider.example"
    settings.walking_directions_api_key = api_key
    settings.walking_directions_timeout_seconds = 10
    settings.walking_directions_cache_seconds = 300
    settings.walking_directions_max_distance_metres = 10_000


def walking_request(client: TestClient, **overrides):
    params = {
        "origin_latitude": 18.02985,
        "origin_longitude": -63.06673,
        "destination_latitude": 18.03150,
        "destination_longitude": -63.07000,
    }
    params.update(overrides)
    return client.get(
        "/api/v1/walking-directions",
        params=params,
        headers=login_header(client, "passenger.dev@sxmlivebus.local"),
    )


def walking_provider_payload() -> dict:
    return {
        "type": "FeatureCollection",
        "features": [
            {
                "type": "Feature",
                "geometry": {
                    "type": "LineString",
                    "coordinates": [
                        [-63.06673, 18.02985],
                        [-63.06800, 18.03020],
                        [-63.07000, 18.03150],
                    ],
                },
                "properties": {
                    "summary": {"distance": 421.6, "duration": 360.0},
                    "segments": [
                        {
                            "steps": [
                                {"instruction": "Head northeast", "distance": 30.0, "name": "Start", "type": 11},
                                {"instruction": "Turn left", "distance": 120.0, "name": "Airport Road", "type": 0},
                                {"instruction": "Turn right", "distance": 90.0, "name": "Union Road", "type": 1},
                                {"instruction": "Continue straight", "distance": 160.0, "name": "Union Road", "type": 6},
                                {"instruction": "Arrive", "distance": 21.6, "name": "Pickup area", "type": 10},
                            ]
                        }
                    ],
                },
            }
        ],
    }


class FakeProviderResponse:
    def __init__(self, status_code: int, payload: dict | None = None) -> None:
        self.status_code = status_code
        self._payload = payload if payload is not None else walking_provider_payload()

    def json(self) -> dict:
        return self._payload


class FakeAsyncClient:
    calls: list[dict] = []
    status_code = 200
    payload: dict | None = None
    timeout = False

    def __init__(self, timeout: float) -> None:
        self.timeout_value = timeout

    async def __aenter__(self) -> "FakeAsyncClient":
        return self

    async def __aexit__(self, exc_type, exc, tb) -> None:
        return None

    async def post(self, url: str, json: dict, headers: dict) -> FakeProviderResponse:
        import httpx

        if self.timeout:
            raise httpx.TimeoutException("timeout")
        self.calls.append({"url": url, "json": json, "headers": headers, "timeout": self.timeout_value})
        return FakeProviderResponse(self.status_code, self.payload)


def install_fake_walking_provider(
    monkeypatch: pytest.MonkeyPatch,
    status_code: int = 200,
    payload: dict | None = None,
    timeout: bool = False,
) -> type[FakeAsyncClient]:
    FakeAsyncClient.calls = []
    FakeAsyncClient.status_code = status_code
    FakeAsyncClient.payload = payload
    FakeAsyncClient.timeout = timeout
    monkeypatch.setattr("app.services.walking_directions_service.httpx.AsyncClient", FakeAsyncClient)
    return FakeAsyncClient


def seed_test_vehicles(db: Session) -> None:
    driver = db.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    admin = db.scalar(select(User).where(User.email == "admin.dev@sxmlivebus.local"))
    assert driver is not None
    assert admin is not None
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
    assignment = db.scalar(select(DriverRouteAssignment).where(
        DriverRouteAssignment.driver_user_id == driver.id,
        DriverRouteAssignment.vehicle_id == "bus-204",
        DriverRouteAssignment.route_id == "provisional-philipsburg-maho-outbound",
        DriverRouteAssignment.status.in_([DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active]),
    ))
    if assignment is None:
        now = datetime.now(timezone.utc)
        db.add(DriverRouteAssignment(
            driver_user_id=driver.id,
            vehicle_id="bus-204",
            route_id="provisional-philipsburg-maho-outbound",
            status=DriverRouteAssignmentStatus.scheduled,
            effective_from=now - timedelta(hours=1),
            effective_until=now + timedelta(days=1),
            assigned_by_admin_user_id=admin.id,
            driver_acknowledged_at=now,
            admin_notes="Test shift assignment",
        ))
        db.commit()


def start_trip(
    client: TestClient,
    headers: dict[str, str],
    vehicle_id: str = "bus-204",
    route_id: str = "provisional-philipsburg-maho-outbound",
):
    assignment_response = client.get("/api/v1/driver/assignments/current", headers=headers)
    if assignment_response.status_code != 200:
        return client.post("/api/v1/driver/trips/start", headers=headers, json={"assignment_id": "unauthorized"})
    assignments = assignment_response.json()
    assignment = next(
        (
            item for item in assignments
            if item["vehicle"]["id"] == vehicle_id and item["route"]["id"] == route_id
        ),
        None,
    )
    assignment_id = assignment["id"] if assignment else f"missing-{vehicle_id}-{route_id}"
    return client.post("/api/v1/driver/trips/start", headers=headers, json={"assignment_id": assignment_id})


def test_admin_assignment_requires_driver_acknowledgement_before_shift(driver_client: TestClient, db_session: Session) -> None:
    admin_headers = login_header(driver_client, "admin.dev@sxmlivebus.local")
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    driver = db_session.scalar(select(User).where(User.email == "driver.dev@sxmlivebus.local"))
    assert driver is not None
    response = driver_client.post(
        "/api/v1/admin/driver-route-assignments",
        headers=admin_headers,
        json={
            "driver_user_id": driver.id,
            "vehicle_id": "bus-204",
            "route_id": "provisional-philipsburg-maho-outbound",
            "assignment_type": "regular",
            "effective_from": (datetime.now(timezone.utc) - timedelta(minutes=1)).isoformat(),
            "replace_current": True,
            "admin_notes": "Morning association shift",
        },
    )
    assert response.status_code == 200
    assignment = response.json()
    assert assignment["route_direction"] == "outbound"
    assert assignment["assigned_by_admin_user_id"]
    assert assignment["assigned_by_admin_display_name"] == "Development Admin"
    assert assignment["driver_acknowledged_at"] is None
    assert start_trip(driver_client, driver_headers).status_code == 409
    acknowledged = driver_client.post(
        f"/api/v1/driver/assignments/{assignment['id']}/acknowledge",
        headers=driver_headers,
        json={
            "correct_vehicle": True,
            "correct_route": True,
            "correct_direction": True,
            "destination_sign": True,
            "starting_point": True,
            "notes_reviewed": True,
        },
    )
    assert acknowledged.status_code == 200
    checked = driver_client.post(
        f"/api/v1/driver/assignments/{assignment['id']}/pre-trip-check",
        headers=driver_headers,
        json={
            "correct_assigned_vehicle": True,
            "gps_permission_available": True,
            "mobile_data_connected": True,
            "phone_charging": True,
            "vehicle_operational": True,
            "destination_sign_displayed": True,
            "emergency_contact_available": True,
        },
    )
    assert checked.status_code == 200
    detail = driver_client.get(f"/api/v1/admin/drivers/{driver.id}/detail", headers=admin_headers)
    assert detail.status_code == 200
    assert detail.json()["latest_pre_trip_check"]["passed"] is True
    assert start_trip(driver_client, driver_headers).status_code == 200


def test_lunch_pause_stops_uploads_and_passenger_visibility(driver_client: TestClient) -> None:
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    passenger_headers = login_header(driver_client, "passenger.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("before-lunch")]).status_code == 200
    assert len(driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"]) == 1
    paused = driver_client.post(
        f"/api/v1/driver/trips/{trip_id}/pause", headers=driver_headers, json={"reason": "lunch"}
    )
    assert paused.status_code == 200
    assert paused.json()["location_sharing_status"] == "paused"
    assert upload_locations(driver_client, driver_headers, trip_id, [location_event("during-lunch")]).status_code == 409
    assert driver_client.get("/api/v1/live-vehicles", headers=passenger_headers).json()["vehicles"] == []
    resumed = driver_client.post(f"/api/v1/driver/trips/{trip_id}/resume", headers=driver_headers)
    assert resumed.status_code == 200
    assert resumed.json()["location_sharing_status"] == "sharing"


def test_paused_shift_is_not_stale_and_can_end_without_resuming(driver_client: TestClient, db_session: Session, settings: Settings) -> None:
    settings.trip_auto_expire_seconds = 1
    driver_headers = login_header(driver_client, "driver.dev@sxmlivebus.local")
    trip_id = start_trip(driver_client, driver_headers).json()["id"]
    assert driver_client.post(f"/api/v1/driver/trips/{trip_id}/pause", headers=driver_headers, json={"reason": "lunch"}).status_code == 200
    trip = db_session.get(DriverTrip, trip_id)
    trip.started_at = datetime.now(timezone.utc) - timedelta(hours=2)
    db_session.commit()
    assert StaleTripService(db_session, settings).expire_eligible_trips() == 0
    ended = driver_client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=driver_headers, json={})
    assert ended.status_code == 200
    assert ended.json()["location_sharing_status"] == "stopped"


def create_test_assignment(
    db: Session,
    driver: User,
    vehicle_id: str,
    route_id: str = "provisional-philipsburg-maho-outbound",
) -> DriverRouteAssignment:
    admin = db.scalar(select(User).where(User.email == "admin.dev@sxmlivebus.local"))
    assert admin is not None
    now = datetime.now(timezone.utc)
    assignment = DriverRouteAssignment(
        driver_user_id=driver.id,
        vehicle_id=vehicle_id,
        route_id=route_id,
        status=DriverRouteAssignmentStatus.scheduled,
        effective_from=now - timedelta(hours=1),
        effective_until=now + timedelta(days=1),
        assigned_by_admin_user_id=admin.id,
        driver_acknowledged_at=now,
        admin_notes="Test shift assignment",
    )
    db.add(assignment)
    db.commit()
    return assignment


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


def service_alert(
    alert_id: str = "alert-1",
    title: str = "Route delay",
    message: str = "Expect short delays.",
    severity: ServiceAlertSeverity = ServiceAlertSeverity.warning,
    route_ids: list[str] | None = None,
    route_group_ids: list[str] | None = None,
    starts_at: datetime | None = None,
    ends_at: datetime | None = None,
    is_active: bool = True,
) -> ServiceAlert:
    now = datetime.now(timezone.utc)
    return ServiceAlert(
        id=alert_id,
        title=title,
        message=message,
        severity=severity,
        affected_route_ids=route_ids or [],
        affected_route_group_ids=route_group_ids or [],
        starts_at=starts_at or now - timedelta(minutes=5),
        ends_at=ends_at,
        is_active=is_active,
    )


def seed_test_network(db: Session) -> None:
    data_root = Path(
        os.getenv(
            "DEMO_DATA_ROOT",
            str(
                Path(__file__).resolve().parents[3]
                / "SXM Bus Tracker"
                / "Resources"
            ),
        )
    )
    routes_data = json.loads((data_root / "sxm_bus_routes.geojson").read_text())
    pickups_data = json.loads((data_root / "sxm_pickup_points.geojson").read_text())
    transfers_data = json.loads((data_root / "sxm_route_transfers.json").read_text())
    destination_values = [
        ("philipsburg", "Philipsburg", 18.0262, -63.0458), ("maho", "Maho", 18.0391, -63.1267),
        ("simpson-bay", "Simpson Bay", 18.0360, -63.0784), ("cole-bay", "Cole Bay", 18.0319, -63.0661),
        ("dutch-quarter", "Dutch Quarter", 18.0442, -63.0485),
        ("mullet-bay-provisional", "Maho / Mullet Bay route endpoint — Provisional", 18.048757, -63.12888),
    ]
    for identifier, name, latitude, longitude in destination_values:
        if db.get(Destination, identifier) is None:
            db.add(Destination(id=identifier, name=name, aliases=[], latitude=latitude, longitude=longitude, is_active=True, demo_note="test demo"))
    if db.get(RouteGroup, "provisional-philipsburg-maho") is None:
        db.add(RouteGroup(id="provisional-philipsburg-maho", display_name="Philipsburg–Maho", origin_destination_id="philipsburg", destination_destination_id="mullet-bay-provisional", is_active=True, demo_note="provisional test fixture"))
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
            db.add(PickupPoint(
                id=p["pickup_point_id"], name=p["name"], landmark=p["landmark"],
                side_of_road=p.get("side_of_road", "unknown"),
                boarding_landmark=p.get("boarding_landmark"),
                boarding_instructions=p.get("boarding_instructions"),
                safety_note=p.get("safety_note"),
                latitude=latitude, longitude=longitude, direction=p["direction"],
                route_ids=p["route_ids"], route_group_ids=p["route_group_ids"],
                destination_id=None, sequence=sequence, is_official_stop=p["is_official_stop"],
                is_accessible=p["is_accessible"], is_active=p["active"], demo_note="test demo",
            ))
    db.flush()
    for item in transfers_data:
        if db.get(RouteTransfer, item["id"]) is None:
            db.add(RouteTransfer(id=item["id"], from_route_id=item["fromRouteID"], to_route_id=item["toRouteID"], arrival_pickup_point_id=item["arrivalPickupPointID"], departure_pickup_point_id=item["departurePickupPointID"], transfer_destination_id=item["transferLocationDestinationID"], transfer_location_name=item["transferLocationName"], walking_distance_meters=item["minimumTransferWalkingDistanceMetres"], minimum_transfer_minutes=item["minimumTransferMinutes"], instructions=item["instructions"], is_active=item["isActive"], demo_note=item["demoNote"]))
    db.commit()
