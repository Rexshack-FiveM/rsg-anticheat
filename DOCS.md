# rsg-anticheat DOCS

## Checks and points
`Config.Checks[check]` is the points a detection adds (0 turns it off). Kick at `Config.Points.Kick`, ban at `Config.Points.Ban` (`BanHours`, 0 is permanent). Points fall by `DecayPerMinute`.
| Check | Detected by |
| --- | --- |
| `explosion` | `explosionEvent` that no accident makes: a type outside `AccidentExplosions`, an invisible one or one stronger than normal (cancelled) |
| `explosion_flood` | more than `AccidentLimit` accident explosions in a minute (the rest is cancelled) |
| `thrown` | a throw, explosion or hit with a weapon from `ThrownWeapons` that the player does not have (cancelled) |
| `fire` | `fireEvent` more than `FireLimit` times in a minute (the rest is cancelled) |
| `ptfx` | `ptFxEvent` from a client (cancelled) |
| `blocked_model` | `entityCreating` with a model in `BlockedModels` (cancelled) |
| `spawn_flood` | more entities per minute than `SpawnLimits` allows (cancelled) |
| `blocked_weapon` | `weaponDamageEvent` or `startProjectileEvent` with a weapon in `BlockedWeapons` (cancelled) |
| `damage_override`, `damage_distance` | damage above `MaxWeaponDamage`, or a hit from further than `MaxDamageDistance` (cancelled) |
| `other_ped` | give or remove weapons, or clear tasks, of another player's ped (cancelled) |
| `godmode`, `damage_modifier`, `health`, `armour` | polled player state |
| `speed` | flat distance since the last check above `FootSpeed` or `VehicleSpeed` (ignored below `MinMoveDistance`, during grace, after a routing bucket change, and while dead) |
| `spawned_weapon` | holding a weapon of `WatchedWeapons` or `BlockedWeapons` that is not in the player's rsg-inventory, `WeaponChecks` checks in a row (also taken away, except in log-only mode) |
| `noclip` | on foot and `Noclip.Checks` checks in a row: faster than `FootSpeed` along without falling, or faster than `RiseSpeed` up; not while attached to something or within 20 m of a vehicle |
| `trap` | an event of `TrapEvents` |
| `fake_death` | reported by rsg-core when a client says it died but the server sees the ped's health above the death line (the report is refused) |

## Exports (server)
`Flag(src, check, details, weight)` add points (weight defaults to `Config.Checks[check]`); `Grace(src, seconds)` skip movement checks, call it before moving a player by script; `GetStrikes()`; `ClearStrikes(src)`; `GetLog(limit, offset)`; `GetPlayerLog(id)` (`{ name, rows }`, all detections of the player of one detection); `GetShot(id)` (its picture as a data: URI, or nil); `GetStats()` (last 24 hours).
rsg-admin calls `Grace` before bring and return. rsg-anticheat calls rsg-admin's `BanPlayer(target, reason, hours, by)` export to write bans.

## Staff and grace
`Config.ExemptAce` and `Config.ExemptModAce` are never checked. Grace follows `rsg-core:server:playerLoaded` and the server-only events `rsg-core:server:playerSpawned` and `rsg-core:server:respawned`, which rsg-core raises after it has checked the request (the client-facing `spawned` and `respawn` net events are not trusted, as any client can fire them).

## Database
`rsg_anticheat_log` (name, license, check, details, points, action `flag`, `kick` or `ban`, time), purged after `LogDatabaseDays`. `action` can also be `would_kick` or `would_ban` (log-only mode).
- `rsg_anticheat_strikes (license, points, kicks, kicked, updated)`: kept when the player leaves.
- `rsg_anticheat_shots (log_id, picture, created)`: pictures, purged after `Screenshots.KeepDays`.

## The game's own traffic and accidents
A nearby player's game makes the traffic, parked cars, animals and passers-by, and reports it when a car or petrol pump blows up. Entities with population type 1 to 5 (`GetEntityPopulationType`) never give points. More than `AmbientLimits` in a minute, or one with a model in `BlockedModels`, is refused only. A player without a character (character screen) is not polled.

## False positives
Raise `FootSpeed` or `VehicleSpeed` for fast custom vehicles, add `Grace` calls to scripts that teleport players, and remove a model from `BlockedModels` if a script spawns it on the client. Events from server-created entities are not checked.

## Discord log
Channel `anticheat`: `set rsg_webhook_anticheat "<url>"`. Events: `flag`, `kick`, `ban`.

## 1.2.1: fixes

