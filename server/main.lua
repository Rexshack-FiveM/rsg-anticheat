-- Server-side anti-cheat. Nothing here trusts the client: every check reads the server's own view of the player.
local core = exports['rsg-core']
-- [src] = { points, at, kicks, kickedAt, license, loaded, grace, x, y, z, bucket, t, vehAt, fly, held, removing, logAt = {}, hookAt = {}, spawns = {} }
local players = {}
local blockedModels, blockedWeapons = {}, {}
local ready = false
local stats = { detections = 0, kicks = 0, bans = 0 }

for _, name in ipairs(Config.BlockedModels) do blockedModels[GetHashKey(name)] = name end
-- Weapon hashes arrive signed in one event and unsigned in another, so they are compared as unsigned numbers.
local function weaponKey(hash) return (math.tointeger(hash) or 0) & 0xFFFFFFFF end
for _, name in ipairs(Config.BlockedWeapons) do blockedWeapons[weaponKey(GetHashKey(name))] = name end
local thrownWeapons = {}
for _, name in pairs(Config.ThrownWeapons) do thrownWeapons[weaponKey(GetHashKey(name))] = name end
local explosionAllowed, explosionAccident = {}, {}
for _, t in ipairs(Config.AllowedExplosionTypes) do explosionAllowed[t] = true end
for _, t in ipairs(Config.AccidentExplosions) do explosionAccident[t] = true end
local KINDS = { [1] = 'ped', [2] = 'vehicle', [3] = 'object' }

-- Blocked models a trusted resource asked for: permits[src] = { { hash, coords, radius, till } }. Each one is good for one entity.
local permits, mayPermit = {}, {}
for res, names in pairs(Config.ModelPermits or {}) do
    mayPermit[res] = {}
    for _, name in ipairs(names) do mayPermit[res][GetHashKey(name)] = true end
end

-- Returns 'ok' and uses the permit up, 'far' when it was given for another place, or nil when there is none.
local function usePermit(src, entity)
    local list, now, found = permits[src], os.time(), nil
    for i = #(list or {}), 1, -1 do
        local p = list[i]
        if now > p.till then table.remove(list, i)
        elseif p.hash == GetEntityModel(entity) then
            local c = GetEntityCoords(entity)
            local dx, dy = c.x - p.coords.x, c.y - p.coords.y
            if dx * dx + dy * dy <= p.radius * p.radius then table.remove(list, i) return 'ok' end
            found = 'far'
        end
    end
    return found
end

local function license(src) return GetPlayerIdentifierByType(src, 'license2') or GetPlayerIdentifierByType(src, 'license') or '' end

-- Strikes and kicks are kept in the database, so leaving and coming back does not wipe them.
local function load(src, p)
    if p.loading or not ready then return end
    p.loading = true
    if p.license == '' then return end
    MySQL.single('SELECT points, kicks, kicked, updated FROM rsg_anticheat_strikes WHERE license = ?', { p.license }, function(row)
        if players[src] ~= p then return end
        local now = os.time()
        if row then
            p.points = p.points + math.max(0, (tonumber(row.points) or 0) - (now - row.updated) / 60 * Config.Points.DecayPerMinute)
            if now - row.kicked < Config.Points.KickDays * 86400 then p.kicks, p.kickedAt = p.kicks + row.kicks, math.max(p.kickedAt, row.kicked) end
        end
        p.loaded = true
    end)
end

local function save(p)
    if not p.loaded then return end
    p.savedAt = os.time()
    MySQL.update('INSERT INTO rsg_anticheat_strikes (license, points, kicks, kicked, updated) VALUES (?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE points = VALUES(points), kicks = VALUES(kicks), kicked = VALUES(kicked), updated = VALUES(updated)',
        { p.license, math.floor(p.points * 10) / 10, p.kicks, p.kickedAt, p.savedAt })
end

local function state(src)
    local p = players[src]
    if not p then
        p = { points = 0, at = os.time(), kicks = 0, kickedAt = 0, license = license(src), grace = os.time() + Config.GraceSeconds, logAt = {}, hookAt = {}, spawns = {} }
        players[src] = p
    end
    load(src, p)
    return p
