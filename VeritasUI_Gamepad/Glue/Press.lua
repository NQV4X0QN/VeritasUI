-- The press path. Forever drives its bar from Blizzard bindings (Blizzard_GamepadActionBars/Bindings.xml:
-- GAMEPADACTIONBUTTON1-8 -> GamepadMainActionBarFrame:PressActionButton -> actionButton:Click), which Retail does
-- not have; from AddOn code that Click is blocked in combat. Here every pad key is an override binding onto a secure
-- proxy button that uses the action slot of the matching button of the bar Forever would make active (top / L2 /
-- R2 / L2+R2, PageUnit.lua ActionBarModKeyDownStateCheck); a secure header rebinds the keys when a trigger changes
-- and puts the top bar's Jump / Interact / Back / Inspect keys on Blizzard's own commands. All of it runs in the
-- restricted environment, so it keeps working in combat.
--
-- Triggers: a trigger the player emulates as a modifier (CVar GamePadEmulateShift/Ctrl/Alt) arrives as that
-- modifier, so a state driver ([mod:shift] etc.) reads it; a trigger that is not emulated is a key, bound to a
-- secure button whose wrapped OnClick sees down and up.
local _, NS = ...
-- luacheck: globals TargetFrame_OpenMenu TargetFrame C_GamepadUI

-- GAMEPADACTIONBUTTON1-8 (probe 5b): D-pad left/up/right/down, then X/Y/B/A (PAD3/PAD4/PAD2/PAD1).
local KEYS = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }
-- Every modifier form, so a held emulated modifier never lets a pad key fall through to the player's own bars.
local MODS = { "", "ALT-", "CTRL-", "SHIFT-", "ALT-CTRL-", "ALT-SHIFT-", "CTRL-SHIFT-", "ALT-CTRL-SHIFT-" }
local TRIGGERS = { L = "PADLTRIGGER", R = "PADRTRIGGER" }

local header = CreateFrame("Frame", "VUIGP_PressHeader", UIParent, "SecureHandlerStateTemplate")

-- One proxy per bar state (0 top, 1 L2, 2 R2, 3 L2+R2) and key; the restricted code only rebinds the keys to the
-- proxies of the active state. A proxy USES its bar button's action slot itself (type "action"); it does not click
-- the bar button. Two measured dead ends (2026-12-15): a "clickbutton" set from restricted code holds a frame
-- handle that SecureTemplates' click action cannot call (Lua error, SecureTemplates.lua:561); and clicking the bar
-- button runs Forever's TriggerSecureClick / ApplyPressedStyle, AddOn code that resizes a protected button, so in
-- combat the press was blocked and the spell never cast (ActionBarStyles.lua:156-158). The slots are set out of
-- combat, and again after a page change once combat ends.
-- TEMPORARY (test branch): the last presses and trigger states, for /gamepad debug (owner 2026-12-15: L2+R2 did not
-- cast while the R2 bar was empty). Post-hooks run after the secure click, so they cannot change it.
NS.pressLog = {}
local function Log(text)
    table.insert(NS.pressLog, ("%.1f %s"):format(GetTime(), text))
    if #NS.pressLog > 30 then table.remove(NS.pressLog, 1) end
end

local proxies = {}
for s = 0, 3 do
    proxies[s] = {}
    for i = 1, #KEYS do
        local p = CreateFrame("Button", ("VUIGP_Press%d_%d"):format(s, i), header, "SecureActionButtonTemplate")
        p:RegisterForClicks("AnyDown")
        p:SetAttribute("type", "action")
        p:HookScript("OnClick", function(self)
            local slot = self:GetAttribute("action")
            Log(("press %s slot=%s has=%s"):format(self:GetName(), tostring(slot),
                tostring(slot and C_ActionBar.HasAction(slot))))
        end)
        proxies[s][i] = p
    end
end

-- Forever's Back (MainActionBarFrame.lua SetupNonBindableBack): stop casting, else stop targeting, else clear
-- target. A macro cannot stop at the first that applies, so it does all three (design limit, told the owner).
local back = CreateFrame("Button", "VUIGP_PressBack", header, "SecureActionButtonTemplate")
back:RegisterForClicks("AnyDown")
back:SetAttribute("type", "macro")
back:SetAttribute("macrotext", "/stopcasting\n/stopspelltarget\n/cleartarget")

-- Forever's Inspect (MainActionBarFrame.lua SetupNonBindableInspect): the target's menu, on release. Nothing
-- protected, so a plain button (Forever's own would run its pressed style on a protected frame).
local inspect = CreateFrame("Button", "VUIGP_PressInspect", header)
inspect:SetScript("OnClick", function()
    if UnitExists("target") then TargetFrame_OpenMenu(TargetFrame) end
end)

-- Forever's Interact (MainActionBarFrame.lua interactActions, first match wins): the soft-interact unit, else the
-- target's loot or interaction, else attack the target, else target and attack the mouseover enemy, else the soft
-- enemy. Forever calls InteractUnit / TargetUnit / AttackTarget, which the game refuses to AddOn code (owner
-- 2026-12-15: ADDON_ACTION_FORBIDDEN AttackTarget()). Here the key is Blizzard's INTERACTTARGET binding (soft
-- interact or the target; on an enemy target it starts the attack), except when there is no target and no soft
-- interact unit but an enemy under the reticle or soft-targeted: then a macro targets that enemy and attacks.
-- A state driver picks between the two, so it works in combat. Known difference: a soft-interact object (herb,
-- mailbox) is not a unit to macro conditions, so with an enemy soft-targeted as well, the attack wins.
local attack = CreateFrame("Button", "VUIGP_PressAttack", header, "SecureActionButtonTemplate")
attack:RegisterForClicks("AnyDown")
attack:SetAttribute("type", "macro")
attack:SetAttribute("macrotext", "/target [@mouseover,harm,nodead][@softenemy,harm,nodead]\n"
    .. "/startattack [@target,harm,nodead]")
local INTERACT_DRIVER = "[@softinteract,exists] interact; [@target,exists] interact; "
    .. "[@mouseover,harm,nodead] attack; [@softenemy,harm,nodead] attack; interact"

-- The bar's Interact button runs Forever's insecure chain on a mouse click (the refused AttackTarget above); the
-- pad key no longer goes through it, so a click on it does nothing protected.
do
    local frame = _G.VUIGP_GamepadMainActionBarFrame
    local bars = frame and frame.PageUnit and frame.PageUnit.actionBars
    local ib = bars and bars.topBar and bars.topBar.Right and bars.topBar.Right.ActionButton1
    if ib then ib:SetScript("OnClick", nil) end
end

local modButtons = {}
for side in pairs(TRIGGERS) do
    local b = CreateFrame("Button", "VUIGP_Mod" .. side, header, "SecureActionButtonTemplate")
    b:RegisterForClicks("AnyDown", "AnyUp")
    header:WrapScript(b, "OnClick", ([[
        owner:SetAttribute("%sdown", down and 1 or 0)
        owner:RunAttribute("apply")
        return false
    ]]):format(side:lower()))
    modButtons[side] = b
end

header:SetAttribute("apply", [[
    local l = self:GetAttribute("ldown") == 1
    local r = self:GetAttribute("rdown") == 1
    local s = (l and r) and 3 or (l and 1) or (r and 2) or 0
    local keys = newtable("PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1")
    local mods = newtable("", "ALT-", "CTRL-", "SHIFT-", "ALT-CTRL-", "ALT-SHIFT-", "CTRL-SHIFT-", "ALT-CTRL-SHIFT-")
    for n = 1, 8 do
        local m = mods[n]
        for i = 1, 8 do
            self:SetBindingClick(true, m .. keys[i], "VUIGP_Press" .. s .. "_" .. i, "LeftButton")
        end
        if s == 0 then
            if self:GetAttribute("interactmode") == "attack" then
                self:SetBindingClick(true, m .. "PAD3", "VUIGP_PressAttack", "LeftButton")
            else
                self:SetBinding(true, m .. "PAD3", "INTERACTTARGET")
            end
            self:SetBindingClick(true, m .. "PAD4", "VUIGP_PressInspect", "LeftButton")
            self:SetBindingClick(true, m .. "PAD2", "VUIGP_PressBack", "LeftButton")
            self:SetBinding(true, m .. "PAD1", "JUMP")
        end
    end
    self:SetAttribute("barstate", s)
    -- The class action radial (Glue/Radial.lua) opens on R1+R2; it watches R2 here.
    if self:GetAttribute("radialcheck") then self:RunAttribute("radialcheck") end
]])
header:SetAttribute("_onstate-lmod", [[
    self:SetAttribute("ldown", tonumber(newstate) or 0)
    self:RunAttribute("apply")
]])
header:SetAttribute("_onstate-rmod", [[
    self:SetAttribute("rdown", tonumber(newstate) or 0)
    self:RunAttribute("apply")
]])
header:SetAttribute("_onstate-interact", [[
    if self:GetAttribute("interactmode") == newstate then return end
    self:SetAttribute("interactmode", newstate)
    if (self:GetAttribute("barstate") or 0) == 0 then self:RunAttribute("apply") end
]])

