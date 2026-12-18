-- The controller bar in Edit Mode (owner 2026-12-17: "there is actually no way to move the gamepad action bar like
-- you can in Forever"). Forever's bar is an Edit Mode system (EditModeGamepadMainActionBarSystemTemplate). Here it
-- cannot be one: Retail's Edit Mode hides a registered system the active layout lacks (EditModeManager.lua:1495-1504)
-- and every keyboard-and-mouse layout is reconciled with Modern at login, which drops that system (:895-904,
-- :811-814); measured 2026-12-17, probe a7024a1: the bar was gone in and out of Edit Mode.
-- So the bar gets its own selection box, built the way Blizzard builds a system's (EditModeSystemTemplates.xml:11-41,
-- EditModeSystemTemplates.lua:3338-3461): Blizzard's EditModeSystemSelectionLayout with the blue
-- "editmode-actionbar-highlight" kit, the yellow "editmode-actionbar-selected" kit once clicked, the mouse-over copy
-- at 0.4 alpha, "Click to edit" / the system's name as its label. It follows Edit Mode's own notices (EventRegistry
-- "EditMode.Enter" / "EditMode.Exit" / "EditMode.SavedLayouts", EditModeManager.lua:105, 124, 1659) and reads Edit
-- Mode's state (grid, snap, its buttons). Its only write is the enabled state of Edit Mode's Save and Revert All
-- Changes buttons (owner 2026-12-17: Save should light for our move like for any element): a widget call, the same
-- one Blizzard makes (SetHasActiveChanges, :272-281), never a write to Edit Mode's tables or hasActiveChanges.
-- A move is pending until Edit Mode's Save (SaveLayouts -> "EditMode.SavedLayouts"), dropped by Revert All Changes
-- (seen as a click on that button: RevertAllChanges sends no notice) or by leaving Edit Mode without saving.
-- ⚠ Leaving with only our move unsaved gives no "unsaved changes" prompt: Edit Mode asks only about its own
-- (HasActiveChanges), and setting that flag from here would taint Edit Mode.
-- Positions are kept per Edit Mode layout (by name). Blizzard's elements cannot snap to this box (their snapping
-- only knows registered systems).
local _, NS = ...
-- luacheck: globals EditModeManagerFrame HUD_EDIT_MODE_GAMEPAD_MAIN_ACTION_BAR_LABEL
-- luacheck: globals HUD_EDIT_MODE_INSTRUCTIONS_CLICK_TO_EDIT GameFontHighlightLarge NineSliceUtil PixelUtil
-- luacheck: globals HUD_EDIT_MODE_REVERT_CHANGES HUD_EDIT_MODE_RESET_POSITION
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
local SNAP = 8           -- units: snap range when Edit Mode's own (EditModeMagnetismManager.magnetismRange) is unread
-- The bar's default spot (MainActionBarFrame.xml: BOTTOM of UIParent, +110; Forever's preset).
local DEFAULT_X, DEFAULT_Y = 0, 110

local box, selected
local SetSelected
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

-- The bar's own Edit Mode settings, Forever's (owner 2026-12-17: Forever's dialog has them, ours did not):
-- EditModeSettingDisplayInfo.lua:1520-1553 (order, labels), EditModeSystemTemplates.lua:1278-1316
-- (EditModeGamepadMainActionBarSystemMixin: each setter, then its refresh when the value changed), defaults from the
-- bar's own OnLoad (MainActionBarFrame.lua, Forever's preset). Kept per Edit Mode layout as the position is, only
-- where they differ from the default.
local SETTINGS = {
    { key = "compact", label = _G.GAMEPAD_TOGGLE_COMPACT_ACTION_BAR or "Use Compact Action Bar",
      set = "SetUseCompactLayout", refresh = "RefreshCompactLayout", default = false },
    { key = "showEmpty", label = _G.GAMEPAD_SHOW_EMPTY_ACTIONBARS or "Show Empty Action Bars",
      set = "SetShowEmptyBars", refresh = "RefreshSecondaryActionbarVisibility", default = true },
    { key = "prompts", label = _G.GAMEPAD_ACTION_BAR_INPUT_PROMPT_TOGGLE or "Show Input Prompts",
      set = "SetShowButtonPrompts", refresh = "RefreshActiveActionBar", default = false },
    { key = "highlight", label = _G.GAMEPAD_ACTION_BAR_HIGHLIGHT_TOGGLE or "Show Action Bar Highlight",
      set = "SetShowHighlight", refresh = "RefreshActiveActionBar", default = true },
    { key = "expand", label = _G.GAMEPAD_ACTION_BAR_SCALING_TOGGLE or "Enable Action Bar Scaling",
      set = "SetShouldExpand", refresh = "RefreshActiveActionBar", default = true },
}