end

local function exempt(src)
    if not src or src <= 0 then return true end
    return IsPlayerAceAllowed(src, Config.ExemptAce) or IsPlayerAceAllowed(src, Config.ExemptModAce)
end

local function decay(p)
    local now = os.time()
    p.points = math.max(0, p.points - (now - p.at) / 60 * Config.Points.DecayPerMinute)
    p.at = now
end

-- Gives a player time before the movement checks run again (teleports, respawns).
local function grace(src, seconds)
    if not GetPlayerName(src) then return end
    local p = state(src)
    p.grace = math.max(p.grace, os.time() + (tonumber(seconds) or Config.GraceSeconds))
    p.x = nil -- forget the last position
end

-- Asks rsg-screenshot for a picture of the player's screen and keeps it with the detection. Calls done() when that is over, also when it failed.
local function shoot(src, p, id, action, done)
    local S, now = Config.Screenshots, os.time()
    if not S.Enabled or not id or players[src] ~= p or GetResourceState('rsg-screenshot') ~= 'started' then return done() end
    if action == 'flag' and (p.shotAt or 0) + S.Cooldown > now then return done() end
    p.shotAt = now
    local ok = pcall(function()
        exports['rsg-screenshot']:RequestClientScreenshot(src, { encoding = 'jpg', quality = S.Quality, maxWidth = S.MaxWidth, maxHeight = S.MaxWidth }, function(data)
            -- The picture comes from the player's own game, so only a plain picture of a normal size is kept.
            if type(data) == 'string' and #data <= S.MaxKB * 1024 and data:match('^data:image/%a+;base64,[%w+/]+=*$') then
                MySQL.insert('INSERT INTO rsg_anticheat_shots (log_id, picture, created) VALUES (?, ?, ?)', { id, data, now })
            end
            done()
        end)
    end)
    if not ok then done() end
end

local TITLES = { ban = 'Anti-cheat ban', kick = 'Anti-cheat kick', would_ban = 'Anti-cheat: would have banned (log only)', would_kick = 'Anti-cheat: would have kicked (log only)' }

-- Writes a detection to the database and Discord. done() is called once the picture is in, for a player who is about to be removed.
local function record(src, p, check, details, action, done)
    done = done or function() end
    if not Config.LogDetections then return done() end
    local now = os.time()
    if action == 'flag' and (p.logAt[check] or 0) + Config.LogCooldown > now then return end
    p.logAt[check] = now
    local name, points = GetPlayerName(src) or '?', math.floor(p.points * 10) / 10
    MySQL.insert('INSERT INTO rsg_anticheat_log (name, license, check_name, details, points, action, created) VALUES (?, ?, ?, ?, ?, ?, ?)',
        { name:sub(1, 100), p.license:sub(1, 80), check, tostring(details or ''):sub(1, 255), points, action, now },
        function(id) shoot(src, p, id, action, done) end)
    if action == 'flag' and (p.hookAt[check] or 0) + Config.WebhookCooldown > now then return end
    p.hookAt[check] = now
    core:Log('anticheat', action, {
        src = src, title = TITLES[action] or 'Anti-cheat detection',
        level = (action == 'ban' or action == 'kick') and 'alert' or 'warn',
        fields = { { name = 'Check', value = check }, { name = 'Details', value = tostring(details or '-'):sub(1, 200), inline = false },
            { name = 'Points', value = tostring(points) } },
    })
end

-- Carries out a kick or ban that flag() decided on. Runs once, whoever calls first: the picture, the time limit or the player leaving.
-- left: the player is leaving by themselves, so only a ban still has to be written.
local function remove(src, p, left)
    local r = p.removing
    if not r or r.done or (players[src] ~= p and not left) then return end
    r.done = true
    if r.ban then
        local ok = GetResourceState('rsg-admin') == 'started' and exports['rsg-admin']:BanPlayer(src, r.reason, Config.Points.BanHours, 'rsg-anticheat')
        if ok then return end -- rsg-admin has removed the player
        if players[src] ~= p then return end -- left in the meantime; the server ID may belong to someone else now
    end
    DropPlayer(src, L('ac_kick'))
