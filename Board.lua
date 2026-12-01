-- SkirmishBoard Board: hybrid live non-secure tactical board + decoupled combat-safe
-- SecureActionButtonTemplate click-to-target overlay.
-- Visual layer updates 100% live in combat (zero freeze, zero taint); bound slots stay
-- pinned in combat so clicking a row ALWAYS targets the exact unit shown on that row.
local _, ns = ...

local issecret = ns.issecret
local THEME = ns.THEME

local Board = {}
ns.Board = Board

local MAX_POOL = 25
local TITLE_H = 22
local ALERT_H = 20
local COL_HEAD_H = 18
local ROW_GAP = 1
local PAD = 6
local COL_GAP = 6

local isDragging = false
local lastSnap = nil
local appliedStyleSig = ""
local lastScale, lastBgAlpha, lastAlpha, lastFrameMouse = nil, nil, nil, nil
local combatLockedBodyTop = nil
local combatLockedSecondY = nil

------------------------------------------------------------
-- Stable Anchor Frame (NEVER resized or touched in combat!)
------------------------------------------------------------
local anchorFrame = CreateFrame("Frame", "SkirmishBoardFrame", UIParent)
anchorFrame:SetSize(1, 1)
anchorFrame:SetFrameStrata("MEDIUM")
anchorFrame:SetClampedToScreen(true)
anchorFrame:SetMovable(true)
anchorFrame:SetPoint("CENTER", UIParent, "CENTER", 320, 60)

------------------------------------------------------------
-- Non-Secure Visual Board Frame (freely resizes/updates in combat)
------------------------------------------------------------
local frame = CreateFrame("Frame", "SkirmishBoardVisualFrame", UIParent, ns.BACKDROP_TEMPLATE)
frame:SetFrameStrata("MEDIUM")
frame:SetFrameLevel(2)
frame:SetPoint("TOPLEFT", anchorFrame, "TOPLEFT", 0, 0)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")

if frame.SetBackdrop then
    frame:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(THEME.bg[1], THEME.bg[2], THEME.bg[3], THEME.bg[4])
    frame:SetBackdropBorderColor(THEME.border[1], THEME.border[2], THEME.border[3], THEME.border[4])
end

local function StartDrag()
    if ns.db and not ns.db.locked and not InCombatLockdown() then
        isDragging = true
        anchorFrame:StartMoving()
    end
end

local function StopDrag()
    if not isDragging then return end
    anchorFrame:StopMovingOrSizing()
    isDragging = false
    if ns.db then
        local point, _, relPoint, x, y = anchorFrame:GetPoint(1)
        if point and relPoint and x and y then
            ns.db.pos = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) }
        end
    end
    if lastSnap then Board.Render(lastSnap) end
end

frame:SetScript("OnDragStart", ns.Protect(StartDrag))
frame:SetScript("OnDragStop", ns.Protect(StopDrag))
frame:SetScript("OnHide", ns.Protect(StopDrag))

------------------------------------------------------------
-- Title Bar (always draggable when unlocked, even with Click-to-Target on)
------------------------------------------------------------
local titleBar = CreateFrame("Frame", nil, frame)
titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
titleBar:SetHeight(TITLE_H)
titleBar:EnableMouse(true)
titleBar:RegisterForDrag("LeftButton")
titleBar:SetScript("OnDragStart", ns.Protect(StartDrag))
titleBar:SetScript("OnDragStop", ns.Protect(StopDrag))

local titleBg = titleBar:CreateTexture(nil, "ARTWORK")
titleBg:SetColorTexture(THEME.headerBg[1], THEME.headerBg[2], THEME.headerBg[3], THEME.headerBg[4])
titleBg:SetAllPoints()

local titleText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
titleText:SetPoint("LEFT", titleBar, "LEFT", 7, 0)
titleText:SetTextColor(THEME.gold[1], THEME.gold[2], THEME.gold[3])
titleText:SetText("SKIRMISH BOARD")

