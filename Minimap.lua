-- SkirmishBoard Minimap: standalone draggable minimap button (no LibDBIcon dependency).
-- Left-click: Options | Right-click: Toggle board | Shift-Left: Lock | Shift-Right: Test preview.
local _, ns = ...

local MinimapBtn = {}
ns.Minimap = MinimapBtn

local btn = nil
local dragging = false

local function GetRadius()
    if Minimap and Minimap.GetWidth then
        local w = Minimap:GetWidth()
        if type(w) == "number" and w > 40 then
            return (w * 0.5) + 8
        end
    end
    return 80
end

local function UpdatePosition()
    if not btn or not Minimap then return end
    local angle = (ns.db and ns.db.minimapAngle) or 225
    local rad = math.rad(angle)
    local r = GetRadius()
    local x = math.cos(rad) * r
    local y = math.sin(rad) * r
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function UpdateVisibility()
    if not btn then return end
    if ns.db and ns.db.showMinimap then
        btn:Show()
        UpdatePosition()
    else
        btn:Hide()
    end
end

local function CreateButton()
    if btn or not Minimap then return end

    local b = CreateFrame("Button", "SkirmishBoardMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetPoint("CENTER", b, "CENTER", 0, 1)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER", b, "CENTER", 0, 1)
    icon:SetTexture("Interface\\Icons\\Ability_DualWield")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.icon = icon

    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    b:SetScript("OnDragStart", ns.Protect(function(self)
        dragging = true
        self:SetScript("OnUpdate", ns.Protect(function()
            if not dragging or not Minimap then return end
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale() or 1
            if not mx or not my or not cx or not cy then return end
            cx, cy = cx / scale, cy / scale
            local deg = math.deg(math.atan2(cy - my, cx - mx))
            if deg < 0 then deg = deg + 360 end
            if ns.db then ns.db.minimapAngle = math.floor(deg + 0.5) end
            UpdatePosition()
        end))
    end))

    b:SetScript("OnDragStop", ns.Protect(function(self)
        dragging = false
        self:SetScript("OnUpdate", nil)
    end))

    b:SetScript("OnClick", ns.Protect(function(_, button)
        if not ns.db then return end
        local shift = IsShiftKeyDown and IsShiftKeyDown()
        if button == "LeftButton" then
            if shift then
                if ns.commands.lock then ns.commands.lock() end
            else
                if ns.OpenOptions then ns.OpenOptions() end
            end
        elseif button == "RightButton" then
            if shift then
                if ns.commands.test then ns.commands.test() end
            else
                if ns.commands.toggle then ns.commands.toggle() end
            end
        end
    end))

    b:SetScript("OnEnter", ns.Protect(function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("SkirmishBoard", 0.95, 0.78, 0.32)
        if ns.db then
            local state = ns.db.enabled and "|cff44dd66Shown|r" or "|cffff5555Hidden|r"
            local lock = ns.db.locked and "|cffffb84dLocked|r" or "|cff9aa0adUnlocked|r"
            GameTooltip:AddLine(state .. "  ·  " .. lock .. "  ·  " .. tostring(ns.db.range) .. "m", 0.85, 0.87, 0.92)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-Click: |cffffffffOpen Options|r", 0.7, 0.75, 0.82)
        GameTooltip:AddLine("Right-Click: |cffffffffShow / Hide Board|r", 0.7, 0.75, 0.82)
        GameTooltip:AddLine("Shift + Left: |cffffffffLock / Unlock (Click-Through)|r", 0.7, 0.75, 0.82)
        GameTooltip:AddLine("Shift + Right: |cffffffffToggle Test Preview|r", 0.7, 0.75, 0.82)
        GameTooltip:AddLine("Drag: |cffffffffMove around minimap|r", 0.55, 0.58, 0.65)
        GameTooltip:Show()
    end))

    b:SetScript("OnLeave", ns.Protect(function()
        if GameTooltip then GameTooltip:Hide() end
    end))

    btn = b
    UpdateVisibility()
end

ns.OnLoad(function()
    CreateButton()
    UpdateVisibility()
end)

ns.OnSettingsChanged(function()
    UpdateVisibility()
end)
