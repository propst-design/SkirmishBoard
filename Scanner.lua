-- SkirmishBoard Scanner: stateless live nameplate + group scan, 30m range cascade,
-- secret-value-safe target & pile-on graph, and 1.5s anti-flicker grace cache.
local _, ns = ...

local issecret = ns.issecret
local readable = ns.readable
local Safe = ns.Safe
local SafeBool = ns.SafeBool
local SafeSame = ns.SafeSame
local ClassColor = ns.ClassColor

local Scanner = {}
ns.Scanner = Scanner

local PLATE_TOKENS = {}
for i = 1, 40 do PLATE_TOKENS[i] = "nameplate" .. i end

local PARTY_TOKENS = { "party1", "party2", "party3", "party4" }
local PARTY_TARGET_TOKENS = { "party1target", "party2target", "party3target", "party4target" }
local EXTRA_STATIC_TOKENS = { "target", "focus", "mouseover", "targettarget" }
local RAID_TOKENS = {}
local RAID_TARGET_TOKENS = {}
for i = 1, 40 do
    RAID_TOKENS[i] = "raid" .. i
    RAID_TARGET_TOKENS[i] = "raid" .. i .. "target"
end

-- Benchmark 30-yard items for C_Item.IsItemInRange (preloaded at login).
-- Keep hostile and friendly lists strictly separated so a friendly-only item never returns false on a hostile mob.
local HOSTILE_30_ITEMS  = { 21713, 835, 7734 }   -- Elune's Candle (30yd), Large Rope Net (30yd), Six Demon Bag (30yd)
local FRIENDLY_30_ITEMS = { 34191, 21713 }       -- Handful of Snowflakes (30yd), Elune's Candle (30yd)

local function PreloadRangeItems()
    local req = C_Item and C_Item.RequestLoadItemDataByID
    if type(req) ~= "function" then return end
    for i = 1, #HOSTILE_30_ITEMS do pcall(req, HOSTILE_30_ITEMS[i]) end
    for i = 1, #FRIENDLY_30_ITEMS do pcall(req, FRIENDLY_30_ITEMS[i]) end
end

local function ItemInRange(itemID, unit)
    local fn = (C_Item and C_Item.IsItemInRange) or IsItemInRange
    if type(fn) ~= "function" then return nil end
    local ok, res = pcall(fn, itemID, unit)
    if not ok or issecret(res) or res == nil then return nil end
    if type(res) == "boolean" then return res end
    if type(res) == "number" then return res == 1 end
    return nil
end

-- 4-tier range probe:
--   1) UnitDistanceSquared (exact yards in open world when available)
--   2) 30-yd benchmark item (when target range is ~25-35 yd)
--   3) CheckInteractDistance(unit, 1) (~28 yd, PLAYERS ONLY & out of combat — Inspect returns false on mobs!)
--   4) UnitInRange (~40 yd, friendly group units when range >= 36)
--   Fallback: if all probes are restricted/nil, allow the visible nameplate through
--   and flag `fallback = true` so the board never silently empties.
local function CheckRange(unit, maxRange, isHostile, isPlayer)
    if unit == "player" or SafeSame(unit, "player") == true then
        return true, false, "self"
    end

    -- Tier 1: exact squared distance (open world)
    if type(UnitDistanceSquared) == "function" then
        local ok, distSq, checked = pcall(UnitDistanceSquared, unit)
        if ok and readable(distSq) and type(distSq) == "number" then
            if checked == nil or (readable(checked) and checked) then
                return distSq <= (maxRange * maxRange), false, "distSq"
            end
        end
    end

    -- Tier 2: 30-yard item check (accurate around 30 yd)
    if maxRange >= 25 and maxRange <= 35 then
        local list = isHostile and HOSTILE_30_ITEMS or FRIENDLY_30_ITEMS
        for i = 1, #list do
            local r = ItemInRange(list[i], unit)
            if r ~= nil then
                return r, false, "item"
            end
        end
    end

    -- Tier 3: CheckInteractDistance (~28 yd) — players only, out of combat (Inspect fails on NPCs/mobs!)
    if isPlayer and not InCombatLockdown() and maxRange >= 24 and maxRange <= 35 then
        local r = SafeBool(CheckInteractDistance, unit, 1)
        if r ~= nil then
            return r, false, "interact"
        end
    end

    -- Tier 4: UnitInRange (~40 yd) for friendlies when configured range >= 36
    if not isHostile and maxRange >= 36 and type(UnitInRange) == "function" then
        local ok, inRange, checked = pcall(UnitInRange, unit)
        if ok and readable(inRange) and (checked == nil or (readable(checked) and checked)) then
            return inRange and true or false, false, "unitInRange"
        end
    end

    -- Restricted / unsupported fallback: keep visible nameplate rather than dropping units
    return true, true, "fallback"