local rangeText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
rangeText:SetPoint("LEFT", titleText, "RIGHT", 6, 0)
rangeText:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
rangeText:SetText("30m")

local statusText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
statusText:SetPoint("RIGHT", titleBar, "RIGHT", -7, 0)
statusText:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
statusText:SetText("")

------------------------------------------------------------
-- Hot Targets Alert Strip ("who's getting jacked up")
------------------------------------------------------------
local alertBar = CreateFrame("Frame", nil, frame)
alertBar:SetHeight(ALERT_H)
alertBar:Hide()

local alertBg = alertBar:CreateTexture(nil, "BACKGROUND")
alertBg:SetAllPoints()
alertBg:SetColorTexture(0.20, 0.05, 0.05, 0.85)

local alertLine = alertBar:CreateTexture(nil, "ARTWORK")
alertLine:SetColorTexture(THEME.hostile[1], THEME.hostile[2], THEME.hostile[3], 0.75)
alertLine:SetPoint("BOTTOMLEFT", alertBar, "BOTTOMLEFT", 0, 0)
alertLine:SetPoint("BOTTOMRIGHT", alertBar, "BOTTOMRIGHT", 0, 0)
alertLine:SetHeight(1)

local peelText = alertBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
peelText:SetPoint("LEFT", alertBar, "LEFT", 7, 0)
peelText:SetJustifyH("LEFT")
if peelText.SetWordWrap then peelText:SetWordWrap(false) end

local killText = alertBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
killText:SetPoint("RIGHT", alertBar, "RIGHT", -7, 0)
killText:SetJustifyH("RIGHT")
if killText.SetWordWrap then killText:SetWordWrap(false) end

------------------------------------------------------------
-- Column Builder, Visual Rows & Decoupled Secure Buttons
------------------------------------------------------------
local function CreateRow(parent)
    local r = CreateFrame("Frame", nil, parent)
    r:SetHeight(19)

    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(THEME.rowEven[1], THEME.rowEven[2], THEME.rowEven[3], THEME.rowEven[4])

    -- Subtle HP StatusBar behind row text (handles secret HP values safely in C)
    r.hpBar = CreateFrame("StatusBar", nil, r)
    r.hpBar:SetAllPoints()
    r.hpBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
    r.hpBar:SetMinMaxValues(0, 1)
    r.hpBar:SetValue(1)
    r.hpBar:SetFrameLevel(r:GetFrameLevel())

    local overlay = CreateFrame("Frame", nil, r)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(r:GetFrameLevel() + 2)

    -- Hover highlight (driven by secure click overlay OnEnter/OnLeave)
    r.hover = overlay:CreateTexture(nil, "BACKGROUND")
    r.hover:SetAllPoints()
    r.hover:SetColorTexture(1, 1, 1, 0.12)
    r.hover:Hide()

    -- Current target top/bottom subtle highlight
    r.curTarget = overlay:CreateTexture(nil, "BORDER")
    r.curTarget:SetAllPoints()
    r.curTarget:SetColorTexture(1, 0.92, 0.45, 0.13)
    r.curTarget:Hide()

    r.accent = overlay:CreateTexture(nil, "ARTWORK")
    r.accent:SetPoint("TOPLEFT", overlay, "TOPLEFT", 0, 0)
    r.accent:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 0, 0)
    r.accent:SetWidth(2)
    r.accent:SetColorTexture(1, 1, 1, 0)

    r.heat = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.heat:SetPoint("LEFT", overlay, "LEFT", 4, 0)
    r.heat:SetWidth(24)
    r.heat:SetJustifyH("LEFT")

    r.name = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("LEFT", r.heat, "RIGHT", 2, 0)
    r.name:SetWidth(94)
    r.name:SetJustifyH("LEFT")
    if r.name.SetWordWrap then r.name:SetWordWrap(false) end

    r.target = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.target:SetPoint("LEFT", r.name, "RIGHT", 4, 0)
    r.target:SetPoint("RIGHT", overlay, "RIGHT", -4, 0)
    r.target:SetJustifyH("RIGHT")
    if r.target.SetWordWrap then r.target:SetWordWrap(false) end

    r:Hide()
    return r
