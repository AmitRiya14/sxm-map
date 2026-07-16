from enum import StrEnum

from pydantic import BaseModel, ConfigDict


class WalkingManeuver(StrEnum):
    start = "start"
    continue_straight = "continueStraight"
    turn_left = "turnLeft"
    turn_right = "turnRight"
    arrive = "arrive"
    fallback = "fallback"


class WalkingDirectionsAvailability(StrEnum):
    available = "available"
    approximate_only = "approximateOnly"
    unavailable = "unavailable"


class WalkingCoordinate(BaseModel):
    latitude: float
    longitude: float


class WalkingStep(BaseModel):
    order: int
    maneuver: WalkingManeuver
    instruction: str
    distance_metres: float | None = None
    street_or_landmark_name: str | None = None


class WalkingDirectionsResponse(BaseModel):
    model_config = ConfigDict(use_enum_values=True)

    distance_metres: float
    duration_seconds: float
    coordinates: list[WalkingCoordinate]
    steps: list[WalkingStep]
    source: str
    availability: WalkingDirectionsAvailability
    message: str | None = None
