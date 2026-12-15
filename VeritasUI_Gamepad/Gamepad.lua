-- VeritasUI_Gamepad: WoW Forever's controller action bar, rebuilt for Retail (Retail has no Gamepad UI switch:
-- CVar InputDeviceInterfaceStyle is absent and Blizzard_GamepadActionBars refuses to load there, WRONG_GAME_TYPE,
-- measured 2026-12-15). Everything the player sees and presses copies Blizzard's Forever bar
-- (Gethe wow-ui-source live, Blizzard_GamepadActionBars); file:line citations are to that AddOn unless named.
-- Where Blizzard's bar runs its own Lua at press time (Bindings.xml -> PressActionButton) we use static override
-- bindings onto secure buttons instead, set out of combat, so nothing changes when a button is pressed in combat.
local VUI = _G.VeritasUI
if not VUI then print("VeritasUI_Gamepad: VeritasUI_Lib is missing -- disabled."); return end
if VUI.IS_FOREVER then return end   -- Forever has Blizzard's own controller bar

local _G, ipairs, pairs, format = _G, ipairs, pairs, string.format
local CreateFrame, InCombatLockdown, C_CVar = CreateFrame, InCombatLockdown, C_CVar
local RegisterStateDriver, UnregisterStateDriver = RegisterStateDriver, UnregisterStateDriver
local ClearOverrideBindings = ClearOverrideBindings
local TAG = "Gamepad"

local defaults = {
    enabled = false,        -- screen-changing option: off until turned on
}

-- Layout (ActionBarTemplates.xml:600-696; ActionBarStyles.lua:158-195). Bars in Blizzard's index order
-- (PageUnit.lua:155), each 8 buttons: 1-4 the D-pad group (squares), 5-8 the face-button group (circles).
local BARS = { "Top", "Left", "Right", "Bottom" }
local BARS_INDEX = {}
for idx, bar in ipairs(BARS) do BARS_INDEX[bar] = idx end
local BAR_ANCHOR = { Top = { 0, 58 }, Left = { -195, 0 }, Right = { 195, 0 }, Bottom = { 0, -58 } }
local OFFSET = {
    collapsed = { { -92, 0 }, { -58, 17 }, { -24, 0 }, { -58, -17 }, { 25, 0 }, { 55, 18 }, { 85, 0 }, { 55, -18 } },
    expanded  = { { -119, 0 }, { -75, 23 }, { -31, 0 }, { -75, -23 }, { 32, 0 }, { 70, 23 }, { 108, 0 }, { 70, -23 } },
}
local SIZE = { square = { collapsed = 32, expanded = 40 }, circle = { collapsed = 30, expanded = 38 } }
local TEMPLATE_SIZE = 45    -- ActionButtonTemplate's own size (Blizzard_ActionBar/Mainline/ActionButtonTemplate.xml)

-- Which pad key presses which position (Bindings.xml:3-7: 01-04 D-pad left/up/right/down, 05-08 face
-- left/top/right/bottom). Retail's face keys: PAD1 = A (bottom), PAD2 = B (right), PAD3 = X (left), PAD4 = Y (top).
local PAD_KEY = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }
-- The held triggers choose the bar (PageUnit.lua:546-599): none Top, left Left, right Right, both Bottom. In Retail the
-- triggers are made Shift (left) and Ctrl (right) with Blizzard's own emulation CVars, so each bar is a key chord.
local PREFIX = { Top = "", Left = "SHIFT-", Right = "CTRL-", Bottom = "CTRL-SHIFT-" }
local MOD_DRIVER = "[mod:ctrl,mod:shift] Bottom; [mod:shift] Left; [mod:ctrl] Right; Top"
-- Blizzard's own bar steps aside for these (its possess / override handling, PossessBar.lua:20-48); ours lets go so
-- Blizzard's vehicle, override and pet-battle bars and their own controller bindings take over.
local AWAY_DRIVER = "[vehicleui][overridebar][possessbar][petbattle] off; on"