end

local function CreateSecureButton(prefix, index, row)
    local b = CreateFrame("Button", "SkirmishBoardSec" .. prefix .. index, UIParent, "SecureActionButtonTemplate")
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(15)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetScript("OnEnter", function()
        if row and row.hover then row.hover:Show() end
    end)
    b:SetScript("OnLeave", function()
        if row and row.hover then row.hover:Hide() end
    end)
    b:Hide()
    return b
end

local function CreateColumn(prefix, title, color)
    local col = CreateFrame("Frame", nil, frame)

    col.bar = col:CreateTexture(nil, "ARTWORK")
    col.bar:SetColorTexture(color[1], color[2], color[3], 0.95)
    col.bar:SetPoint("TOPLEFT", col, "TOPLEFT", 0, 0)
    col.bar:SetPoint("TOPRIGHT", col, "TOPRIGHT", 0, 0)
    col.bar:SetHeight(2)

    col.header = col:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    col.header:SetPoint("TOPLEFT", col, "TOPLEFT", 2, -4)
    col.header:SetTextColor(color[1], color[2], color[3])
    col.header:SetText(title)

    col.empty = col:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    col.empty:SetPoint("TOPLEFT", col, "TOPLEFT", 4, -(COL_HEAD_H + 3))
    col.empty:SetPoint("TOPRIGHT", col, "TOPRIGHT", -4, -(COL_HEAD_H + 3))
    col.empty:SetJustifyH("LEFT")
    col.empty:SetText("None in range")
    col.empty:Hide()

    col.rows = {}
    col.secBtns = {}
    col.boundKeys = {}
    col.boundEntries = {}
    col.boundCount = 0

    for i = 1, MAX_POOL do
        local row = CreateRow(col)
        col.rows[i] = row
        col.secBtns[i] = CreateSecureButton(prefix, i, row)
    end

    return col
end

local hostileCol = CreateColumn("H", "HOSTILES (0)", THEME.hostile)
local friendlyCol = CreateColumn("F", "FRIENDLIES (0)", THEME.friendly)

------------------------------------------------------------
-- Secure Button Binding (STRICTLY OUT OF COMBAT ONLY!)
------------------------------------------------------------
local function IsStableUnitToken(tok)
    if type(tok) ~= "string" then return false end
    if tok == "player" then return true end
    if tok:find("^party%d+$") or tok:find("^raid%d+$") or tok:find("^arena%d+$") then
        return true
    end
    return false
end

local function HideAllSecureButtons()
    if InCombatLockdown() then return end
    for _, col in ipairs({ hostileCol, friendlyCol }) do
        for i = 1, MAX_POOL do
            local b = col.secBtns[i]
            if b:IsShown() then b:Hide() end
        end
        col.boundCount = 0
        for i = 1, MAX_POOL do
            col.boundKeys[i] = nil
            col.boundEntries[i] = nil
        end
    end
end

local function BindSecureSlot(btn, entry, x, y, w, h, scale)
    if InCombatLockdown() then return false end
    if not entry or entry.token == "test" then
        if btn:IsShown() then btn:Hide() end
        return false
    end

    local bound = false
    if IsStableUnitToken(entry.token) then
        btn:SetAttribute("type1", "target")
        btn:SetAttribute("unit", entry.token)
        btn:SetAttribute("macrotext1", nil)
        btn:SetAttribute("shift-type1", "focus")
        btn:SetAttribute("shift-macrotext1", nil)
        bound = true
    else
        local targetName = entry.fullName or entry.nameStr
        if type(targetName) == "string" and targetName ~= "" and not issecret(targetName) then
            targetName = targetName:gsub("[\r\n]", "")
            if targetName ~= "" then
                btn:SetAttribute("unit", nil)
                btn:SetAttribute("type1", "macro")
                btn:SetAttribute("macrotext1", "/targetexact " .. targetName)
                btn:SetAttribute("shift-type1", "macro")
                btn:SetAttribute("shift-macrotext1", "/focus " .. targetName)
                bound = true
            end
        end
    end

    if not bound then
        if btn:IsShown() then btn:Hide() end
        return false
    end

    if btn._sc ~= scale then
        btn._sc = scale
        btn:SetScale(scale)
    end
    if btn._x ~= x or btn._y ~= y or btn._w ~= w or btn._h ~= h then
        btn._x, btn._y, btn._w, btn._h = x, y, w, h
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", anchorFrame, "TOPLEFT", x, -y)
        btn:SetSize(w, h)
    end
    if not btn:IsShown() then btn:Show() end
    return true
