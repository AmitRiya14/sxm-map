from __future__ import annotations

import math
import time
from dataclasses import dataclass
from typing import Any

import httpx
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models.transit_network import PickupPoint
from app.schemas.walking_directions import (
    WalkingCoordinate,
    WalkingDirectionsAvailability,
    WalkingDirectionsResponse,
    WalkingManeuver,
    WalkingStep,
)
from app.services.auth_service import AuthService

EARTH_RADIUS_METRES = 6_371_000
PICKUP_MATCH_TOLERANCE_METRES = 100
OPENROUTESERVICE_PROFILE = "foot-walking"


@dataclass
class CacheEntry:
    expires_at: float
    response: WalkingDirectionsResponse


class WalkingDirectionsService:
    _cache: dict[tuple[float, float, float, float, str, str], CacheEntry] = {}

    def __init__(self, db: Session, settings: Settings, access_token: str) -> None:
        self.db = db
        self.settings = settings
        AuthService(db, settings).current_user(access_token)

    async def walking_directions(
        self,
        origin_latitude: float,
        origin_longitude: float,
        destination_latitude: float,
        destination_longitude: float,
        pickup_point_id: str | None = None,
    ) -> WalkingDirectionsResponse:
        self._validate_coordinate("origin_latitude", origin_latitude, -90, 90)
        self._validate_coordinate("origin_longitude", origin_longitude, -180, 180)
        self._validate_coordinate("destination_latitude", destination_latitude, -90, 90)
        self._validate_coordinate("destination_longitude", destination_longitude, -180, 180)

        direct_distance = self._haversine_metres(
            origin_latitude, origin_longitude, destination_latitude, destination_longitude,
        )
        if direct_distance <= 0:
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Origin and destination must be different.")
        if direct_distance > self.settings.walking_directions_max_distance_metres:
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Requested walking route is too long.")

        if pickup_point_id is not None:
            self._validate_pickup_point(pickup_point_id, destination_latitude, destination_longitude)

        provider = self.settings.walking_directions_provider.strip().lower()
        if provider != "openrouteservice" or not self.settings.walking_directions_base_url.strip():
            raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Walking directions are not configured.")
        if not self.settings.walking_directions_api_key.strip() or self.settings.walking_directions_api_key == "PASTE_KEY_HERE":
            raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Walking directions are temporarily unavailable.")

        cache_key = self._cache_key(origin_latitude, origin_longitude, destination_latitude, destination_longitude)
        cached = self._cache.get(cache_key)
        now = time.monotonic()
        if cached and cached.expires_at > now:
            return cached.response

        response = await self._fetch_openrouteservice_route(
            origin_latitude, origin_longitude, destination_latitude, destination_longitude,
        )
        if self.settings.walking_directions_cache_seconds > 0:
            self._cache[cache_key] = CacheEntry(
                expires_at=now + self.settings.walking_directions_cache_seconds,
                response=response,
            )
        return response

    def _validate_coordinate(self, name: str, value: float, minimum: float, maximum: float) -> None:
        if not math.isfinite(value):
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=f"{name} must be finite.")
        if value < minimum or value > maximum:
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=f"{name} is out of range.")

    def _validate_pickup_point(self, pickup_point_id: str, latitude: float, longitude: float) -> None:
        pickup = self.db.scalar(select(PickupPoint).where(PickupPoint.id == pickup_point_id, PickupPoint.is_active.is_(True)))
        if pickup is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Pickup point not found.")
        distance = self._haversine_metres(latitude, longitude, pickup.latitude, pickup.longitude)
        if distance > PICKUP_MATCH_TOLERANCE_METRES:
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Destination does not match pickup point coordinates.")

    def _cache_key(self, origin_latitude: float, origin_longitude: float, destination_latitude: float, destination_longitude: float) -> tuple[float, float, float, float, str, str]:
        return (
            round(origin_latitude, 5),
            round(origin_longitude, 5),
            round(destination_latitude, 5),
            round(destination_longitude, 5),
            "openrouteservice",
            OPENROUTESERVICE_PROFILE,
        )

    async def _fetch_openrouteservice_route(
        self,
        origin_latitude: float,
        origin_longitude: float,
        destination_latitude: float,
        destination_longitude: float,
    ) -> WalkingDirectionsResponse:
        url = f"{self.settings.walking_directions_base_url.rstrip('/')}/v2/directions/{OPENROUTESERVICE_PROFILE}/geojson"
        body = {
            "coordinates": [
                [origin_longitude, origin_latitude],
                [destination_longitude, destination_latitude],
            ],
            "instructions": True,
        }
        headers = {"Authorization": self.settings.walking_directions_api_key}

        try:
            async with httpx.AsyncClient(timeout=self.settings.walking_directions_timeout_seconds) as client:
                provider_response = await client.post(url, json=body, headers=headers)
        except httpx.TimeoutException as exc:
            raise HTTPException(status_code=status.HTTP_504_GATEWAY_TIMEOUT, detail="Walking directions provider timed out.") from exc
        except httpx.HTTPError as exc:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider request failed.") from exc

        if provider_response.status_code in {401, 403}:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider authentication failed.")
        if provider_response.status_code == 429:
            raise HTTPException(status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail="Walking directions provider rate limit reached.")
        if provider_response.status_code == 404:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Walking route not found.")
        if provider_response.status_code == 422:
            raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Walking route could not be calculated.")
        if provider_response.status_code >= 500:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider server error.")
        if provider_response.status_code >= 400:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider rejected the request.")

        try:
            payload = provider_response.json()
        except ValueError as exc:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider returned malformed JSON.") from exc
        return self._parse_openrouteservice_response(payload)

    def _parse_openrouteservice_response(self, payload: dict[str, Any]) -> WalkingDirectionsResponse:
        try:
            feature = payload["features"][0]
            geometry_coordinates = feature["geometry"]["coordinates"]
            properties = feature["properties"]
            summary = properties["summary"]
        except (KeyError, IndexError, TypeError) as exc:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider returned an incomplete response.") from exc

        coordinates = [self._parse_provider_coordinate(item) for item in geometry_coordinates]
        if len(coordinates) < 2:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider returned empty geometry.")

        distance = self._positive_finite(summary.get("distance"), "distance")
        duration = self._positive_finite(summary.get("duration"), "duration")

        steps: list[WalkingStep] = []
        order = 1
        for segment in properties.get("segments", []):
            for step in segment.get("steps", []):
                steps.append(self._parse_step(order, step))
                order += 1
        if not steps:
            steps = [
                WalkingStep(order=1, maneuver=WalkingManeuver.start, instruction="Start walking."),
                WalkingStep(order=2, maneuver=WalkingManeuver.arrive, instruction="Arrive at the pickup area."),
            ]

        return WalkingDirectionsResponse(
            distance_metres=distance,
            duration_seconds=duration,
            coordinates=coordinates,
            steps=steps,
            source="openrouteservice",
            availability=WalkingDirectionsAvailability.available,
        )

    def _parse_provider_coordinate(self, item: Any) -> WalkingCoordinate:
        if not isinstance(item, list | tuple) or len(item) < 2:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider returned invalid geometry.")
        longitude = self._coordinate_value(item[0], -180, 180)
        latitude = self._coordinate_value(item[1], -90, 90)
        return WalkingCoordinate(latitude=latitude, longitude=longitude)

    def _coordinate_value(self, value: Any, minimum: float, maximum: float) -> float:
        if not isinstance(value, int | float) or not math.isfinite(value) or value < minimum or value > maximum:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="Walking directions provider returned invalid coordinates.")
        return float(value)

    def _positive_finite(self, value: Any, label: str) -> float:
        if not isinstance(value, int | float) or not math.isfinite(value) or value <= 0:
            raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=f"Walking directions provider returned invalid {label}.")
        return float(value)

    def _parse_step(self, order: int, step: dict[str, Any]) -> WalkingStep:
        instruction = step.get("instruction")
        if not isinstance(instruction, str) or not instruction.strip():
            instruction = "Continue toward the pickup area."
        distance = step.get("distance")
        step_distance = float(distance) if isinstance(distance, int | float) and math.isfinite(distance) and distance >= 0 else None
        name = step.get("name")
        return WalkingStep(
            order=order,
            maneuver=self._maneuver_from_type(step.get("type")),
            instruction=instruction.strip(),
            distance_metres=step_distance,
            street_or_landmark_name=name.strip() if isinstance(name, str) and name.strip() else None,
        )

    def _maneuver_from_type(self, provider_type: Any) -> WalkingManeuver:
        if provider_type == 11:
            return WalkingManeuver.start
        if provider_type == 10:
            return WalkingManeuver.arrive
        if provider_type in {0, 2, 4, 12}:
            return WalkingManeuver.turn_left
        if provider_type in {1, 3, 5, 13}:
            return WalkingManeuver.turn_right
        if provider_type in {6, 7, 8}:
            return WalkingManeuver.continue_straight
        return WalkingManeuver.fallback

    def _haversine_metres(self, lat1: float, lon1: float, lat2: float, lon2: float) -> float:
        phi1 = math.radians(lat1)
        phi2 = math.radians(lat2)
        delta_phi = math.radians(lat2 - lat1)
        delta_lambda = math.radians(lon2 - lon1)
        a = math.sin(delta_phi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(delta_lambda / 2) ** 2
        return 2 * EARTH_RADIUS_METRES * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def clear_walking_directions_cache() -> None:
    WalkingDirectionsService._cache.clear()