end

------------------------------------------------------------
-- Unit Classification & Extraction
------------------------------------------------------------
-- Returns: isHostile, isNeutral, valid
local function ClassifyUnit(unit, isPlayer, db)
    if SafeSame(unit, "player") == true then
        return false, false, true
    end

    local okR, reaction = pcall(UnitReaction, "player", unit)
    if not (okR and readable(reaction) and type(reaction) == "number") then
        reaction = nil
    end

    local canAttack = SafeBool(UnitCanAttack, "player", unit)
    local isFriend = SafeBool(UnitIsFriend, "player", unit)

    if isPlayer then
        if not db.includePlayers then return false, false, false end
        if canAttack == true then return true, false, true end
        if isFriend == true then return false, false, true end
        if reaction then
            if reaction <= 3 then return true, false, true end
            return false, false, true
        end
        return false, false, false
    end

    -- NPC / Wild Mob
    if SafeBool(UnitPlayerControlled, unit) == true then
        return false, false, false
    end

    -- Neutral attackable mob (yellow in the wild)
    if reaction == 4 and canAttack == true then
        if not db.includeNeutral then return false, false, false end
        return true, true, true
    end

    -- Hostile mob (red)
    if canAttack == true or (reaction and reaction <= 3) then
        if not db.includeNPCs then return false, false, false end
        return true, false, true
    end

    -- Friendly NPC (guards, vendors, quest givers)
    if isFriend == true or (reaction and reaction >= 5) then
        if not db.includeFriendlyNPCs then return false, false, false end
        return false, false, true
    end

    return false, false, false
end

local function TargetColor(unit)
    local isPlayer = SafeBool(UnitIsPlayer, unit)
    if isPlayer == true then
        return ClassColor(unit)
    end
    local ok, r, g, b = pcall(UnitSelectionColor, unit)
    if ok and readable(r) and readable(g) and readable(b) then
        return r, g, b
    end
    return 0.85, 0.87, 0.92
end