end

------------------------------------------------------------
-- Dynamic Appearance Style (fontSize, rowHeight, colWidth)
------------------------------------------------------------
local function ApplyRowStyle(db)
    local fontSize = db.fontSize or 10
    local rowH = db.rowHeight or 19
    local colW = db.colWidth or 224
    local sig = fontSize .. ":" .. rowH .. ":" .. colW
    if sig == appliedStyleSig then return end
    appliedStyleSig = sig

    local fontPath = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    local nameW = math.max(64, math.floor((colW - 38) * 0.48))

    for _, col in ipairs({ hostileCol, friendlyCol }) do
        for i = 1, MAX_POOL do
            local r = col.rows[i]
            r:SetHeight(rowH)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", col, "TOPLEFT", 0, -(COL_HEAD_H + (i - 1) * (rowH + ROW_GAP)))
            r:SetPoint("TOPRIGHT", col, "TOPRIGHT", 0, -(COL_HEAD_H + (i - 1) * (rowH + ROW_GAP)))
            r.name:SetWidth(nameW)
            pcall(r.heat.SetFont, r.heat, fontPath, fontSize, "OUTLINE")
            pcall(r.name.SetFont, r.name, fontPath, fontSize, "OUTLINE")
            pcall(r.target.SetFont, r.target, fontPath, fontSize, "OUTLINE")
        end
    end
end

------------------------------------------------------------
-- Secret-Safe Formatting Helpers
------------------------------------------------------------
local function SetNameSafe(fs, name)
    if name == nil then
        fs:SetText("?")
        return
    end
    if not pcall(fs.SetText, fs, name) then
        fs:SetText("?")
    end
end

local function SetTargetSafe(fs, targetName)
    if targetName == nil then
        fs:SetText("—")
        return
    end
    if issecret(targetName) then
        if not pcall(fs.SetFormattedText, fs, "> %s", targetName) then
            if not pcall(fs.SetText, fs, targetName) then fs:SetText("?") end
        end
    else
        fs:SetText("> " .. tostring(targetName))
    end
end

local function SetAlertSafe(fs, prefix, entry, prefixColor)
    if not entry then
        fs:SetText("")
        return
    end
    local count = entry.incoming or 0
    if issecret(entry.name) then
        if not pcall(fs.SetFormattedText, fs, "%s %s (x%d)", prefix, entry.name, count) then
            fs:SetText(prefix .. " (x" .. count .. ")")
        end
    else
        fs:SetText(prefix .. " " .. tostring(entry.name or "?") .. " (x" .. count .. ")")
    end
    fs:SetTextColor(prefixColor[1], prefixColor[2], prefixColor[3])
end