local function SavedSettings()
    local db = DB()
    local s = db and db.barSettings and db.barSettings[LayoutName()] or {}
    local out = {}
    for _, d in ipairs(SETTINGS) do
        if s[d.key] == nil then out[d.key] = d.default else out[d.key] = s[d.key] end
    end
    return out
end

local function SameSettings(a, b)
    for _, d in ipairs(SETTINGS) do if a[d.key] ~= b[d.key] then return false end end
    return true
end

-- TEMPORARY (test branch, owner 2026-12-18: in Edit Mode the settings show only after leaving it): one chat line
-- per Edit Mode enter and per setting change, with what the top bar is after the refresh, and any refresh error.
local function Trace(what, err)
    local bar = Bar()
    local pu = bar and bar.PageUnit
    local top = pu and pu.actionBars and pu.actionBars.topBar
    if not top then return end
    local icon = top.Left and top.Left.ActionButton1 and top.Left.ActionButton1.ButtonIcon
    local line = ("%s bar %s: editModeActive=%s usable=%s activeTop=%s scaledUp=%s focus=%s"
        .. " icon=%s prompts=%s expand=%s%s"):format(date("%H:%M:%S"), what, tostring(bar.editModeActive),
        tostring(top.IsActionBarUsable and top:IsActionBarUsable()), tostring(pu.activeBar == top),
        tostring(top.actionBarScaledUp), tostring(top.BackgroundFocus:IsShown()), tostring(icon and icon:IsShown()),
        tostring(bar.showButtonIcons), tostring(bar.shouldExpand), err and (" ERR " .. tostring(err)) or "")
    print("|cff33ff99[Gamepad TEST]|r " .. line)
    -- Kept across a /reload (owner 2026-12-18: the reload cleared chat before it could be read).
    local db = DB()
    if db then
        db.editModeTrace = db.editModeTrace or {}
        table.insert(db.editModeTrace, line)
        while #db.editModeTrace > 40 do table.remove(db.editModeTrace, 1) end
    end
end

local function ApplySettings(values)
    local bar = Bar()
    if not bar then return end
    if InCombatLockdown() then NS.AfterCombat(box or bar, "settings", function() ApplySettings(values) end); return end
    local err
    for _, d in ipairs(SETTINGS) do
        if type(bar[d.set]) == "function" then
            local old = bar[d.set](bar, values[d.key])
            if old ~= values[d.key] and type(bar[d.refresh]) == "function" then
                local ok, e = pcall(bar[d.refresh], bar)
                if not ok then err = e end
            end
        end
    end
    Trace("settings", err)
end
NS.ApplyGamepadBarSettings = function() ApplySettings(SavedSettings()) end

-- The bar's BOTTOM against UIParent's, in UIParent units.
local function Offsets()
    local bar = Bar()
    local l, b, w = bar:GetLeft(), bar:GetBottom(), bar:GetWidth()
    local s = bar:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local pw = UIParent:GetWidth()
    return (l + w / 2) * s - pw / 2, b * s
end

