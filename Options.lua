-- SkirmishBoard Options: slash commands + 2-tab settings window (General & Filters / UI & Appearance).
local _, ns = ...

local THEME = ns.THEME
local optFrame = nil
local controls = {}

------------------------------------------------------------
-- Slash Commands
------------------------------------------------------------
ns.help = {
    "/sb               - Open options window",
    "/sb toggle        - Show or hide the board",
    "/sb lock          - Lock/unlock board (click-through when locked)",
    "/sb layout        - Switch Side-by-Side / Stacked layout",
    "/sb swap          - Swap Hostiles / Friendlies order",
    "/sb range <15-60> - Set scan range in yards (default 30)",
    "/sb npcs          - Toggle scanning hostile & neutral mobs",
    "/sb minimap       - Show or hide the minimap button",
    "/sb test          - Toggle fake 5v5 PvP skirmish preview",
    "/sb debug         - Print active nameplates & range probe status",
    "/sb reset         - Reset all settings & position",
}

ns.commands.toggle = function()
    ns.db.enabled = not ns.db.enabled
    ns.NotifySettings()
    ns.Print(ns.db.enabled and "Board shown." or "Board hidden.")
end

ns.commands.lock = function()
    ns.db.locked = not ns.db.locked
    ns.NotifySettings()
    ns.Print(ns.db.locked and "Board locked (click-through)." or "Board unlocked (drag to move).")
end

ns.commands.layout = function()
    ns.db.layout = (ns.db.layout == "side") and "stacked" or "side"
    ns.NotifySettings()
    ns.Print("Layout: " .. (ns.db.layout == "side" and "Side-by-Side" or "Stacked"))
end

ns.commands.swap = function()
    ns.db.swapOrder = not ns.db.swapOrder
    ns.NotifySettings()
    ns.Print("Order: " .. (ns.db.swapOrder and "Friendlies first" or "Hostiles first"))
    if optFrame and optFrame:IsShown() and controls.refresh then
        controls.refresh()
    end
end

ns.commands.range = function(arg)
    local n = tonumber(arg)
    if not n then
        ns.Print("Current range: " .. tostring(ns.db.range) .. "m. Usage: /sb range <15-60>")
        return
    end
    n = math.floor(n + 0.5)
    if n < 15 then n = 15 elseif n > 60 then n = 60 end
    ns.db.range = n
    ns.NotifySettings()
    ns.Print("Range set to " .. n .. "m.")
end

ns.commands.npcs = function()
    local nextVal = not ns.db.includeNPCs
    ns.db.includeNPCs = nextVal
    ns.db.includeNeutral = nextVal
    ns.NotifySettings()
    ns.Print("Wild mobs (hostile + neutral): " .. (nextVal and "ON" or "OFF"))
end

ns.commands.minimap = function()
    ns.db.showMinimap = not ns.db.showMinimap
    ns.NotifySettings()
    ns.Print("Minimap button: " .. (ns.db.showMinimap and "SHOWN" or "HIDDEN"))
end

ns.commands.test = function()
    local nextState = not ns.Scanner.IsTestMode()
    ns.Scanner.SetTestMode(nextState)
    ns.Print("Test preview: " .. (nextState and "ON (5v5 mock skirmish)" or "OFF"))
    if optFrame and optFrame:IsShown() and controls.refresh then
        controls.refresh()
    end
end

ns.commands.debug = function()
    if ns.Scanner and ns.Scanner.DebugPrint then
        ns.Scanner.DebugPrint()
    end
end

ns.commands.reset = function()
    ns.Scanner.SetTestMode(false)
    ns.ResetDefaults()
    if ns.Board and ns.Board.ResetPosition then ns.Board.ResetPosition() end
    ns.Print("Settings and position reset to defaults.")
    if optFrame and optFrame:IsShown() and controls.refresh then
        controls.refresh()
    end
end

