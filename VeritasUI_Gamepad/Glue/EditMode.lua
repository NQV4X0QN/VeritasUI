-- The controller bar in Edit Mode (owner 2026-12-17: "there is actually no way to move the gamepad action bar like
-- you can in Forever"). Forever's bar is an Edit Mode system (EditModeGamepadMainActionBarSystemTemplate). Here it
-- cannot be one: Retail's Edit Mode hides a registered system the active layout lacks (EditModeManager.lua:1495-1504)
-- and every keyboard-and-mouse layout is reconciled with Modern at login, which drops that system (:895-904,
-- :811-814); measured 2026-12-17, probe a7024a1: the bar was gone in and out of Edit Mode.
-- So the bar gets its own selection box, built the way Blizzard builds a system's (EditModeSystemTemplates.xml:11-41,
-- EditModeSystemTemplates.lua:3338-3461): Blizzard's EditModeSystemSelectionLayout with the blue
-- "editmode-actionbar-highlight" kit, the yellow "editmode-actionbar-selected" kit once clicked, the mouse-over copy
-- at 0.4 alpha, "Click to edit" / the system's name as its label. It never touches Edit Mode: it follows Edit Mode's
-- own notices (EventRegistry "EditMode.Enter" / "EditMode.Exit" / "EditMode.SavedLayouts", EditModeManager.lua:105,
-- 124, 1659) and only reads Edit Mode's state (grid, snap). A move is kept when Edit Mode's Save is pressed and
-- dropped when Edit Mode is left without saving, as Blizzard's own systems behave. Positions are kept per Edit Mode
-- layout (by name). Blizzard's elements cannot snap to this box (their snapping only knows registered systems).
local _, NS = ...
-- luacheck: globals EditModeManagerFrame HUD_EDIT_MODE_GAMEPAD_MAIN_ACTION_BAR_LABEL
-- luacheck: globals HUD_EDIT_MODE_INSTRUCTIONS_CLICK_TO_EDIT GameFontHighlightLarge NineSliceUtil
local VUI = _G.VeritasUI
if not VUI or VUI.IS_FOREVER then return end   -- Forever's own Edit Mode has the bar

