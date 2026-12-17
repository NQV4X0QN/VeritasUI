-- Button prompts in Retail's art, and Forever's prompt footer under the window the navigator is on.
--
-- Glyphs. The ported prompts draw Forever's glyph files (Art/), which are grey; Retail's own glyphs for the same
-- buttons are bronze-ringed (owner 2026-12-16: "Retail tint, not the Forever tint"). Retail's atlas table, live
-- 12.1.7.71423 (wago.tools UiTextureAtlasMember), has the Xbox set only as the "-flat" variant (same names and
-- coordinates as Forever's, its own file 8281847) and a PlayStation set of its own, gamepad-ps-32x-* (file 6238483;
-- Forever's gamepad-ps-* names do not exist in Retail). So every glyph the prompts ask for is turned into Retail's
-- name for that button where Retail has one: Xbox -> its -flat name drawn from Retail's file (our Forever copies of
-- those names are dropped from NS.ATLAS). PlayStation keeps Forever's own glyphs: Retail's gamepad-ps-32x-* (one
-- image for every state) has a bright white rim, and the owner (2026-12-16, beside a Forever R2) asked for Forever's
-- duller metal edge back. Sets Retail has no art for (Switch) keep Forever's too.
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
-- luacheck: globals GAMEPAD_PROMPT_DIVIDER_SLASH VUIGP_InputDeviceIconVariant
-- luacheck: globals GAMEPAD_MENU_LEFT GAMEPAD_TRIGGER_LEFT GAMEPAD_TRIGGER_RIGHT

-- Glyphs ------------------------------------------------------------------------------------------------------------

local function Exists(name) return C_Texture.GetAtlasInfo(name) ~= nil end

local retailName = {}
local function Retail(name)
    if type(name) ~= "string" then return name end
    local cached = retailName[name]
    if cached ~= nil then return cached or name end
    local out
    if name:find("^gamepad%-xbox1%-") then
        out = name:find("%-flat%-") and name or name:gsub("%-(%a+)$", "-flat-%1")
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
-- Owner 2026-12-16 (talents, character): the legend goes under those tabs, at the window's left -- beside them it
-- jumped as each tab resized the window, and on a wide window it sat far from the tabs being read.
local function BottomTabs(window, tabs)
    if not tabs or #tabs < 2 or tabs.vertical then return end
    local bottom = window:GetBottom()
    local first = tabs[1].button
    local top = first and first:GetTop()
    if bottom and top and top <= bottom + 8 then return tabs end
end

-- L1 / R1 glyphs at the two ends of the tabs the shoulders page (Forever: TabIndicators, L1 before the first tab and
-- R1 after the last; above / below for a column of side tabs, left / right for a row). At the first / last tab the
-- shoulder that cannot page further shows disabled (TabIndicators.lua UpdateTabIndicators -> SetDisabled), read from
-- tabs.prevOff / tabs.nextOff. A set with no disabled image of its own (the same name as normal; Retail's
-- gamepad-ps-32x-* was one) is greyed the way Retail's Xbox -flat-disabled is (grey, max 155 of 248).
local DISABLED = 5          -- InputIconTexture.lua InputIconTextureState.Disabled (file-local there)
local function DimIfNoArt(f, key)
    local set = VUIGP_InputIconTextureSetUtility.GetActiveInputIconButtonTextures(key,
        VUIGP_InputDeviceIconVariant.Standard)
    local same = type(set) == "table" and set[DISABLED] ~= nil and set[DISABLED] == set[1]
    for _, icon in ipairs(f.InputIcons or {}) do
        local tex = icon.textureStateTextures and icon.textureStateTextures[DISABLED]
        if tex then
            tex:SetDesaturated(same)
            if same then tex:SetVertexColor(0.62, 0.62, 0.62) else tex:SetVertexColor(1, 1, 1) end
        end
    end
end

local function ShowIndicators(window, tabs, store)
    store = store or indicators
    for _, f in pairs(store) do f:Hide() end
    if not tabs or #tabs < 2 then return end
    for side, key in pairs({ L = "GAMEPAD_SHOULDER_LEFT", R = "GAMEPAD_SHOULDER_RIGHT" }) do
        local f = store[side]
        if not f then
            f = CreateFrame("Frame", nil, UIParent, "VUIGP_InputPromptOneIconTemplate")
            f:SetPromptInputIconKey(1, _G[key])
            store[side] = f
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
        DimIfNoArt(f, _G[key])
        local off = (side == "L" and tabs.prevOff) or (side == "R" and tabs.nextOff)
        if off then f:SetDisabled() else f:SetPressable() end
        f:Show()
    end
end

-- Focus art (Forever: FocusEffects.lua + FrameControlsManager.lua RefreshJumpHints).
--   * The window the navigator holds gets Forever's focus glow: FocusEffects.lua FrameGlowTable, by the window's
--     layoutType (PortraitFrameTemplate(Minimizable) -> largeportrait, x -20 y 24 x1 14 y1 -14; HeldBagLayout ->
--     smallportrait, -20 17 14 -14; ButtonFrameTemplateNoPortrait -> plain, -10 14 14 -14; anything else none),
--     anchored to the window's NineSlice, texture scale 0.5. Retail's windows carry a FrameGlow child too, but
--     Retail's file 6227333 holds different art at those coordinates (a portrait frame with a grey header bar, owner
--     2026-12-16 screenshots; compared against our Forever copy, same FileDataID, different image), so the glow is
--     drawn here from Forever's file (Art/6227333). As nine pieces: Forever's slice margins are not in our data, so
--     the corners are kept whole (the portrait bulge measured in the art: rows / columns where the outline settles,
--     large 150, small 120, plain 48 px; 48 px right / bottom; the menu octagon 50 / 50) and the edges stretch.
--     Offsets: Forever's x / x1 (owner 2026-12-16: the sides fit); y / y1 moved in, because with Forever's the
--     outline stood clear of Retail's top and bottom edges (owner screenshots, ruler = the 37-unit item slots:
--     Character ~7 units above / ~6.5 below against ~1.3 at the sides; bags ~4 / ~4 against ~2).
--     Windows with no Forever layoutType: a portrait -> the large glow, else the plain one; Blizzard's menus get
--     Forever's MenuProxyTemplate glow (owner's Forever tracking-menu screenshot). Popups none (Forever's diamond
--     dialog glow is not built here).
--   * With the controller in the window, the window L2 goes to gets an L2 glyph and the one R2 goes to an R2 glyph,
--     centred on their bottom edge (FrameLeft/RightJumpHintTemplate: CENTER on BOTTOM, y 4, strata HIGH).
--   * With the controller given back to the game (Nav.lua focus toggle), the held window gets the toggle's glyph
--     there instead (FrameFocusJumpHintTemplate, GAMEPAD_MENU_LEFT) and no glow.
local GLOW = {
    PortraitFrameTemplate = { "gamepad-uiframemetal-largeportrait-focus", -20, 18, 14, -9, 150, 48 },
    PortraitFrameTemplateMinimizable = { "gamepad-uiframemetal-largeportrait-focus", -20, 18, 14, -9, 150, 48 },
    HeldBagLayout = { "gamepad-uiframemetal-smallportrait-focus", -20, 15, 14, -12, 120, 48 },
    ButtonFrameTemplateNoPortrait = { "gamepad-uiframemetal-focus", -10, 8, 14, -8, 48, 48 },
    MenuProxyTemplate = { "gamepad-menuproxy-focus-prototype", -18, 13, 17, -7, 50, 50 },
}
local GLOW_LEVEL = 50       -- above the window's own children; below its tabs (SharedUIPanelTemplates.lua:413-421)
local glowFrame, glowPieces
local function GlowLayout(w)
    if NS.navMenus and NS.navMenus[w] then return GLOW.MenuProxyTemplate end
    if (w:GetName() or ""):match("^StaticPopup%d$") then return end
    local lt = w.layoutType or (w.NineSlice and w.NineSlice.layoutType)
    if lt and GLOW[lt] then return GLOW[lt] end
    if w.PortraitContainer or w.portrait then return GLOW.PortraitFrameTemplate end
    return GLOW.ButtonFrameTemplateNoPortrait