-- Empty-slot art per position (ActionBarButton.lua:24-82, the Generic / Letters set), as Retail's own atlases name it
-- (Forever's newer "-normal" sheet is not in Retail: probe 3, 2026-12-15).
local EMPTY_ART = {
    "gamepad-actionbar-squareslot-empty-dpadleft", "gamepad-actionbar-squareslot-empty-dpadup",
    "gamepad-actionbar-squareslot-empty-dpadright", "gamepad-actionbar-squareslot-empty-dpaddown",
    "gamepad-actionbar-circleslot-empty-xbx", "gamepad-actionbar-circleslot-empty-xby",
    "gamepad-actionbar-circleslot-empty-xbb", "gamepad-actionbar-circleslot-empty-xba",
}

-- Storage slot for a page-unit slot ID (ActionBindingUtil.lua:95-112; constants from GamepadUIDocumentation: 32
-- per page, 4 reserved = Top 5-8, which hold Blizzard's fixed buttons, not actions). Retail stores these slots
-- across logins (probe 2: slot 181 kept a spell through a relog).
local PER_PAGE, RESERVED, FIRST_RESERVED = 32, 4, 5
local function StorageSlot(pageUnitSlotID, page)
    local first = C_GamepadUI.GetFirstGamepadActionStorageSlotIndex()
    local slot = first + PER_PAGE * (page - 1) + (pageUnitSlotID - 1) - RESERVED * (page - 1)
    if pageUnitSlotID >= FIRST_RESERVED then slot = slot - RESERVED end
    return slot
end
local function IsReserved(id) return id >= FIRST_RESERVED and id < FIRST_RESERVED + RESERVED end

-- Top bar's fixed face buttons (MainActionBarFrame.lua:426-590): 5 Interact, 6 Inspect, 7 Back, 8 Jump.
local FIXED = {
    [5] = { binding = "INTERACTTARGET", texture = "Interface\\Cursor\\Interact" },
    [6] = { texture = "Interface\\Cursor\\Crosshair\\UIInspectCrosshair2x" },  -- next build: opens the target menu
    [7] = { click = true, atlas = "128-redbutton-exit-highlight" },
    [8] = { binding = "JUMP", atlas = "gamepad-ability-icon-jump" },
}

local db
local header
local buttons = {}      -- [barName][index] = button

local function ButtonName(bar, i) return "VeritasUIGamepad" .. bar .. i end

local function Shape(i) return i <= 4 and "square" or "circle" end

-- Restricted snippet that lays every button out for the active bar (bigger, at the expanded offsets; others
-- collapsed). Generated once with literal numbers: the restricted environment cannot read our Lua tables.
local function LayoutSnippet()
    local out = {}
    for _, active in ipairs(BARS) do
        out[#out + 1] = format('if newstate == %q then', active)
        for _, bar in ipairs(BARS) do
            local state = bar == active and "expanded" or "collapsed"
            for i = 1, 8 do
                local size = SIZE[Shape(i)][state]
                local s = size / TEMPLATE_SIZE
                local x = (BAR_ANCHOR[bar][1] + OFFSET[state][i][1]) / s
                local y = (BAR_ANCHOR[bar][2] + OFFSET[state][i][2]) / s
                out[#out + 1] = format('  local b = self:GetFrameRef(%q); b:SetScale(%.4f); b:ClearAllPoints(); '
                    .. 'b:SetPoint("CENTER", self, "CENTER", %.2f, %.2f)', ButtonName(bar, i), s, x, y)
            end
        end
        out[#out + 1] = "end"
    end
    return table.concat(out, "\n")
end

-- Restricted snippet that binds the pad keys to our buttons, or lets them all go.
local function BindSnippet()
    local out = { 'if newstate == "on" then' }
    for _, bar in ipairs(BARS) do
        for i = 1, 8 do
            local key = PREFIX[bar] .. PAD_KEY[i]
            local fixed = bar == "Top" and FIXED[i]
            if fixed and fixed.binding then
                out[#out + 1] = format('  self:SetBinding(true, %q, %q)', key, fixed.binding)
            elseif not fixed or fixed.click then
                out[#out + 1] = format('  self:SetBindingClick(true, %q, %q, "LeftButton")', key, ButtonName(bar, i))
            end
        end
    end
    out[#out + 1] = "else\n  self:ClearBindings()\nend"
    return table.concat(out, "\n")
end

local function SkinButton(b, i)
    -- Shape: Blizzard's circle buttons mask the icon with TempPortraitAlphaMask (ActionBarButton.lua:253) and wear
    -- the circle slot frame; squares wear the square slot frame.
    local circle = Shape(i) == "circle"
    local normal = b:GetNormalTexture()
    if normal then
        normal:SetAtlas(circle and "gamepad-actionbar-circleslot-frame" or "gamepad-actionbar-squareslot-frame")
    end
    if circle and b.IconMask then b.IconMask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask") end
    local empty = b:CreateTexture(nil, "BACKGROUND", nil, -1)
    empty:SetAtlas(EMPTY_ART[i])
    empty:SetAllPoints()
    if b.HotKey then b.HotKey:SetAlpha(0) end   -- Blizzard hides the hotkey text (ActionBar.lua:28-32)
end

local function MakeActionButton(bar, i)
    local b = CreateFrame("CheckButton", ButtonName(bar, i), header, "ActionBarButtonTemplate")
    -- As Blizzard's gamepad buttons do (ActionBarButton.lua:1059-1063, ActionBar.lua:22-23): the ID is the storage
    -- slot and actionpage 1 makes CalculateAction return the ID itself (SecureTemplates.lua:667-681).
    b:SetAttribute("actionpage", 1)
    b:SetAttribute("showgrid", 1)
    b:SetID(StorageSlot((BARS_INDEX[bar] - 1) * 8 + i, 1))
    b:UpdateAction(true)
    SkinButton(b, i)
    return b
end

local function MakeFixedButton(i)
    local fixed = FIXED[i]
    local b
    if fixed.click then
        -- Back (MainActionBarFrame.lua:459-467): stop casting, else stop targeting, else clear target. A macro
        -- runs every line, so with a cast AND a target Back also clears the target (Blizzard's stops at the cast).
        b = CreateFrame("Button", ButtonName("Top", i), header, "SecureActionButtonTemplate")
        b:SetAttribute("type", "macro")
        b:SetAttribute("macrotext", "/stopcasting\n/stopspelltarget\n/cleartarget")
        b:RegisterForClicks("AnyDown")
    else
        b = CreateFrame("Button", ButtonName("Top", i), header, "SecureFrameTemplate")
    end
    b:SetSize(TEMPLATE_SIZE, TEMPLATE_SIZE)
    local frame = b:CreateTexture(nil, "BORDER")
    frame:SetAtlas("gamepad-actionbar-circleslot-frame")
    frame:SetAllPoints()
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 6, -6)
    icon:SetPoint("BOTTOMRIGHT", -6, 6)
    if fixed.atlas then icon:SetAtlas(fixed.atlas) else icon:SetTexture(fixed.texture) end
    return b
end


local function Build()
    header = CreateFrame("Frame", "VeritasUIGamepadBar", UIParent, "SecureHandlerStateTemplate")
    header:SetSize(656, 202)                                  -- MainActionBarFrame.xml:3-4
    header:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 110)     -- forever EditModePresetLayouts.lua:1272-1287
    header:Hide()
    for _, bar in ipairs(BARS) do
        local x, y = BAR_ANCHOR[bar][1], BAR_ANCHOR[bar][2]
        for side = -1, 1, 2 do                                 -- ActionBarTemplates.xml:329-367 (bg at +-83)
            local bg = header:CreateTexture(nil, "BACKGROUND")
            bg:SetAtlas("gamepad-actionbar-bg")
            bg:SetSize(153, 156)
            bg:SetPoint("CENTER", header, "CENTER", x + side * 83, y)
        end
        buttons[bar] = {}
        for i = 1, 8 do
            local b = (bar == "Top" and FIXED[i]) and MakeFixedButton(i) or MakeActionButton(bar, i)
            buttons[bar][i] = b
            header:SetFrameRef(ButtonName(bar, i), b)
        end
    end
    header:SetAttribute("_onstate-mod", LayoutSnippet())
    header:SetAttribute("_onstate-bind", BindSnippet())
end

local function SaveEmulation()
    if db.savedEmulate then return end
    db.savedEmulate = { shift = C_CVar.GetCVar("GamePadEmulateShift"), ctrl = C_CVar.GetCVar("GamePadEmulateCtrl") }
end

local function Apply()
    if InCombatLockdown() then
        VUI.Print(TAG, "Can't change the controller bar in combat.")
        return false
    end
    if db.enabled then
        if not header then Build() end
        SaveEmulation()
        C_CVar.SetCVar("GamePadEmulateShift", "PADLTRIGGER")
        C_CVar.SetCVar("GamePadEmulateCtrl", "PADRTRIGGER")
        RegisterStateDriver(header, "mod", MOD_DRIVER)
        RegisterStateDriver(header, "bind", AWAY_DRIVER)
        RegisterStateDriver(header, "visibility", "[vehicleui][overridebar][possessbar][petbattle] hide; show")
    elseif header then
        UnregisterStateDriver(header, "mod")
        UnregisterStateDriver(header, "bind")
        UnregisterStateDriver(header, "visibility")
        ClearOverrideBindings(header)
        header:Hide()
        if db.savedEmulate then
            C_CVar.SetCVar("GamePadEmulateShift", db.savedEmulate.shift or "none")
            C_CVar.SetCVar("GamePadEmulateCtrl", db.savedEmulate.ctrl or "none")
            db.savedEmulate = nil
        end
    end
    return true
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == "VeritasUI_Gamepad" then
        _G.VeritasUI_GamepadDB = _G.VeritasUI_GamepadDB or {}
        db = _G.VeritasUI_GamepadDB
        for k, v in pairs(defaults) do
            if db[k] == nil then db[k] = v end
        end
    elseif event == "PLAYER_LOGIN" then
        if db and db.enabled then Apply() end
    end
end)

SLASH_VERITASUIGAMEPAD1 = "/gamepad"
SLASH_VERITASUIGAMEPAD2 = "/gp"
SlashCmdList["VERITASUIGAMEPAD"] = function()
    if not db then return end
    db.enabled = not db.enabled
    if Apply() then
        VUI.Print(TAG, "Controller action bar " .. (db.enabled and VUI.COL.GREEN .. "on|r" or VUI.COL.RED .. "off|r")
            .. ".")
    else
        db.enabled = not db.enabled
    end
end

function VeritasUI_Gamepad_OnAddonCompartmentClick()
    SlashCmdList["VERITASUIGAMEPAD"]()
end

VUI.GamepadTest = { StorageSlot = StorageSlot, LayoutSnippet = LayoutSnippet, BindSnippet = BindSnippet,
    IsReserved = IsReserved, buttons = buttons, Apply = Apply, DB = function() return db end }
