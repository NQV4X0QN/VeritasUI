-- VUIGP_InputUtil: Forever's InputUtil interface-style code (forever Blizzard_SharedXML/InputUtil.lua:21-195 and
-- Mainline/InputUtil.lua), with one change: the current style is VeritasUI's controller switch, not
-- C_InputInterfaceStyle (Retail always reports keyboard and mouse -- probe 1 -- because it has no
-- InputDeviceInterfaceStyle CVar). VUIGP_InputUtil.SetGamepadUI(on) plays the transition Blizzard plays on
-- INPUT_DEVICE_INTERFACE_TRANSITION, so the ported code initializes and tears down exactly as it does in Forever.
-- Everything else falls through to Blizzard's own InputUtil.
local _, NS = ...
local Enum, assert, pairs, table, pcall, geterrorhandler = Enum, assert, pairs, table, pcall, geterrorhandler

local MKB, GAMEPAD = Enum.InputDeviceInterfaceType.Mkb, Enum.InputDeviceInterfaceType.Gamepad
local currentStyle = MKB

VUIGP_InputUtil = setmetatable({}, { __index = InputUtil })
local U = VUIGP_InputUtil

function U.GetCurrentInterfaceStyle() return currentStyle end
function U.IsGamepadUISupported() return true end
function U.IsGamepadUIEnabled() return currentStyle == GAMEPAD end
function U.IsMKBUIEnabled() return currentStyle == MKB end

local callbacks, callbacksHighPrio = {}, {}

local function HandleTransition(subscriber, scheme, newType, oldType)
    local transitioned = false
    local oldScheme = oldType ~= nil and scheme[oldType] or nil
    local newScheme = newType ~= nil and scheme[newType] or nil
    if oldScheme and oldScheme.Uninit then
        oldScheme.Uninit()
        transitioned = true
    end
    if newScheme then
        if newScheme.isSetup == false and newScheme.Setup then
            newScheme.Setup()
            newScheme.isSetup = true
        end
        if newScheme.Init then
            newScheme.Init(newScheme)
            transitioned = true
        end
    end
    if not transitioned and scheme.Default then
        scheme.Default(newType, oldType)
    end
end

local function GetCallbackTable(subscriber)
    if callbacksHighPrio[subscriber] ~= nil then return callbacksHighPrio end
    return callbacks
end

local function Construct(tbl, subscriber, style)
    tbl[subscriber] = tbl[subscriber] or {}
    if tbl[subscriber][style] == nil then
        tbl[subscriber][style] = { isSetup = false }
    end
end

local function RegisterInit(subscriber, style, callback)
    local tbl = GetCallbackTable(subscriber)
    Construct(tbl, subscriber, style)
    tbl[subscriber][style].Init = callback
    if style == currentStyle then callback() end
end

local function RegisterUninit(subscriber, style, callback)
    local tbl = GetCallbackTable(subscriber)
    Construct(tbl, subscriber, style)
    tbl[subscriber][style].Uninit = callback
end

local function RegisterSetup(subscriber, style, callback)
    local tbl = GetCallbackTable(subscriber)
    Construct(tbl, subscriber, style)
    tbl[subscriber][style].Setup = callback
    if style == currentStyle then
        callback()
        tbl[subscriber][style].isSetup = true
    end
end

function U.RegisterForInterfaceTransitions(subscriber, default)
    if callbacks[subscriber] == nil then
        callbacks[subscriber] = { Default = default }
    else
        assert(callbacks[subscriber].Default == default)
    end
end

function U.RegisterForHighPrioInterfaceTransitions(subscriber, default)
    if callbacksHighPrio[subscriber] == nil then
        callbacksHighPrio[subscriber] = { Default = default }
    else
        assert(callbacksHighPrio[subscriber].Default == default)
    end
end

function U.RegisterMKBInit(s, cb) RegisterInit(s, MKB, cb) end
function U.RegisterMKBUninit(s, cb) RegisterUninit(s, MKB, cb) end
function U.RegisterMKBSetup(s, cb) RegisterSetup(s, MKB, cb) end
function U.RegisterGamepadInit(s, cb) RegisterInit(s, GAMEPAD, cb) end
function U.RegisterGamepadUninit(s, cb) RegisterUninit(s, GAMEPAD, cb) end
function U.RegisterGamepadSetup(s, cb) RegisterSetup(s, GAMEPAD, cb) end

function U.RegisterInterfaceTransitionCallback(callback)
    table.insert(callbacks, { Default = callback })
end

-- Blizzard runs these through secureexecuterange; ours are AddOn code either way, so a plain loop that keeps going
-- past one subscriber's error, as secureexecuterange does.
local function RunAll(tbl, newType, oldType)
    for subscriber, scheme in pairs(tbl) do
        local ok, err = pcall(HandleTransition, subscriber, scheme, newType, oldType)
        if not ok then geterrorhandler()(err) end
    end
end

-- The touchpad moves the cursor only in the keyboard-and-mouse UI: CVar GamePadTouchCursorEnable, default 2 =
-- "enable in mkb ui / disable in gamepad ui" (Retail and Forever clients, KethoDoc CVars.lua). Retail's client always
-- sees the keyboard-and-mouse UI, so 2 is turned into 0 (a temporary value: the player's own stays saved) while ours
-- is on; 0 or 1 is the player's own choice.
-- MEASURED (owner, Mac, 2026-12-18): set once as the AddOn loads after a game start, 0 stops the slide and the press
-- still arrives as PADBACK (65ce7a7). In sessions where it was changed again (back to 2, or 0 again after a /reload:
-- e596bf4, a1d78ce, 37dd082) the press stopped until the game restarted. So it is changed only when it must: never
-- re-set when already 0 (ours from before a /reload, or the player's), dropped only when the Gamepad UI is off.
local function SetTouchCursor(gamepadUI)
    pcall(function()
        local db = _G.VeritasUI_GamepadDB
        if not db then return end
        local value = GetCVar("GamePadTouchCursorEnable")
        if gamepadUI then
            if value == "2" then
                C_CVar.SetTempCVar("GamePadTouchCursorEnable", "0")
                db.touchCursorOff = true
            end
        elseif db.touchCursorOff then
            if value == "0" then C_CVar.RemoveTempCVar("GamePadTouchCursorEnable") end
            db.touchCursorOff = nil
        end
    end)
end

function U.SetGamepadUI(on)
    local newStyle = on and GAMEPAD or MKB
    SetTouchCursor(newStyle == GAMEPAD)
    if newStyle == currentStyle then return end
    local oldStyle = currentStyle
    currentStyle = newStyle
    SetTouchCursor(newStyle == GAMEPAD)
    RunAll(callbacksHighPrio, newStyle, oldStyle)
    RunAll(callbacks, newStyle, oldStyle)
end

NS.InputUtil = U
