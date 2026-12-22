# rsg-anticheat
Server-side anti-cheat for the RSG FiveM framework (GTA V Enhanced). It reads the server's own view of every player and blocks events a normal client never sends, so there is nothing on the client for a cheater to remove.

## What it checks
- **Blocked events**: explosions, fires and particle effects made by clients; weapon, task and weapon-removal events aimed at other players; blocked weapons and projectiles; damage values changed by the client; hits from too far away.
- **Spawning**: blocked models (jets, tanks, animals, zombies and so on) and floods of vehicles, peds and objects.
- **Player state** (every 2 seconds): god mode, weapon damage multiplier, health and armour above the maximum, and impossible movement (teleport, noclip, speed hacks).
- **Strikes**: each detection adds points, points fade over time. At the kick limit the player is kicked, at the ban limit banned through rsg-admin (kicked if rsg-admin is not running).
- Staff (`rsg.admin` and `rsg.mod`) are never checked. Players get a short grace period after login, respawn and staff teleports.
- Other resources can report exploit attempts with `exports['rsg-anticheat']:Flag(src, check, details, weight)`.

## Install
1. Put `rsg-anticheat` in `resources` and add `ensure rsg-anticheat` after `rsg-admin` in server.cfg. The table is created automatically; `sql/rsg-anticheat.sql` can be imported by hand.
2. Check `shared/config.lua` (points, speed limits, blocked models and weapons) before going live. Watch the Discord log for a few days and raise limits if honest players are flagged.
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