------------------------------------------------------------
-- UI Control Builders
------------------------------------------------------------
local function MakeCheckbox(parent, x, y, label, key)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    local text = (type(cb.Text) == "table" and cb.Text.SetText and cb.Text)
        or (type(cb.text) == "table" and cb.text.SetText and cb.text)
    if not text then
        text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    end
    text:SetText(label)
    cb:SetScript("OnClick", ns.Protect(function(self)
        ns.db[key] = self:GetChecked() and true or false
        ns.NotifySettings()
    end))
    controls[#controls + 1] = function()
        cb:SetChecked(ns.db[key] and true or false)
    end
    return cb
end

local function MakeSlider(parent, x, y, width, label, key, minV, maxV, step, fmt)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    holder:SetSize(width, 34)

    local lbl = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    lbl:SetText(label)

    local valText = holder:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    valText:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)

    local s = CreateFrame("Slider", nil, holder, ns.BACKDROP_TEMPLATE)
    s:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -14)
    s:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, -14)
    s:SetHeight(14)
    s:SetOrientation("HORIZONTAL")
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    if s.SetBackdrop then
        s:SetBackdrop({
            bgFile   = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        s:SetBackdropColor(0.12, 0.14, 0.18, 0.9)
        s:SetBackdropBorderColor(0.28, 0.31, 0.38, 0.9)
    end

    local updating = false
    local function FormatVal(v)
        if type(fmt) == "function" then return fmt(v) end
        if fmt then return string.format(fmt, v) end
        return tostring(v)
    end

    s:SetScript("OnValueChanged", ns.Protect(function(_, value)
        if updating then return end
        local snapped = math.floor((value / step) + 0.5) * step
        if snapped < minV then snapped = minV elseif snapped > maxV then snapped = maxV end
        valText:SetText(FormatVal(snapped))
        if ns.db and ns.db[key] ~= snapped then
            ns.db[key] = snapped
            ns.NotifySettings()
        end
    end))

    controls[#controls + 1] = function()
        updating = true
        local v = ns.db[key]
        s:SetValue(v)
        valText:SetText(FormatVal(v))
        updating = false
    end

    return holder
end

local function MakeButton(parent, x, y, w, h, label, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    b:SetSize(w, h)
    b:SetText(label)
    b:SetScript("OnClick", ns.Protect(onClick))
    return b
end

------------------------------------------------------------
-- Options Window (2 Tabs)
------------------------------------------------------------
local function BuildOptions()
    if optFrame then return optFrame end

    local f = CreateFrame("Frame", "SkirmishBoardOptionsFrame", UIParent, ns.BACKDROP_TEMPLATE)
    f:SetSize(400, 464)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetClampedToScreen(true)
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile   = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        f:SetBackdropColor(0.06, 0.07, 0.10, 0.96)
        f:SetBackdropBorderColor(THEME.gold[1], THEME.gold[2], THEME.gold[3], 0.75)
    end

    if UISpecialFrames then
        table.insert(UISpecialFrames, "SkirmishBoardOptionsFrame")
    end

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -12)
    title:SetTextColor(THEME.gold[1], THEME.gold[2], THEME.gold[3])
    title:SetText("SkirmishBoard  |cff8a8f9cv" .. ns.version .. "|r")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)

    local sub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30)
    sub:SetText("Live non-secure nameplate board — players & wild mobs, zero combat freeze")

    -- Tab containers
    local generalPane = CreateFrame("Frame", nil, f)
    generalPane:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -74)
    generalPane:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 62)

    local uiPane = CreateFrame("Frame", nil, f)
    uiPane:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -74)
    uiPane:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 62)
    uiPane:Hide()

    local tabGeneral, tabUI
    local function SelectTab(which)
        if which == "ui" then
            generalPane:Hide()
            uiPane:Show()
            tabGeneral:SetAlpha(0.65)
            tabUI:SetAlpha(1.0)
        else
            uiPane:Hide()
            generalPane:Show()
            tabGeneral:SetAlpha(1.0)
            tabUI:SetAlpha(0.65)
        end
    end

    tabGeneral = MakeButton(f, 14, -48, 182, 22, "General & Filters", function() SelectTab("general") end)
    tabUI      = MakeButton(f, 204, -48, 182, 22, "UI & Appearance",  function() SelectTab("ui") end)
    SelectTab("general")

    local sep = f:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(THEME.border[1], THEME.border[2], THEME.border[3], 0.7)
    sep:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -74)
    sep:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -74)
    sep:SetHeight(1)

    --------------------------------------------------------
    -- Tab 1: General & Filters
    --------------------------------------------------------
    MakeCheckbox(generalPane, 14,  -10, "Enable Board",          "enabled")
    MakeCheckbox(generalPane, 204, -10, "Lock Position",         "locked")
    MakeCheckbox(generalPane, 14,  -34, "Click-to-Target Rows",  "clickToTarget")
    MakeCheckbox(generalPane, 204, -34, "Show Minimap Button",   "showMinimap")
    MakeCheckbox(generalPane, 14,  -58, "Scan Players",          "includePlayers")
    MakeCheckbox(generalPane, 204, -58, "Scan Hostile Mobs",     "includeNPCs")
    MakeCheckbox(generalPane, 14,  -82, "Scan Neutral Mobs",     "includeNeutral")
    MakeCheckbox(generalPane, 204, -82, "Scan Friendly NPCs",    "includeFriendlyNPCs")
    MakeCheckbox(generalPane, 14,  -106, "Group Friendly Backup", "includeGroup")
    MakeCheckbox(generalPane, 204, -106, "Include Yourself",      "includeSelf")
    MakeCheckbox(generalPane, 14,  -130, "Group/Hover Targets",  "scanExtraTokens")
    MakeCheckbox(generalPane, 204, -130, "Open-World Combat Log","scanCombatLog")
    MakeCheckbox(generalPane, 14,  -154, "Hide When Empty",      "hideWhenEmpty")

    MakeSlider(generalPane, 16,  -184, 174, "Scan Range",        "range",            15, 60,   1,   "%dm")
    MakeSlider(generalPane, 206, -184, 174, "Max Rows / Column", "maxRows",          4,  25,   1,   "%d")
    MakeSlider(generalPane, 16,  -230, 174, "Pile-On Alert",     "pileThreshold",    2,  6,    1,   "x%d+")
    MakeSlider(generalPane, 206, -230, 174, "Sighting Hold",     "sightHoldSeconds", 3.0, 20.0, 1.0, "%.0fs")

    --------------------------------------------------------
    -- Tab 2: UI & Appearance
    --------------------------------------------------------
    MakeCheckbox(uiPane, 14,  -10, "Show Title Bar",       "showTitleBar")
    MakeCheckbox(uiPane, 204, -10, "Show HP Bar Fills",    "showHPBars")
    MakeCheckbox(uiPane, 14,  -34, "Hot Targets Strip",    "showAlertStrip")
    MakeCheckbox(uiPane, 204, -34, "Fade Out of Combat",   "fadeOOC")

    local layoutBtn = MakeButton(uiPane, 14, -64, 240, 22, "Layout: Side-by-Side", function()
        ns.commands.layout()
        controls.refresh()
    end)
    local swapBtn = MakeButton(uiPane, 260, -64, 122, 22, "Swap Order", function()
        ns.commands.swap()
    end)
    controls[#controls + 1] = function()
        local pair = ns.db.swapOrder and "Friendlies | Hostiles" or "Hostiles | Friendlies"
        local stackPair = ns.db.swapOrder and "Friendlies over Hostiles" or "Hostiles over Friendlies"
        layoutBtn:SetText(ns.db.layout == "side"
            and ("Side-by-Side (" .. pair .. ")")
            or  ("Stacked (" .. stackPair .. ")"))
        swapBtn:SetText(ns.db.swapOrder and "Order: F -> H" or "Order: H -> F")
    end

    local pctFmt = function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end
    MakeSlider(uiPane, 16,  -100, 174, "Board Scale",        "scale",     0.6,  1.8, 0.05, "%.2fx")
    MakeSlider(uiPane, 206, -100, 174, "Background Opacity", "bgAlpha",   0.15, 1.0, 0.05, pctFmt)
    MakeSlider(uiPane, 16,  -148, 174, "Font Size",          "fontSize",  8,    14,  1,    "%dpt")
    MakeSlider(uiPane, 206, -148, 174, "Row Height",         "rowHeight", 15,   28,  1,    "%dpx")
    MakeSlider(uiPane, 16,  -196, 174, "Column Width",       "colWidth",     170,  300, 4,    "%dpx")
    MakeSlider(uiPane, 206, -196, 174, "OOC Fade Alpha",     "oocAlpha",     0.15, 1.0, 0.05, pctFmt)
    MakeSlider(uiPane, 16,  -244, 174, "Anti-Flicker Hold",  "graceSeconds", 0.0,  4.0, 0.5,  "%.1fs")

    --------------------------------------------------------
    -- Shared Bottom Bar
    --------------------------------------------------------
    local bSep = f:CreateTexture(nil, "ARTWORK")
    bSep:SetColorTexture(THEME.border[1], THEME.border[2], THEME.border[3], 0.7)
    bSep:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 58)
    bSep:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 58)
    bSep:SetHeight(1)

    local testBtn = MakeButton(f, 16, -412, 118, 24, "Test Preview", function()
        ns.commands.test()
    end)
    controls[#controls + 1] = function()
        testBtn:SetText(ns.Scanner.IsTestMode() and "Stop Preview" or "Test Preview")
    end

    MakeButton(f, 141, -412, 118, 24, "Reset Pos", function()
        if ns.Board and ns.Board.ResetPosition then ns.Board.ResetPosition() end
        ns.Print("Board position reset.")
    end)

    MakeButton(f, 266, -412, 118, 24, "Defaults", function()
        ns.commands.reset()
    end)

    local tip = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    tip:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 10)
    tip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 10)
    tip:SetJustifyH("LEFT")
    tip:SetText("Tip: Turn on Enemy (V) / Friendly (Shift+V) nameplates. Use /sb debug if a mob doesn't show.")

    function controls.refresh()
        if not ns.db then return end
        for i = 1, #controls do
            controls[i]()
        end
    end

    f:Hide()
    optFrame = f
    return f
end

function ns.OpenOptions()
    local f = BuildOptions()
    if f:IsShown() then
        f:Hide()
    else
        controls.refresh()
        f:Show()
    end
end
