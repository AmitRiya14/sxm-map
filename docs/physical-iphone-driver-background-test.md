# Physical iPhone Driver Background Test

This checklist prepares validation only. Passing results require a person to run the test on a real iPhone.

## Preconditions

- Physical iPhone connected to Xcode.
- Debug build with Driver diagnostics visible.
- LAN-accessible local backend or staging HTTPS backend.
- Test Driver account and assigned test vehicle.

## Checklist

1. Connect a physical iPhone.
2. Configure the app with the LAN or staging API base URL.
3. Sign in as Driver.
4. Grant While Using location permission.
5. Start a Driver trip.
6. Grant Always permission when requested.
7. Confirm diagnostics show permission, active trip, tracking active, Low Power Mode state, background capability, last location, last upload, pending queue count, backoff, and last backend error.
8. Lock the phone.
9. Travel or simulate meaningful movement with the physical device.
10. Leave the app backgrounded and verify the backend receives new locations.
11. Switch to another app and continue movement.
12. Enable Low Power Mode.
13. Disable network temporarily and confirm the pending queue increases.
14. Reconnect network and confirm the queue drains.
15. End the trip.
16. Confirm background tracking stops.
17. Confirm Passenger live vehicles no longer returns the bus.

## Test Record

- Device model:
- iOS version:
- App build:
- Backend URL/environment:
- Network:
- Tracking duration:
- Battery before:
- Battery after:
- Locations uploaded:
- Maximum observed upload delay:
- Queue recovery result:
- Last backend error:
- Known issues:
