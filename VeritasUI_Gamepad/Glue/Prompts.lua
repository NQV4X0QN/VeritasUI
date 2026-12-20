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
-- luacheck: globals VUIGP_KEYS_IN_SORT_ORDER
-- luacheck: globals GAMEPAD_FACE_BOTTOM GAMEPAD_FACE_LEFT GAMEPAD_FACE_RIGHT ACTION_LABEL_SELECT FRAME_ACTION_BACK
-- luacheck: globals RETURN_TO_GAME CONTEXT_ACTION_LABEL_USE CONTEXT_ACTION_LABEL_EQUIP CONTEXT_ACTION_LABEL_SELL
-- luacheck: globals CONTEXT_ACTION_LABEL_BUY GameMenuFrame MerchantFrame FRAME_ACTION_CLOSE
-- luacheck: globals GAMEPAD_PROMPT_DIVIDER_SLASH VUIGP_InputDeviceIconVariant
-- luacheck: globals GAMEPAD_MENU_LEFT GAMEPAD_TRIGGER_LEFT GAMEPAD_TRIGGER_RIGHT
-- luacheck: globals SEARCH NARRATION_OBJECT_CLEAR_BUTTON BACK GAMEPAD_FACE_TOP CONTEXT_ACTION_LABEL_MORE_ACTIONS
-- luacheck: globals OKAY CANCEL GAMEPAD_DPAD_HORIZONTAL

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

local function Prompt(key, label, enabled, hold)
    return {
        GetInputIconTemplate = function() return VUIGP_InputPromptLegends.PromptTemplates.StandardOneIcon end,
        GetDisplayKeys = function() return { key } end,
        GetFooterBindingLabel = function() return label end,
        -- false shows it dimmed (InputLegendPromptGroup.lua:118 showEnabled), hold with the hold ring (:124).
        IsFooterConditionMet = function() return enabled ~= false end,
        IsFooterHoldPrompt = function() return hold or false end,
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

-- Forever's order, left to right: A, X, Y, D-pad, ..., B last -- Forever's own KEYS_IN_SORT_ORDER table
-- (PromptedBindingFooter.lua:16-42), exported by the port (port_forever.py PATCHES), never re-typed here. The legend
-- lays prompts out in the order their frames were made (InputLegendPromptGroup promptFramesAddOrder), so the frames
-- are made in that order once, before any are shown (as PromptedBindingFooter RefreshInputLegend does). One shared
-- legend serves every window, so a frame is made for every key in the table, not only the keys one footer uses.
local function MakePromptFrames(legend)
    for _, key in ipairs(VUIGP_KEYS_IN_SORT_ORDER) do
        legend:GetOrCreatePromptFrameUsingTemplateAndInputs("StandardOneIcon", { key }, GAMEPAD_PROMPT_DIVIDER_SLASH)
    end
end
-- Forever's FRAME_ACTION_AMOUNT (Forever GlobalStrings enUS); Retail has no such string.
local AMOUNT_LABEL = _G.FRAME_ACTION_AMOUNT or "Amount"
-- Forever's CONTEXT_ACTION_LABEL_CREATE_ALL (Forever GlobalStrings enUS); Retail has no such string.
local CREATE_ALL_LABEL = _G.CONTEXT_ACTION_LABEL_CREATE_ALL or "Hold to Create All"

local legend
local shownKey
local indicators = {}
_G.VUIGP_NavProbeIndicators = indicators   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)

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
        f:SetFrameLevel(math.max(window:GetFrameLevel() + 50, 505) + 1)     -- over the focus glow (GlowLevel)
        f:ClearAllPoints()
        local tab = side == "L" and tabs[1].button or tabs[#tabs].button
        if tabs.chat then
            -- Forever's chat dock hints: 19 x 19, bottoms on the tabs' bottoms, 1 unit from them
            -- (FloatingChatFrame.xml LeftTabHint / RightTabHint; FCFDock_UpdateTabs :2352, :2419). Owner 2026-12-18:
            -- centred on the tabs they sat higher than Forever's.
            f:SetSize(19, 19)
            if f.InputIcons and f.InputIcons[1] then f.InputIcons[1]:SetSize(19, 19) end
            if side == "L" then f:SetPoint("BOTTOMRIGHT", tab, "BOTTOMLEFT", -1, 0)
            else f:SetPoint("BOTTOMLEFT", tab, "BOTTOMRIGHT", 1, 0) end
        elseif tabs.vertical then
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
--   * The window the navigator holds gets Forever's focus glow (FocusEffects.lua FrameGlowMixin). Retail's windows
--     carry a FrameGlow child too, but Retail's file 6227333 holds different art at Forever's coordinates (a portrait
--     frame with a grey header bar; same FileDataID, different image), so the glow is drawn here from Forever's file
--     (Art/6227333), fitted to each window's own geometry rather than Forever's fixed table (owner 2026-12-16:
--     Retail's frame edges are thinner, its portraits larger, so Forever's offsets left gaps and missed the
--     portrait). Measured on the owner's screenshots (ruler: 37-unit item slots), Retail's visible edge sits ~2
--     units inside the frame rect (left ~1) on Character and bags alike; Forever's outline touches its edge (peak
--     ~1.4 units out). So:
--       - the outline is Forever's plain window glow (gamepad-uiframemetal-focus; line centres 26 / 20 / 24 / 20 art
--         px in from left / top / right / bottom, measured 2026-12-20; first read as 25 / 18 / 24 / 21), nine pieces
--         at half size, placed so its line lies on the frame rect's edge (0.1 / 1.6 / 0.6 / 0.1 units inside);
--       - a window with a portrait gets a ring round it: Forever's own portrait arc (the large-portrait art's
--         circle, line radius 62.25 art px) made round (Art/vuigp-focus-ring.tga, its radial profile sampled from
--         that art), centred on the portrait texture, line radius = half its width + 1.6 (Character: ring 31.2
--         units, line 1.4 outside); the outline is hidden inside the ring and above-left of its centre
--         (vuigp-focus-rectmask.tga) and the ring inside the window (vuigp-focus-cornermask.tga), so the glow
--         follows the window-plus-portrait silhouette as Forever's art does;
--       - drawn normally (BLEND) with a gold tint (0.98, 0.98, 0.81): Forever's menu line reads (236, 220, 130) and
--         its window halo ~(221, 200, 123) against art colours (240, 224, 160) / (221, 204, 149), i.e. blue x ~0.81,
--         over any background. Added (ADD, the previous build) it took the colour of what was under it -- lavender
--         over the night sky (owner 2026-12-17 side-by-side; halo width and position already matched).
--     Level: Forever's FrameGlow is frameLevel 505, over the portrait (PortraitContainer 400,
--     SharedUIPanelTemplates.xml:574-599). The glow is parented to UIParent, not the window: the world map draws
--     into its own frame buffer (Blizzard_WorldMap.xml:67 frameBuffer="true"), which cuts off anything outside its
--     rectangle -- the whole glow. It follows the window's FocusFrameParent (the map's BorderFrame, :69), as
--     Forever's GetFocusFrameRoot does, and its scale.
--     Blizzard's menus get Forever's MenuProxyTemplate octagon, its line 1 unit outside the menu's edge (Forever's
--     -18 13 17 -7 put it inside Retail's menus, under their grey border). Popups none (Forever's diamond dialog glow
--     is not built here).
--   * With the controller in the window, the window L2 goes to gets an L2 glyph and the one R2 goes to an R2 glyph,
--     centred on their bottom edge (FrameLeft/RightJumpHintTemplate: CENTER on BOTTOM, y 4, strata HIGH).
--   * With the controller given back to the game (Nav.lua focus toggle), the held window gets the toggle's glyph
--     there instead (FrameFocusJumpHintTemplate, GAMEPAD_MENU_LEFT) and no glow.
-- { atlas, x, y, x1, y1 (frame offsets), cut, edge (corner pieces, art px) }
local WINDOW_GLOW = { "gamepad-uiframemetal-focus", -12.9, 8.4, 11.4, -9.9, 48, 48 }
local MENU_GLOW = { "gamepad-menuproxy-focus-prototype", -17, 17, 17, -17, 50, 50 }   -- line at 32 art px = 16
-- The Set Amount box (StackSplitFrame). Same art in both games (Interface\MoneyFrame\UI-MoneyFrame, Camelot/ and
-- Mainline/StackSplitFrame.xml; Camelot only adds the gamepad children). Forever's own glow, 2,1,2,4
-- (StackSplitFrame.lua:92-104), puts its line inside the box and its halo over the box's rim, so nothing glows
-- outside it (owner on 7fbdfde: "a dull yellow bar that wraps around the edge", not a glow fading outward). Our Retail
-- glows sit outside the rim with the halo fading outward (the traced glow, above: line on the silhouette, alpha >=
-- 135, no gap); so here too: the line's inner edge on the box's silhouette. Silhouette from the BLP (FileDataID
-- 136494, 172 x 96 px on the 172 x 96 frame) at alpha >= 135: 8 / 4 / 6 / 6 units inside the frame (left / top /
-- right / bottom). The art's line (Art/6227333 focus pieces, half size) has its inner edge 14 / 11 / 13 / 11 units in
-- from the glow frame's edge, the halo 12 / 9 / 11 / 9 units outward from the line, nothing inside it (measured
-- 2026-12-20, forever-expert 1f section 2b). Glow frame edge = silhouette - inner edge. The multi-item box
-- (UI-MoneyFrame-Large) keeps Forever's numbers until measured.
local SPLIT_GLOW = { "gamepad-uiframemetal-focus", 8 - 14, -(4 - 11), -(6 - 13), 6 - 11, 48, 48 }
local SPLIT_GLOW_MULTI = { "gamepad-uiframemetal-focus", 2, 3, 2, 13, 48, 48 }
local ART = "Interface\\AddOns\\VeritasUI_Gamepad\\Art\\"
local RING_LINE, RING_OUTER = 62.25, 92  -- art px: the ring's line radius, and the radius the ring file spans
local GLOW_TINT = { 0.98, 0.98, 0.81 }
local glowFrame, glowPieces, ring, rectMask, cornerMask, masked
local function GlowRoot(w)
    local key = w.FocusFrameParent
    local root = key and w[key]
    return type(root) == "table" and root.GetFrameLevel and root or w
