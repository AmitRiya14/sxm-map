import json
from pathlib import Path

import pytest

from app.scripts.seed_transit_network import DESTINATION_ID, ROUTE_GROUP_ID, ROUTE_ID
from app.services.provisional_route_service import load_and_validate_route, nearest_point_on_route


REPOSITORY_ROOT = Path(__file__).resolve().parents[3]
ROUTE_PATH = REPOSITORY_ROOT / "backend/data/provisional_routes/philipsburg_to_maho_provisional.geojson"
CANDIDATE_PATH = REPOSITORY_ROOT / "backend/data/provisional_routes/philipsburg_to_maho_landmark_candidates.geojson"
BUNDLED_ROUTE_PATH = REPOSITORY_ROOT / "SXM Bus Tracker/Resources/sxm_bus_routes.geojson"
BUNDLED_PICKUP_PATH = REPOSITORY_ROOT / "SXM Bus Tracker/Resources/sxm_pickup_points.geojson"


def test_provisional_geojson_loads_without_modifying_geometry() -> None:
    result = load_and_validate_route(ROUTE_PATH)
    assert len(result.coordinates) == 318
    assert result.coordinates[0] == [-63.045215, 18.024808]
    assert result.coordinates[-1] == [-63.12888, 18.048757]
    assert 14_000 < result.length_metres < 14_200
    assert result.bounding_box == (-63.12888, 18.022466, -63.04185, 18.048757)
    assert 410 < result.longest_segment_metres < 420
    assert result.duplicate_consecutive_coordinates == 0
    assert result.suspicious_segment_indices == [74, 161, 216, 234, 235, 237, 238]


def test_invalid_coordinate_order_or_location_is_rejected(tmp_path: Path) -> None:
    invalid = {
        "type": "FeatureCollection",
        "features": [{"type": "Feature", "properties": {}, "geometry": {
            "type": "LineString", "coordinates": [[18.02, -63.04], [18.03, -63.05]],
        }}],
    }
    path = tmp_path / "invalid.geojson"
    path.write_text(json.dumps(invalid))
    with pytest.raises(ValueError, match="outside Sint Maarten"):
        load_and_validate_route(path)


def test_nearest_point_calculation_returns_route_progress() -> None:
    route = load_and_validate_route(ROUTE_PATH)
    projection = nearest_point_on_route(-63.0791, 18.0319, route.coordinates)
    assert projection.distance_to_route_metres == pytest.approx(11.6, abs=0.2)
    assert projection.distance_along_route_metres == pytest.approx(6_301.3, abs=0.5)


def test_bundled_network_contains_only_the_single_outbound_route() -> None:
    collection = json.loads(BUNDLED_ROUTE_PATH.read_text())
    assert len(collection["features"]) == 1
    properties = collection["features"][0]["properties"]
    assert properties["route_id"] == ROUTE_ID
    assert properties["route_group_id"] == ROUTE_GROUP_ID
    assert properties["destination_id"] == DESTINATION_ID
    assert properties["direction"] == "outbound"
    assert properties["reverse_route_id"] is None
    assert len(collection["features"][0]["geometry"]["coordinates"]) == 318


def test_only_approved_candidates_become_non_official_boarding_areas() -> None:
    candidates = json.loads(CANDIDATE_PATH.read_text())
    pickups = json.loads(BUNDLED_PICKUP_PATH.read_text())
    assert len(candidates["features"]) == 8
    assert len(pickups["features"]) == 8
    assert all(feature["properties"]["is_official_stop"] is False for feature in candidates["features"])
    assert all(feature["properties"]["requires_manual_approval"] is True for feature in candidates["features"])
    assert all(feature["properties"]["route_ids"] == [ROUTE_ID] for feature in pickups["features"])
    assert all(feature["properties"]["route_group_ids"] == [ROUTE_GROUP_ID] for feature in pickups["features"])
    assert all(feature["properties"]["is_official_stop"] is False for feature in pickups["features"])


def test_candidate_coordinates_are_ordered_and_close_to_the_route() -> None:
    route = load_and_validate_route(ROUTE_PATH)
    candidates = json.loads(CANDIDATE_PATH.read_text())["features"]
    assert [feature["properties"]["sequence"] for feature in candidates] == list(range(1, 9))
    progress = []
    for feature in candidates:
        longitude, latitude = feature["geometry"]["coordinates"]
        properties = feature["properties"]
        assert properties["longitude"] == longitude
        assert properties["latitude"] == latitude
        projection = nearest_point_on_route(longitude, latitude, route.coordinates)
        assert projection.distance_to_route_metres <= 30
        progress.append(projection.distance_along_route_metres)
    assert progress == sorted(progress)
