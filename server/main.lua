-- Server-side anti-cheat. Nothing here trusts the client: every check reads the server's own view of the player.
local core = exports['rsg-core']
local players = {}  -- [src] = { points, at, grace, x, y, bucket, t, logAt = {}, hookAt = {}, spawns = {} }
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

local function state(src)
    local p = players[src]
    if not p then
        p = { points = 0, at = os.time(), grace = os.time() + Config.GraceSeconds, logAt = {}, hookAt = {}, spawns = {} }
        players[src] = p
    end
    return p
end

local function exempt(src)
    if not src or src <= 0 then return true end
    return IsPlayerAceAllowed(src, Config.ExemptAce) or IsPlayerAceAllowed(src, Config.ExemptModAce)
end

local function license(src) return GetPlayerIdentifierByType(src, 'license2') or GetPlayerIdentifierByType(src, 'license') or '' end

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

local function record(src, p, check, details, action)
    if not Config.LogDetections then return end
    local now = os.time()
    if action == 'flag' and (p.logAt[check] or 0) + Config.LogCooldown > now then return end
    p.logAt[check] = now
    local name = GetPlayerName(src) or '?'
    MySQL.insert('INSERT INTO rsg_anticheat_log (name, license, check_name, details, points, action, created) VALUES (?, ?, ?, ?, ?, ?, ?)',
        { name:sub(1, 100), license(src):sub(1, 80), check, tostring(details or ''):sub(1, 255), math.floor(p.points * 10) / 10, action, now })
    if action == 'flag' and (p.hookAt[check] or 0) + Config.WebhookCooldown > now then return end
    p.hookAt[check] = now
    core:Log('anticheat', action, {
        src = src, title = action == 'ban' and 'Anti-cheat ban' or action == 'kick' and 'Anti-cheat kick' or 'Anti-cheat detection',
        level = action == 'flag' and 'warn' or 'alert',
        fields = { { name = 'Check', value = check }, { name = 'Details', value = tostring(details or '-'):sub(1, 200), inline = false },
            { name = 'Points', value = tostring(math.floor(p.points * 10) / 10) } },
    })
end

-- Adds points for a detection. Other resources can call this for exploit attempts they see (Flag export).
local function flag(src, check, details, weight)
    if not Config.Enabled or not ready then return end
    src = tonumber(src)
    if not src or not GetPlayerName(src) or exempt(src) then return end
    weight = weight or Config.Checks[check]
    if not weight or weight <= 0 then return end
    local p = state(src)
    decay(p)
    p.points = p.points + weight
    stats.detections = stats.detections + 1
    local limitBan, limitKick = Config.Points.Ban, Config.Points.Kick
    if p.points >= limitBan then
        record(src, p, check, details, 'ban')
        stats.bans = stats.bans + 1
        local reason = ('anti-cheat: %s (%s)'):format(check, tostring(details or ''):sub(1, 120))
        local ok = GetResourceState('rsg-admin') == 'started' and exports['rsg-admin']:BanPlayer(src, reason, Config.Points.BanHours, 'rsg-anticheat')
        if not ok then DropPlayer(src, L('ac_kick')) end
    elseif p.points >= limitKick then
        record(src, p, check, details, 'kick')
        stats.kicks = stats.kicks + 1
        DropPlayer(src, L('ac_kick'))
    else
        record(src, p, check, details, 'flag')
    end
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

-- ===== Player checks, every Config.Interval =====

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
    if p.x and p.bucket == bucket and now >= p.grace then
        local dt = (t - p.t) / 1000
        local dx, dy = c.x - p.x, c.y - p.y
        local dist = math.sqrt(dx * dx + dy * dy)
        if dt > 0 and dist >= Config.MinMoveDistance then
            local limit = GetVehiclePedIsIn(ped, false) ~= 0 and Config.VehicleSpeed or Config.FootSpeed
            local speed = dist / dt
            if speed > limit and not dead then flag(src, 'speed', ('%dm in %.1fs'):format(dist, dt)) end
        end
    end
    p.x, p.y, p.bucket, p.t = c.x, c.y, bucket, t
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
AddEventHandler('rsg-core:server:playerUnloaded', function(src) players[src], permits[src] = nil, nil end)
AddEventHandler('playerDropped', function() players[source], permits[source] = nil, nil end)

-- ===== Database =====

MySQL.ready(function()
    if Config.AutoDatabase then
        MySQL.query.await([[CREATE TABLE IF NOT EXISTS rsg_anticheat_log (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, name VARCHAR(100) NOT NULL,
            license VARCHAR(80) NOT NULL, check_name VARCHAR(40) NOT NULL, details VARCHAR(255) NOT NULL, points DECIMAL(6,1) NOT NULL, action VARCHAR(10) NOT NULL,
            created INT UNSIGNED NOT NULL, KEY created (created), KEY license (license))]])
    end
    MySQL.update('DELETE FROM rsg_anticheat_log WHERE created < ?', { os.time() - Config.LogDatabaseDays * 86400 })
    ready = true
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
    if p then p.points = 0 end
    return p ~= nil
end)
exports('GetLog', function(limit, offset)
    limit, offset = math.max(1, math.min(100, math.tointeger(limit) or 25)), math.max(0, math.tointeger(offset) or 0)
    return MySQL.query.await('SELECT name, check_name, details, points, action, created FROM rsg_anticheat_log ORDER BY id DESC LIMIT ? OFFSET ?', { limit, offset }) or {}
end)
exports('GetStats', function()
    local day = MySQL.single.await("SELECT COUNT(*) AS n, COALESCE(SUM(action = 'kick'), 0) AS kicks, COALESCE(SUM(action = 'ban'), 0) AS bans FROM rsg_anticheat_log WHERE created >= ?", { os.time() - 86400 })
    return { detections = tonumber(day and day.n) or 0, kicks = tonumber(day and day.kicks) or 0, bans = tonumber(day and day.bans) or 0, enabled = Config.Enabled }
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