end
local function GlowLevel(w) return math.max(GlowRoot(w):GetFrameLevel() + 50, 505) end
-- Forever's FrameGlow and footer are children of the Set Amount box (Camelot/StackSplitFrame.xml:28 FrameGlow
-- frameLevel 505; StackSplitFrame.lua:62 CreatePromptedBindingFooter(self)), so they draw over it and rise with it.
-- Ours are UIParent's (D25: a window drawn into its own frame buffer would composite its children under anything
-- above it); the box has no frame buffer, so for it ours are its children too (owner on f571a3b: the footer's top
-- under the box, no glow -- HYPOTHESIS: drawn below the toplevel box once it raised itself). Same strata and levels.
local function OwnParent(w)
    if w == _G.StackSplitFrame then return w end
    return UIParent
end

local function Portrait(w)
    local p = (w.PortraitContainer and w.PortraitContainer.portrait) or w.portrait
    if type(p) == "table" and p.IsShown and p:IsShown() and (p:GetWidth() or 0) > 8 then return p end
end

local function GlowSpec(w)
    if NS.navMenus and NS.navMenus[w] then return MENU_GLOW end
    if (w:GetName() or ""):match("^StaticPopup%d$") then return end
    if w == _G.StackSplitFrame then return w.isMultiStack and SPLIT_GLOW_MULTI or SPLIT_GLOW end
    return WINDOW_GLOW
end

