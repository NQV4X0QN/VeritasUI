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

function VUI.ProbeRetailPad(arg)
    if arg == "target" then Target()
    elseif arg == "context" then Context()
    elseif arg == "load" then Load()
    elseif arg == "place" then Place()
    elseif arg == "clear" then Clear()
    elseif arg == "art" then Art()
    else Report() end
end