end

-- Adds points for a detection. Other resources can call this for exploit attempts they see (Flag export).
local function flag(src, check, details, weight)
    if not Config.Enabled or not ready then return end
    src = tonumber(src)
    if not src or not GetPlayerName(src) or exempt(src) then return end
    weight = weight or Config.Checks[check]
    if not weight or weight <= 0 then return end
    local p = state(src)
    if p.removing then return end -- already on the way out: one cheater, one kick or ban
    decay(p)
    p.points = p.points + weight
    stats.detections = stats.detections + 1
    local P, now = Config.Points, os.time()
    local kick = p.points >= P.Kick
    if p.kickedAt > 0 and now - p.kickedAt >= P.KickDays * 86400 then p.kicks = 0 end
    -- Somebody who keeps coming back after a kick is banned, even when the points had time to fade.
    local ban = p.points >= P.Ban or (kick and P.KicksToBan > 0 and p.kicks + 1 >= P.KicksToBan)
    if Config.LogOnly then
        if ban then
            record(src, p, check, details, 'would_ban')
            p.points, p.wouldKick = 0, nil -- counts again from the start, as after a ban
        elseif kick and not p.wouldKick then
            p.wouldKick = true
            record(src, p, check, details, 'would_kick')
        else
            if not kick then p.wouldKick = nil end
            record(src, p, check, details, 'flag')
        end
        if (p.savedAt or 0) + Config.LogCooldown <= now then save(p) end
        return
    end
    if not kick then
        record(src, p, check, details, 'flag')
        if (p.savedAt or 0) + Config.LogCooldown <= now then save(p) end
        return
    end
    p.removing = { ban = ban, reason = ('anti-cheat: %s (%s)'):format(check, tostring(details or ''):sub(1, 120)) }
    if ban then stats.bans = stats.bans + 1 else stats.kicks = stats.kicks + 1 end
    -- The player gets this long at most while the picture is taken. Everything the event filters refuse stays refused.
    if Config.Screenshots.Enabled then SetTimeout(Config.Screenshots.WaitSeconds * 1000, function() remove(src, p) end) end
    record(src, p, check, details, ban and 'ban' or 'kick', function() remove(src, p) end)
    if ban then p.points, p.kicks, p.kickedAt = 0, 0, 0 -- after an unban they start clean
    else p.points, p.kicks, p.kickedAt = math.min(p.points, P.Kick - 1), p.kicks + 1, now end
    save(p)
end

-- Counts something a player's game did in the current minute. Returns the count.
local function perMinute(src, kind)
    local p, now = state(src), os.time()
    local s = p.spawns[kind]
    if not s or now - s.start >= 60 then s = { start = now, n = 0 } p.spawns[kind] = s end
    s.n = s.n + 1
    return s.n
end

-- Asks rsg-inventory about a thrown weapon. False when it is not running or does not know them (before 2.9.0).
local function inventory(name, ...)
    if GetResourceState('rsg-inventory') ~= 'started' then return false end
    local args = { ... }
    local ok, res = pcall(function() return exports['rsg-inventory'][name](nil, table.unpack(args)) end)
    return ok and res == true
end

-- ===== Event filtering: things a normal client never sends =====