-- Traced glow (owner 2026-12-17: "you aren't following the edge of the window like Forever does"). Forever's glow
-- art is drawn for Forever's frames; Retail's metal border is a different shape (thinner rim, shorter chamfer,
-- larger portrait ring). Art/vuigp-focus-glow.tga is generated from Retail's own border pieces (atlas files
-- 2406979 / 2406984 / 2406987, composed as NineSliceLayouts.lua does): outside the rim (silhouette alpha >= 135, no
-- gap), Forever's line (186, 176, 104, 1.75 units, opaque) and Forever's halo (221, 202, 125, alpha sampled from
-- Forever's plain glow art, 12.5 units), one glow piece per border piece, each the border piece's rectangle grown
-- 14 units on its outward sides; edges uniform along their length, seams equal (made with Gemini 4 Neon, owner's
-- suggestion; generator kept with the handoff). Each glow piece is anchored to the window's own NineSlice texture
-- it belongs to, picked by that texture's atlas, so it follows the border at any window size.
-- Art/vuigp-focus-glow2.tga, same look (owner 2026-12-17: the Game Menu and the tracking menu kept the old glow):
--   * the "Dialog" border (UI-Frame-DiamondMetal-*, NineSliceLayouts.lua Dialog) and its title header
--     (DialogTemplates.xml DialogHeaderTemplate: LeftBG / CenterBG / RightBG), traced as one outline. The Game Menu
--     keeps that border on .Border, not .NineSlice (MainMenuFrameTemplates.xml), and its header on .Header.
--   * Blizzard's menus: their only border art is one stretched texture, common-dropdown-bg (Retail's default menu
--     style, Mainline/MenuVariants.lua:1-7 -> Mainline/MenuTemplates.lua:53 MenuStyle1Mixin:Generate, TOPLEFT -10, 3 /
--     BOTTOMRIGHT 10, -3; slice margins 16 / 13 / 16 / 19, UiTextureAtlasElementSliceData). Its visible edge sits
--     9 / 6 / 9 / 12 units inside the texture (left / top / right / bottom; the rest is drop shadow), so the glow is
--     nine pieces on that texture's corners and edges, 14 units out from the visible edge.
local TRACE_FILES = { { "vuigp-focus-glow", 1024, 512 }, { "vuigp-focus-glow2", 512, 512 } }
local TRACE_PIECES = {      -- atlas px left, top, right, bottom; outward margins (units) left, top, right, bottom;
                            -- file (TRACE_FILES, default 1)
    tl_portrait = { 4, 4, 182, 182, 14, 14, 0, 0 },
    tl_portrait_small = { 186, 4, 364, 182, 14, 14, 0, 0 },
    tl_plain = { 368, 4, 546, 182, 14, 14, 0, 0 },
    tr = { 550, 4, 728, 182, 0, 14, 14, 0 },
    tr_double = { 732, 4, 910, 182, 0, 14, 14, 0 },
    edge_top = { 4, 186, 68, 364, 0, 14, 0, 0 },
    bl = { 72, 186, 164, 278, 14, 0, 0, 14 },
    br = { 168, 186, 260, 278, 0, 0, 14, 14 },
    edge_bottom = { 264, 186, 296, 278, 0, 0, 0, 14 },
    edge_left = { 300, 186, 478, 218, 14, 0, 0, 0 },
    edge_right = { 482, 186, 660, 218, 0, 0, 14, 0 },
    dialog_tl = { 4, 4, 96, 96, 14, 14, 0, 0, 2 },
    dialog_tr = { 100, 4, 192, 96, 0, 14, 14, 0, 2 },
    dialog_bl = { 196, 4, 288, 96, 14, 0, 0, 14, 2 },
    dialog_br = { 292, 4, 384, 96, 0, 0, 14, 14, 2 },
    dialog_edge_top = { 168, 114, 232, 206, 0, 14, 0, 0, 2 },
    dialog_edge_bottom = { 236, 114, 300, 206, 0, 0, 0, 14, 2 },
    dialog_edge_left = { 304, 114, 396, 178, 14, 0, 0, 0, 2 },
    dialog_edge_right = { 400, 114, 492, 178, 0, 0, 14, 0, 2 },
    dialog_header_left = { 388, 4, 480, 110, 14, 14, 0, 0, 2 },
    dialog_header_center = { 100, 114, 164, 220, 0, 14, 0, 0, 2 },
    dialog_header_right = { 4, 114, 96, 220, 0, 14, 14, 0, 2 },
    dialog_tl_help = { 4, 280, 112, 388, 18, 18, -4, -4, 2 },     -- anchors set in CornerButtons
    dialog_tr_close = { 116, 280, 208, 372, 0, 14, 14, 0, 2 },
}
local TRACE_BY_ATLAS = {
    ["ui-frame-portraitmetal-cornertopleft"] = "tl_portrait",
    ["ui-frame-portraitmetal-cornertopleftsmall"] = "tl_portrait_small",
    ["ui-frame-metal-cornertopleft"] = "tl_plain",
    ["ui-frame-metal-cornertopright"] = "tr",
    ["ui-frame-metal-cornertoprightdouble"] = "tr_double",
    ["ui-frame-metal-cornerbottomleft"] = "bl",
    ["ui-frame-metal-cornerbottomright"] = "br",
    ["_ui-frame-metal-edgetop"] = "edge_top",
    ["_ui-frame-metal-edgebottom"] = "edge_bottom",
    ["!ui-frame-metal-edgeleft"] = "edge_left",
    ["!ui-frame-metal-edgeright"] = "edge_right",
    ["ui-frame-diamondmetal-cornertopleft"] = "dialog_tl",
    ["ui-frame-diamondmetal-cornertopright"] = "dialog_tr",
    ["ui-frame-diamondmetal-cornerbottomleft"] = "dialog_bl",
    ["ui-frame-diamondmetal-cornerbottomright"] = "dialog_br",
    ["_ui-frame-diamondmetal-edgetop"] = "dialog_edge_top",
    ["_ui-frame-diamondmetal-edgebottom"] = "dialog_edge_bottom",
    ["!ui-frame-diamondmetal-edgeleft"] = "dialog_edge_left",
    ["!ui-frame-diamondmetal-edgeright"] = "dialog_edge_right",
    ["ui-frame-diamondmetal-header-cornerleft"] = "dialog_header_left",
    ["_ui-frame-diamondmetal-header-tile"] = "dialog_header_center",
    ["ui-frame-diamondmetal-header-cornerright"] = "dialog_header_right",
}
-- The menu glow on common-dropdown-bg: atlas px left, top, right, bottom (file 2), then two points on that
-- texture: point, its point, x, y (units).
local MENU_ATLAS = "common-dropdown-bg"
local MENU_EDGE_LEFT, MENU_EDGE_BOTTOM = 9, 12      -- the visible edge, units inside the texture
local DIALOG_EDGE = 6                               -- the Dialog border's visible edge, units inside its corners
local MENU_TRACE = {
    { 4, 224, 50, 270, "TOPLEFT", "TOPLEFT", -5, 8, "BOTTOMRIGHT", "TOPLEFT", 18, -15 },
    { 54, 224, 100, 270, "TOPLEFT", "TOPRIGHT", -18, 8, "BOTTOMRIGHT", "TOPRIGHT", 5, -15 },
    { 104, 224, 150, 270, "TOPLEFT", "BOTTOMLEFT", -5, 21, "BOTTOMRIGHT", "BOTTOMLEFT", 18, -2 },
    { 154, 224, 200, 270, "TOPLEFT", "BOTTOMRIGHT", -18, 21, "BOTTOMRIGHT", "BOTTOMRIGHT", 5, -2 },
    { 204, 224, 236, 270, "TOPLEFT", "TOPLEFT", 18, 8, "BOTTOMRIGHT", "TOPRIGHT", -18, -15 },
    { 240, 224, 272, 270, "TOPLEFT", "BOTTOMLEFT", 18, 21, "BOTTOMRIGHT", "BOTTOMRIGHT", -18, -2 },
    { 276, 224, 322, 256, "TOPLEFT", "TOPLEFT", -5, -15, "BOTTOMRIGHT", "BOTTOMLEFT", 18, 21 },
    { 326, 224, 372, 256, "TOPLEFT", "TOPRIGHT", -18, -15, "BOTTOMRIGHT", "BOTTOMRIGHT", 5, 21 },
}
-- MenuStyle2's background, common-dropdown-c-bg (MenuTemplates.lua:1188-1193; VeritasUI's Options dropdown lists,
-- Lib SettingsCoverDropdown.lua, copy it): visible grey edge 16.5 / 11.5 / 16.5 / 21.5 units inside the texture,
-- slice margins 23 / 18 / 23 / 28 (UiTextureAtlasElementSliceData). Pieces made with Gemini 4 Neon 2026-12-17
-- (glow2 batch, preview checked), moved into vuigp-focus-glow2's free space unchanged.
local MENU2_ATLAS = "common-dropdown-c-bg"
local MENU2_TRACE = {
    { 214, 282, 264, 332, "TOPLEFT", "TOPLEFT", 0, 5, "BOTTOMRIGHT", "TOPLEFT", 25, -20 },
    { 268, 282, 318, 332, "TOPLEFT", "TOPRIGHT", -25, 5, "BOTTOMRIGHT", "TOPRIGHT", 0, -20 },
    { 322, 282, 372, 342, "TOPLEFT", "BOTTOMLEFT", 0, 30, "BOTTOMRIGHT", "BOTTOMLEFT", 25, 0 },
    { 376, 282, 426, 342, "TOPLEFT", "BOTTOMRIGHT", -25, 30, "BOTTOMRIGHT", "BOTTOMRIGHT", 0, 0 },
    { 430, 282, 462, 332, "TOPLEFT", "TOPLEFT", 25, 5, "BOTTOMRIGHT", "TOPRIGHT", -25, -20 },
    { 466, 282, 498, 342, "TOPLEFT", "BOTTOMLEFT", 25, 30, "BOTTOMRIGHT", "BOTTOMRIGHT", -25, 0 },
    { 214, 346, 264, 378, "TOPLEFT", "TOPLEFT", 0, -20, "BOTTOMRIGHT", "BOTTOMLEFT", 25, 30 },
    { 268, 346, 318, 378, "TOPLEFT", "TOPRIGHT", -25, -20, "BOTTOMRIGHT", "BOTTOMRIGHT", 0, 30 },
}
local TRACE_SLOTS = { "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner", "TopEdge",
    "BottomEdge", "LeftEdge", "RightEdge" }