-- Visual side (insecure, after the secure part has run): Forever reads the trigger state through
-- GamepadMode.IsBindingDown("GAMEPADLEFTMOD"/"GAMEPADRIGHTMOD"), keys Retail never binds, so it reads ours.
local leftDown, rightDown = false, false
header:HookScript("OnAttributeChanged", function(_, name, value)
    if name ~= "barstate" then return end
    Log("barstate " .. tostring(value))
    local l, r = value == 1 or value == 3, value == 2 or value == 3
    local mode = VUIGP_GamepadMode
    if l ~= leftDown then leftDown = l; if mode then mode.OnCrossBarModifierChanged("left", l) end end
    if r ~= rightDown then rightDown = r; if mode then mode.OnCrossBarModifierChanged("right", r) end end
end)

local function HookModifierQuery()
    local mode = VUIGP_GamepadMode
    if not mode or mode.vuiPressHooked then return end
    mode.vuiPressHooked = true
    local orig = mode.IsBindingDown
    mode.IsBindingDown = function(binding)
        if binding == "GAMEPADLEFTMOD" then return leftDown end
        if binding == "GAMEPADRIGHTMOD" then return rightDown end
        return orig(binding)
    end
end

local function EmulatedModifier(key)
    for mod, cvar in pairs({ shift = "GamePadEmulateShift", ctrl = "GamePadEmulateCtrl", alt = "GamePadEmulateAlt" }) do
        if GetCVar(cvar) == key then return mod end
    end
end

local function BarButton(bar, i)
    if i <= 4 then return bar.Left["ActionButton" .. i] end
    return bar.Right["ActionButton" .. (i - 4)]
end

local active, syncPending = false, false

-- Point every proxy at its bar button's current action slot (ActionButton's self.action, from the button's ID
-- and the page: ActionBarButton.lua UpdateWithStorageId). Out of combat only: SetAttribute on a protected frame.
--
-- Stance / form / skyriding bars. Forever's stance bar takes over one bar while the game has a bonus bar up (CVar
-- GamepadStanceBarOverride: 2 L2, 3 R2, 4 L2+R2 on page 1; 5-12 the same on pages 2-3; StanceBar.lua
-- InitializeStanceBar) and casts from the gamepad stance slots
-- (C_GamepadUI.GetFirstGamepadActionBarStorageSlotIndexForActiveStance). Those follow the normal bars: 5 stance bars
-- of 8 after the 96 pageable slots less the 12 reserved (ActionButtonUtil.lua IsSlotOnGamepadNormalBar), so bonus bar
-- n starts at normal first + 84 + (n-1)*8 -- measured 2026-12-15: normal first 181, bonus offset 5, stance slot 297.
-- The bonus bar changes in combat, so a state driver on [bonusbar:n] picks the slots in restricted code; the normal
-- slots and which bar is taken over are set out of combat.
local OVERRIDE_STATE = { [2] = 1, [3] = 2, [4] = 3, [5] = 0, [6] = 1, [7] = 2, [8] = 3, [9] = 0, [10] = 1, [11] = 2,
    [12] = 3 }
local OVERRIDE_PAGE = { [2] = 1, [3] = 1, [4] = 1, [5] = 2, [6] = 2, [7] = 2, [8] = 2, [9] = 3, [10] = 3, [11] = 3,
    [12] = 3 }
local BONUS_DRIVER = "[bonusbar:1] 1; [bonusbar:2] 2; [bonusbar:3] 3; [bonusbar:4] 4; [bonusbar:5] 5; 0"
for s = 0, 3 do
    for i = 1, #KEYS do header:SetFrameRef("p" .. s .. "_" .. i, proxies[s][i]) end
