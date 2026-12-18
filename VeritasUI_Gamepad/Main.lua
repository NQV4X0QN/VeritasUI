-- VeritasUI_Gamepad: WoW Forever's controller UI in Retail. Blizzard/ is Blizzard's Forever code, ported by
-- port_forever.py (PORT.md); this file is the switch Retail lacks. Forever turns its controller UI on with Options >
-- Gamepad > Enable Gamepad UI (CVar InputDeviceInterfaceStyle, absent in Retail -- probe 1); here /gamepad plays the
-- same transition through VUIGP_InputUtil, and the choice is remembered.
local _, NS = ...
-- luacheck: globals C_KeyBindings C_GamePad GetBindingAction EnumerateFrames ConsoleGetAllCommands debugstack
-- luacheck: globals IsGamePadCursorControlEnabled GetBonusBarOffset C_GamepadUI C_EditMode Constants
-- luacheck: globals GAMEPAD_FACE_LEFT UnitIsGameObject C_NamePlate UnitIsInInteractRange UnitIsDead
-- luacheck: globals SetUnitCursorTexture GetPhysicalScreenSize UnitCanAttack GetCVarBool TOOLTIP_UNIT_LEVEL
-- luacheck: globals C_TooltipInfo UnitSelectionColor STANDARD_TEXT_FONT GetCameraZoom CheckInteractDistance
-- luacheck: globals SetGamePadFreeLook IsGamePadFreelookEnabled IsCursorVisible GameTooltip_SetDefaultAnchor
-- luacheck: globals GetUIPanel
local VUI = _G.VeritasUI
if not VUI then print("VeritasUI_Gamepad: VeritasUI_Lib is missing -- disabled."); return end

local TAG = "Gamepad"
local db

-- Forever's controller UI runs on Blizzard's Gamepad Edit Mode preset, which its client selects itself when the
-- Gamepad UI turns on (no Lua does it: forever Blizzard_Gamepad/Core.lua only switches back to Modern on the way
-- off). Retail refuses that preset while its interface style is keyboard and mouse (measured 2026-12-15:
-- C_EditMode.SetActiveLayout(3) left Modern active). So the controller UI gets an ordinary Account layout named
-- "Gamepad", made once from that same preset (Retail ships it: EditModePresetLayouts.lua
-- EDIT_MODE_GAMEPAD_SYSTEM_MAP), and selects it; off, the character's own layout comes back.
--
-- The preset leaves keyboard action bars 1-8 out, and Blizzard's Edit Mode hides every system a layout lacks
-- (EditModeManager.lua UpdateSystem), from its own code, so the bars are really gone (no mouse, no clicks). An
-- ordinary layout gets missing systems added back when Edit Mode reconciles layouts at login
-- (AddNewSystemsAndSettings), so each time the controller UI applies, bars 1-8 are taken out of "Gamepad" again.
-- Two places differ from the preset: the cast bar sits on Blizzard's GamepadMainActionBarFrame, which Retail never
-- creates, so it gets the same spot measured from UIParent (our bar: BOTTOM +110, 202 high, then the preset's +20);
-- and the tooltip uses Forever's corner (forever EditModePresetLayouts.lua: -9, 9; Retail's copy says -96, 96).
-- The damage meter also moves (owner 2026-12-16): the preset keeps Modern's spot, UIParent TOPLEFT 0, 0, under the
-- controller hint box (GamepadPersistentInputLegend: UIParent TOPLEFT 5, -5; its default box is 20 + 300 wide), so
-- it goes to the right of that box, tops level.
-- The player can move anything in "Gamepad" afterwards; only bars 1-8 are taken out again.
local LAYOUT_NAME = "Gamepad"
local KEYBOARD_BAR_INDICES = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true,
    [8] = true }    -- Enum.EditModeActionBarSystemIndices MainBar .. ExtraBar3; stance 11, pet 12, possess 13 stay
local function IsKeyboardBar(s)
    return s.system == Enum.EditModeSystem.ActionBar and KEYBOARD_BAR_INDICES[s.systemIndex]
end
-- Also out of "Gamepad": the micro menu (owner 2026-12-16: Forever shows none with the controller UI; every window
-- it opens is on the main radial). Edit Mode hides it like bars 1-8; the radial still clicks its buttons
-- (Glue/MenuRadial.lua), which works on hidden buttons.
local function IsStripped(s)
    return IsKeyboardBar(s) or s.system == Enum.EditModeSystem.MicroMenu
end

local function SameAnchor(a, b)
    return a and b and a.point == b.point and a.relativeTo == b.relativeTo and a.relativePoint == b.relativePoint
        and a.offsetX == b.offsetX and a.offsetY == b.offsetY
end

local DAMAGE_METER_X, DAMAGE_METER_Y = 5 + 320 + 10, -5
local function PlaceDamageMeter(a)
    a.point, a.relativeTo, a.relativePoint, a.offsetX, a.offsetY = "TOPLEFT", "UIParent", "TOPLEFT", DAMAGE_METER_X,
        DAMAGE_METER_Y
end

