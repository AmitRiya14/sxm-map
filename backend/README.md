# SXMLiveBus Backend

FastAPI backend for SXMLiveBus authentication, Driver trips, Passenger live vehicles, and lightweight Admin operations.

## Local Setup

Supported Python: **3.11**. The Docker image and CI use a supported Python runtime, and local virtual environments should be recreated with Python 3.11 or newer. This backend uses Python 3.10+ syntax and does not support Python 3.9.

Local virtual environment setup:

```bash
cd backend
rm -rf .venv
python3.11 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip setuptools wheel
python -m pip install -r requirements.txt
python --version
which python
python -m pip --version
```

If `python3.11` is unavailable on macOS, install or repair it with:

```bash
brew install python@3.11
brew link --overwrite python@3.11
```

Docker setup:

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
docker compose run --rm api alembic current
docker compose run --rm api alembic history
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
- `POST /api/v1/auth/password-reset/request`
- `POST /api/v1/auth/password-reset/confirm`

## Driver Approval and Password Recovery

Admins can create pending Driver accounts and approve, disable, reactivate, and assign vehicles through `/api/v1/admin/drivers`. New Driver accounts have a random unusable initial password; after approval, the Driver uses **Forgot password** to securely choose their first password.

## Driver Assignments and Shifts

There is no separate dispatcher/operator workflow. Full Admin owns Driver, vehicle, and direction-specific route assignments.

1. Admin assigns an active Driver, their vehicle, and one directional route.
2. The Driver reviews and acknowledges the assignment.
3. **Start Shift** begins GPS collection and location uploads.
4. **Pause for Lunch** stops GPS collection, uploads, passenger visibility, and stale-trip expiration until **Resume Shift**.
5. **End Shift** stops sharing and records service time excluding paused time.

Assignment and shift endpoints:

- `GET/POST /api/v1/admin/driver-route-assignments`
- `PATCH /api/v1/admin/driver-route-assignments/{assignment_id}`
- `GET /api/v1/driver/assignments/current`
- `POST /api/v1/driver/assignments/{assignment_id}/acknowledge`
- `POST /api/v1/driver/trips/start`
- `POST /api/v1/driver/trips/{trip_id}/pause`
- `POST /api/v1/driver/trips/{trip_id}/resume`
- `POST /api/v1/driver/trips/{trip_id}/end`

Additional Admin/Driver control endpoints include:

- `GET /api/v1/admin/drivers/{driver_id}/detail` and `PATCH /api/v1/admin/drivers/{driver_id}/contact`
- `GET /api/v1/admin/route-roster`
- `GET/PATCH /api/v1/admin/route-change-requests`
- `GET/PATCH /api/v1/admin/route-issues`
- `GET/POST/PATCH /api/v1/admin/network/routes` plus route geometry and service-status controls
- `GET/POST/PATCH /api/v1/admin/network/pickup-points` plus provisional-area review
- `GET /api/v1/admin/network/versions` and `POST /api/v1/admin/network/versions/publish`
- `GET/POST /api/v1/driver/assignments/{assignment_id}/pre-trip-check`
- `GET/POST /api/v1/driver/route-change-requests`
- `POST /api/v1/driver/route-issues`

Admins can schedule regular, temporary, relief, or emergency assignments. Active trips retain their original route; normal changes queue for the next shift and emergency overrides require explicit confirmation. Assignment changes, route/pickup edits, service controls, request reviews, and network publishing are recorded in Admin audit history.

Password recovery stores only a SHA-256 hash of each short-lived, single-use reset token. A successful reset revokes all active refresh tokens. Responses do not reveal whether an email address exists.

Development uses `PASSWORD_RESET_DELIVERY_PROVIDER=local_capture`. The reset URL is captured in the API log and never used in staging or production. To connect SES, Postmark, SendGrid, Resend, or another provider, implement the `PasswordResetDelivery` protocol in `app/services/password_reset_delivery.py` and select the adapter with `PASSWORD_RESET_DELIVERY_PROVIDER`. The provider receives only a `PasswordResetMessage` containing recipient, display name, reset URL, and expiration.

The JSON contract intentionally matches the iOS `AuthenticationDTOs.swift` nested `user.claims` shape.

## Environment Configuration

Use `.env.example` as the template and keep real `.env` files out of Git.

Required variables:

- `APP_ENV`: `development`, `staging`, or `production`
- `DATABASE_URL`: SQLAlchemy database URL
- `JWT_SECRET`: strong signing secret, never a placeholder outside development
- `JWT_ALGORITHM`: currently `HS256`
- `ACCESS_TOKEN_LIFETIME_SECONDS`
- `REFRESH_TOKEN_LIFETIME_SECONDS`
- `ALLOWED_CORS_ORIGINS`: comma-separated explicit origins
- `LOG_LEVEL`: `DEBUG` allowed only outside production
- `DEMO_SEED_ENABLED`: local demo seed intent flag
- `LIVE_VEHICLE_MAX_AGE_SECONDS`
- `TRIP_STALE_WARNING_SECONDS`
- `TRIP_AUTO_EXPIRE_SECONDS`

Development may use the Docker Compose Postgres database, local demo users, and local HTTP origins. Staging must use a separate database, restricted CORS, a strong JWT secret, and production-like settings. Production refuses startup if the JWT secret is a placeholder, CORS contains `*`, the database URL looks local/development, demo seeding is enabled, or `LOG_LEVEL=DEBUG`.

Stale trip maintenance is explicit:

```bash
docker compose run --rm api python -m app.scripts.expire_stale_trips
```

This marks only eligible active trips as ended after `TRIP_AUTO_EXPIRE_SECONDS` without accepted locations.

## Local Smoke Test

After migrations and seed data:

```bash
docker compose run --rm api python -m app.scripts.seed_dev_users
docker compose run --rm api python -m app.scripts.seed_transit_network
docker compose up api
python -m app.scripts.local_smoke_test
```

The smoke test validates health, seeded users, Driver login, trip start, location upload, operational status, Passenger live vehicles, Passenger report submission, Admin summary, Admin trip/report views, trip end, and removal from live vehicles.

## Staging

Use `backend/.env.staging.example` as a placeholder template. Actual staging deployment still requires a real HTTPS hostname, staging PostgreSQL credentials, and real staging secrets. Do not commit those values.

Required staging values:

- `APP_ENV=staging`
- `DATABASE_URL` for a staging-only PostgreSQL database
- strong non-placeholder `JWT_SECRET`
- restricted `ALLOWED_CORS_ORIGINS`
- `DEMO_SEED_ENABLED=false`
- normal `LOG_LEVEL`, typically `INFO`
- production-like stale/live thresholds

Recommended staging requirements are documented in `backend/docs/staging-deployment-checklist.md`.

Staging smoke test:

```bash
STAGING_BASE_URL=https://<staging-domain> \
STAGING_DRIVER_EMAIL=<driver-email> \
STAGING_DRIVER_PASSWORD=<driver-password> \
STAGING_ADMIN_EMAIL=<admin-email> \
STAGING_ADMIN_PASSWORD=<admin-password> \
STAGING_TEST_VEHICLE_ID=<vehicle-id> \
STAGING_TEST_ROUTE_ID=<route-id> \
python -m app.scripts.staging_smoke_test
```

The staging smoke test starts and ends a test Driver trip. Run it only with explicit staging test accounts and a test vehicle.

## CI

GitHub Actions workflows:

- `.github/workflows/backend-ci.yml`: Python 3.11, PostgreSQL service, dependency install, Alembic migration validation, full backend tests.
- `.github/workflows/ios-build.yml`: macOS build-only iOS validation without signing credentials.

Both workflows run on pushes to `main` and pull requests targeting `main`.

## iOS Development REST Mode

The iOS app selects its environment with `SXMLIVEBUS_APP_ENV`:

- `localDevelopment`: local/LAN backend, `localDemo` or `developmentREST`, optional mock vehicles in Debug.
- `staging`: HTTPS only, real REST auth, real live vehicles, no silent mock fallback.
- `production`: HTTPS only, `productionREST`, no mock vehicles, and no `api.example.com` placeholder.

For simulator development, add these environment variables to the Xcode scheme:

```text
SXMLIVEBUS_APP_ENV=localDevelopment
SXMLIVEBUS_AUTH_MODE=developmentREST
SXMLIVEBUS_API_BASE_URL=http://127.0.0.1:8000
```

For a physical iPhone, set `SXMLIVEBUS_API_BASE_URL` to your Mac's LAN address, for example `http://<your-mac-lan-ip>:8000`. Do not commit a personal LAN IP.

Local HTTP also needs a Debug-only App Transport Security exception for `localhost` and `127.0.0.1`, plus any temporary LAN host used for device testing. Keep the exception narrow and do not enable arbitrary loads in Release. This project currently uses generated Info.plist settings, so add the exception through Xcode build settings or a Debug-only Info.plist after closing any active automated project edits.

## Admin Operations

- `GET /health`: public process health, returns `{"status":"ok"}`
- `GET /api/v1/admin/operations/summary`: Admin-only aggregate operational summary
- `POST /api/v1/admin/operations/stale-trips/{trip_id}/expire`: Admin-only stale-trip action; the backend rechecks that the trip is still stale