AddEventHandler('explosionEvent', function(sender, ev)
    if not Config.Enabled or not Config.BlockExplosions then return end
    sender = tonumber(sender)
    if exempt(sender) or explosionAllowed[ev and ev.explosionType] then return end
    -- A bomb the player really had and threw. rsg-inventory takes one off for every explosion.
    if ev and Config.ThrownWeapons[ev.explosionType] and not ev.isInvisible and (tonumber(ev.damageScale) or 0) <= 1.0 then
        if inventory('UseThrown', sender, ev.explosionType, ev.posX, ev.posY, ev.posZ) then return end
        CancelEvent()
        return flag(sender, 'thrown', 'explosion without ' .. Config.ThrownWeapons[ev.explosionType])
    end
    -- A signal flare from a flare gun the player owns.
    local own = ev and Config.ItemExplosions[ev.explosionType]
    if own and not ev.isInvisible and (tonumber(ev.damageScale) or 0) <= 1.0 then
        local ok, count = pcall(function() return exports['rsg-inventory']:GetItemCount(sender, own.item) end)
        local n = perMinute(sender, 'explosion' .. ev.explosionType)
        if ok and (tonumber(count) or 0) > 0 and n <= own.perMinute then return end
        CancelEvent()
        return flag(sender, 'thrown', ('explosion type %s, %d in a minute, %s'):format(ev.explosionType, n, own.item))
    end
    -- A crashed car or a shot petrol pump: the game of the player closest to it reports the explosion, so one is not a cheat.
    if ev and explosionAccident[ev.explosionType] and not ev.isInvisible and (tonumber(ev.damageScale) or 0) <= 1.0 then
        local n = perMinute(sender, 'explosion')
        if n <= Config.AccidentLimit then return end
        CancelEvent()
        return flag(sender, 'explosion_flood', ('type %s, %d in a minute'):format(ev.explosionType, n))
    end
    CancelEvent()
    flag(sender, 'explosion', 'type ' .. tostring(ev and ev.explosionType))
end)

AddEventHandler('fireEvent', function(sender)
    if not Config.Enabled or not Config.BlockFires then return end
    sender = tonumber(sender)
    if exempt(sender) then return end
    local n = perMinute(sender, 'fire')
    if n <= Config.FireLimit then return end -- wrecks and petrol burn without anybody cheating
    CancelEvent()
    flag(sender, 'fire', ('%d fires in a minute'):format(n))
end)

AddEventHandler('ptFxEvent', function(sender)
    if not Config.Enabled or not Config.BlockPtfx then return end
    sender = tonumber(sender)
    if exempt(sender) then return end
    CancelEvent()
    flag(sender, 'ptfx', 'particle effect')
end)

-- True when the ped (network id) is another player's ped. Peds the client owns (a taxi driver, for example) are fine.
local function otherPlayerPed(sender, netId)
    if not netId or netId == 0 then return false end
    local ent = NetworkGetEntityFromNetworkId(netId)
    if not ent or ent == 0 or not DoesEntityExist(ent) then return false end
    return IsPedAPlayer(ent) and ent ~= GetPlayerPed(sender)
end

local function pedEvent(name, field)
    AddEventHandler(name, function(sender, data)
        sender = tonumber(sender)
        if not Config.Enabled or exempt(sender) then return end
        if otherPlayerPed(sender, data and data[field]) then
            CancelEvent()
            flag(sender, 'other_ped', name)
        end
    end)
end
pedEvent('giveWeaponEvent', 'pedId')
pedEvent('removeWeaponEvent', 'pedId')
pedEvent('removeAllWeaponsEvent', 'pedId')
pedEvent('clearPedTasksEvent', 'pedId')

AddEventHandler('weaponDamageEvent', function(sender, data)
    sender = tonumber(sender)
    if not Config.Enabled or exempt(sender) or type(data) ~= 'table' then return end
    local weapon = blockedWeapons[weaponKey(data.weaponType)]
    if weapon then
        CancelEvent()
        return flag(sender, 'blocked_weapon', weapon)
    end
    weapon = thrownWeapons[weaponKey(data.weaponType)]
    if weapon then
        -- The damage and the distance of a blast say nothing: it is stronger than a bullet and can be set off from far away.
        if inventory('HasThrown', sender, weapon) then return end
        CancelEvent()
        return flag(sender, 'thrown', 'damage with ' .. weapon, Config.Checks.thrown / 2) -- one blast can hit several people
    end
    if data.overrideDefaultDamage and (tonumber(data.weaponDamage) or 0) > Config.MaxWeaponDamage then
        CancelEvent()
        return flag(sender, 'damage_override', 'damage ' .. tostring(data.weaponDamage))
    end
    if data.hitGlobalId and data.hitGlobalId ~= 0 then
        local victim = NetworkGetEntityFromNetworkId(data.hitGlobalId)
        local mine = GetPlayerPed(sender)
        if victim and victim ~= 0 and mine ~= 0 and DoesEntityExist(victim) then
            local a, b = GetEntityCoords(mine), GetEntityCoords(victim)
            local dist = #(a - b)
            if dist > Config.MaxDamageDistance then
                CancelEvent()
                flag(sender, 'damage_distance', ('%dm'):format(dist))
            end
        end
    end
end)