local function GamepadPresetSystems()
    local mgr = _G.EditModePresetLayoutManager
    if not mgr then return end
    local gamepad, modern = nil, {}
    for _, layout in ipairs(mgr:GetCopyOfPresetLayouts()) do
        if layout.layoutIndex == Enum.EditModePresetLayouts.Gamepad then gamepad = layout end
        if layout.layoutIndex == Enum.EditModePresetLayouts.Modern then
            for _, s in ipairs(layout.systems) do modern[s.system .. ":" .. tostring(s.systemIndex)] = s end
        end
    end
    if not gamepad then return end
    local systems = {}
    for _, s in ipairs(gamepad.systems) do
        if s.system ~= Enum.EditModeSystem.GamepadMainActionBar and s.system ~= Enum.EditModeSystem.GamepadInfoHud
            and not IsStripped(s) then
            local a = s.anchorInfo
            if s.system == Enum.EditModeSystem.CastBar then
                a.point, a.relativeTo, a.relativePoint, a.offsetX, a.offsetY = "BOTTOM", "UIParent", "BOTTOM", 0, 332
            elseif s.system == Enum.EditModeSystem.HudTooltip then
                a.offsetX, a.offsetY = -9, 9
            elseif s.system == Enum.EditModeSystem.DamageMeter then
                PlaceDamageMeter(a)
            end
            -- A system the preset moves must keep its anchor: "default position" puts it back at Modern's.
            local m = modern[s.system .. ":" .. tostring(s.systemIndex)]
            if not (m and SameAnchor(a, m.anchorInfo)) then s.isInDefaultPosition = false end
            systems[#systems + 1] = s
        end
    end
    return systems
end

-- Makes "Gamepad" if it is missing, takes bars 1-8 out of it, and returns its index in Edit Mode's list (the presets
-- first, then the saved layouts: C_EditMode.GetLayouts().layouts holds only the saved ones, EditModeManager.lua
-- UpdateLayoutInfo). nil and a reason when it cannot.
local function EnsureGamepadLayout()
    local info = C_EditMode.GetLayouts()
    local mgr = _G.EditModePresetLayoutManager
    if not (info and info.layouts and mgr) then return nil, "Edit Mode is not ready" end
    local numPresets = #mgr:GetCopyOfPresetLayouts()
    local pos, accountCount = nil, 0
    for i, layout in ipairs(info.layouts) do
        if layout.layoutType == Enum.EditModeLayoutType.Account then accountCount = accountCount + 1 end
        if layout.layoutName == LAYOUT_NAME then pos = i end
    end
    local changed = false
    if not pos then
        if accountCount >= Constants.EditModeConsts.EditModeMaxLayoutsPerType then
            return nil, "you already have the most Account layouts Edit Mode allows"
        end
        local systems = GamepadPresetSystems()
        if not systems then return nil, "Blizzard's Gamepad preset was not found" end
        info.layouts[#info.layouts + 1] = { layoutName = LAYOUT_NAME, layoutType = Enum.EditModeLayoutType.Account,
            systems = systems }
        pos, changed = #info.layouts, true
    else
        local keep = {}
        for _, s in ipairs(info.layouts[pos].systems) do
            if IsStripped(s) then changed = true else keep[#keep + 1] = s end
            -- A "Gamepad" made before the damage meter moved: move it once, only if it still sits at Modern's spot.
            local a = s.anchorInfo
            if s.system == Enum.EditModeSystem.DamageMeter and a and a.point == "TOPLEFT"
                and a.relativePoint == "TOPLEFT" and a.offsetX == 0 and a.offsetY == 0 then
                PlaceDamageMeter(a)
                s.isInDefaultPosition = false
                changed = true
            end
        end
        info.layouts[pos].systems = keep
    end
    if changed then C_EditMode.SaveLayouts(info) end
    return numPresets + pos, nil, changed
end

local function CharKey() return UnitName("player") .. "-" .. GetRealmName() end

-- Edit Mode hiding bars 1-8 is not the last word: Retail's ActionBarController shows Action Bar 1 itself whenever the
-- action bar state changes (ActionBarController.lua ValidateActionBarTransition: MainActionBar:Show(), then
-- MultiActionBar_Update), gated only on InputUtil.IsMKBUIEnabled(), which Retail always reports (probe 1). Owner
-- 2026-12-15: dismounting (bonus bar 5 -> none) brought Action Bar 1 back, in the top left corner because
-- "Gamepad" holds no position for it; the same call is the likely cause of the bars shown for 3 s after login.
-- Forever never shows them with the controller UI on (that gate is false there). Here they go under a hidden
-- parent while the controller UI is on, so Blizzard's Show() leaves them unseen and unclickable; turning the
-- controller UI off reloads, which puts them back. The stance bar goes with them (owner 2026-12-15: stances are on
-- the class radial, R1+R2; Forever's preset keeps Retail's stance bar, the owner does not want it).
local BAR_FRAMES = { "MainActionBar", "MultiBarBottomLeft", "MultiBarBottomRight", "MultiBarRight", "MultiBarLeft",
    "MultiBar5", "MultiBar6", "MultiBar7", "StanceBar" }
local barHider = CreateFrame("Frame")
barHider:Hide()
local function HideKeyboardBars()
    if InCombatLockdown() then NS.AfterCombat(barHider, "hide", HideKeyboardBars); return end
    for _, name in ipairs(BAR_FRAMES) do
        local bar = _G[name]
        if bar and bar:GetParent() ~= barHider then bar:SetParent(barHider) end
    end
end

local function SetGamepadLayout(on)
    local info = C_EditMode.GetLayouts()
    if not (info and info.activeLayout) then return end
    db.prevLayout = db.prevLayout or {}
    local key = CharKey()
    if on then
        local index, why = EnsureGamepadLayout()
        if not index then
            VUI.Print(TAG, "Edit Mode: no Gamepad layout -- " .. why .. ".")
            return
        end
        if info.activeLayout ~= index then db.prevLayout[key] = db.prevLayout[key] or info.activeLayout end
        C_EditMode.SetActiveLayout(index)
        HideKeyboardBars()
    elseif db.prevLayout[key] then
        C_EditMode.SetActiveLayout(db.prevLayout[key])
        db.prevLayout[key] = nil
    end
end

-- The hint box is LOW strata with its backgrounds in BACKGROUND (GamepadPersistentInputLegend.xml), and Retail's
-- damage meter is MEDIUM (parent UIParent, no strata of its own: Blizzard_DamageMeter DamageMeter.xml), so the wider
-- boxes shown while L1 / R1 are held went behind the meter next to it (owner 2026-12-16). Both move to MEDIUM above
-- the meter's levels (its windows use 1..n, DamageMeter.lua), backgrounds under their entries.
local HINT_LEVEL = 100
local function RaiseHintBox()
    local legend = _G.VUIGP_GamepadPersistentInputLegend
    if not (legend and legend.groups) or legend.vuiRaised then return end
    legend.vuiRaised = true
    legend:SetFrameStrata("MEDIUM")
    legend:SetFrameLevel(HINT_LEVEL)
    for _, group in pairs(legend.groups) do
        for _, f in ipairs(group) do
            f:SetFrameStrata("MEDIUM")
            if f.HeaderTrim then        -- a group background
                f:SetFrameLevel(HINT_LEVEL + 1)
                if f.Background then
                    f.Background:SetFrameStrata("MEDIUM")
                    f.Background:SetFrameLevel(HINT_LEVEL + 1)
                end
            else
                f:SetFrameLevel(HINT_LEVEL + 5)
            end
        end
    end
end

local function Apply()
    if VUI.IS_FOREVER then return end      -- Forever has Blizzard's own; this module is for Retail only
    RaiseHintBox()
    if not db.enabled then NS.SetPressPath(false) end
    VUIGP_InputUtil.SetGamepadUI(db.enabled)
    if db.enabled then NS.SetPressPath(true) end
    if NS.SetNavPath then NS.SetNavPath(db.enabled) end
    if NS.SetChatPromptsPath then NS.SetChatPromptsPath(db.enabled) end
    if NS.SetMenuRadialPath then NS.SetMenuRadialPath(db.enabled) end
    SetGamepadLayout(db.enabled)
end

-- Retail's own Blizzard_GamepadSharedUtility has the same stick listener as our port (same code, same frame name;
-- _G holds ours). It calls EnableGamePadStick(nil) once nothing is bound, which leaves the frame taking both
-- thumbsticks (measured 2026-12-15: both listeners stick-enabled with nothing bound, sticks dead until /gamepad axis
-- turned them off). Our copy is patched (PORT.md); Retail's is Blizzard's file, so a post-hook turns it off again
-- whenever it is left on with nothing bound, and records who enabled it so the trigger can be found and removed.
local function RetailStickListener()
    local ours, f = _G.inputBindingAxisListener, EnumerateFrames()
    while f do
        local ok, name = pcall(f.GetDebugName, f)
        if ok and name == "inputBindingAxisListener" and f ~= ours then return f end
        f = EnumerateFrames(f)
    end
end

local function IdleListener(l)
    return not (l.left and (l.left.func or l.left.waitForCentering))
        and not (l.right and (l.right.func or l.right.waitForCentering))
end

local function NoteStick(what)
    db.stickTrace = db.stickTrace or {}
    table.insert(db.stickTrace, 1, date("%H:%M:%S") .. " " .. what .. "\n" .. debugstack(3, 8, 0))
    db.stickTrace[6] = nil
end

local function GuardRetailStickListener()
    local l = RetailStickListener()
    if not l or l.vuiGuarded then return end
    l.vuiGuarded = true
    hooksecurefunc(l, "EnableGamePadStick", function(self, on)
        if on == nil and IdleListener(self) then
            NoteStick("Retail listener EnableGamePadStick(nil) with nothing bound -> turned off")
            self:EnableGamePadStick(false)
        end
    end)
    if l:IsGamePadStickEnabled() and IdleListener(l) then
        NoteStick("Retail listener already stick-enabled at login with nothing bound -> turned off")
        l:EnableGamePadStick(false)
    end
end

-- TEMPORARY (test branch): which gamepad storage slots each stance / form uses. Forever's stance bar takes over one
-- bar (CVar GamepadStanceBarOverride) and casts from
-- C_GamepadUI.GetFirstGamepadActionBarStorageSlotIndexForActiveStance;
-- the press path must switch those slots in combat, in restricted code, so it needs the slot for every bonus-bar
-- offset ahead of time. Recorded each time the bonus bar changes; /gamepad stance prints it.
local function RecordStance()
    if not db or VUI.IS_FOREVER then return end
    local _, class = UnitClass("player")
    local offset = GetBonusBarOffset()
    db.stanceSlots = db.stanceSlots or {}
    db.stanceSlots[class] = db.stanceSlots[class] or {}
    db.stanceSlots[class][offset] = C_ActionBar.HasBonusActionBar()
        and C_GamepadUI.GetFirstGamepadActionBarStorageSlotIndexForActiveStance() or false
end