------------------------------------------------------------
-- Row Painting
------------------------------------------------------------
local function PaintRow(row, entry, idx, db, targetsRestricted)
    local isHot = (not entry.ghost) and (not entry.outOfRangePin) and (entry.incoming >= (db.pileThreshold or 2))

    if entry.outOfRangePin or entry.ghost then
        row:SetAlpha(0.38)
    elseif entry.isDead then
        row:SetAlpha(0.45)
    elseif entry.isSighting then
        row:SetAlpha(0.78)
    else
        row:SetAlpha(1.0)
    end

    if entry.isCurrentTarget then
        row.curTarget:Show()
    else
        row.curTarget:Hide()
    end

    if isHot then
        row.bg:SetColorTexture(THEME.rowAlert[1], THEME.rowAlert[2], THEME.rowAlert[3], THEME.rowAlert[4])
    elseif entry.targetingYou then
        row.bg:SetColorTexture(THEME.rowYou[1], THEME.rowYou[2], THEME.rowYou[3], THEME.rowYou[4])
    elseif (idx % 2) == 0 then
        row.bg:SetColorTexture(THEME.rowEven[1], THEME.rowEven[2], THEME.rowEven[3], THEME.rowEven[4])
    else
        row.bg:SetColorTexture(THEME.rowOdd[1], THEME.rowOdd[2], THEME.rowOdd[3], THEME.rowOdd[4])
    end

    if db.showHPBars and not entry.noHP and not entry.outOfRangePin and entry.hp ~= nil and entry.hpMax ~= nil and not entry.isDead then
        row.hpBar:Show()
        local okMin = pcall(row.hpBar.SetMinMaxValues, row.hpBar, 0, entry.hpMax)
        local okVal = pcall(row.hpBar.SetValue, row.hpBar, entry.hp)
        if okMin and okVal then
            row.hpBar:SetStatusBarColor(entry.r, entry.g, entry.b, 0.24)
        else
            row.hpBar:Hide()
        end
    else
        row.hpBar:Hide()
    end

    local inc = entry.incoming or 0
    if inc >= 3 then
        row.accent:SetColorTexture(THEME.heat3[1], THEME.heat3[2], THEME.heat3[3], 1)
        row.heat:SetText("x" .. inc)
        row.heat:SetTextColor(THEME.heat3[1], THEME.heat3[2], THEME.heat3[3])
    elseif inc == 2 then
        row.accent:SetColorTexture(THEME.heat2[1], THEME.heat2[2], THEME.heat2[3], 0.95)
        row.heat:SetText("x2")
        row.heat:SetTextColor(THEME.heat2[1], THEME.heat2[2], THEME.heat2[3])
    elseif inc == 1 then
        row.accent:SetColorTexture(THEME.heat1[1], THEME.heat1[2], THEME.heat1[3], 0.45)
        row.heat:SetText("x1")
        row.heat:SetTextColor(THEME.heat1[1], THEME.heat1[2], THEME.heat1[3])
    elseif entry.targetingYou then
        row.accent:SetColorTexture(THEME.you[1], THEME.you[2], THEME.you[3], 0.9)
        row.heat:SetText("!")
        row.heat:SetTextColor(THEME.you[1], THEME.you[2], THEME.you[3])
    else
        row.accent:SetColorTexture(1, 1, 1, 0)
        row.heat:SetText(targetsRestricted and "?" or "")
        row.heat:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
    end

    SetNameSafe(row.name, entry.name)
    if entry.isDead or entry.outOfRangePin then
        row.name:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
    else
        row.name:SetTextColor(entry.r, entry.g, entry.b)
    end

    if entry.isDead then
        row.target:SetText("DEAD")
        row.target:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
    elseif entry.outOfRangePin then
        row.target:SetText("OUT")
        row.target:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
    elseif entry.ghost then
        row.target:SetText("...")
        row.target:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
    elseif entry.isSighting and not entry.targetingYou then
        if entry.hasTarget and entry.targetName ~= nil then
            if issecret(entry.targetName) then
                SetTargetSafe(row.target, entry.targetName)
            else
                row.target:SetText("~" .. tostring(entry.targetName))
            end
            row.target:SetTextColor(entry.tr, entry.tg, entry.tb)
        else
            row.target:SetText("SPOTTED")
            row.target:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
        end
    elseif entry.hasTarget then
        SetTargetSafe(row.target, entry.targetName)
        row.target:SetTextColor(entry.tr, entry.tg, entry.tb)
    else
        row.target:SetText("—")
        row.target:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
    end

    row:Show()
