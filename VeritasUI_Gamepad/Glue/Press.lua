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
-- luacheck: globals TargetFrame_OpenMenu TargetFrame C_GamepadUI SetRaidTarget ERR_GENERIC_NO_TARGET UnitClassBase
-- luacheck: globals VUIGP_GetNextHostileRaidTargetMarkerIndex VUIGP_GetNextFriendlyRaidTargetMarkerIndex
-- luacheck: globals INVSLOT_RANGED INVSLOT_MAINHAND C_SpellBook GetCVarBool RunNextFrame VUIGP_TrackedNextMarker
-- luacheck: globals GetUIPanel GameMenuFrame UISpecialFrames ContainerFrameCombinedBags NUM_CONTAINER_FRAMES
-- luacheck: globals VUIGP_ToggleSit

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

-- L1/R1 targeting (Forever: Blizzard_GamepadTargeting/TargetLogic.lua, TargetActionBars/*). Holding a shoulder alone
-- swaps the top bar for that side's targeting bar (L1 friendly, R1 hostile: HoldBindings.lua
-- GetLeft/RightTargetModifierFlag, CVar GamepadSwapTargetModifiers); letting go without using any of it targets the
-- next enemy / friend (EndTargeting, CVars GamepadTabHostile/FriendlyTargetAction). Both shoulders together are
-- Forever's HUD modifier, not built: neither bar, no tap. Forever's buttons call TargetUnit / TargetLastEnemy /
-- TargetNearestEnemy, refused to AddOn code, so here each key of a targeting bar is a secure button of its own and
-- the header binds them while the bar is up. Forever's per-button layout:
--   hostile (HostileTargetingActionBar.lua): D-pad nothing; X shoot (ranged weapon spell); Y next raid marker
--     backwards; B target of target; A last enemy.
--   friendly (FriendlyTargetingActionBar.lua): D-pad party 1-4 (up, right, down, left; in a raid Forever moves
--     over the raid frames, not built: nothing); X pet; Y next raid marker; B target of target; A yourself.
-- Not built: Forever's D-pad/face swap CVars (GamepadSwapHostile/FriendlyTargetActions, both 0 for the owner) and
-- the analog pick of C_GamepadTargeting (Forever skips the tap when that picked a target).
local HOSTILE, FRIENDLY = 1, 2      -- VUIGP_GamepadTargetingState flags
-- Raid markers: SetRaidTarget from AddOn code is ADDON_ACTION_FORBIDDEN (owner 2026-12-15, Triangle on the hostile
-- bar), so the key is Blizzard's secure "raidtarget" action (SecureTemplates.lua SECURE_ACTIONS.raidtarget). Forever
-- reads the target's marker and moves to the next free one (Shared.lua ApplyOrClearMarker); in Retail the marker is
-- a secret to AddOn code (RaidMarkersDocumentation.lua GetRaidTargetIndex: SecretReturns), so the key counts the
-- presses itself instead: hostile skull, cross, square ... star, then off; friendly star ... skull, then off
-- (Forever's direction and its "take it off after the last"). A new target starts the count again. Known
-- difference: Forever skips markers already on other units.
local TARGET_ACTIONS = {
    [HOSTILE] = { nil, nil, nil, nil, { shoot = true }, { marker = -1 }, { unit = "targettarget" },
        { macro = "/targetlastenemy" } },
    [FRIENDLY] = { { unit = "party4" }, { unit = "party1" }, { unit = "party2" }, { unit = "party3" },
        { unit = "pet" }, { marker = 1 }, { unit = "targettarget" }, { unit = "player" } },
}
local MARKER_STEP = [[
    local dir = self:GetAttribute("mdir")
    local first = dir < 0 and 8 or 1
    local n = self:GetAttribute("mnext") or first
    if n == 0 then
        self:SetAttribute("action", "clear")
        n = first
    else
        self:SetAttribute("action", "set")
        self:SetAttribute("marker", n)
        n = n + dir
        if n < 1 or n > 8 then n = 0 end
    end
    self:SetAttribute("mnext", n)
]]
local targetButtons, markerButtons = {}, {}
for state, actions in pairs(TARGET_ACTIONS) do
    for i = 1, #KEYS do
        local b = CreateFrame("Button", ("VUIGP_Tgt%d_%d"):format(state, i), header, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyDown")
        local a = actions[i]
        local pre = [[ owner:SetAttribute("tused", 1) ]]
        if a and a.unit then
            b:SetAttribute("type", "target")
            b:SetAttribute("unit", a.unit)
        elseif a and a.macro then
            b:SetAttribute("type", "macro")
            b:SetAttribute("macrotext", a.macro)
        elseif a and a.marker then
            b:SetAttribute("type", "raidtarget")
            b:SetAttribute("unit", "target")
            b:SetAttribute("mdir", a.marker)
            markerButtons[#markerButtons + 1] = b
            pre = pre .. MARKER_STEP
        end
        b.vuiShoot = a and a.shoot
        -- Any use of the bar means the shoulder's release is not a tap (Forever: ConsumeModifier).
        header:WrapScript(b, "OnClick", pre)
        b:HookScript("OnClick", function(self) Log("targeting " .. self:GetName()) end)   -- TEMPORARY (test)
        targetButtons[#targetButtons + 1] = b
    end
end

-- Forever's shoot button (HostileTargetingActionBar.lua RefreshShootButton): Auto Shot for hunters, else the spell
-- of the ranged weapon held; only if known. Out of combat (equipment changes).
local SHOOT_SPELLS = { [Enum.ItemWeaponSubclass.Bows] = 2480, [Enum.ItemWeaponSubclass.Guns] = 7918,
    [Enum.ItemWeaponSubclass.Thrown] = 2764, [Enum.ItemWeaponSubclass.Crossbow] = 7919,
    [Enum.ItemWeaponSubclass.Wand] = 5019 }
local function SyncShoot()
    if InCombatLockdown() then return end
    local spellID
    -- Retail has no ranged slot (INVSLOT_RANGED is Forever's); its bows and guns are main-hand weapons.
    local weapon = GetInventoryItemID("player", INVSLOT_RANGED or INVSLOT_MAINHAND)
    if weapon then
        if UnitClassBase("player") == "HUNTER" then
            spellID = 75
        else
            local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(weapon)
            spellID = classID == Enum.ItemClass.Weapon and SHOOT_SPELLS[subclassID] or nil
        end
    end
    if spellID and not C_SpellBook.IsSpellKnown(spellID) then spellID = nil end
    for _, b in ipairs(targetButtons) do
        if b.vuiShoot then
            b:SetAttribute("type", spellID and "spell" or nil)
            b:SetAttribute("spell", spellID)
        end
    end
end

-- A shoulder that is a key (not emulated as a modifier) is a secure button that sees down and up; R1's is
-- Glue/Radial.lua's VUIGP_ModRS, which also opens the class radial. The tap is the button's own macro, let through
-- on the release only when nothing on the bar was used.
local shoulderL = CreateFrame("Button", "VUIGP_ModLS", header, "SecureActionButtonTemplate")
shoulderL:RegisterForClicks("AnyDown", "AnyUp")
shoulderL:SetAttribute("useOnKeyDown", false)
header:WrapScript(shoulderL, "OnClick", [[
    local was = owner:GetAttribute("lsdown") == 1
    owner:SetAttribute("lsdown", down and 1 or 0)
    owner:RunAttribute("tcheck")
    if not down and was and owner:GetAttribute("tused") ~= 1 then return "LeftButton" end
    return false
]])
-- An emulated L1 (CVar GamePadEmulateCtrl, the owner's) arrives as the modifier while held and as the key itself
-- when tapped inside GamePadEmulateTapWindowMs (hypothesis, unmeasured): the key is then this plain tap button.
local tapL = CreateFrame("Button", "VUIGP_TapLS", header, "SecureActionButtonTemplate")
tapL:RegisterForClicks("AnyDown")
-- TEMPORARY (test branch): whether the emulated L1's tap arrives as the key at all.
tapL:HookScript("OnClick", function() Log("L1 tap key") end)
shoulderL:HookScript("OnClick", function(_, _, down) Log("L1 key " .. (down and "down" or "up")) end)

header:SetAttribute("tcheck", [[
    local l = self:GetAttribute("lsdown") == 1
    local r = self:GetAttribute("rsdown") == 1
    local st = 0
    if l and r then
        self:SetAttribute("tused", 1)
    elseif l then
        st = self:GetAttribute("lflag") or 2
    elseif r then
        st = self:GetAttribute("rflag") or 1
    end
    local prev = self:GetAttribute("tstate") or 0
    if st == prev then return end
    if prev == 0 then self:SetAttribute("tused", 0) end
    self:SetAttribute("tstate", st)
    self:RunAttribute("apply")
]])
header:SetAttribute("_onstate-lshoulder", [[
    self:SetAttribute("lsdown", tonumber(newstate) or 0)
    self:RunAttribute("tcheck")
]])

-- Forever's Menu / L3 / R3 (Blizzard_Gamepad/Bindings.xml, GamepadModeInGameCore context; owner's Forever map):
-- Menu opens Forever's main menu radial (OPENRADIAL -> GamepadMode.OpenRadial), L3 is Blizzard's TOGGLEAUTORUN,
-- R3 is Blizzard's TOGGLEPINGLISTENER (Retail's ping binding, Blizzard_PingUI/Bindings.xml: tap pings, hold opens
-- the ping wheel -- what Forever's TogglePingSystem does with the same PingListenerFrame). Forever's radial picks
-- with the right stick through its own binding code, which is AddOn code here and is refused in combat; so in
-- combat Menu is Blizzard's TOGGLEGAMEMENU (the owner's own Menu binding) and the radial is out of combat only.
-- View (and the PlayStation touchpad press, the same key) is Forever's TOGGLEUIFOCUS: see the end of apply.
--
-- Circle on a window. Forever's B closes the window it is on (FrameControlsManager, not built here); with no window
-- it is Back. Here, while any window is open, B is Blizzard's TOGGLEGAMEMENU -- the Escape key, which closes the open
-- windows first -- and Back otherwise. Which windows are open is not visible to secure code, so it is looked at
-- out of combat (the panel manager's slots, UISpecialFrames, the bags, the game menu: what Escape closes) and
-- handed to the header; in combat B keeps what it was when combat began. Owner 2026-12-15: B did not close bags,
-- the map, talents or the game menu.
-- Windows Escape does not close (owner 2026-12-15: the clock, opened from the main radial, stayed open; Retail's
-- TimeManagerFrame is neither a UI panel nor in UISpecialFrames). While one is open, B hides it. Nav.lua navigates
-- them too (Retail tells only Forever's FrameControlsManager about the clock, TimeManager.lua:103-104, behind
-- InputUtil.IsGamepadUIEnabled, which Retail never turns on). First match closes first: VeritasUI's own Options
-- dropdown list (Lib SettingsCoverDropdown.lua; closed with its own Close, so the list's state resets) before the
-- window under it; VeritasUI's pick lists (Lib VUI.OpenPickList: Priority Rotation's slots, Advanced Options' rows)
-- the same way. The stack split window (professions' Set Amount opens it, Glue/Nav.lua) is one of these too: neither
-- a UI panel nor in UISpecialFrames (Retail StackSplitFrame.xml:3); Forever's B cancels it.
local CLOSE_SLOTS = { "left", "center", "right", "doublewide", "fullscreen" }
local MANUAL_CLOSE = { "VeritasUI_PickList", "VeritasUI_SettingsDropdownList", "StackSplitFrame", "TimeManagerFrame" }
NS.manualWindows = MANUAL_CLOSE
local function OpenManualWindow()
    for _, name in ipairs(MANUAL_CLOSE) do
        local f = _G[name]
        if f and f:IsShown() then return f end
    end
end
local function AnyWindowOpen()
    if OpenManualWindow() then return 2 end
    for _, slot in ipairs(CLOSE_SLOTS) do
        if GetUIPanel(slot) then return 1 end
    end
    if GameMenuFrame and GameMenuFrame:IsShown() then return 1 end
    for _, name in ipairs(UISpecialFrames or {}) do
        local f = _G[name]
        if f and f.IsShown and f:IsShown() then return 1 end
    end
    if ContainerFrameCombinedBags and ContainerFrameCombinedBags:IsShown() then return 1 end
    for i = 1, NUM_CONTAINER_FRAMES or 0 do
        local f = _G["ContainerFrame" .. i]
        if f and f:IsShown() then return 1 end
    end
    -- Popups and Blizzard's menus, which Nav.lua also walks (owner 2026-12-16: pointer shown on the tracking menu
    -- and the Log Out popup, but the D-pad and A did nothing -- nav needs winopen 1 in "apply").
    for i = 1, 4 do
        local f = _G["StaticPopup" .. i]
        if f and f:IsShown() then return 1 end
    end
    if NS.navMenus and next(NS.navMenus) then return 1 end
    return 0
end
local closeButton = CreateFrame("Button", "VUIGP_PressClose", header)
closeButton:SetScript("OnClick", function()
    local f = OpenManualWindow()
    if f and f.Close then f:Close() elseif f then f:Hide() end
end)
local winWatch = CreateFrame("Frame")
local winElapsed, winOpen = 0, nil
winWatch:SetScript("OnUpdate", function(_, elapsed)
    winElapsed = winElapsed + elapsed
    if winElapsed < 0.1 or InCombatLockdown() then return end
    winElapsed = 0
    local open = AnyWindowOpen()
    if open == winOpen then return end
    winOpen = open
    header:SetAttribute("winopen", open)
    if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
end)
winWatch:Hide()
local function WatchWindows(on)
    winOpen = nil
    header:SetAttribute("winopen", 0)
    winWatch:SetShown(on)
end

-- The main radial's Sit / Stand (D-pad down). Forever calls ToggleSit, which the game refuses to AddOn code; the sit
-- and stand emotes are open to it (C_ChatInfo.PerformEmote, as Forever's own emote page uses). Whether the character
-- is sitting is not something AddOn code can read, so the radial remembers its own sit until the character moves.
local sitting = false
function VUIGP_ToggleSit()
    sitting = not sitting
    C_ChatInfo.PerformEmote(sitting and "Sit" or "Stand")
end
local moveWatch = CreateFrame("Frame")
moveWatch:RegisterEvent("PLAYER_STARTED_MOVING")
moveWatch:SetScript("OnEvent", function() sitting = false end)
local menuButton = CreateFrame("Button", "VUIGP_PressMenu", header)
menuButton:SetScript("OnClick", function()
    if VUIGP_GamepadMode and VUIGP_GamepadMode.OpenRadial then VUIGP_GamepadMode.OpenRadial() end
end)
header:SetAttribute("_onstate-menu", [[
    self:SetAttribute("menustate", newstate)
    self:RunAttribute("apply")
]])

header:SetAttribute("apply", [[
    local l = self:GetAttribute("ldown") == 1
    local r = self:GetAttribute("rdown") == 1
    local s = (l and r) and 3 or (l and 1) or (r and 2) or 0
    local t = self:GetAttribute("tstate") or 0
    if s > 0 and t > 0 then self:SetAttribute("tused", 1) end
    local keys = newtable("PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1")
    local mods = newtable("", "ALT-", "CTRL-", "SHIFT-", "ALT-CTRL-", "ALT-SHIFT-", "CTRL-SHIFT-", "ALT-CTRL-SHIFT-")
    local w = self:GetAttribute("winopen")
    -- w 2 = a window B closes itself (VUIGP_PressClose: the clock, VeritasUI's Options dropdown list); the D-pad and A
    -- drive it like any other (owner 2026-12-17: neither could be moved through while w 2 kept them on the bars).
    local nav = s == 0 and t == 0 and (w == 1 or w == 2) and self:GetAttribute("navon") == 1
        and self:GetAttribute("navcombat") ~= 1
    for n = 1, 8 do
        local m = mods[n]
        -- Forever's window switching is on the triggers (FrameControlsManager.lua:183-184, previous / next frame;
        -- the hint box's window group shows the same). A trigger that is a key goes to Nav while a window has
        -- the highlight, back to its bar modifier otherwise; an emulated trigger stays a modifier.
        if self:GetAttribute("lkey") == 1 then
            self:SetBindingClick(true, m .. "PADLTRIGGER", nav and "VUIGP_NavPrev" or "VUIGP_ModL", "LeftButton")
        end
        if self:GetAttribute("rkey") == 1 then
            self:SetBindingClick(true, m .. "PADRTRIGGER", nav and "VUIGP_NavNext" or "VUIGP_ModR", "LeftButton")
        end
        -- Forever pages a window's tabs with the shoulders (FrameControlsManager / TabIndicators); with the
        -- highlight in a window that has tabs, L1 / R1 click the previous / next tab, else they target as usual.
        local navtabs = nav and self:GetAttribute("navtabs") == 1
        local lbtn = self:GetAttribute("lshoulderbtn")
        if navtabs then
            self:SetBindingClick(true, m .. "PADLSHOULDER", "VUIGP_NavTabPrev", "LeftButton")
            self:SetBindingClick(true, m .. "PADRSHOULDER", "VUIGP_NavTabNext", "LeftButton")
        else
            if lbtn then self:SetBindingClick(true, m .. "PADLSHOULDER", lbtn, "LeftButton") end
            self:SetBindingClick(true, m .. "PADRSHOULDER", "VUIGP_ModRS", "LeftButton")
        end
        if s == 0 and t > 0 then
            for i = 1, 8 do
                self:SetBindingClick(true, m .. keys[i], "VUIGP_Tgt" .. t .. "_" .. i, "LeftButton")
            end
        else
            for i = 1, 8 do
                self:SetBindingClick(true, m .. keys[i], "VUIGP_Press" .. s .. "_" .. i, "LeftButton")
            end
        end
        if s == 0 and t == 0 then
            if self:GetAttribute("interactmode") == "attack" then
                self:SetBindingClick(true, m .. "PAD3", "VUIGP_PressAttack", "LeftButton")
            else
                self:SetBinding(true, m .. "PAD3", "INTERACTTARGET")
            end
            self:SetBindingClick(true, m .. "PAD4", "VUIGP_PressInspect", "LeftButton")
            if w == 2 then
                self:SetBindingClick(true, m .. "PAD2", "VUIGP_PressClose", "LeftButton")
            elseif w == 1 then
                self:SetBinding(true, m .. "PAD2", "TOGGLEGAMEMENU")
            else
                self:SetBindingClick(true, m .. "PAD2", "VUIGP_PressBack", "LeftButton")
            end
            self:SetBinding(true, m .. "PAD1", "JUMP")
            -- Window navigation (Glue/Nav.lua): with a window open and nothing held, the D-pad moves the
            -- highlight, A left-clicks it and X right-clicks it. Out of combat only (navcombat driver).
            if nav then
                self:SetBindingClick(true, m .. "PADDLEFT", "VUIGP_NavLeft", "LeftButton")
                self:SetBindingClick(true, m .. "PADDUP", "VUIGP_NavUp", "LeftButton")
                self:SetBindingClick(true, m .. "PADDRIGHT", "VUIGP_NavRight", "LeftButton")
                self:SetBindingClick(true, m .. "PADDDOWN", "VUIGP_NavDown", "LeftButton")
                self:SetBindingClick(true, m .. "PAD1", "VUIGP_NavClick", "LeftButton")
                self:SetBindingClick(true, m .. "PAD3", "VUIGP_NavClick", "RightButton")
                -- Professions: Square is Create / hold Create All (Glue/Nav.lua VUIGP_NavCraft, Forever's
                -- CreateTapOrHoldPromptedBinding on GAMEPAD_FACE_LEFT).
                if self:GetAttribute("craftjob") == 1 then
                    self:SetBindingClick(true, m .. "PAD3", "VUIGP_NavCraft", "LeftButton")
                end
                -- Typing in a window's search box (Glue/Nav.lua, Forever's search footer: ContainerFrame.lua
                -- 3386-3427): Square clears it, Circle and L2 leave it (Back); A and the D-pad do nothing -- Forever
                -- suspends the window while the box has focus, and a press must not jump or cast while typing.
                -- The stack split window, as Forever's (StackSplitFrame.lua:40-75): D-pad left / right the amount,
                -- Cross Okay, Circle Cancel; up / down and the rest quiet (Glue/Nav.lua VUIGP_Split*).
                if self:GetAttribute("splitting") == 1 then
                    self:SetBindingClick(true, m .. "PADDLEFT", "VUIGP_SplitLeft", "LeftButton")
                    self:SetBindingClick(true, m .. "PADDRIGHT", "VUIGP_SplitRight", "LeftButton")
                    self:SetBindingClick(true, m .. "PADDUP", "VUIGP_SearchNoop", "LeftButton")
                    self:SetBindingClick(true, m .. "PADDDOWN", "VUIGP_SearchNoop", "LeftButton")
                    self:SetBindingClick(true, m .. "PAD1", "VUIGP_SplitOkay", "LeftButton")
                    self:SetBindingClick(true, m .. "PAD2", "VUIGP_SplitCancel", "LeftButton")
                    self:SetBindingClick(true, m .. "PAD3", "VUIGP_SearchNoop", "LeftButton")
                    self:SetBindingClick(true, m .. "PAD4", "VUIGP_SearchNoop", "LeftButton")
                end
                if self:GetAttribute("searching") == 1 then
                    local quiet = newtable("PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD1", "PAD4")
                    for q = 1, 6 do
                        self:SetBindingClick(true, m .. quiet[q], "VUIGP_SearchNoop", "LeftButton")
                    end
                    self:SetBindingClick(true, m .. "PAD3", "VUIGP_SearchClear", "LeftButton")
                    self:SetBindingClick(true, m .. "PAD2", "VUIGP_SearchBack", "LeftButton")
                    if self:GetAttribute("lkey") == 1 then
                        self:SetBindingClick(true, m .. "PADLTRIGGER", "VUIGP_SearchBack", "LeftButton")
                    end
                end
            end
        end
    end
    self:SetAttribute("barstate", s)
    -- View is Forever's TOGGLEUIFOCUS and nothing else (Blizzard_Gamepad/Bindings.xml:6, GamepadModeInGameCore, so
    -- it replaces the player's own PADBACK binding whenever the Gamepad UI is on). On PlayStation the touchpad press
    -- is the same key (GAMEPAD_MENU_LEFT = PADBACK, SharedConstants.lua Shp_TouchpadL; measured 2026-12-18 focusTrace).
    -- Glue/Nav.lua VUIGP_NavFocus gives the controller to the game or takes it back, or says there is no window.
    for n = 1, 8 do
        self:SetBindingClick(true, mods[n] .. "PADBACK", "VUIGP_NavFocus", "PADBACK")
    end
    -- Menu (PADFORWARD): Forever's main menu radial out of combat, the game menu in combat (menu state driver). A
    -- window that gives Menu its own job while it holds the controller -- professions: open the Filter menu,
    -- Blizzard_ProfessionsFrame.lua:982-985 / :1032 (GAMEPAD_MENU_RIGHT) -- gets it instead (Glue/Nav.lua, "menujob").
    local menu = self:GetAttribute("menustate")
    -- R3: the ping wheel (TOGGLEPINGLISTENER, set with the path), or professions' Set Amount while the crafting page
    -- holds the controller (Forever: GAMEPAD_STICK_RIGHT_PRESS -> SetAmount, Blizzard_ProfessionsFrame.lua:1052-1053).
    local amount = nav and self:GetAttribute("craftjob") == 1 and self:GetAttribute("craftamount") == 1
    for n = 1, 8 do
        if amount then
            self:SetBindingClick(true, mods[n] .. "PADRSTICK", "VUIGP_NavSetAmount", "LeftButton")
        else
            self:SetBinding(true, mods[n] .. "PADRSTICK", "TOGGLEPINGLISTENER")
        end
    end
    for n = 1, 8 do
        if menu == "radial" and nav and self:GetAttribute("menujob") == 1 then
            self:SetBindingClick(true, mods[n] .. "PADFORWARD", "VUIGP_NavMenuJob", "LeftButton")
        elseif menu == "radial" then
            self:SetBindingClick(true, mods[n] .. "PADFORWARD", "VUIGP_PressMenu", "LeftButton")
        elseif menu then
            self:SetBinding(true, mods[n] .. "PADFORWARD", "TOGGLEGAMEMENU")
        end
    end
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
header:SetAttribute("_onstate-navcombat", [[
    self:SetAttribute("navcombat", tonumber(newstate) or 0)
    if (self:GetAttribute("barstate") or 0) == 0 then self:RunAttribute("apply") end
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
    local mode = VUIGP_GamepadMode
    -- The targeting bars, the shoulder icons and Forever's targeting state follow the shoulders (HoldBindings.lua).
    if name == "lsdown" or name == "rsdown" then
        local down = value == 1
        if name == "lsdown" and down ~= (NS.lsVisual or false) then
            NS.lsVisual = down
            if mode then mode.OnLeftTargetModifierChanged(down) end
        elseif name == "rsdown" and down ~= (NS.rsVisual or false) then
            NS.rsVisual = down
            if mode then mode.OnRightTargetModifierChanged(down) end
        end
        return
    end
    if name ~= "barstate" then return end
    Log("barstate " .. tostring(value))
    local l, r = value == 1 or value == 3, value == 2 or value == 3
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

-- A new target starts the marker count again (out of combat; in combat the count carries on).
local function ResetMarkers()
    if InCombatLockdown() then return end
    for _, b in ipairs(markerButtons) do b:SetAttribute("mnext", nil) end
end

-- What the next press will do, for Forever's marker icons (the TargetLogic.lua / Shared.lua patches): the marker
-- number, or nil when it takes the marker off.
function VUIGP_TrackedNextMarker(direction)
    for _, b in ipairs(markerButtons) do
        if b:GetAttribute("mdir") == direction then
            local n = b:GetAttribute("mnext") or (direction < 0 and 8 or 1)
            return n > 0 and n or nil
        end
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
-- Stance Bar Override changed (Options > Gamepad): the client's own event, the one the ported bar listens for
-- (ActionBarTemplates.xml overrideCVarChangedEvent; in Retail's event list, KethoDoc Events.lua 2026-12-17).
events:RegisterEvent("GAMEPAD_STANCE_BAR_OVERRIDE_CHANGED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if syncPending then SyncSlots() end
        if active then SyncShoot() end
    elseif event == "GAMEPAD_STANCE_BAR_OVERRIDE_CHANGED" then
        C_Timer.After(0, SyncSlots)     -- after the bar has moved the stance buttons
    elseif event == "PLAYER_TARGET_CHANGED" then
        ResetMarkers()
    elseif active then
        SyncShoot()
    end
end)

local hookedPages = false
local function HookPageChanges()
    local pu = _G.VUIGP_GamepadMainActionBarFrame and _G.VUIGP_GamepadMainActionBarFrame.PageUnit
    if hookedPages or not pu then return end
    hookedPages = true
    hooksecurefunc(pu, "SetCurrentPage", SyncSlots)
end

-- on: bind every pad key and trigger. Out of combat only (Main.lua defers the switch until combat ends).
function NS.SetPressPath(on)
    -- L2 / L1 as the keys themselves while the controller UI is on. The owner emulates them as Shift / Ctrl
    -- (GamePadEmulateShift / GamePadEmulateCtrl), and then the keyboard's Shift and Ctrl drove the L2 bar and the
    -- friendly targeting bar too (owner 2026-12-15: Shift highlighted the L2 bar). Temporary CVars: the player's own
    -- setting comes back when the controller UI is turned off or the game restarts.
    for _, cvar in ipairs({ "GamePadEmulateShift", "GamePadEmulateCtrl", "GamePadEmulateAlt" }) do
        local key = GetCVar(cvar)
        if on and key and key:find("^PAD") and (key:find("TRIGGER") or key:find("SHOULDER")) then
            pcall(C_CVar.SetTempCVar, cvar, "none")
        elseif not on then
            pcall(C_CVar.RemoveTempCVar, cvar)
        end
    end
    ClearOverrideBindings(header)
    UnregisterStateDriver(header, "lmod")
    UnregisterStateDriver(header, "rmod")
    UnregisterStateDriver(header, "bonus")
    UnregisterStateDriver(header, "interact")
    UnregisterStateDriver(header, "lshoulder")
    UnregisterStateDriver(header, "menu")
    UnregisterStateDriver(header, "navcombat")
    WatchWindows(on)
    header:SetAttribute("ldown", 0)
    header:SetAttribute("rdown", 0)
    header:SetAttribute("lsdown", 0)
    header:SetAttribute("tstate", 0)
    header:SetAttribute("tused", 1)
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
        header:SetAttribute(side:lower() .. "key", mod and 0 or 1)
        if mod then
            RegisterStateDriver(header, side:lower() .. "mod", ("[mod:%s] 1; 0"):format(mod))
        else
            for _, m in ipairs(MODS) do
                SetOverrideBindingClick(header, true, m .. key, modButtons[side]:GetName(), "LeftButton")
            end
        end
    end
    -- Targeting shoulders: which side is friendly, the tap macros, and L1's input (key or emulated modifier).
    local swap = GetCVarBool("GamepadSwapTargetModifiers")
    local lflag, rflag = swap and HOSTILE or FRIENDLY, swap and FRIENDLY or HOSTILE
    header:SetAttribute("lflag", lflag)
    header:SetAttribute("rflag", rflag)
    local function TapMacro(flag)
        if flag == HOSTILE then
            return GetCVarBool("GamepadTabHostileTargetAction") and "/targetenemy" or nil
        end
        return GetCVarBool("GamepadTabFriendlyTargetAction") and "/targetfriend" or nil
    end
    local rs = _G.VUIGP_ModRS
    for _, b in ipairs({ shoulderL, tapL, rs }) do
        local flag = b == rs and rflag or lflag
        local macro = TapMacro(flag)
        b:SetAttribute("type", macro and "macro" or nil)
        b:SetAttribute("macrotext", macro)
    end
    local lmod = EmulatedModifier("PADLSHOULDER")
    header:SetAttribute("lshoulderbtn", (lmod and tapL or shoulderL):GetName())
    for _, m in ipairs(MODS) do
        SetOverrideBindingClick(header, true, m .. "PADLSHOULDER", (lmod and tapL or shoulderL):GetName(),
            "LeftButton")
    end
    if lmod then RegisterStateDriver(header, "lshoulder", ("[mod:%s] 1; 0"):format(lmod)) end
    for _, m in ipairs(MODS) do
        SetOverrideBinding(header, true, m .. "PADLSTICK", "TOGGLEAUTORUN")
        SetOverrideBinding(header, true, m .. "PADRSTICK", "TOGGLEPINGLISTENER")
    end
    RegisterStateDriver(header, "menu", "[combat] gamemenu; radial")
    RegisterStateDriver(header, "navcombat", "[combat] 1; 0")
    SyncShoot()
    ResetMarkers()
    header:Execute([[ self:RunAttribute("apply") ]])
    if NS.SetRadialPath then NS.SetRadialPath(true) end
end

NS.pressHeader, NS.pressProxies, NS.pressMods = header, proxies, MODS
