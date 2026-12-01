-- SkirmishBoard Core: shared namespace, Lua 5.1 + secret-value helpers, SavedVariables, slash commands.
local addonName, ns = ...

ns.name = addonName
ns.version = "1.1.0"

------------------------------------------------------------
-- Secret-value & pcall safety (WoW 12.0 / Forever 1.60.1)
------------------------------------------------------------
local issecret = _G.issecretvalue or function() return false end
ns.issecret = issecret

function ns.readable(v)
    return v ~= nil and not issecret(v)
end

-- Wrap event/script handlers so one unexpected API error never breaks Blizzard scripts.
function ns.Protect(fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(err) end
        end
    end
end

-- Safe call returning nil on error (preserves secret values so callers can pass them to C widgets).
function ns.Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d
end

-- Safe boolean probe: returns true, false, or nil (if API threw or returned a secret value).
function ns.SafeBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or issecret(v) or v == nil then return nil end
    return v and true or false
end

-- Safe UnitIsUnit: returns true, false, or nil when secret/unavailable.
function ns.SafeSame(a, b)
    if not a or not b then return nil end
    local ok, r = pcall(UnitIsUnit, a, b)
    if not ok or issecret(r) then return nil end
    return r and true or false
end

-- Value-or-fallback that never tests a secret value in Lua.
function ns.Val(v, fallback)
    if issecret(v) then return v end
    if v == nil then return fallback end
    return v
end

-- Class color for display only. Supports secret class tokens via C_ClassColor.
function ns.ClassColorFor(class)
    local ok, r, g, b = pcall(function()
        if issecret(class) then
            local c = C_ClassColor and C_ClassColor.GetClassColor(class)
            if c then return c.r, c.g, c.b end
        elseif class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class] then
            local c = RAID_CLASS_COLORS[class]
            return c.r, c.g, c.b
        end
    end)
    if ok and r then return r, g, b end
    return 0.85, 0.87, 0.92
end

function ns.ClassColor(unit)
    local ok, _, class = pcall(UnitClass, unit)
    if not ok then return 0.85, 0.87, 0.92 end
    return ns.ClassColorFor(class)
end

------------------------------------------------------------
-- Theme palette (tactical dark slate + crisp PvP accents)
------------------------------------------------------------
ns.THEME = {
    bg          = { 0.05, 0.06, 0.08, 0.84 },
    headerBg    = { 0.09, 0.10, 0.14, 0.95 },
    border      = { 0.24, 0.27, 0.34, 0.90 },
    hostile     = { 0.92, 0.26, 0.26 },
    friendly    = { 0.30, 0.64, 0.98 },
    gold        = { 0.95, 0.78, 0.32 },
    you         = { 1.00, 0.22, 0.22 },
    heat1       = { 0.68, 0.70, 0.76 },
    heat2       = { 1.00, 0.74, 0.22 },
    heat3       = { 1.00, 0.24, 0.24 },
    muted       = { 0.52, 0.55, 0.62 },
    rowEven     = { 1.00, 1.00, 1.00, 0.04 },
    rowOdd      = { 1.00, 1.00, 1.00, 0.08 },
    rowAlert    = { 0.95, 0.20, 0.20, 0.20 },
    rowYou      = { 1.00, 0.25, 0.25, 0.16 },
}

ns.BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

------------------------------------------------------------
-- SavedVariables & Defaults
------------------------------------------------------------
ns.DEFAULTS = {
    enabled             = true,
    locked              = false,
    clickToTarget       = true,        -- left-click row to target, shift-click to focus (combat-safe)
    layout              = "side",      -- "side" (Hostiles | Friendlies) or "stacked"
    swapOrder           = false,       -- false = Hostiles first; true = Friendlies first (in either layout)
    range               = 30,          -- yards (15..60)
    maxRows             = 12,          -- rows per column (4..25)
    scale               = 1.0,         -- 0.6..1.8
    bgAlpha             = 0.84,        -- 0.15..1.0
    fontSize            = 10,          -- 8..14
    rowHeight           = 19,          -- 15..28
    colWidth            = 224,         -- 170..300
    showTitleBar        = true,
    showHPBars          = true,
    showAlertStrip      = true,
    includePlayers      = true,        -- scan hostile & friendly players
    includeNPCs         = true,        -- scan hostile mobs in the wild / dungeons
    includeNeutral      = true,        -- scan neutral (yellow) attackable mobs
    includeFriendlyNPCs = false,       -- scan friendly NPCs (guards/vendors)
    includeGroup        = true,        -- supplement friendlies from party/raid if friendly plates are off
    includeSelf         = true,        -- include player in Friendlies so you see your own incoming heat
    scanExtraTokens     = true,        -- scan target/focus/mouseover/targettarget + party/raid targets (360 deg via group)
    scanCombatLog       = true,        -- open-world combat log sighting for behind-camera / no-plate players
    sightHoldSeconds    = 8.0,         -- how long mouseover / combat-log sightings stay on the board (3..20s)
    hideWhenEmpty       = false,
    fadeOOC             = false,
    oocAlpha            = 0.55,
    pileThreshold       = 2,           -- attackers required to trigger alert strip & hot border
    graceSeconds        = 1.5,         -- anti-flicker hold when someone steps past range
    showMinimap         = true,
    minimapAngle        = 225,         -- degrees around minimap edge
}

