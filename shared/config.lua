Config = {}

Config.Enabled = true
Config.AutoDatabase = true -- create the table on start (sql/rsg-anticheat.sql stays available for a manual import)

-- Staff are never checked. They are allowed to noclip, god mode and teleport.
Config.ExemptAce = 'rsg.admin'
Config.ExemptModAce = 'rsg.mod'

-- Strikes. Every detection adds points (see Checks). Points fall away over time.
Config.Points = {
    Kick = 6,          -- at this many points the player is kicked
    Ban = 12,          -- at this many points the player is banned (needs rsg-admin; otherwise kicked)
    DecayPerMinute = 1,
    BanHours = 0,      -- 0 is permanent
}

-- Points for each check. 0 turns a check off. Big numbers ban at once (a clear exploit attempt).
Config.Checks = {
    explosion = 12,        -- explosion that no accident makes (grenade, rocket, invisible or stronger than normal)
    explosion_flood = 4,   -- more accident explosions in a minute than AccidentLimit
    thrown = 4,            -- threw or set off a bomb from ThrownWeapons without having the item
    fire = 3,              -- more fires in a minute than FireLimit
    ptfx = 2,              -- particle effect sent to others (used to crash or blind players)
    blocked_model = 12,    -- spawned a model from BlockedModels
    spawn_flood = 4,       -- too many entities created in a short time
    blocked_weapon = 12,   -- used a weapon from BlockedWeapons
    damage_override = 12,  -- damage value changed by the client
    damage_distance = 6,   -- hit someone from further away than MaxDamageDistance
    other_ped = 8,         -- gave or took weapons or cleared tasks of another player
    godmode = 4,           -- player is invincible
    damage_modifier = 6,   -- weapon damage multiplier above normal
    health = 3,            -- health above the maximum
    armour = 3,            -- armour above the maximum
    speed = 3,             -- moving faster than possible on foot or in a vehicle (teleports and noclip)
    fake_death = 4,        -- the client reported a death but the server sees the player alive (reported by rsg-core)
    ammo = 3,              -- reported by rsg-inventory: many more hits landed than ammo spent (infinite ammo)
}

Config.Interval = 2000 -- ms between player checks
Config.GraceSeconds = 8 -- no movement checks after login, respawn and teleports
Config.MaxHealth = 200
Config.MaxArmour = 100
Config.MinMoveDistance = 60.0 -- ignore movement below this many metres per check (jitter, lag)
Config.FootSpeed = 35.0       -- metres per second, flat distance (skydiving is fast)
Config.VehicleSpeed = 140.0   -- metres per second (about 500 km/h)
Config.MaxDamageDistance = 400.0
Config.MaxWeaponDamage = 250  -- damage a client may send when it overrides the default

-- Entities a client may create per minute before it counts as a flood.
Config.SpawnLimits = { vehicle = 8, ped = 25, object = 40 }
-- The game's own traffic and people, per player and minute. More are refused, without points.
Config.AmbientLimits = { vehicle = 240, ped = 300 }

-- Explosions, fires and particle effects sent by clients.
Config.BlockExplosions = true
Config.BlockFires = true
Config.BlockPtfx = true
-- Explosion types a client may still make (for example a grenade). Empty blocks all.
Config.AllowedExplosionTypes = {}
-- Thrown weapons players may use when they really have the item: explosion type = weapon. rsg-inventory counts them, and every
-- explosion costs one item. Without the item the throw, the explosion and its damage are refused and give `thrown` points.
-- To forbid sticky bombs again: empty this list and put WEAPON_STICKYBOMB in BlockedWeapons.
Config.ThrownWeapons = { [2] = 'WEAPON_STICKYBOMB' }
-- Explosion types that belong to a harmless weapon a player may own: explosion type = item, and how many a minute. 22 is a signal flare.
-- Without the item, or above the limit, the flare is refused and gives `thrown` points.
Config.ItemExplosions = { [22] = { item = 'weapon_flaregun', perMinute = 6 } }
-- Explosion types that happen by accident: car, plane, petrol pump, bike, steam, flame, water hydrant, gas canister, boat, ship, truck,
-- canister, barrel, propane, burning gas, tanker, gas tank and fire extinguisher (24). A player's game may report AccidentLimit of them in a minute.
Config.AccidentExplosions = { 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 23, 24, 27, 28, 30, 31, 34 }
Config.AccidentLimit = 10
Config.FireLimit = 30 -- fires a player's game may report in a minute (burning wrecks, petrol)

-- Model names that nobody may spawn. Add your own.
Config.BlockedModels = {
    'jet', 'lazer', 'hydra', 'savage', 'buzzard', 'buzzard2', 'valkyrie', 'cargobob', 'cargobob2', 'cargobob3', 'cargobob4', 'annihilator', 'akula', 'hunter',
    'rhino', 'khanjali', 'apc', 'insurgent', 'insurgent2', 'barrage', 'chernobog', 'thruster', 'oppressor', 'oppressor2', 'tula', 'bombushka', 'molotok', 'starling',
    'cuban800', 'titan', 'vigilante', 'deluxo', 'scarab', 'minitank', 'dune3',
    'prop_gascyl_01a', 'prop_gas_pump_1d', 'prop_beach_fire', 'prop_air_bigradar',
    's_m_y_swat_01', 's_m_m_movalien_01', 'u_m_y_zombie_01', 'a_c_chop', 'a_c_mtlion', 'a_c_rottweiler', 'a_c_shepherd',
}

-- A resource that needs a blocked model may ask for one with the PermitModel export: one player, one entity, one place, for a few
-- seconds. Only these resources, and only these models. Everything else in BlockedModels stays forbidden, also for them.
Config.ModelPermits = {
    ['rsg-hunting'] = { 'a_c_mtlion' },
}

-- Weapon names nobody may use (items for these are not in the framework).
Config.BlockedWeapons = {
    'WEAPON_RAILGUN', 'WEAPON_RPG', 'WEAPON_HOMINGLAUNCHER', 'WEAPON_GRENADELAUNCHER', 'WEAPON_MINIGUN', 'WEAPON_COMPACTLAUNCHER', 'WEAPON_EMPLAUNCHER',
    'WEAPON_PROXMINE', 'WEAPON_PIPEBOMB', 'WEAPON_RAYPISTOL', 'WEAPON_RAYCARBINE', 'WEAPON_RAYMINIGUN', 'WEAPON_FIREWORK',
}

-- Logging
Config.LogDetections = true -- Discord channel 'anticheat'
Config.LogDatabaseDays = 30
Config.WebhookCooldown = 30 -- seconds between Discord messages for the same player and check
Config.LogCooldown = 5      -- seconds between database rows for the same player and check