-- EditModeSystemTemplates.lua:3338 (local there, so copied).
local SELECTION_LAYOUT = {
    ["TopRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = 8 },
    ["TopLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = 8 },
    ["BottomLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = -8 },
    ["BottomRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = -8 },
    ["TopEdge"] = { atlas = "_%s-NineSlice-EdgeTop" },
    ["BottomEdge"] = { atlas = "_%s-NineSlice-EdgeBottom" },
    ["LeftEdge"] = { atlas = "!%s-NineSlice-EdgeLeft" },
    ["RightEdge"] = { atlas = "!%s-NineSlice-EdgeRight" },
    ["Center"] = { atlas = "%s-NineSlice-Center", x = -8, y = 8, x1 = 8, y1 = -8, },
}
local HIGHLIGHT, SELECTED = "editmode-actionbar-highlight", "editmode-actionbar-selected"
local NAME = HUD_EDIT_MODE_GAMEPAD_MAIN_ACTION_BAR_LABEL or "Gamepad Action Bar"
local CLICK = HUD_EDIT_MODE_INSTRUCTIONS_CLICK_TO_EDIT or "Click to edit"
local SNAP = 10          -- units: how near a grid line an edge or centre must be to snap to it
-- The bar's default spot (MainActionBarFrame.xml: BOTTOM of UIParent, +110; Forever's preset).
local DEFAULT_X, DEFAULT_Y = 0, 110

local box, selected, pending
local function Bar() return _G.VUIGP_GamepadMainActionBarFrame end
local function DB() return _G.VeritasUI_GamepadDB end

local function LayoutName()
    local info = EditModeManagerFrame and EditModeManagerFrame.GetActiveLayoutInfo
        and EditModeManagerFrame:GetActiveLayoutInfo()
    return info and info.layoutName or "?"
end

local function Saved()
    local db = DB()
    local p = db and db.barPositions and db.barPositions[LayoutName()]
    if p then return p.x, p.y end
    return DEFAULT_X, DEFAULT_Y
end

local function Place(x, y)
    local bar = Bar()
    if not bar then return end
    if InCombatLockdown() then NS.AfterCombat(box or bar, "place", function() Place(x, y) end); return end
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOM", UIParent, "BOTTOM", x, y)
end
NS.PlaceGamepadBar = function() Place(Saved()) end

-- The bar's BOTTOM against UIParent's, in UIParent units.
local function Offsets()
    local bar = Bar()
    local l, b, w = bar:GetLeft(), bar:GetBottom(), bar:GetWidth()
    local s = bar:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local pw = UIParent:GetWidth()
    return (l + w / 2) * s - pw / 2, b * s
end

-- Edit Mode's grid: lines through its centre every gridSpacing units (EditModeManager.lua:1787-1830 UpdateGrid).
local function SnapToGrid(x, y)
    local mgr = EditModeManagerFrame
    local grid = mgr and mgr.Grid
    if not (grid and grid:IsVisible() and mgr.IsSnapEnabled and mgr:IsSnapEnabled() and grid.gridSpacing) then
        return x, y
    end
    local bar = Bar()
    local s = bar:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local gs = grid:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local cx, cy = grid:GetCenter()
    cx, cy = cx * gs, cy * gs
    local spacing = grid.gridSpacing * gs
    local w, h = bar:GetWidth() * s, bar:GetHeight() * s
    local pw = UIParent:GetWidth()
    local function Nearest(v, centre)
        local n = math.floor((v - centre) / spacing + 0.5)
        return centre + n * spacing
    end
    -- x is the bar's centre from the screen's centre; its edges are x -+ w/2.
    local best, dx = SNAP, nil
    for _, edge in ipairs({ x - w / 2, x, x + w / 2 }) do
        local abs = pw / 2 + edge
        local d = Nearest(abs, cx) - abs
        if math.abs(d) < best then best, dx = math.abs(d), d end
    end
    best = SNAP
    local dy
    for _, edge in ipairs({ y, y + h / 2, y + h }) do
        local d = Nearest(edge, cy) - edge
        if math.abs(d) < best then best, dy = math.abs(d), d end
    end
    return x + (dx or 0), y + (dy or 0)
end

local function SetSelected(on)
    selected = on
    NineSliceUtil.ApplyLayout(box, SELECTION_LAYOUT, on and SELECTED or HIGHLIGHT)
    box.Label:SetText(on and NAME or CLICK)
    box.Label:SetShown(on or box.hover)
end

local function Build()
    box = CreateFrame("Frame", "VUIGP_GamepadBarEditSelection", UIParent)
    box:SetFrameStrata("MEDIUM")
    box:SetFrameLevel(1000)
    box:SetToplevel(true)
    box:EnableMouse(true)
    box:RegisterForDrag("LeftButton")
    box:SetIgnoreParentAlpha(true)
    box:Hide()
    box.MouseOverHighlight = CreateFrame("Frame", nil, box)
    box.MouseOverHighlight:SetAllPoints()
    box.MouseOverHighlight:SetAlpha(0.4)
    box.MouseOverHighlight:Hide()
    NineSliceUtil.ApplyLayout(box.MouseOverHighlight, SELECTION_LAYOUT, HIGHLIGHT)
    for _, r in ipairs({ box.MouseOverHighlight:GetRegions() }) do
        if r.SetBlendMode then r:SetBlendMode("ADD") end
    end
    box.Label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    box.Label:SetAllPoints()
    box.Label:SetIgnoreParentScale(true)
    box:SetScript("OnMouseDown", function() SetSelected(true) end)
    box:SetScript("OnEnter", function(self)
        self.hover = true
        self.MouseOverHighlight:Show()
        self.Label:SetShown(true)
        if not selected then
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetText(NAME)
            GameTooltip:Show()
        end
    end)
    box:SetScript("OnLeave", function(self)
        self.hover = false
        self.MouseOverHighlight:Hide()
        self.Label:SetShown(selected)
        GameTooltip:Hide()
    end)
    box:SetScript("OnDragStart", function()
        local bar = Bar()
        if InCombatLockdown() or not bar then return end
        SetSelected(true)
        GameTooltip:Hide()
        bar:SetMovable(true)
        bar:SetClampedToScreen(true)
        bar:StartMoving()
    end)
    box:SetScript("OnDragStop", function()
        local bar = Bar()
        if not bar then return end
        bar:StopMovingOrSizing()
        local x, y = SnapToGrid(Offsets())
        pending = { x = x, y = y }
        Place(x, y)
    end)
    -- A click anywhere else deselects it, as clicking off a Blizzard system does.
    box:SetScript("OnEvent", function(self)
        if selected and not self:IsMouseOver() then SetSelected(false) end
    end)
end

local function Enter()
    local bar = Bar()
    if not (bar and bar:IsShown()) then return end
    if not box then Build() end
    box:ClearAllPoints()
    box:SetAllPoints(bar)
    pending = nil
    SetSelected(false)
    box:RegisterEvent("GLOBAL_MOUSE_DOWN")
    box:Show()
end

local function Exit()
    if box then
        box:UnregisterEvent("GLOBAL_MOUSE_DOWN")
        box:Hide()
        GameTooltip:Hide()
    end
    -- Left without saving: the move is dropped (Blizzard's systems revert the same way).
    pending = nil
    Place(Saved())
end

local function Save()
    if not pending then return end
    local db = DB()
    if not db then return end
    db.barPositions = db.barPositions or {}
    db.barPositions[LayoutName()] = pending
    pending = nil
end

if EventRegistry then
    EventRegistry:RegisterCallback("EditMode.Enter", Enter, NS)
    EventRegistry:RegisterCallback("EditMode.Exit", Exit, NS)
    EventRegistry:RegisterCallback("EditMode.SavedLayouts", Save, NS)
end

-- The saved spot on login and whenever the layout changes (Edit Mode's layout dropdown, our own layout switch).
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
events:SetScript("OnEvent", function()
    C_Timer.After(0, function()
        if not (EditModeManagerFrame and EditModeManagerFrame:IsEditModeActive()) then Place(Saved()) end
    end)
end)
