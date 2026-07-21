import os
import time
from datetime import datetime, timezone
from uuid import uuid4

import httpx


BASE_URL = os.environ.get("SMOKE_BASE_URL", "http://127.0.0.1:8000").rstrip("/")
PASSWORD = os.environ.get("DEV_USER_PASSWORD", "ChangeMeLocalOnly!123")
DRIVER_EMAIL = os.environ.get("SMOKE_DRIVER_EMAIL", "driver.dev@sxmlivebus.local")
PASSENGER_EMAIL = os.environ.get("SMOKE_PASSENGER_EMAIL", "passenger.dev@sxmlivebus.local")
ADMIN_EMAIL = os.environ.get("SMOKE_ADMIN_EMAIL", "admin.dev@sxmlivebus.local")
VEHICLE_ID = os.environ.get("SMOKE_VEHICLE_ID", "bus-204")
ROUTE_ID = os.environ.get("SMOKE_ROUTE_ID", "provisional-philipsburg-maho-outbound")


def main() -> None:
    with httpx.Client(base_url=BASE_URL, timeout=10) as client:
        assert client.get("/health").json() == {"status": "ok"}
        driver = login(client, DRIVER_EMAIL)
        passenger = login(client, PASSENGER_EMAIL)
        admin = login(client, ADMIN_EMAIL)

        trip = client.post(
            "/api/v1/driver/trips/start",
            headers=auth(driver),
            json={"vehicle_id": VEHICLE_ID, "route_id": ROUTE_ID},
        ).raise_for_status().json()
        trip_id = trip["id"]

        event_id = f"smoke-{uuid4()}"
        client.post(
            f"/api/v1/driver/trips/{trip_id}/locations",
            headers=auth(driver),
            json={"events": [location_event(event_id)]},
        ).raise_for_status()
        client.patch(
            f"/api/v1/driver/trips/{trip_id}/operational-status",
            headers=auth(driver),
            json={"status": "delayed", "passenger_note": "Smoke test delay note"},
        ).raise_for_status()

        live = client.get("/api/v1/live-vehicles", headers=auth(passenger)).raise_for_status().json()
        assert any(vehicle["trip_id"] == trip_id for vehicle in live["vehicles"])

        report = client.post(
            "/api/v1/passenger-reports",
            json={
                "category": "missing_bus",
                "description": "Automated local smoke test report.",
                "route_id": ROUTE_ID,
                "vehicle_id": VEHICLE_ID,
                "trip_id": trip_id,
                "source": "local_smoke_test",
            },
        ).raise_for_status().json()

        client.get("/api/v1/admin/operations/summary", headers=auth(admin)).raise_for_status()
        trips = client.get("/api/v1/admin/operations/trips?status=active", headers=auth(admin)).raise_for_status().json()
        assert any(item["trip_id"] == trip_id for item in trips["trips"])
        reports = client.get("/api/v1/admin/passenger-reports?status=new", headers=auth(admin)).raise_for_status().json()
        assert any(item["id"] == report["id"] for item in reports["reports"])

        client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=auth(driver), json={}).raise_for_status()
        time.sleep(0.1)
        live_after_end = client.get("/api/v1/live-vehicles", headers=auth(passenger)).raise_for_status().json()
        assert all(vehicle["trip_id"] != trip_id for vehicle in live_after_end["vehicles"])

    print("Local smoke test passed.")


def login(client: httpx.Client, email: str) -> dict:
    return client.post("/api/v1/auth/login", json={"email": email, "password": PASSWORD}).raise_for_status().json()


def auth(session: dict) -> dict[str, str]:
    return {"Authorization": f"Bearer {session['access_token']}"}


def location_event(event_id: str) -> dict:
    return {
        "client_event_id": event_id,
        "latitude": 18.039,
        "longitude": -63.09,
        "horizontal_accuracy": 8,
        "speed": 8,
        "heading": 90,
        "recorded_at": datetime.now(timezone.utc).isoformat(),
    }


if __name__ == "__main__":
    main()