AddEventHandler('startProjectileEvent', function(sender, data)
    sender = tonumber(sender)
    if not Config.Enabled or exempt(sender) or type(data) ~= 'table' then return end
    local weapon = blockedWeapons[weaponKey(data.weaponHash)]
    if weapon then
        CancelEvent()
        return flag(sender, 'blocked_weapon', weapon)
    end
    weapon = thrownWeapons[weaponKey(data.weaponHash)]
    if weapon and not inventory('HasThrown', sender, weapon) then
        CancelEvent()
        flag(sender, 'thrown', 'threw ' .. weapon)
    end
end)

AddEventHandler('entityCreating', function(entity)
    if not Config.Enabled or not entity or entity == 0 then return end
    local owner = NetworkGetEntityOwner(entity)
    if not owner or owner <= 0 or exempt(owner) then return end -- server created entities have no player owner
    local name = blockedModels[GetEntityModel(entity)]
    local kind = KINDS[GetEntityType(entity)]
    -- Traffic, parked cars and people of the game itself are made by the game of a nearby player. They never give points; too many
    -- of them, or a blocked model among them, is only refused, as a cheater could pretend that a spawned car is one of them.
    local population = GetEntityPopulationType(entity)
    if population >= 1 and population <= 5 then
        local limit = kind and Config.AmbientLimits[kind]
        if name or (limit and perMinute(owner, 'ambient_' .. kind) > limit) then CancelEvent() end
        return
    end
    if name then
        local permit = usePermit(owner, entity)
        if permit ~= 'ok' then
            CancelEvent()
            if permit then return end -- asked for by a script but made elsewhere: refused, without points
            return flag(owner, 'blocked_model', name)
        end
    end
    local limit = kind and Config.SpawnLimits[kind]
    if not limit then return end
    local n = perMinute(owner, kind)
    if n > limit then
        CancelEvent()
        flag(owner, 'spawn_flood', ('%s x%d in a minute'):format(kind, n))
    end
end)

-- Trap events: names that cheat menus try and nothing in this framework uses. Only a cheat fires them.
for _, name in ipairs(Config.TrapEvents) do
    RegisterNetEvent(name, function()
        local src = tonumber(source)
        if src and src > 0 then flag(src, 'trap', name) end
    end)
end

-- ===== Player checks, every Config.Interval =====

local watched = {}
for _, list in ipairs({ Config.WatchedWeapons, Config.BlockedWeapons }) do
    for _, name in ipairs(list) do watched[weaponKey(GetHashKey(name))] = name end
end

-- A weapon in the hand that is not an item of the player. Nothing else in the framework gives one, except the shooting range.
local function checkWeapon(src, p, ped, dead)
    local key = weaponKey(GetSelectedPedWeapon(ped))
    local name = watched[key]
    if not name or dead or GetResourceState('rsg-inventory') ~= 'started' then p.held = nil return end
    if GetResourceState('rsg-range') == 'started' and exports['rsg-range']:IsShooting(src) then p.held = nil return end
    local inventory = exports['rsg-inventory']
    local function same(item)
        local def = item and inventory:Items(item)
        return def and def.weapon and type(def.weapon.hash) == 'string' and weaponKey(GetHashKey(def.weapon.hash)) == key
    end
    local current = inventory:GetCurrentWeapon(src)
    if current and same(current.name) then p.held = nil return end
    local items = inventory:GetInventoryItems(src)
    if not items then p.held = nil return end
    for _, it in pairs(items) do if same(it.name) then p.held = nil return end end
    -- Several checks in a row, as a weapon that was just dropped or taken away may still be on its way out of the hand.
    p.held = p.held and p.held.key == key and p.held or { key = key, n = 0 }
    p.held.n = p.held.n + 1
    if p.held.n < Config.WeaponChecks then return end
    p.held = nil
    if not Config.LogOnly then RemoveAllPedWeapons(ped, true) end
    flag(src, 'spawned_weapon', name)
