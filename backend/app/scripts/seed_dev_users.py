from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.database import SessionLocal
from app.models.driver_trip import Vehicle
from app.models.driver_route_assignment import DriverRouteAssignment, DriverRouteAssignmentStatus
from app.models.transit_network import Route
from app.models.user import AccountStatus, User, UserRole
from app.services.password_service import PasswordService
from app.config import get_settings


DEV_USERS = [
    ("passenger.dev@sxmlivebus.local", "Development Passenger", UserRole.passenger, None, ""),
    ("driver.dev@sxmlivebus.local", "Development Driver", UserRole.driver, "dev-driver-1", "bus-204"),
    ("admin.dev@sxmlivebus.local", "Development Admin", UserRole.admin, None, ""),
    ("disabled.dev@sxmlivebus.local", "Disabled User", UserRole.passenger, None, ""),
]

DEV_VEHICLES = [
    ("bus-101", "BUS 101", "BUS 101", None),
    ("bus-204", "BUS 204", "BUS 204", "driver.dev@sxmlivebus.local"),
    ("bus-518", "BUS 518", "BUS 518", None),
]


def main() -> None:
    settings = get_settings()
    if settings.environment not in {"development", "test"}:
        raise RuntimeError("Development seed users can only be created in development or test environments.")

    password = __import__("os").environ.get("DEV_USER_PASSWORD", "ChangeMeLocalOnly!123")
    disabled_password = __import__("os").environ.get("DEV_DISABLED_USER_PASSWORD", password)
    password_service = PasswordService()

    with SessionLocal() as db:
        for email, display_name, role, assigned_driver_id, assigned_vehicle_ids in DEV_USERS:
            normalized_email = email.lower()
            existing = db.scalar(select(User).where(User.email == normalized_email))
            selected_password = disabled_password if normalized_email.startswith("disabled.") else password
            password_hash = password_service.hash_password(selected_password)
            status = AccountStatus.disabled if normalized_email.startswith("disabled.") else AccountStatus.active
            if existing is None:
                db.add(
                    User(
                        email=normalized_email,
                        display_name=display_name,
                        password_hash=password_hash,
                        role=role,
                        account_status=status,
                        assigned_driver_id=assigned_driver_id,
                        assigned_vehicle_ids=assigned_vehicle_ids,
                        is_active=True,
                    )
                )
            else:
                existing.display_name = display_name
                existing.password_hash = password_hash
                existing.role = role
                existing.account_status = status
                existing.assigned_driver_id = assigned_driver_id
                existing.assigned_vehicle_ids = assigned_vehicle_ids
                existing.is_active = True
        db.flush()
        driver_by_email = {user.email: user for user in db.scalars(select(User).where(User.role == UserRole.driver)).all()}
        for vehicle_id, vehicle_code, display_name, driver_email in DEV_VEHICLES:
            assigned_driver = driver_by_email.get(driver_email) if driver_email else None
            vehicle = db.get(Vehicle, vehicle_id)
            if vehicle is None:
                db.add(
                    Vehicle(
                        id=vehicle_id,
                        vehicle_code=vehicle_code,
                        display_name=display_name,
                        assigned_driver_user_id=assigned_driver.id if assigned_driver else None,
                        is_active=True,
                    )
                )
            else:
                vehicle.vehicle_code = vehicle_code
                vehicle.display_name = display_name
                vehicle.assigned_driver_user_id = assigned_driver.id if assigned_driver else None
                vehicle.is_active = True
        db.flush()
        driver = driver_by_email.get("driver.dev@sxmlivebus.local")
        admin = db.scalar(select(User).where(User.email == "admin.dev@sxmlivebus.local"))
        route = db.get(Route, "provisional-philipsburg-maho-outbound")
        vehicle = db.get(Vehicle, "bus-204")
        if driver and admin and route and vehicle:
            assignment = db.scalar(select(DriverRouteAssignment).where(
                DriverRouteAssignment.driver_user_id == driver.id,
                DriverRouteAssignment.vehicle_id == vehicle.id,
                DriverRouteAssignment.route_id == route.id,
                DriverRouteAssignment.status.in_([DriverRouteAssignmentStatus.scheduled, DriverRouteAssignmentStatus.active]),
            ))
            if assignment is None:
                now = datetime.now(timezone.utc)
                db.add(DriverRouteAssignment(
                    driver_user_id=driver.id,
                    vehicle_id=vehicle.id,
                    route_id=route.id,
                    status=DriverRouteAssignmentStatus.scheduled,
                    effective_from=now - timedelta(minutes=5),
                    effective_until=None,
                    assigned_by_admin_user_id=admin.id,
                    driver_acknowledged_at=now,
                    admin_notes="Development Driver assignment",
                ))
        db.commit()


if __name__ == "__main__":
    main()