local function BuildEntry(token, db, now)
    if SafeBool(UnitExists, token) ~= true then return nil end

    local isSelf = (token == "player") or (SafeSame(token, "player") == true)
    if isSelf and not db.includeSelf then return nil end

    local isPlayer = isSelf or (SafeBool(UnitIsPlayer, token) == true)

    local isHostile, isNeutral, valid = ClassifyUnit(token, isPlayer, db)
    if not valid then return nil end

    local inRange, usedFallback = CheckRange(token, db.range, isHostile, isPlayer)
    if not inRange then return nil end

    local guid = Safe(UnitGUID, token)
    if not readable(guid) then guid = nil end

    local rawName = Safe(UnitName, token)
    local nameStr = readable(rawName) and type(rawName) == "string" and rawName ~= "" and rawName or nil

    local fullName = nameStr
    if nameStr then
        local _, realm = Safe(UnitFullName, token)
        if readable(realm) and type(realm) == "string" and realm ~= "" then
            fullName = nameStr .. "-" .. realm
        end
    end

    -- Stable non-secret key for dedupe + grace cache
    local key = guid or fullName or token

    local r, g, b
    if isPlayer then
        r, g, b = ClassColor(token)
    elseif isNeutral then
        r, g, b = 0.96, 0.82, 0.28
    elseif isHostile then
        r, g, b = 0.95, 0.35, 0.35
    else
        r, g, b = 0.42, 0.88, 0.48
    end

    local hp = Safe(UnitHealth, token)
    local hpMax = Safe(UnitHealthMax, token)
    local hpPct = nil
    if readable(hp) and readable(hpMax) and type(hp) == "number" and type(hpMax) == "number" and hpMax > 0 then
        hpPct = hp / hpMax
    end

    local isDead = SafeBool(UnitIsDeadOrGhost, token) == true

    -- Target info
    local tt = token .. "target"
    local hasTarget = SafeBool(UnitExists, tt) == true
    local targetName, targetGuid, targetingYou = nil, nil, false
    local tr, tg, tb = 0.75, 0.78, 0.84

    if hasTarget then
        targetingYou = (SafeSame(tt, "player") == true)
        if targetingYou then
            targetName = "YOU"
            tr, tg, tb = ns.THEME.you[1], ns.THEME.you[2], ns.THEME.you[3]
        else
            targetName = Safe(UnitName, tt)
            tr, tg, tb = TargetColor(tt)
        end
        local tGuid = Safe(UnitGUID, tt)
        if readable(tGuid) then targetGuid = tGuid end
    end

    return {
        key          = key,
        guid         = guid,
        token        = token,
        name         = rawName,
        nameStr      = nameStr,
        fullName     = fullName,
        r            = r,
        g            = g,
        b            = b,
        isHostile    = isHostile,
        isPlayer     = isPlayer,
        isSelf       = isSelf,
        isDead       = isDead,
        isCurrentTarget = (token ~= "target" and SafeSame(token, "target") == true) or (token == "target"),
        hp           = hp,
        hpMax        = hpMax,
        hpPct        = hpPct,
        hasTarget    = hasTarget,
        targetToken  = tt,
        targetName   = targetName,
        targetGuid   = targetGuid,
        targetingYou = targetingYou,
        tr           = tr,
        tg           = tg,
        tb           = tb,
        incoming     = 0,
        ghost        = false,
        lastSeen     = now,
        usedFallback = usedFallback,
    }
end

------------------------------------------------------------
-- Grace Cache, Mouseover Cache & Open-World Combat Log Sightings
------------------------------------------------------------
local graceCache = {}
local hoverCache = {}
local cleuCache = {}
local guidClassCache = {}
local guidClassCount = 0
local testMode = false
local listeners = {}

local function IsOpenWorld()
    if type(IsInInstance) ~= "function" then return true end
    local ok, inInst = pcall(IsInInstance)
    if not ok then return false end
    return not inInst
end

local function StripRealm(name)
    if type(name) ~= "string" then return name end
    return name:match("^([^%-]+)") or name
end

local function ClassColorByGUID(guid, isHostile)
    if guid and guidClassCache[guid] then
        local c = guidClassCache[guid]
        return c[1], c[2], c[3]
    end
    if guid and type(GetPlayerInfoByGUID) == "function" then
        local ok, _, engClass = pcall(GetPlayerInfoByGUID, guid)
        if ok and readable(engClass) and type(engClass) == "string" and engClass ~= "" then
            local r, g, b = ns.ClassColorFor(engClass)
            if guidClassCount >= 400 then
                for k in pairs(guidClassCache) do guidClassCache[k] = nil end
                guidClassCount = 0
            end
            guidClassCache[guid] = { r, g, b }
            guidClassCount = guidClassCount + 1
            return r, g, b
        end
    end
    if isHostile then
        return 0.95, 0.35, 0.35
    end
    return 0.45, 0.72, 0.98
end

local function BitMatch(flags, mask)
    if not flags or not mask or type(flags) ~= "number" then return false end
    if bit and bit.band then
        return bit.band(flags, mask) ~= 0
    end
    return false
end