end

------------------------------------------------------------
-- Positioning (ONLY on load / reset — never during Render ticks!)
------------------------------------------------------------
local function RestorePosition()
    local db = ns.db
    if not db or isDragging or InCombatLockdown() then return end
    anchorFrame:ClearAllPoints()
    if db.pos and #db.pos == 4 then
        anchorFrame:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
    else
        anchorFrame:SetPoint("CENTER", UIParent, "CENTER", 320, 60)
    end
end

local function ApplyChrome()
    local db = ns.db
    if not db or isDragging then return end

    local sc = db.scale or 1.0
    if sc ~= lastScale and not InCombatLockdown() then
        lastScale = sc
        anchorFrame:SetScale(sc)
        frame:SetScale(sc)
    end

    local wantMouse = not db.locked
    if wantMouse ~= lastFrameMouse then
        lastFrameMouse = wantMouse
        frame:EnableMouse(wantMouse)
        titleBar:EnableMouse(wantMouse)
        statusText:SetText(db.locked and "LOCKED" or "DRAG")
    end

    local bgA = db.bgAlpha or THEME.bg[4]
    if bgA ~= lastBgAlpha and frame.SetBackdropColor then
        lastBgAlpha = bgA
        frame:SetBackdropColor(THEME.bg[1], THEME.bg[2], THEME.bg[3], bgA)
    end

    local alpha = (db.fadeOOC and not ns.inCombat and not (lastSnap and lastSnap.testMode))
        and (db.oocAlpha or 0.55) or 1.0
    if alpha ~= lastAlpha then
        lastAlpha = alpha
        frame:SetAlpha(alpha)
    end

    ApplyRowStyle(db)
end

