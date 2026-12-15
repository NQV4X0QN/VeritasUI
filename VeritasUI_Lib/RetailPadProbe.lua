-- TEMPORARY PROBE (test/retail-gamepad-probe, never released): /vui gamepad measures what Retail's client gives an
-- AddOn for controller play, before any controller module is designed. Sourced from the client dumps (KethoDoc,
-- Retail 12.1.7.71263): C_GamepadUI, C_GamepadTargeting, C_InputInterfaceStyle and Enum.BindingContext
-- .GamepadModeInGameCore all exist in Retail; CVar InputDeviceInterfaceStyle does not. Unknown, and measured here:
-- what those return in Retail and whether AddOn code may use them.
--   /vui gamepad          read-only report (also saved to VeritasUI_LibDB.retailPadProbe)
--   /vui gamepad target   1st use: start Blizzard's controller targeting; 2nd use: end it and report the pick
--   /vui gamepad context  switch Blizzard's controller binding mode on, read it, switch it back off (out of combat)
--   /vui gamepad load     probe 2: load Blizzard's Forever-only controller AddOns (a /reload undoes it)
--   /vui gamepad place    probe 2: put the spell on the cursor into the first controller slot; clear removes it
-- Blocked or forbidden calls made by this probe are printed as they happen.
local VUI = _G.VeritasUI
if not VUI then return end

local C = VUI.COL
local HasAction, GetBindingAction = _G.HasAction, _G.GetBindingAction
local lines