local function RecordCLEU()
    local db = ns.db
    if not db or not db.enabled or not db.scanCombatLog or not db.includePlayers then return end
    if not IsOpenWorld() then return end
    if type(CombatLogGetCurrentEventInfo) ~= "function" then return end

    local ok, _, subevent, _, srcGUID, srcName, srcFlags, _, dstGUID, dstName, dstFlags = pcall(CombatLogGetCurrentEventInfo)
    if not ok or not readable(subevent) then return end

    if subevent == "UNIT_DIED" or subevent == "UNIT_DESTROYED" then
        if readable(dstGUID) and cleuCache[dstGUID] then
            cleuCache[dstGUID].isDead = true
            cleuCache[dstGUID].hasTarget = false
            cleuCache[dstGUID].targetingYou = false
        end
        return
    end

    local TYPE_PLAYER   = COMBATLOG_OBJECT_TYPE_PLAYER or 0x00000400
    local REACT_HOSTILE = COMBATLOG_OBJECT_REACTION_HOSTILE or 0x00000040
    local REACT_FRIEND  = COMBATLOG_OBJECT_REACTION_FRIENDLY or 0x00000010
    local AFFIL_MINE    = COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001

    local now = GetTime()
    local myGUID = Safe(UnitGUID, "player")
    if not readable(myGUID) then myGUID = nil end

    local function RecordPlayer(guid, name, flags, targetGuid, targetName)
        if not readable(guid) or not readable(name) or not readable(flags) then return end
        if type(guid) ~= "string" or type(name) ~= "string" or name == "" then return end
        if guid == myGUID or BitMatch(flags, AFFIL_MINE) then return end
        if not BitMatch(flags, TYPE_PLAYER) then return end

        local isHostile = BitMatch(flags, REACT_HOSTILE)
        local isFriendly = BitMatch(flags, REACT_FRIEND)
        if not isHostile and not isFriendly then return end

        local r, g, b = ClassColorByGUID(guid, isHostile)
        local existing = cleuCache[guid]
        local tName = nil
        local tGuid = nil
        local targetingYou = false

        if readable(targetGuid) and targetGuid ~= "" and targetGuid ~= guid then
            tGuid = targetGuid
            if myGUID and targetGuid == myGUID then
                targetingYou = true
                tName = "YOU"
            elseif readable(targetName) and type(targetName) == "string" and targetName ~= "" then
                tName = StripRealm(targetName)
            end
        elseif existing then
            tName = existing.targetName
            tGuid = existing.targetGuid
            targetingYou = existing.targetingYou
        end

        local tr, tg, tb = 0.72, 0.75, 0.82
        if targetingYou then
            tr, tg, tb = ns.THEME.you[1], ns.THEME.you[2], ns.THEME.you[3]
        elseif tGuid then
            tr, tg, tb = ClassColorByGUID(tGuid, not isHostile)
        end

        cleuCache[guid] = {
            key          = guid,
            guid         = guid,
            name         = StripRealm(name),
            nameStr      = StripRealm(name),
            fullName     = name,
            r = r, g = g, b = b,
            isHostile    = isHostile,
            isPlayer     = true,
            isSelf       = false,
            isDead       = false,
            hp           = nil,
            hpMax        = nil,
            hpPct        = nil,
            hasTarget    = tName ~= nil,
            targetName   = tName,
            targetGuid   = tGuid,
            targetingYou = targetingYou,
            tr = tr, tg = tg, tb = tb,
            incoming     = 0,
            isSighting   = true,
            noHP         = true,
            ghost        = false,
            lastSeen     = now,
        }
    end

    RecordPlayer(srcGUID, srcName, srcFlags, dstGUID, dstName)
    RecordPlayer(dstGUID, dstName, dstFlags, nil, nil)
end

local function CaptureMouseover()
    local db = ns.db
    if not db or not db.enabled or not db.scanExtraTokens then return end
    local entry = BuildEntry("mouseover", db, GetTime())
    if entry and (entry.guid or entry.nameStr) then
        hoverCache[entry.key] = entry
    end
end

