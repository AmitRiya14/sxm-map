import logging
from dataclasses import dataclass
from typing import Protocol

from app.config import Settings

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class PasswordResetMessage:
    recipient: str
    display_name: str
    reset_url: str
    expires_in_minutes: int


class PasswordResetDelivery(Protocol):
    def send(self, message: PasswordResetMessage) -> None: ...


development_password_reset_outbox: list[PasswordResetMessage] = []


class LocalCapturePasswordResetDelivery:
    def send(self, message: PasswordResetMessage) -> None:
        development_password_reset_outbox.append(message)
        logger.info(
            "LOCAL PASSWORD RESET (development only): recipient=%s reset_url=%s",
            message.recipient,
            message.reset_url,
        )


class DisabledPasswordResetDelivery:
    def send(self, message: PasswordResetMessage) -> None:
        logger.warning("Password reset delivery is disabled; recipient=%s", message.recipient)


def password_reset_delivery(settings: Settings) -> PasswordResetDelivery:
    if settings.password_reset_delivery_provider == "local_capture":
        return LocalCapturePasswordResetDelivery()
    if settings.password_reset_delivery_provider == "disabled":
        return DisabledPasswordResetDelivery()
    raise RuntimeError(
        "Unsupported PASSWORD_RESET_DELIVERY_PROVIDER. Configure an adapter implementing PasswordResetDelivery."
    )
