# rsg-anticheat DOCS

## Checks and points
`Config.Checks[check]` is the points a detection adds (0 turns it off). Kick at `Config.Points.Kick`, ban at `Config.Points.Ban` (`BanHours`, 0 is permanent). Points fall by `DecayPerMinute`.
| Check | Detected by |
| --- | --- |
| `explosion`, `fire`, `ptfx` | `explosionEvent`, `fireEvent`, `ptFxEvent` from a client (cancelled) |
| `blocked_model` | `entityCreating` with a model in `BlockedModels` (cancelled) |
| `spawn_flood` | more entities per minute than `SpawnLimits` allows (cancelled) |
| `blocked_weapon` | `weaponDamageEvent` or `startProjectileEvent` with a weapon in `BlockedWeapons` (cancelled) |
| `damage_override`, `damage_distance` | damage above `MaxWeaponDamage`, or a hit from further than `MaxDamageDistance` (cancelled) |
| `other_ped` | give or remove weapons, or clear tasks, of another player's ped (cancelled) |
| `godmode`, `damage_modifier`, `health`, `armour` | polled player state |
| `speed` | flat distance since the last check above `FootSpeed` or `VehicleSpeed` (ignored below `MinMoveDistance`, during grace, after a routing bucket change, and while dead) |
| `fake_death` | reported by rsg-core when a client says it died but the server sees the ped's health above the death line (the report is refused) |

## Exports (server)
`Flag(src, check, details, weight)` add points (weight defaults to `Config.Checks[check]`); `Grace(src, seconds)` skip movement checks, call it before moving a player by script; `GetStrikes()`; `ClearStrikes(src)`; `GetLog(limit, offset)`; `GetStats()` (last 24 hours).
rsg-admin calls `Grace` before bring and return. rsg-anticheat calls rsg-admin's `BanPlayer(target, reason, hours, by)` export to write bans.

## Staff and grace
`Config.ExemptAce` and `Config.ExemptModAce` are never checked. Grace follows `rsg-core:server:playerLoaded` and the server-only events `rsg-core:server:playerSpawned` and `rsg-core:server:respawned`, which rsg-core raises after it has checked the request (the client-facing `spawned` and `respawn` net events are not trusted, as any client can fire them).

## Database
`rsg_anticheat_log` (name, license, check, details, points, action `flag`, `kick` or `ban`, time), purged after `LogDatabaseDays`. Strikes themselves are kept in memory and reset when the player leaves.

## False positives
Raise `FootSpeed` or `VehicleSpeed` for fast custom vehicles, add `Grace` calls to scripts that teleport players, and remove a model from `BlockedModels` if a script spawns it on the client. Events from server-created entities are not checked.

## Discord log
Channel `anticheat`: `set rsg_webhook_anticheat "<url>"`. Events: `flag`, `kick`, `ban`.

## Support
- https://buymeacoffee.com/rexshack
- https://rexshack.tebex.store

## Changes in 1.1.0
- New check `fake_death` (reported by rsg-core). The movement grace is now only started by server-only events, so a client can no longer extend it by firing the spawn events.

The `ammo` check (weight 3) is reported by rsg-inventory when a player lands many more hits than the ammo they reported spending.

## Notifications (1.2.0)
Messages to the player now use rsg-core's notification system (needs rsg-core 2.11.0 or newer): each one has a type (info, success, warning or error) and, where it helps, an icon, and players can review them with `/notifications` or silence the quiet ones with `/dnd`. No settings or behaviour changed.