local function Stance()
    RecordStance()
    local _, class = UnitClass("player")
    VUI.Print(TAG, ("class=%s  bonus offset=%s  bonus bar=%s  stance slot=%s  normal first=%s  pet first=%s")
        :format(class, tostring(GetBonusBarOffset()), tostring(C_ActionBar.HasBonusActionBar()),
        tostring(C_GamepadUI.GetFirstGamepadActionBarStorageSlotIndexForActiveStance()),
        tostring(C_GamepadUI.GetFirstGamepadActionStorageSlotIndex()),
        tostring(C_GamepadUI.GetFirstGamepadPetActionStorageSlotIndex())))
    VUI.Print(TAG, ("GamepadStanceBarOverride=%s  GamepadPossessBarOverride=%s"):format(
        tostring(GetCVar("GamepadStanceBarOverride")), tostring(GetCVar("GamepadPossessBarOverride"))))
    for c, offsets in pairs(db.stanceSlots or {}) do
        local parts = {}
        for o, slot in pairs(offsets) do parts[#parts + 1] = o .. "=" .. tostring(slot) end
        table.sort(parts)
        VUI.Print(TAG, ("seen %s: %s"):format(c, table.concat(parts, "  ")))
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
events:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
events:SetScript("OnEvent", function(_, event, name)
    if event == "UPDATE_BONUS_ACTIONBAR" then RecordStance(); return end
    -- Edit Mode's login reconcile adds bars 1-8 back to "Gamepad" (see EnsureGamepadLayout). After Blizzard's own
    -- handler has run, take them out again and re-apply; it stops once none are left.
    -- Re-applying needs a real layout change. Measured 2026-12-15: after the strip and save, Gamepad (6) was active
    -- but bars 1 and 2 stayed shown until Edit Mode was opened and closed (ExitEditMode -> RevertAllChanges reloads
    -- C_EditMode.GetLayouts(), EditModeManager.lua); SetActiveLayout of the layout already active sends nothing.
    -- So it steps to the player's own layout and back, and Blizzard's handler reloads both times from the game's
    -- data. Calling Blizzard's RevertAllChanges from here would run Edit Mode's layout code as AddOn code instead.
    if event == "EDIT_MODE_LAYOUTS_UPDATED" then
        if db and db.enabled and not VUI.IS_FOREVER then
            C_Timer.After(0, function()
                if InCombatLockdown() then return end
                local now = C_EditMode.GetLayouts()
                local index, _, changed = EnsureGamepadLayout()
                if index and changed and now and now.activeLayout == index then
                    local other = db.prevLayout and db.prevLayout[CharKey()]
                    if not other or other == index then other = Enum.EditModePresetLayouts.Modern + 1 end
                    C_EditMode.SetActiveLayout(other)
                    C_EditMode.SetActiveLayout(index)
                end
            end)
        end
        return
    end
    if event == "ADDON_LOADED" and name == "VeritasUI_Gamepad" then
        _G.VeritasUI_GamepadDB = _G.VeritasUI_GamepadDB or {}
        db = _G.VeritasUI_GamepadDB
        if db.enabled == nil then db.enabled = false end
        db.savedEmulate = nil       -- build 1 only
    elseif event == "PLAYER_LOGIN" then
        if not VUI.IS_FOREVER then GuardRetailStickListener() end
        if db and db.enabled then
            Apply()
            -- Start with the controller's reticle, not the mouse cursor (owner 2026-12-18). Measured 69aae99 (Mac):
            -- the reticle is the game's gamepad free look -- SetGamePadFreeLook(true) took freelook false -> true and
            -- hid the cursor, so the ported GamepadReticle can show (GamepadReticle.lua OnUpdate: not IsCursorVisible).
            if not VUI.IS_FOREVER and SetGamePadFreeLook then
                C_Timer.After(0.5, function()
                    pcall(SetGamePadFreeLook, true)
                    -- Tooltips for what the reticle is on (owner 2026-12-18; Forever turns this on whenever no window
                    -- has the controller: FrameControlsManager.lua:897-901). Glue/Nav.lua SetActive keeps it in step.
                    local okH, errH = pcall(C_GamePad.SetAllowHoverEventsWithFreeLook, not NS.navWindow)
                    -- TEMPORARY (test branch): the call's result, db.padTrace.
                    db.padTrace = db.padTrace or {}
                    table.insert(db.padTrace, date("%H:%M:%S ") .. ("login hover set: ok=%s err=%s now=%s"):format(
                        tostring(okH), tostring(errH), tostring(C_GamePad.GetAllowHoverEventsWithFreeLook())))
                    -- EXPERIMENT (object tooltips, 2026-12-18): objects get a tooltip only from the world-cursor data,
                    -- which stayed empty in free look (8bab424, 43d72ee). HYPOTHESIS: it reads the hidden cursor's
                    -- own position, which sits wherever the mouse left it; CVar GamePadCursorCentering ("When using
                    -- GamePad, center the cursor", default 0, Retail client) would put it under the reticle. A
                    -- temporary value; the trace's worldCursorData shows whether the data appears.
                    if GetCVar("GamePadCursorCentering") == "0" then
                        pcall(C_CVar.SetTempCVar, "GamePadCursorCentering", "1")
                    end
                end)
            end
            if not VUI.IS_FOREVER then
                -- Measured 2026-12-15/16 (login chat report, now removed): bars 1-8 report shown until ~3 s after
                -- login with Gamepad active and taken out of it, and hidden after one more layout step. So at 3.1 s,
                -- if still shown, step layouts once so Edit Mode hides them again.
                db.loginBars = nil
                C_Timer.After(3.1, function()
                    if InCombatLockdown() or not (_G.MainActionBar and _G.MainActionBar:IsShown()) then return end
                    local index = EnsureGamepadLayout()
                    local now = C_EditMode.GetLayouts()
                    if index and now and now.activeLayout == index then
                        local other = db.prevLayout and db.prevLayout[CharKey()]
                        if not other or other == index then other = Enum.EditModePresetLayouts.Modern + 1 end
                        C_EditMode.SetActiveLayout(other)
                        C_EditMode.SetActiveLayout(index)
                    end
                end)
            end
        end
    elseif event == "PLAYER_REGEN_ENABLED" and NS.pending then
        NS.pending = nil
        Apply()
    end
end)

-- /gamepad debug (temporary, test branch): what the ported code thinks is going on, read only. The modifier labels
-- (L2 / R2 / L2 + R2) show only while Blizzard's binding stack holds core sets alone (MainActionBarFrame.lua
-- AreActionBarsUsable -> InputBindingManager:IsOnlyCoreBindingSetActive), so the stack is the first thing to read.
local function Debug()
    local mgr = VUIGP_GamepadSharedUtility and VUIGP_GamepadSharedUtility.InputBindingManager
    if not mgr then VUI.Print(TAG, "Binding manager not loaded."); return end
    local parts = {}
    for i, set in ipairs(mgr.bindingSetStack or {}) do
        parts[#parts + 1] = i .. ":" .. tostring(set.name) .. (set.treatBindsAsCore and "(core)" or "")
    end
    VUI.Print(TAG, "style=" .. tostring(VUIGP_InputUtil.GetCurrentInterfaceStyle()) .. "  onlyCore="
        .. tostring(mgr:IsOnlyCoreBindingSetActive()) .. "  assume=" .. tostring(mgr.assumeCoreBindingsUsable))
    VUI.Print(TAG, "stack (" .. #parts .. "): " .. (#parts > 0 and table.concat(parts, "  ") or "empty"))
    local ph = _G.VUIGP_PressHeader
    if ph then
        local slots = {}
        for s = 0, 3 do
            local p = _G["VUIGP_Press" .. s .. "_1"]
            slots[#slots + 1] = tostring(p and p:GetAttribute("action"))
        end
        VUI.Print(TAG, ("press: barstate=%s  PADDLEFT=%s  PAD1=%s  PADRTRIGGER=%s  D-left slots=%s"
            .. "  emulate shift=%s ctrl=%s alt=%s")
            :format(tostring(ph:GetAttribute("barstate")), tostring(GetBindingAction("PADDLEFT", true)),
            tostring(GetBindingAction("PAD1", true)), tostring(GetBindingAction("PADRTRIGGER", true)),
            table.concat(slots, "/"), GetCVar("GamePadEmulateShift"), GetCVar("GamePadEmulateCtrl"),
            GetCVar("GamePadEmulateAlt")))
        local rel = {}
        for i = 1, 8 do rel[i] = tostring(ph:GetAttribute("srel" .. i)) end
        VUI.Print(TAG, ("stance: bonus=%s  overridden bar state=%s  stance base=%s  positions=%s"):format(
            tostring(ph:GetAttribute("bonus")), tostring(ph:GetAttribute("ostate")),
            tostring(ph:GetAttribute("stancebase")), table.concat(rel, ",")))
        VUI.Print(TAG, ("targeting: state=%s  L1=%s  R1=%s  used=%s  PADLSHOULDER=%s  emulate ctrl=%s"):format(
            tostring(ph:GetAttribute("tstate")), tostring(ph:GetAttribute("lsdown")),
            tostring(ph:GetAttribute("rsdown")), tostring(ph:GetAttribute("tused")),
            tostring(GetBindingAction("PADLSHOULDER", true)), tostring(GetCVar("GamePadEmulateCtrl"))))
        VUI.Print(TAG, ("radial: stick index=%s  forms=%s  events since last open:%s"):format(
            tostring(ph:GetAttribute("rstick")), tostring(ph:GetAttribute("nforms")),
            tostring(ph:GetAttribute("rlast"))))
    end
    local bar = _G.VUIGP_GamepadMainActionBarFrame
    local pu = bar and bar.PageUnit
    if pu and pu.ModifierIcons then
        local shown = {}
        for _, icon in pairs(pu.ModifierIcons) do shown[#shown + 1] = tostring(icon:IsShown()) end
        VUI.Print(TAG, "modifier labels shown: " .. table.concat(shown, " ") .. "  bar shown="
            .. tostring(bar:IsShown()))
    end
    local fcm = VUIGP_GamepadMode and VUIGP_GamepadMode.FrameControlsManager
    VUI.Print(TAG, "UI focused=" .. tostring(fcm and fcm.isUIFocused) .. "  focused frame="
        .. tostring(fcm and fcm.focusedFrame and (fcm.focusedFrame.GetName and fcm.focusedFrame:GetName()) or "none"))
    VUI.Print(TAG, ("now %.1f  in combat=%s"):format(GetTime(), tostring(InCombatLockdown())))
    -- Edit Mode: the active layout (3 = Gamepad preset), what it hid, and where the cast bar ended up (the preset
    -- anchors it to Blizzard's GamepadMainActionBarFrame, which Retail never creates).
    local layouts = C_EditMode.GetLayouts()
    local cb = _G.PlayerCastingBarFrame
    local point, rel, relPoint, x, y
    if cb then point, rel, relPoint, x, y = cb:GetPoint(1) end
    VUI.Print(TAG, ("layout active=%s saved=%s  MainActionBar shown=%s  MultiBarBottomLeft shown=%s  cast bar %s %s %s"
        .. " %s %s"):format(tostring(layouts and layouts.activeLayout), tostring(db.prevLayout and
        db.prevLayout[UnitName("player") .. "-" .. GetRealmName()]),
        tostring(_G.MainActionBar and _G.MainActionBar:IsShown()),
        tostring(_G.MultiBarBottomLeft and _G.MultiBarBottomLeft:IsShown()), tostring(point),
        tostring(rel and rel.GetName and rel:GetName() or rel), tostring(relPoint), tostring(x), tostring(y)))
    -- Pad presses and trigger states, oldest first (Press.lua).
    for _, line in ipairs(NS.pressLog or {}) do print("   " .. line) end
    -- Who turns on the game's own stick cursor (owner 2026-12-15: after a fight the right stick moved the cursor
    -- for a few seconds). GamePadCursorAutoEnable lets Retail windows such as LootFrame turn it on.
    local cursorOn = IsGamePadCursorControlEnabled and IsGamePadCursorControlEnabled()
    VUI.Print(TAG, ("stick cursor on=%s  GamePadCursorAutoEnable=%s"):format(tostring(cursorOn),
        GetCVar("GamePadCursorAutoEnable")))
    for _, c in ipairs(NS.cursorLog or {}) do
        print(("   %.1f %s by %s"):format(c.time, c.on, c.by))
    end
    local traces = db.stickTrace or {}
    if traces[1] then
        VUI.Print(TAG, ("stick traces: %d, latest:"):format(#traces))
        print("   " .. (traces[1]:match("[^\n]+") or ""))
    end
    -- One line per refusal: the refused call and the two callers above it (the event-routing frames are dropped).
    for i, r in ipairs(NS.refusals or {}) do
        local bits, found = {}, false
        for line in r.stack:gmatch("[^\n]+") do
            local fn = line:match("%[C%]: in function '([^']+)'")
            if not found and fn and fn ~= "DisplayInterfaceActionBlockedMessage" then
                found = true
                bits[1] = fn
            elseif found and #bits < 3 then
                local short = line:gsub("Interface/AddOns/VeritasUI_Gamepad/Blizzard/", "")
                short = short:gsub("Interface/AddOns/", ""):gsub("^%s*%[", ""):gsub("%]:(%d+): in function", ":%1")
                bits[#bits + 1] = short
            end
        end
        VUI.Print(TAG, ("refusal %d (%dx, %.1f): %s"):format(i, r.count, r.time, table.concat(bits, " < ")))
    end
end

-- /gamepad sticks | ctx | axis (temporary, test branch): owner 2026-12-15 -- thumbsticks do nothing in Retail while
-- the controller UI is on. Two suspects: the GamepadModeInGameCore binding context Core.lua activates (ctx toggles
-- it), and SharedUtility's stick listener frame, which takes stick input while enabled (axis turns it off).
local ctxOff = false
local function Sticks(sub)
    local listener = _G.inputBindingAxisListener
    if sub == "ctx" then
        ctxOff = not ctxOff
        if ctxOff then
            C_KeyBindings.DeactivateBindingContext(Enum.BindingContext.GamepadModeInGameCore)
        else
            C_KeyBindings.ActivateBindingContext(Enum.BindingContext.GamepadModeInGameCore)
        end
        VUI.Print(TAG, "Gamepad binding context " .. (ctxOff and "OFF" or "ON") .. " -- try the sticks now.")
        return
    elseif sub == "axis" then
        -- Scan 1 (owner, 2026-12-15) found TWO stick-enabled inputBindingAxisListener frames: ours and Retail's own
        -- Blizzard_GamepadSharedUtility copy (same global name; _G holds only the last). Turn every one off.
        local n, f = 0, EnumerateFrames()
        while f do
            local ok, name = pcall(f.GetDebugName, f)
            if ok and name == "inputBindingAxisListener" then
                f:EnableGamePadStick(false)
                n = n + 1
            end
            f = EnumerateFrames(f)
        end
        VUI.Print(TAG, n .. " stick listener(s) OFF -- try the sticks now.")
        return
    end
    VUI.Print(TAG, ("GamePadEnable=%s  listener stick=%s  context=%s"):format(tostring(GetCVar("GamePadEnable")),
        tostring(listener and listener:IsGamePadStickEnabled()), ctxOff and "off (by ctx)" or "as Blizzard set it"))
    local b = {}
    for _, k in ipairs({ "PADLSTICKUP", "PADLSTICKLEFT", "PADRSTICKUP", "PADRSTICKLEFT", "PADLSTICK", "PADRSTICK" }) do
        b[#b + 1] = k .. "=" .. tostring(GetBindingAction(k, true))
    end
    VUI.Print(TAG, "bindings: " .. table.concat(b, "  "))
    local st = C_GamePad.GetDeviceMappedState()
    if st and st.sticks then
        for i = 1, st.stickCount do
            local s = st.sticks[i]
            local name = C_GamePad.StickIndexToConfigName(i - 1)
            VUI.Print(TAG, ("stick %d %s x=%.2f y=%.2f len=%.2f"):format(i, tostring(name),
                s.x or 0, s.y or 0, s.len or 0))
        end
    else
        VUI.Print(TAG, "No controller state (C_GamePad.GetDeviceMappedState returned nil).")
    end
end

-- /gamepad scan (temporary, test branch): the ctx and axis toggles did not bring the sticks back (owner,
-- 2026-12-15), so snapshot everything that can take the sticks -- every frame taking gamepad stick or button input,
-- and every CVar -- into VeritasUI_GamepadDB.scan[on|off], to be diffed after a /reload saves it.
-- Some frames answer with secret booleans (12.x; scan 1 died on TargetFrame): an AddOn may not test those, so a
-- secret reads as "unknown" (nil) instead of erroring.
local function Truth(v)
    local ok, r = pcall(function() return v and true or false end)
    if ok then return r end
end

local function Scan()
    local label = db.enabled and "on" or "off"
    local frames, cvars, unknown = {}, {}, 0
    local f = EnumerateFrames()
    while f do
        local _, s = pcall(f.IsGamePadStickEnabled, f)
        local _, b = pcall(f.IsGamePadButtonEnabled, f)
        local stick, button = Truth(s), Truth(b)
        if stick == nil or button == nil then unknown = unknown + 1 end
        if stick or button then
            local okn, name = pcall(f.GetDebugName, f)
            name = okn and Truth(name) ~= nil and name or "?"
            local extra = ""
            if name == "inputBindingAxisListener" then
                -- Which stick a bound function (or a wait for the stick to centre) is holding the listener on.
                local function side(t)
                    return t and ((t.func and "func" or "-") .. (t.waitForCentering and "/wait" or ""))
                end
                extra = (" [%s] L=%s R=%s"):format(f == _G.inputBindingAxisListener and "ours" or "Retail's",
                    tostring(side(f.left)), tostring(side(f.right)))
            end
            frames[#frames + 1] = name .. (stick and " STICK" or "") .. (button and " BUTTON" or "")
                .. (Truth(f:IsVisible()) and " visible" or "") .. extra
        end
        f = EnumerateFrames(f)
    end
    local sn = _G.SmartNavigation
    if sn then
        frames[#frames + 1] = ("Retail SmartNavigation: shown=%s bindingActive=%s rightStickScrolling=%s"):format(
            tostring(Truth(sn:IsShown())), tostring(sn.bindingActive), tostring(sn.rightStickScrolling))
    end
    local okc, cmds = pcall(ConsoleGetAllCommands)
    for _, c in ipairs(okc and type(cmds) == "table" and cmds or {}) do
        if c.commandType == (Enum.ConsoleCommandType and Enum.ConsoleCommandType.Cvar or 0) then
            local ok, v = pcall(C_CVar.GetCVar, c.command)
            if ok and Truth(v) ~= nil then cvars[c.command] = v end
        end
    end
    db.scan = db.scan or {}
    db.scan[label] = { frames = frames, cvars = cvars, time = date("%H:%M:%S"), unknown = unknown }
    VUI.Print(TAG, ("Scan '%s' saved: %d frames take pad input (%d unreadable). /reload to write it to disk.")
        :format(label, #frames, unknown))
    for _, line in ipairs(frames) do VUI.Print(TAG, "  " .. line) end
end

-- TEMPORARY (test branch): interact-icon probe 2. Forever swaps the soft-interact icon for the Interact button art
-- with SetPreferredGamepadInteractTarget, which Retail keeps for Blizzard's code (ADDON_ACTION_FORBIDDEN, measured
-- 2026-12-15). The only screen position Retail gives an AddOn for something in the world is its nameplate, and
-- Blizzard's CVar SoftTargetNameplateInteract gives the soft-interact target one (probe 1, 2026-12-16: NPC yes, not
-- forbidden). This probe asks: (1) can Blizzard's nameplate be made invisible, so only our icon shows, when it exists
-- only because of that CVar (an object, a corpse, or a friendly unit whose nameplates the player has off);
-- (2) do objects and corpses get one; (3) where must the icon sit to cover Blizzard's own icon, at Blizzard's size
-- (hypothesis: SoftTargetWorldtextSize in screen pixels); (4) does SetUnitCursorTexture's preferGamepadIcon give the
-- button art without the preferred target. /gamepad plate toggles; /gamepad plate y <n> moves the icon.
local plateProbe
local function PlateIsOursOnly(u)
    if UnitIsGameObject(u) or UnitIsDead(u) then return true end
    if UnitCanAttack("player", u) then return false end
    if UnitIsPlayer(u) then return not GetCVarBool("nameplateShowFriendlyPlayers") end
    return not GetCVarBool("nameplateShowFriendlyNpcs")
end

local function IconSizeUnits()
    local _, physH = GetPhysicalScreenSize()
    local px = tonumber(GetCVar("SoftTargetWorldtextSize")) or 32
    return px * UIParent:GetHeight() / physH, px
end

local function TexId(tex)
    local atlas = tex:GetAtlas()
    return atlas and ("atlas " .. atlas) or tostring(tex:GetTexture())
end

-- Probe 3 (owner 2026-12-16): the game stops drawing a unit's floating name once it has a nameplate, so hiding the
-- nameplate hid the merchant's name too. Our copy of the name and title is drawn where Blizzard's was, in Blizzard's
-- unit-name font (UNIT_NAME_FONT), only while Blizzard's nameplate is hidden for a unit. Placement, size, outline
-- and line gap are tuned live: /gamepad plate ny|ns|ng|no <n> (screen px: icon centre to name centre, name size,
-- name centre to title centre; outline 0/1).
-- Measured from the owner's screenshots of Aerith Primrose without the probe (Mac, SoftTargetWorldtextSize 64): the
-- name is 287 screen px wide (our 46 px FRIZQT gave 443), its centre 61 px under the icon's centre, the title's centre
-- 34 px under the name's. Name and title are placed by their centres from the icon, all in screen pixels.
-- Probe 3c, same Aerith pair (ours vs Blizzard's, character as the vertical ruler, +-10 px): size right (289 vs
-- 285 px); our block 38 px too high; Blizzard's icon sits ~55 px over the name, ours 82. Hypothesis: once a unit has
-- a nameplate, Blizzard moves its icon up onto the nameplate (the anvil sat on Rahein's visible plate), so the spot
-- the Square covered is not where the icon is without one. So for a unit whose name we draw: Blizzard's icons go off
-- (SoftTargetIconInteract / SoftTargetIconGameObject 0 while the probe runs) and ours sits over our name
-- (uy, px under the nameplate top); out of range it is Blizzard's own cursor art via SetUnitCursorTexture. Objects
-- keep y (measured right on the herb). Box centre vs letters: 61 drew 82, 34 drew 41, hence ny 34 and ng 28.
local PLATE_DEFAULTS = { plateY = -2, plateUnitPx = 69, plateNameDy = 34, plateNamePx = 30, plateTitleDy = 28,
    plateNameOutline = 0 }
local PLATE_KEYS = { y = "plateY", uy = "plateUnitPx", ny = "plateNameDy", ns = "plateNamePx", ng = "plateTitleDy",
    no = "plateNameOutline" }
local function PV(key)
    local v = db[key]
    if v == nil then v = PLATE_DEFAULTS[key] end
    return v
end

local function PxToUnits(px)
    local _, physH = GetPhysicalScreenSize()
    return px * UIParent:GetHeight() / physH
end

local LEVEL_PATTERN = "^" .. TOOLTIP_UNIT_LEVEL:gsub("%%s", ".+")
local function UnitTitle(u)
    local ok, info = pcall(C_TooltipInfo.GetUnit, u)
    local line = ok and info and info.lines and info.lines[2]
    local text = line and line.leftText
    if type(text) ~= "string" or text == "" or text:match(LEVEL_PATTERN) then return nil end
    if not text:match("^<") then text = "<" .. text .. ">" end
    return text
end

-- TEMPORARY (test branch): window-navigation probe 1 (2026-12-16). Retail ships Forever's SmartNavigation, but it stays
-- off under keyboard-and-mouse style (SmartNavigation.lua:135, set true only in InitializeGamepad :189-194, reached
-- from InputUtil's Gamepad transition) and the windows' controller footers are never built (ContainerFrame.lua
-- :3669-3672 indexes gamepadFooter, assigned only in SetupGamepad). So the plan is our own D-pad navigator over
-- Retail's window buttons. This asks what it would have to work with, per window open now: how many clickable
-- buttons, how many have a global name (a key can be bound to click a NAMED button securely, even in combat), how
-- many are protected, and what Retail's own SmartNavigation state is. /gamepad navprobe with a window open; saved to
-- db.navProbe (read from the Mac's SavedVariables after /reload).
local function NavCandidates(root)
    local out, seen = {}, {}
    local function walk(f, depth)
        if depth > 14 or #out >= 400 or seen[f] then return end
        seen[f] = true
        if f.IsForbidden and f:IsForbidden() then return end
        if not f:IsVisible() then return end
        if f:IsObjectType("Button") and f:IsMouseEnabled() and f:GetWidth() > 2 then
            out[#out + 1] = f
        end
        for _, child in ipairs({ f:GetChildren() }) do walk(child, depth + 1) end
    end
    walk(root, 0)
    return out
end

local function NavProbe()
    local windows = {}
    for _, key in ipairs({ "left", "center", "right", "doublewide", "fullscreen" }) do
        local w = GetUIPanel(key)
        if w then windows[#windows + 1] = w end
    end
    for _, name in ipairs({ "ContainerFrameCombinedBags", "GameMenuFrame" }) do
        local w = _G[name]
        if w and w:IsVisible() then windows[#windows + 1] = w end
    end
    for i = 1, 13 do
        local w = _G["ContainerFrame" .. i]
        if w and w:IsVisible() then windows[#windows + 1] = w end
    end
    db.navProbe = db.navProbe or {}
    if #windows == 0 then VUI.Print(TAG, "navprobe: no window open."); return end
    local sn = _G.SmartNavigation
    VUI.Print(TAG, ("navprobe: Retail SmartNavigation enabled=%s active=%s; combat=%s"):format(
        tostring(sn and sn.enabled), tostring(sn and sn.GetActiveFrame and sn:GetActiveFrame() and true),
        tostring(InCombatLockdown())))
    for _, w in ipairs(windows) do
        local ok, err = pcall(function()
            local list = NavCandidates(w)
            local named, protected = 0, 0
            local lines = {}
            for i, b in ipairs(list) do
                local n = b:GetName()
                if n then named = named + 1 end
                if b:IsProtected() then protected = protected + 1 end
                if i <= 40 then
                    local x, y = b:GetCenter()
                    lines[#lines + 1] = ("%s prot=%s at %.0f,%.0f %dx%d"):format(n or ("<" .. (b:GetDebugName() or "?")
                        .. ">"), tostring(b:IsProtected()), x or -1, y or -1, b:GetWidth(), b:GetHeight())
                end
            end
            local wname = w:GetName() or w:GetDebugName() or "?"
            local summary = ("%s: %d buttons, %d named, %d protected"):format(wname, #list, named, protected)
            VUI.Print(TAG, "navprobe: " .. summary)
            db.navProbe[wname] = { time = date("%H:%M:%S"), summary = summary, buttons = lines }
        end)
        if not ok then VUI.Print(TAG, "navprobe error: " .. tostring(err)) end
    end
end

-- TEMPORARY (test branch): bar probe (owner 2026-12-18: Show Input Prompts shows nothing; highlight and scaling do).
-- ShowHighlight shows each button's ButtonIcon when the setting is on (ActionBar.lua), so this reads, per bar, its
-- highlight and the first button's ButtonIcon: shown / visible / alpha / size / level, its state and each state
-- texture's shown and atlas. /gamepad barprobe; saved to db.barProbe.
local function BarProbe()
    local bar = _G.VUIGP_GamepadMainActionBarFrame
    local bars = bar and bar.PageUnit and bar.PageUnit.actionBars
    if not bars then VUI.Print(TAG, "barprobe: no bar."); return end
    local out = { time = date("%H:%M:%S"), showButtonIcons = tostring(bar.showButtonIcons),
        showHighlight = tostring(bar.showHighlight), editModeActive = tostring(bar.editModeActive),
        showEmptyBars = tostring(bar.showEmptyBars), bonusBar = tostring(C_ActionBar.HasBonusActionBar()),
        bonusOffset = tostring(GetBonusBarOffset()), stanceOverride = tostring(GetCVar("GamepadStanceBarOverride")),
        page = tostring(bar.PageUnit.GetCurrentPage and bar.PageUnit:GetCurrentPage()) }
    for key, b in pairs(bars) do
        local ok, line = pcall(function()
            local btn = b.Left and b.Left.ActionButton1
            local icon = btn and btn.ButtonIcon
            local s = ("shown=%s vis=%s focus=%s size=%dx%d btn=%dx%d scaledUp=%s"):format(tostring(b:IsShown()),
                tostring(b:IsVisible()), tostring(b.BackgroundFocus and b.BackgroundFocus:IsShown()), b:GetWidth(),
                b:GetHeight(), btn and btn:GetWidth() or -1, btn and btn:GetHeight() or -1,
                tostring(b.actionBarScaledUp))
            -- Owner 2026-12-18: the brush art behind R2 (BackgroundWatermark, shown only by the stance bar's OnLoad)
            -- has been there on this Demon Hunter from the start and is gone now.
            local wm = b.BackgroundWatermark
            s = s .. (" | watermark shown=%s vis=%s overrideActive=%s parent=%s empty=%s"):format(
                tostring(wm and wm:IsShown()), tostring(wm and wm:IsVisible()), tostring(b.isOverrideBarActive),
                tostring(b:GetParent() and b:GetParent():GetDebugName()),
                tostring(b.IsBarEmpty and b:IsBarEmpty()))
            if icon then
                s = s .. (" | icon shown=%s vis=%s a=%.2f %dx%d lvl=%d/%d strata=%s key=%s state=%s"):format(
                    tostring(icon:IsShown()), tostring(icon:IsVisible()), icon:GetEffectiveAlpha(), icon:GetWidth(),
                    icon:GetHeight(), icon:GetFrameLevel(), btn:GetFrameLevel(), icon:GetFrameStrata(),
                    tostring(icon.mappedButtonKey), tostring(icon.textureState))
                for state, tex in pairs(icon.textureStateTextures or {}) do
                    s = s .. (" [%s %s %s %s]"):format(tostring(state), tostring(tex:IsShown()),
                        tostring(NS.GetAtlas and NS.GetAtlas(tex)), tostring(tex:GetTexture()))
                end
            end
            return s
        end)
        out[key] = ok and line or ("error " .. tostring(line))
    end
    db.barProbe = db.barProbe or {}
    local inEdit = EditModeManagerFrame and EditModeManagerFrame:IsEditModeActive()
    db.barProbe[inEdit and "editMode" or "game"] = out
    VUI.Print(TAG, ("barprobe (%s): prompts=%s highlight=%s editModeActive=%s; saved."):format(
        inEdit and "Edit Mode" or "game", out.showButtonIcons, out.showHighlight, out.editModeActive))
    VUI.Print(TAG, "barprobe top: " .. tostring(out.topBar):sub(1, 200))
end

-- Probe 3f (owner 2026-12-16): calibrate our name's size against Blizzard's by measurement, not by reading the
-- nameplate (restricted). /gamepad measure prints what an AddOn CAN read that might drive Blizzard's size (camera
-- zoom, camera to player; coarse distance checks to the interact target) without touching anything on screen.
local function Measure()
    local okD, d = pcall(function()
        local t = "softinteract"
        return ("zoom=%.2f interactRange=%s within8yd=%s within28yd=%s"):format(GetCameraZoom(),
            tostring(UnitIsInInteractRange(t)), tostring(CheckInteractDistance(t, 2)),
            tostring(CheckInteractDistance(t, 4)))
    end)
    VUI.Print(TAG, "measure: " .. (okD and d or ("error " .. tostring(d))))
end

local function PlateProbe(arg)
    if InCombatLockdown() then VUI.Print(TAG, "Not in combat."); return end
    local k, n = (arg or ""):match("^(%a+)%s+(%-?%d+%.?%d*)")
    if k and PLATE_KEYS[k] then
        db[PLATE_KEYS[k]] = tonumber(n)
        VUI.Print(TAG, ("plate: %s = %s"):format(k, n))
        if plateProbe then plateProbe.nameKey = nil end
        return
    end
    if not plateProbe then
        local f = CreateFrame("Frame", nil, UIParent)
        f.icon = CreateFrame("Frame", nil, UIParent, "VUIGP_InputIconTextureFrameTemplate")
        f.icon:SetFrameStrata("LOW")
        pcall(f.icon.SetInputKey, f.icon, GAMEPAD_FACE_LEFT)
        f.icon:Hide()
        f.test = f:CreateTexture()
        f.test:Hide()
        f.cursor = UIParent:CreateTexture(nil, "BACKGROUND")
        f.cursor:Hide()
        f.name = UIParent:CreateFontString(nil, "BACKGROUND")
        f.title = UIParent:CreateFontString(nil, "BACKGROUND")
        f.name:Hide()
        f.title:Hide()
        local function Restore()
            if f.hidden then f.hidden:SetAlpha(1); f.hidden, f.hiddenPlate = nil, nil end
        end
        f.Restore = Restore
        -- Hide the moment the nameplate arrives, not on the next 0.1 s tick (owner 2026-12-16: a nameplate flashed
        -- when walking up to an NPC); restore only when THAT nameplate goes (the first version restored on any
        -- nameplate's removal, so the hidden one came back until the next tick).
        local elapsed = 0
        f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
        f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
        f:SetScript("OnEvent", function(_, event, token)
            local plate = C_NamePlate.GetNamePlateForUnit(token)
            local uf = plate and plate.UnitFrame
            if event == "NAME_PLATE_UNIT_REMOVED" then
                -- Blizzard's own handler may already have released the UnitFrame (plate.UnitFrame nil), so match
                -- the nameplate itself; a pooled UnitFrame must never go back into the pool invisible.
                if plate and plate == f.hiddenPlate then Restore() end
                return
            end
            local ok, isSoft = pcall(UnitIsUnit, token, "softinteract")
            if ok and isSoft and uf and PlateIsOursOnly(token) then
                Restore()
                uf:SetAlpha(0)
                f.hidden, f.hiddenPlate = uf, plate
                elapsed = 1         -- draw our name and icon this frame too
            end
        end)
        local last = nil
        f:SetScript("OnUpdate", function(self, dt)
            elapsed = elapsed + dt
            if elapsed < 0.1 then return end
            elapsed = 0
            local u = "softinteract"
            local exists = UnitExists(u) or UnitIsGameObject(u)
            self.plate, self.inRange = nil, false
            local ok, line = pcall(function()
                if not exists then return "none" end
                local plate = C_NamePlate.GetNamePlateForUnit(u, true)
                local forbidden = plate and plate:IsForbidden() or false
                self.plate = (plate and not forbidden) and plate or nil
                self.inRange = UnitIsInInteractRange(u)
                local ours = PlateIsOursOnly(u)
                local uf = self.plate and self.plate.UnitFrame
                if uf ~= self.hidden then Restore() end
                if uf and ours and not self.hidden then
                    uf:SetAlpha(0)
                    self.hidden, self.hiddenPlate = uf, self.plate
                end
                local okG = SetUnitCursorTexture(self.test, u, nil, nil, true)
                local gTex = TexId(self.test)
                local okN = SetUnitCursorTexture(self.test, u, nil, nil, false)
                local nTex = TexId(self.test)
                local _, px = IconSizeUnits()
                return ("%s object=%s dead=%s inRange=%s | nameplate=%s forbidden=%s hidden=%s | gamepadIcon=%s %s"
                    .. " normal=%s %s | size %spx"):format(tostring(UnitName(u)), tostring(UnitIsGameObject(u)),
                    tostring(UnitIsDead(u)), tostring(self.inRange), tostring(plate ~= nil), tostring(forbidden),
                    tostring(self.hidden ~= nil), tostring(okG), gTex, tostring(okN), nTex, tostring(px))
            end)
            if not ok then line = "error: " .. tostring(line) end
            local showName = false
            if self.hidden and self.plate and not UnitIsGameObject(u) then
                local okN, nm = pcall(UnitName, u)
                if okN and type(nm) == "string" then
                    local title = UnitTitle(u)
                    local r, g, b = UnitSelectionColor(u, true)
                    local key = table.concat({ nm, title or "", PV("plateNamePx"), PV("plateNameOutline") }, "|")
                    if key ~= self.nameKey then
                        self.nameKey = key
                        local font = _G.UNIT_NAME_FONT or STANDARD_TEXT_FONT
                        local flags = PV("plateNameOutline") == 1 and "OUTLINE" or ""
                        local size = PxToUnits(PV("plateNamePx"))
                        for _, fs in ipairs({ self.name, self.title }) do
                            fs:SetFont(font, size, flags)
                            fs:SetShadowOffset(1, -1)
                            fs:SetShadowColor(0, 0, 0, 1)
                        end
                        self.name:SetText(nm)
                        self.title:SetText(title or "")
                        VUI.Print(TAG, ("name: font=%s size=%spx (%.1f units) colour=%.2f %.2f %.2f title=%s"):format(
                            tostring(font), tostring(PV("plateNamePx")), size, r or -1, g or -1, b or -1,
                            tostring(title)))
                    end
                    self.name:SetTextColor(r or 1, g or 1, b or 1)
                    self.title:SetTextColor(r or 1, g or 1, b or 1)
                    self.name:ClearAllPoints()
                    local nameY = -PxToUnits(PV("plateUnitPx") + PV("plateNameDy"))
                    self.name:SetPoint("CENTER", self.plate, "TOP", 0, nameY)
                    self.title:ClearAllPoints()
                    self.title:SetPoint("CENTER", self.name, "CENTER", 0, -PxToUnits(PV("plateTitleDy")))
                    self.name:Show()
                    self.title:SetShown(title ~= nil)
                    showName = true
                end
            end
            if not showName then self.name:Hide(); self.title:Hide() end
            if not self.plate then Restore() end
            -- Probe 3e (owner 2026-12-16): our name rises on approach and drops before vanishing; Blizzard's just
            -- appears and goes. Ours is anchored to the hidden nameplate, so record what the nameplate does: one row
            -- per tick while it exists (time, in range, top, bottom, centre y, height, scale, effective scale).
            if self.plate then
                local p = self.plate
                db.plateTrace = db.plateTrace or {}
                local okT, row = pcall(function()
                    return ("%.2f r=%s top=%.1f bot=%.1f cy=%.1f h=%.1f sc=%.3f eff=%.3f uf=%s"):format(GetTime(),
                        tostring(self.inRange), p:GetTop() or -1, p:GetBottom() or -1, select(2, p:GetCenter()) or -1,
                        p:GetHeight() or -1, p:GetScale() or -1, p:GetEffectiveScale() or -1,
                        tostring(p.UnitFrame and ("%.3f"):format(p.UnitFrame:GetEffectiveScale())))
                end)
                table.insert(db.plateTrace, okT and row or ("error " .. tostring(row)))
                if #db.plateTrace > 600 then table.remove(db.plateTrace, 1) end
            end
            if line ~= last then last = line; VUI.Print(TAG, "plate: " .. line) end
            local icon, cursor = self.icon, self.cursor
            local y = showName and -PxToUnits(PV("plateUnitPx")) or PV("plateY")
            local size = IconSizeUnits()
            if self.plate and self.inRange then
                icon:SetSize(size, size)
                icon:ClearAllPoints()
                icon:SetPoint("CENTER", self.plate, "TOP", 0, y)
                icon:Show()
                cursor:Hide()
            elseif self.plate and SetUnitCursorTexture(cursor, u, nil, nil, false) then
                icon:Hide()
                cursor:SetSize(size, size)
                cursor:ClearAllPoints()
                cursor:SetPoint("CENTER", self.plate, "TOP", 0, y)
                cursor:Show()
            else
                icon:Hide()
                cursor:Hide()
            end
        end)
        plateProbe = f
        f:Hide()
    end
    if plateProbe:IsShown() then
        plateProbe:Hide()
        plateProbe.icon:Hide()
        plateProbe.cursor:Hide()
        plateProbe.name:Hide()
        plateProbe.title:Hide()
        plateProbe.Restore()
        C_CVar.RemoveTempCVar("SoftTargetNameplateInteract")
        -- Back to the controller UI's own values (Blizzard_Gamepad/Core.lua SetupCVarsForInputMode).
        C_CVar.SetTempCVar("SoftTargetIconInteract", 1)
        C_CVar.SetTempCVar("SoftTargetIconGameObject", 1)
        VUI.Print(TAG, "plate probe off.")
    else
        C_CVar.SetTempCVar("SoftTargetNameplateInteract", 1)
        C_CVar.SetTempCVar("SoftTargetIconInteract", 0)
        C_CVar.SetTempCVar("SoftTargetIconGameObject", 0)
        db.plateTrace = {}
        plateProbe:Show()
        VUI.Print(TAG, ("plate probe on (SoftTargetNameplateInteract=%s) y=%s uy=%s ny=%s ns=%s ng=%s no=%s; fonts:"
            .. " UNIT_NAME_FONT=%s STANDARD_TEXT_FONT=%s"):format(tostring(GetCVar("SoftTargetNameplateInteract")),
            PV("plateY"), PV("plateUnitPx"), PV("plateNameDy"), PV("plateNamePx"), PV("plateTitleDy"),
            PV("plateNameOutline"),
            tostring(_G.UNIT_NAME_FONT), tostring(STANDARD_TEXT_FONT)))
    end
end

-- The reticle only while a thumbstick is pushed (owner 2026-12-18: in Forever it disappears when the character stops
-- and comes back the moment either stick moves). Forever's GamepadReticle shows it whenever the cursor is hidden
-- (GamepadReticle.lua:47-53), so there the game must show the (undrawn) gamepad cursor when the sticks rest --
-- HYPOTHESIS, unmeasured in Forever. Here the cursor stays hidden (free look, above), so the rule is applied to the
-- reticle itself, after Blizzard's own OnUpdate: shown at once when a stick moves, faded out when both rest (owner:
-- Forever fades it). STICK_REST and FADE_OUT are guesses, not Forever values. The fade is on the dot texture, so it
-- never fights the swing timer's UIFrameFadeIn/Out of Icons (GamepadReticle.lua:39-45).
local STICK_REST, FADE_OUT = 0.1, 0.5
local reticle = _G.VUIGP_GamepadReticle
local dot = reticle and reticle.Icons and reticle.Icons.StandardIcon
if dot and not VUI.IS_FOREVER then
    local alpha = 0
    dot:SetAlpha(alpha)
    reticle:HookScript("OnUpdate", function(self, elapsed)
        if not self.Icons:IsShown() then return end
        local st = C_GamePad.GetDeviceMappedState()
        local pushed = false
        for i = 1, st and st.stickCount or 0 do
            local name = C_GamePad.StickIndexToConfigName(i - 1)
            local s = st.sticks[i]
            if (name == "Movement" or name == "Camera") and s and (s.len or 0) > STICK_REST then pushed = true end
        end
        local want = pushed and 1 or math.max(0, alpha - (elapsed or 0) / FADE_OUT)
        if want ~= alpha then
            alpha = want
            dot:SetAlpha(alpha)
        end
    end)
end

-- Tooltip for what the reticle is on (owner 2026-12-18). Retail shows world tooltips from the game's
-- WORLD_CURSOR_TOOLTIP_UPDATE event (Blizzard_Game EventRouting.lua:117 -> GameTooltip:SetWorldCursor,
-- GameTooltip.lua). Measured 953c32f / 0deda97 (Mac): in free look the game finds the unit (UnitExists("mouseover"))
-- and does send the event, but C_TooltipInfo.GetWorldCursor() never had data, so SetWorldCursor shows nothing.
-- EXPERIMENT: the unit tooltip from the unit itself, as hovering a unit frame does -- GameTooltip_SetDefaultAnchor +
-- SetUnit("mouseover") -- and faded when the reticle leaves it. Players and NPCs only; objects are not units.
-- TEMPORARY trace: db.tipTrace.
if not VUI.IS_FOREVER then
    local ours, lastTick, lastProbe, oursObject, lastReticle = false, 0, nil, false, nil
    local function TipLog(line)
        if not db then return end
        db.tipTrace = db.tipTrace or {}
        table.insert(db.tipTrace, date("%H:%M:%S ") .. line)
        if #db.tipTrace > 40 then table.remove(db.tipTrace, 1) end
    end
    local function Reticle()
        return db and db.enabled and IsGamePadFreelookEnabled() and not IsCursorVisible() and not NS.navWindow
    end
    local tip = CreateFrame("Frame")
    tip:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
    tip:SetScript("OnEvent", function()
        if not Reticle() or not UnitExists("mouseover") then return end
        local ok, err = pcall(function()
            GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
            GameTooltip:SetUnit("mouseover")
        end)
        ours = ok
        TipLog(("unit: ok=%s err=%s shown=%s worldCursorData=%s lines=%s"):format(tostring(ok), tostring(err),
            tostring(GameTooltip:IsShown()), tostring(C_TooltipInfo.GetWorldCursor() ~= nil),
            tostring(GameTooltip:NumLines())))
    end)
    tip:SetScript("OnUpdate", function()
        local now = GetTime()
        if now - lastTick < 0.1 then return end
        lastTick = now
        -- Objects (owner 2026-12-18: units work on 6aa7bb5, objects show nothing). PROBE: what Retail offers for an
        -- object under the reticle -- mouseover, the soft-interact unit (game objects are units: UnitIsGameObject,
        -- Main.lua plate code), world-cursor data. EXPERIMENT: with no mouseover unit, a soft-interact game object gets
        -- its tooltip from SetUnit("softinteract") (Forever's reticle aims interactions: GamepadReticle.lua:1-3).
        -- 8bab424 (Mac, mailbox 14:53:53): softinteract existed with the interact icon up, but UnitIsGameObject said
        -- false, so the experiment never ran; it now takes any soft-interact unit while no unit is under the reticle.
        local inReticle = Reticle() and true or false
        if inReticle ~= lastReticle then
            lastReticle = inReticle
            TipLog(("reticle mode %s (freelook=%s cursorVisible=%s window=%s)"):format(tostring(inReticle),
                tostring(IsGamePadFreelookEnabled()), tostring(IsCursorVisible()), tostring(NS.navWindow ~= nil)))
        end
        if inReticle then
            local soft = UnitExists("softinteract")
            local probe = ("mouseover=%s soft=%s softObject=%s worldCursorData=%s cvar=%s"):format(
                tostring(UnitExists("mouseover")), tostring(soft), tostring(soft and UnitIsGameObject("softinteract")),
                tostring(C_TooltipInfo.GetWorldCursor() ~= nil), tostring(GetCVar("SoftTargetInteract")))
            if probe ~= lastProbe then
                lastProbe = probe
                TipLog(probe)
            end
            if soft and not UnitExists("mouseover") and not oursObject then
                local ok, err = pcall(function()
                    GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
                    GameTooltip:SetUnit("softinteract")
                end)
                oursObject = ok
                TipLog(("object: ok=%s err=%s shown=%s lines=%s"):format(tostring(ok), tostring(err),
                    tostring(GameTooltip:IsShown()), tostring(GameTooltip:NumLines())))
            elseif oursObject and (not soft or UnitExists("mouseover")) then
                oursObject = false
                if not UnitExists("mouseover") and GameTooltip:IsShown() and GameTooltip:GetOwner() == UIParent then
                    GameTooltip:FadeOut()
                end
            end
        end
        if not ours then return end
        if not UnitExists("mouseover") or not Reticle() then
            ours = false
            if GameTooltip:IsShown() and GameTooltip:GetOwner() == UIParent then GameTooltip:FadeOut() end
        end
    end)
end

SLASH_VERITASUIGAMEPAD1 = "/gamepad"
SLASH_VERITASUIGAMEPAD2 = "/gp"

-- TEMPORARY (test branch, 2026-12-18): every controller button that goes down while the Gamepad UI is on, read
-- from the device state (C_GamePad.GetDeviceMappedState / GetDeviceRawState, read only, consumes nothing), with the
-- binding the game holds for it (GetBindingAction with overrides). VeritasUI_GamepadDB.padTrace, last 30. Finds
-- what the touchpad press is now and where it goes (e596bf4 onward: it never reached VUIGP_NavFocus).
do
    local mappedDown, lastState = {}, nil
    local probe = CreateFrame("Frame")
    probe:SetScript("OnUpdate", function()
        if not (db and db.enabled) or VUI.IS_FOREVER then return end
        local ok = pcall(function()
            local function Log(line)
                db.padTrace = db.padTrace or {}
                table.insert(db.padTrace, date("%H:%M:%S ") .. line)
                if #db.padTrace > 30 then table.remove(db.padTrace, 1) end
            end
            local m = C_GamePad.GetDeviceMappedState()
            for i, down in ipairs(m and m.buttons or {}) do
                if down and not mappedDown[i] then
                    local key = C_GamePad.ButtonIndexToBinding(i - 1)      -- 0-based (measured 2026-12-18)
                    Log(("button %s -> %s"):format(tostring(key), tostring(key and GetBindingAction(key, true))))
                end
                mappedDown[i] = down
            end
            -- What the cursor / reticle state is: free look, cursor shown, stick cursor control; and (tooltip under the
            -- reticle, owner 2026-12-18) hover events allowed in free look, a mouseover unit, GameTooltip shown.
            local tipOwner = GameTooltip:IsShown() and GameTooltip:GetOwner()
            local state = ("freelook=%s cursorVisible=%s stickCursor=%s hover=%s mouseover=%s tip=%s"):format(
                tostring(IsGamePadFreelookEnabled and IsGamePadFreelookEnabled()),
                tostring(IsCursorVisible and IsCursorVisible()),
                tostring(IsGamePadCursorControlEnabled and IsGamePadCursorControlEnabled()),
                tostring(C_GamePad.GetAllowHoverEventsWithFreeLook()), tostring(UnitExists("mouseover")),
                tostring(tipOwner and (tipOwner.GetName and tipOwner:GetName() or "anon") or false))
            if state ~= lastState then
                Log("state " .. state)
                lastState = state
            end
        end)
        if not ok then probe:SetScript("OnUpdate", nil) end
    end)
end
SlashCmdList["VERITASUIGAMEPAD"] = function(msg)
    if not db then return end
    if (msg or ""):lower():match("^%s*debug") then Debug(); return end
    local sub = (msg or ""):lower():match("^%s*(%a+)")
    if sub == "sticks" or sub == "ctx" or sub == "axis" then Sticks(sub); return end
    if sub == "scan" then Scan(); return end
    if sub == "stance" then Stance(); return end
    if sub == "measure" then Measure(); return end
    if sub == "navprobe" then NavProbe(); return end
    if sub == "barprobe" then BarProbe(); return end
    if sub == "navwhat" then if NS.NavWhat then NS.NavWhat() end; return end
    if sub == "plate" then PlateProbe((msg or ""):lower():match("^%s*plate%s+(.+)")); return end
    -- Only a bare /gamepad switches the UI (and reloads): a word this build does not know must never do that.
    if sub then
        VUI.Print(TAG, ("unknown command '%s'. /gamepad alone switches the Gamepad UI."):format(sub))
        return
    end
    if VUI.IS_FOREVER then
        VUI.Print(TAG, "WoW Forever has Blizzard's own: Options > Gameplay > Gamepad.")
        return
    end
    NS.ToggleGamepadUI()
end

-- The controller UI on / off: /gamepad and the Options page's Enable Gamepad UI (Options.lua).
function NS.IsGamepadUIOn() return db and db.enabled or false end
function NS.ToggleGamepadUI()
    if not db then return false end
    db.enabled = not db.enabled
    if InCombatLockdown() then
        db.enabled = not db.enabled
        VUI.Print(TAG, "Not in combat: the switch reloads the interface.")
        return false
    end
    -- Switch the layout, then reload, so every Blizzard bar starts from the new layout. Measured 2026-12-15: going
    -- back from Gamepad to the player's layout without a reload left action bars 1-8 hidden in every layout (Edit
    -- Mode hides a system its layout lacks, and nothing shows it again until the interface loads).
    Apply()
    ReloadUI()
    return true
end

-- The AddOn compartment opens this module's Options page (Options.lua NS.OpenOptions), as every other module's
-- does; /gamepad keeps the switch. Refused in combat, as QualityOfLife's.
function VeritasUI_Gamepad_OnAddonCompartmentClick()
    C_Timer.After(0, function()
        if InCombatLockdown() then
            VUI.Print(TAG, VUI.COL.RED .. "Can't open Options in combat.|r")
            return
        end
        if not (NS.OpenOptions and NS.OpenOptions()) then SlashCmdList["VERITASUIGAMEPAD"]() end
    end)
end
