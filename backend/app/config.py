from functools import lru_cache
from typing import Literal

from pydantic import AliasChoices, Field, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    environment: Literal["development", "staging", "production", "test"] = Field(
        default="development",
        validation_alias=AliasChoices("APP_ENV", "ENVIRONMENT"),
    )
    database_url: str = Field(alias="DATABASE_URL")
    jwt_secret: str = Field(alias="JWT_SECRET")
    jwt_algorithm: str = Field(default="HS256", alias="JWT_ALGORITHM")
    access_token_lifetime_seconds: int = Field(default=900, alias="ACCESS_TOKEN_LIFETIME_SECONDS")
    refresh_token_lifetime_seconds: int = Field(default=2_592_000, alias="REFRESH_TOKEN_LIFETIME_SECONDS")
    allowed_cors_origins: str = Field(
        default="http://localhost:8000,http://127.0.0.1:8000",
        validation_alias=AliasChoices("ALLOWED_CORS_ORIGINS", "ALLOWED_DEVELOPMENT_ORIGINS"),
    )
    log_level: str = Field(default="INFO", alias="LOG_LEVEL")
    demo_seed_enabled: bool = Field(default=False, alias="DEMO_SEED_ENABLED")
    live_vehicle_max_age_seconds: int = Field(default=120, alias="LIVE_VEHICLE_MAX_AGE_SECONDS")
    trip_stale_warning_seconds: int = Field(default=600, alias="TRIP_STALE_WARNING_SECONDS")
    trip_auto_expire_seconds: int = Field(default=1_800, alias="TRIP_AUTO_EXPIRE_SECONDS")
    walking_directions_provider: str = Field(default="", alias="WALKING_DIRECTIONS_PROVIDER")
    walking_directions_base_url: str = Field(default="", alias="WALKING_DIRECTIONS_BASE_URL")
    walking_directions_api_key: str = Field(default="", alias="WALKING_DIRECTIONS_API_KEY", repr=False)
    walking_directions_timeout_seconds: float = Field(default=10, alias="WALKING_DIRECTIONS_TIMEOUT_SECONDS")
    walking_directions_cache_seconds: int = Field(default=300, alias="WALKING_DIRECTIONS_CACHE_SECONDS")
    walking_directions_max_distance_metres: float = Field(default=10_000, alias="WALKING_DIRECTIONS_MAX_DISTANCE_METRES")
    password_reset_delivery_provider: str = Field(default="disabled", alias="PASSWORD_RESET_DELIVERY_PROVIDER")
    password_reset_base_url: str = Field(default="sxmlivebus://reset-password", alias="PASSWORD_RESET_BASE_URL")
    password_reset_lifetime_minutes: int = Field(default=30, alias="PASSWORD_RESET_LIFETIME_MINUTES")

    @property
    def cors_origins(self) -> list[str]:
        return [origin.strip() for origin in self.allowed_cors_origins.split(",") if origin.strip()]

    @property
    def is_production_like(self) -> bool:
        return self.environment in {"staging", "production"}

    @model_validator(mode="after")
    def validate_environment_safety(self) -> "Settings":
        if self.live_vehicle_max_age_seconds <= 0:
            raise ValueError("LIVE_VEHICLE_MAX_AGE_SECONDS must be positive.")
        if self.trip_stale_warning_seconds <= self.live_vehicle_max_age_seconds:
            raise ValueError("TRIP_STALE_WARNING_SECONDS must be greater than LIVE_VEHICLE_MAX_AGE_SECONDS.")
        if self.trip_auto_expire_seconds <= self.trip_stale_warning_seconds:
            raise ValueError("TRIP_AUTO_EXPIRE_SECONDS must be greater than TRIP_STALE_WARNING_SECONDS.")
        if self.walking_directions_timeout_seconds <= 0:
            raise ValueError("WALKING_DIRECTIONS_TIMEOUT_SECONDS must be positive.")
        if self.walking_directions_cache_seconds < 0:
            raise ValueError("WALKING_DIRECTIONS_CACHE_SECONDS must not be negative.")
        if self.walking_directions_max_distance_metres <= 0:
            raise ValueError("WALKING_DIRECTIONS_MAX_DISTANCE_METRES must be positive.")
        if self.password_reset_lifetime_minutes < 5 or self.password_reset_lifetime_minutes > 120:
            raise ValueError("PASSWORD_RESET_LIFETIME_MINUTES must be between 5 and 120.")
        if self.is_production_like and self.password_reset_delivery_provider == "local_capture":
            raise ValueError("PASSWORD_RESET_DELIVERY_PROVIDER must use a real provider in staging and production.")

        if self.environment == "production":
            self._validate_production()
        elif self.environment == "staging":
            self._validate_staging()
        return self

    def _validate_staging(self) -> None:
        if self.demo_seed_enabled:
            raise ValueError("DEMO_SEED_ENABLED must be false unless staging seeding is explicitly run out of band.")
        if self._uses_placeholder_secret:
            raise ValueError("JWT_SECRET must be a strong non-placeholder value in staging.")
        if "*" in self.cors_origins:
            raise ValueError("Wildcard CORS origins are not allowed in staging.")
        if self._uses_local_database:
            raise ValueError("DATABASE_URL must not use a local development database in staging.")

    def _validate_production(self) -> None:
        if self.demo_seed_enabled:
            raise ValueError("DEMO_SEED_ENABLED must be false in production.")
        if self._uses_placeholder_secret:
            raise ValueError("JWT_SECRET must be a strong non-placeholder value in production.")
        if "*" in self.cors_origins:
            raise ValueError("Wildcard CORS origins are not allowed in production.")
        if self._uses_local_database:
            raise ValueError("DATABASE_URL must not use a local development database in production.")
        if self.log_level.upper() == "DEBUG":
            raise ValueError("LOG_LEVEL=DEBUG is not allowed in production.")

    @property
    def _uses_placeholder_secret(self) -> bool:
        value = self.jwt_secret.strip().lower()
        placeholders = {
            "secret",
            "change-me",
            "changeme",
            "replace-with-a-long-random-development-secret",
            "test-secret-that-is-long-enough-for-local-tests",
        }
        return len(self.jwt_secret.strip()) < 32 or value in placeholders or "replace" in value

    @property
    def _uses_local_database(self) -> bool:
        value = self.database_url.lower()
        return "sqlite" in value or "localhost" in value or "127.0.0.1" in value or "sxmlivebus_dev_password" in value


@lru_cache
def get_settings() -> Settings:
    return Settings()
