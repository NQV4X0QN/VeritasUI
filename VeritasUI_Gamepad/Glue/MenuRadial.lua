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
local VUI = _G.VeritasUI
-- luacheck: globals VUIGP_GamepadRadial MainMenuBarBackpackButton GameTimeFrame TimeManagerClockButton
-- luacheck: globals QuickJoinToastButton IsBagOpen BINDING_NAME_TOGGLEHOUSINGDASHBOARD ADVENTURE_JOURNAL ACHIEVEMENTS
-- luacheck: globals FCFDock_GetSelectedWindow GENERAL_CHAT_DOCK

-- Radial icons for the entries Forever has no art for (Housing, Achievements) or whose art Retail draws wrong (PvP:
-- a black corner through Retail's Crosshair_PVP_128, owner 2026-12-16). Retail's own Housing / Achievements art
-- did not match the radial's painted icons (owner 2026-12-16), so Art/radial-retail.tga holds icons painted for
-- the radial in its style at the owner's request (Gemini 4 Neon art direction from Forever's 16 radial icons, image
-- model render, keyed and cut to ~124 px like Forever's 128 px icons): up, down (80% brightness) and disabled
-- (grey). Drawn through NS.ATLAS, the same path as Forever's radial icons (Atlas.lua). Each sits centred in a
-- 160 px cell. Owner 2026-12-16: Achievements and PvP looked a touch large -- both fill their square, where
-- Forever's square icons draw about 51-53 px of the radial's 57 (bags 52x53, talents 51x52, measured from
-- Art/8260962 alpha), so those two are cut 139 px around their 124 px art (drawn ~51 px).
do
    local A = NS.ATLAS
    local function cut(x, y, w, h) return { "radial-retail.tga", w, h, x / 512, (x + w) / 512, y / 512, (y + h) / 512,
        false, false } end
    A["vuigp-radial-housing"] = cut(18, 20, 124, 120)
    A["vuigp-radial-housing-down"] = cut(178, 20, 124, 120)
    A["vuigp-radial-housing-disabled"] = cut(338, 20, 124, 120)
    A["vuigp-radial-achievements"] = cut(11, 171, 139, 139)
    A["vuigp-radial-achievements-down"] = cut(171, 171, 139, 139)
    A["vuigp-radial-achievements-disabled"] = cut(331, 171, 139, 139)
    A["vuigp-radial-pvp"] = cut(11, 331, 139, 139)
    A["vuigp-radial-pvp-down"] = cut(171, 331, 139, 139)
    A["vuigp-radial-pvp-disabled"] = cut(331, 331, 139, 139)
    -- Forever's AddOn button art (ui-hud-minimap-addon-indicator, Camelot AddonCompartment.lua:6; Retail has no such
    -- atlas -- owner 2026-12-17: Lua error on 4bfb721): its 2x member ui-hud-minimap-addon-indicator-c60-2x, 46 x 44
    -- px at 911, 509 of file 8026708 (wowf UiTextureAtlasMember 43743 / UiTextureAtlas 3945), copied unchanged into
    -- Art/radial-addons.tga; drawn 23 x 22, the atlas size.
    A["vuigp-radial-addons"] = { "radial-addons.tga", 23, 22, 0, 46 / 64, 0, 44 / 64, false, false }
end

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
    if self:GetAttribute("gamemenu") == 1 then
        owner:GetFrameRef("gamemenu"):Show()
        return false
    end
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
    -- Forever's PvP entry toggles the PvP flag (C_PvP.TogglePVP), which the game refuses to AddOn code (owner
    -- 2026-12-16: blocked popup). Blizzard's own /pvp command does the same, from the secure macro.
    if key == "pvp" then return "/pvp" end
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
                -- The action runs before the radial hides (ProcessInput: Trigger, then Hide), so the bars are held
                -- before its binding set comes off and stay small while the window opens (Glue/Nav.lua). /pvp
                -- opens no window.
                if key == "pvp" then
                    handler.action = function() end
                else
                    handler.action = function() if NS.NavHoldBarsFor then NS.NavHoldBarsFor(0.5) end end
                end
            end
        end
    end