end

local function ShowGlow(w, tabs)
    local spec = w and GlowLayout(w)
    local info = spec and NS.ATLAS[spec[1]]
    if not info then
        if glowFrame then glowFrame:Hide() end
        return
    end
    if not glowFrame then
        glowFrame = CreateFrame("Frame", nil, UIParent)
        glowPieces = {}
        for i = 1, 9 do glowPieces[i] = glowFrame:CreateTexture(nil, "BACKGROUND") end
    end
    local container = w.NineSlice or w
    glowFrame:SetParent(w)
    glowFrame:SetFrameStrata(w:GetFrameStrata())
    local level = w:GetFrameLevel() + GLOW_LEVEL
    for _, t in ipairs(tabs or {}) do
        local b = t.button
        if b:GetFrameStrata() == w:GetFrameStrata() then level = math.min(level, b:GetFrameLevel() - 1) end
    end
    glowFrame:SetFrameLevel(math.max(level, 0))
    if glowFrame.vuiFor == w and glowFrame:IsShown() then return end
    glowFrame.vuiFor = w
    glowFrame:ClearAllPoints()
    glowFrame:SetPoint("TOPLEFT", container, "TOPLEFT", spec[2], spec[3])
    glowFrame:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", spec[4], spec[5])
    -- Nine pieces from the art (pixels), drawn at half size (the texture's scale 0.5).
    local file, aw, ah, l, r, t, b = info[1], info[2], info[3], info[4], info[5], info[6], info[7]
    local cut, edge = spec[6], spec[7]
    local xs = { 0, cut, aw - edge, aw }
    local ys = { 0, cut, ah - edge, ah }
    -- Piece boundaries on the frame: { side, offset } (half the art's pixels).
    local X = { { "LEFT", 0 }, { "LEFT", cut / 2 }, { "RIGHT", -edge / 2 }, { "RIGHT", 0 } }
    local Y = { { "TOP", 0 }, { "TOP", -cut / 2 }, { "BOTTOM", edge / 2 }, { "BOTTOM", 0 } }
    local n = 0
    for row = 1, 3 do
        for col = 1, 3 do
            n = n + 1
            local p = glowPieces[n]
            p:SetTexture("Interface\\AddOns\\VeritasUI_Gamepad\\Art\\" .. file)
            p:SetTexCoord(l + (r - l) * xs[col] / aw, l + (r - l) * xs[col + 1] / aw,
                t + (b - t) * ys[row] / ah, t + (b - t) * ys[row + 1] / ah)
            p:ClearAllPoints()
            local x1, y1, x2, y2 = X[col], Y[row], X[col + 1], Y[row + 1]
            p:SetPoint("TOPLEFT", glowFrame, y1[1] .. x1[1], x1[2], y1[2])
            p:SetPoint("BOTTOMRIGHT", glowFrame, y2[1] .. x2[1], x2[2], y2[2])
        end
    end
    glowFrame:Show()
end

local hints = {}

local function Hint(name, key, w)
    local f = hints[name]
    if not f then
        f = CreateFrame("Frame", nil, UIParent, "VUIGP_InputPromptOneIconTemplate")
        f:SetPromptInputIconKey(1, key)
        hints[name] = f
    end
    f:SetParent(w)
    f:SetFrameStrata("HIGH")
    f:SetFrameLevel(w:GetFrameLevel() + 30)
    f:ClearAllPoints()
    f:SetPoint("CENTER", w, "BOTTOM", 0, 4)
    f:SetPressable()
    f:Show()
end

-- Called by Nav.lua each look: the windows L2 / R2 step through in order, the held one, whether the controller
-- is in it (false: given back to the game) and the held window's paged tabs. nil windows clears everything.
function NS.RefreshFocusArt(windows, held, inWindow, tabs)
    ShowGlow(inWindow and held or nil, tabs)
    for _, f in pairs(hints) do f:Hide() end
    if not (windows and held) then return end
    if not inWindow then
        Hint("focus", GAMEPAD_MENU_LEFT, held)
        return
    end
    for i, w in ipairs(windows) do
        if w == held then
            if windows[i - 1] then Hint("prev", GAMEPAD_TRIGGER_LEFT, windows[i - 1]) end
            if windows[i + 1] then Hint("next", GAMEPAD_TRIGGER_RIGHT, windows[i + 1]) end
        end
    end
end

-- The footer sits over the glow's edge (InputLegendPromptGroup.lua:71-74: one level above the glow).
local function AboveGlow(f, window)
    f:SetFrameLevel(window:GetFrameLevel() + GLOW_LEVEL + 1)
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
    local tabKey = tabs and (#tabs .. tostring(tabs[1].button) .. tostring(tabs.vertical)
        .. tostring(tabs.prevOff) .. tostring(tabs.nextOff)) or ""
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
    AboveGlow(legend, window)
    legend:RefreshWithPromptedBindings(prompts)
    legend:ClearAllPoints()
    if low then
        local lowest = window:GetBottom() or 0      -- the selected tab hangs lowest
        for _, t in ipairs(low) do lowest = math.min(lowest, t.button:GetBottom() or lowest) end
        legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 0, -((window:GetBottom() or 0) - lowest) - 2)
    else
        legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 0, 0)
    end
    legend:Show()
    ShowIndicators(window, tabs)
    shownKey = key