function Scanner.OnUpdate(fn)
    listeners[#listeners + 1] = ns.Protect(fn)
end

function Scanner.IsTestMode()
    return testMode
end

function Scanner.SetTestMode(enabled)
    testMode = enabled and true or false
    Scanner.ScanNow()
end

function Scanner.DebugPrint()
    local db = ns.db
    if not db then return end
    local found = 0
    ns.Print("Debug scan (range=" .. tostring(db.range) .. "m, players=" .. tostring(db.includePlayers)
        .. ", mobs=" .. tostring(db.includeNPCs) .. ", neutral=" .. tostring(db.includeNeutral)
        .. ", friendlyNPC=" .. tostring(db.includeFriendlyNPCs) .. "):")
    for i = 1, #PLATE_TOKENS do
        local tok = PLATE_TOKENS[i]
        if SafeBool(UnitExists, tok) == true then
            found = found + 1
            local isP = SafeBool(UnitIsPlayer, tok) == true
            local isH, isN, valid = ClassifyUnit(tok, isP, db)
            local inR, fb, tier = CheckRange(tok, db.range, isH, isP)
            local rawName = Safe(UnitName, tok)
            local nStr = readable(rawName) and tostring(rawName) or "<secret>"
            DEFAULT_CHAT_FRAME:AddMessage(string.format(
                "  %s: %s | player=%s hostile=%s neutral=%s valid=%s range=%s(%s%s)",
                tok, nStr, tostring(isP), tostring(isH), tostring(isN), tostring(valid),
                tostring(inR), tostring(tier), fb and "/fb" or ""
            ))
        end
    end
    if found == 0 then
        ns.Print("  0 active nameplates visible (check V / Shift+V).")
    end
end

local function BuildTestSnapshot(db)
    local now = GetTime()
    local function mk(name, class, isHostile, hpPct, tName, tClass, inc, targetingYou, isDead)
        local r, g, b = ns.ClassColorFor(class)
        local tr, tg, tb = 0.75, 0.78, 0.84
        if targetingYou then
            tr, tg, tb = ns.THEME.you[1], ns.THEME.you[2], ns.THEME.you[3]
        elseif tClass then
            tr, tg, tb = ns.ClassColorFor(tClass)
        end
        return {
            key          = "test_" .. name,
            token        = "test",
            name         = name,
            nameStr      = name,
            r = r, g = g, b = b,
            isHostile    = isHostile,
            isPlayer     = true,
            isSelf       = (name == "You"),
            isDead       = isDead or false,
            hp           = math.floor((hpPct or 1) * 100),
            hpMax        = 100,
            hpPct        = hpPct or 1,
            hasTarget    = tName ~= nil,
            targetName   = tName,
            targetingYou = targetingYou or false,
            tr = tr, tg = tg, tb = tb,
            incoming     = inc or 0,
            ghost        = false,
            lastSeen     = now,
        }
    end

    local hostiles = {
        mk("Kragmash",  "WARRIOR", true, 0.34, "Lyra",     "PRIEST",  3, false),
        mk("Vexblade",  "ROGUE",   true, 0.78, "YOU",      nil,       1, true),
        mk("Pyroclast", "MAGE",    true, 0.61, "Lyra",     "PRIEST",  2, false),
        mk("Rotweaver", "WARLOCK", true, 0.88, "Lyra",     "PRIEST",  0, false),
        mk("Bramble",   "DRUID",   true, 0.94, "Kragmash", "WARRIOR", 0, false),
    }
    local friendlies = {
        mk("Lyra",      "PRIEST",  false, 0.28, "Lyra",      "PRIEST",  3, false),
        mk("You",       "PALADIN", false, 0.72, "Kragmash",  "WARRIOR", 1, false),
        mk("Ironjaw",   "WARRIOR", false, 0.84, "Kragmash",  "WARRIOR", 0, false),
        mk("Sable",     "HUNTER",  false, 0.91, "Kragmash",  "WARRIOR", 0, false),
        mk("Frostveil", "MAGE",    false, 0.67, "Pyroclast", "MAGE",    0, false),
    }

    local snap = {
        hostiles          = hostiles,
        friendlies        = friendlies,
        topHostile        = hostiles[1],
        topFriendly       = friendlies[1],
        rangeFallback     = false,
        targetsRestricted = false,
        friendlyPlatesOff = false,
        testMode          = true,
    }
    return snap
end

local function SortColumn(list)
    table.sort(list, function(a, b)
        if a.ghost ~= b.ghost then return not a.ghost end
        if (a.isSighting and true or false) ~= (b.isSighting and true or false) then
            return not a.isSighting
        end
        if a.isDead ~= b.isDead then return not a.isDead end
        if a.incoming ~= b.incoming then return a.incoming > b.incoming end
        if a.targetingYou ~= b.targetingYou then return a.targetingYou end
        local ah, bh = a.hpPct or 1, b.hpPct or 1
        if math.abs(ah - bh) > 0.05 then return ah < bh end
        return (a.nameStr or "~") < (b.nameStr or "~")
    end)
end

function Scanner.ScanNow()
    local db = ns.db
    if not db or not db.enabled then return end

    if testMode then
        local snap = BuildTestSnapshot(db)
        for i = 1, #listeners do listeners[i](snap) end
        return
    end

    local now = GetTime()
    local hostiles, friendlies = {}, {}
    local seenKey = {}
    local seenName = {}
    local seenTokens = {}
    local byGuid = {}
    local rangeFallback = false
    local targetsRestricted = false

    local function TryAdd(token)
        local entry = BuildEntry(token, db, now)
        if not entry then return end

        -- Dedupe by non-secret key
        if entry.guid or entry.nameStr then
            if seenKey[entry.key] then return end
            seenKey[entry.key] = true
            if entry.nameStr then seenName[entry.nameStr] = true end
        else
            -- Secret name + secret GUID: dedupe against already-added tokens via SafeSame
            for i = 1, #seenTokens do
                if SafeSame(token, seenTokens[i]) == true then return end
            end
        end
        seenTokens[#seenTokens + 1] = token

        if entry.usedFallback then rangeFallback = true end
        if entry.guid then byGuid[entry.guid] = entry end

        if entry.isHostile then
            hostiles[#hostiles + 1] = entry
        else
            friendlies[#friendlies + 1] = entry
        end

        -- Cache for grace period (only when we have a stable non-secret key)
        if entry.guid or entry.nameStr then
            graceCache[entry.key] = entry
        end
    end

    -- 1) Active nameplates (stateless fresh scan every tick — never freezes in combat)
    for i = 1, #PLATE_TOKENS do
        TryAdd(PLATE_TOKENS[i])
    end

    -- 2) Optional friendly group supplement (handles friendly nameplates turned off)
    if db.includeGroup then
        if db.includeSelf then TryAdd("player") end
        if IsInRaid and IsInRaid() then
            local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
            for i = 1, n do TryAdd(RAID_TOKENS[i]) end
        elseif IsInGroup and IsInGroup() then
            for i = 1, #PARTY_TOKENS do TryAdd(PARTY_TOKENS[i]) end
        end
    elseif db.includeSelf then
        TryAdd("player")
    end

    -- 2b) Extra live unit tokens (target, focus, mouseover, targettarget, party/raid targets)
    -- Gives 360-degree enemy visibility through groupmates + catches open-world players with friendly plates off.
    if db.scanExtraTokens then
        for i = 1, #EXTRA_STATIC_TOKENS do
            TryAdd(EXTRA_STATIC_TOKENS[i])
        end
        if IsInRaid and IsInRaid() then
            local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
            for i = 1, n do TryAdd(RAID_TARGET_TOKENS[i]) end
        elseif IsInGroup and IsInGroup() then
            for i = 1, #PARTY_TARGET_TOKENS do TryAdd(PARTY_TARGET_TOKENS[i]) end
        end
    end

    -- 3) Incoming pile-on counts ("who's getting jacked up")
    -- Count hostiles targeting each friendly
    for i = 1, #hostiles do
        local h = hostiles[i]
        if h.hasTarget and not h.isDead then
            local matched = false
            if h.targetGuid and byGuid[h.targetGuid] and not byGuid[h.targetGuid].isHostile then
                byGuid[h.targetGuid].incoming = byGuid[h.targetGuid].incoming + 1
                matched = true
            else
                for j = 1, #friendlies do
                    local same = SafeSame(h.targetToken, friendlies[j].token)
                    if same == true then
                        friendlies[j].incoming = friendlies[j].incoming + 1
                        matched = true
                        break
                    elseif same == nil then
                        targetsRestricted = true
                    end
                end
            end
            local _ = matched
        end
    end

    -- Count friendlies targeting each hostile
    for i = 1, #friendlies do
        local f = friendlies[i]
        if f.hasTarget and not f.isDead then
            if f.targetGuid and byGuid[f.targetGuid] and byGuid[f.targetGuid].isHostile then
                byGuid[f.targetGuid].incoming = byGuid[f.targetGuid].incoming + 1
            else
                for j = 1, #hostiles do
                    local same = SafeSame(f.targetToken, hostiles[j].token)
                    if same == true then
                        hostiles[j].incoming = hostiles[j].incoming + 1
                        break
                    elseif same == nil then
                        targetsRestricted = true
                    end
                end
            end
        end
    end

    -- 3b) Recent mouseover sightings (holds hovered open-world players briefly even without nameplates)
    local hold = db.sightHoldSeconds or 8.0
    if db.scanExtraTokens and hold > 0 then
        for k, cached in pairs(hoverCache) do
            if (now - cached.lastSeen) > hold then
                hoverCache[k] = nil
            elseif not seenKey[k] and not (cached.nameStr and seenName[cached.nameStr]) then
                seenKey[k] = true
                if cached.nameStr then seenName[cached.nameStr] = true end
                local copy = {
                    key          = cached.key,
                    guid         = cached.guid,
                    token        = nil,
                    name         = cached.name,
                    nameStr      = cached.nameStr,
                    r = cached.r, g = cached.g, b = cached.b,
                    isHostile    = cached.isHostile,
                    isPlayer     = cached.isPlayer,
                    isSelf       = false,
                    isDead       = cached.isDead,
                    hp           = cached.hp,
                    hpMax        = cached.hpMax,
                    hpPct        = cached.hpPct,
                    hasTarget    = cached.hasTarget,
                    targetName   = cached.targetName,
                    targetingYou = cached.targetingYou,
                    tr = cached.tr, tg = cached.tg, tb = cached.tb,
                    incoming     = 0,
                    isSighting   = true,
                    noHP         = false,
                    ghost        = false,
                    lastSeen     = cached.lastSeen,
                }
                if copy.isHostile then hostiles[#hostiles + 1] = copy
                else friendlies[#friendlies + 1] = copy end
            end
        end
    end

    -- 3c) Open-world passive combat-log sightings (players behind camera or without nameplates)
    if db.scanCombatLog and db.includePlayers and IsOpenWorld() and hold > 0 then
        for guid, s in pairs(cleuCache) do
            if (now - s.lastSeen) > hold then
                cleuCache[guid] = nil
            elseif not seenKey[guid] and not (s.nameStr and seenName[s.nameStr]) then
                seenKey[guid] = true
                if s.nameStr then seenName[s.nameStr] = true end
                s.incoming = 0
                -- Attribute recent behind-camera attacker heat (last 3.5s) to live targets
                if not s.isDead and s.targetGuid and byGuid[s.targetGuid] and (now - s.lastSeen) <= 3.5 then
                    local victim = byGuid[s.targetGuid]
                    if victim.isHostile ~= s.isHostile then
                        victim.incoming = victim.incoming + 1
                    end
                end
                if s.isHostile then hostiles[#hostiles + 1] = s
                else friendlies[#friendlies + 1] = s end
            end
        end
    end

    -- 4) Anti-flicker grace period for units that briefly step past 30m
    local grace = db.graceSeconds or 0
    if grace > 0 then
        for k, cached in pairs(graceCache) do
            if not seenKey[k] then
                if (now - cached.lastSeen) <= grace then
                    local ghostCopy = {
                        key          = cached.key,
                        token        = nil,
                        name         = cached.name,
                        nameStr      = cached.nameStr,
                        r            = cached.r,
                        g            = cached.g,
                        b            = cached.b,
                        isHostile    = cached.isHostile,
                        isPlayer     = cached.isPlayer,
                        isSelf       = cached.isSelf,
                        isDead       = cached.isDead,
                        hp           = cached.hp,
                        hpMax        = cached.hpMax,
                        hpPct        = cached.hpPct,
                        hasTarget    = false,
                        targetName   = nil,
                        targetingYou = false,
                        tr = 0.5, tg = 0.5, tb = 0.5,
                        incoming     = 0,
                        ghost        = true,
                        lastSeen     = cached.lastSeen,
                    }
                    if ghostCopy.isHostile then
                        hostiles[#hostiles + 1] = ghostCopy
                    else
                        friendlies[#friendlies + 1] = ghostCopy
                    end
                else
                    graceCache[k] = nil
                end
            end
        end
    else
        for k in pairs(graceCache) do
            if not seenKey[k] then graceCache[k] = nil end
        end
    end

    SortColumn(hostiles)
    SortColumn(friendlies)

    local thresh = db.pileThreshold or 2
    local topHostile = (hostiles[1] and not hostiles[1].ghost and hostiles[1].incoming >= thresh) and hostiles[1] or nil
    local topFriendly = (friendlies[1] and not friendlies[1].ghost and friendlies[1].incoming >= thresh) and friendlies[1] or nil

    local friendlyPlatesOff = false
    if type(GetCVarBool) == "function" then
        local ok, showFriends = pcall(GetCVarBool, "nameplateShowFriends")
        if ok and showFriends == false then friendlyPlatesOff = true end
    end

    local snap = {
        hostiles          = hostiles,
        friendlies        = friendlies,
        topHostile        = topHostile,
        topFriendly       = topFriendly,
        rangeFallback     = rangeFallback,
        targetsRestricted = targetsRestricted,
        friendlyPlatesOff = friendlyPlatesOff,
        testMode          = false,
    }

    for i = 1, #listeners do
        listeners[i](snap)
    end
end

------------------------------------------------------------
-- Event + Throttled Ticker Driver
------------------------------------------------------------
local dirty = false
local elapsedAccum = 0
local TICK_INTERVAL = 0.20

local driver = CreateFrame("Frame")
driver:RegisterEvent("NAME_PLATE_UNIT_ADDED")
driver:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
driver:RegisterEvent("UNIT_TARGET")
driver:RegisterEvent("PLAYER_TARGET_CHANGED")
driver:RegisterEvent("PLAYER_FOCUS_CHANGED")
driver:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
driver:RegisterEvent("GROUP_ROSTER_UPDATE")
driver:RegisterEvent("PLAYER_ENTERING_WORLD")
pcall(driver.RegisterEvent, driver, "COMBAT_LOG_EVENT_UNFILTERED")

driver:SetScript("OnEvent", ns.Protect(function(_, event)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        RecordCLEU()
        dirty = true
        return
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        CaptureMouseover()
        dirty = true
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        for k in pairs(graceCache) do graceCache[k] = nil end
        for k in pairs(hoverCache) do hoverCache[k] = nil end
        for k in pairs(cleuCache) do cleuCache[k] = nil end
        PreloadRangeItems()
    end
    dirty = true
end))

driver:SetScript("OnUpdate", ns.Protect(function(_, elapsed)
    if not ns.db or not ns.db.enabled then return end
    elapsedAccum = elapsedAccum + elapsed
    if elapsedAccum >= TICK_INTERVAL or (dirty and elapsedAccum >= 0.08) then
        elapsedAccum = 0
        dirty = false
        Scanner.ScanNow()
    end
end))

ns.OnLoad(function()
    PreloadRangeItems()
    Scanner.ScanNow()
end)

ns.OnSettingsChanged(function()
    for k in pairs(hoverCache) do hoverCache[k] = nil end
    if ns.db and not ns.db.scanCombatLog then
        for k in pairs(cleuCache) do cleuCache[k] = nil end
    end
    Scanner.ScanNow()
end)