- Cars, people and animals the game itself makes near a player no longer count as spawned by that player. Before, driving through traffic could give strike points and an ambient animal from `BlockedModels` a ban.
- A crashed car, a shot petrol pump and burning wrecks no longer ban or kick at once. They are allowed up to `AccidentLimit` and `FireLimit` a minute. New settings: `AccidentExplosions`, `AccidentLimit`, `FireLimit`, `AmbientLimits`, and the check `explosion_flood`.
- Players on the character screen are not checked.

## Support
- https://buymeacoffee.com/rexshack
- https://rexshack.tebex.store

## Changes in 1.1.0
- New check `fake_death` (reported by rsg-core). The movement grace is now only started by server-only events, so a client can no longer extend it by firing the spawn events.

The `ammo` check (weight 3) is reported by rsg-inventory when a player lands many more hits than the ammo they reported spending.

## Notifications (1.2.0)
Messages to the player now use rsg-core's notification system (needs rsg-core 2.11.0 or newer): each one has a type (info, success, warning or error) and, where it helps, an icon, and players can review them with `/notifications` or silence the quiet ones with `/dnd`. No settings or behaviour changed.

## 1.3.0: sticky bombs

- Players may use sticky bombs, anywhere, as long as they really have them (`Config.ThrownWeapons`, needs rsg-inventory 2.9.0). Every explosion has to be covered by a bomb item that the server took from a player.
- A sticky bomb throw, explosion or hit without an item is refused and gives 4 points (new check `thrown`; half for damage). It does not ban at once, so that one odd case does not cost an honest player their account; the second within a few minutes is a kick.
- Invisible or stronger than normal explosions are still an instant ban, and so are all other explosives (grenades, rockets, proximity mines, pipe bombs).
- For damage by a real sticky bomb, the limits on damage and distance do not apply: a blast is stronger than a bullet and can be set off from far away.
- Fixed: some weapons in `BlockedWeapons`, such as the RPG, could be missed because the game sends the same weapon number in two forms.
- To forbid sticky bombs again: empty `ThrownWeapons` and put `WEAPON_STICKYBOMB` in `BlockedWeapons`.

### Thrown weapons
`Config.ThrownWeapons = { [explosion type] = weapon name }`. The checks call `UseThrown` and `HasThrown` of rsg-inventory. When rsg-inventory is not running, thrown weapons are refused. For another weapon, add it here, take it out of `BlockedWeapons` and create the item (rsg-inventory DOCS, "Thrown weapons").

## 1.4.0: mountain lions for hunting
- Mountain lions stay in `BlockedModels`, but rsg-hunting may ask for one at a time with the new server export `PermitModel(src, model, coords, radius, seconds)`. The permit is for one player, one animal, one place and a few seconds.
- `Config.ModelPermits` says which resource may ask for which blocked model. A mountain lion made in any other way is still an instant ban.
- A model with a permit that is made outside the permitted place is refused without points. `PermitModel` returns true when the model may be made (also when it is not blocked) and false when the calling resource is not listed for it.

## 1.4.1: fire extinguishers
A fire extinguisher that bursts (explosion type 24) counts as an accident, up to `AccidentLimit` a minute. Firefighters of rsg-firefighter carry one.

## 1.5.0: flare guns
The flare gun of rsg-smuggling makes a signal flare, which the game reports as an explosion (type 22). A player who has the item `weapon_flaregun` may fire 6 a minute (`Config.ItemExplosions`). Without the gun, or above the limit, the flare is refused and gives `thrown` points. All other explosions are treated as before. Update rsg-anticheat before players use rsg-smuggling: older versions ban for a flare.

## 1.6.0
### Log-only mode
`Config.LogOnly = true` (the default) only records. When a player reaches the ban limit, `would_ban` is written and the points start again at 0. Kicks are not counted towards `KicksToBan`. The event filters still cancel what they refuse; weapons are not taken away.

### Kicks and bans
After a kick the player comes back with at most `Kick - 1` points. The `KicksToBan`th kick within `KickDays` is a ban. With pictures on, a kick or ban waits up to `Screenshots.WaitSeconds` for the picture; further detections of that player are ignored meanwhile. A player who leaves during the wait is banned all the same. Clear strikes also clears the counted kicks.

### Rules for other resources
- A resource that hands out a weapon of `WatchedWeapons` that is not an item needs an exception in `checkWeapon` (`server/main.lua`), as rsg-range has.
- Do not judge the weapon in `weaponDamageEvent`: the shots of an NPC come from the player whose game runs it.
- Speeds up to `VehicleSpeed` are accepted for `ExitSeconds` after leaving a vehicle, and longer while still falling.

### Not certain
Whether trains count as vehicles for the `noclip` check on Enhanced, and whether all server functions used work there, has to be seen in game. A new check that does not work prints one line in the console and leaves the others running.
