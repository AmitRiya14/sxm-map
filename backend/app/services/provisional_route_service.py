import json
import math
from dataclasses import dataclass
from pathlib import Path


SINT_MAARTEN_BOUNDS = (-63.2, 17.9, -62.9, 18.2)
EARTH_RADIUS_METRES = 6_371_008.8


@dataclass(frozen=True)
class RouteValidation:
    coordinates: list[list[float]]
    length_metres: float
    bounding_box: tuple[float, float, float, float]
    longest_segment_metres: float
    duplicate_consecutive_coordinates: int
    suspicious_segment_indices: list[int]


@dataclass(frozen=True)
class RouteProjection:
    longitude: float
    latitude: float
    distance_to_route_metres: float
    distance_along_route_metres: float


def _distance(first: list[float] | tuple[float, float], second: list[float] | tuple[float, float]) -> float:
    first_longitude, first_latitude = map(math.radians, first)
    second_longitude, second_latitude = map(math.radians, second)
    value = (
        math.sin((second_latitude - first_latitude) / 2) ** 2
        + math.cos(first_latitude)
        * math.cos(second_latitude)
        * math.sin((second_longitude - first_longitude) / 2) ** 2
    )
    return 2 * EARTH_RADIUS_METRES * math.asin(math.sqrt(value))


def load_and_validate_route(path: Path, suspicious_segment_threshold_metres: float = 200) -> RouteValidation:
    with path.open(encoding="utf-8") as handle:
        collection = json.load(handle)

    if collection.get("type") != "FeatureCollection":
        raise ValueError("Provisional route must be a FeatureCollection.")
    features = collection.get("features")
    if not isinstance(features, list) or len(features) != 1:
        raise ValueError("Provisional route must contain exactly one feature.")
    geometry = features[0].get("geometry", {})
    if geometry.get("type") != "LineString":
        raise ValueError("Provisional route feature must be a LineString.")
    coordinates = geometry.get("coordinates")
    if not isinstance(coordinates, list) or len(coordinates) < 2:
        raise ValueError("Provisional route must contain at least two coordinates.")

    minimum_longitude, minimum_latitude, maximum_longitude, maximum_latitude = SINT_MAARTEN_BOUNDS
    for index, coordinate in enumerate(coordinates):
        if (
            not isinstance(coordinate, list)
            or len(coordinate) != 2
            or not all(isinstance(value, (int, float)) and math.isfinite(value) for value in coordinate)
        ):
            raise ValueError(f"Coordinate {index} must be a finite [longitude, latitude] pair.")
        longitude, latitude = coordinate
        if not (minimum_longitude <= longitude <= maximum_longitude and minimum_latitude <= latitude <= maximum_latitude):
            raise ValueError(f"Coordinate {index} is outside Sint Maarten bounds.")

    segments = [_distance(first, second) for first, second in zip(coordinates, coordinates[1:])]
    return RouteValidation(
        coordinates=coordinates,
        length_metres=sum(segments),
        bounding_box=(
            min(item[0] for item in coordinates),
            min(item[1] for item in coordinates),
            max(item[0] for item in coordinates),
            max(item[1] for item in coordinates),
        ),
        longest_segment_metres=max(segments),
        duplicate_consecutive_coordinates=sum(
            first == second for first, second in zip(coordinates, coordinates[1:])
        ),
        suspicious_segment_indices=[
            index for index, distance in enumerate(segments) if distance > suspicious_segment_threshold_metres
        ],
    )


def nearest_point_on_route(
    longitude: float,
    latitude: float,
    coordinates: list[list[float]],
) -> RouteProjection:
    reference_latitude = math.radians(latitude)

    def local_xy(coordinate: list[float] | tuple[float, float]) -> tuple[float, float]:
        return (
            math.radians(coordinate[0]) * EARTH_RADIUS_METRES * math.cos(reference_latitude),
            math.radians(coordinate[1]) * EARTH_RADIUS_METRES,
        )

    target_x, target_y = local_xy((longitude, latitude))
    accumulated_distance = 0.0
    best: RouteProjection | None = None
    for first, second in zip(coordinates, coordinates[1:]):
        first_x, first_y = local_xy(first)
        second_x, second_y = local_xy(second)
        delta_x = second_x - first_x
        delta_y = second_y - first_y
        denominator = delta_x * delta_x + delta_y * delta_y
        fraction = 0.0 if denominator == 0 else max(
            0.0,
            min(1.0, ((target_x - first_x) * delta_x + (target_y - first_y) * delta_y) / denominator),
        )
        projected_longitude = first[0] + fraction * (second[0] - first[0])
        projected_latitude = first[1] + fraction * (second[1] - first[1])
        distance_to_route = math.hypot(
            target_x - (first_x + fraction * delta_x),
            target_y - (first_y + fraction * delta_y),
        )
        segment_distance = _distance(first, second)
        candidate = RouteProjection(
            longitude=projected_longitude,
            latitude=projected_latitude,
            distance_to_route_metres=distance_to_route,
            distance_along_route_metres=accumulated_distance + fraction * segment_distance,
        )
        if best is None or candidate.distance_to_route_metres < best.distance_to_route_metres:
            best = candidate
        accumulated_distance += segment_distance

    if best is None:
        raise ValueError("At least two route coordinates are required.")
    return best