end

local function vehicleNear(c, bucket)
    for _, veh in ipairs(GetAllVehicles()) do
        if GetEntityRoutingBucket(veh) == bucket then
            local v = GetEntityCoords(veh)
            local dx, dy, dz = v.x - c.x, v.y - c.y, v.z - c.z
            if dx * dx + dy * dy + dz * dz < 400.0 then return true end
        end
    end
    return false
end

-- Slow noclip: gliding faster than anybody runs, or going straight up, for several checks in a row and on foot.
local function checkNoclip(src, p, ped, c, m)
    local N = Config.Noclip
    if N.Checks <= 0 or not m or m.dead or m.vehicle then p.fly = 0 return end
    local climb = m.dz / m.dt
    if not ((m.speed > N.FootSpeed and climb > -2.0) or climb > N.RiseSpeed) then p.fly = 0 return end -- falling and parachutes go down
    -- Carried by something: attached, or standing on a boat, lorry or train.
    if GetEntityAttachedTo(ped) ~= 0 or vehicleNear(c, p.bucket) then p.fly = 0 return end
    p.fly = (p.fly or 0) + 1
    if p.fly < N.Checks then return end
    p.fly = 0
    flag(src, 'noclip', ('%.0f m/s along, %.0f m/s up'):format(m.speed, climb))
end

local told = {}
-- Runs one check on its own, so that a problem in it does not stop the others. Each problem is printed once.
local function attempt(name, fn, ...)
    if (Config.Checks[name] or 0) <= 0 then return end
    local ok, err = pcall(fn, ...)
    if not ok and not told[name] then
        told[name] = true
        print(('[rsg-anticheat] check %s does not work: %s'):format(name, tostring(err)))
    end
end

local function check(src)
    local p = state(src)
    local ped = GetPlayerPed(src)
    local dead = core:IsDead(src) -- nil: no character yet, as on the character screen, where the ped is frozen and moved about
    if not ped or ped == 0 or dead == nil then p.x = nil return end
    decay(p)
    local now = os.time()

    if GetPlayerInvincible(src) then flag(src, 'godmode', 'invincible') end
    local dmg = GetPlayerWeaponDamageModifier(src)
    if dmg and dmg > 1.01 then flag(src, 'damage_modifier', ('x%.1f'):format(dmg)) end
    local health = GetEntityHealth(ped)
    if health > Config.MaxHealth then flag(src, 'health', tostring(health)) end
    local armour = GetPedArmour(ped)
    if armour > Config.MaxArmour then flag(src, 'armour', tostring(armour)) end

    -- Movement: flat distance since the last check. A teleport or noclip is a very high speed.
    local c = GetEntityCoords(ped)
    local bucket = GetPlayerRoutingBucket(src)
    local t = GetGameTimer()
    local inVehicle, move = GetVehiclePedIsIn(ped, false) ~= 0, nil
    if inVehicle then p.vehAt = now end
    -- Thrown out of a crashing car or jumped from an aircraft: still as fast as the vehicle was.
    local vehicle = inVehicle or now - (p.vehAt or 0) <= Config.ExitSeconds
    if p.x and p.bucket == bucket and now >= p.grace then
        local dt = (t - p.t) / 1000
        local dx, dy = c.x - p.x, c.y - p.y
        local dist = math.sqrt(dx * dx + dy * dy)
        if vehicle and dt > 0 and (c.z - p.z) / dt < -5.0 then p.vehAt = now end -- still falling from it
        if dt > 0 then move = { speed = dist / dt, dz = c.z - p.z, dt = dt, vehicle = vehicle, dead = dead } end
        if dt > 0 and dist >= Config.MinMoveDistance then
            local limit = vehicle and Config.VehicleSpeed or Config.FootSpeed
            local speed = dist / dt
            if speed > limit and not dead then flag(src, 'speed', ('%dm in %.1fs'):format(dist, dt)) end
        end
    end
    p.x, p.y, p.z, p.bucket, p.t = c.x, c.y, c.z, bucket, t
    attempt('noclip', checkNoclip, src, p, ped, c, move)
    attempt('spawned_weapon', checkWeapon, src, p, ped, dead)
