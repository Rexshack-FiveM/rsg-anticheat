# rsg-anticheat
Server-side anti-cheat for the RSG FiveM framework (GTA V Enhanced). It reads the server's own view of every player and blocks events a normal client never sends, so there is nothing on the client for a cheater to remove.

## What it checks
- **Blocked events**: explosions, fires and particle effects made by clients; weapon, task and weapon-removal events aimed at other players; blocked weapons and projectiles; damage values changed by the client; hits from too far away.
- **Spawning**: blocked models (jets, tanks, animals, zombies and so on) and floods of vehicles, peds and objects.
- **Player state** (every 2 seconds): god mode, weapon damage multiplier, health and armour above the maximum, and impossible movement (teleport, noclip, speed hacks).
- **Spawned weapons**: a gun or melee weapon in the hand that is not an item in the player's inventory.
- **Trap events**: events of other frameworks that cheat menus try and nothing here uses.
- **Strikes**: each detection adds points, points fade over time. At the kick limit the player is kicked, at the ban limit banned through rsg-admin (kicked if rsg-admin is not running).
- Staff (`rsg.admin` and `rsg.mod`) are never checked. Players get a short grace period after login, respawn and staff teleports.
- Other resources can report exploit attempts with `exports['rsg-anticheat']:Flag(src, check, details, weight)`.

## Install
1. Put `rsg-anticheat` in `resources` and add `ensure rsg-anticheat` after `rsg-admin` in server.cfg. The table is created automatically; `sql/rsg-anticheat.sql` can be imported by hand.
2. Check `shared/config.lua` (points, speed limits, blocked models and weapons) before going live. It starts in **log-only mode** (`Config.LogOnly = true`): nobody is kicked or banned. Watch the log for a few days, raise limits if honest players are flagged, then set it to false and restart the resource.
3. Commands (ACE `rsg.admin`): `/acstrikes` lists players with strikes, `/acclear <id>` clears them. The rsg-admin Anti-cheat tab shows the same and the recent detections.

## Limits
This catches server-visible cheating. It cannot see inside a cheater's game, so it does not stop wallhacks or aimbots that stay within normal values. Use it with a good ban list and staff review. Nothing has been tested in-game.

## Discord log
Uses the shared webhook system of rsg-core, channel `anticheat`. Set `set rsg_webhook_anticheat "https://discord.com/api/webhooks/..."` (or the default `set rsg_webhook`) in server.cfg. Every detection, kick and ban is logged with the check, details and points (`Config.LogDetections`, cooldown `Config.WebhookCooldown`). Kicks and bans use the alert level, which pings the alert role.

## 1.2.1: fixes

- Cars, people and animals the game itself makes near a player no longer count as spawned by that player. Before, driving through traffic could give strike points and an ambient animal from `BlockedModels` a ban.
- A crashed car, a shot petrol pump and burning wrecks no longer ban or kick at once. They are allowed up to `AccidentLimit` and `FireLimit` a minute. New settings: `AccidentExplosions`, `AccidentLimit`, `FireLimit`, `AmbientLimits`, and the check `explosion_flood`.
- Players on the character screen are not checked.

## Support
- https://buymeacoffee.com/rexshack
- https://rexshack.tebex.store

## Notifications (1.2.0)
Messages to the player now use rsg-core's notification system (needs rsg-core 2.11.0 or newer): each one has a type (info, success, warning or error) and, where it helps, an icon, and players can review them with `/notifications` or silence the quiet ones with `/dnd`. No settings or behaviour changed.

## 1.3.0: sticky bombs

- Players may use sticky bombs, anywhere, as long as they really have them (`Config.ThrownWeapons`, needs rsg-inventory 2.9.0). Every explosion has to be covered by a bomb item that the server took from a player.
- A sticky bomb throw, explosion or hit without an item is refused and gives 4 points (new check `thrown`; half for damage). It does not ban at once, so that one odd case does not cost an honest player their account; the second within a few minutes is a kick.
- Invisible or stronger than normal explosions are still an instant ban, and so are all other explosives (grenades, rockets, proximity mines, pipe bombs).
- For damage by a real sticky bomb, the limits on damage and distance do not apply: a blast is stronger than a bullet and can be set off from far away.
- Fixed: some weapons in `BlockedWeapons`, such as the RPG, could be missed because the game sends the same weapon number in two forms.
- To forbid sticky bombs again: empty `ThrownWeapons` and put `WEAPON_STICKYBOMB` in `BlockedWeapons`.

## 1.4.0: mountain lions for hunting
- Mountain lions stay in `BlockedModels`, but rsg-hunting may ask for one at a time with the new server export `PermitModel(src, model, coords, radius, seconds)`. The permit is for one player, one animal, one place and a few seconds.
- `Config.ModelPermits` says which resource may ask for which blocked model. A mountain lion made in any other way is still an instant ban.

## 1.4.1: fire extinguishers
A fire extinguisher that bursts (explosion type 24) counts as an accident, up to `AccidentLimit` a minute. Firefighters of rsg-firefighter carry one.

## 1.5.0: flare guns
The flare gun of rsg-smuggling makes a signal flare, which the game reports as an explosion (type 22). A player who has the item `weapon_flaregun` may fire 6 a minute (`Config.ItemExplosions`). Without the gun, or above the limit, the flare is refused and gives `thrown` points. All other explosions are treated as before. Update rsg-anticheat before players use rsg-smuggling: older versions ban for a flare.

## 1.6.0: log-only mode, spawned weapons, screenshots
Update rsg-admin to 1.20.0 at the same time. The two new tables are created automatically.
- **Log-only mode, on after this update.** Nobody is kicked or banned; the log says what would have happened. Forbidden explosions, models and the like are still refused. Turn real kicks and bans on with `Config.LogOnly = false`.
- **Strikes are saved**, so leaving and coming back does not wipe them. The third kick within 7 days is a ban (`KicksToBan`, `KickDays`).
- One cheater gets one ban and one alert, no matter how many detections come in at once.
- **Spawned weapons** (`spawned_weapon`) are detected and taken away.
- **Slow noclip and rising straight up** (`noclip`) are detected. A player thrown out of a fast car or jumping from an aircraft no longer gets points.
- **Trap events** (`trap`): list in `Config.TrapEvents`. Take a name out when you add a resource that uses it.
- **Screenshot with a detection** through rsg-screenshot, shown in the Anti-cheat tab of rsg-admin with the player's past detections. It shows the player's screen, so mention it in your server rules. A cheat can block or fake it.

## License
Copyright (C) 2026 RexShack. Released under the [GNU General Public License v3.0](LICENSE) (GPLv3).
