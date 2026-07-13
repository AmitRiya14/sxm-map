# SXMLiveBus Development Backend

Small FastAPI backend for development authentication only.

## Local Setup

```bash
cd backend
cp .env.example .env
docker compose up -d db
docker compose run --rm api alembic upgrade head
docker compose run --rm api python -m app.scripts.seed_dev_users
docker compose up api
```

API base URL: `http://127.0.0.1:8000`

Health check:

```bash
curl http://127.0.0.1:8000/health
```

## Development Users

The seed command creates local-only accounts:

| Role | Email |
| --- | --- |
| Passenger | `passenger.dev@sxmlivebus.local` |
| Driver | `driver.dev@sxmlivebus.local` |
| Admin | `admin.dev@sxmlivebus.local` |
| Disabled | `disabled.dev@sxmlivebus.local` |

Set `DEV_USER_PASSWORD` in `.env` before seeding. The `.env.example` default is local-only and must not be used outside development.

## Migrations

Apply:

```bash
docker compose run --rm api alembic upgrade head
```

Rollback one revision:

```bash
docker compose run --rm api alembic downgrade -1
```

Create a new migration:

```bash
docker compose run --rm api alembic revision --autogenerate -m "message"
```

## Auth Endpoints

- `POST /api/v1/auth/login`
- `POST /api/v1/auth/refresh`
- `POST /api/v1/auth/logout`
- `GET /api/v1/auth/me`

The JSON contract intentionally matches the iOS `AuthenticationDTOs.swift` nested `user.claims` shape.

## iOS Development REST Mode

The iOS app defaults to `localDemo` in Debug. To use this backend from the simulator, add these environment variables to the Xcode scheme:

```text
SXMLIVEBUS_AUTH_MODE=developmentREST
SXMLIVEBUS_API_BASE_URL=http://127.0.0.1:8000
```

For a physical iPhone, set `SXMLIVEBUS_API_BASE_URL` to your Mac's LAN address, for example `http://<your-mac-lan-ip>:8000`. Do not commit a personal LAN IP.

Local HTTP also needs a Debug-only App Transport Security exception for `localhost` and `127.0.0.1`, plus any temporary LAN host used for device testing. Keep the exception narrow and do not enable arbitrary loads in Release. This project currently uses generated Info.plist settings, so add the exception through Xcode build settings or a Debug-only Info.plist after closing any active automated project edits.