end

CreateThread(function()
    while true do
        Wait(Config.Interval)
        if Config.Enabled and ready then
            for _, id in ipairs(GetPlayers()) do
                local src = tonumber(id)
                if src and not exempt(src) then
                    local ok, err = pcall(check, src)
                    if not ok then print(('[rsg-anticheat] check failed: %s'):format(tostring(err))) end
                end
            end
        end
    end
end)

AddEventHandler('rsg-core:server:playerLoaded', function(src) grace(src, Config.GraceSeconds + 10) end)
-- Respawns and spawns move the player by themselves. These are server-only events raised by rsg-core after it has
-- checked the request. Do not listen to the net events 'rsg-core:server:spawned' and 'rsg-core:server:respawn' here:
-- any client can fire those, which would give a cheater endless grace from the movement check.
AddEventHandler('rsg-core:server:playerSpawned', function(src) grace(src, Config.GraceSeconds) end)
AddEventHandler('rsg-core:server:respawned', function(src) grace(src, Config.GraceSeconds) end)
AddEventHandler('rsg-core:server:playerUnloaded', function(src)
    permits[src] = nil
    local p = players[src]
    if p then p.x, p.held, p.fly = nil, nil, 0 end -- the strikes belong to the player, not to the character
end)
-- Enhanced gives a server ID to the next player, so nothing may be left behind.
AddEventHandler('playerJoining', function() players[source], permits[source] = nil, nil end)
AddEventHandler('playerDropped', function()
    local src = source
    local p = players[src]
    players[src], permits[src] = nil, nil
    if not p then return end
    if p.points > 0 and not p.removing then decay(p) save(p) end
    if p.removing and p.removing.ban then remove(src, p, true) end -- left before the picture came in: banned all the same
end)

-- ===== Database =====

MySQL.ready(function()
    if Config.AutoDatabase then
        MySQL.query.await([[CREATE TABLE IF NOT EXISTS rsg_anticheat_log (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, name VARCHAR(100) NOT NULL,
            license VARCHAR(80) NOT NULL, check_name VARCHAR(40) NOT NULL, details VARCHAR(255) NOT NULL, points DECIMAL(6,1) NOT NULL, action VARCHAR(10) NOT NULL,
            created INT UNSIGNED NOT NULL, KEY created (created), KEY license (license))]])
        MySQL.query.await([[CREATE TABLE IF NOT EXISTS rsg_anticheat_strikes (license VARCHAR(80) NOT NULL PRIMARY KEY, points DECIMAL(6,1) NOT NULL, kicks INT UNSIGNED NOT NULL,
            kicked INT UNSIGNED NOT NULL, updated INT UNSIGNED NOT NULL)]])
        MySQL.query.await([[CREATE TABLE IF NOT EXISTS rsg_anticheat_shots (log_id INT UNSIGNED NOT NULL PRIMARY KEY, picture MEDIUMTEXT NOT NULL, created INT UNSIGNED NOT NULL,
            KEY created (created))]])
    end
    local now = os.time()
    MySQL.update('DELETE FROM rsg_anticheat_log WHERE created < ?', { now - Config.LogDatabaseDays * 86400 })
    MySQL.update('DELETE FROM rsg_anticheat_shots WHERE created < ?', { now - Config.Screenshots.KeepDays * 86400 })
    MySQL.update('DELETE FROM rsg_anticheat_strikes WHERE updated < ? AND kicked < ?', { now - 86400, now - Config.Points.KickDays * 86400 })
    ready = true
    if Config.LogOnly then print('[rsg-anticheat] log-only mode: nobody is kicked or banned. Set Config.LogOnly = false in shared/config.lua to turn that on.') end
end)

-- ===== Exports and commands =====

