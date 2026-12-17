-- Button prompts in Retail's art, and Forever's prompt footer under the window the navigator is on.
--
-- Glyphs. The ported prompts draw Forever's glyph files (Art/), which are grey; Retail's own glyphs for the same
-- buttons are bronze-ringed (owner 2026-12-16: "Retail tint, not the Forever tint"). Retail's atlas table, live
-- 12.1.7.71423 (wago.tools UiTextureAtlasMember), has the Xbox set only as the "-flat" variant (same names and
-- coordinates as Forever's, its own file 8281847) and a PlayStation set of its own, gamepad-ps-32x-* (file 6238483;
-- Forever's gamepad-ps-* names do not exist in Retail). So every glyph the prompts ask for is turned into Retail's
-- name for that button where Retail has one: Xbox -> its -flat name drawn from Retail's file (our Forever copies of
-- those names are dropped from NS.ATLAS), PlayStation -> gamepad-ps-32x-<button> (one image for every state).
-- Sets Retail has no art for (Switch) keep Forever's.
--
-- Footer. Forever's windows show a prompt legend under them while a controller drives them (PromptedBindingFooter,
-- legend TOPLEFT on the window's BOTTOMLEFT, PromptedBindingFooter.lua ApplyInputLegendAttachment): A select first,
-- context actions, B back last (KEYS_IN_SORT_ORDER). Retail never builds those footers (Nav.lua header), so this
-- builds the same legend (VUIGP_InputPromptLegends, the ported InputLegendPromptGroup) from display-only prompts
-- that describe what our navigator's keys do (Press.lua apply: A left click, X right click, B Escape). Display only:
-- no binding is created. Window switching is not repeated here (Forever shows it in the hint box's L2/R2 group);
-- the tabs L1 / R1 page get Forever's L1 / R1 glyphs at their ends.
local _, NS = ...
-- luacheck: globals VUIGP_InputIconTextureSetUtility VUIGP_InputDeviceIconSetManager VUIGP_InputPromptLegends
-- luacheck: globals GAMEPAD_FACE_BOTTOM GAMEPAD_FACE_LEFT GAMEPAD_FACE_RIGHT ACTION_LABEL_SELECT FRAME_ACTION_BACK
-- luacheck: globals RETURN_TO_GAME CONTEXT_ACTION_LABEL_USE CONTEXT_ACTION_LABEL_EQUIP CONTEXT_ACTION_LABEL_SELL
-- luacheck: globals CONTEXT_ACTION_LABEL_BUY GameMenuFrame MerchantFrame FRAME_ACTION_CLOSE
-- luacheck: globals GAMEPAD_PROMPT_DIVIDER_SLASH

-- Glyphs ------------------------------------------------------------------------------------------------------------

local PS = {    -- Forever's PlayStation button part -> Retail's gamepad-ps-32x-<part>
    buttoncrox = "x", buttoncircle = "circle", buttonsquare = "square", buttontriangle = "triangle",
    triggerl1 = "l1", triggerr1 = "r1", triggerl2 = "l2", triggerr2 = "r2",
    dpadall = "dpad", dpadleftright = "dpad", dpadupdown = "dpad", dpadup = "dpad-up", dpaddown = "dpad-down",
    dpadleft = "dpad-left", dpadright = "dpad-right", stickl = "lstick", stickr = "rstick", stickl3 = "l3",
    stickr3 = "r3", menu = "options", touchpad = "touchpad",
}

local function Exists(name) return C_Texture.GetAtlasInfo(name) ~= nil end

local retailName = {}
local function Retail(name)
    if type(name) ~= "string" then return name end
    local cached = retailName[name]
    if cached ~= nil then return cached or name end
    local out
    if name:find("^gamepad%-xbox1%-") then
        out = name:find("%-flat%-") and name or name:gsub("%-(%a+)$", "-flat-%1")
    elseif name:find("^gamepad%-ps%-") then
        local part = name:gsub("^gamepad%-ps%-", ""):gsub("%-%a+$", ""):gsub("%-flat$", "")
        out = PS[part] and ("gamepad-ps-32x-" .. PS[part])
    end
    if out and not Exists(out) then out = nil end
    retailName[name] = out or false
    return out or name
end

for name in pairs(NS.ATLAS) do
    if name:find("^gamepad%-xbox1%-.+%-flat%-") and Exists(name) then NS.ATLAS[name] = nil end
end
-- The legend's background is Retail's too: same art and coordinates as Forever's (atlas 3022, file 6227249), and
-- Retail's own SetAtlas keeps the atlas's nine-slice margins, which our file + coordinates copy loses -- the strip's
-- rounded ends were stretched into tapers on a wide legend (owner 2026-12-16, bag footer).
for _, name in ipairs({ "gamepad-footer-slot-bg", "gamepad-footer-slot-frameneutral",
    "gamepad-footer-slot-frameenabled", "gamepad-footer-slot-framefocused", "gamepad-glues-footer-bga" }) do
    if Exists(name) then NS.ATLAS[name] = nil end
end

local util = VUIGP_InputIconTextureSetUtility
if util and util.GetActiveInputIconButtonTextures then
    local original = util.GetActiveInputIconButtonTextures
    util.GetActiveInputIconButtonTextures = function(buttonKey, variant)
        local textures = original(buttonKey, variant)
        if type(textures) ~= "table" then return textures end
        local out = {}
        for state, name in pairs(textures) do out[state] = Retail(name) end
        return out
    end
    -- Prompts built before this file loaded (XML OnLoad) redraw on the manager's own update event.
    if VUIGP_InputDeviceIconSetManager and VUIGP_InputDeviceIconSetManager.TriggerEvent then
        VUIGP_InputDeviceIconSetManager:TriggerEvent("ACTIVE_INPUT_DEVICE_ICON_SET_UPDATED")
    end
end

-- Footer ------------------------------------------------------------------------------------------------------------

local function Prompt(key, label)
    return {
        GetInputIconTemplate = function() return VUIGP_InputPromptLegends.PromptTemplates.StandardOneIcon end,
        GetDisplayKeys = function() return { key } end,
        GetFooterBindingLabel = function() return label end,
        IsFooterConditionMet = function() return true end,
        IsFooterHoldPrompt = function() return false end,
    }
end

-- X is a right click (Nav.lua proxy). What that does on the buttons whose right click Blizzard defines, in
-- Forever's words for them (CONTEXT_ACTION_LABEL_*, Retail GlobalStrings).
local function RightClickLabel(b)
    if not b then return end
    local bag = b.GetBagID and b:GetBagID()
    if type(bag) == "number" then
        local info = C_Container.GetContainerItemInfo(bag, b:GetID())
        if not (info and info.itemID) then return end
        if MerchantFrame and MerchantFrame:IsShown() then return CONTEXT_ACTION_LABEL_SELL end
        if C_Item.IsEquippableItem(info.itemID) then return CONTEXT_ACTION_LABEL_EQUIP end
        if C_Item.GetItemSpell(info.itemID) then return CONTEXT_ACTION_LABEL_USE end
        return
    end
    local name = b:GetName() or ""
    if name:match("^MerchantItem%d+ItemButton$") then return CONTEXT_ACTION_LABEL_BUY end
end

-- B is Escape (Press.lua apply), which closes the window. Forever's word for it per window: Close on the bags
-- (ContainerFrame.lua:3542 footer), the character sheet (CharacterFrame.lua:626-636) and the talents / spellbook
-- (PlayerSpellsFrame.lua:1100); Return to Game on the Game Menu (GameMenuFrame.lua:313); Back elsewhere
-- (AddStandardBackPrompt's default, PromptedBindingFooter.lua:116-120).
local function BackLabel(window)
    if window == GameMenuFrame then return RETURN_TO_GAME end
    local name = window:GetName() or ""
    if name == "CharacterFrame" or name == "PlayerSpellsFrame" or name:match("^ContainerFrame") then
        return FRAME_ACTION_CLOSE
    end
    return FRAME_ACTION_BACK
end

-- Forever's order, left to right: A, X, Y, ..., B last (PromptedBindingFooter.lua:17 KEYS_IN_SORT_ORDER). The legend
-- lays prompts out in the order their frames were made (InputLegendPromptGroup promptFramesAddOrder), so the frames
-- are made in that order once, before any are shown (as PromptedBindingFooter RefreshInputLegend does).
local ORDER = { "GAMEPAD_FACE_BOTTOM", "GAMEPAD_FACE_LEFT", "GAMEPAD_FACE_TOP", "GAMEPAD_FACE_RIGHT" }

local legend
local shownKey
local indicators = {}

local function Hide()
    if legend then legend:Hide() end
    for _, f in pairs(indicators) do f:Hide() end
    shownKey = nil
end

-- Tabs the window's top row or column does not own: Retail's PanelTabs hang under the window from its left side.
-- Owner 2026-12-16: the legend goes under the window as in Forever, on the side away from bottom tabs.
local function BottomTabs(window, tabs)
    if not tabs or #tabs < 2 or tabs.vertical then return end
    local bottom = window:GetBottom()
    local first = tabs[1].button
    local top = first and first:GetTop()
    if bottom and top and top <= bottom + 8 then return tabs end
end

-- L1 / R1 glyphs at the two ends of the tabs the shoulders page (Forever: TabIndicators, L1 before the first tab and
-- R1 after the last; above / below for a column of side tabs, left / right for a row).
local function ShowIndicators(window, tabs)
    for _, f in pairs(indicators) do f:Hide() end
    if not tabs or #tabs < 2 then return end
    for side, key in pairs({ L = "GAMEPAD_SHOULDER_LEFT", R = "GAMEPAD_SHOULDER_RIGHT" }) do
        local f = indicators[side]
        if not f then
            f = CreateFrame("Frame", nil, UIParent, "VUIGP_InputPromptOneIconTemplate")
            f:SetPromptInputIconKey(1, _G[key])
            indicators[side] = f
        end
        f:SetParent(window)
        f:SetFrameStrata(window:GetFrameStrata())
        f:SetFrameLevel(window:GetFrameLevel() + 20)
        f:ClearAllPoints()
        local tab = side == "L" and tabs[1].button or tabs[#tabs].button
        if tabs.vertical then
            if side == "L" then f:SetPoint("BOTTOM", tab, "TOP", 0, 4) else f:SetPoint("TOP", tab, "BOTTOM", 0, -4) end
        else
            if side == "L" then f:SetPoint("RIGHT", tab, "LEFT", -2, 0) else f:SetPoint("LEFT", tab, "RIGHT", 2, 0) end
        end
        f:Show()
    end
end

-- Called by Nav.lua each look (0.1 s, out of combat) with the window it drives, the highlighted button and the tabs
-- L1 / R1 page (nil when they page none).
function NS.RefreshNavFooter(window, button, tabs)
    if not window or InCombatLockdown() or (window:GetName() or ""):match("^StaticPopup%d$") then
        Hide()
        return
    end
    local back = BackLabel(window)
    local x = RightClickLabel(button)
    local low = BottomTabs(window, tabs)
    local tabKey = tabs and (#tabs .. tostring(tabs[1].button) .. tostring(tabs.vertical)) or ""
    local key = tostring(window) .. "|" .. (x or "") .. "|" .. back .. "|" .. tabKey
    if key == shownKey and legend and legend:IsShown() then return end
    if not legend then
        legend = VUIGP_InputPromptLegends.CreateInputLegend(UIParent, "VUIGP_NavFooterLegend", false)
        for _, k in ipairs(ORDER) do
            legend:GetOrCreatePromptFrameUsingTemplateAndInputs("StandardOneIcon", { _G[k] },
                GAMEPAD_PROMPT_DIVIDER_SLASH)
        end
    end
    local prompts = { Prompt(GAMEPAD_FACE_BOTTOM, ACTION_LABEL_SELECT) }
    if x then prompts[#prompts + 1] = Prompt(GAMEPAD_FACE_LEFT, x) end
    prompts[#prompts + 1] = Prompt(GAMEPAD_FACE_RIGHT, back)
    legend:SetParent(window)
    legend:SetFrameStrata(window:GetFrameStrata())
    legend:SetFrameLevel(window:GetFrameLevel() + 20)
    legend:RefreshWithPromptedBindings(prompts)
    legend:ClearAllPoints()
    if low then
        -- Right of the tabs; below them if the window is too narrow for both.
        local tabsRight = low[#low].button:GetRight() or 0
        local width = legend:GetWidth() or 0
        local right = window:GetRight() or 0
        if right - width >= tabsRight + 30 then     -- room for the R1 glyph after the last tab
            legend:SetPoint("TOPRIGHT", window, "BOTTOMRIGHT", 0, 0)
        else
            local drop = (window:GetBottom() or 0) - (low[1].button:GetBottom() or 0)
            legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 0, -drop)
        end
    else
        legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 0, 0)
    end
    legend:Show()
    ShowIndicators(window, tabs)
    shownKey = key
end