-- Edit Mode's grid: lines through its centre every gridSpacing units (EditModeManager.lua:1787-1830 UpdateGrid).
-- Returns the snapped offsets and the grid line each axis snaps to (UIParent units from its centre, or nil).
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
    local pw, ph = UIParent:GetWidth(), UIParent:GetHeight()
    local range = (_G.EditModeMagnetismManager and _G.EditModeMagnetismManager.magnetismRange) or SNAP
    local function Nearest(v, centre)
        local n = math.floor((v - centre) / spacing + 0.5)
        return centre + n * spacing
    end
    -- x is the bar's centre from the screen's centre; its edges are x -+ w/2.
    local best, dx, lineX = range, nil, nil
    for _, edge in ipairs({ x - w / 2, x, x + w / 2 }) do
        local abs = pw / 2 + edge
        local target = Nearest(abs, cx)
        local d = target - abs
        if math.abs(d) < best then best, dx, lineX = math.abs(d), d, target - pw / 2 end
    end
    best = range
    local dy, lineY
    for _, edge in ipairs({ y, y + h / 2, y + h }) do
        local target = Nearest(edge, cy)
        local d = target - edge
        if math.abs(d) < best then best, dy, lineY = math.abs(d), d, target - ph / 2 end
    end
    return x + (dx or 0), y + (dy or 0), lineX, lineY
end

-- Edit Mode's snap preview while dragging: red lines on the grid lines the bar will snap to (EditModeManager.lua
-- RefreshSnapPreviewLines; EditModeTemplates.xml MagnetismPreviewLineTemplate red, EditModeTemplates.lua:190-258
-- 1.5 px, full screen, HIGH strata like its MagnetismPreviewLinesContainer, EditModeManager.xml:55).
local preview, lineV, lineH
local function PreviewLine()
    local l = preview:CreateLine(nil, "OVERLAY")
    l:SetColorTexture(1, 0, 0, 1)
    l:Hide()
    return l
end
local function ShowLine(l, vertical, offset)
    if not offset then l:Hide(); return end
    if vertical then
        l:SetStartPoint("TOP", UIParent, offset, 0)
        l:SetEndPoint("BOTTOM", UIParent, offset, 0)
    else
        l:SetStartPoint("LEFT", UIParent, 0, offset)
        l:SetEndPoint("RIGHT", UIParent, 0, offset)
    end
    l:SetThickness(PixelUtil.GetNearestPixelSize(1.5, l:GetEffectiveScale(), 1.5))
    l:Show()
end
local function UpdatePreview()
    local _, _, lx, ly = SnapToGrid(Offsets())
    ShowLine(lineV, true, lx)
    ShowLine(lineH, false, ly)
end
local function HidePreview()
    if preview then
        preview:SetScript("OnUpdate", nil)
        lineV:Hide()
        lineH:Hide()
    end
end

-- The settings dialog a selected system gets (EditModeDialogs.xml:254-329 EditModeSystemSettingsDialog): the
-- system's name, Revert Changes (EditModeSystemSettingsDialogButtonTemplate, 180x28), a divider, and Reset To Default
-- Position (EditModeSystemSettingsDialogExtraButtonTemplate, 330x28; EditModeSystemTemplates.lua:538-547, enabled
-- only away from the default). Blizzard's dialog belongs to Edit Mode, so this is our own copy, at its default spot
-- (BOTTOMRIGHT of UIParent -250, 200: EditModeSystemTemplates.lua:434). Revert Changes puts the bar back where it
-- was when Edit Mode opened.
local dialog, entry, pending
local entrySettings, pendingSettings   -- the settings when Edit Mode opened / changed this session
local function IsAt(x, y, px, py) return math.abs(x - px) < 0.5 and math.abs(y - py) < 0.5 end

-- Where the bar is in this Edit Mode session: the pending move, else the saved spot.
local function Current()
    if pending then return pending[1], pending[2] end
    return Saved()
end
local function CurrentSettings() return pendingSettings or SavedSettings() end
local function HasPendingMove()
    if pendingSettings and not SameSettings(pendingSettings, SavedSettings()) then return true end
    if not pending then return false end
    local x, y = Saved()
    return not IsAt(pending[1], pending[2], x, y)