local function Out(msg)
    VUI.Print("Gamepad", msg)
    if lines then lines[#lines + 1] = msg end
end

-- tostring that survives a secret value (Midnight) or an error.
local function S(v)
    if _G.issecretvalue and _G.issecretvalue(v) then return "<secret>" end
    local ok, s = pcall(tostring, v)
    return ok and s or "<?>"
end

-- Calls a function by path ("C_GamepadUI.GetFirstGamepadActionStorageSlotIndex") so a missing namespace reads
-- "missing", an error reads its message, and the return values read as text.
local function Call(path, ...)
    local fn = _G
    for part in path:gmatch("[^%.]+") do
        fn = type(fn) == "table" and fn[part] or nil
    end
    if type(fn) ~= "function" then return false, "missing" end
    local res = (function(...) return { n = select("#", ...), ... } end)(pcall(fn, ...))
    if not res[1] then return false, "error: " .. S(res[2]) end
    local parts = {}
    for i = 2, res.n do parts[#parts + 1] = S(res[i]) end
    return true, (#parts > 0 and table.concat(parts, ", ") or "(no return)"), res[2]
end

local function EnumName(enum, value)
    if type(enum) ~= "table" then return S(value) end
    for k, v in pairs(enum) do
        if v == value then return k .. " (" .. S(value) .. ")" end
    end
    return S(value)
end

local function CVar(name)
    local ok, v = pcall(C_CVar.GetCVar, name)
    if not ok then return "error" end
    return v == nil and "absent" or S(v)
end

-- Blocked / forbidden calls while the probe runs: the game names the AddOn and the function.
local watch = CreateFrame("Frame")
watch:RegisterEvent("ADDON_ACTION_BLOCKED")
watch:RegisterEvent("ADDON_ACTION_FORBIDDEN")
watch:SetScript("OnEvent", function(_, event, addon, fn)
    if addon == "VeritasUI_Lib" then
        VUI.Print("Gamepad", C.RED .. event .. "|r " .. S(fn) .. (InCombatLockdown() and " (in combat)" or ""))
    end
end)

local PAD_KEYS = {
    "PAD1", "PAD2", "PAD3", "PAD4", "PAD5", "PAD6", "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT",
    "PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER", "PADLSTICK", "PADRSTICK",
    "PADFORWARD", "PADBACK", "PADSYSTEM", "PADSOCIAL",
}

local function Report()
    lines = {}
    local version, build = GetBuildInfo()
    Out(("%s %s  Forever=%s  inCombat=%s"):format(S(version), S(build), S(VUI.IS_FOREVER), S(InCombatLockdown())))

    -- 1. Interface style and the controller switches.
    local okStyle, _, style = Call("C_InputInterfaceStyle.GetCurrentStyle")
    Out("Style: " .. (okStyle and EnumName(Enum.InputDeviceInterfaceType, style) or "missing/error")
        .. "  InputDeviceInterfaceStyle=" .. CVar("InputDeviceInterfaceStyle")
        .. "  GamePadEnable=" .. CVar("GamePadEnable"))
    local _, enabled = Call("C_GamePad.IsEnabled")
    local _, device = Call("C_GamePad.GetActiveDeviceID")
    local _, using = Call("IsUsingGamepad")
    Out("C_GamePad.IsEnabled=" .. enabled .. "  activeDevice=" .. device .. "  IsUsingGamepad=" .. using)
    Out("Emulate: Shift=" .. CVar("GamePadEmulateShift") .. " Ctrl=" .. CVar("GamePadEmulateCtrl")
        .. " Alt=" .. CVar("GamePadEmulateAlt") .. "  SoftTargetEnemy=" .. CVar("SoftTargetEnemy")
        .. " SoftTargetInteract=" .. CVar("SoftTargetInteract"))

    -- 2. Blizzard's controller AddOns: loaded, loadable, and the game's reason when not.
    for _, name in ipairs({ "Blizzard_Gamepad", "Blizzard_GamepadActionBars", "Blizzard_GamepadTargeting",
        "Blizzard_GamepadInfoHUD", "Blizzard_GamepadSmartNavigation", "Blizzard_GamepadSharedUtility" }) do
        local loaded = C_AddOns.IsAddOnLoaded(name)
        local ok, _, _, _, loadable, reason = pcall(C_AddOns.GetAddOnInfo, name)
        Out(("%s: loaded=%s loadable=%s reason=%s"):format(name:gsub("^Blizzard_", ""), S(loaded),
            ok and S(loadable) or "error", ok and S(reason) or "error"))
    end

    -- 3. Controller action slots: where they start, whether they are valid, and whether any hold an action.
    local okFirst, firstText, first = Call("C_GamepadUI.GetFirstGamepadActionStorageSlotIndex")
    local _, petText = Call("C_GamepadUI.GetFirstGamepadPetActionStorageSlotIndex")
    local _, stanceText = Call("C_GamepadUI.GetFirstGamepadActionBarStorageSlotIndexForActiveStance")
    Out("Slots: first=" .. firstText .. "  pet=" .. petText .. "  stance=" .. stanceText)
    if okFirst and type(first) == "number" then
        local valid, filled, sample = 0, 0, nil
        for slot = first, first + 199 do
            local okV, _, isValid = Call("C_GamepadUI.IsValidGamepadActionStorageSlotIndex", slot)
            if not (okV and isValid) then break end
            valid = valid + 1
            if HasAction(slot) then
                filled = filled + 1
                if not sample then
                    local _, info = Call("GetActionInfo", slot)
                    sample = slot .. " = " .. info
                end
            end
        end
        Out(("Slots from %d: %d valid, %d holding an action%s"):format(first, valid, filled,
            sample and ("  first: " .. sample) or ""))
    end

    -- 4. Binding mode and the pad buttons' current bindings.
    local ctx = Enum.BindingContext and Enum.BindingContext.GamepadModeInGameCore
    local _, active = Call("C_KeyBindings.IsBindingContextActive", ctx)
    Out("Binding mode GamepadModeInGameCore=" .. S(ctx) .. " active=" .. active)
    local bound = {}
    for _, key in ipairs(PAD_KEYS) do
        local action = GetBindingAction(key, true)
        if action and action ~= "" then bound[#bound + 1] = key .. "=" .. action end
    end
    Out("Pad bindings (" .. #bound .. "): " .. (#bound > 0 and table.concat(bound, "  ") or "none"))

    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    _G.VeritasUI_LibDB.retailPadProbe = { at = date("%Y-%m-%d %H:%M:%S"), lines = lines }
    lines = nil
    VUI.Print("Gamepad", C.YELLOW .. "/vui gamepad target|r and " .. C.YELLOW
        .. "/vui gamepad context|r test the rest.")
end

-- Blizzard's controller targeting from AddOn code. 1st use starts it (aim with the stick at an enemy), 2nd ends it;
-- Blizzard's own path is the same pair (Blizzard_GamepadTargeting/TargetLogic.lua:134-155).
local targeting = false
local targetBefore
local function Target()
    local combat = InCombatLockdown() and " (in combat)" or ""
    if not targeting then
        targetBefore = S(UnitName("target") or "none")
        local filter = Enum.GamepadTargetingFilters and Enum.GamepadTargetingFilters.Hostile
        local okF, f = Call("C_GamepadTargeting.SetFilter", filter)
        local okE, e = Call("C_GamepadTargeting.Enable")
        targeting = okE
        VUI.Print("Gamepad", "Targeting start" .. combat .. ": SetFilter " .. (okF and "ok" or f)
            .. ", Enable " .. (okE and "ok" or e) .. "  target before: " .. targetBefore)
        if okE then
            VUI.Print("Gamepad", "Aim at an enemy with the stick, then type " .. C.YELLOW
                .. "/vui gamepad target|r again.")
        end
    else
        targeting = false
        local okD, d = Call("C_GamepadTargeting.Disable")
        VUI.Print("Gamepad", "Targeting end" .. combat .. ": Disable " .. (okD and ("ok, returned " .. d) or d)
            .. "  target before: " .. S(targetBefore) .. "  now: " .. S(UnitName("target") or "none"))
    end
end

-- Probe 2: load Blizzard's four Forever-only controller AddOns in Retail (build 1 read them as loadable=true with no
-- reason, despite AllowLoadGameType camelot in their TOCs). Dependency order from those TOCs. A /reload undoes it.
local function Load()
    if InCombatLockdown() then VUI.Print("Gamepad", "Out of combat only."); return end
    for _, name in ipairs({ "Blizzard_Gamepad", "Blizzard_GamepadActionBars", "Blizzard_GamepadTargeting",
        "Blizzard_GamepadInfoHUD" }) do
        local ok, loaded, reason = pcall(C_AddOns.LoadAddOn, name)
        VUI.Print("Gamepad", ("Load %s: %s loaded=%s reason=%s  now loaded=%s"):format(name:gsub("^Blizzard_", ""),
            ok and "ok" or ("error: " .. S(loaded)), S(ok and loaded), S(ok and reason),
            S(C_AddOns.IsAddOnLoaded(name))))
    end
    local bar = _G.GamepadMainActionBarFrame
    VUI.Print("Gamepad", "GamepadMainActionBarFrame=" .. (bar and ("exists, shown=" .. S(bar:IsShown())) or "absent")
        .. "  GamepadMode=" .. S(_G.GamepadMode ~= nil) .. "  MainActionBar shown="
        .. S(_G.MainActionBar and _G.MainActionBar:IsShown()))
    VUI.Print("Gamepad", C.YELLOW .. "/reload|r undoes this.")
end

-- Probe 2: can an action be stored in the first controller slot (181 in build 1)? Pick a spell up from the Spellbook
-- first, then type the command. Persistence: /vui gamepad after a relog shows "1 holding an action".
local function Place()
    if InCombatLockdown() then VUI.Print("Gamepad", "Out of combat only."); return end
    local okF, _, first = Call("C_GamepadUI.GetFirstGamepadActionStorageSlotIndex")
    if not (okF and type(first) == "number") then VUI.Print("Gamepad", "No controller slot index."); return end
    local cursor = GetCursorInfo()
    if not cursor then VUI.Print("Gamepad", "Pick a spell up from the Spellbook first."); return end
    local okP, p = Call("PlaceAction", first)
    if GetCursorInfo() then ClearCursor() end
    local _, info = Call("GetActionInfo", first)
    VUI.Print("Gamepad", ("Place %s in slot %d: %s  HasAction=%s  info=%s"):format(S(cursor), first,
        okP and "ok" or p, S(HasAction(first)), info))
end

local function Clear()
    if InCombatLockdown() then VUI.Print("Gamepad", "Out of combat only."); return end
    local okF, _, first = Call("C_GamepadUI.GetFirstGamepadActionStorageSlotIndex")
    if not (okF and type(first) == "number") then return end
    Call("PickupAction", first)
    ClearCursor()
    VUI.Print("Gamepad", ("Slot %d cleared: HasAction=%s"):format(first, S(HasAction(first))))
end

-- Blizzard's controller binding mode: on, read, off again in the same call, so nothing is left changed.
local function Context()
    if InCombatLockdown() then VUI.Print("Gamepad", "Out of combat only."); return end
    local ctx = Enum.BindingContext and Enum.BindingContext.GamepadModeInGameCore
    local _, before = Call("C_KeyBindings.IsBindingContextActive", ctx)
    local okA, a = Call("C_KeyBindings.ActivateBindingContext", ctx)
    local _, during = Call("C_KeyBindings.IsBindingContextActive", ctx)
    local okD, d = "skipped", ""
    if before ~= "true" then okD, d = Call("C_KeyBindings.DeactivateBindingContext", ctx) end
    local _, after = Call("C_KeyBindings.IsBindingContextActive", ctx)
    VUI.Print("Gamepad", ("Binding mode: before=%s  Activate %s  during=%s  Deactivate %s  after=%s"):format(
        before, okA and "ok" or a, during, okD == true and "ok" or (okD == "skipped" and "skipped" or d), after))
end

-- Probe 3: which controller-bar art Retail can draw. Retail's atlas table has 273 gamepad atlases (sheet file 8367162,
-- the older art); Forever's bar uses newer ones (sheet file 8532526, e.g. ...-border-normal) that Retail's atlas table
-- lacks (KethoDoc AtlasInfo dumps, 12.1.7.71263 vs 1.60.1.71139). Top row: Forever's file drawn by ID with Forever's
-- coordinates -- blank cells = the file is not in Retail. Bottom row: Retail's own atlases (red = atlas missing).
local FOREVER_SHEET = 8532526
local FOREVER_ART = {   -- label, left, right, top, bottom (Forever AtlasInfo)
    { "circle border", 0.49853515625, 0.52978515625, 0.0009765625, 0.0634765625 },
    { "square border", 0.75634765625, 0.78759765625, 0.0654296875, 0.1279296875 },
    { "circle A", 0.82080078125, 0.85205078125, 0.0009765625, 0.0634765625 },
    { "square D-pad", 0.56298828125, 0.59423828125, 0.2587890625, 0.3212890625 },
    { "trigger glow", 0.93701171875, 0.99951171875, 0.18798828125, 0.25244140625 },
}
local RETAIL_ART = {
    "gamepad-actionbar-circleslot-frame", "gamepad-actionbar-squareslot-frame",
    "gamepad-actionbar-circleslot-empty-xba", "gamepad-actionbar-squareslot-empty-dpadleft", "gamepad-actionbar-bg",
}
local artFrame
local function Art()
    if artFrame then artFrame:SetShown(not artFrame:IsShown()); return end
    artFrame = CreateFrame("Frame", nil, UIParent)
    artFrame:SetSize(5 * 90, 2 * 100)
    artFrame:SetPoint("CENTER", 0, 120)
    local function Cell(row, col, label)
        local t = artFrame:CreateTexture(nil, "ARTWORK")
        t:SetSize(64, 64)
        t:SetPoint("TOPLEFT", (col - 1) * 90, -(row - 1) * 100)
        local fs = artFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOP", t, "BOTTOM", 0, -2)
        fs:SetText(label)
        return t
    end
    for i, a in ipairs(FOREVER_ART) do
        local t = Cell(1, i, "F: " .. a[1])
        t:SetTexture(FOREVER_SHEET)
        t:SetTexCoord(a[2], a[3], a[4], a[5])
    end
    for i, name in ipairs(RETAIL_ART) do
        local t = Cell(2, i, "R: " .. (name:gsub("^gamepad%-actionbar%-", "")))
        if not t:SetAtlas(name) then t:SetColorTexture(1, 0, 0, 0.5) end
    end
    VUI.Print("Gamepad", "Art shown above the centre of the screen; " .. C.YELLOW .. "/vui gamepad art|r hides it.")
end

-- Probe 4 (run in WoW FOREVER): /vui gamepad atlases saves C_Texture.GetAtlasInfo for every atlas Forever's controller
-- UI names (Blizzard_Gamepad* sources, Gethe forever) plus every "gamepad-" atlas in Forever's client (KethoDoc
-- AtlasInfo 1.60.1.71139) into VeritasUI_LibDB.foreverAtlases -- file, size and texture coordinates as the client has
-- them, so Retail can draw Forever's art pixel for pixel from the same files.
local ATLAS_NAMES = [[
128-redbutton-exit CircleMask SquareMask UI-HUD-MicroMenu-Communities-Icon-Notification UI-World-Quest-golden-line
common-icon-backarrow common-icon-forwardarrow crosshair_inspect_32 cursor_item_32
gamepad-ability-icon-indicator-downgreen gamepad-ability-icon-indicator-leftred
gamepad-ability-icon-indicator-rightred gamepad-ability-icon-indicator-upgreen gamepad-ability-icon-jump
gamepad-actionbar-bg gamepad-actionbar-circleslot-aoetarget gamepad-actionbar-circleslot-aoetarget-mask
gamepad-actionbar-circleslot-bg gamepad-actionbar-circleslot-blank-disabled
gamepad-actionbar-circleslot-blank-hover gamepad-actionbar-circleslot-blank-normal
gamepad-actionbar-circleslot-blank-pressed gamepad-actionbar-circleslot-blank-selected
gamepad-actionbar-circleslot-border-disabled gamepad-actionbar-circleslot-border-hover
gamepad-actionbar-circleslot-border-normal gamepad-actionbar-circleslot-border-pressed
gamepad-actionbar-circleslot-border-selected gamepad-actionbar-circleslot-castend-mask
gamepad-actionbar-circleslot-casting gamepad-actionbar-circleslot-channel gamepad-actionbar-circleslot-dropshadow
gamepad-actionbar-circleslot-empty-pscircle gamepad-actionbar-circleslot-empty-pscross
gamepad-actionbar-circleslot-empty-psquare gamepad-actionbar-circleslot-empty-pstriangle
gamepad-actionbar-circleslot-empty-xba gamepad-actionbar-circleslot-empty-xbb
gamepad-actionbar-circleslot-empty-xbx gamepad-actionbar-circleslot-empty-xby
gamepad-actionbar-circleslot-emptyframe gamepad-actionbar-circleslot-frame
gamepad-actionbar-circleslot-iconframe-border gamepad-actionbar-circleslot-interrupt
gamepad-actionbar-circleslot-interrupt-mask gamepad-actionbar-circleslot-permabound
gamepad-actionbar-circleslot-petautocast-mask gamepad-actionbar-circleslot-petautocastcorners
gamepad-actionbar-circleslot-ps-circle-disabled gamepad-actionbar-circleslot-ps-circle-hover
gamepad-actionbar-circleslot-ps-circle-normal gamepad-actionbar-circleslot-ps-circle-pressed
gamepad-actionbar-circleslot-ps-circle-selected gamepad-actionbar-circleslot-ps-cross-disabled
gamepad-actionbar-circleslot-ps-cross-hover gamepad-actionbar-circleslot-ps-cross-normal
gamepad-actionbar-circleslot-ps-cross-pressed gamepad-actionbar-circleslot-ps-cross-selected
gamepad-actionbar-circleslot-ps-square-disabled gamepad-actionbar-circleslot-ps-square-hover
gamepad-actionbar-circleslot-ps-square-normal gamepad-actionbar-circleslot-ps-square-pressed
gamepad-actionbar-circleslot-ps-square-selected gamepad-actionbar-circleslot-ps-triangle-disabled
gamepad-actionbar-circleslot-ps-triangle-hover gamepad-actionbar-circleslot-ps-triangle-normal
gamepad-actionbar-circleslot-ps-triangle-pressed gamepad-actionbar-circleslot-ps-triangle-selected
gamepad-actionbar-circleslot-toggle gamepad-actionbar-circleslot-xbox-a-disabled
gamepad-actionbar-circleslot-xbox-a-hover gamepad-actionbar-circleslot-xbox-a-normal
gamepad-actionbar-circleslot-xbox-a-pressed gamepad-actionbar-circleslot-xbox-a-selected
gamepad-actionbar-circleslot-xbox-b-disabled gamepad-actionbar-circleslot-xbox-b-hover
gamepad-actionbar-circleslot-xbox-b-normal gamepad-actionbar-circleslot-xbox-b-pressed
gamepad-actionbar-circleslot-xbox-b-selected gamepad-actionbar-circleslot-xbox-x-disabled
gamepad-actionbar-circleslot-xbox-x-hover gamepad-actionbar-circleslot-xbox-x-normal
gamepad-actionbar-circleslot-xbox-x-pressed gamepad-actionbar-circleslot-xbox-x-selected
gamepad-actionbar-circleslot-xbox-y-disabled gamepad-actionbar-circleslot-xbox-y-hover
gamepad-actionbar-circleslot-xbox-y-normal gamepad-actionbar-circleslot-xbox-y-pressed
gamepad-actionbar-circleslot-xbox-y-selected gamepad-actionbar-circleslot-xtradropshadow
gamepad-actionbar-edit-icon-clear gamepad-actionbar-edit-icon-move gamepad-actionbar-flyout-octagon-cardinal-active
gamepad-actionbar-flyout-octagon-cardinal-bg gamepad-actionbar-flyout-octagon-cardinal-mask
gamepad-actionbar-flyout-octagon-cardinal-pushed gamepad-actionbar-flyout-octagon-cardinal-shadow
gamepad-actionbar-flyout-octagon-diagonal-active gamepad-actionbar-flyout-octagon-diagonal-bg
gamepad-actionbar-flyout-octagon-diagonal-mask gamepad-actionbar-flyout-octagon-diagonal-pushed
gamepad-actionbar-flyout-octagon-diagonal-shadow gamepad-actionbar-flyout-quad-active
gamepad-actionbar-flyout-quad-bg gamepad-actionbar-flyout-quad-mask gamepad-actionbar-flyout-quad-pushed
gamepad-actionbar-flyout-quad-shadow gamepad-actionbar-focus-BG-circ gamepad-actionbar-focus-BG-section
gamepad-actionbar-focus-BG-square gamepad-actionbar-focus-bg-circ gamepad-actionbar-focus-bg-section
gamepad-actionbar-focus-bg-square gamepad-actionbar-focus-border-circ gamepad-actionbar-focus-border-square
gamepad-actionbar-focus-keybind-BG gamepad-actionbar-focus-keybind-bg gamepad-actionbar-fx-circGlw
gamepad-actionbar-fx-circglw gamepad-actionbar-fx-controls-behind gamepad-actionbar-fx-magicDust1
gamepad-actionbar-fx-magicDust2 gamepad-actionbar-fx-particles1 gamepad-actionbar-fx-particles2
gamepad-actionbar-fx-particles3 gamepad-actionbar-fx-particlesBlur1 gamepad-actionbar-fx-particlesBlur2
gamepad-actionbar-fx-particlesBlur3 gamepad-actionbar-fx-particlesSingle1 gamepad-actionbar-fx-particlesSingle2
gamepad-actionbar-fx-particlesSingle3 gamepad-actionbar-fx-particlessingle1 gamepad-actionbar-fx-particlessingle2
gamepad-actionbar-fx-particlessingle3 gamepad-actionbar-fx-squareGlw gamepad-actionbar-fx-squareglw
gamepad-actionbar-fx-trigger-behind gamepad-actionbar-fx-triggerL-top gamepad-actionbar-fx-triggerL-top-PS
gamepad-actionbar-fx-triggerL-top-Switch gamepad-actionbar-fx-triggerL-top-ps
gamepad-actionbar-fx-triggerL-top-switch gamepad-actionbar-fx-triggerR-top gamepad-actionbar-fx-triggerR-top-PS
gamepad-actionbar-fx-triggerR-top-ps gamepad-actionbar-fx-triggerR-top-switch gamepad-actionbar-glow-circ
gamepad-actionbar-glow-square gamepad-actionbar-interrupt-overlayglow gamepad-actionbar-numericalpage-1-disabled
gamepad-actionbar-numericalpage-1-normal gamepad-actionbar-numericalpage-1-pressed
gamepad-actionbar-numericalpage-1-selected gamepad-actionbar-numericalpage-2-disabled
gamepad-actionbar-numericalpage-2-normal gamepad-actionbar-numericalpage-2-pressed
gamepad-actionbar-numericalpage-2-selected gamepad-actionbar-numericalpage-3-disabled
gamepad-actionbar-numericalpage-3-normal gamepad-actionbar-numericalpage-3-pressed
gamepad-actionbar-numericalpage-3-selected gamepad-actionbar-pageunit-1-disabled
gamepad-actionbar-pageunit-1-normal gamepad-actionbar-pageunit-1-pressed gamepad-actionbar-pageunit-1-selected
gamepad-actionbar-pageunit-2-disabled gamepad-actionbar-pageunit-2-normal gamepad-actionbar-pageunit-2-pressed
gamepad-actionbar-pageunit-2-selected gamepad-actionbar-pageunit-3-disabled gamepad-actionbar-pageunit-3-normal
gamepad-actionbar-pageunit-3-pressed gamepad-actionbar-pageunit-3-selected gamepad-actionbar-petautocast-ants
gamepad-actionbar-possess-pet-icon gamepad-actionbar-possessbar-bg gamepad-actionbar-ps-circle-disabled
gamepad-actionbar-ps-circle-normal gamepad-actionbar-ps-circle-pressed gamepad-actionbar-ps-circle-selected
gamepad-actionbar-ps-cross-disabled gamepad-actionbar-ps-cross-normal gamepad-actionbar-ps-cross-pressed
gamepad-actionbar-ps-cross-selected gamepad-actionbar-ps-disabled gamepad-actionbar-ps-normal
gamepad-actionbar-ps-pressed gamepad-actionbar-ps-selected gamepad-actionbar-ps-square-disabled
gamepad-actionbar-ps-square-normal gamepad-actionbar-ps-square-pressed gamepad-actionbar-ps-square-selected
gamepad-actionbar-ps-triangle-disabled gamepad-actionbar-ps-triangle-normal gamepad-actionbar-ps-triangle-pressed
gamepad-actionbar-ps-triangle-selected gamepad-actionbar-slot-bg gamepad-actionbar-slot-bg-empty
gamepad-actionbar-slot-bg-gryphon gamepad-actionbar-slot-bg-interact gamepad-actionbar-slot-bg-neutral
gamepad-actionbar-slot-bg-unbound gamepad-actionbar-slot-frame-focused gamepad-actionbar-slot-frame-neutral
gamepad-actionbar-slot-frame-quest gamepad-actionbar-slot-frame-select gamepad-actionbar-square-disabled
gamepad-actionbar-square-down-disabled gamepad-actionbar-square-down-normal gamepad-actionbar-square-down-pressed
gamepad-actionbar-square-down-selected gamepad-actionbar-square-left-disabled gamepad-actionbar-square-left-normal
gamepad-actionbar-square-left-pressed gamepad-actionbar-square-left-selected gamepad-actionbar-square-normal
gamepad-actionbar-square-pressed gamepad-actionbar-square-right-disabled gamepad-actionbar-square-right-normal
gamepad-actionbar-square-right-pressed gamepad-actionbar-square-right-selected gamepad-actionbar-square-selected
gamepad-actionbar-square-up-disabled gamepad-actionbar-square-up-normal gamepad-actionbar-square-up-pressed
gamepad-actionbar-square-up-selected gamepad-actionbar-squareslot-aoetarget
gamepad-actionbar-squareslot-aoetarget-mask gamepad-actionbar-squareslot-bg
gamepad-actionbar-squareslot-blank-disabled gamepad-actionbar-squareslot-blank-hover
gamepad-actionbar-squareslot-blank-normal gamepad-actionbar-squareslot-blank-pressed
gamepad-actionbar-squareslot-blank-selected gamepad-actionbar-squareslot-border-disabled
gamepad-actionbar-squareslot-border-hover gamepad-actionbar-squareslot-border-normal
gamepad-actionbar-squareslot-border-pressed gamepad-actionbar-squareslot-border-selected
gamepad-actionbar-squareslot-castend-mask gamepad-actionbar-squareslot-casting gamepad-actionbar-squareslot-channel
gamepad-actionbar-squareslot-dropshadow gamepad-actionbar-squareslot-empty-dpaddown
gamepad-actionbar-squareslot-empty-dpadleft gamepad-actionbar-squareslot-empty-dpadright
gamepad-actionbar-squareslot-empty-dpadup gamepad-actionbar-squareslot-emptyframe
gamepad-actionbar-squareslot-frame gamepad-actionbar-squareslot-generic-dpaddown-disabled
gamepad-actionbar-squareslot-generic-dpaddown-hover gamepad-actionbar-squareslot-generic-dpaddown-normal
gamepad-actionbar-squareslot-generic-dpaddown-pressed gamepad-actionbar-squareslot-generic-dpaddown-selected
gamepad-actionbar-squareslot-generic-dpadleft-disabled gamepad-actionbar-squareslot-generic-dpadleft-hover
gamepad-actionbar-squareslot-generic-dpadleft-normal gamepad-actionbar-squareslot-generic-dpadleft-pressed
gamepad-actionbar-squareslot-generic-dpadleft-selected gamepad-actionbar-squareslot-generic-dpadright-disabled
gamepad-actionbar-squareslot-generic-dpadright-hover gamepad-actionbar-squareslot-generic-dpadright-normal
gamepad-actionbar-squareslot-generic-dpadright-pressed gamepad-actionbar-squareslot-generic-dpadright-selected
gamepad-actionbar-squareslot-generic-dpadup-disabled gamepad-actionbar-squareslot-generic-dpadup-hover
gamepad-actionbar-squareslot-generic-dpadup-normal gamepad-actionbar-squareslot-generic-dpadup-pressed
gamepad-actionbar-squareslot-generic-dpadup-selected gamepad-actionbar-squareslot-interrupt
gamepad-actionbar-squareslot-interrupt_mask gamepad-actionbar-squareslot-permabound
gamepad-actionbar-squareslot-petautocast-mask gamepad-actionbar-squareslot-petautocastcorners
gamepad-actionbar-squareslot-toggle gamepad-actionbar-squareslot-xtradropshadow gamepad-actionbar-stance-backing
gamepad-actionbar-targeting-overlayglow gamepad-actionbar-trigger-lb-disabled gamepad-actionbar-trigger-lb-normal
gamepad-actionbar-trigger-lb-pressed gamepad-actionbar-trigger-lb-selected gamepad-actionbar-trigger-rb-disabled
gamepad-actionbar-trigger-rb-normal gamepad-actionbar-trigger-rb-pressed gamepad-actionbar-trigger-rb-selected
gamepad-actionbar-xbox-a-disabled gamepad-actionbar-xbox-a-normal gamepad-actionbar-xbox-a-pressed
gamepad-actionbar-xbox-a-selected gamepad-actionbar-xbox-b-disabled gamepad-actionbar-xbox-b-normal
gamepad-actionbar-xbox-b-pressed gamepad-actionbar-xbox-b-selected gamepad-actionbar-xbox-disabled
gamepad-actionbar-xbox-normal gamepad-actionbar-xbox-pressed gamepad-actionbar-xbox-selected
gamepad-actionbar-xbox-x-disabled gamepad-actionbar-xbox-x-normal gamepad-actionbar-xbox-x-pressed
gamepad-actionbar-xbox-x-selected gamepad-actionbar-xbox-y-disabled gamepad-actionbar-xbox-y-normal
gamepad-actionbar-xbox-y-pressed gamepad-actionbar-xbox-y-selected gamepad-base-context-menu-list
gamepad-base-context-menu-list-selected gamepad-base-search-list gamepad-base-search-list-selected
gamepad-controller-map-btn-background gamepad-controller-map-divider gamepad-controller-map-text-background
gamepad-flyout-circular-base gamepad-flyout-circular-slot-backdrop gamepad-flyout-circular-slot-disabled
gamepad-flyout-circular-slot-down gamepad-flyout-circular-slot-down-mask gamepad-flyout-circular-slot-highlight
gamepad-flyout-circular-slot-mask gamepad-flyout-circular-slot-normal gamepad-flyout-circular-slot-over
gamepad-flyout-circular-slot-over-border gamepad-flyout-circular-slot-selected gamepad-flyout-selection-indicator
gamepad-flyout-square-base gamepad-flyout-square-slot-backdrop gamepad-flyout-square-slot-disabled
gamepad-flyout-square-slot-down gamepad-flyout-square-slot-down-mask gamepad-flyout-square-slot-highlight
gamepad-flyout-square-slot-mask gamepad-flyout-square-slot-normal gamepad-flyout-square-slot-over
gamepad-flyout-square-slot-over-border gamepad-flyout-square-slot-selected gamepad-footer-slot-bg
gamepad-footer-slot-frameenabled gamepad-footer-slot-framefocused gamepad-footer-slot-frameneutral
gamepad-generic-32x-dpad-down gamepad-generic-32x-dpad-left gamepad-generic-32x-dpad-right
gamepad-generic-32x-dpad-up gamepad-generic-dpad-x-axis gamepad-generic-dpad-y-axis gamepad-glues-footer-bga
gamepad-glues-realmselect-uprightcorner gamepad-hud-actionbar-cast-fill gamepad-hud-actionbar-casting-complete-glow
gamepad-hud-actionbar-channel-complete-glow gamepad-hud-actionbar-channel-fill gamepad-hud-icon-filter
gamepad-hud-icon-page-down gamepad-hud-icon-page-na gamepad-hud-icon-page-up gamepad-hud-inputlegend-bottomrow
gamepad-hud-inputlegend-toprow gamepad-hud-modifier-bg-a gamepad-hud-modifier-bg-b gamepad-hud-reticle-eye
gamepad-hud-reticle-full-target gamepad-hud-reticle-greyscale gamepad-hud-reticle-half-target gamepad-largecursor
gamepad-largecursor-white gamepad-map-texture-mask gamepad-mapquestlog-bg-vignette gamepad-mapquestlog-bg-woodtile
gamepad-mapquestlog-bgtile-2k gamepad-mapquestlog-cursor-diamond-gold gamepad-mapquestlog-frame-focus
gamepad-mapquestlog-map-universaltrim gamepad-mapquestlog-maps-dropshadow gamepad-menu-checkbox-disabled
gamepad-menu-checkbox-normal gamepad-menu-checkbox-over gamepad-menu-checkbox-pressed
gamepad-menuproxy-focus-prototype gamepad-micromenu-icon-bag gamepad-micromenu-icon-quest
gamepad-micromenu-icon-quickselecthud gamepad-micromenu-icon-radialgamemenu gamepad-press&amp;hold-loadBar
gamepad-press&amp;hold-loadBar-BG gamepad-press&amp;hold-loadBar-glw-BG gamepad-press&amp;hold-spinnerTip
gamepad-press&hold-indicator gamepad-press&hold-indicator-BG gamepad-press&hold-loadBar
gamepad-press&hold-loadBar-BG gamepad-press&hold-loadBar-glw-BG gamepad-press&hold-spinnerTip gamepad-ps-32x-circle
gamepad-ps-32x-dpad gamepad-ps-32x-dpad-down gamepad-ps-32x-dpad-home gamepad-ps-32x-dpad-left
gamepad-ps-32x-dpad-right gamepad-ps-32x-dpad-up gamepad-ps-32x-l1 gamepad-ps-32x-l2 gamepad-ps-32x-l3
gamepad-ps-32x-lstick gamepad-ps-32x-options gamepad-ps-32x-r1 gamepad-ps-32x-r2 gamepad-ps-32x-r3
gamepad-ps-32x-rstick gamepad-ps-32x-secondaryshortcut-face-circle gamepad-ps-32x-secondaryshortcut-face-cross
gamepad-ps-32x-secondaryshortcut-face-square gamepad-ps-32x-secondaryshortcut-face-triangle
gamepad-ps-32x-secondaryshortcut-ps5dualsensemenu-create gamepad-ps-32x-secondaryshortcut-trigger-l2
gamepad-ps-32x-secondaryshortcut-trigger-r2 gamepad-ps-32x-share gamepad-ps-32x-square gamepad-ps-32x-touchpad
gamepad-ps-32x-triangle gamepad-ps-32x-x gamepad-ps-36x-secondaryshortcut-Ps5dualsensemenu-touchpad
gamepad-ps-36x-secondaryshortcut-share gamepad-ps-36x-secondaryshortcut-shoulder-l1
gamepad-ps-36x-secondaryshortcut-shoulder-r1 gamepad-ps-36x-secondaryshortcut-touchpad
gamepad-ps-36x-secondaryshortcut-trigger-l2 gamepad-ps-38x-primaryshortcut-Ps5dualsensemenu-touchpad
gamepad-ps-64x-l2 gamepad-ps-64x-primaryshortcut-trigger-l2_ALT gamepad-ps-64x-primaryshortcut-trigger-r2_ALT
gamepad-ps-64x-r2 gamepad-ps-buttoncircle-disabled gamepad-ps-buttoncircle-down
gamepad-ps-buttoncircle-flat-disabled gamepad-ps-buttoncircle-flat-down gamepad-ps-buttoncircle-flat-focus
gamepad-ps-buttoncircle-flat-normal gamepad-ps-buttoncircle-flat-over gamepad-ps-buttoncircle-focus
gamepad-ps-buttoncircle-normal gamepad-ps-buttoncircle-over gamepad-ps-buttoncrox-disabled
gamepad-ps-buttoncrox-down gamepad-ps-buttoncrox-flat-disabled gamepad-ps-buttoncrox-flat-down
gamepad-ps-buttoncrox-flat-focus gamepad-ps-buttoncrox-flat-normal gamepad-ps-buttoncrox-flat-over
gamepad-ps-buttoncrox-focus gamepad-ps-buttoncrox-normal gamepad-ps-buttoncrox-over
gamepad-ps-buttonsquare-disabled gamepad-ps-buttonsquare-down gamepad-ps-buttonsquare-flat-disabled
gamepad-ps-buttonsquare-flat-down gamepad-ps-buttonsquare-flat-focus gamepad-ps-buttonsquare-flat-normal
gamepad-ps-buttonsquare-flat-over gamepad-ps-buttonsquare-focus gamepad-ps-buttonsquare-normal
gamepad-ps-buttonsquare-over gamepad-ps-buttontriangle-disabled gamepad-ps-buttontriangle-down
gamepad-ps-buttontriangle-flat-disabled gamepad-ps-buttontriangle-flat-down gamepad-ps-buttontriangle-flat-focus
gamepad-ps-buttontriangle-flat-normal gamepad-ps-buttontriangle-flat-over gamepad-ps-buttontriangle-focus
gamepad-ps-buttontriangle-normal gamepad-ps-buttontriangle-over gamepad-ps-dpadall-disabled gamepad-ps-dpadall-down
gamepad-ps-dpadall-flat-disabled gamepad-ps-dpadall-flat-down gamepad-ps-dpadall-flat-focus
gamepad-ps-dpadall-flat-normal gamepad-ps-dpadall-flat-over gamepad-ps-dpadall-focus gamepad-ps-dpadall-normal
gamepad-ps-dpadall-over gamepad-ps-dpaddown-disabled gamepad-ps-dpaddown-down gamepad-ps-dpaddown-flat-disabled
gamepad-ps-dpaddown-flat-down gamepad-ps-dpaddown-flat-focus gamepad-ps-dpaddown-flat-normal
gamepad-ps-dpaddown-flat-over gamepad-ps-dpaddown-focus gamepad-ps-dpaddown-normal gamepad-ps-dpaddown-over
gamepad-ps-dpadleft-disabled gamepad-ps-dpadleft-down gamepad-ps-dpadleft-flat-disabled
gamepad-ps-dpadleft-flat-down gamepad-ps-dpadleft-flat-focus gamepad-ps-dpadleft-flat-normal
gamepad-ps-dpadleft-flat-over gamepad-ps-dpadleft-focus gamepad-ps-dpadleft-normal gamepad-ps-dpadleft-over
gamepad-ps-dpadleftright-disabled gamepad-ps-dpadleftright-down gamepad-ps-dpadleftright-flat-disabled
gamepad-ps-dpadleftright-flat-down gamepad-ps-dpadleftright-flat-focus gamepad-ps-dpadleftright-flat-normal
gamepad-ps-dpadleftright-flat-over gamepad-ps-dpadleftright-focus gamepad-ps-dpadleftright-normal
gamepad-ps-dpadleftright-over gamepad-ps-dpadright-disabled gamepad-ps-dpadright-down
gamepad-ps-dpadright-flat-disabled gamepad-ps-dpadright-flat-down gamepad-ps-dpadright-flat-focus
gamepad-ps-dpadright-flat-normal gamepad-ps-dpadright-flat-over gamepad-ps-dpadright-focus
gamepad-ps-dpadright-normal gamepad-ps-dpadright-over gamepad-ps-dpadup-disabled gamepad-ps-dpadup-down
gamepad-ps-dpadup-flat-disabled gamepad-ps-dpadup-flat-down gamepad-ps-dpadup-flat-focus
gamepad-ps-dpadup-flat-normal gamepad-ps-dpadup-flat-over gamepad-ps-dpadup-focus gamepad-ps-dpadup-normal
gamepad-ps-dpadup-over gamepad-ps-dpadupdown-disabled gamepad-ps-dpadupdown-down
gamepad-ps-dpadupdown-flat-disabled gamepad-ps-dpadupdown-flat-down gamepad-ps-dpadupdown-flat-focus
gamepad-ps-dpadupdown-flat-normal gamepad-ps-dpadupdown-flat-over gamepad-ps-dpadupdown-focus
gamepad-ps-dpadupdown-normal gamepad-ps-dpadupdown-over gamepad-ps-menu-disabled gamepad-ps-menu-down
gamepad-ps-menu-flat-disabled gamepad-ps-menu-flat-down gamepad-ps-menu-flat-focus gamepad-ps-menu-flat-normal
gamepad-ps-menu-flat-over gamepad-ps-menu-focus gamepad-ps-menu-normal gamepad-ps-menu-over
gamepad-ps-pslogo-disabled gamepad-ps-pslogo-down gamepad-ps-pslogo-flat-disabled gamepad-ps-pslogo-flat-down
gamepad-ps-pslogo-flat-focus gamepad-ps-pslogo-flat-normal gamepad-ps-pslogo-flat-over gamepad-ps-pslogo-focus
gamepad-ps-pslogo-normal gamepad-ps-pslogo-over gamepad-ps-stickl-disabled gamepad-ps-stickl-down
gamepad-ps-stickl-flat-disabled gamepad-ps-stickl-flat-down gamepad-ps-stickl-flat-focus
gamepad-ps-stickl-flat-normal gamepad-ps-stickl-flat-over gamepad-ps-stickl-focus gamepad-ps-stickl-normal
gamepad-ps-stickl-over gamepad-ps-stickl3-disabled gamepad-ps-stickl3-down gamepad-ps-stickl3-flat-disabled
gamepad-ps-stickl3-flat-down gamepad-ps-stickl3-flat-focus gamepad-ps-stickl3-flat-normal
gamepad-ps-stickl3-flat-over gamepad-ps-stickl3-focus gamepad-ps-stickl3-normal gamepad-ps-stickl3-over
gamepad-ps-stickr-disabled gamepad-ps-stickr-down gamepad-ps-stickr-flat-disabled gamepad-ps-stickr-flat-down
gamepad-ps-stickr-flat-focus gamepad-ps-stickr-flat-normal gamepad-ps-stickr-flat-over gamepad-ps-stickr-focus
gamepad-ps-stickr-leftright-disabled gamepad-ps-stickr-leftright-down gamepad-ps-stickr-leftright-flat-disabled
gamepad-ps-stickr-leftright-flat-down gamepad-ps-stickr-leftright-flat-focus
gamepad-ps-stickr-leftright-flat-normal gamepad-ps-stickr-leftright-flat-over gamepad-ps-stickr-leftright-focus
gamepad-ps-stickr-leftright-normal gamepad-ps-stickr-leftright-over gamepad-ps-stickr-normal gamepad-ps-stickr-over
gamepad-ps-stickr-updown-disabled gamepad-ps-stickr-updown-down gamepad-ps-stickr-updown-flat-disabled
gamepad-ps-stickr-updown-flat-down gamepad-ps-stickr-updown-flat-focus gamepad-ps-stickr-updown-flat-normal
gamepad-ps-stickr-updown-flat-over gamepad-ps-stickr-updown-focus gamepad-ps-stickr-updown-normal
gamepad-ps-stickr-updown-over gamepad-ps-stickr3-disabled gamepad-ps-stickr3-down gamepad-ps-stickr3-flat-disabled
gamepad-ps-stickr3-flat-down gamepad-ps-stickr3-flat-focus gamepad-ps-stickr3-flat-normal
gamepad-ps-stickr3-flat-over gamepad-ps-stickr3-focus gamepad-ps-stickr3-normal gamepad-ps-stickr3-over
gamepad-ps-touchpad-disabled gamepad-ps-touchpad-down gamepad-ps-touchpad-flat-disabled
gamepad-ps-touchpad-flat-down gamepad-ps-touchpad-flat-focus gamepad-ps-touchpad-flat-normal
gamepad-ps-touchpad-flat-over gamepad-ps-touchpad-focus gamepad-ps-touchpad-normal gamepad-ps-touchpad-over
gamepad-ps-triggerl1-disabled gamepad-ps-triggerl1-down gamepad-ps-triggerl1-flat-disabled
gamepad-ps-triggerl1-flat-down gamepad-ps-triggerl1-flat-focus gamepad-ps-triggerl1-flat-normal
gamepad-ps-triggerl1-flat-over gamepad-ps-triggerl1-focus gamepad-ps-triggerl1-normal gamepad-ps-triggerl1-over
gamepad-ps-triggerl2-disabled gamepad-ps-triggerl2-down gamepad-ps-triggerl2-flat-disabled
gamepad-ps-triggerl2-flat-down gamepad-ps-triggerl2-flat-focus gamepad-ps-triggerl2-flat-normal
gamepad-ps-triggerl2-flat-over gamepad-ps-triggerl2-focus gamepad-ps-triggerl2-normal gamepad-ps-triggerl2-over
gamepad-ps-triggerr1-disabled gamepad-ps-triggerr1-down gamepad-ps-triggerr1-flat-disabled
gamepad-ps-triggerr1-flat-down gamepad-ps-triggerr1-flat-focus gamepad-ps-triggerr1-flat-normal
gamepad-ps-triggerr1-flat-over gamepad-ps-triggerr1-focus gamepad-ps-triggerr1-normal gamepad-ps-triggerr1-over
gamepad-ps-triggerr2-disabled gamepad-ps-triggerr2-down gamepad-ps-triggerr2-flat-disabled
gamepad-ps-triggerr2-flat-down gamepad-ps-triggerr2-flat-focus gamepad-ps-triggerr2-flat-normal
gamepad-ps-triggerr2-flat-over gamepad-ps-triggerr2-focus gamepad-ps-triggerr2-normal gamepad-ps-triggerr2-over
gamepad-ps5-32x-secondaryshortcut-dpad-all-down gamepad-ps5-32x-secondaryshortcut-dpad-all-left
gamepad-ps5-32x-secondaryshortcut-dpad-all-right gamepad-ps5-32x-secondaryshortcut-dpad-all-up
gamepad-quickselect-btn-glow gamepad-quickselect-hud-vignette-texture gamepad-radial-icon-adventureguide-disabled
gamepad-radial-icon-adventureguide-down gamepad-radial-icon-adventureguide-up gamepad-radial-icon-bags
gamepad-radial-icon-bags-disabled gamepad-radial-icon-bags-down gamepad-radial-icon-calendar
gamepad-radial-icon-calendar-disabled gamepad-radial-icon-calendar-down gamepad-radial-icon-cancel
gamepad-radial-icon-cancel-disabled gamepad-radial-icon-cancel-down gamepad-radial-icon-character
gamepad-radial-icon-character-disabled gamepad-radial-icon-character-down gamepad-radial-icon-chat
gamepad-radial-icon-chat-disabled gamepad-radial-icon-chat-down gamepad-radial-icon-clock
gamepad-radial-icon-clock-disabled gamepad-radial-icon-clock-down gamepad-radial-icon-collections
gamepad-radial-icon-collections-disabled gamepad-radial-icon-collections-down gamepad-radial-icon-communities
gamepad-radial-icon-communities-disabled gamepad-radial-icon-communities-down gamepad-radial-icon-communitites
gamepad-radial-icon-controllermap gamepad-radial-icon-controllermap-disabled gamepad-radial-icon-controllermap-down
gamepad-radial-icon-editcrossbars-disabled gamepad-radial-icon-editcrossbars-down
gamepad-radial-icon-editcrossbars-up gamepad-radial-icon-editradials-disabled gamepad-radial-icon-editradials-down
gamepad-radial-icon-editradials-up gamepad-radial-icon-emotes-disabled gamepad-radial-icon-emotes-down
gamepad-radial-icon-emotes-up gamepad-radial-icon-fullmap-disabled gamepad-radial-icon-fullmap-down
gamepad-radial-icon-fullmap-up gamepad-radial-icon-gamemenu gamepad-radial-icon-gamemenu-disabled
gamepad-radial-icon-gamemenu-down gamepad-radial-icon-gamemenu2 gamepad-radial-icon-gamemenu2-disabled
gamepad-radial-icon-gamemenu2-down gamepad-radial-icon-group-disabled gamepad-radial-icon-group-down
gamepad-radial-icon-group-up gamepad-radial-icon-groupfinder gamepad-radial-icon-groupfinder-disabled
gamepad-radial-icon-groupfinder-down gamepad-radial-icon-guild gamepad-radial-icon-guild-disabled
gamepad-radial-icon-guild-down gamepad-radial-icon-guildcommunities-guildcolor-disabled
gamepad-radial-icon-guildcommunities-guildcolor-down gamepad-radial-icon-guildcommunities-guildcolor-up
gamepad-radial-icon-inspecthud-disabled gamepad-radial-icon-inspecthud-down gamepad-radial-icon-inspecthud-up
gamepad-radial-icon-legacy gamepad-radial-icon-legacy-disabled gamepad-radial-icon-legacy-down
gamepad-radial-icon-macros-disabled gamepad-radial-icon-macros-down gamepad-radial-icon-macros-up
gamepad-radial-icon-minimapsettings gamepad-radial-icon-minimapsettings-disabled
gamepad-radial-icon-minimapsettings-down gamepad-radial-icon-professions gamepad-radial-icon-professions-disabled
gamepad-radial-icon-professions-down gamepad-radial-icon-questlog-disabled gamepad-radial-icon-questlog-down
gamepad-radial-icon-questlog-up gamepad-radial-icon-quests gamepad-radial-icon-quests-disabled
gamepad-radial-icon-quests-down gamepad-radial-icon-shop gamepad-radial-icon-shop-disabled
gamepad-radial-icon-shop-down gamepad-radial-icon-social gamepad-radial-icon-social-disabled
gamepad-radial-icon-social-down gamepad-radial-icon-spellbook gamepad-radial-icon-spellbook-disabled
gamepad-radial-icon-spellbook-down gamepad-radial-icon-stopwatch gamepad-radial-icon-stopwatch-disabled
gamepad-radial-icon-stopwatch-down gamepad-radial-icon-talents gamepad-radial-icon-talents-disabled
gamepad-radial-icon-talents-down gamepad-radial-icon-targeting-disabled gamepad-radial-icon-targeting-down
gamepad-radial-icon-targeting-up gamepad-radial-icon-trackingoptions-disabled
gamepad-radial-icon-trackingoptions-down gamepad-radial-icon-trackingoptions-up gamepad-radial-icon-viewbuffs
gamepad-radial-icon-viewbuffs-disabled gamepad-radial-icon-viewbuffs-down gamepad-radial-menu-bottomtext
gamepad-radial-menu-disabled gamepad-radial-menu-selected gamepad-radial-menu-toptext gamepad-radial-menu-wheelbg
gamepad-radialgamemenu-cursorbg-inactive gamepad-radialgamemenu-cursorbg-neutral
gamepad-radialgamemenu-custommenubg gamepad-radialgamemenu-eightbg-default gamepad-radialgamemenu-eightslot-focus
gamepad-radialgamemenu-icon-main-bags gamepad-radialgamemenu-ring-bg gamepad-radialgamemenu-ring-default
gamepad-radialgamemenu-ring-focus gamepad-radialgamemenu-ring-selected gamepad-radialgamemenu-txtbox-default
gamepad-radialgamemenu-txtbox-focus gamepad-radialgamemenu-txtbox-selected gamepad-raid-hardtargetframe
gamepad-repairhammercursor-vendor gamepad-reticletargeting-arrow gamepad-reticletargeting-indicator-x1
gamepad-reticletargeting-indicator-x2 gamepad-search-icon gamepad-search-menu-close gamepad-smallcursor
gamepad-smartnavcursor-arrow gamepad-smartnavcursor-arrowscroll gamepad-smartnavcursor-arrowscroll-shadow
gamepad-smartnavcursor-bagpanel-glow gamepad-smartnavcursor-bagpanel-header
gamepad-smartnavcursor-line-focus-nineslice-corner gamepad-smartnavcursor-mappanel-glow
gamepad-smartnavcursor-panel-glow gamepad-smartnavcursor-panel-header
gamepad-smartnavcursor-panel-tab-unselected-glow gamepad-smartnavcursor-panel-tab1-selected-glow
gamepad-smartnavcursor-panel-tab3-selected-glow gamepad-smartnavcursor-timerpanel-glow
gamepad-switch-128x-capture-disabled gamepad-switch-128x-capture-flat-disabled
gamepad-switch-128x-capture-flat-hover gamepad-switch-128x-capture-flat-normal
gamepad-switch-128x-capture-flat-pressed gamepad-switch-128x-capture-flat-selected
gamepad-switch-128x-capture-hover gamepad-switch-128x-capture-normal gamepad-switch-128x-capture-pressed
gamepad-switch-128x-capture-selected gamepad-switch-128x-down-disabled gamepad-switch-128x-down-flat-disabled
gamepad-switch-128x-down-flat-hover gamepad-switch-128x-down-flat-normal gamepad-switch-128x-down-flat-pressed
gamepad-switch-128x-down-flat-selected gamepad-switch-128x-down-hover gamepad-switch-128x-down-normal
gamepad-switch-128x-down-pressed gamepad-switch-128x-down-selected gamepad-switch-128x-dpad-all-disabled
gamepad-switch-128x-dpad-all-flat-disabled gamepad-switch-128x-dpad-all-flat-hover
gamepad-switch-128x-dpad-all-flat-normal gamepad-switch-128x-dpad-all-flat-pressed
gamepad-switch-128x-dpad-all-flat-selected gamepad-switch-128x-dpad-all-hover gamepad-switch-128x-dpad-all-normal
gamepad-switch-128x-dpad-all-pressed gamepad-switch-128x-dpad-all-selected gamepad-switch-128x-dpad-down-disabled
gamepad-switch-128x-dpad-down-flat-disabled gamepad-switch-128x-dpad-down-flat-hover
gamepad-switch-128x-dpad-down-flat-normal gamepad-switch-128x-dpad-down-flat-pressed
gamepad-switch-128x-dpad-down-flat-selected gamepad-switch-128x-dpad-down-hover
gamepad-switch-128x-dpad-down-normal gamepad-switch-128x-dpad-down-pressed gamepad-switch-128x-dpad-down-selected
gamepad-switch-128x-dpad-left-default gamepad-switch-128x-dpad-left-disabled
gamepad-switch-128x-dpad-left-flat-disabled gamepad-switch-128x-dpad-left-flat-hover
gamepad-switch-128x-dpad-left-flat-normal gamepad-switch-128x-dpad-left-flat-pressed
gamepad-switch-128x-dpad-left-flat-selected gamepad-switch-128x-dpad-left-hover
gamepad-switch-128x-dpad-left-normal gamepad-switch-128x-dpad-left-pressed gamepad-switch-128x-dpad-left-selected
gamepad-switch-128x-dpad-leftright-disabled gamepad-switch-128x-dpad-leftright-flat-disabled
gamepad-switch-128x-dpad-leftright-flat-hover gamepad-switch-128x-dpad-leftright-flat-normal
gamepad-switch-128x-dpad-leftright-flat-pressed gamepad-switch-128x-dpad-leftright-flat-selected
gamepad-switch-128x-dpad-leftright-hover gamepad-switch-128x-dpad-leftright-normal
gamepad-switch-128x-dpad-leftright-pressed gamepad-switch-128x-dpad-leftright-selected
gamepad-switch-128x-dpad-right-disabled gamepad-switch-128x-dpad-right-flat-disabled
gamepad-switch-128x-dpad-right-flat-hover gamepad-switch-128x-dpad-right-flat-normal
gamepad-switch-128x-dpad-right-flat-pressed gamepad-switch-128x-dpad-right-flat-selected
gamepad-switch-128x-dpad-right-hover gamepad-switch-128x-dpad-right-normal gamepad-switch-128x-dpad-right-pressed
gamepad-switch-128x-dpad-right-selected gamepad-switch-128x-dpad-up-disabled
gamepad-switch-128x-dpad-up-flat-disabled gamepad-switch-128x-dpad-up-flat-hover
gamepad-switch-128x-dpad-up-flat-normal gamepad-switch-128x-dpad-up-flat-pressed
gamepad-switch-128x-dpad-up-flat-selected gamepad-switch-128x-dpad-up-hover gamepad-switch-128x-dpad-up-normal
gamepad-switch-128x-dpad-up-pressed gamepad-switch-128x-dpad-up-selected gamepad-switch-128x-dpad-updown-disabled
gamepad-switch-128x-dpad-updown-flat-disabled gamepad-switch-128x-dpad-updown-flat-hover
gamepad-switch-128x-dpad-updown-flat-normal gamepad-switch-128x-dpad-updown-flat-pressed
gamepad-switch-128x-dpad-updown-flat-selected gamepad-switch-128x-dpad-updown-hover
gamepad-switch-128x-dpad-updown-normal gamepad-switch-128x-dpad-updown-pressed
gamepad-switch-128x-dpad-updown-selected gamepad-switch-128x-face-a-disabled
gamepad-switch-128x-face-a-flat-disabled gamepad-switch-128x-face-a-flat-hover
gamepad-switch-128x-face-a-flat-normal gamepad-switch-128x-face-a-flat-pressed
gamepad-switch-128x-face-a-flat-selected gamepad-switch-128x-face-a-hover gamepad-switch-128x-face-a-normal
gamepad-switch-128x-face-a-pressed gamepad-switch-128x-face-a-selected gamepad-switch-128x-face-b-disabled
gamepad-switch-128x-face-b-flat-disabled gamepad-switch-128x-face-b-flat-hover
gamepad-switch-128x-face-b-flat-normal gamepad-switch-128x-face-b-flat-pressed
gamepad-switch-128x-face-b-flat-selected gamepad-switch-128x-face-b-hover gamepad-switch-128x-face-b-normal
gamepad-switch-128x-face-b-pressed gamepad-switch-128x-face-b-selected gamepad-switch-128x-face-x-disabled
gamepad-switch-128x-face-x-flat-disabled gamepad-switch-128x-face-x-flat-hover
gamepad-switch-128x-face-x-flat-normal gamepad-switch-128x-face-x-flat-pressed
gamepad-switch-128x-face-x-flat-selected gamepad-switch-128x-face-x-hover gamepad-switch-128x-face-x-normal
gamepad-switch-128x-face-x-pressed gamepad-switch-128x-face-x-selected gamepad-switch-128x-face-y-disabled
gamepad-switch-128x-face-y-flat-disabled gamepad-switch-128x-face-y-flat-hover
gamepad-switch-128x-face-y-flat-normal gamepad-switch-128x-face-y-flat-pressed
gamepad-switch-128x-face-y-flat-selected gamepad-switch-128x-face-y-hover gamepad-switch-128x-face-y-normal
gamepad-switch-128x-face-y-pressed gamepad-switch-128x-face-y-selected gamepad-switch-128x-home-disabled
gamepad-switch-128x-home-flat-disabled gamepad-switch-128x-home-flat-hover gamepad-switch-128x-home-flat-normal
gamepad-switch-128x-home-flat-pressed gamepad-switch-128x-home-flat-selected gamepad-switch-128x-home-hover
gamepad-switch-128x-home-normal gamepad-switch-128x-home-pressed gamepad-switch-128x-home-selected
gamepad-switch-128x-left-disabled gamepad-switch-128x-left-flat-disabled gamepad-switch-128x-left-flat-hover
gamepad-switch-128x-left-flat-normal gamepad-switch-128x-left-flat-pressed gamepad-switch-128x-left-flat-selected
gamepad-switch-128x-left-hover gamepad-switch-128x-left-normal gamepad-switch-128x-left-pressed
gamepad-switch-128x-left-selected gamepad-switch-128x-minus-disabled gamepad-switch-128x-minus-flat-disabled
gamepad-switch-128x-minus-flat-disbled gamepad-switch-128x-minus-flat-hover gamepad-switch-128x-minus-flat-normal
gamepad-switch-128x-minus-flat-pressed gamepad-switch-128x-minus-flat-selected gamepad-switch-128x-minus-hover
gamepad-switch-128x-minus-normal gamepad-switch-128x-minus-pressed gamepad-switch-128x-minus-selected
gamepad-switch-128x-plus-disabled gamepad-switch-128x-plus-flat-disabled gamepad-switch-128x-plus-flat-hover
gamepad-switch-128x-plus-flat-normal gamepad-switch-128x-plus-flat-pressed gamepad-switch-128x-plus-flat-selected
gamepad-switch-128x-plus-hover gamepad-switch-128x-plus-normal gamepad-switch-128x-plus-pressed
gamepad-switch-128x-plus-selected gamepad-switch-128x-right-disabled gamepad-switch-128x-right-flat-disabled
gamepad-switch-128x-right-flat-hover gamepad-switch-128x-right-flat-normal gamepad-switch-128x-right-flat-pressed
gamepad-switch-128x-right-flat-selected gamepad-switch-128x-right-hover gamepad-switch-128x-right-normal
gamepad-switch-128x-right-pressed gamepad-switch-128x-right-selected gamepad-switch-128x-shoulder-l-disabled
gamepad-switch-128x-shoulder-l-flat-disabled gamepad-switch-128x-shoulder-l-flat-hover
gamepad-switch-128x-shoulder-l-flat-normal gamepad-switch-128x-shoulder-l-flat-pressed
gamepad-switch-128x-shoulder-l-flat-selected gamepad-switch-128x-shoulder-l-hover
gamepad-switch-128x-shoulder-l-normal gamepad-switch-128x-shoulder-l-pressed
gamepad-switch-128x-shoulder-l-selected gamepad-switch-128x-shoulder-r-disabled
gamepad-switch-128x-shoulder-r-flat-disabled gamepad-switch-128x-shoulder-r-flat-hover
gamepad-switch-128x-shoulder-r-flat-normal gamepad-switch-128x-shoulder-r-flat-pressed
gamepad-switch-128x-shoulder-r-flat-selected gamepad-switch-128x-shoulder-r-hover
gamepad-switch-128x-shoulder-r-normal gamepad-switch-128x-shoulder-r-pressed
gamepad-switch-128x-shoulder-r-selected gamepad-switch-128x-sl-disabled gamepad-switch-128x-sl-flat-disabled
gamepad-switch-128x-sl-flat-hover gamepad-switch-128x-sl-flat-normal gamepad-switch-128x-sl-flat-pressed
gamepad-switch-128x-sl-flat-selected gamepad-switch-128x-sl-hover gamepad-switch-128x-sl-normal
gamepad-switch-128x-sl-pressed gamepad-switch-128x-sl-selected gamepad-switch-128x-sr-disabled
gamepad-switch-128x-sr-flat-disabled gamepad-switch-128x-sr-flat-hover gamepad-switch-128x-sr-flat-normal
gamepad-switch-128x-sr-flat-pressed gamepad-switch-128x-sr-flat-selected gamepad-switch-128x-sr-hover
gamepad-switch-128x-sr-normal gamepad-switch-128x-sr-pressed gamepad-switch-128x-sr-selected
gamepad-switch-128x-stick-l-disabled gamepad-switch-128x-stick-l-flat-disabled
gamepad-switch-128x-stick-l-flat-hover gamepad-switch-128x-stick-l-flat-normal
gamepad-switch-128x-stick-l-flat-pressed gamepad-switch-128x-stick-l-flat-selected
gamepad-switch-128x-stick-l-hover gamepad-switch-128x-stick-l-leftright-disabled
gamepad-switch-128x-stick-l-leftright-flat-disabled gamepad-switch-128x-stick-l-leftright-flat-hover
gamepad-switch-128x-stick-l-leftright-flat-normal gamepad-switch-128x-stick-l-leftright-flat-pressed
gamepad-switch-128x-stick-l-leftright-flat-selected gamepad-switch-128x-stick-l-leftright-hover
gamepad-switch-128x-stick-l-leftright-normal gamepad-switch-128x-stick-l-leftright-pressed
gamepad-switch-128x-stick-l-leftright-selected gamepad-switch-128x-stick-l-normal
gamepad-switch-128x-stick-l-pressed gamepad-switch-128x-stick-l-selected
gamepad-switch-128x-stick-l-updown-disabled gamepad-switch-128x-stick-l-updown-flat-disabled
gamepad-switch-128x-stick-l-updown-flat-hover gamepad-switch-128x-stick-l-updown-flat-normal
gamepad-switch-128x-stick-l-updown-flat-pressed gamepad-switch-128x-stick-l-updown-flat-selected
gamepad-switch-128x-stick-l-updown-hover gamepad-switch-128x-stick-l-updown-normal
gamepad-switch-128x-stick-l-updown-pressed gamepad-switch-128x-stick-l-updown-selected
gamepad-switch-128x-stick-l3-disabled gamepad-switch-128x-stick-l3-flat-disabled
gamepad-switch-128x-stick-l3-flat-hover gamepad-switch-128x-stick-l3-flat-normal
gamepad-switch-128x-stick-l3-flat-pressed gamepad-switch-128x-stick-l3-flat-selected
gamepad-switch-128x-stick-l3-hover gamepad-switch-128x-stick-l3-normal gamepad-switch-128x-stick-l3-pressed
gamepad-switch-128x-stick-l3-selected gamepad-switch-128x-stick-r-disabled
gamepad-switch-128x-stick-r-flat-disabled gamepad-switch-128x-stick-r-flat-hover
gamepad-switch-128x-stick-r-flat-normal gamepad-switch-128x-stick-r-flat-pressed
gamepad-switch-128x-stick-r-flat-selected gamepad-switch-128x-stick-r-hover
gamepad-switch-128x-stick-r-leftright-disabled gamepad-switch-128x-stick-r-leftright-flat-disabled
gamepad-switch-128x-stick-r-leftright-flat-hover gamepad-switch-128x-stick-r-leftright-flat-normal
gamepad-switch-128x-stick-r-leftright-flat-pressed gamepad-switch-128x-stick-r-leftright-flat-selected
gamepad-switch-128x-stick-r-leftright-hover gamepad-switch-128x-stick-r-leftright-normal
gamepad-switch-128x-stick-r-leftright-pressed gamepad-switch-128x-stick-r-leftright-selected
gamepad-switch-128x-stick-r-normal gamepad-switch-128x-stick-r-pressed gamepad-switch-128x-stick-r-selected
gamepad-switch-128x-stick-r-updown-disabled gamepad-switch-128x-stick-r-updown-flat-disabled
gamepad-switch-128x-stick-r-updown-flat-hover gamepad-switch-128x-stick-r-updown-flat-normal
gamepad-switch-128x-stick-r-updown-flat-pressed gamepad-switch-128x-stick-r-updown-flat-selected
gamepad-switch-128x-stick-r-updown-hover gamepad-switch-128x-stick-r-updown-normal
gamepad-switch-128x-stick-r-updown-pressed gamepad-switch-128x-stick-r-updown-selected
gamepad-switch-128x-stick-r3-disabled gamepad-switch-128x-stick-r3-flat-disabled
gamepad-switch-128x-stick-r3-flat-hover gamepad-switch-128x-stick-r3-flat-normal
gamepad-switch-128x-stick-r3-flat-pressed gamepad-switch-128x-stick-r3-flat-selected
gamepad-switch-128x-stick-r3-hover gamepad-switch-128x-stick-r3-normal gamepad-switch-128x-stick-r3-pressed
gamepad-switch-128x-stick-r3-selected gamepad-switch-128x-up-disabled gamepad-switch-128x-up-flat-disabled
gamepad-switch-128x-up-flat-hover gamepad-switch-128x-up-flat-normal gamepad-switch-128x-up-flat-pressed
gamepad-switch-128x-up-flat-selected gamepad-switch-128x-up-hover gamepad-switch-128x-up-normal
gamepad-switch-128x-up-pressed gamepad-switch-128x-up-selected gamepad-switch-128x-zl-disabled
gamepad-switch-128x-zl-flat-disabled gamepad-switch-128x-zl-flat-hover gamepad-switch-128x-zl-flat-normal
gamepad-switch-128x-zl-flat-pressed gamepad-switch-128x-zl-flat-selected gamepad-switch-128x-zl-hover
gamepad-switch-128x-zl-normal gamepad-switch-128x-zl-pressed gamepad-switch-128x-zl-selected
gamepad-switch-128x-zr-disabled gamepad-switch-128x-zr-flat-disabled gamepad-switch-128x-zr-flat-hover
gamepad-switch-128x-zr-flat-normal gamepad-switch-128x-zr-flat-pressed gamepad-switch-128x-zr-flat-selected
gamepad-switch-128x-zr-hover gamepad-switch-128x-zr-normal gamepad-switch-128x-zr-pressed
gamepad-switch-128x-zr-selected gamepad-symbols-comma gamepad-symbols-plus gamepad-symbols-slash
gamepad-targeting-assist gamepad-targeting-down gamepad-targeting-first gamepad-targeting-fourth
gamepad-targeting-friendly gamepad-targeting-hostile gamepad-targeting-last-hostile gamepad-targeting-left
gamepad-targeting-left-shoulder-bg gamepad-targeting-left-shoulder-pressed gamepad-targeting-overlay
gamepad-targeting-right gamepad-targeting-right-shoulder-bg gamepad-targeting-right-shoulder-pressed
gamepad-targeting-second gamepad-targeting-shortcuts gamepad-targeting-third gamepad-targeting-up
gamepad-targetingradial-active gamepad-targetingradial-bg gamepad-targetingradial-bgalt
gamepad-targetingradial-buttonhint-bg gamepad-targetingradial-halfcircle-mask
gamepad-targetingradial-highlightborder gamepad-targetingradial-inactive gamepad-targetingradial-incombat
gamepad-targetingradial-notarget gamepad-targetingradial-radial-circle gamepad-targetingradial-radial-circlehollow
gamepad-targetingradial-radial-halfcirclehollow gamepad-targetingradial-section-focused
gamepad-targetingradial-section-selectedglow gamepad-targetingradial-section-selectedline
gamepad-targetingradial-softindicator gamepad-targetingradial-target-meterbg-128
gamepad-targetingradial-target-meterbg-32 gamepad-targetingradial-target-meterbg-64
gamepad-targetingradial-target-selected-glow gamepad-targetingradial-target-shelvedbg-64
gamepad-uiframediamondmetal-focus-large gamepad-uiframediamondmetal-focus-small gamepad-uiframemetal-focus
gamepad-uiframemetal-largeportrait-focus gamepad-uiframemetal-smallportrait-focus gamepad-xb-32x-a gamepad-xb-32x-b
gamepad-xb-32x-dpad gamepad-xb-32x-dpad-down gamepad-xb-32x-dpad-left gamepad-xb-32x-dpad-right
gamepad-xb-32x-dpad-up gamepad-xb-32x-guide gamepad-xb-32x-l3 gamepad-xb-32x-lb gamepad-xb-32x-lstick
gamepad-xb-32x-lt gamepad-xb-32x-menu gamepad-xb-32x-r3 gamepad-xb-32x-rb gamepad-xb-32x-rstick gamepad-xb-32x-rt
gamepad-xb-32x-view gamepad-xb-32x-x gamepad-xb-32x-y gamepad-xb-64x-Stick-r-updown gamepad-xb-64x-lt
gamepad-xb-64x-rt gamepad-xb1-32x-primaryshortcut-Shoulder-lb gamepad-xb1-32x-primaryshortcut-Shoulder-rb
gamepad-xb1-32x-primaryshortcut-Trigger-lt gamepad-xb1-32x-primaryshortcut-Trigger-rt
gamepad-xb1-32x-primaryshortcut-dpad-all gamepad-xb1-32x-primaryshortcut-dpad-d
gamepad-xb1-32x-primaryshortcut-dpad-l gamepad-xb1-32x-primaryshortcut-dpad-r
gamepad-xb1-32x-primaryshortcut-dpad-u gamepad-xb1-32x-primaryshortcut-shoulder-lb_ALT
gamepad-xb1-32x-primaryshortcut-shoulder-rb_ALT gamepad-xb1-32x-primaryshortcut-trigger-lt_ALT
gamepad-xb1-32x-primaryshortcut-trigger-rt_ALT gamepad-xb1-32x-secondaryshortcut-dpad-d
gamepad-xb1-32x-secondaryshortcut-dpad-l gamepad-xb1-32x-secondaryshortcut-dpad-r
gamepad-xb1-32x-secondaryshortcut-dpad-u gamepad-xb1-32x-secondaryshortcut-face-a
gamepad-xb1-32x-secondaryshortcut-face-b gamepad-xb1-32x-secondaryshortcut-face-x
gamepad-xb1-32x-secondaryshortcut-face-y gamepad-xb1-32x-secondaryshortcut-shoulder-lb
gamepad-xb1-32x-secondaryshortcut-shoulder-lb_ALT gamepad-xb1-32x-secondaryshortcut-shoulder-rb
gamepad-xb1-32x-secondaryshortcut-shoulder-rb_ALT gamepad-xb1-32x-secondaryshortcut-view
gamepad-xb1-36x-secondaryshortcut-Trigger-lt gamepad-xb1-36x-secondaryshortcut-Trigger-rt
gamepad-xb1-38x-primaryshortcut-face-y gamepad-xb1-38x-primaryshortcut-view
gamepad-xb1-64x-primaryshortcut-Trigger-lt gamepad-xb1-64x-primaryshortcut-Trigger-rt
gamepad-xb1-64x-primaryshortcut-trigger-lt_ALT gamepad-xb1-64x-primaryshortcut-trigger-rt_ALT
gamepad-xbox-stick-r-leftright-flat-disabled gamepad-xbox-stick-r-leftright-flat-down
gamepad-xbox-stick-r-leftright-flat-focus gamepad-xbox-stick-r-leftright-flat-normal
gamepad-xbox-stick-r-leftright-flat-over gamepad-xbox1-buttona-disabled gamepad-xbox1-buttona-down
gamepad-xbox1-buttona-flat-disabled gamepad-xbox1-buttona-flat-down gamepad-xbox1-buttona-flat-focus
gamepad-xbox1-buttona-flat-normal gamepad-xbox1-buttona-flat-over gamepad-xbox1-buttona-focus
gamepad-xbox1-buttona-normal gamepad-xbox1-buttona-over gamepad-xbox1-buttonb-disabled gamepad-xbox1-buttonb-down
gamepad-xbox1-buttonb-flat-disabled gamepad-xbox1-buttonb-flat-down gamepad-xbox1-buttonb-flat-focus
gamepad-xbox1-buttonb-flat-normal gamepad-xbox1-buttonb-flat-over gamepad-xbox1-buttonb-focus
gamepad-xbox1-buttonb-normal gamepad-xbox1-buttonb-over gamepad-xbox1-buttonx-disabled gamepad-xbox1-buttonx-down
gamepad-xbox1-buttonx-flat-disabled gamepad-xbox1-buttonx-flat-down gamepad-xbox1-buttonx-flat-focus
gamepad-xbox1-buttonx-flat-normal gamepad-xbox1-buttonx-flat-over gamepad-xbox1-buttonx-focus
gamepad-xbox1-buttonx-normal gamepad-xbox1-buttonx-over gamepad-xbox1-buttony-disabled gamepad-xbox1-buttony-down
gamepad-xbox1-buttony-flat-disabled gamepad-xbox1-buttony-flat-down gamepad-xbox1-buttony-flat-focus
gamepad-xbox1-buttony-flat-normal gamepad-xbox1-buttony-flat-over gamepad-xbox1-buttony-focus
gamepad-xbox1-buttony-normal gamepad-xbox1-buttony-over gamepad-xbox1-dpadall-disabled gamepad-xbox1-dpadall-down
gamepad-xbox1-dpadall-flat-disabled gamepad-xbox1-dpadall-flat-down gamepad-xbox1-dpadall-flat-focus
gamepad-xbox1-dpadall-flat-normal gamepad-xbox1-dpadall-flat-over gamepad-xbox1-dpadall-focus
gamepad-xbox1-dpadall-normal gamepad-xbox1-dpadall-over gamepad-xbox1-dpaddown-disabled gamepad-xbox1-dpaddown-down
gamepad-xbox1-dpaddown-flat-disabled gamepad-xbox1-dpaddown-flat-down gamepad-xbox1-dpaddown-flat-focus
gamepad-xbox1-dpaddown-flat-normal gamepad-xbox1-dpaddown-flat-over gamepad-xbox1-dpaddown-focus
gamepad-xbox1-dpaddown-normal gamepad-xbox1-dpaddown-over gamepad-xbox1-dpadleft-disabled
gamepad-xbox1-dpadleft-down gamepad-xbox1-dpadleft-flat-disabled gamepad-xbox1-dpadleft-flat-down
gamepad-xbox1-dpadleft-flat-focus gamepad-xbox1-dpadleft-flat-normal gamepad-xbox1-dpadleft-flat-over
gamepad-xbox1-dpadleft-focus gamepad-xbox1-dpadleft-normal gamepad-xbox1-dpadleft-over
gamepad-xbox1-dpadleftright-disabled gamepad-xbox1-dpadleftright-down gamepad-xbox1-dpadleftright-flat-disabled
gamepad-xbox1-dpadleftright-flat-down gamepad-xbox1-dpadleftright-flat-focus
gamepad-xbox1-dpadleftright-flat-normal gamepad-xbox1-dpadleftright-flat-over gamepad-xbox1-dpadleftright-focus
gamepad-xbox1-dpadleftright-normal gamepad-xbox1-dpadleftright-over gamepad-xbox1-dpadright-disabled
gamepad-xbox1-dpadright-down gamepad-xbox1-dpadright-flat-disabled gamepad-xbox1-dpadright-flat-down
gamepad-xbox1-dpadright-flat-focus gamepad-xbox1-dpadright-flat-normal gamepad-xbox1-dpadright-flat-over
gamepad-xbox1-dpadright-focus gamepad-xbox1-dpadright-normal gamepad-xbox1-dpadright-over
gamepad-xbox1-dpadup-disabled gamepad-xbox1-dpadup-down gamepad-xbox1-dpadup-flat-disabled
gamepad-xbox1-dpadup-flat-down gamepad-xbox1-dpadup-flat-focus gamepad-xbox1-dpadup-flat-normal
gamepad-xbox1-dpadup-flat-over gamepad-xbox1-dpadup-focus gamepad-xbox1-dpadup-normal gamepad-xbox1-dpadup-over
gamepad-xbox1-dpadupdown-disabled gamepad-xbox1-dpadupdown-down gamepad-xbox1-dpadupdown-flat-disabled
gamepad-xbox1-dpadupdown-flat-down gamepad-xbox1-dpadupdown-flat-focus gamepad-xbox1-dpadupdown-flat-normal
gamepad-xbox1-dpadupdown-flat-over gamepad-xbox1-dpadupdown-focus gamepad-xbox1-dpadupdown-normal
gamepad-xbox1-dpadupdown-over gamepad-xbox1-menu-disabled gamepad-xbox1-menu-down gamepad-xbox1-menu-flat-disabled
gamepad-xbox1-menu-flat-down gamepad-xbox1-menu-flat-focus gamepad-xbox1-menu-flat-normal
gamepad-xbox1-menu-flat-over gamepad-xbox1-menu-focus gamepad-xbox1-menu-normal gamepad-xbox1-menu-over
gamepad-xbox1-stick-l-disabled gamepad-xbox1-stick-l-down gamepad-xbox1-stick-l-flat-disabled
gamepad-xbox1-stick-l-flat-down gamepad-xbox1-stick-l-flat-focus gamepad-xbox1-stick-l-flat-normal
gamepad-xbox1-stick-l-flat-over gamepad-xbox1-stick-l-focus gamepad-xbox1-stick-l-normal gamepad-xbox1-stick-l-over
gamepad-xbox1-stick-l3-disabled gamepad-xbox1-stick-l3-down gamepad-xbox1-stick-l3-flat-disabled
gamepad-xbox1-stick-l3-flat-down gamepad-xbox1-stick-l3-flat-focus gamepad-xbox1-stick-l3-flat-normal
gamepad-xbox1-stick-l3-flat-over gamepad-xbox1-stick-l3-focus gamepad-xbox1-stick-l3-normal
gamepad-xbox1-stick-l3-over gamepad-xbox1-stick-r-disabled gamepad-xbox1-stick-r-down
gamepad-xbox1-stick-r-flat-disabled gamepad-xbox1-stick-r-flat-down gamepad-xbox1-stick-r-flat-focus
gamepad-xbox1-stick-r-flat-normal gamepad-xbox1-stick-r-flat-over gamepad-xbox1-stick-r-focus
gamepad-xbox1-stick-r-leftright-disabled gamepad-xbox1-stick-r-leftright-down gamepad-xbox1-stick-r-leftright-focus
gamepad-xbox1-stick-r-leftright-normal gamepad-xbox1-stick-r-leftright-over gamepad-xbox1-stick-r-normal
gamepad-xbox1-stick-r-over gamepad-xbox1-stick-r3-disabled gamepad-xbox1-stick-r3-down
gamepad-xbox1-stick-r3-flat-disabled gamepad-xbox1-stick-r3-flat-down gamepad-xbox1-stick-r3-flat-focus
gamepad-xbox1-stick-r3-flat-normal gamepad-xbox1-stick-r3-flat-over gamepad-xbox1-stick-r3-focus
gamepad-xbox1-stick-r3-normal gamepad-xbox1-stick-r3-over gamepad-xbox1-stick-updown-disabled
gamepad-xbox1-stick-updown-down gamepad-xbox1-stick-updown-flat-disabled gamepad-xbox1-stick-updown-flat-down
gamepad-xbox1-stick-updown-flat-focus gamepad-xbox1-stick-updown-flat-normal gamepad-xbox1-stick-updown-flat-over
gamepad-xbox1-stick-updown-focus gamepad-xbox1-stick-updown-normal gamepad-xbox1-stick-updown-over
gamepad-xbox1-stickr-leftright-disabled gamepad-xbox1-stickr-leftright-down gamepad-xbox1-stickr-leftright-focus
gamepad-xbox1-stickr-leftright-normal gamepad-xbox1-stickr-leftright-over gamepad-xbox1-trigger-lb-disabled
gamepad-xbox1-trigger-lb-down gamepad-xbox1-trigger-lb-flat-disabled gamepad-xbox1-trigger-lb-flat-down
gamepad-xbox1-trigger-lb-flat-focus gamepad-xbox1-trigger-lb-flat-normal gamepad-xbox1-trigger-lb-flat-over
gamepad-xbox1-trigger-lb-focus gamepad-xbox1-trigger-lb-normal gamepad-xbox1-trigger-lb-over
gamepad-xbox1-trigger-lt-disabled gamepad-xbox1-trigger-lt-down gamepad-xbox1-trigger-lt-flat-disabled
gamepad-xbox1-trigger-lt-flat-down gamepad-xbox1-trigger-lt-flat-focus gamepad-xbox1-trigger-lt-flat-normal
gamepad-xbox1-trigger-lt-flat-over gamepad-xbox1-trigger-lt-focus gamepad-xbox1-trigger-lt-normal
gamepad-xbox1-trigger-lt-over gamepad-xbox1-trigger-rb-disabled gamepad-xbox1-trigger-rb-down
gamepad-xbox1-trigger-rb-flat-disabled gamepad-xbox1-trigger-rb-flat-down gamepad-xbox1-trigger-rb-flat-focus
gamepad-xbox1-trigger-rb-flat-normal gamepad-xbox1-trigger-rb-flat-over gamepad-xbox1-trigger-rb-focus
gamepad-xbox1-trigger-rb-normal gamepad-xbox1-trigger-rb-over gamepad-xbox1-trigger-rt-disabled
gamepad-xbox1-trigger-rt-down gamepad-xbox1-trigger-rt-flat-disabled gamepad-xbox1-trigger-rt-flat-down
gamepad-xbox1-trigger-rt-flat-focus gamepad-xbox1-trigger-rt-flat-normal gamepad-xbox1-trigger-rt-flat-over
gamepad-xbox1-trigger-rt-focus gamepad-xbox1-trigger-rt-normal gamepad-xbox1-trigger-rt-over
gamepad-xbox1-view-disabled gamepad-xbox1-view-down gamepad-xbox1-view-flat-disabled gamepad-xbox1-view-flat-down
gamepad-xbox1-view-flat-focus gamepad-xbox1-view-flat-normal gamepad-xbox1-view-flat-over gamepad-xbox1-view-focus
gamepad-xbox1-view-normal gamepad-xbox1-view-over gamepad-xbox1-xblogo-disabled gamepad-xbox1-xblogo-down
gamepad-xbox1-xblogo-flat-disabled gamepad-xbox1-xblogo-flat-down gamepad-xbox1-xblogo-flat-focus
gamepad-xbox1-xblogo-flat-normal gamepad-xbox1-xblogo-flat-over gamepad-xbox1-xblogo-focus
gamepad-xbox1-xblogo-normal gamepad-xbox1-xblogo-over gamepad-xbxs-36x-secondaryshortcut-share options_list_active
]]
local function Atlases()
    local out, found, missing = {}, 0, 0
    for name in ATLAS_NAMES:gmatch("%S+") do
        local ok, info = pcall(C_Texture.GetAtlasInfo, name)
        if ok and type(info) == "table" then
            found = found + 1
            out[name] = { info.file, info.filename, info.width, info.height, info.leftTexCoord, info.rightTexCoord,
                info.topTexCoord, info.bottomTexCoord, info.tilesHorizontally, info.tilesVertically }
        else
            missing = missing + 1
        end
    end
    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    local version, build = GetBuildInfo()
    _G.VeritasUI_LibDB.foreverAtlases = { build = S(version) .. "." .. S(build), atlases = out }
    VUI.Print("Gamepad", ("Saved %d atlases (%d not in this client). Log out to write them to disk."):format(found,
        missing))
end

-- Probe 5 (run in WoW FOREVER, Gamepad UI on): /vui gamepad bindings saves every binding the client has -- command,
-- category, keys -- plus the controller binding mode's state, into VeritasUI_LibDB.foreverBindings. Forever's
-- controller defaults (GAMEPADLEFTMOD / GAMEPADRIGHTMOD on the triggers, GAMEPADACTIONBUTTON1-8, OPENRADIAL, ...) come
-- from the client, not from Blizzard's Lua or the account's bindings-cache.wtf, so only the live client can say them.
local function Bindings()
    local GetNumBindings, GetBinding, C_KeyBindings = _G.GetNumBindings, _G.GetBinding, _G.C_KeyBindings
    local out = {}
    local n = GetNumBindings and GetNumBindings() or 0
    for i = 1, n do
        local ok, command, category, key1, key2 = pcall(GetBinding, i)
        if ok and command then
            local ctx
            if C_KeyBindings and C_KeyBindings.GetBindingContextForAction then
                local okC, c = pcall(C_KeyBindings.GetBindingContextForAction, command)
                ctx = okC and c or nil
            end
            if key1 or key2 or tostring(command):find("GAMEPAD") then
                out[#out + 1] = { command, S(category), key1 or false, key2 or false, ctx or false }
            end
        end
    end
    local ctxId = Enum.BindingContext and Enum.BindingContext.GamepadModeInGameCore
    local _, active = Call("C_KeyBindings.IsBindingContextActive", ctxId)
    local _, style = Call("C_InputInterfaceStyle.GetCurrentStyle")
    local emulate = {}
    for _, cv in ipairs({ "GamePadEmulateShift", "GamePadEmulateCtrl", "GamePadEmulateAlt", "GamePadEmulateTapWindowMs",
        "GamepadTargetingModifierVisualDelay", "GamepadHudModifierUsesToggle", "GamepadTargetingMode" }) do
        emulate[cv] = CVar(cv)
    end
    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    local version, build = GetBuildInfo()
    _G.VeritasUI_LibDB.foreverBindings = { build = S(version) .. "." .. S(build), contextActive = active,
        style = style, cvars = emulate, bindings = out }
    VUI.Print("Gamepad", ("Saved %d bindings (controller mode active=%s, style=%s). Log out to write them to disk.")
        :format(#out, active, style))
end

-- Probe 5b (run in Forever, then Retail): GetBinding lists only the default binding context (probe 5: 135 rows, no
-- GAMEPAD commands), so read the controller mode's own bindings by key: C_KeyBindings.GetBindingByKey(key, context)
-- (KeyBindingsDocumentation, forever) for every pad key with no / Shift / Ctrl / Ctrl-Shift, in the default context and
-- in GamepadModeInGameCore, plus GetBindingKey for each Forever controller command (their Bindings.xml files).
-- Saved per game into VeritasUI_LibDB.padContext[<build>].
local PAD_ALL = { "PAD1", "PAD2", "PAD3", "PAD4", "PAD5", "PAD6", "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT",
    "PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER", "PADLSTICK", "PADRSTICK", "PADFORWARD", "PADBACK",
    "PADSYSTEM", "PADSOCIAL", "PADPADDLE1", "PADPADDLE2", "PADPADDLE3", "PADPADDLE4" }
local PAD_COMMANDS = { "GAMEPADACTIONBUTTON1", "GAMEPADACTIONBUTTON2", "GAMEPADACTIONBUTTON3", "GAMEPADACTIONBUTTON4",
    "GAMEPADACTIONBUTTON5", "GAMEPADACTIONBUTTON6", "GAMEPADACTIONBUTTON7", "GAMEPADACTIONBUTTON8", "GAMEPADLEFTMOD",
    "GAMEPADRIGHTMOD", "GAMEPADLEFTTARGETMODIFIER", "GAMEPADRIGHTTARGETMODIFIER", "INTERACTSOFTTARGET", "OPENRADIAL",
    "TOGGLEPINGSYSTEM", "TOGGLEUIFOCUS" }
local function PadContext()
    local KB = _G.C_KeyBindings
    local ctx = Enum.BindingContext and Enum.BindingContext.GamepadModeInGameCore
    local byKey, byCommand, shown = {}, {}, 0
    for _, key in ipairs(PAD_ALL) do
        for _, mod in ipairs({ "", "SHIFT-", "CTRL-", "CTRL-SHIFT-", "ALT-" }) do
            local k = mod .. key
            local okD, def = pcall(KB.GetBindingByKey, k)
            local okG, pad = pcall(KB.GetBindingByKey, k, ctx)
            def = okD and def ~= "" and def or nil
            pad = okG and pad ~= "" and pad or nil
            if def or pad then
                byKey[k] = { def or false, pad or false }
                shown = shown + 1
            end
        end
    end
    for _, cmd in ipairs(PAD_COMMANDS) do
        local keys = { pcall(GetBindingKey, cmd) }
        table.remove(keys, 1)
        byCommand[cmd] = #keys > 0 and table.concat(keys, " ") or false
    end
    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    _G.VeritasUI_LibDB.padContext = _G.VeritasUI_LibDB.padContext or {}
    local version, build = GetBuildInfo()
    local _, active = Call("C_KeyBindings.IsBindingContextActive", ctx)
    _G.VeritasUI_LibDB.padContext[S(version) .. "." .. S(build)] = { contextActive = active, byKey = byKey,
        byCommand = byCommand }
    VUI.Print("Gamepad", ("Saved %d pad key bindings (controller mode active=%s). Left modifier: %s. Log out to write.")
        :format(shown, active, S(byCommand.GAMEPADLEFTMOD)))
end

function VUI.ProbeRetailPad(arg)
    if arg == "target" then Target()
    elseif arg == "context" then Context()
    elseif arg == "load" then Load()
    elseif arg == "place" then Place()
    elseif arg == "clear" then Clear()
    elseif arg == "art" then Art()
    elseif arg == "atlases" then Atlases()
    elseif arg == "bindings" then Bindings()
    elseif arg == "padkeys" then PadContext()
    else Report() end
end