local tracePool = {}

local function AtlasKey(region)
    local atlas = region and region.GetAtlas and region:GetAtlas()
    if type(atlas) ~= "string" or atlas == "" then return nil, false end
    return TRACE_BY_ATLAS[(atlas:lower():gsub("%-2x$", ""))], true
end

-- One glow texture: file, atlas px rect, and two anchors { region, point, its point, x, y }.
local function AddPiece(out, region, key, top)
    local p = TRACE_PIECES[key]
    local e = { key = key, f = p[9] or 1, l = p[1], t = top or p[2], r = p[3], b = p[4],
        a1 = { region, "TOPLEFT", "TOPLEFT", -p[5], p[6] }, a2 = { region, "BOTTOMRIGHT", "BOTTOMRIGHT", p[7], -p[8] } }
    out[#out + 1] = e
    return e
end

-- The glow piece for each of a NineSlice's border textures, or nil when any of them is not a traced border.
-- Bags: ContainerFrame.lua:981 NineSliceUtil.UpdateCornerCropping re-sets both bottom corners by file and coordinates
-- (NineSlice.lua ClipNineSliceBottomCorner: no atlas left to read, top cropped by the overlap; owner 2026-12-17: the
-- bag window kept the old glow), so a bottom corner with no atlas is the metal one when the rest are.
local CROPPABLE = { BottomLeftCorner = "bl", BottomRightCorner = "br" }
local function BorderPieces(ns, out)
    for _, slot in ipairs(TRACE_SLOTS) do
        local piece = ns[slot]
        local key, named = AtlasKey(piece)
        if not key and piece and not named then key = CROPPABLE[slot] end
        if not (key and piece:IsShown()) then return end
        local top
        if CROPPABLE[slot] == key then
            -- A cropped bottom corner loses rows from its top (ClipNineSliceBottomCorner); the glow loses the same.
            local p = TRACE_PIECES[key]
            local full = (p[4] - p[2]) / 2 - p[8]
            local h = piece:GetHeight() or full
            if h > 0 and h < full then top = p[2] + (full - h) * 2 end
        end
        out[slot] = AddPiece(out, piece, key, top)
    end
    return out
end

-- A dialog's title header, traced with the border as one outline: the header pieces carry the turn into the top
-- edge over 14 units on each side, so the top edge's glow stops 14 units short of the header, in two parts.
local function HeaderPieces(root, out)
    local h, top = root.Header, out.TopEdge
    if not (top and h and h.IsShown and h:IsShown() and h.LeftBG and h.CenterBG and h.RightBG) then return end
    if AtlasKey(h.LeftBG) ~= "dialog_header_left" or AtlasKey(h.CenterBG) ~= "dialog_header_center"
        or AtlasKey(h.RightBG) ~= "dialog_header_right" then return end
    local edge = top.a1[1]
    local el, er, et, eb = edge:GetLeft(), edge:GetRight(), edge:GetTop(), edge:GetBottom()
    local ll, lb, rr, rt = h.LeftBG:GetLeft(), h.LeftBG:GetBottom(), h.RightBG:GetRight(), h.RightBG:GetTop()
    if not (el and er and et and eb and ll and lb and rr and rt) then return end
    AddPiece(out, h.LeftBG, "dialog_header_left")
    AddPiece(out, h.CenterBG, "dialog_header_center")
    AddPiece(out, h.RightBG, "dialog_header_right")
    local right = { f = top.f, l = top.l, t = top.t, r = top.r, b = top.b,
        a1 = { h.RightBG, "TOPLEFT", "TOPRIGHT", 14, et + 14 - rt }, a2 = top.a2, hide = rr + 14 >= er }
    out[#out + 1] = right
    top.a2 = { h.LeftBG, "BOTTOMRIGHT", "BOTTOMLEFT", -14, eb - lb }
    top.hide = ll - 14 <= el
end

-- Buttons over a dialog's top corners, traced with the border as one outline (owner 2026-12-17, Edit Mode: the
-- glow ignored the help circle and the close button). EditModeManager.xml: .Tutorial (MainHelpPlateButton, 64x64 at
-- TOPLEFT -20, 20; its ring centred 12, -12 from the corner) and .CloseButton (24x24 at TOPRIGHT). The help corner is
-- larger than the corner texture, so the top and left edges start 4 units later.
local function Near(a, b) return a and b and math.abs(a - b) < 3 end
local function CornerButtons(root, out)
    local tl, tr = out.TopLeftCorner, out.TopRightCorner
    if not (tl and tr and tl.key == "dialog_tl" and tr.key == "dialog_tr") then return end
    local c = tl.a1[1]
    local help = root.Tutorial
    if help and help.IsShown and help:IsShown() and Near(help:GetLeft(), c:GetLeft() - 20)
        and Near(help:GetTop(), c:GetTop() + 20) then
        local p = TRACE_PIECES.dialog_tl_help
        tl.l, tl.t, tl.r, tl.b = p[1], p[2], p[3], p[4]
        tl.a1 = { c, "TOPLEFT", "TOPLEFT", -18, 18 }
        tl.a2 = { c, "BOTTOMRIGHT", "BOTTOMRIGHT", 4, -4 }
        out.TopEdge.a1 = { c, "TOPLEFT", "TOPRIGHT", 4, 14 }
        out.LeftEdge.a1 = { c, "TOPLEFT", "BOTTOMLEFT", -14, -4 }
    end
    local close, k = root.CloseButton, tr.a1[1]
    if close and close.IsShown and close:IsShown() and Near(close:GetRight(), k:GetRight())
        and Near(close:GetTop(), k:GetTop()) then
        local p = TRACE_PIECES.dialog_tr_close
        tr.l, tr.t, tr.r, tr.b = p[1], p[2], p[3], p[4]
    end
end

local function FindAtlas(frame, name, depth)
    for _, r in ipairs({ frame:GetRegions() }) do
        local a = r.GetAtlas and r:GetAtlas()
        if type(a) == "string" and a:lower():gsub("%-2x$", "") == name and r:IsShown() then return r end
    end
    if depth > 0 then
        for _, c in ipairs({ frame:GetChildren() }) do
            local r = FindAtlas(c, name, depth - 1)
            if r then return r end
        end
    end
end

local function TracedPieces(root, menu)
    local out = {}
    if menu then
        local bg, trace = FindAtlas(root, MENU_ATLAS, 1), MENU_TRACE
        if not bg then bg, trace = FindAtlas(root, MENU2_ATLAS, 1), MENU2_TRACE end
        if not bg then return end
        for _, m in ipairs(trace) do
            out[#out + 1] = { f = 2, l = m[1], t = m[2], r = m[3], b = m[4],
                a1 = { bg, m[5], m[6], m[7], m[8] }, a2 = { bg, m[9], m[10], m[11], m[12] } }
        end
        return out
    end
    local ns = root.NineSlice or root.Border
    if type(ns) ~= "table" or not BorderPieces(ns, out) then return end
    HeaderPieces(root, out)
    CornerButtons(root, out)
    return out
end

-- Changes when any traced texture changes size (a window resized, a bag's corners re-cropped, a header retitled).
local function TraceSig(out)
    local s = #out
    for _, e in ipairs(out) do
        local r = e.a1[1]
        s = s + (r:GetWidth() or 0) * 3 + (r:GetHeight() or 0)
    end
    return math.floor(s + 0.5)
end

local function ShowTraced(out)
    for i, e in ipairs(out) do
        local t = tracePool[i]
        if not t then
            t = glowFrame:CreateTexture(nil, "ARTWORK")
            tracePool[i] = t
        end
        local file = TRACE_FILES[e.f]
        t:SetTexture(ART .. file[1])
        t:SetTexCoord(e.l / file[2], e.r / file[2], e.t / file[3], e.b / file[3])
        t:ClearAllPoints()
        local a, b = e.a1, e.a2
        t:SetPoint(a[2], a[1], a[3], a[4], a[5])
        t:SetPoint(b[2], b[1], b[3], b[4], b[5])
        t:SetShown(not e.hide)
    end
    for i = #out + 1, #tracePool do tracePool[i]:Hide() end
end

local function HideTraced()
    for _, t in ipairs(tracePool) do t:Hide() end
end

-- Options > Gamepad > Frame Focus Style (CVars GamepadFocusStateColor / GamepadFocusStateOpacity; Forever
-- FocusEffects.lua:68-92: vertex colour Gold 1, 0.9, 0.4 / Black 0, 0, 0 / Blue 0.3, 0.5, 1 on its glow, frame
-- alpha = the opacity, default 0.5). Our glow art already carries Forever's gold as drawn at that default (the look
-- the owner matched side by side), so Gold draws it as it is and the opacity scales from there: 0.5 = as now,
-- lower fades it, above 0.5 cannot be brighter (a texture's alpha stops at 1). Black multiplies it to black, as
-- Forever's does; Blue desaturates it and colours it Forever's blue, scaled so the brightest part keeps Forever's
-- (an approximation: Forever tints its own paler art, ours is already gold).
local BLUE = { 0.39, 0.65, 1 }
local function FocusStyle()
    local color = tonumber(GetCVar("GamepadFocusStateColor")) or 1
    local opacity = tonumber(GetCVar("GamepadFocusStateOpacity")) or 0.5
    return color, math.max(0, math.min(1, opacity / 0.5))
end
local function StyleTexture(t, color, base)
    if color == 2 then
        t:SetDesaturation(0); t:SetVertexColor(0, 0, 0)
    elseif color == 3 then
        t:SetDesaturation(1); t:SetVertexColor(unpack(BLUE))
    else
        t:SetDesaturation(0); t:SetVertexColor(unpack(base))
    end
end
local WHITE = { 1, 1, 1 }
local function ApplyFocusStyle()
    if not glowFrame then return end
    local color, alpha = FocusStyle()
    glowFrame:SetAlpha(alpha)
    for _, p in ipairs(glowPieces) do StyleTexture(p, color, GLOW_TINT) end
    StyleTexture(ring, color, GLOW_TINT)
    for _, t in ipairs(tracePool) do StyleTexture(t, color, WHITE) end
end
NS.ApplyFocusStyle = function() ApplyFocusStyle() end
local styleWatch = CreateFrame("Frame")
styleWatch:RegisterEvent("CVAR_UPDATE")
styleWatch:SetScript("OnEvent", function(_, _, name)
    name = type(name) == "string" and name:lower() or ""
    if name == "gamepadfocusstatecolor" or name == "gamepadfocusstateopacity" then ApplyFocusStyle() end
end)

local function ShowGlow(w)
    local spec = w and GlowSpec(w)
    local info = spec and NS.ATLAS[spec[1]]
    if not info then
        if glowFrame then glowFrame:Hide() end
        return
    end
    if not glowFrame then
        glowFrame = CreateFrame("Frame", nil, UIParent)
        _G.VUIGP_NavFocusGlow = glowFrame   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)
        glowPieces = {}
        for i = 1, 9 do
            local p = glowFrame:CreateTexture(nil, "BACKGROUND")
            p:SetBlendMode("BLEND")
            p:SetVertexColor(unpack(GLOW_TINT))
            glowPieces[i] = p
        end
        ring = glowFrame:CreateTexture(nil, "BORDER")
        ring:SetTexture(ART .. "vuigp-focus-ring")
        ring:SetBlendMode("BLEND")
        ring:SetVertexColor(unpack(GLOW_TINT))
        rectMask = glowFrame:CreateMaskTexture()
        rectMask:SetTexture(ART .. "vuigp-focus-rectmask", "CLAMPTOWHITE", "CLAMPTOWHITE")
        cornerMask = glowFrame:CreateMaskTexture()
        cornerMask:SetTexture(ART .. "vuigp-focus-cornermask", "CLAMP", "CLAMP")
        ring:AddMaskTexture(cornerMask)
        -- Not a child of the window (frame buffers clip it), so it goes when the window does.
        glowFrame:SetScript("OnUpdate", function(self)
            if not (self.vuiRoot and self.vuiRoot:IsVisible()) then self:Hide() end
        end)
    end
    local root = GlowRoot(w)
    local container = root.NineSlice or root
    local portrait = spec == WINDOW_GLOW and Portrait(root) or nil
    glowFrame.vuiRoot = root
    local parent = OwnParent(root)
    if glowFrame:GetParent() ~= parent then glowFrame:SetParent(parent) end
    glowFrame:SetScale(parent == UIParent and root:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1)
    glowFrame:SetFrameStrata(root:GetFrameStrata())
    glowFrame:SetFrameLevel(GlowLevel(w))
    local traced = TracedPieces(root, spec == MENU_GLOW)
    local key = tostring(root) .. tostring(spec) .. tostring(portrait) .. (portrait and portrait:GetWidth() or 0)
        .. tostring(traced ~= nil) .. (traced and TraceSig(traced) or "")
    if glowFrame.vuiKey == key and glowFrame:IsShown() then return end
    glowFrame.vuiKey = key
    if traced then
        for _, p in ipairs(glowPieces) do p:Hide() end
        ring:Hide()
        ShowTraced(traced)
        ApplyFocusStyle()
        glowFrame:ClearAllPoints()
        glowFrame:SetAllPoints(container)
        glowFrame:Show()
        return
    end
    HideTraced()
    for _, p in ipairs(glowPieces) do p:Show() end
    glowFrame:ClearAllPoints()
    glowFrame:SetPoint("TOPLEFT", container, "TOPLEFT", spec[2], spec[3])
    glowFrame:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", spec[4], spec[5])
    -- Nine pieces from the art (pixels), drawn at half size (Forever's texture scale 0.5).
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
            p:SetTexture(ART .. file)
            p:SetTexCoord(l + (r - l) * xs[col] / aw, l + (r - l) * xs[col + 1] / aw,
                t + (b - t) * ys[row] / ah, t + (b - t) * ys[row + 1] / ah)
            p:ClearAllPoints()
            local x1, y1, x2, y2 = X[col], Y[row], X[col + 1], Y[row + 1]
            p:SetPoint("TOPLEFT", glowFrame, y1[1] .. x1[1], x1[2], y1[2])
            p:SetPoint("BOTTOMRIGHT", glowFrame, y2[1] .. x2[1], x2[2], y2[2])
        end
    end
    -- The portrait ring and the two masks that join it to the outline.
    if portrait then
        local radius = portrait:GetWidth() / 2 + 1.6
        local size = 2 * RING_OUTER * radius / RING_LINE
        ring:ClearAllPoints()
        ring:SetPoint("CENTER", portrait, "CENTER")
        ring:SetSize(size, size)
        ring:Show()
        rectMask:ClearAllPoints()
        rectMask:SetPoint("CENTER", portrait, "CENTER")
        rectMask:SetSize(4 * radius, 4 * radius)
        -- The window's corner = where the outline's left and top lines cross.
        cornerMask:ClearAllPoints()
        cornerMask:SetPoint("CENTER", container, "TOPLEFT", -0.4, -0.6)
        cornerMask:SetSize(64, 64)
        if not masked then
            for _, p in ipairs(glowPieces) do p:AddMaskTexture(rectMask) end
            masked = true
        end
    else
        ring:Hide()
        if masked then
            for _, p in ipairs(glowPieces) do p:RemoveMaskTexture(rectMask) end
            masked = false
        end
    end
    ApplyFocusStyle()
    glowFrame:Show()
end

local hints = {}
_G.VUIGP_NavProbeHints = hints   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)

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
-- is in it (false: given back to the game). nil windows clears everything. searching: the held window's search box
-- has the typing cursor -- Forever's box is then the focused frame and the window the previous one (owner's Forever
-- screenshot 2026-12-18: no glow, an L2 glyph centred on the window's bottom edge).
function NS.RefreshFocusArt(windows, held, inWindow, searching)
    ShowGlow(inWindow and not searching and held or nil)
    for _, f in pairs(hints) do f:Hide() end
    if not (windows and held) then return end
    if searching then
        Hint("prev", GAMEPAD_TRIGGER_LEFT, held)
        return
    end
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
    f:SetFrameStrata(GlowRoot(window):GetFrameStrata())
    f:SetFrameLevel(GlowLevel(window) + 1)
end

-- Where a traced border's visible edge is, from its left / bottom edge textures: units inside the texture, measured
-- on the glow art (2026-12-17; the glow starts at the border's silhouette): metal LeftEdge 13 in from its left,
-- BottomEdge 4 up from its bottom; Dialog 6 and 6. Returned as offsets from the window's BOTTOMLEFT, in its units.
local EDGE_LEFT = { edge_left = 13, dialog_edge_left = 6 }
local EDGE_BOTTOM = { edge_bottom = 4, dialog_edge_bottom = 6 }
local function VisibleEdge(window, border)
    if type(border) ~= "table" then return end
    local le, be = border.LeftEdge, border.BottomEdge
    local lk, bk = AtlasKey(le), AtlasKey(be)
    local wl, wb, ws = window:GetLeft(), window:GetBottom(), window:GetEffectiveScale()
    if not (wl and wb and ws and ws > 0) then return end
    local x, y
    if lk and EDGE_LEFT[lk] and le:GetLeft() then
        local s = le:GetEffectiveScale() / ws
        x = (le:GetLeft() + EDGE_LEFT[lk]) * s - wl
    end
    if bk and EDGE_BOTTOM[bk] and be:GetBottom() then
        local s = be:GetEffectiveScale() / ws
        y = (be:GetBottom() + EDGE_BOTTOM[bk]) * s - wb
    end
    return x, y
end

-- Called by Nav.lua each look (0.1 s, out of combat) with the window it drives, the highlighted button and the tabs
-- L1 / R1 page (nil when they page none).
function NS.RefreshNavFooter(window, button, tabs, search, split)
    if not window or InCombatLockdown() or (window:GetName() or ""):match("^StaticPopup%d$") then
        Hide()
        return
    end
    local back = BackLabel(window)
    local x = RightClickLabel(button)
    local low = BottomTabs(window, tabs)
    local tabKey = tabs and (#tabs .. tostring(tabs[1].button) .. tostring(tabs.vertical)
        .. tostring(tabs.prevOff) .. tostring(tabs.nextOff)) or ""
    -- A search box with the typing cursor: Forever's search footer (ContainerFrame.lua:3400-3410: Select labelled
    -- Search, Clear on Square only with text, Back on Circle).
    local searchText = search and search:GetText() ~= ""
    -- Professions' crafting page: Forever's crafting footer (Blizzard_ProfessionsFrame.lua:1061-1069 and the owner's
    -- Forever screenshot 2026-12-19): Select, Square Hold to Create All (dimmed when nothing can be made), Triangle
    -- More (dimmed: its menus are not built yet), Back.
    local craft = not search and NS.navCraftPage and NS.navCraftPage()
    local canCreate = craft and craft.CreateButton and craft.CreateButton:IsEnabled()
    local key = tostring(window) .. "|" .. (x or "") .. "|" .. back .. "|" .. tabKey .. "|"
        .. (search and (searchText and "search+" or "search") or "")
        .. (craft and (canCreate and "craft+" or "craft") or "") .. (split and "split" or "")
    if key == shownKey and legend and legend:IsShown() then return end
    if not legend then
        legend = VUIGP_InputPromptLegends.CreateInputLegend(UIParent, "VUIGP_NavFooterLegend", false)
        MakePromptFrames(legend)
    end
    local prompts
    if split then
        -- The stack split window: Forever's footer Okay / Amount / Cancel (StackSplitFrame.lua:40-66, the owner's
        -- Forever screenshot 2026-12-19).
        prompts = {
            Prompt(GAMEPAD_FACE_BOTTOM, OKAY),
            Prompt(GAMEPAD_DPAD_HORIZONTAL, AMOUNT_LABEL),
            Prompt(GAMEPAD_FACE_RIGHT, CANCEL),
        }
    elseif search then
        prompts = { Prompt(GAMEPAD_FACE_BOTTOM, SEARCH) }
        if searchText then prompts[#prompts + 1] = Prompt(GAMEPAD_FACE_LEFT, NARRATION_OBJECT_CLEAR_BUTTON) end
        prompts[#prompts + 1] = Prompt(GAMEPAD_FACE_RIGHT, BACK)
    elseif craft then
        prompts = {
            Prompt(GAMEPAD_FACE_BOTTOM, ACTION_LABEL_SELECT),
            Prompt(GAMEPAD_FACE_LEFT, CREATE_ALL_LABEL, canCreate, true),
            Prompt(GAMEPAD_FACE_TOP, CONTEXT_ACTION_LABEL_MORE_ACTIONS, false),
            Prompt(GAMEPAD_FACE_RIGHT, back),
        }
    else
        prompts = { Prompt(GAMEPAD_FACE_BOTTOM, ACTION_LABEL_SELECT) }
        if x then prompts[#prompts + 1] = Prompt(GAMEPAD_FACE_LEFT, x) end
        prompts[#prompts + 1] = Prompt(GAMEPAD_FACE_RIGHT, back)
    end
    -- Parented to UIParent like the glow, not to the window (owner 2026-12-17: on the world map the footer drew
    -- behind the glow): a child of a window that draws into its own frame buffer (the map, Blizzard_WorldMap.xml:67
    -- frameBuffer="true") is composited with that window, under anything above the window, whatever its level. Same
    -- parent, strata and scale as the glow, one level above it, on every window.
    local parent = OwnParent(window)
    legend:SetParent(parent)
    legend:SetScale(parent == UIParent and window:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1)
    AboveGlow(legend, window)
    if not legend.vuiWatch then
        legend.vuiWatch = true
        legend:HookScript("OnUpdate", function(self)
            if not (self.vuiWindow and self.vuiWindow:IsVisible()) then self:Hide() end
        end)
    end
    legend.vuiWindow = window
    legend:RefreshWithPromptedBindings(prompts)
    legend:ClearAllPoints()
    -- A menu's visible edge is inside its frame (MenuStyle1's art: drop shadow below; owner 2026-12-17: the footer
    -- hung well below the tracking menu), so its footer goes on that edge, as a window's goes on its frame. The
    -- Dialog border's visible edge is 6 units inside its corner texture on the left and bottom (measured from its
    -- art, vuigp-focus-glow2 dialog_edge_left / dialog_edge_bottom; owner 2026-12-17: the Game Menu's and Edit Mode's
    -- footers stuck out past the window's left edge). Forever's Game Menu footer sits clear of the border's corner
    -- diamond and a little under the bottom edge (GameMenuFrame.lua:318 SetAnchorOffsets(10, 6), on Forever's art);
    -- measured from the owner's Forever / Retail screenshots 2026-12-17: 6 units right of the visible left edge, 1
    -- unit below the visible bottom edge.
    local menuBg = NS.navMenus and NS.navMenus[window] and FindAtlas(window, MENU_ATLAS, 1)
    local root = GlowRoot(window)
    local border = root.NineSlice or root.Border
    local dialogBL = type(border) == "table" and AtlasKey(border.BottomLeftCorner) == "dialog_bl"
        and border.BottomLeftCorner
    -- Every other traced border: the footer's left on the border's visible left edge (owner 2026-12-17: the Options
    -- window's footer jutted out past it; Forever's footer sits on its frame's edge, where Forever's outline is).
    local vx, vy = VisibleEdge(window, border)
    if split then
        -- Forever's own offsets (StackSplitFrame.lua:82-90 FocusGamepad SetAnchorOffsets, measured in Forever, 1f
        -- section 2): its top overlaps the box's bottom, drawn over it (OwnParent).
        legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 12, window.isMultiStack and 22 or 12)
    elseif menuBg then
        legend:SetPoint("TOPLEFT", menuBg, "BOTTOMLEFT", MENU_EDGE_LEFT, MENU_EDGE_BOTTOM)
    elseif dialogBL and not low then
        legend:SetPoint("TOPLEFT", dialogBL, "BOTTOMLEFT", DIALOG_EDGE + 6, DIALOG_EDGE - 1)
    elseif low then
        local lowest = window:GetBottom() or 0      -- the selected tab hangs lowest
        for _, t in ipairs(low) do lowest = math.min(lowest, t.button:GetBottom() or lowest) end
        legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", vx or 0, -((window:GetBottom() or 0) - lowest) - 2)
    else
        legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", vx or 0, vy or 0)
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
_G.VUIGP_NavProbeChatIndicators = chatIndicators   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)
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
        tabs.chat = true
        tabs.prevOff = frames[1] == selected
        tabs.nextOff = frames[#frames] == selected
        return tabs
    end
end

local chatIndicatorParent
local chatHint      -- the right stick's prompt on the chat scroll bar's thumb
_G.VUIGP_NavProbeChatHint = function() return chatHint end   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)
RefreshChatIndicators = function()
    if chatIndicatorParent and not InCombatLockdown() then
        ShowIndicators(chatIndicatorParent, ChatTabs(), chatIndicators)
    end
end

local function ChatEnd()
    if chatLegend then chatLegend:Hide() end
    if chatHint then chatHint:Hide() end
    NS.navChatScroll = nil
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
    -- The tabs fade in after chat opens (FCF_FadeInChatFrame below), so the L1 / R1 glyphs, placed only on tabs
    -- on show, are placed again while chat is open (owner 2026-12-17: none in Retail; Forever shows them).
    -- The window is kept faded in while chat is open: FCF_OnUpdate does that only while HasGamepadFocus() (Blizzard's
    -- gamepad UI), so in Retail its mouse-out timer faded the tabs, and the glyphs with them, after
    -- CHAT_TAB_HIDE_DELAY (FloatingChatFrame.lua FCF_OnUpdate; owner 2026-12-18: shown for a second, then gone).
    if box == chatBox then
        local f = chatFrameShown
        if f then
            f.mouseOutTime = 0
            if not f.hasBeenFaded and FCF_FadeInChatFrame then pcall(FCF_FadeInChatFrame, f) end
        end
        RefreshChatIndicators()
        return
    end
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
        -- Forever's FloatingChatFrameMixin:FocusGamepad: the window fades in (its tabs with it), the right stick's
        -- prompt sits on the scroll bar's thumb (GamepadScrollBarHint:SetOwner(ScrollBar.Track.Thumb, "CENTER");
        -- ScrollBarHint.xml: 32 x 32, atlas gamepad-xbox1-stick-updown-flat-normal 8 past each edge, Forever's art),
        -- and the right stick scrolls the window (Glue/Nav.lua, NS.navChatScroll).
        if FCF_FadeInChatFrame then pcall(FCF_FadeInChatFrame, frame) end
        local thumb = frame.ScrollBar and frame.ScrollBar.Track and frame.ScrollBar.Track.Thumb
        if thumb then
            if not chatHint then
                chatHint = CreateFrame("Frame", nil, UIParent)
                chatHint:SetSize(32, 32)
                local tex = chatHint:CreateTexture(nil, "ARTWORK", nil, 1)
                NS.SetAtlas(tex, "gamepad-xbox1-stick-updown-flat-normal")
                tex:SetPoint("TOPLEFT", -8, 8)
                tex:SetPoint("BOTTOMRIGHT", 8, -8)
            end
            chatHint:SetParent(thumb)
            chatHint:ClearAllPoints()
            chatHint:SetPoint("CENTER", thumb, "CENTER", 0, 0)
            chatHint:SetFrameLevel(thumb:GetFrameLevel() + 5)
            chatHint:Show()
        end
        NS.navChatScroll = frame
    end
    if not chatLegend then
        chatLegend = VUIGP_InputPromptLegends.CreateInputLegend(UIParent, "VUIGP_ChatFooterLegend", false)
        MakePromptFrames(chatLegend)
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
