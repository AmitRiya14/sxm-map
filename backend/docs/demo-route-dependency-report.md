# Retired demo-route dependency report

Status: resolved on 2026-07-20.

The four demo routes and two demo route groups are no longer active application data. Before migration, their complete transit-network records and development assignments were exported to `backend/data/archive/demo_transit_network_backup.json`.

| Former dependency | Resolution |
|---|---|
| Mock live vehicles | Both local mock vehicles now use the approved provisional outbound route. |
| Bundled fallback network | Contains only the provisional Philipsburg-to-Maho route and its eight reviewed boarding areas. |
| Pickup and transfer fixtures | Demo pickups and transfers were removed; production transfer data is empty. Generic paired-direction fixtures remain test-only. |
| Driver workflow | Route selection is supplied by the active network; no reverse route is fabricated. |
| Admin UI | Demo-specific network labels and counters were replaced with route/boarding-area terminology. |
| Backend integration tests | Production contract tests use stable provisional IDs; generic test-only IDs cover algorithms that require synthetic directions. |
| Local smoke test | Defaults to the stable provisional outbound route ID. |
| Historical database references | Four route and two group rows remain inactive as foreign-key-safe tombstones so trip/location history is preserved. Their geometries, pickups, transfers, and reverse links were removed. |

User accounts, authentication records, reports, audit/history data, historical trips, and historical vehicle locations were preserved. The retired identifiers remain only in the archive, this audit report, and inactive database tombstones.
