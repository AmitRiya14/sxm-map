# Staging Backend Checklist

Staging is configuration-ready only after a real host, database, and secrets are supplied. Do not reuse development or production databases.

- Provision an HTTPS backend hostname.
- Provision managed PostgreSQL with backups enabled.
- Set `APP_ENV=staging`.
- Set a staging-only `DATABASE_URL`.
- Set a strong `JWT_SECRET`; do not use placeholders.
- Set explicit `ALLOWED_CORS_ORIGINS`; do not use `*`.
- Keep `DEMO_SEED_ENABLED=false` by default.
- Apply migrations with `alembic upgrade head`.
- Intentionally create test Admin and Driver accounts.
- Run `python -m app.scripts.staging_smoke_test` with staging test credentials.
- Confirm `/health`, logs, migration version, Admin summary, trip start/location/end, and live vehicles.
