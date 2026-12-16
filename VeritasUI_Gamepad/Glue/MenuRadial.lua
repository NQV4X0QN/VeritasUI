-- The main radial (Menu button) opening Blizzard windows without tainting them.
--
-- Forever's radial runs an entry when the right stick springs back to the centre (GamepadRadial.lua ProcessInput,
-- deadzone -> segment:Trigger), from its own Lua. In Retail that Lua is ours, so a window it opens is built by AddOn
-- code: measured 2026-12-16 (taint log, owner's Mac): bags opened from the radial (ToggleBackpack_Combined) left every
-- bag slot with tainted fields (ContainerFrame.lua Button:Initialize / SetIsExtended), and the next use of an item in
-- them was refused (ADDON_ACTION_FORBIDDEN UseContainerItem, ContainerFrame.lua:1609).
--
-- What Retail does give AddOn code is the stick's directions as key presses (CVar GamePadStickAxisButtons, already on
-- for the class radial, Glue/Radial.lua) -- and a key press may click a button securely. So while the radial is open,
-- the four stick directions are bound to a secure button whose target is the highlighted entry's own Blizzard button
-- (its micro button, the backpack button, the clock ...), kept current as the highlight moves. Letting go of the stick
-- (any direction's key-up with the stick back under 0.8; landmine 229: a diagonal delivers only one key-up) clicks
-- that button through SecureTemplates (SECURE_ACTIONS.click / macro), so the window is opened by Blizzard's own click
-- handler, as a mouse click on the micro menu would. The radial's own trigger for those entries does nothing but close
-- the radial. Same gesture as Forever; only the code path differs.
local _, NS = ...
-- luacheck: globals VUIGP_GamepadRadial MainMenuBarBackpackButton GameTimeFrame TimeManagerClockButton
-- luacheck: globals QuickJoinToastButton IsBagOpen

local header = NS.pressHeader
if not header then return end
local mods = NS.pressMods
local KEYS = { "PADRSTICKUP", "PADRSTICKRIGHT", "PADRSTICKDOWN", "PADRSTICKLEFT" }

local pick = CreateFrame("Button", "VUIGP_MenuPick", header, "SecureActionButtonTemplate")
pick:RegisterForClicks("AnyDown", "AnyUp")
pick:SetAttribute("useOnKeyDown", false)
header:WrapScript(pick, "OnClick", [[
    if down or owner:GetAttribute("menuopen") ~= 1 then return false end
    local state = GetGamePadState()
    local stick = state and state.sticks and state.sticks[owner:GetAttribute("rstick") or 2]
    if stick and stick.len and stick.len >= 0.8 then return false end
    owner:SetAttribute("menuopen", 0)
    if not self:GetAttribute("type") then return false end
    return "LeftButton"
]])

local bindOwner = CreateFrame("Frame")

-- Entry key (Forever's segmentOptions name) -> what the secure button does. A frame is clicked; a string is a macro.
local function SecureTarget(key, handler)
    if key == "bags" then
        -- The backpack and the reagent bag, as Blizzard's bag bar buttons toggle them (owner 2026-12-16: the
        -- backpack button alone left the reagent bag shut). Both follow the backpack: open both, or close what is open.
        local reagent = _G.CharacterReagentBag0Slot
        local hasReagent = reagent and (C_Container.GetContainerNumSlots(Enum.BagIndex.ReagentBag) or 0) > 0
        local packOpen = IsBagOpen(Enum.BagIndex.Backpack)
        local text = "/click MainMenuBarBackpackButton"
        if hasReagent and IsBagOpen(Enum.BagIndex.ReagentBag) == packOpen then
            text = text .. "\n/click CharacterReagentBag0Slot"
        end
        return text
    end
    if key == "character" then
        local text = "/click CharacterMicroButton"
        if not IsBagOpen(Enum.BagIndex.Backpack) then text = text .. "\n/click MainMenuBarBackpackButton" end
        return text
    end
    if key == "calendar" then return GameTimeFrame end
    if key == "time" then return TimeManagerClockButton end
    if key == "social" then return QuickJoinToastButton end
    if handler and handler.button and handler.button.IsObjectType and handler.button:IsObjectType("Button") then
        return handler.button
    end
end

local keyOf = {}            -- handler -> its key, filled on first open
local secureKeys = {}       -- handlers whose Lua action we replaced
local function Prepare(radial)
    local options = radial.segmentOptions
    if not options or next(keyOf) then return end
    for key, handler in pairs(options) do
        if type(handler) == "table" then
            keyOf[handler] = key
            if SecureTarget(key, handler) and key ~= "store" then
                secureKeys[handler] = true
                -- Trigger still runs (it closes the radial and refreshes the icon); the window comes from the
                -- secure click. IsEnabled needs an action to exist (GamepadRadial.lua BasicSegmentHandler).
                handler.action = function() end
            end
        end
    end
end

local function SetTarget(handler)
    if InCombatLockdown() then return end
    local target = handler and secureKeys[handler] and SecureTarget(keyOf[handler], handler)
    if type(target) == "string" then
        pick:SetAttribute("type", "macro")
        pick:SetAttribute("macrotext", target)
        pick:SetAttribute("clickbutton", nil)
    elseif target then
        pick:SetAttribute("type", "click")
        pick:SetAttribute("clickbutton", target)
        pick:SetAttribute("macrotext", nil)
    else
        pick:SetAttribute("type", nil)
        pick:SetAttribute("clickbutton", nil)
        pick:SetAttribute("macrotext", nil)
    end
end

local hooked = false
local function Hook()
    local radial = VUIGP_GamepadRadial
    if hooked or not radial then return end
    hooked = true
    radial:HookScript("OnShow", function(self)
        if InCombatLockdown() then return end
        Prepare(self)
        SetTarget(nil)
        for _, m in ipairs(mods) do
            for _, k in ipairs(KEYS) do SetOverrideBindingClick(bindOwner, true, m .. k, "VUIGP_MenuPick") end
        end
        header:SetAttribute("menuopen", 1)
    end)
    radial:HookScript("OnHide", function()
        if InCombatLockdown() then return end
        ClearOverrideBindings(bindOwner)
        header:SetAttribute("menuopen", 0)
        SetTarget(nil)
    end)
    hooksecurefunc(radial, "BeginSelection", function(self, index)
        local segment = self.SegmentList and self.SegmentList[index]
        SetTarget(segment and segment.handler)
    end)
end

-- A radial hidden during combat leaves its stick bindings until combat ends.
local cleanup = CreateFrame("Frame")
cleanup:RegisterEvent("PLAYER_REGEN_ENABLED")
cleanup:SetScript("OnEvent", function()
    if VUIGP_GamepadRadial and not VUIGP_GamepadRadial:IsShown() then
        ClearOverrideBindings(bindOwner)
        header:SetAttribute("menuopen", 0)
    end
end)

function NS.SetMenuRadialPath(on)
    if on then Hook() end
end