end

-- Chat ---------------------------------------------------------------------------------------------------------------
-- Forever's chat window with the controller (FloatingChatFrame.lua FocusGamepad / CreateFooter): text kept shown
-- (SetFading false; not FCF_FadeInChatFrame -- Blizzard's shared UIFrameFade from AddOn code, landmine 33), the
-- arrow on the edit box, a legend at the edit box's BOTTOMLEFT
-- with A Send (editBox:SendMessage), X Chat Channels (ToggleChannelFrame), Y Tab Settings (FCF_Tab_SetupMenu on the
-- window's tab) and B Back, and L1 / R1 paging the dock's tabs (FloatingChatFrameDockMixin SelectPrev/NextWindow ->
-- FCFDock_SelectWindow) with their glyphs at the tab row's ends. Owner 2026-12-16: nothing showed under Retail's
-- chat. Here it is shown while a chat edit box has the keyboard (the radial's Chat, or Enter).
-- Keys: the edit box holds the keyboard, so the bars' bindings do not run. Two listeners, whichever the game feeds
-- (unmeasured which): our own frame taking the pad's buttons (EnableGamePadButton, protected: out of combat), and the
-- edit box's own OnKeyDown (post-hook). Both are hardware presses, which sending a message needs.
-- luacheck: globals ChatFrameUtil GENERAL_CHAT_DOCK FCFDock_GetSelectedWindow FCFDock_SelectWindow ToggleChannelFrame
-- luacheck: globals FCF_Tab_SetupMenu FCFTab_GetChatTabByID CURRENT_CHAT_FRAME_ID ChannelFrame FrameUtil
-- luacheck: globals FrameUtilQuadrantEnum
-- luacheck: globals ACTION_LABEL_SEND ACTION_LABEL_CHAT_CHANNELS ACTION_LABEL_TAB_SETTINGS GAMEPAD_FACE_TOP

local chatLegend, chatIndicators, chatBox, chatFrameShown = nil, {}, nil, nil
NS.chatPadTrace = {}        -- TEMPORARY (test branch): which listener saw which key, VeritasUI_GamepadDB.chatPadTrace

local function DockFrames()
    local dock = GENERAL_CHAT_DOCK
    return dock and dock.DOCKED_CHAT_FRAMES or {}
end

local RefreshChatIndicators     -- below ChatTabs
local function StepTab(step)
    local frames = DockFrames()
    local selected = FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK)
    for i, f in ipairs(frames) do
        if f == selected and frames[i + step] then
            FCFDock_SelectWindow(GENERAL_CHAT_DOCK, frames[i + step])
            RefreshChatIndicators()
            return
        end
    end
end

local lastKey, lastAt
local function ChatKey(key, source)
    local box = chatBox
    if not (box and box:HasFocus()) then return end
    local now = GetTime()
    if key == lastKey and now == lastAt then return end     -- both listeners saw the same press
    lastKey, lastAt = key, now
    table.insert(NS.chatPadTrace, source .. " " .. key)
    if #NS.chatPadTrace > 40 then table.remove(NS.chatPadTrace, 1) end
    local db = _G.VeritasUI_GamepadDB
    if db then db.chatPadTrace = NS.chatPadTrace end
    if key == "PAD1" then
        box:SendMessage()
    elseif key == "PAD2" then
        box:ClearChat()
    elseif key == "PAD3" then
        if ChannelFrame and not ChannelFrame:IsShown() and ChannelFrame.SetShouldReturnToChat then
            ChannelFrame:SetShouldReturnToChat(true)
        end
        ToggleChannelFrame()
    elseif key == "PAD4" then
        local frame = box.chatFrame
        local tab = frame and FCFTab_GetChatTabByID(frame:GetID())
        if tab then
            CURRENT_CHAT_FRAME_ID = frame:GetID()
            local menu = FCF_Tab_SetupMenu(tab)
            -- Retail puts a context menu at the mouse cursor unless the gamepad UI is on; Forever's gamepad path
            -- puts it beside its owner, the side by the owner's screen quadrant (Menu.lua:2630-2643). Owner
            -- 2026-12-16: the tab menu opened mid-screen.
            if menu and menu.ClearAllPoints and FrameUtil and FrameUtil.GetScreenQuadrant then
                local q = FrameUtil.GetScreenQuadrant(tab)
                local Q = FrameUtilQuadrantEnum or {}
                menu:ClearAllPoints()
                if q == Q.BottomRight then
                    menu:SetPoint("BOTTOMRIGHT", tab, "BOTTOMLEFT")
                elseif q == Q.BottomLeft then
                    menu:SetPoint("BOTTOMLEFT", tab, "BOTTOMRIGHT")
                elseif q == Q.TopRight then
                    menu:SetPoint("TOPRIGHT", tab, "TOPLEFT")
                else
                    menu:SetPoint("TOPLEFT", tab, "TOPRIGHT")
                end
            end
        end
    elseif key == "PADLSHOULDER" then
        StepTab(-1)
    elseif key == "PADRSHOULDER" then
        StepTab(1)
    end
end

-- A frame with an OnGamePadButtonDown script takes every pad button, the bars' bindings included (owner 2026-12-16
-- on d4f39db: Menu and the rest did nothing, the script was set at load), so the script is set only while a chat box
-- has the keyboard and cleared with it -- as Forever's own takers do (ActionBarEditFrame.lua:323/327,
-- FlyoutRadial.lua:250/254).
local pad = CreateFrame("Frame", "VUIGP_ChatPad", UIParent)
local function PadKey(_, key) ChatKey(key, "pad") end
local hookedBoxes = {}

