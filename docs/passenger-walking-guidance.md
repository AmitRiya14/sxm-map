# Passenger Walking Guidance

The app has a walking-directions abstraction (`WalkingDirectionsProviding`) and an explicit fallback provider.

## Current Behavior

Real pedestrian routing is not active unless a provider is configured and implemented behind the abstraction. The built-in fallback shows approximate straight-line distance only:

> Pickup is approximately 350 m away in a straight line. Walking directions are currently unavailable.

The fallback does not create turn-by-turn steps from straight-line distance.

## Provider Configuration

Future providers should be configured through environment values rather than hardcoded in Swift:

- `WALKING_DIRECTIONS_PROVIDER`
- `WALKING_DIRECTIONS_BASE_URL`
- `WALKING_DIRECTIONS_API_KEY`
- `WALKING_DIRECTIONS_TIMEOUT_SECONDS`
- `WALKING_DIRECTIONS_CACHE_SECONDS`

Suitable provider shapes include Valhalla pedestrian routing, GraphHopper walking, OpenRouteService foot-walking, or a self-hosted routing service. A backend proxy is preferred for production so API keys are not shipped in the app.

## Privacy

Walking requests use the Passenger's foreground location and the recommended pickup coordinate. If the iOS client calls a third-party routing service directly, that third party receives the Passenger's foreground coordinate. A backend proxy can hide provider keys, but it means the project backend also receives those foreground Passenger coordinates and must disclose and protect that data intentionally.
