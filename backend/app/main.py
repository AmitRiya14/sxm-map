from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.v1.admin import router as admin_router
from app.api.v1.auth import router as auth_router
from app.api.v1.driver import router as driver_router
from app.api.v1.live_vehicles import router as live_vehicles_router
from app.api.v1.network import router as network_router
from app.api.v1.passenger_reports import router as passenger_reports_router
from app.api.v1.service_alerts import router as service_alerts_router
from app.api.v1.walking_directions import router as walking_directions_router
from app.config import get_settings
from app.schemas.auth import HealthResponse

settings = get_settings()

app = FastAPI(title="SXMLiveBus Development Backend", version="0.1.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "PATCH", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type"],
)
app.include_router(auth_router)
app.include_router(admin_router)
app.include_router(driver_router)
app.include_router(live_vehicles_router)
app.include_router(network_router)
app.include_router(passenger_reports_router)
app.include_router(service_alerts_router)
app.include_router(walking_directions_router)


@app.get("/health", response_model=HealthResponse)
def health() -> HealthResponse:
    return HealthResponse(status="ok")