exports('Flag', function(src, check, details, weight) flag(src, tostring(check or 'custom'):sub(1, 40), details, tonumber(weight)) end)
exports('Grace', grace)
-- Lets one player's game make one entity of a blocked model near coords. True when it may be made (also when the model is not blocked).
exports('PermitModel', function(src, model, coords, radius, seconds)
    src = tonumber(src)
    if not src or not GetPlayerName(src) or type(model) ~= 'string' then return false end
    local hash = GetHashKey(model)
    if not blockedModels[hash] then return true end
    local allowed = mayPermit[GetInvokingResource() or '']
    if not allowed or not allowed[hash] or not coords then return false end
    permits[src] = permits[src] or {}
    if #permits[src] >= 5 then table.remove(permits[src], 1) end
    table.insert(permits[src], { hash = hash, coords = coords, radius = math.min(100.0, tonumber(radius) or 30.0), till = os.time() + math.min(60, tonumber(seconds) or 15) })
    return true
end)
exports('GetStrikes', function()
    local out = {}
    for src, p in pairs(players) do
        if GetPlayerName(src) then
            decay(p)
            if p.points >= 0.5 then out[#out + 1] = { id = src, name = GetPlayerName(src), points = math.floor(p.points * 10) / 10 } end
        end
    end
    table.sort(out, function(a, b) return a.points > b.points end)
    return out
end)
exports('ClearStrikes', function(src)
    local p = players[tonumber(src)]
    if p then p.points, p.kicks, p.kickedAt, p.wouldKick = 0, 0, 0, nil save(p) end
    return p ~= nil
end)
exports('GetLog', function(limit, offset)
    limit, offset = math.max(1, math.min(100, math.tointeger(limit) or 25)), math.max(0, math.tointeger(offset) or 0)
    return MySQL.query.await('SELECT id, name, check_name, details, points, action, created, EXISTS(SELECT 1 FROM rsg_anticheat_shots s WHERE s.log_id = l.id) AS shot FROM rsg_anticheat_log l ORDER BY id DESC LIMIT ? OFFSET ?', { limit, offset }) or {}
end)
-- Everything known about the player of one detection (id from GetLog), newest first: { name, rows }.
exports('GetPlayerLog', function(id)
    local who = MySQL.single.await('SELECT name, license FROM rsg_anticheat_log WHERE id = ?', { math.tointeger(id) or 0 })
    if not who then return nil end
    local rows = MySQL.query.await([[SELECT id, check_name, details, points, action, created, EXISTS(SELECT 1 FROM rsg_anticheat_shots s WHERE s.log_id = l.id) AS shot
        FROM rsg_anticheat_log l WHERE license = ? AND (license <> '' OR id = ?) ORDER BY id DESC LIMIT 100]], { who.license, math.tointeger(id) }) or {}
    return { name = who.name, rows = rows }
end)
-- The picture that was taken with a detection (data: URI), or nil.
exports('GetShot', function(id) return MySQL.scalar.await('SELECT picture FROM rsg_anticheat_shots WHERE log_id = ?', { math.tointeger(id) or 0 }) end)
exports('GetStats', function()
    local day = MySQL.single.await("SELECT COUNT(*) AS n, COALESCE(SUM(action = 'kick'), 0) AS kicks, COALESCE(SUM(action = 'ban'), 0) AS bans FROM rsg_anticheat_log WHERE created >= ?", { os.time() - 86400 })
    return { detections = tonumber(day and day.n) or 0, kicks = tonumber(day and day.kicks) or 0, bans = tonumber(day and day.bans) or 0, enabled = Config.Enabled, logOnly = Config.LogOnly }
end)

RegisterCommand('acstrikes', function(src)
    if src ~= 0 and not IsPlayerAceAllowed(src, Config.ExemptAce) then return end
    local list = exports[GetCurrentResourceName()]:GetStrikes()
    local lines = {}
    for _, s in ipairs(list) do lines[#lines + 1] = ('%s (%d): %.1f'):format(s.name, s.id, s.points) end
    local msg = #lines > 0 and table.concat(lines, ', ') or '-'
    if src == 0 then print('[rsg-anticheat] ' .. msg) else exports['rsg-core']:Notify(src, msg, 'info') end
end, false)

RegisterCommand('acclear', function(src, args)
    if src ~= 0 and not IsPlayerAceAllowed(src, Config.ExemptAce) then return end
    local id = tonumber(args[1])
    if id then exports[GetCurrentResourceName()]:ClearStrikes(id) end
end, false)