end

-- Edit Mode's Save / Revert All Changes lit while our move is pending; Blizzard sets them from its own changes
-- whenever those change (SetHasActiveChanges), so they are re-lit each frame while ours is pending.
local function LightSave()
    local mgr = EditModeManagerFrame
    if not (mgr and HasPendingMove()) then return end
    for _, b in ipairs({ mgr.SaveChangesButton, mgr.RevertAllChangesButton }) do
        if b and not b:IsEnabled() then b:SetEnabled(true) end
    end
end
local function UnlightSave()
    local mgr = EditModeManagerFrame
    if not (mgr and mgr.HasActiveChanges) or mgr:HasActiveChanges() then return end
    for _, b in ipairs({ mgr.SaveChangesButton, mgr.RevertAllChangesButton }) do
        if b and b:IsEnabled() then b:SetEnabled(false) end
    end
end

local function RefreshDialog()
    if not (dialog and dialog:IsShown()) then return end
    local x, y = Current()
    local values = CurrentSettings()
    for _, row in ipairs(dialog.rows) do row.Button:SetChecked(values[row.key] and true or false) end
    dialog.Revert:SetEnabled((entry and not IsAt(x, y, entry[1], entry[2]))
        or (entrySettings and not SameSettings(values, entrySettings)) or false)
    dialog.Reset:SetEnabled(not IsAt(x, y, DEFAULT_X, DEFAULT_Y))
end