local RANGES = {
    range         = { 15, 60 },
    maxRows       = { 4, 25 },
    scale         = { 0.6, 1.8 },
    bgAlpha       = { 0.15, 1.0 },
    fontSize      = { 8, 14 },
    rowHeight     = { 15, 28 },
    colWidth      = { 170, 300 },
    oocAlpha      = { 0.15, 1.0 },
    pileThreshold    = { 2, 6 },
    graceSeconds     = { 0.0, 4.0 },
    sightHoldSeconds = { 3.0, 20.0 },
    minimapAngle     = { 0, 360 },
}

local LAYOUTS = { side = true, stacked = true }

local function CopyTable(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = CopyTable(x) end
    return t
end

local function ValidateDB(db)
    for k, default in pairs(ns.DEFAULTS) do
        if type(db[k]) ~= type(default) then
            db[k] = CopyTable(default)
        end
    end
    for k, bounds in pairs(RANGES) do
        if db[k] < bounds[1] then db[k] = bounds[1]
        elseif db[k] > bounds[2] then db[k] = bounds[2] end
    end
    if not LAYOUTS[db.layout] then db.layout = ns.DEFAULTS.layout end
    if db.pos ~= nil and type(db.pos) ~= "table" then db.pos = nil end
end

function ns.ResetDefaults()
    if not ns.db then return end
    for k, d in pairs(ns.DEFAULTS) do
        ns.db[k] = CopyTable(d)
    end
    ns.db.pos = nil
    ns.NotifySettings()
end

------------------------------------------------------------
-- Combat State & Lifecycle Callbacks
------------------------------------------------------------
ns.inCombat = false

local loadCallbacks = {}
local combatCallbacks = {}
local settingsCallbacks = {}

function ns.OnLoad(fn)
    loadCallbacks[#loadCallbacks + 1] = ns.Protect(fn)
end

function ns.OnCombatChange(fn)
    combatCallbacks[#combatCallbacks + 1] = ns.Protect(fn)
end

function ns.OnSettingsChanged(fn)
    settingsCallbacks[#settingsCallbacks + 1] = ns.Protect(fn)
end

function ns.NotifySettings()
    for i = 1, #settingsCallbacks do
        settingsCallbacks[i](ns.db)
    end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_REGEN_DISABLED")
loader:RegisterEvent("PLAYER_REGEN_ENABLED")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:SetScript("OnEvent", ns.Protect(function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= addonName then return end
        self:UnregisterEvent("ADDON_LOADED")
        SkirmishBoardDB = type(SkirmishBoardDB) == "table" and SkirmishBoardDB or {}
        ValidateDB(SkirmishBoardDB)
        ns.db = SkirmishBoardDB
        ns.inCombat = ns.SafeBool(UnitAffectingCombat, "player") == true
        for i = 1, #loadCallbacks do
            loadCallbacks[i](ns.db)
        end
    else
        local now
        if event == "PLAYER_REGEN_DISABLED" then
            now = true
        elseif event == "PLAYER_REGEN_ENABLED" then
            now = false
        else
            now = ns.SafeBool(UnitAffectingCombat, "player") == true
        end
        if now ~= ns.inCombat then
            ns.inCombat = now
            for i = 1, #combatCallbacks do
                combatCallbacks[i](now)
            end
        end
    end
end))

------------------------------------------------------------
-- Slash Commands & Addon Compartment
------------------------------------------------------------
ns.commands = {}
ns.help = {}

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff4da3ff[SkirmishBoard]|r " .. tostring(msg))
end

local function PrintHelp()
    ns.Print("Commands (v" .. ns.version .. "):")
    for i = 1, #ns.help do
        DEFAULT_CHAT_FRAME:AddMessage("  |cfff2c752" .. ns.help[i] .. "|r")
    end
end

SLASH_SKIRMISHBOARD1 = "/sb"
SLASH_SKIRMISHBOARD2 = "/skirmishboard"
SlashCmdList.SKIRMISHBOARD = function(msg)
    if not ns.db then return end
    local cmd, arg = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "" then
        if ns.OpenOptions then ns.OpenOptions() else PrintHelp() end
        return
    end
    local fn = ns.commands[cmd]
    if fn then
        fn(arg)
    else
        PrintHelp()
    end
end

function SkirmishBoard_OnAddonCompartmentClick(_, buttonName)
    if buttonName == "RightButton" then
        if ns.commands.toggle then ns.commands.toggle() end
    elseif ns.OpenOptions then
        ns.OpenOptions()
    end
end
