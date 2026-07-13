from functools import lru_cache

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    environment: str = Field(default="development", alias="ENVIRONMENT")
    database_url: str = Field(alias="DATABASE_URL")
    jwt_secret: str = Field(alias="JWT_SECRET")
    jwt_algorithm: str = Field(default="HS256", alias="JWT_ALGORITHM")
    access_token_lifetime_seconds: int = Field(default=900, alias="ACCESS_TOKEN_LIFETIME_SECONDS")
    refresh_token_lifetime_seconds: int = Field(default=2_592_000, alias="REFRESH_TOKEN_LIFETIME_SECONDS")
    allowed_development_origins: str = Field(default="http://localhost:8000", alias="ALLOWED_DEVELOPMENT_ORIGINS")
    log_level: str = Field(default="INFO", alias="LOG_LEVEL")

    @property
    def cors_origins(self) -> list[str]:
        return [origin.strip() for origin in self.allowed_development_origins.split(",") if origin.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