-- Moves the bar for this session (saved by Edit Mode's Save).
local function Keep(x, y)
    pending = { x, y }
    Place(x, y)
    if HasPendingMove() then LightSave() else UnlightSave() end
    RefreshDialog()
end

local function Commit()
    if not HasPendingMove() then pending, pendingSettings = nil, nil; return end
    local db = DB()
    if db and pending then
        db.barPositions = db.barPositions or {}
        local x, y = pending[1], pending[2]
        db.barPositions[LayoutName()] = not IsAt(x, y, DEFAULT_X, DEFAULT_Y) and { x = x, y = y } or nil
    end
    if db and pendingSettings then
        local keep
        for _, d in ipairs(SETTINGS) do
            if pendingSettings[d.key] ~= d.default then
                keep = keep or {}
                keep[d.key] = pendingSettings[d.key]
            end
        end
        db.barSettings = db.barSettings or {}
        db.barSettings[LayoutName()] = keep
    end
    pending, pendingSettings = nil, nil
    entry, entrySettings = { Saved() }, SavedSettings()
    RefreshDialog()
end

local function Drop()
    pending, pendingSettings = nil, nil
    Place(Saved())
    ApplySettings(SavedSettings())
    RefreshDialog()
end

-- A setting changed for this session (saved by Edit Mode's Save, as a move is).
local function KeepSettings(values)
    pendingSettings = values
    ApplySettings(values)
    if HasPendingMove() then LightSave() else UnlightSave() end
    RefreshDialog()
end

local function Button(parent, template, w, text, onClick)
    local b = CreateFrame("Button", nil, parent, template)
    b:SetSize(w, 28)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function BuildDialog()
    dialog = CreateFrame("Frame", "VUIGP_GamepadBarEditDialog", UIParent)
    dialog:SetSize(370, 151 + #SETTINGS * 34 + 5)   -- Revert Changes 175 lower than with no settings
    dialog:SetFrameStrata("DIALOG")
    dialog:SetFrameLevel(200)
    dialog:EnableMouse(true)
    dialog:SetMovable(true)
    dialog:SetClampedToScreen(true)
    dialog:RegisterForDrag("LeftButton")
    dialog:SetScript("OnDragStart", dialog.StartMoving)
    dialog:SetScript("OnDragStop", dialog.StopMovingOrSizing)
    dialog:Hide()
    dialog.Border = CreateFrame("Frame", nil, dialog, "DialogBorderTranslucentTemplate")
    dialog.Title = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
    dialog.Title:SetPoint("TOP", 0, -15)
    dialog.Title:SetText(NAME)
    dialog.CloseButton = CreateFrame("Button", nil, dialog, "UIPanelCloseButton")
    dialog.CloseButton:SetPoint("TOPRIGHT")
    dialog.CloseButton:SetScript("OnClick", function() SetSelected(false) end)
    -- The settings, as Blizzard's dialog lists them (EditModeDialogs.xml:286-301: a VerticalLayoutFrame 12 under
    -- the title, spacing 2; EditModeSettingCheckboxTemplate rows, 32 high), then Revert Changes 12 below.
    dialog.rows = {}
    local y = -47
    for i, d in ipairs(SETTINGS) do
        local row = CreateFrame("Frame", nil, dialog, "EditModeSettingCheckboxTemplate")
        row.key = d.key
        row:SetSize(330, 32)
        row:SetPoint("TOPLEFT", 20, y)
        row.Label:SetText(d.label)
        row.OnCheckButtonClick = function(self)
            PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
            local values = {}
            for k, v in pairs(CurrentSettings()) do values[k] = v end
            values[self.key] = not values[self.key]
            KeepSettings(values)
        end
        row:Show()
        dialog.rows[i] = row
        y = y - 32 - 2
    end
    dialog.Revert = Button(dialog, "UIPanelButtonTemplate", 180, HUD_EDIT_MODE_REVERT_CHANGES or "Revert Changes",
        function()
            Keep(entry[1], entry[2])
            if entrySettings then KeepSettings(entrySettings) end
        end)
    dialog.Revert:SetPoint("TOPLEFT", 20, y + 2 - 12)
    dialog.Divider = dialog:CreateTexture(nil, "ARTWORK")
    dialog.Divider:SetTexture("Interface\\FriendsFrame\\UI-FriendsFrame-OnlineDivider")
    dialog.Divider:SetSize(330, 16)
    dialog.Divider:SetPoint("TOPLEFT", dialog.Revert, "BOTTOMLEFT", 0, -2)
    dialog.Reset = Button(dialog, "UIPanelButtonTemplate", 330,
        HUD_EDIT_MODE_RESET_POSITION or "Reset To Default Position", function() Keep(DEFAULT_X, DEFAULT_Y) end)
    dialog.Reset:SetPoint("TOPLEFT", dialog.Divider, "BOTTOMLEFT", 0, -2)
    -- Escape closes it, as Blizzard's does (EditModeDialogs.lua:511-521); other keys go on to the game.
    dialog:SetScript("OnKeyDown", function(self, key)
        if key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false)
            SetSelected(false)
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
end

function SetSelected(on)
    selected = on
    NineSliceUtil.ApplyLayout(box, SELECTION_LAYOUT, on and SELECTED or HIGHLIGHT)
    box.Label:SetText(on and NAME or CLICK)
    box.Label:SetShown(on or box.hover)
    if on then
        if not dialog then BuildDialog() end
        if not dialog:IsShown() then
            dialog:ClearAllPoints()
            dialog:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -250, 200)
        end
        dialog:Show()
        RefreshDialog()
    elseif dialog then
        dialog:Hide()
    end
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
        if not preview then
            preview = CreateFrame("Frame", nil, UIParent)
            preview:SetFrameStrata("HIGH")
            preview:SetAllPoints(UIParent)
            lineV, lineH = PreviewLine(), PreviewLine()
        end
        preview:SetScript("OnUpdate", UpdatePreview)
    end)
    box:SetScript("OnDragStop", function()
        local bar = Bar()
        if not bar then return end
        HidePreview()
        bar:StopMovingOrSizing()
        Keep(SnapToGrid(Offsets()))
    end)
    -- A click anywhere else deselects it, as clicking off a Blizzard system does (its dialog counts as itself).
    -- Edit Mode's Revert All Changes drops our move too (RevertAllChanges, EditModeManager.lua:1670, sends no
    -- notice, so the click on it is watched: a read of the button, nothing hooked). Not gated on the button being
    -- enabled (owner 2026-12-17: gated, Revert All did nothing to the bar; likely, unmeasured: its click runs first
    -- and Blizzard's revert turns it off). While our move is pending it is always lit (LightSave).
    box:SetScript("OnEvent", function(self, event)
        if event == "GLOBAL_MOUSE_UP" then
            local revert = EditModeManagerFrame and EditModeManagerFrame.RevertAllChangesButton
            if pending and revert and revert:IsVisible() and revert:IsMouseOver() then
                C_Timer.After(0, function() Drop(); UnlightSave() end)
            end
            return
        end
        if selected and not self:IsMouseOver() and not (dialog and dialog:IsMouseOver()) then SetSelected(false) end
    end)
    box:SetScript("OnUpdate", function()
        if pending then LightSave() end
    end)
end

-- In Edit Mode the bars count as usable, so the top bar draws as the active one (prompts, highlight, scaling) and
-- the settings show as they change (Forever EditModeGamepadMainActionBarSystemMixin:OnEditModeEnter / Exit,
-- EditModeSystemTemplates.lua:1263-1276; AreActionBarsUsable reads editModeActive). Owner 2026-12-18: only Compact
-- did anything. On leaving, the focused state is re-read so the active look goes when the bars are not usable.
local function EditModeActive(on)
    local bar = Bar()
    if not bar or InCombatLockdown() then return end
    bar.editModeActive = on or nil
    local err
    if type(bar.RefreshActiveActionBar) == "function" then
        local ok, e = pcall(bar.RefreshActiveActionBar, bar)
        if not ok then err = e end
    end
    if not on and type(bar.UpdateActionBarFocusedState) == "function" then
        pcall(bar.UpdateActionBarFocusedState, bar)
    end
    Trace(on and "enter" or "exit", err)
    -- Edit Mode's own work right after entering (binding sets, layout) can reset the bars; read again a moment later.
    if on then C_Timer.After(0.5, function() Trace("enter+0.5") end) end
end

local function Enter()
    local bar = Bar()
    if not (bar and bar:IsShown()) then return end
    EditModeActive(true)
    if not box then Build() end
    pending, pendingSettings = nil, nil
    entry, entrySettings = { Saved() }, SavedSettings()
    box:ClearAllPoints()
    box:SetAllPoints(bar)
    SetSelected(false)
    box:RegisterEvent("GLOBAL_MOUSE_DOWN")
    box:RegisterEvent("GLOBAL_MOUSE_UP")
    box:Show()
end

local function Exit()
    HidePreview()
    if dialog then dialog:Hide() end
    selected = false
    if box then
        box:UnregisterEvent("GLOBAL_MOUSE_DOWN")
        box:UnregisterEvent("GLOBAL_MOUSE_UP")
        box:Hide()
        GameTooltip:Hide()
    end
    Drop()          -- left without saving (a Save already committed it)
    EditModeActive(false)
end

if EventRegistry then
    EventRegistry:RegisterCallback("EditMode.Enter", Enter, NS)
    EventRegistry:RegisterCallback("EditMode.Exit", Exit, NS)
    EventRegistry:RegisterCallback("EditMode.SavedLayouts", Commit, NS)
end

-- The saved spot on login and whenever the layout changes (Edit Mode's layout dropdown, our own layout switch).
-- Switching layouts inside Edit Mode starts that layout's session afresh, as Blizzard's elements do.
local lastLayout
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
events:SetScript("OnEvent", function()
    C_Timer.After(0, function()
        local name = LayoutName()
        local active = EditModeManagerFrame and EditModeManagerFrame:IsEditModeActive()
        if not active then
            Place(Saved())
            ApplySettings(SavedSettings())
        elseif name ~= lastLayout then
            pending, pendingSettings = nil, nil
            entry, entrySettings = { Saved() }, SavedSettings()
            Place(Saved())
            ApplySettings(SavedSettings())
            UnlightSave()
            RefreshDialog()
        end
        lastLayout = name
    end)
end)
