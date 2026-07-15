import os
from datetime import datetime, timezone
from uuid import uuid4

import httpx


REQUIRED = [
    "STAGING_BASE_URL",
    "STAGING_DRIVER_EMAIL",
    "STAGING_DRIVER_PASSWORD",
    "STAGING_ADMIN_EMAIL",
    "STAGING_ADMIN_PASSWORD",
    "STAGING_TEST_VEHICLE_ID",
    "STAGING_TEST_ROUTE_ID",
]


def main() -> None:
    missing = [name for name in REQUIRED if not os.environ.get(name)]
    if missing:
        raise RuntimeError(f"Missing required staging smoke-test variables: {', '.join(missing)}")

    base_url = os.environ["STAGING_BASE_URL"].rstrip("/")
    with httpx.Client(base_url=base_url, timeout=15) as client:
        assert client.get("/health").json() == {"status": "ok"}
        driver = login(client, os.environ["STAGING_DRIVER_EMAIL"], os.environ["STAGING_DRIVER_PASSWORD"])
        admin = login(client, os.environ["STAGING_ADMIN_EMAIL"], os.environ["STAGING_ADMIN_PASSWORD"])

        trip = client.post(
            "/api/v1/driver/trips/start",
            headers=auth(driver),
            json={"vehicle_id": os.environ["STAGING_TEST_VEHICLE_ID"], "route_id": os.environ["STAGING_TEST_ROUTE_ID"]},
        ).raise_for_status().json()
        trip_id = trip["id"]
        try:
            client.post(
                f"/api/v1/driver/trips/{trip_id}/locations",
                headers=auth(driver),
                json={"events": [location_event(f"staging-smoke-{uuid4()}")]},
            ).raise_for_status()
            assert client.get("/api/v1/live-vehicles").raise_for_status().json()["vehicles"]
            client.get("/api/v1/admin/operations/summary", headers=auth(admin)).raise_for_status()
        finally:
            client.post(f"/api/v1/driver/trips/{trip_id}/end", headers=auth(driver), json={}).raise_for_status()

    print("Staging smoke test passed.")


def login(client: httpx.Client, email: str, password: str) -> dict:
    return client.post("/api/v1/auth/login", json={"email": email, "password": password}).raise_for_status().json()


def auth(session: dict) -> dict[str, str]:
    return {"Authorization": f"Bearer {session['access_token']}"}


def location_event(event_id: str) -> dict:
    return {
        "client_event_id": event_id,
        "latitude": float(os.environ.get("STAGING_TEST_LATITUDE", "18.039")),
        "longitude": float(os.environ.get("STAGING_TEST_LONGITUDE", "-63.09")),
        "horizontal_accuracy": 8,
        "speed": 8,
        "heading": 90,
        "recorded_at": os.environ.get("STAGING_TEST_RECORDED_AT", datetime.now(timezone.utc).isoformat()),
    }


if __name__ == "__main__":
    main()