local function ChatTabs()
    local frames = DockFrames()
    if #frames < 2 then return end
    local tabs = {}
    for _, f in ipairs(frames) do
        -- Only tabs on show by the window (VeritasUI's Fade Chat Tabs keeps them out of sight otherwise; owner
        -- 2026-12-16: the L1 / R1 glyphs sat at the screen's top-left over hidden tabs).
        local tab = _G[f:GetName() .. "Tab"]
        if tab and tab:IsVisible() and tab:GetEffectiveAlpha() > 0.5 then tabs[#tabs + 1] = { button = tab } end
    end
    if #tabs > 1 then
        -- L1 / R1 step through the dock in order and stop at its ends (StepTab), so a shoulder greys there.
        local selected = FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK)
        tabs.vertical = false
        tabs.prevOff = frames[1] == selected
        tabs.nextOff = frames[#frames] == selected
        return tabs
    end
end

local chatIndicatorParent
RefreshChatIndicators = function()
    if chatIndicatorParent and not InCombatLockdown() then
        ShowIndicators(chatIndicatorParent, ChatTabs(), chatIndicators)
    end
end

local function ChatEnd()
    if chatLegend then chatLegend:Hide() end
    for _, f in pairs(chatIndicators) do f:Hide() end
    chatIndicatorParent = nil
    if chatFrameShown then
        chatFrameShown:SetFading(true)
        if chatFrameShown.ResetAllFadeTimes then chatFrameShown:ResetAllFadeTimes() end
        chatFrameShown = nil
    end
    if NS.NavPointAt then NS.NavPointAt(nil) end
    pad:SetScript("OnGamePadButtonDown", nil)
    if not InCombatLockdown() then pad:EnableGamePadButton(false) end
    chatBox = nil
end

-- A window or menu opened from chat (Chat Channels, Tab Settings) takes the controller, and chat gets it back when
-- that closes -- Forever's chat gives up gamepad focus to the frame it opens and takes it back on its close
-- (FloatingChatFrame.lua OpenGamepadTabMenu restoreGamepadFocusOnMenuClose; ChannelFrame SetShouldReturnToChat).
-- Owner 2026-12-16: B closed chat first and the opened window second. The edit box lets go of the keyboard (so the
-- navigator's B, Escape, closes that window) and is given it back, with its text, when the navigator has no window
-- other than the one open when chat began.
local suspended, windowAtStart

local chatWatch = CreateFrame("Frame")
local chatElapsed = 0
chatWatch:SetScript("OnUpdate", function(_, dt)
    chatElapsed = chatElapsed + dt
    if chatElapsed < 0.1 then return end
    chatElapsed = 0
    if suspended then
        if InCombatLockdown() then return end
        if NS.navWindow == windowAtStart then
            local s = suspended
            suspended = nil
            ChatFrameUtil.ActivateChat(s.box)
            if s.text and s.text ~= "" then s.box:SetText(s.text) end
        end
        return
    end
    if chatBox and NS.navWindow and NS.navWindow ~= windowAtStart and not InCombatLockdown() then
        local box = chatBox
        suspended = { box = box, text = box:GetText() }
        ChatEnd()
        box:ClearFocus()
        return
    end
    local box = ChatFrameUtil and ChatFrameUtil.GetActiveWindow and ChatFrameUtil.GetActiveWindow()
    if not (box and box:HasFocus()) or InCombatLockdown() then
        if chatBox then ChatEnd() end
        return
    end
    if box == chatBox then return end
    if chatBox then ChatEnd() end
    chatBox = box
    windowAtStart = NS.navWindow
    if not hookedBoxes[box] then
        hookedBoxes[box] = true
        box:HookScript("OnKeyDown", function(_, key) ChatKey(key, "edit") end)
    end
    pad:SetScript("OnGamePadButtonDown", PadKey)
    pad:EnableGamePadButton(true)
    local frame = box.chatFrame
    if frame then
        frame:SetFading(false)
        chatFrameShown = frame
    end
    if not chatLegend then
        chatLegend = VUIGP_InputPromptLegends.CreateInputLegend(UIParent, "VUIGP_ChatFooterLegend", false)
        for _, k in ipairs(ORDER) do
            chatLegend:GetOrCreatePromptFrameUsingTemplateAndInputs("StandardOneIcon", { _G[k] },
                GAMEPAD_PROMPT_DIVIDER_SLASH)
        end
    end
    chatLegend:SetFrameStrata("DIALOG")
    chatLegend:RefreshWithPromptedBindings({ Prompt(GAMEPAD_FACE_BOTTOM, ACTION_LABEL_SEND),
        Prompt(GAMEPAD_FACE_LEFT, ACTION_LABEL_CHAT_CHANNELS), Prompt(GAMEPAD_FACE_TOP, ACTION_LABEL_TAB_SETTINGS),
        Prompt(GAMEPAD_FACE_RIGHT, FRAME_ACTION_BACK) })
    chatLegend:ClearAllPoints()
    chatLegend:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, 0)
    chatLegend:Show()
    chatIndicatorParent = frame or box
    RefreshChatIndicators()
    if NS.NavPointAt then NS.NavPointAt(box) end
end)
chatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
chatWatch:SetScript("OnEvent", function()
    if chatBox then ChatEnd() end
    suspended = nil
end)
chatWatch:Hide()

function NS.SetChatPromptsPath(on)
    chatWatch:SetShown(on)
    if not on and chatBox then ChatEnd() end
end