end
header:SetAttribute("slots", [[
    local bonus = tonumber(self:GetAttribute("bonus")) or 0
    local ostate = self:GetAttribute("ostate") or -1
    local base = self:GetAttribute("stancebase")
    for s = 0, 3 do
        for i = 1, 8 do
            local slot = self:GetAttribute("slot" .. s .. "_" .. i)
            if s == ostate and bonus > 0 and base then
                local rel = self:GetAttribute("srel" .. i)
                if rel then slot = base + (bonus - 1) * 8 + rel end
            end
            self:GetFrameRef("p" .. s .. "_" .. i):SetAttribute("action", slot)
        end
    end
]])
header:SetAttribute("_onstate-bonus", [[
    self:SetAttribute("bonus", tonumber(newstate) or 0)
    self:RunAttribute("slots")
]])

local function SyncSlots()
    if not active then return end
    if InCombatLockdown() then syncPending = true; return end
    syncPending = false
    local frame = _G.VUIGP_GamepadMainActionBarFrame
    local pu = frame and frame.PageUnit
    local bars = pu and pu.actionBars
    if not bars then return end
    local order = { bars.topBar, bars.leftBar, bars.rightBar, bars.bottomBar }   -- barstate 0-3
    for s, bar in ipairs(order) do
        for i = 1, #KEYS do
            local b = BarButton(bar, i)
            header:SetAttribute("slot" .. (s - 1) .. "_" .. i, b and b.action or nil)
        end
    end
    -- Which bar the stance bar takes over on the page shown now, and where each key sits within that bar's 8 slots
    -- (the stance bar's buttons take their slots in the same order: StanceBar.lua UpdateStanceBarState).
    local cvar = tonumber(GetCVar("GamepadStanceBarOverride"))
    local ostate = cvar and OVERRIDE_STATE[cvar]
    if ostate and OVERRIDE_PAGE[cvar] == (pu.GetCurrentPage and pu:GetCurrentPage()) then
        local bar, first = order[ostate + 1], nil
        for i = 1, #KEYS do
            local b = BarButton(bar, i)
            if b and b.action and (not first or b.action < first) then first = b.action end
        end
        for i = 1, #KEYS do
            local b = BarButton(bar, i)
            header:SetAttribute("srel" .. i, (b and b.action and first) and (b.action - first) or nil)
        end
        header:SetAttribute("ostate", ostate)
    else
        header:SetAttribute("ostate", -1)
    end
    header:SetAttribute("stancebase", C_GamepadUI.GetFirstGamepadActionStorageSlotIndex() + 84)
    header:Execute([[ self:RunAttribute("slots") ]])
end
NS.SyncPressSlots = SyncSlots

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function() if syncPending then SyncSlots() end end)

local hookedPages = false
local function HookPageChanges()
    local pu = _G.VUIGP_GamepadMainActionBarFrame and _G.VUIGP_GamepadMainActionBarFrame.PageUnit
    if hookedPages or not pu then return end
    hookedPages = true
    hooksecurefunc(pu, "SetCurrentPage", SyncSlots)
end

-- on: bind every pad key and trigger. Out of combat only (Main.lua defers the switch until combat ends).
function NS.SetPressPath(on)
    ClearOverrideBindings(header)
    UnregisterStateDriver(header, "lmod")
    UnregisterStateDriver(header, "rmod")
    UnregisterStateDriver(header, "bonus")
    UnregisterStateDriver(header, "interact")
    header:SetAttribute("ldown", 0)
    header:SetAttribute("rdown", 0)
    active = on and true or false
    if not on then
        header:SetAttribute("barstate", 0)
        if NS.SetRadialPath then NS.SetRadialPath(false) end
        return
    end
    local frame = _G.VUIGP_GamepadMainActionBarFrame
    if not (frame and frame.PageUnit and frame.PageUnit.actionBars) then return end
    HookModifierQuery()
    HookPageChanges()
    SyncSlots()
    RegisterStateDriver(header, "bonus", BONUS_DRIVER)
    RegisterStateDriver(header, "interact", INTERACT_DRIVER)
    for side, key in pairs(TRIGGERS) do
        local mod = EmulatedModifier(key)
        if mod then
            RegisterStateDriver(header, side:lower() .. "mod", ("[mod:%s] 1; 0"):format(mod))
        else
            for _, m in ipairs(MODS) do
                SetOverrideBindingClick(header, true, m .. key, modButtons[side]:GetName(), "LeftButton")
            end
        end
    end
    header:Execute([[ self:RunAttribute("apply") ]])
    if NS.SetRadialPath then NS.SetRadialPath(true) end
end

NS.pressHeader, NS.pressProxies, NS.pressMods = header, proxies, MODS