------------------------------------------------------------
-- Combat-Safe Column Rendering + Slot Pinning
------------------------------------------------------------
local function BuildDisplayList(col, list, maxRows, inLockdown, clickEnabled)
    local cap = math.min(maxRows, MAX_POOL)

    -- Out of combat OR click-to-target disabled: use fresh sorted order directly
    if not inLockdown or not clickEnabled or col.boundCount == 0 then
        local out = {}
        local n = math.min(#list, cap)
        for i = 1, n do out[i] = list[i] end
        return out
    end

    -- In combat with bound secure buttons: pin slots 1..boundCount to their exact bound units,
    -- updating them live in-place, and append any newly arrived units below!
    local byKey = {}
    for i = 1, #list do
        local e = list[i]
        if e.key then byKey[e.key] = e end
    end

    local out = {}
    local usedKey = {}
    for i = 1, col.boundCount do
        local k = col.boundKeys[i]
        local live = k and byKey[k] or nil
        if live then
            out[i] = live
            usedKey[k] = true
        else
            local prev = col.boundEntries[i]
            out[i] = {
                key           = k,
                name          = prev and prev.name or "?",
                nameStr       = prev and prev.nameStr or "?",
                r             = prev and prev.r or 0.6,
                g             = prev and prev.g or 0.6,
                b             = prev and prev.b or 0.6,
                isHostile     = prev and prev.isHostile or false,
                isDead        = prev and prev.isDead or false,
                outOfRangePin = true,
                incoming      = 0,
                hasTarget     = false,
            }
        end
    end

    local slot = col.boundCount
    for i = 1, #list do
        if slot >= cap then break end
        local e = list[i]
        if not (e.key and usedKey[e.key]) then
            slot = slot + 1
            out[slot] = e
        end
    end
    return out
end

local function RenderColumn(col, label, list, maxRows, db, targetsRestricted, emptyHint, colX, colY, colW, inLockdown)
    local clickEnabled = db.clickToTarget and true or false
    local display = BuildDisplayList(col, list, maxRows, inLockdown, clickEnabled)
    local count = #list
    local shown = #display
    local rowH = db.rowHeight or 19
    local scale = db.scale or 1.0

    if count > shown then
        col.header:SetText(label .. " (" .. count .. ", +" .. (count - shown) .. ")")
    else
        col.header:SetText(label .. " (" .. count .. ")")
    end

    if not inLockdown then
        col.boundCount = 0
        for i = 1, MAX_POOL do
            col.boundKeys[i] = nil
            col.boundEntries[i] = nil
        end
    end

    for i = 1, MAX_POOL do
        local row = col.rows[i]
        local entry = display[i]
        if entry then
            PaintRow(row, entry, i, db, targetsRestricted)
            if not inLockdown then
                if clickEnabled then
                    local rowY = colY + COL_HEAD_H + (i - 1) * (rowH + ROW_GAP)
                    local ok = BindSecureSlot(col.secBtns[i], entry, colX, rowY, colW, rowH, scale)
                    if ok then
                        col.boundCount = i
                        col.boundKeys[i] = entry.key
                        col.boundEntries[i] = entry
                    end
                elseif col.secBtns[i]:IsShown() then
                    col.secBtns[i]:Hide()
                end
            end
        else
            row:Hide()
            if not inLockdown and col.secBtns[i]:IsShown() then
                col.secBtns[i]:Hide()
            end
        end
    end

    if shown == 0 then
        col.empty:SetText(emptyHint or "None in range")
        col.empty:Show()
        return COL_HEAD_H + rowH
    else
        col.empty:Hide()
        return COL_HEAD_H + shown * (rowH + ROW_GAP)
    end
end

function Board.Render(snap)
    lastSnap = snap
    local db = ns.db
    if not db then return end

    local inLockdown = InCombatLockdown() and true or false
    local clickEnabled = db.clickToTarget and true or false

    if not db.enabled then
        frame:Hide()
        HideAllSecureButtons()
        return
    end

    local total = #snap.hostiles + #snap.friendlies
    if db.hideWhenEmpty and total == 0 and not snap.testMode then
        if not inLockdown then
            frame:Hide()
            HideAllSecureButtons()
            return
        end
    end

    frame:Show()

    if not isDragging then
        ApplyChrome()
    end

    local topOffset = 1
    if db.showTitleBar then
        titleBar:Show()
        if snap.testMode then
            titleText:SetText("SKIRMISH [TEST]")
        else
            titleText:SetText("SKIRMISH BOARD")
        end
        local rangePrefix = snap.rangeFallback and "~" or ""
        rangeText:SetText(rangePrefix .. tostring(db.range) .. "m")
        topOffset = topOffset + TITLE_H
    else
        titleBar:Hide()
    end

    local showAlert = db.showAlertStrip and (snap.topFriendly ~= nil or snap.topHostile ~= nil)
    if showAlert then
        local w = db.colWidth or 224
        local totalW = (db.layout == "stacked") and (w + PAD * 2) or (w * 2 + COL_GAP + PAD * 2)
        local halfW = math.max(70, math.floor((totalW - 22) * 0.5))
        peelText:SetWidth(snap.topHostile and halfW or (totalW - 16))
        killText:SetWidth(snap.topFriendly and halfW or (totalW - 16))
        alertBar:ClearAllPoints()
        if inLockdown and clickEnabled and combatLockedBodyTop ~= nil and (topOffset + ALERT_H + PAD) > combatLockedBodyTop then
            -- Pop alert strip cleanly above the board during combat so bound row coordinates never shift
            alertBar:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 1, 2)
            alertBar:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -1, 2)
        else
            alertBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -topOffset)
            alertBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -topOffset)
            topOffset = topOffset + ALERT_H
        end
        alertBar:Show()
        SetAlertSafe(peelText, "PEEL:", snap.topFriendly, THEME.heat3)
        SetAlertSafe(killText, "KILL:", snap.topHostile, THEME.gold)
    else
        alertBar:Hide()
    end

    -- Keep bodyTop stable in combat when bound secure buttons are anchored below it
    local bodyTop = topOffset + PAD
    if inLockdown and clickEnabled and combatLockedBodyTop ~= nil then
        bodyTop = combatLockedBodyTop
    elseif not inLockdown then
        combatLockedBodyTop = bodyTop
    end

    local w = db.colWidth or 224
    local maxRows = db.maxRows or 12
    local friendlyHint = snap.friendlyPlatesOff and "Friendly plates off (Shift+V)" or "None in range"

    local firstCol, secondCol = hostileCol, friendlyCol
    local firstLabel, secondLabel = "HOSTILES", "FRIENDLIES"
    local firstList, secondList = snap.hostiles, snap.friendlies
    local firstHint, secondHint = "No hostiles in range", friendlyHint
    if db.swapOrder then
        firstCol, secondCol = friendlyCol, hostileCol
        firstLabel, secondLabel = "FRIENDLIES", "HOSTILES"
        firstList, secondList = snap.friendlies, snap.hostiles
        firstHint, secondHint = friendlyHint, "No hostiles in range"
    end

    local firstX, firstY = PAD, bodyTop
    local firstCap = maxRows
    if db.layout == "stacked" and inLockdown and clickEnabled and secondCol.boundCount > 0 then
        firstCap = math.max(firstCol.boundCount, 1)
    end

    local firstH = RenderColumn(firstCol, firstLabel, firstList, firstCap, db, snap.targetsRestricted, firstHint, firstX, firstY, w, inLockdown)

    local secondX, secondY
    if db.layout == "stacked" then
        secondX = PAD
        secondY = bodyTop + firstH + 8
        if inLockdown and clickEnabled and combatLockedSecondY ~= nil and secondCol.boundCount > 0 then
            secondY = combatLockedSecondY
        elseif not inLockdown then
            combatLockedSecondY = secondY
        end
    else
        secondX = PAD + w + COL_GAP
        secondY = bodyTop
        if not inLockdown then combatLockedSecondY = nil end
    end

    local secondH = RenderColumn(secondCol, secondLabel, secondList, maxRows, db, snap.targetsRestricted, secondHint, secondX, secondY, w, inLockdown)

    if isDragging then return end

    firstCol:ClearAllPoints()
    secondCol:ClearAllPoints()

    if db.layout == "stacked" then
        firstCol:SetPoint("TOPLEFT", frame, "TOPLEFT", firstX, -firstY)
        firstCol:SetSize(w, firstH)

        secondCol:SetPoint("TOPLEFT", frame, "TOPLEFT", secondX, -secondY)
        secondCol:SetSize(w, secondH)

        frame:SetSize(w + PAD * 2, secondY + secondH + PAD)
    else
        firstCol:SetPoint("TOPLEFT", frame, "TOPLEFT", firstX, -firstY)
        firstCol:SetSize(w, firstH)

        secondCol:SetPoint("TOPLEFT", frame, "TOPLEFT", secondX, -secondY)
        secondCol:SetSize(w, secondH)

        local tall = math.max(firstH, secondH)
        frame:SetSize(w * 2 + COL_GAP + PAD * 2, bodyTop + tall + PAD)
    end
end

function Board.ResetPosition()
    if ns.db then ns.db.pos = nil end
    RestorePosition()
end

ns.Scanner.OnUpdate(function(snap)
    Board.Render(snap)
end)

ns.OnCombatChange(function(inCombat)
    ApplyChrome()
    -- Leaving combat: immediately re-sort & re-bind all secure click buttons
    if not inCombat then
        combatLockedBodyTop = nil
        combatLockedSecondY = nil
        if ns.Scanner and ns.Scanner.ScanNow then
            ns.Scanner.ScanNow()
        end
    end
end)

ns.OnSettingsChanged(function()
    if ns.db and not ns.db.clickToTarget then
        HideAllSecureButtons()
    end
    ApplyChrome()
    if lastSnap then Board.Render(lastSnap) end
end)

ns.OnLoad(function()
    RestorePosition()
    ApplyChrome()
end)