end

-- The game menu: its micro button only opens it under the mouse (MainMenuBarMicroButtons.lua:2132-2133
-- IsMouseOver), so a click does nothing (owner 2026-12-16), and no Blizzard button or key-up opens it otherwise.
-- The handler shows GameMenuFrame itself through a frame handle, from secure code (unmeasured: shown without the
-- UI panel manager's ShowUIPanel).
if _G.GameMenuFrame then header:SetFrameRef("gamemenu", _G.GameMenuFrame) end

local function SetTarget(handler)
    if InCombatLockdown() then return end
    pick:SetAttribute("gamemenu", handler and keyOf[handler] == "menu" and 1 or nil)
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
        -- TEMPORARY (test branch): who closes the radial (owner 2026-12-16: Menu does nothing on d4f39db).
        print("|cff33ff99[Gamepad TEST]|r radial hidden by: " .. (debugstack(2, 4, 0) or "?"):gsub("\n", " / "))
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

-- Retail windows Forever's radial lacks (owner 2026-12-16): Housing Dashboard in place of Legacy (Forever-only,
-- LegacyMicroButton), and Adventure Guide and Achievements on the right page, so the micro menu can go. Built with
-- the radial's own micro-button handler class, taken from an existing entry (the class is local to the port).
-- Forever has art for the Adventure Guide only; Housing, Achievements and PvP use Art/radial-retail.tga (top of file).
local added = false
local function AddEntries()
    local radial = VUIGP_GamepadRadial
    local options = radial and radial.segmentOptions
    local pages = radial and radial.mainMenuPages
    local sample = options and options.collections
    local class = sample and getmetatable(sample) and getmetatable(sample).__index
    if added or not (class and class.Create and pages) then return end
    added = true
    local function shown(f) return f and f:IsShown() end
    if _G.HousingMicroButton then
        options.housing = class.Create(_G.HousingMicroButton, { label = BINDING_NAME_TOGGLEHOUSINGDASHBOARD,
            isOpen = function() return shown(_G.HousingDashboardFrame) end,
            icons = { up = "vuigp-radial-housing", down = "vuigp-radial-housing-down",
                disabled = "vuigp-radial-housing-disabled" } })
    end
    if _G.EJMicroButton then
        options.adventure = class.Create(_G.EJMicroButton, { label = ADVENTURE_JOURNAL,
            isOpen = function() return shown(_G.EncounterJournal) end,
            icons = { up = "gamepad-radial-icon-adventureguide-up", down = "gamepad-radial-icon-adventureguide-down",
                disabled = "gamepad-radial-icon-adventureguide-disabled" } })
    end
    if _G.AchievementMicroButton then
        options.achievements = class.Create(_G.AchievementMicroButton, { label = ACHIEVEMENTS,
            isOpen = function() return shown(_G.AchievementFrame) end,
            icons = { up = "vuigp-radial-achievements", down = "vuigp-radial-achievements-down",
                disabled = "vuigp-radial-achievements-disabled" } })
    end
    if options.pvp then
        options.pvp.icons = { up = "vuigp-radial-pvp", down = "vuigp-radial-pvp-down",
            disabled = "vuigp-radial-pvp-disabled" }
    end
    -- Chat: Forever gives the selected chat window gamepad focus (SetGamepadFocus), which puts the cursor in its
    -- edit box. Retail's SetGamepadFocus does nothing unless the gamepad UI is on (FloatingChatFrame.lua:137-140),
    -- so the entry did nothing (owner 2026-12-16). Open that window's edit box directly, as Retail's own Open Chat
    -- key does (ChatFrameUtil.OpenChat, ChatFrameUtil.lua:448).
    if options.chat and ChatFrameUtil and ChatFrameUtil.OpenChat then
        options.chat.action = function()
            local frame = FCFDock_GetSelectedWindow and FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK)
            ChatFrameUtil.OpenChat("", frame and frame:IsShown() and frame or nil)
        end
    end
    for _, page in ipairs(pages) do
        for i = 1, 8 do
            if page.buttons[i] == "legacy" then page.buttons[i] = options.housing and "housing" or nil end
        end
    end
    local right = pages[3] and pages[3].buttons
    if right then
        -- Achievements at the top, Adventure Guide top-left (owner 2026-12-16).
        if options.achievements and right[3] == nil then right[3] = "achievements" end
        if options.adventure and right[4] == nil then right[4] = "adventure" end
    end
    -- AddOns, where Forever's VeritasUI puts it (QualityOfLife Trainer.lua: right page, slot 7; Forever's AddOn
    -- button art (vuigp-radial-addons, top of file) at its own size with the AddOn count on it, label ADDONS). It
    -- opens VeritasUI's list of that button's entries (Lib VUI.OpenAddOnsList), as Forever's does: Blizzard's menu
    -- opens only on a mouse press (AddonCompartment.xml OnMouseDown). Our own Lua here: Retail's radial is
    -- VeritasUI_Gamepad's port.
    local basic = options.bags and getmetatable(options.bags) and getmetatable(options.bags).__index
    if right and right[7] == nil and basic and basic.Create and VUI.OpenAddOnsList and _G.AddonCompartmentFrame then
        local function count() return VUI.AddOnsCompartmentEntries and #VUI.AddOnsCompartmentEntries() or 0 end
        local addons = basic.Create({ label = _G.ADDONS or "AddOns",
            action = function()
                if NS.NavHoldBarsFor then NS.NavHoldBarsFor(0.5) end
                VUI.OpenAddOnsList()
            end,
            isEnabled = function() return not InCombatLockdown() and count() > 0 end,
            disabledMsg = function() return InCombatLockdown() and (_G.ERR_NOT_IN_COMBAT or nil) or nil end,
            icons = { up = "vuigp-radial-addons" } })
        -- Forever's look (Trainer.lua BuildRadialUI): the atlas at its own size, not scaled up to the radial's 57,
        -- and the count on it in GameFontHighlight.
        local update = basic.UpdateIcon
        function addons:UpdateIcon()
            update(self)
            local seg = self.segment
            if not seg then return end
            seg.SegmentIcon:SetScale(1)
            seg.SegmentIcon:SetSize(23, 22)
            if not seg.vuiAddonCount then
                seg.vuiAddonCount = seg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                seg.vuiAddonCount:SetPoint("CENTER", seg.SegmentIcon, "CENTER", 0, 0)
            end
            seg.vuiAddonCount:SetText(count())
            seg.vuiAddonCount:Show()
        end
        local detach = basic.Detach
        function addons:Detach()
            if self.segment and self.segment.vuiAddonCount then self.segment.vuiAddonCount:Hide() end
            detach(self)
        end
        options.addons = addons
        right[7] = "addons"
    end
end

-- A one-word label wider than the segment's 80-unit label box (GamepadRadial.xml IconLabel, Size 80x40, no room to
-- wrap) is cut to "Achieveme..." (owner 2026-12-16) in every slot, since the box is the same in all of them. Such a
-- label gets a box as wide as the word, up to 110; every other label keeps Forever's 80.
local function FitLabel(label)
    label:SetWidth(80)
    local text = label:GetText()
    if text and not text:find(" ") then
        local need = label:GetUnboundedStringWidth() + 4
        if need > 80 then label:SetWidth(math.min(need, 110)) end
    end
end
local fitted = {}
local function FitLabels(radial)
    for _, segment in ipairs(radial.SegmentList or {}) do
        local label = segment.IconLabel
        if label and not fitted[label] then
            fitted[label] = true
            hooksecurefunc(label, "SetText", FitLabel)
            FitLabel(label)
        end
    end
end

function NS.SetMenuRadialPath(on)
    if on then
        AddEntries()
        Hook()
        local radial = VUIGP_GamepadRadial
        if radial and not fitted[radial] then
            fitted[radial] = true
            radial:HookScript("OnShow", FitLabels)     -- segments built later are caught on the next open
            FitLabels(radial)
        end
    end
end
