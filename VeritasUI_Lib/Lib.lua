-- VeritasUI_Lib / Lib.lua
-- Shared utilities for all VeritasUI addons.
-- Access from any addon:  local VUI = _G.VeritasUI

if _G.VeritasUI then return end   -- guard against double-load

----------------------------------------------------------------
--  Localize hot globals
----------------------------------------------------------------
local _G             = _G
local ipairs         = ipairs
local pcall, type    = pcall, type
local next           = next
local math_abs       = math.abs
local format         = string.format
local CreateFrame    = CreateFrame
local C_Timer        = C_Timer
local InCombatLockdown = InCombatLockdown

-- Mouse-focus compatibility shim.  Probed live on this client: the legacy
-- GetMouseFocus global is GONE - type(GetMouseFocus) is "nil" and calling it
-- raises "attempt to call a nil value" - so the GetMouseFoci() branch is the
-- only live path and the `GetMouseFocus or` half is the dead one.  Kept in that
-- direction anyway: it costs one load-time truth test and keeps working if the
-- global ever returns.  DO NOT collapse this to a bare GetMouseFocus call.
-- VUI.HookPlayerFrameFade's hover test reads it from a 10 Hz ticker
-- (PLAYER_FRAME_HOVER_POLL_RATE = 0.10; the note above that constant says 10 Hz
-- too), and Interface hooks the player frame in normal play, so a nil call would
-- error TEN times a second for as long as the frame is faded in — and that ticker
-- keeps no handle, so it cannot be cancelled short of /reload.
--
-- ⚠ CORRECTED v1.13.8: this said "5 Hz" and "five times a second". It understated the
-- blast radius of the exact hazard this block exists to reason about, by half.
local GetMouseFocus  = GetMouseFocus or function()
    local frames = GetMouseFoci()
    return frames and frames[1]
end

----------------------------------------------------------------
--  Namespace
----------------------------------------------------------------
local VUI = {}
_G.VeritasUI = VUI
VUI.VERSION = "1.94.0"
-- WoW Forever (game type camelot): one codebase serves both games, and a module drops what Forever lacks.
-- MEASURED in Forever 1.60.1.70790 (owner's /vui forever probe, 2026-11-04): WOW_PROJECT_ID = 18 =
-- WOW_PROJECT_CAMELOT (Blizzard_ProjectConstants/Camelot/ProjectConstants.lua:1-2). Retail defines only
-- MAINLINE and CLASSIC (Gethe live 12.1.5.70783, Blizzard_ProjectConstants/ProjectConstants.lua:1-2), so
-- this is false there.
VUI.IS_FOREVER = _G.WOW_PROJECT_CAMELOT ~= nil and _G.WOW_PROJECT_ID == _G.WOW_PROJECT_CAMELOT
-- Diagnostic gate.  When true, opt-in error prints surface from
-- normally-silent paths (currently: the pcall failures caught in the
-- VUI.CombatQueue drain handler, below).  Off by default to avoid clutter;
-- toggle at runtime via /vui debug (or /ah debug, kept as an alias) or
-- /run VeritasUI.debug = true, then reproduce the issue.
VUI.debug = false

-- Whether the frame under the mouse is `frame` or something inside it (any of the frames the game reports under
-- the cursor, so one that passes mouse motion through still counts). For row highlights that must stay lit while
-- the mouse moves across the row's own controls (Advanced Options and Priority Rotation rows, 2026-11-27).
-- ⚠ Every GetParent is pcall'd and the walk is capped: the focus can be a forbidden object (House Editor pins,
-- measured in Priority Rotation's SpellbookOpener, audit P1) whose widget calls raise from addon code.
local FOCUS_WALK_MAX_DEPTH = 8
function VUI.MouseIsWithin(frame)
    if not frame then return false end
    local foci = GetMouseFoci and GetMouseFoci()
    if type(foci) ~= "table" then foci = { GetMouseFocus() } end
    for _, f in ipairs(foci) do
        local depth = 0
        while f and depth < FOCUS_WALK_MAX_DEPTH do
            if f == frame then return true end
            if not f.GetParent then break end
            local ok, parent = pcall(f.GetParent, f)
            if not ok then break end
            f = parent
            depth = depth + 1
        end
    end
    return false
end

----------------------------------------------------------------
--  Print helpers
----------------------------------------------------------------
-- Timestamps on VeritasUI's own lines (v1.31.0). Quality of Life's "Timestamp Every Message"
-- turns this on; Blizzard's message filters never see these lines, because print() writes to the
-- chat window directly instead of sending a chat event. Same format as Blizzard's Chat Timestamps
-- option (ChatFrameUtil.GetTimestampFormat + TimeUtil.BetterDate); nothing when that is None.
local printStamps = false

function VUI.SetPrintTimestamps(on)
    printStamps = on and true or false
end

local function PrintStamp()
    if not printStamps then return "" end
    local get = _G.ChatFrameUtil and _G.ChatFrameUtil.GetTimestampFormat
    local fmt = get and get()
    if not (fmt and _G.TimeUtil and _G.TimeUtil.BetterDate) then return "" end
    local ok, stamp = pcall(_G.TimeUtil.BetterDate, fmt, time())
    return (ok and type(stamp) == "string") and stamp or ""
end

-- Blizzard's named colours as |c codes (owner's standard, 2026-11-01: never hand-picked colours). Read from
-- Blizzard's own ColorMixin constants (SharedColorConstants; WrapTextInColorCode as Blizzard uses it, e.g.
-- ChatFrameOverrides.lua:256). The fallbacks are those constants' values, used only if one is missing.
local function ColorCode(c, fallback)
    if type(c) == "table" and c.WrapTextInColorCode then
        local ok, s = pcall(c.WrapTextInColorCode, c, "")
        if ok and type(s) == "string" and #s >= 10 then return s:sub(1, 10) end
    end
    return fallback
end
VUI.COL = {
    NORMAL    = ColorCode(_G.NORMAL_FONT_COLOR,    "|cffffd100"),   -- gold
    HIGHLIGHT = ColorCode(_G.HIGHLIGHT_FONT_COLOR, "|cffffffff"),   -- white
    YELLOW    = ColorCode(_G.YELLOW_FONT_COLOR,    "|cffffff00"),
    RED       = ColorCode(_G.RED_FONT_COLOR,       "|cffff2020"),
    GREEN     = ColorCode(_G.GREEN_FONT_COLOR,     "|cff20ff20"),
    GRAY      = ColorCode(_G.GRAY_FONT_COLOR,      "|cff808080"),
    DISABLED  = ColorCode(_G.DISABLED_FONT_COLOR,  "|cff7f7f7f"),
    ORANGE    = ColorCode(_G.ORANGE_FONT_COLOR,    "|cffff7f3f"),
    LIGHTBLUE = ColorCode(_G.LIGHTBLUE_FONT_COLOR, "|cff8080ff"),
    BRIGHTBLUE = ColorCode(_G.BRIGHTBLUE_FONT_COLOR, "|cff3399ff"),
}

function VUI.Print(tag, msg)
    print(PrintStamp() .. format(VUI.COL.BRIGHTBLUE .. "[%s]|r %s", tag, msg))
end

-- On/off print for settings that require a /reload to apply (Interface's
-- hooksecurefunc-based features — see the POLICY block in Interface.lua).
function VUI.PrintOnOff(tag, label, state)
    local word = state and VUI.COL.GREEN .. "turned on|r" or VUI.COL.RED .. "turned off|r"
    VUI.Print(tag, label .. " " .. word .. " — " .. VUI.COL.YELLOW .. "/reload|r to apply.")
end

-- On/off print for settings that apply IMMEDIATELY (QoL's v1.6.28
-- mid-session-apply pattern, AH tooltip toggles).  The "/reload to apply"
-- suffix dates to v1.2.0 when every setting genuinely needed one; telling
-- users to /reload for a live-apply toggle was wrong for nine settings
-- across two modules.
function VUI.PrintOnOffLive(tag, label, state)
    local word = state and VUI.COL.GREEN .. "turned on|r" or VUI.COL.RED .. "turned off|r"
    VUI.Print(tag, label .. " " .. word .. ".")
end

----------------------------------------------------------------
--  SmoothFade  (per-frame, self-cancelling)
--
--  Each frame gets a single entry in fadeFrames.  Starting a
--  new fade always replaces any in-progress fade, avoiding the
--  conflict bugs with Blizzard's global UIFrameFade table.
--
--  Exposed as VUI.SmoothFade for all modules.
----------------------------------------------------------------
local fadeFrames = {}
local fadeDriver = CreateFrame("Frame")

fadeDriver:SetScript("OnUpdate", function(_, elapsed)
    local f, info = next(fadeFrames)
    while f do
        local nxt = next(fadeFrames, f)
        info.timer = info.timer + elapsed
        if info.timer >= info.duration then
            f:SetAlpha(info.target)
            fadeFrames[f] = nil
        else
            local pct = info.timer / info.duration
            f:SetAlpha(info.start + (info.target - info.start) * pct)
        end
        f = nxt
        if f then info = fadeFrames[f] end
    end
    if not next(fadeFrames) then fadeDriver:Hide() end
end)
fadeDriver:Hide()

local function SmoothFade(frame, duration, targetAlpha)
    local cur = frame:GetAlpha()
    if math_abs(cur - targetAlpha) < 0.01 then
        frame:SetAlpha(targetAlpha)
        fadeFrames[frame] = nil
        return
    end
    fadeFrames[frame] = {
        start    = cur,
        target   = targetAlpha,
        duration = duration,
        timer    = 0,
    }
    fadeDriver:Show()
end

VUI.SmoothFade = SmoothFade

----------------------------------------------------------------
--  Safe frame hide / suppress
--
--  SuppressFrame is idempotent — safe to call multiple times
--  on the same frame without stacking hooks.
----------------------------------------------------------------
function VUI.SafeHide(f)
    if not f then return end
    f:SetAlpha(0)
    if not InCombatLockdown() then
        f:Hide()
    else
        VUI.CombatQueue.Add(function() f:SetAlpha(0); f:Hide() end)
    end
end

function VUI.SuppressFrame(f)
    if not f or f._vui_suppressed then return end
    f._vui_suppressed = true
    VUI.SafeHide(f)
    local function Rehide(self)
        self:SetAlpha(0)
        if not InCombatLockdown() then
            self:Hide()
        else
            -- Combat-locked Show: alpha 0 hides it visually, but the
            -- frame is still :IsShown() and re-asserts on layout passes.
            -- Defer the Hide until PLAYER_REGEN_ENABLED.  IsShown guard
            -- handles the case where Blizzard already hid the frame
            -- itself between Show and the queue drain.
            VUI.CombatQueue.Add(function()
                if self:IsShown() then self:Hide() end
            end)
        end
    end
    hooksecurefunc(f, "Show", Rehide)
    -- ⚠ SetShown is a SEPARATE route: it does not call the frame's Show, so the hook above never
    -- sees it. Blizzard's property buttons (voice/channels, mute, deafen) re-show themselves this
    -- way (PropertyBindingMixin.lua:120-123), and until v1.17.14 they came back at alpha 0 --
    -- invisible but still clickable (suite-wide audit S1).
    if f.SetShown then
        hooksecurefunc(f, "SetShown", function(self, shown)
            if shown then Rehide(self) end
        end)
    end
end

-- A button of ours beside the minimap (Quality of Life's Trainer and Great Vault buttons) is a CHILD of the minimap's
-- container frame, as the minimap itself is, so the minimap's Edit Mode box covers it as it covers Blizzard's pieces.
-- MEASURED (owner, Forever, 2026-12-13): a button parented to UIParent drew over the box at every level tried (MEDIUM /
-- 1, LOW / 999, LOW / 3 -- Blizzard's Tracking button is LOW / 3 and is covered), and the same button reparented into
-- MinimapCluster was covered at once. MinimapCluster.MinimapContainer, not MinimapCluster: the cluster lays itself out
-- from its children (MinimapCluster inherits ResizeLayoutFrame, forever Blizzard_Minimap/Mainline/Minimap.xml:3;
-- BaseLayoutMixin:AddLayoutChildren reads each child's ignoreInLayout, Blizzard_SharedXML/LayoutFrame.lua:35-41), so
-- a child of ours there would either change its size or need a field of ours that Blizzard's Edit Mode layout reads
-- (landmine 114's family). The container is a plain frame (Minimap.xml:47), the map inside it is covered by the box.
-- UIParent if there is no minimap container.
function VUI.MinimapButtonParent()
    local c = _G.MinimapCluster
    return (c and c.MinimapContainer) or UIParent
end

-- The scale and alpha that make a child of `parent` look like `ref` (a frame under the same cluster): the ratio of
-- their effective values, so nothing is counted twice now that the button inherits its parent's.
function VUI.RelativeScaleAlpha(ref, parent)
    parent = parent or UIParent
    local ps, pa = parent:GetEffectiveScale(), parent:GetEffectiveAlpha()
    local scale = (ps and ps > 0) and ref:GetEffectiveScale() / ps or 1
    local alpha = (pa and pa > 0.001) and math.min(1, ref:GetEffectiveAlpha() / pa) or ref:GetAlpha()
    return scale, alpha
end

----------------------------------------------------------------
--  HookHoverFade  (MicroMenu, action bars, etc.)
--
--  Always-on 10 Hz poll that checks IsMouseOver on the target AND
--  all direct children via a cached array, handling Edit Mode layouts
--  where buttons extend beyond the parent bar frame's bounds.  Only
--  the parent's OnEnter is hooked for instant fade-in within its own
--  bounds — child frames (ActionButtons) are NOT hooked to avoid
--  tainting their execution context, which causes Midnight Secret
--  Value errors in Delves/M+/raids (WoWUIBugs #783-adjacent).
--  150ms grace period prevents flicker between adjacent children.
--
--  Uses SmoothFade to avoid Blizzard UIFrameFade table conflicts.
----------------------------------------------------------------
local HOVER_FADE_IN   = 0.2
local HOVER_FADE_OUT  = 0.5
local HOVER_FADE_POLL_RATE = 0.1    -- ~10 Hz always
local HOVER_LEAVE_GRACE = 0.15 -- seconds after last "not over" before fading

-- Fade Delay (Interface's slider, v1.25.0): how long a faded element stays up after it no longer
-- needs to show, before it starts fading. ONE value for the hover and player-frame faders so they
-- behave alike. Each keeps its own built-in delay as a floor (hover 0.15 s, player frame 0.5 s),
-- so 0 means exactly the behaviour before the slider existed. Interface's chat tabs are left off
-- it on purpose: Blizzard fades the chat window on its own timing (Interface.lua, HideAllTabs).
-- Read at the moment a fade is about to start, so a change applies at once, without /reload.
local FADE_DELAY_MAX = 5
local fadeDelay = 0

function VUI.SetFadeDelay(seconds)
    seconds = tonumber(seconds) or 0
    if seconds < 0 then seconds = 0 elseif seconds > FADE_DELAY_MAX then seconds = FADE_DELAY_MAX end
    fadeDelay = seconds
end

function VUI.GetFadeDelay()
    return fadeDelay
end

-- Faded opacity (Interface's per-fade sliders, v1.40.0): how much of a faded element still shows,
-- 0-1. The hover and player-frame faders take an optional getter and read it every time they fade
-- out, and while faded they follow a change at once, so a slider applies without /reload.
-- No getter, or a bad value, is 0: fully hidden, the behaviour before the sliders.
local function FadedAlpha(getter)
    if not getter then return 0 end
    local ok, a = pcall(getter)
    a = ok and tonumber(a) or 0
    if a < 0 then return 0 elseif a > 1 then return 1 end
    return a
end
VUI.FadedAlpha = FadedAlpha

-- Fade Together (v1.76.0, owner's request): hovering one linked fade brings in every linked fade. Each fader
-- registers a PROBE under its link key -- "is the mouse on me", read from geometry only, so linking spreads
-- hover alone and never combat, flying or any other reason to show (owner's choice). Interface says which keys
-- are linked (VUI.SetFadeLinks); a fader then also shows while VUI.FadeLinkHovered(itsKey) is true.
-- Read once per frame: every fader's 10 Hz poll asks, so the answer is cached by GetTime().
local linkProbes = {}            -- [key] = { probe, ... }
local linkIsOn = function() return false end
local linkInCombat = function() return false end
local linkCacheTime, linkCacheValue = nil, false

-- isOn(key): is this fade linked. inCombat() (optional, v1.76.0 Show in Combat): while it is true and the player
-- is in combat, every linked fade counts as shown -- the one shared reason besides hover (owner's choice).
function VUI.SetFadeLinks(isOn, inCombat)
    linkIsOn = type(isOn) == "function" and isOn or function() return false end
    linkInCombat = type(inCombat) == "function" and inCombat or function() return false end
    linkCacheTime = nil
end

function VUI.RegisterFadeLink(key, probe)
    if not (key and probe) then return end
    local list = linkProbes[key]
    if not list then list = {}; linkProbes[key] = list end
    list[#list + 1] = probe
end

-- Attachments (v1.76.0, owner: moving from the Guild button up to Quality of Life's online list let the linked
-- bars fade): a frame that belongs to a fade without being its child -- the online list for the micro menu, the
-- Great Vault button for the minimap alerts. The mouse on one counts as on that fade: HookHoverFade's own hover
-- test reads it, so the fade itself stays, and so does every fade linked to it. Any addon may register one.
local attachProbes = {}          -- [key] = { probe, ... }

function VUI.RegisterFadeAttachment(key, probe)
    if not (key and probe) then return end
    local list = attachProbes[key]
    if not list then list = {}; attachProbes[key] = list end
    list[#list + 1] = probe
end

function VUI.FadeAttachmentHovered(key)
    local list = key and attachProbes[key]
    if not list then return false end
    for i = 1, #list do
        local ok, h = pcall(list[i])
        if ok and h then return true end
    end
    return false
end

local function AnyLinkedHovered()
    local now = GetTime()
    if linkCacheTime == now then return linkCacheValue end
    local hit = false
    for key, list in pairs(linkProbes) do
        local okOn, on = pcall(linkIsOn, key)
        if okOn and on then
            for i = 1, #list do
                local ok, h = pcall(list[i])
                if ok and h then hit = true; break end
            end
            if not hit and VUI.FadeAttachmentHovered(key) then hit = true end
        end
        if hit then break end
    end
    linkCacheTime, linkCacheValue = now, hit
    return hit
end

-- True while `key` is linked and the mouse is on any linked fade (its own included), or, with Show in Combat on,
-- while the player is in combat.
function VUI.FadeLinkHovered(key)
    if not key then return false end
    local okOn, on = pcall(linkIsOn, key)
    if not (okOn and on) then return false end
    local okC, combat = pcall(linkInCombat)
    if okC and combat and InCombatLockdown() then return true end
    return AnyLinkedHovered()
end

-- Widgets that belong to a bar but are NOT direct children of it.
--
-- Spell flyouts — Pet Utility, mage teleports, profession tools, warlock demons —
-- open ABOVE the button that spawned them. Neither the bar nor its direct children
-- report the mouse while the cursor is inside one, so the grace period expired and
-- the bar faded mid-interaction, taking the flyout's icons with it (they inherit
-- the bar's alpha). Reported 2026-07-28 against Pet Utility.
--
-- Handled TWO ways on purpose. Which one applies depends on whether Blizzard
-- parents the flyout onto the spawning button or onto UIParent, and that was not
-- verified before shipping, so neither is relied on alone:
--   1. IsMouseOverDescendant — walks the parent chain of whatever is under the
--      cursor. Catches a descendant at any depth with no frame name to get wrong,
--      and covers future nested widgets for free.
--   2. IsMouseOverFlyout — tests the flyout by global name, for the case where it
--      is parented outside the bar. Existence-guarded, so a wrong or renamed
--      global does nothing instead of erroring.
-- If BOTH miss, `/vui hover` dumps the real parent chain so the gap is one
-- measurement away rather than another guess.
local HOVER_FLYOUT_GLOBALS = { "SpellFlyout", "PetActionBarFlyout" }
local HOVER_WALK_MAX_DEPTH = 8   -- flyoutButton → flyout → actionButton → bar is 4

-- shouldStayVisible: while it returns true the target is shown in full (Edit Mode: audit 2026-12-11 C6, owner-
--   measured -- a bar at 0% showed only Edit Mode's blue box, because this used to FREEZE the fade where it was and
--   Blizzard's Edit Mode never raises a system's alpha itself, EditModeSystemTemplates.lua forever). When it turns
--   false the target fades as after a hover (grace, then out).
-- shouldShow (v1.39.0): while it returns true the target fades IN and stays, exactly as if hovered
--   (combat, flying, or the option being turned off live). nil = hover only, as before.
-- noEnterHook (v1.39.0): skip the OnEnter hook and rely on the 10 Hz poll alone. Used for Action
--   Bar 1, whose frame is the most taint-sensitive bar in the game (landmine: never HookScript a
--   secure Blizzard frame); fade-in then starts within 0.1 s instead of at once.
-- fadedAlpha (v1.40.0): getter for the faded opacity (see FadedAlpha). nil = 0, as before.
-- linkKey (v1.76.0): Fade Together key (VUI.RegisterFadeLink). nil = never linked.
function VUI.HookHoverFade(target, shouldStayVisible, shouldShow, noEnterHook, fadedAlpha, linkKey)
    if not target then return end
    local faded = FadedAlpha(fadedAlpha)

    local function IsLocked()
        return shouldStayVisible and shouldStayVisible()
    end

    local function IsForced()
        return IsLocked() or (shouldShow and shouldShow()) or (linkKey ~= nil and VUI.FadeLinkHovered(linkKey))
    end

    -- Hooked while it must be shown (turned on mid-fight, or while flying): no drop to 0 and back.
    if not IsForced() then target:SetAlpha(faded) end

    -- Check target and all direct children — handles Edit Mode layouts
    -- where buttons extend beyond the parent bar frame's bounds.
    -- Short-circuits on target:IsMouseOver() (common case for MicroMenu).
    -- Children are cached to avoid table allocation on every poll tick;
    -- the cache is rebuilt when RefreshChildren is called (e.g. after
    -- Edit Mode exit changes the bar layout).
    local childCache = { target:GetChildren() }

    local function RefreshChildren()
        childCache = { target:GetChildren() }
    end

    -- Declared ABOVE IsMouseOverAny because that closure reads `hovered`. A local
    -- declared BELOW a closure that references it is captured as a nil GLOBAL at
    -- closure-creation time — the trap that silently broke /way. Do not move these
    -- back down.
    local hovered    = false
    local graceSince = nil

    local function IsMouseOverDescendant()
        local f = GetMouseFocus and GetMouseFocus()
        local depth = 0
        while f and depth < HOVER_WALK_MAX_DEPTH do
            if f == target then return true end
            if not f.GetParent then return false end
            local ok, parent = pcall(f.GetParent, f)
            if not ok then return false end
            f = parent
            depth = depth + 1
        end
        return false
    end

    local function IsMouseOverFlyout()
        for i = 1, #HOVER_FLYOUT_GLOBALS do
            local fo = _G[HOVER_FLYOUT_GLOBALS[i]]
            if fo and fo.IsShown and fo.IsMouseOver
               and fo:IsShown() and fo:IsMouseOver() then
                return true
            end
        end
        return false
    end

    local function IsMouseOverAny()
        if target:IsMouseOver() then return true end
        for i = 1, #childCache do
            local child = childCache[i]
            if child:IsVisible() and child:IsMouseOver() then return true end
        end
        -- Something that belongs to this fade but is not its child (attachments above): counts as this fade.
        if linkKey and VUI.FadeAttachmentHovered(linkKey) then return true end
        -- Extended-widget checks run ONLY while the bar is already visible. A
        -- flyout cannot be opened without first hovering the bar, so on the faded
        -- path these could only burn work — and GetMouseFoci allocates a table per
        -- call, which is exactly the per-tick churn the child cache above exists to
        -- avoid. This keeps the idle cost identical to before.
        if not hovered then return false end
        return IsMouseOverDescendant() or IsMouseOverFlyout()
    end

    -- Fade Together: the mouse on this frame. Only while it is shown -- a hidden bar (no pet out) has a rect too.
    if linkKey then
        VUI.RegisterFadeLink(linkKey, function() return target:IsVisible() and IsMouseOverAny() end)
    end

    local poll       = CreateFrame("Frame")

    local function FadeOut()
        if not IsLocked() and not IsForced() and not IsMouseOverAny() then
            hovered    = false
            graceSince = nil
            faded      = FadedAlpha(fadedAlpha)
            SmoothFade(target, HOVER_FADE_OUT, faded)
        end
    end

    local function FadeIn()
        if not hovered then
            hovered    = true
            graceSince = nil
            SmoothFade(target, HOVER_FADE_IN, 1)
        end
    end

    -- Poll: always active at 10 Hz.  Detects both hover-start (for
    -- child buttons that extend beyond the parent bar's bounds) and
    -- hover-end (with grace period to prevent flicker).  Only the
    -- parent bar's OnEnter is hooked for instant fade-in within its
    -- bounds — child ActionButtons are NOT hooked, avoiding taint
    -- propagation that causes Secret Value errors in Midnight Delves.
    poll:SetScript("OnUpdate", function(self, elapsed)
        self._t = (self._t or 0) + elapsed
        if self._t < HOVER_FADE_POLL_RATE then return end
        self._t = 0
        if IsForced() or IsMouseOverAny() then
            graceSince = nil
            if not hovered then FadeIn() end
        elseif hovered then
            local now = GetTime()
            if not graceSince then
                graceSince = now
            elseif now - graceSince >= math.max(HOVER_LEAVE_GRACE, fadeDelay) then
                FadeOut()
            end
        elseif fadedAlpha then
            -- Faded, and the opacity slider moved: follow it.
            local a = FadedAlpha(fadedAlpha)
            if math_abs(a - faded) > 0.001 then
                faded = a
                SmoothFade(target, HOVER_FADE_OUT, a)
            end
        end
    end)

    -- Instant fade-in on the parent bar frame only.  Child buttons
    -- are detected by the poll to avoid tainting ActionButton frames.
    if not noEnterHook then target:HookScript("OnEnter", FadeIn) end

    return FadeOut, RefreshChildren
end

----------------------------------------------------------------
--  HookPlayerFrameFade
--
--  Single Evaluate() re-checks ALL conditions as a flat OR.
--  Health: UnitHealth returns a Secret Value in Midnight, so
--  we use event-timing — UNIT_HEALTH fires every regen tick
--  while below max; silence for HEALTH_IDLE_TIME → assume full.
--
--  Returns:  Evaluate, HealthPing
----------------------------------------------------------------
local FADE_IN_TIME     = 0.20
local FADE_OUT_TIME    = 0.50
local FADE_OUT_DELAY   = 0.50
local HEALTH_IDLE_TIME = 3.0
-- 10 Hz, matching HOVER_FADE_POLL_RATE. Was 0.20 and ran ONLY while the frame was
-- visible, with OnEnter waking it; now always-on, so it must be responsive enough to
-- replace that hook without the fade-in feeling laggy.
local PLAYER_FRAME_HOVER_POLL_RATE  = 0.10

-- fadedAlpha (v1.40.0): optional getter for the faded opacity, as in HookHoverFade.
-- holdRef (v1.63.0): optional; while it returns true the frame stays shown (Interface: a resource still filling
-- or draining after combat, read from its value when the game lets us).
-- linkKey (v1.76.0): Fade Together key, as in HookHoverFade.
function VUI.HookPlayerFrameFade(frame, inCombatRef, fadedAlpha, holdRef, linkKey)
    if not frame then return end
    local faded = FadedAlpha(fadedAlpha)
    frame:SetAlpha(faded)

    local delayTimer, healthTimer
    local wasShowing   = false
    local healthActive = false

    -- ⚠ EVERY widget call on the mouse-focus object must be pcall'd, and the walk
    -- must be depth-capped.  Both were missing until v1.14.10 and both bit.
    --
    -- Measured 2026-08-15 (owner, House Editor): with the cursor on a room plaque the
    -- focus was `Button <Blizzard_HouseEditorLayoutMode.lua:193>` — a HousingLayoutPin,
    -- which is a FORBIDDEN object.  `focus.GetParent` is a plain table read and
    -- succeeds; `focus:GetParent()` is a widget C call and raises "Attempt to access
    -- forbidden object from code tainted by an AddOn".  Our code is tainted by
    -- definition (this runs from an addon-created ticker), so there is no taint leak to
    -- chase here — a forbidden object simply cannot be touched by addon code at all,
    -- and the only correct move is to stop walking.
    --
    -- Blast radius was the 10 Hz ticker at the end of this function: the error's Count climbed by ten
    -- a second for as long as the cursor rested on the pin, and each throw aborted
    -- Evaluate() mid-flight, so the fade stopped being re-evaluated while it happened.
    --
    -- This is now the same shape as HookHoverFade's IsMouseOverDescendant (above),
    -- which has had the pcall and the cap since it was written.  IsHovered was the
    -- inconsistency, not the pattern.  Returning false on an inaccessible chain is
    -- deliberate: if we cannot see the chain we cannot claim a hover, and a cursor
    -- parked on House Editor furniture is not a cursor on the player frame.
    local function IsHovered()
        local p = GetMouseFocus()
        local depth = 0
        while p and depth < HOVER_WALK_MAX_DEPTH do
            if p == frame then return true end
            if not p.GetParent then return false end
            local ok, parent = pcall(p.GetParent, p)
            if not ok then return false end
            p = parent
            depth = depth + 1
        end
        return false
    end

    local function ShouldShow()
        return inCombatRef() or healthActive or IsHovered() or (holdRef ~= nil and holdRef() == true)
            or (linkKey ~= nil and VUI.FadeLinkHovered(linkKey))
    end
    if linkKey then
        VUI.RegisterFadeLink(linkKey, function() return frame:IsVisible() and IsHovered() end)
    end


    local function DoFadeOut()
        delayTimer = nil
        if not ShouldShow() then
            faded = FadedAlpha(fadedAlpha)
            SmoothFade(frame, FADE_OUT_TIME, faded)
            wasShowing = false
        end
    end

    local function Evaluate()
        if ShouldShow() then
            if delayTimer then delayTimer:Cancel(); delayTimer = nil end
            if not wasShowing then
                SmoothFade(frame, FADE_IN_TIME, 1)
                wasShowing = true
            end
        elseif wasShowing and not delayTimer then
            delayTimer = C_Timer.NewTimer(math.max(FADE_OUT_DELAY, fadeDelay), DoFadeOut)
        elseif not wasShowing and fadedAlpha then
            -- Faded, and the opacity slider moved: follow it.
            local a = FadedAlpha(fadedAlpha)
            if math_abs(a - faded) > 0.001 then
                faded = a
                SmoothFade(frame, FADE_OUT_TIME, a)
            end
        end
    end

    local function HealthPing()
        if healthTimer then healthTimer:Cancel(); healthTimer = nil end
        if not healthActive then
            healthActive = true
            Evaluate()
        end
        healthTimer = C_Timer.NewTimer(HEALTH_IDLE_TIME, function()
            healthTimer = nil
            healthActive = false
            Evaluate()
        end)
    end

    -- ⚠ DO NOT HookScript this frame. Until v1.12.3 hover was driven by
    -- HookScript("OnEnter"/"OnLeave") on the frame itself, with the poll running only
    -- while it was visible.
    --
    -- ⚠ CORRECTED v1.13.8: this used to call that "the one place in this suite that
    -- hooked a secure Blizzard frame's mouse scripts". It is not. HookHoverFade still
    -- does exactly that (its target:HookScript("OnEnter")) — on MicroMenu and on up to
    -- seven MultiBar* containers (Interface's two VUI.HookHoverFade calls). That hooking
    -- is DELIBERATE and documented (parent containers yes, child ActionButtons never — see
    -- HookHoverFade's header, its poll, and the note on its OnEnter hook); only the "one
    -- place" claim was false. It matters because a reader trusting it would believe no
    -- secure mouse-script hooks remain and would not think to look at HookHoverFade's
    -- OnEnter hook when the next ADDON_ACTION_FORBIDDEN names VeritasUI_Lib.
    --
    -- What IS unique about PlayerFrame: it is the one place where hooking was ABANDONED
    -- in favour of polling. It is the same shape as the documented
    -- ActionButton trap: hooking a secure frame's OnEnter taints its execution
    -- context, and Blizzard's own code on that frame then runs tainted. HookHoverFade
    -- polls instead of hooking child ActionButtons for exactly this reason —
    -- PlayerFrame was the inconsistency, and it is the single most
    -- targeting-sensitive frame in the game: its own code calls protected targeting
    -- functions.
    --
    -- Motivating evidence (NOT proof — recorded honestly): on 2026-07-28 a
    -- ADDON_ACTION_FORBIDDEN naming VeritasUI_Lib fired for ClearTarget() during
    -- ordinary mounted travel. Nothing in this suite calls ClearTarget, so it was
    -- taint propagation, and of every Blizzard frame Lib touches, PlayerFrame is the
    -- ONLY one whose own code does targeting.
    --
    -- The poll is now ALWAYS ON, because the OnEnter hook was load-bearing: the old
    -- ticker only ran while the frame was already visible, so with the hook removed
    -- and the old gating kept, a faded frame would never have come back on hover.
    -- No handle kept: this runs for the session, exactly like HookHoverFade's poll.
    C_Timer.NewTicker(PLAYER_FRAME_HOVER_POLL_RATE, Evaluate)

    return Evaluate, HealthPing
end

----------------------------------------------------------------
--  CombatQueue  — deferred actions executed on REGEN_ENABLED
----------------------------------------------------------------
VUI.CombatQueue = {}
local queue = {}

function VUI.CombatQueue.Add(fn)
    if not InCombatLockdown() then
        fn()
    else
        queue[#queue + 1] = fn
    end
end

local cqFrame = CreateFrame("Frame")
cqFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
cqFrame:SetScript("OnEvent", function()
    local pending = queue
    queue = {}
    for _, fn in ipairs(pending) do
        -- Errors inside queued closures are caught (the queue must
        -- always finish draining; one bad action shouldn't strand the
        -- rest in combat-locked state).  Surface failures only when
        -- VUI.debug is on so users can reproduce silent CombatQueue
        -- bugs by flipping the flag and triggering the path again.
        local ok, err = pcall(fn)
        if not ok and VUI.debug then
            print(VUI.COL.RED .. "[VeritasUI]|r CombatQueue error: "
                .. tostring(err))
        end
    end
end)

----------------------------------------------------------------
--  Built frames — lets an optional module restyle frames the suite creates
----------------------------------------------------------------
-- A module calls VUI.AnnounceFrame(key, frame) once it has finished building a frame that
-- another addon might want to restyle. VUI.OnFrameBuilt(key, fn) runs fn(frame) for every
-- frame announced under `key`, including any announced before it was called, so neither side
-- depends on load or login order. Nothing listens unless an optional module registers; none
-- ships since VeritasUI_ElvUI was retired in v1.35.0 (kept so a revival needs no other changes),
-- so an announcement is a table insert.
--
-- A listener error is reported through WoW's error handler and does not interrupt the module
-- that announced the frame.
local builtFrames, builtListeners = {}, {}

local function RunListener(fn, frame)
    local handler = geterrorhandler and geterrorhandler()
    if handler then xpcall(fn, handler, frame) else pcall(fn, frame) end
end

function VUI.AnnounceFrame(key, frame)
    if not (key and frame) then return end
    local list = builtFrames[key]
    if not list then list = {}; builtFrames[key] = list end
    list[#list + 1] = frame
    for _, fn in ipairs(builtListeners[key] or {}) do RunListener(fn, frame) end
end

function VUI.OnFrameBuilt(key, fn)
    if not (key and type(fn) == "function") then return end
    local list = builtListeners[key]
    if not list then list = {}; builtListeners[key] = list end
    list[#list + 1] = fn
    for _, frame in ipairs(builtFrames[key] or {}) do RunListener(fn, frame) end
end

----------------------------------------------------------------
--  Unavailable options — another addon owns the part of the screen an option changes
----------------------------------------------------------------
-- VUI.SetOptionUnavailable says an option of `addonName` cannot work alongside another addon,
-- and must be called before the owning module builds its options page. The owning module then
-- skips that feature and shows the option greyed out with `reason` in its tooltip. The saved
-- value is never touched, so the option comes back as it was without that addon. ⚠ IN USE:
-- Quality of Life calls it for its own /way option when TomTom is installed (at PLAYER_LOGIN,
-- before InitializeOptions), and Conflicts.lua for options another AddOn is already
-- doing (v1.79.0). A retired VeritasUI module (v1.35.0) was the other caller.
local unavailableOptions = {}

function VUI.SetOptionUnavailable(addonName, key, reason)
    if not (addonName and key) then return end
    unavailableOptions[addonName] = unavailableOptions[addonName] or {}
    unavailableOptions[addonName][key] = reason or true
end

-- Returns the reason (or true) when the option is unavailable, nil when it is available.
-- First marks what other AddOns are already doing (Conflicts.lua, v1.79.0).
function VUI.OptionUnavailable(addonName, key)
    if VUI.ResolveConflicts then VUI.ResolveConflicts(addonName) end
    local list = unavailableOptions[addonName]
    return list and list[key] or nil
end

-- NOTE: VUI.AttachSlimScrollbar was removed in v1.6.18.
-- Both AO tabs now use Blizzard's native ScrollBox + MinimalScrollBar.
-- If a future module needs a scrollbar, use ScrollBox + MinimalScrollBar
-- directly — see AdvancedOptions/Browser.lua and Featured.lua for examples.

----------------------------------------------------------------
--  Managed Panel Helpers — UIPanel system integration
--
--  Wraps Blizzard's ShowUIPanel / HideUIPanel so VUI panels
--  anchor to the standard left edge and stack with Character /
--  Journeys / Spellbook via UIParent_ManageFramePositions —
--  visually indistinguishable from Blizzard's own panels.
--
--  Usage:
--    1) Create the frame with a GLOBAL NAME (UIPanel system
--       requires a string-addressable frame):
--           CreateFrame("Frame", "MyAddon_Panel", UIParent,
--                       "PortraitFrameTemplate")
--    2) Do NOT call SetPoint, SetMovable or SetFrameStrata on the
--       frame — the manager owns positioning and any manual anchor
--       will fight it. DO call SetToplevel(true): Blizzard's panels
--       are toplevel in their XML (CharacterFrame.xml), which keeps
--       them above the instance side bar (landmine, v1.5.1).
--    3) Register once at load:
--           VUI.RegisterManagedPanel("MyAddon_Panel", {
--               area = "left", pushable = 1, whileDead = 1 })
--    4) Open / close through the helpers (combat-safe + pcall):
--           VUI.OpenManagedPanel(frame)
--           VUI.CloseManagedPanel(frame)
--    5) Wire the X button to call VUI.CloseManagedPanel(self:GetParent())
--       so the manager is notified and frees the slot (and it still closes in combat).
--
--  Defaults:
--    area      = "left"   ("left" | "doublewide" | "center")
--    pushable  = 1        Default is Tier B — coexists with Blizzard primary
--                         panels (CollectionsJournal, Character, etc.) without
--                         displacing them. Lower pushable wins slot 1.
--                         Documented Blizzard values (verified live in WoW
--                         Midnight 12.0.5):
--                           CollectionsJournal = 0  (Tier A, exclusive)
--                           CharacterFrame     = 3  (Tier B, coexists)
--                           ProfessionsFrame   = not in UIPanelWindows
--                                                (uses modern manager)
--                         Pass pushable=0 explicitly to behave like a Blizzard
--                         primary panel (always claims slot 1, mutually
--                         exclusive with other Tier A panels).
--                         Pass pushable=9+ to consistently yield to all
--                         Blizzard panels (lowest priority).
--    whileDead = 1        (allow opening while dead, like Char)
--    width     = N        Optional explicit width hint for the manager.
--    height    = N        Optional explicit height hint for the manager.
--
--  IMPORTANT: Call RegisterManagedPanel at FILE LOAD time, BEFORE the
--  frame is created. Blizzard registers all its UIPanelWindows entries
--  at top-level file scope, and the manager treats late-registered
--  frames as second-class — they hold their slot but won't displace
--  existing panels. The frame name is a string lookup; the frame
--  itself doesn't need to exist yet.
----------------------------------------------------------------

-- Flat, modern background for a ButtonFrameTemplate window's recessed Inset (AO v1.35.10, PR
-- v1.35.11). The Inset's own Bg is the old marble tile; the Auction House's lists use
-- auctionhouse-background-index (Blizzard_AuctionHouseBrowseResultsFrame.xml:10), laid 3 px inside
-- the same InsetFrameTemplate border (AuctionHouseBackgroundMixin:OnLoad,
-- Blizzard_AuctionHouseSharedTemplates.lua:25-34). Atlases come from the client, not the Auction
-- House addon, so it shows without that UI loaded. Stretched to the Inset's size. Owner-chosen look.
function VUI.UseFlatInsetBackground(win)
    local inset = win and win.Inset
    if type(inset) ~= "table" or type(inset.Bg) ~= "table" then return false end
    local bg = inset.Bg
    bg:SetHorizTile(false)
    bg:SetVertTile(false)
    bg:SetAtlas("auctionhouse-background-index")
    bg:ClearAllPoints()
    bg:SetPoint("TOPLEFT",     inset, "TOPLEFT",      3, -3)
    bg:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -3,  3)
    return true
end

-- Side tabs down a window's right edge, the WoW Forever look (owner, 2026-11-05: every Forever window has them).
-- Built exactly like Forever's Character frame: Blizzard's LargeSideTabButtonTemplate
-- (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml), the first tab's TOPLEFT on the window's TOPRIGHT at
-- y -30 (Camelot/CharacterFrame.xml:568-572), each next one 2 below the last (CharacterFrame.lua UpdateTabLayout),
-- the icon filled to the tab's interior (fillToInterior, CharacterFrame.xml:394-397; SetFillToInterior is in
-- Forever's SidePanelTabButtonMixin only). Selection draws the tab's own SelectedTexture rather than calling the
-- mixin's SetChecked, which in Retail sets an atlas we don't have. The tab is a Frame: a click is a left mouse-up
-- released over it (the mixin's custom mouse-up handler). tabs = { { icon = file, tooltip = text }, ... };
-- onSelect(index) runs on a click. Returns select(index), which only redraws, and the tab frames.
-- The tabs hang outside the window, so the window's UI panel slot is widened by Blizzard's own padding for these
-- tabs (CHARACTER_FRAME_WIDTH_PADDING = 82, Camelot/CharacterFrame.lua:1/:311-314, same tabs at the same anchor):
-- the panel manager places the next window after GetUIPanelWidth, which adds the `extraWidth` attribute
-- (UIParentPanelManager.lua:64/:950-965 forever). Without it, a window opened beside ours covered the tabs
-- (owner, 2026-11-07). A plain number in our own UIPanelWindows entry: nothing of ours is called by the manager.
VUI.SIDE_TAB_PANEL_PADDING = 82
function VUI.SetManagedPanelExtraWidth(frameName, width)
    local entry = type(frameName) == "string" and UIPanelWindows[frameName]
    if type(entry) == "table" then entry.extraWidth = width end
end
function VUI.CreateSideTabs(win, tabs, onSelect)
    local list = {}
    if win and win.GetName and win:GetName() then
        VUI.SetManagedPanelExtraWidth(win:GetName(), VUI.SIDE_TAB_PANEL_PADDING)
    end
    local current, ind = 1, nil
    local function Select(index)
        current = index
        for i, tab in ipairs(list) do
            if tab.SelectedTexture then tab.SelectedTexture:SetShown(i == index) end
        end
        if ind and ind.left:IsShown() then ind.Update() end
    end
    for i, spec in ipairs(tabs) do
        local tab = CreateFrame("Frame", nil, win, "LargeSideTabButtonTemplate")
        tab:SetID(i)
        tab.tooltipText = spec.tooltip
        if i == 1 then
            tab:SetPoint("TOPLEFT", win, "TOPRIGHT", 0, -30)
        else
            tab:SetPoint("TOPLEFT", list[i - 1], "BOTTOMLEFT", 0, -2)
        end
        tab.Icon:SetTexture(spec.icon)
        if tab.SetFillToInterior then tab:SetFillToInterior(true) end
        if tab.SetCustomOnMouseUpHandler then
            tab:SetCustomOnMouseUpHandler(function(_, button, upInside)
                if button == "LeftButton" and upInside then onSelect(i) end
            end)
        end
        list[i] = tab
    end
    -- L1 / R1 change tabs with the controller, Blizzard's shoulder icons above and below (VUI.PadTabIndicators).
    if VUI.PadTabIndicators then ind = VUI.PadTabIndicators(win, list, function() return current end, onSelect) end
    return Select, list
end

-- With the Gamepad UI on (WoW Forever), a window of ours stays open when combat starts, as Blizzard's do: Blizzard's
-- toggle-UI-focus button (FrameControlsManager.lua:629-706) takes the controller off the window to fight (owner,
-- 2026-12-14, correcting audit L4's "an open window blocks attacks", which was that button not yet known; the
-- combat-start close is gone). Opening one IN combat stays refused: Blizzard's controller code takes a window in only
-- through its own SecureHelper-wrapped FrameShown, refused to AddOn code in combat (FrameControlsManager.lua:464;
-- SecureHelper.lua:25-27), so it would show with the controller unable to reach it. Closing one in combat waits
-- for combat to end (VUI.CloseManagedPanel). Mouse and keyboard play keep the old behaviour.

-- Which controller UI drives the screen: "forever" (Blizzard's Gamepad UI, InputUtil.IsGamepadUIEnabled), "retail"
-- (VeritasUI_Gamepad's own, Retail only: its saved switch, read straight from its SavedVariables so the answer is
-- right from the first frame after its ADDON_LOADED; the switch reloads the interface, VeritasUI_Gamepad/Main.lua
-- ToggleGamepadUI), or nil. VUI.GamepadUIOn: either one, for what any controller needs (no fades, A-only presses,
-- select wording). VUI.ForeverPadOn: Blizzard's only, for what works around Forever's SmartNavigation / secure
-- frames or relies on its OnSmartNavClick, jumps and right-stick scrolling.
local function PadBackend()
    local iu = _G.InputUtil
    if iu and iu.IsGamepadUIEnabled then
        local ok, on = pcall(iu.IsGamepadUIEnabled)
        if ok and on then return "forever" end
    end
    if VUI.IS_FOREVER then return nil end
    local db = _G.VeritasUI_GamepadDB
    return type(db) == "table" and db.enabled == true and "retail" or nil
end
local function GamepadUIOn() return PadBackend() ~= nil end
local function ForeverPadOn() return PadBackend() == "forever" end
VUI.PadBackend = PadBackend
VUI.GamepadUIOn = GamepadUIOn
VUI.ForeverPadOn = ForeverPadOn

-- A controller jump: when the D-pad leaves `button` towards `dir` ("UP" / "DOWN" / "LEFT" / "RIGHT"), go to `target`
-- instead -- a frame, or a function answering a frame, true (handled: stay; Forever's SelectButton refuses a
-- non-frame, SmartNavigation.lua:1505-1527) or nil (move on as usual). Forever: Blizzard's own override
-- (SmartNavigation_AddJumpNavigationOverride, Utility.lua:414-420), set out of combat. Retail: kept on the button
-- for VeritasUI_Gamepad's navigator (Glue/Nav.lua Move), which reads it the same way.
function VUI.PadJumpOverride(button, dir, target)
    if not (button and dir) then return end
    local backend = PadBackend()
    if backend == "forever" then
        local jump, dirs = _G.SmartNavigation_AddJumpNavigationOverride, _G.SMART_NAV_INPUT_DIRECTION
        if jump and dirs and dirs[dir] and not InCombatLockdown() then pcall(jump, button, dirs[dir], target) end
    elseif backend == "retail" then
        button._vuiPadJump = button._vuiPadJump or {}
        button._vuiPadJump[dir] = target
    end
end

-- The button the controller is on (read only): Forever's SmartNavigation:GetCurrentButton, or Retail's navigator
-- (VeritasUI_Gamepad Glue/Nav.lua sets VUI._padRetailCurrent). nil with no controller UI.
function VUI.PadCurrentButton()
    local backend = PadBackend()
    if backend == "forever" then
        local sn = _G.SmartNavigation
        if not (sn and sn.GetCurrentButton) then return nil end
        local ok, b = pcall(sn.GetCurrentButton, sn)
        return ok and b or nil
    elseif backend == "retail" and VUI._padRetailCurrent then
        return VUI._padRetailCurrent()
    end
end

-- ── Controller: the right stick scrolls a list of ours, as it scrolls the chat window (owner's request, 2026-12-14) ──
-- Blizzard turns the right stick into scrolling for the focused window's scroll frame: chat registers its own with
-- SmartNavigation:SetScrollFrameForFrame from its panel-added callback (forever Blizzard_ChatFrameBase/Mainline/
-- FloatingChatFrame.lua:156-163). Both are Blizzard's API for this: SetScrollFrameForFrame is SecureHelper-wrapped
-- (SmartNavigation.lua:1017-1030) and turns the stick bindings on (:300-317); Blizzard calls the callback in a secure
-- call (:826-842). The stick then moves a native ScrollFrame with SetVerticalScroll (:486-499) and the arrow moves to
-- the nearest row in view (UpdateScrollSelection :61-71), as the D-pad's scroll already does. With the Gamepad UI on,
-- out of combat; call again when the window shows another list (a tab), nil to drop it.
-- bar (optional): the list's MinimalScrollBar. Its thumb gets the right stick's prompt, as chat's does
-- (GamepadScrollBarHint:SetOwner(ScrollBar.Track.Thumb, "CENTER"), FloatingChatFrame.lua:183-184). Not Blizzard's
-- frame -- it is one shared frame (landmine 218's kind) -- but the same art drawn the same way: a 32 x 32 frame whose
-- texture is atlas gamepad-xbox1-stick-updown-flat-normal, 8 px past each edge (Blizzard_GamepadSharedUtility/
-- InputPrompts/ScrollBarHint.xml, forever). Parented to the thumb, so it shows and moves with it.
local function PadScrollHint(bar)
    local thumb = bar and bar.Track and bar.Track.Thumb
    if not thumb or bar._vuiPadHint then return end
    local hint = CreateFrame("Frame", nil, thumb)
    hint:SetSize(32, 32)
    hint:SetPoint("CENTER", thumb, "CENTER", 0, 0)
    local tex = hint:CreateTexture(nil, "ARTWORK", nil, 1)
    tex:SetAtlas("gamepad-xbox1-stick-updown-flat-normal")
    tex:SetPoint("TOPLEFT", -8, 8)
    tex:SetPoint("BOTTOMRIGHT", 8, -8)
    bar._vuiPadHint = hint
end
-- Retail's controller UI (VeritasUI_Gamepad Glue/Nav.lua) reads window._vuiPadScroll itself; Retail loads
-- SmartNavigation but never runs it, so nothing is handed to it there.
function VUI.PadScrollFrame(window, scroll, bar)
    if not (window and GamepadUIOn()) or InCombatLockdown() then return end
    PadScrollHint(bar)
    window._vuiPadScroll = scroll
    if not ForeverPadOn() then return end
    window.smartNavPanelInfoAddedCallback = function()
        local nav = _G.SmartNavigation
        if nav and nav.SetScrollFrameForFrame then
            pcall(nav.SetScrollFrameForFrame, nav, window, window._vuiPadScroll)
        end
    end
    local nav = _G.SmartNavigation
    if nav and nav.SetScrollFrameForFrame then pcall(nav.SetScrollFrameForFrame, nav, window, scroll) end
end

-- ── Controller: the Select / Close bar under our windows and lists (owner's request, 2026-12-14) ──
-- Every Blizzard window and menu has its own footer under it with the Gamepad UI on (Trainer: Blizzard_TrainerUI.lua
-- :103-108; menus: Blizzard_Menu/Menu.lua:1830-1843, Select + Close). Not Blizzard's footer object: it binds the
-- binding stack and the shared one tainted Blizzard's next dropdown (landmine 218). Ours is the same art drawn the same
-- way (forever Blizzard_GamepadSharedUtility/InputPrompts/InputLegendPromptGroup.lua:47-101, :250-310; InputPrompts
-- .xml:30-49; InputPrompts.lua:215-251; Blizzard_SharedXML/Shared/InputIcons/InputIconTexture.lua:607-642):
--   legend TOPLEFT at the window's BOTTOMLEFT (PromptedBindingFooter.lua:245-253, LEFT, 0, 0), clamped to screen;
--   one container with atlas gamepad-footer-slot-bg + gamepad-footer-slot-frameneutral over all of it, at the
--   window's focus glow strata and level + 1 (level 4 without one);
--   prompts left to right: a 24 x 24 icon (the active controller's icon set, drop-shadow variant; the 76 x 75 atlases
--   drawn 5 px past each edge), GameFontNormal text 4 px right of it; 10 px padding, 15 px between prompts; height
--   10 + 24 + 10. Select dims (Disabled icon, text alpha 0.5) when the arrow is on nothing clickable.
-- Blizzard shows a footer from its window's FocusGamepad and hides it from UnfocusGamepad; the controller code calls
-- both on our window the same way, inside securecallfunction (FrameControlsManager.lua:47, :106, :651, :688;
-- SecureHelper.lua:210-217), so the bar shows exactly when the controller is on the window. Only our own frames are
-- touched; Blizzard's tables are only read.
-- Unnamed UIParent children of ours that Quality of Life's AFK screen must bring back while they are shown, as it
-- does Blizzard's own (QualityOfLife.lua AFK_ScanPanels; audit Q14): the radial overlay, the pick list.
VUI.AfkRevealFrames = VUI.AfkRevealFrames or {}
local PAD_ICON_NORMAL, PAD_ICON_DISABLED = 1, 5   -- InputIconTextureState (a local in InputIconTexture.lua:25-31)
local function PadIconAtlas(key, state)
    local u = _G.InputIconTextureSetUtility
    local variant = _G.InputDeviceIconVariant
    if not (key and u and u.GetActiveInputIconButtonTextures and variant) then return nil end
    local ok, set = pcall(u.GetActiveInputIconButtonTextures, key, variant.Standard)
    return ok and type(set) == "table" and set[state] or nil
end
local function PadIconLayout(tex, atlas)
    tex:ClearAllPoints()
    local info = atlas and _G.C_Texture and _G.C_Texture.GetAtlasInfo and _G.C_Texture.GetAtlasInfo(atlas)
    if info and info.width == 76 and info.height == 75 then
        tex:SetPoint("TOPLEFT", -5, 5)
        tex:SetPoint("BOTTOMRIGHT", 5, -5)
    else
        tex:SetAllPoints()
    end
end
local function PadFooterRefresh(legend)
    local used, first = 0, true
    for _, p in ipairs(legend.prompts) do
        local enabled = true
        if p.select then
            local fn = _G.SmartNavigation_IsCurrentButtonClickable
            local ok, on = false, false
            if fn then ok, on = pcall(fn) end
            enabled = ok and on and true or false
        end
        local atlas = PadIconAtlas(p.key, enabled and PAD_ICON_NORMAL or PAD_ICON_DISABLED)
        if atlas and atlas ~= p.atlas then
            p.icon:SetAtlas(atlas)
            PadIconLayout(p.icon, atlas)
            p.atlas = atlas
        end
        p.text:SetAlpha(enabled and 1 or 0.5)
        p.textFrame:SetWidth(p.text:GetStringWidth())
        local w = 24 + 4 + p.textFrame:GetWidth()
        p.frame:SetSize(w, 24)
        p.frame:ClearAllPoints()
        if first then
            p.frame:SetPoint("TOPLEFT", legend.container, "TOPLEFT", 10, -10)
            used = 10 + w + 15
            first = false
        else
            p.frame:SetPoint("TOPLEFT", legend.container, "TOPLEFT", used, -10)
            used = used + w + 15
        end
    end
    local width = used - 15 + 10
    legend.container:SetSize(width, 10 + 24 + 10)
    legend:SetSize(width, 10 + 24 + 10)
end
-- prompts (optional): { { key = GAMEPAD_FACE_BOTTOM, label = "Select", select = true }, ... }; default Select + Close.
function VUI.PadFooter(window, prompts)
    if not window or window._vuiPadFooter or not _G.GAMEPAD_FACE_BOTTOM then return end
    prompts = prompts or {
        { key = _G.GAMEPAD_FACE_BOTTOM, label = _G.ACTION_LABEL_SELECT or "Select", select = true },
        { key = _G.GAMEPAD_FACE_RIGHT,  label = _G.FRAME_ACTION_CLOSE or "Close" },
    }
    local legend = CreateFrame("Frame", nil, window)
    legend:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 0, 0)
    legend:SetClampedToScreen(true)
    legend:Hide()
    local container = CreateFrame("Frame", nil, legend)
    container:SetPoint("TOPLEFT", legend, "TOPLEFT")
    local slot = container:CreateTexture()
    slot:SetAllPoints()
    slot:SetAtlas("gamepad-footer-slot-bg", true)
    local border = container:CreateTexture()
    border:SetAllPoints()
    border:SetAtlas("gamepad-footer-slot-frameneutral", true)
    local glow = window.GetFocusFrameGlow and window:GetFocusFrameGlow()
    if glow then
        container:SetFrameStrata(glow:GetFrameStrata())
        container:SetFrameLevel(glow:GetFrameLevel() + 1)
    else
        container:SetFrameLevel(4)
    end
    legend.container = container
    legend.prompts = {}
    for i, def in ipairs(prompts) do
        local f = CreateFrame("Frame", nil, container)
        local iconFrame = CreateFrame("Frame", nil, f)
        iconFrame:SetSize(24, 24)
        iconFrame:SetPoint("TOPLEFT")
        local icon = iconFrame:CreateTexture(nil, "ARTWORK")
        local textFrame = CreateFrame("Frame", nil, f)
        textFrame:SetSize(45.2, 11.9)
        textFrame:SetPoint("LEFT", iconFrame, "RIGHT", 4, 0)
        local text = textFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        text:SetJustifyH("LEFT")
        text:SetAllPoints()
        text:SetText(def.label)
        legend.prompts[i] = { key = def.key, select = def.select, frame = f, icon = icon, text = text,
                              textFrame = textFrame }
    end
    local elapsed = 0
    legend:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + dt
        if elapsed < 0.1 then return end
        elapsed = 0
        PadFooterRefresh(self)
    end)
    window._vuiPadFooter = legend
    local focus, unfocus = window.FocusGamepad, window.UnfocusGamepad
    window.FocusGamepad = function(self, ...)
        if focus then focus(self, ...) end
        for _, p in ipairs(legend.prompts) do p.atlas = nil end   -- the controller may have changed (icon set)
        PadFooterRefresh(legend)
        legend:Show()
    end
    window.UnfocusGamepad = function(self, ...)
        if unfocus then unfocus(self, ...) end
        legend:Hide()
    end
    return legend
end

-- ── Controller: L1 / R1 change tabs on a side-tabbed window of ours (owner's request, 2026-12-14) ──
-- Blizzard's tabbed windows (Character, Mail, Merchant) carry GamepadTabIndicatorsTemplate (forever Blizzard_
-- GamepadSharedUtility/Tab/TabIndicators.xml + .lua): two 26 x 26 shoulder icons; for side tabs (isVertical,
-- CharacterFrame.xml:606-610) L1 BOTTOM on the first visible tab's TOP and R1 TOP on the last one's BOTTOM, at the
-- first tab's frame level; an end with no tab past it shows the Disabled icon; shown from the window's FocusGamepad,
-- hidden from UnfocusGamepad (MailFrame.lua:78-88); a press moves one visible tab and clicks it (:133-168).
-- Not Blizzard's template: it binds through the controller's binding stack (GamepadMode.ActivateBindingGroup), the
-- path landmine 219 measured. Ours: the same icons drawn as PadFooter's, and the keys bound the way that stack
-- binds a button (InputButtonBinding.lua:27-32: SetOverrideBindingClick, priority) but on our own owner, set on
-- focus and cleared on unfocus / hide. Bindings are refused in combat, so none is set or cleared then; our windows
-- close as combat starts with the Gamepad UI on (VUI.OpenManagedPanel), which unfocuses them first. A press plays
-- the side tab's own sound (SidePanelTabButtonMixin:OnMouseUp, SOUNDKIT.IG_CHARACTER_INFO_TAB) and runs the
-- window's own tab handler, as a mouse click on the tab does.
-- A window stays open in combat (VUI.OpenManagedPanel notes), and override bindings can't change then: at combat
-- start (Lib's combat-start handler, before the restriction applies) the keys are let go, so L1 / R1 do in combat
-- what they always do; when combat ends a window still under the controller takes them back.
local padTabsAll = {}
function VUI._PadTabsCombatStart()
    for _, ind in ipairs(padTabsAll) do
        if ind.bound then ind.Unbind() end
    end
end
local padTabsRegen = CreateFrame("Frame")
padTabsRegen:RegisterEvent("PLAYER_REGEN_ENABLED")
padTabsRegen:SetScript("OnEvent", function()
    for _, ind in ipairs(padTabsAll) do
        if ind.left:IsShown() then ind.Bind() end
    end
end)
function VUI.PadTabIndicators(win, list, getCurrent, onSelect)
    local L, R = _G.GAMEPAD_SHOULDER_LEFT, _G.GAMEPAD_SHOULDER_RIGHT
    local name = win and win.GetName and win:GetName()
    if not (L and R and name and #list > 1) or win._vuiPadTabs then return end
    local ind = {}
    local function Visible()
        local v = {}
        for i, tab in ipairs(list) do if tab:IsShown() then v[#v + 1] = i end end
        return v
    end
    local function Step(offset)
        local v, cur = Visible(), getCurrent()
        for pos, i in ipairs(v) do
            if i == cur then
                local nextIndex = v[pos + offset]
                if nextIndex then
                    if _G.SOUNDKIT and _G.SOUNDKIT.IG_CHARACTER_INFO_TAB then
                        PlaySound(_G.SOUNDKIT.IG_CHARACTER_INFO_TAB)
                    end
                    onSelect(nextIndex)
                end
                break
            end
        end
        ind.Update()
    end
    local function Make(suffix, key, offset)
        local b = CreateFrame("Button", name .. suffix, win)
        b:SetSize(26, 26)
        b:EnableMouse(false)   -- Blizzard's is SmartNavigationIgnored; a button without the mouse is not a D-pad stop
        b:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
        b:SetScript("OnClick", function(_, _, down) if down then Step(offset) end end)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.key = key
        b:SetFrameLevel(list[1]:GetFrameLevel())
        b:Hide()
        return b
    end
    ind.left, ind.right = Make("VUIPadTabLeft", L, -1), Make("VUIPadTabRight", R, 1)
    local function Paint(b, enabled)
        local atlas = PadIconAtlas(b.key, enabled and PAD_ICON_NORMAL or PAD_ICON_DISABLED)
        if atlas then b.icon:SetAtlas(atlas); PadIconLayout(b.icon, atlas) end
    end
    function ind.Update()
        local v, cur = Visible(), getCurrent()
        if #v == 0 then return end
        ind.left:ClearAllPoints()
        ind.right:ClearAllPoints()
        ind.left:SetPoint("BOTTOM", list[v[1]], "TOP", 0, 0)
        ind.right:SetPoint("TOP", list[v[#v]], "BOTTOM", 0, 0)
        Paint(ind.left, cur ~= v[1])
        Paint(ind.right, cur ~= v[#v])
    end
    local function Unbind()
        if ind.bound and not InCombatLockdown() then
            ClearOverrideBindings(ind.left)
            ind.bound = nil
        end
    end
    function ind.Bind()
        if ind.bound or InCombatLockdown() then return end
        SetOverrideBindingClick(ind.left, true, L, ind.left:GetName(), "LeftButton")
        SetOverrideBindingClick(ind.left, true, R, ind.right:GetName(), "LeftButton")
        ind.bound = true
    end
    ind.Unbind = Unbind
    win._vuiPadTabs = ind
    padTabsAll[#padTabsAll + 1] = ind
    local focus, unfocus = win.FocusGamepad, win.UnfocusGamepad
    win.FocusGamepad = function(self, ...)
        if focus then focus(self, ...) end
        ind.Update()
        ind.left:Show()
        ind.right:Show()
        ind.Bind()
    end
    win.UnfocusGamepad = function(self, ...)
        if unfocus then unfocus(self, ...) end
        ind.left:Hide()
        ind.right:Hide()
        Unbind()
    end
    win:HookScript("OnHide", function() ind.left:Hide(); ind.right:Hide(); Unbind() end)
    return ind
end

-- Tooltip data the game is still filling in (C_TooltipInfo): it reads "Retrieving item information" IN RED
-- (RETRIEVING_ITEM_INFO; Blizzard writes it red, forever ContainerFrame.lua:2087), not a requirement the player
-- fails. Every "can't use" check that reads red lines asks this first (audit 2026-12-11 AH A14/A17, owner-confirmed:
-- after a /reload the Upgrades list lost most rows and listed guns to a bow user; QoL Q7).
local TOOLTIP_PENDING = { [_G.RETRIEVING_ITEM_INFO or "Retrieving item information"] = true,
                          [_G.RETRIEVING_DATA or "Retrieving data"] = true }
-- A skill learned (an armor or weapon skill bought at a trainer, mid-level in WoW Forever): fn() runs once per change.
-- SKILL_LINES_CHANGED is the event Blizzard's Skills and Character pages refresh on (forever Camelot/SkillsFrame.lua:
-- 132, :169; Camelot/PaperDollFrame.lua:327), but it also fires on every weapon skill-up in a fight, so only a change
-- in HOW MANY skills you have counts (C_SkillInfo.GetNumSkillLines, SkillsFrame.lua:153). Without that API (Retail),
-- every notice counts. Audit 2026-12-11 AH A7 (owner-confirmed pattern), QoL Q8.
local skillLearned, skillLines = {}, nil
local skillFrame = CreateFrame("Frame")
skillFrame:RegisterEvent("SKILL_LINES_CHANGED")
skillFrame:SetScript("OnEvent", function()
    local si = _G.C_SkillInfo
    local ok, n = false, nil
    if si and si.GetNumSkillLines then ok, n = pcall(si.GetNumSkillLines) end
    if ok and n == skillLines then return end
    skillLines = ok and n or nil
    for _, fn in ipairs(skillLearned) do pcall(fn) end
end)
function VUI.OnSkillLearned(fn) skillLearned[#skillLearned + 1] = fn end

-- ── A scrolled list the controller can enter (landmine 216, audit 2026-12-11 AH A2, owner-measured: a ScrollBox our
-- code builds makes Blizzard's controller code refuse -- "Interface action failed because of an AddOn" -- because it
-- scrolls a ScrollBox by running the ScrollBox's Lua on state we wrote, SmartNavigation.lua:1087-1171). A native
-- ScrollFrame is scrolled with the client's own methods (:1100-1109). Same Blizzard scroll bar, joined as Blizzard
-- joins one to a ScrollFrame (ScrollUtil.InitScrollFrameWithScrollBar, ScrollUtil.lua:215-271, which also gives the
-- mouse wheel). One Button per row, made as needed and reused.
--   opts: extent (row height), init(row, data) (fills a row; it builds its own regions on first use),
--         onNewRow(row, index) (optional, once per new row), pad = { top, bottom, left, right } (optional),
--         wheelRows (rows per wheel notch, default 1)
--   returns list: list.scroll (the ScrollFrame: anchor and size it), list.content, list.rows,
--         list:SetData(items, keepScroll)
function VUI.CreateScrollList(parent, bar, opts)
    local pad = opts.pad or {}
    local top, bottom, left, right = pad.top or 0, pad.bottom or 0, pad.left or 0, pad.right or 0
    local extent = opts.extent
    local scroll = _G.CreateFrame("ScrollFrame", nil, parent)
    local content = _G.CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)
    scroll:SetScript("OnSizeChanged", function(_, w) if w and w > 0 then content:SetWidth(w) end end)
    if bar and _G.ScrollUtil and _G.ScrollUtil.InitScrollFrameWithScrollBar then
        _G.ScrollUtil.InitScrollFrameWithScrollBar(scroll, bar)
        if scroll.SetPanExtent then scroll:SetPanExtent(extent * (opts.wheelRows or 1)) end
    end
    local list = { scroll = scroll, content = content, rows = {}, jumpFrom = {} }
    -- Controller: Down from a control above the list (a filter box, a search box) lands on the TOP row in view, as a
    -- player expects (owner, 2026-12-14: it landed on an arbitrary row -- the controller picks the nearest frame within
    -- 45 degrees of a filter in the corner, SmartNavigation.lua:9, :1279-1306). A jump override per control, re-pointed
    -- whenever the list scrolls or is filled (SmartNavigation_AddJumpNavigationOverride, Utility.lua:414-420: a frame,
    -- not a function -- a function's answer is our value and SelectButton refuses it, SmartNavigation.lua:1505-1527).
    function list:JumpDownFrom(frame) self.jumpFrom[#self.jumpFrom + 1] = frame; self:UpdateJumps() end
    function list:UpdateJumps()
        if #self.jumpFrom == 0 or not GamepadUIOn() or InCombatLockdown() then return end
        local off = scroll:GetVerticalScroll() or 0
        local best, bestY
        for _, row in pairs(self.rows) do
            if row:IsShown() then
                local _, _, _, _, y = row:GetPoint(1)
                y = y and -y or nil
                if y and y >= off - 0.5 and (not bestY or y < bestY) then best, bestY = row, y end
            end
        end
        if best then for _, f in ipairs(self.jumpFrom) do VUI.PadJumpOverride(f, "DOWN", best) end end
    end
    scroll:HookScript("OnVerticalScroll", function() list:UpdateJumps() end)
    -- opts.virtual (audit 2026-12-11 A1 follow-up, owner-measured: All CVars' ~1,700 rows, one Button each, made
    -- opening the tab run 30 s and end in "script ran too long"): only the rows in view, plus one above and one below,
    -- exist; they are moved and bound again as the list scrolls. Still a native ScrollFrame, so the controller
    -- scrolls it itself: it only selects a row whose centre is in view and then scrolls to centre it
    -- (SmartNavigation.lua :1231-1240, HandleScroll :1087-1110). Row i always uses pool slot (i - 1) % size + 1,
    -- so the row the controller has selected keeps its place and data while the list moves under it.
    if opts.virtual then
        local data, slots = {}, 0
        local function PoolSize()
            local h = scroll:GetHeight() or 0
            return math.max(4, math.ceil(h / extent) + 3)
        end
        local function Render()
            local n = #data
            local want = PoolSize()
            if want > slots then slots = want end
            local off = scroll:GetVerticalScroll() or 0
            local first = math.max(1, math.floor((off - top) / extent) + 1 - 1)
            local last = math.min(n, first + slots - 1)
            local used = {}
            for i = first, last do
                local slot = (i - 1) % slots + 1
                local row = list.rows[slot]
                if not row then
                    row = _G.CreateFrame("Button", nil, content)
                    row:SetHeight(extent)
                    list.rows[slot] = row
                    if opts.onNewRow then opts.onNewRow(row, slot) end
                end
                used[slot] = true
                if row._vuiIndex ~= i then
                    row._vuiIndex = i
                    local y = -(top + (i - 1) * extent)
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", content, "TOPLEFT", left, y)
                    row:SetPoint("TOPRIGHT", content, "TOPRIGHT", -right, y)
                    opts.init(row, data[i])
                end
                row:Show()
            end
            for slot, row in pairs(list.rows) do
                if not used[slot] then row._vuiIndex = nil; row.data = nil; row:Hide() end
            end
            list:UpdateJumps()
        end
        scroll:HookScript("OnVerticalScroll", Render)
        scroll:HookScript("OnSizeChanged", function() Render() end)
        function list:SetData(items, keepScroll)
            data = items or {}
            local w = scroll:GetWidth()
            content:SetWidth((w and w > 0) and w or 1)
            content:SetHeight(math.max(1, top + #data * extent + bottom))
            for _, row in pairs(self.rows) do row._vuiIndex = nil end   -- bind every row again
            if not keepScroll then scroll:SetVerticalScroll(0) end
            Render()
            self:UpdateJumps()
        end
        return list
    end
    function list:SetData(items, keepScroll)
        local rows = self.rows
        items = items or {}
        local w = scroll:GetWidth()
        content:SetWidth((w and w > 0) and w or 1)
        content:SetHeight(math.max(1, top + #items * extent + bottom))
        for i, data in ipairs(items) do
            local row = rows[i]
            if not row then
                row = _G.CreateFrame("Button", nil, content)
                local y = -(top + (i - 1) * extent)
                row:SetPoint("TOPLEFT", content, "TOPLEFT", left, y)
                row:SetPoint("TOPRIGHT", content, "TOPRIGHT", -right, y)
                row:SetHeight(extent)
                rows[i] = row
                if opts.onNewRow then opts.onNewRow(row, i) end
            end
            opts.init(row, data)
            row:Show()
        end
        for i = #items + 1, #rows do rows[i].data = nil; rows[i]:Hide() end
        if not keepScroll then scroll:SetVerticalScroll(0) end
        self:UpdateJumps()
    end
    return list
end

function VUI.TooltipStillLoading(data)
    if type(data) ~= "table" or type(data.lines) ~= "table" then return false end
    local secret = _G.issecretvalue
    for _, line in ipairs(data.lines) do
        local t = line.leftText
        if type(t) == "string" and not (secret and secret(t)) and TOOLTIP_PENDING[t] then return true end
    end
    return false
end

function VUI.RegisterManagedPanel(frameName, opts)
    -- Frame doesn't need to exist yet — UIPanelWindows is a string-keyed
    -- lookup the manager consults at ShowUIPanel time. Registering at file
    -- load (before CreateFrame) is the Blizzard-native pattern.
    if type(frameName) ~= "string" then
        -- Caller passed nil, a frame object, or some other non-string.
        -- Previously this returned silently, leaving the developer to
        -- debug "why isn't my panel registered?" with no signal.  Print
        -- a warning before the bail so the bug is immediately visible.
        VUI.Print("Lib", format(
            "RegisterManagedPanel: bad frameName (got %s, expected string)",
            type(frameName)))
        return
    end
    opts = opts or {}
    UIPanelWindows[frameName] = {
        area      = opts.area      or "left",
        pushable  = opts.pushable  or 1,
        whileDead = opts.whileDead or 1,
        width     = opts.width,
        height    = opts.height,
        xoffset   = opts.xoffset,
        yoffset   = opts.yoffset,
        extraWidth = opts.extraWidth,
    }
    -- Escape-key support — mirror every Blizzard panel.
    for _, n in ipairs(UISpecialFrames) do
        if n == frameName then return end
    end
    table.insert(UISpecialFrames, frameName)
end

function VUI.OpenManagedPanel(frame)
    if not frame then return end
    if InCombatLockdown() then
        if ForeverPadOn() then
            VUI.Print("VeritasUI", "This window can't be opened during combat.")
            return
        end
        frame._vuiCloseAfterCombat = nil   -- opened again: a close waiting for combat to end no longer applies
        VUI.CombatQueue.Add(function() pcall(ShowUIPanel, frame) end)
    else
        frame._vuiCloseAfterCombat = nil
        VUI.PadStamp("open> " .. tostring(frame.GetName and frame:GetName()))
        pcall(ShowUIPanel, frame)
        VUI.PadStamp("open<")
    end
end

-- ⚠ In combat Blizzard refuses HideUIPanel from addon code: CheckProtectedFunctionsAllowed shows
-- "Interface action failed because of an AddOn" and returns (UIParentPanelManager.lua:844-848,
-- :895-897) -- owner hit it closing Priority Rotation mid-fight, 2026-10-29. Our panels are plain
-- insecure frames, so in combat they are simply hidden. The manager tidies the freed slot itself:
-- every ShowUIPanel starts with RepairUIPanelState, which releases slots whose frame is no longer
-- shown (:156-183, called at :195). A protected frame is never hidden this way.
-- ⚠ EXCEPT with the Gamepad UI on (see GamepadUIOn above): hiding it under the controller left the arrow on the
-- closed window and no button worked until /reload (owner, 2026-12-11). So in combat it stays open and is closed
-- Blizzard's way once combat ends; Blizzard's toggle-UI-focus button (FrameControlsManager.lua:629-706) gives the
-- controller back meanwhile.
function VUI.CloseManagedPanel(frame)
    if not frame then return end
    if InCombatLockdown() then
        if GamepadUIOn() then
            if not frame._vuiCloseAfterCombat then
                frame._vuiCloseAfterCombat = true
                VUI.Print("VeritasUI", "This window closes when combat ends.")
                VUI.CombatQueue.Add(function()
                    if frame._vuiCloseAfterCombat then
                        frame._vuiCloseAfterCombat = nil
                        pcall(HideUIPanel, frame)
                    end
                end)
            end
            return
        end
        if not (frame.IsProtected and frame:IsProtected()) then frame:Hide() end
    else
        VUI.PadStamp("close> " .. tostring(frame.GetName and frame:GetName()))
        pcall(HideUIPanel, frame)
        VUI.PadStamp("close<")
    end
end

-- A window's X. With Forever's Gamepad UI on it keeps Blizzard's own close (UIPanelCloseButton_OnClick -> HideUIPanel,
-- SharedUIPanelTemplates.lua:152-165): the controller's B clicks the window's CloseButton (SmartNavigation.lua:
-- 1661-1693), and our replacement made B run our code, which Blizzard refuses in combat ("This window closes when
-- combat ends", owner 2026-12-15). Blizzard's own close is the only route that can pass its combat check
-- (UIParentPanelManager.lua:853-861). TEST: whether it passes for a window of ours is being measured.
-- Mouse play keeps ours (a plain Hide in combat, see CloseManagedPanel).
function VUI.WireCloseButton(win)
    local b = win and win.CloseButton
    if not b or ForeverPadOn() then return end
    b:SetScript("OnClick", function(self) VUI.CloseManagedPanel(self:GetParent()) end)
end

-- Combat starting: our L1 / R1 tab keys are let go (VUI.PadTabIndicators), while bindings can still change.

local combatStartFrame = CreateFrame("Frame")
local RESTRICTION = _G.Enum and _G.Enum.AddOnRestrictionType
local RESTRICTION_STATE = _G.Enum and _G.Enum.AddOnRestrictionState
if RESTRICTION and RESTRICTION_STATE and RESTRICTION.Combat and RESTRICTION_STATE.Activating then
    pcall(combatStartFrame.RegisterEvent, combatStartFrame, "ADDON_RESTRICTION_STATE_CHANGED")
end
combatStartFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
combatStartFrame:SetScript("OnEvent", function(_, event, kind, state)
    if event == "ADDON_RESTRICTION_STATE_CHANGED" then
        if kind ~= RESTRICTION.Combat or state ~= RESTRICTION_STATE.Activating then return end
    end
    if VUI._PadTabsCombatStart then VUI._PadTabsCombatStart() end
end)

-- Blizzard's open and close sounds on one of our windows (owner, 2026-11-06: Character Info, Professions and the
-- Spellbook all sound, ours did not). Blizzard plays them from the window's own OnShow / OnHide (CharacterFrame.lua
-- :218/:259, Blizzard_ProfessionsFrame.lua:469/:483, Blizzard_PlayerSpellsFrame.lua:51/:63, Blizzard_TrainerUI.lua
-- :239/:273), so these are hooks on ours. Call it AFTER the window's own SetScript("OnShow"/"OnHide"): SetScript
-- replaces any hook made before it. Both games define every SOUNDKIT used (SoundKitConstants.lua).
function VUI.AddWindowSounds(frame, openKit, closeKit)
    if not (frame and frame.HookScript and PlaySound and openKit and closeKit) then return end
    frame:HookScript("OnShow", function() PlaySound(openKit) end)
    frame:HookScript("OnHide", function() PlaySound(closeKit) end)
end

----------------------------------------------------------------
--  Settings Label Registry + Scoped Reload Button
--
--  Each VUI addon calls VUI.RegisterSettingsLabel(label) after
--  registering its Blizzard settings category.  This:
--    1) Tracks which labels belong to us
--    2) Creates a shared "Reload UI" button on SettingsPanel
--       that only appears when a VUI category is active
--
--  The Reload button is necessary because toggling VUI features
--  requires /reload to apply, and clicking a button is faster
--  than typing the command repeatedly.
----------------------------------------------------------------
----------------------------------------------------------------
--  Copy-settings UI (Settings panel control -> menu -> confirm)
--
--  Shape chosen to use only components already proven in this suite: a widget
--  anchored into SettingsPanel (the Reload UI button's mechanism), a MenuUtil
--  menu, and a StaticPopup confirmation.
--
--  ⚠ NEVER BACK THIS TRIGGER WITH A PERSISTED Settings VALUE. Blizzard's Settings
--  framework REPLAYS a persisted value on load — proven in this codebase: v1.6.10
--  added a guard against that replay, silently broke Interface's bar selection and
--  was reverted in v1.6.11. A copy-on-select control whose choice is persisted
--  would re-copy the source character onto this one on every /reload, destroying
--  any divergence. The trigger IS a dropdown as of v1.12.1 — it anchors to itself,
--  where a cursor-anchored menu drifted with the click — and that is safe only
--  because it persists nothing: the entries are plain menu buttons and the copy is
--  confirmation-gated. This header read "never a dropdown" until v1.12.5, which
--  contradicted the code and mis-stated the actual rule.
--
--  ⚠ DO NOT ASSIGN THE GLOBAL StaticPopupDialogs — write only its KEYS.
--  The line `StaticPopupDialogs = StaticPopupDialogs or {}` stood here from v1.12.0
--  until v1.12.5 and was a live taint source. Assigning a Blizzard-owned global from
--  addon code taints that global's variable slot, and Blizzard reaches every dialog
--  through it (StaticPopup.lua indexes this table at sixteen sites), so each read
--  tainted the reading execution and any protected call made by the dispatched
--  handler was then refused. Observed in game 2026-07-29: ADDON_ACTION_FORBIDDEN
--  naming VeritasUI_Lib for EndBoundTradeable(), whose only caller is Blizzard's
--  END_BOUND_TRADEABLE dialog — raised by learning a still-trade-eligible caged pet.
--  The guard was worthless regardless: Blizzard_StaticPopup creates the table
--  unconditionally, long before any addon loads, so it can never be nil.
--
--  Adding KEYS is safe and is what every addon does: Blizzard only ever indexes this
--  table by key and never iterates it, so our keys cannot taint a sibling read.
--  StaticPopup_AddDefinition(which, def) is the sanctioned equivalent if some future
--  change wants it; direct key writes are kept because they are what is proven in
--  game today, and keeping the v1.12.5 diff to one line of behaviour makes the next
--  observation interpretable.
----------------------------------------------------------------

StaticPopupDialogs["VERITASUI_COPY_SETTINGS"] = {
    text = "Copy all VeritasUI settings from " .. VUI.COL.YELLOW .. "%s|r onto " .. VUI.COL.YELLOW .. "%s|r?"
        .. "\n\nThis character's current settings will be overwritten. You can undo it afterwards.",
    button1 = ACCEPT or "Accept",
    button2 = CANCEL or "Cancel",
    timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
    OnAccept = function(_, data)
        local ok, msg = VUI.CopyCharSettings(data)
        VUI.Print("VeritasUI", (ok and "" or VUI.COL.RED) .. msg .. (ok and "" or "|r"))
        if ok then StaticPopup_Show("VERITASUI_COPY_RELOAD") end
    end,
}

StaticPopupDialogs["VERITASUI_COPY_RELOAD"] = {
    text = "Settings copied. Some of them only take effect after a reload.",
    button1 = "Reload Now",
    button2 = "Later",
    timeout = 0, whileDead = 1, hideOnEscape = 1,
    OnAccept = ReloadUI,
}

StaticPopupDialogs["VERITASUI_UNDO_COPY"] = {
    text = "Undo the settings copy from " .. VUI.COL.YELLOW .. "%s|r and restore this character's previous settings?",
    button1 = ACCEPT or "Accept",
    button2 = CANCEL or "Cancel",
    timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
    OnAccept = function()
        local ok, msg = VUI.UndoCharSettingsCopy()
        VUI.Print("VeritasUI", (ok and "" or VUI.COL.RED) .. msg .. (ok and "" or "|r"))
        if ok then StaticPopup_Show("VERITASUI_COPY_RELOAD") end
    end,
}

VUI.COPY_BUTTON_LABEL = "Copy From…"

-- Shared menu generator, used by the dropdown (primary) and the context-menu
-- fallback. Rebuilt on every open, so the character list and the undo entry are
-- always current.
local function BuildCopyMenu(_, root)
    -- WoWUIBugs #783 workaround: an addon menu opened first in a session otherwise
    -- assigns a tainted nil to the shared menu frame's minimumWidth, which then
    -- surfaces as Secret Value errors in unrelated Blizzard code. One line, defuses
    -- it. Remove when #783 is fixed.
    root:SetMinimumWidth(180)
    root:CreateTitle("Copy settings from")
    local sources = VUI.ListCopySources()
    if #sources == 0 then
        local none = root:CreateButton("No other characters yet", function() end)
        if none and none.SetEnabled then none:SetEnabled(false) end
    else
        for _, key in ipairs(sources) do
            root:CreateButton(key, function()
                StaticPopup_Show("VERITASUI_COPY_SETTINGS", key, VUI.CharKey() or "?", key)
            end)
        end
    end
    local last = VUI.GetUndoableCopy()
    if last then
        root:CreateDivider()
        root:CreateButton("Undo copy from " .. tostring(last.source), function()
            StaticPopup_Show("VERITASUI_UNDO_COPY", tostring(last.source))
        end)
    end
end
VUI._BuildCopyMenu = BuildCopyMenu

-- Cursor-anchored FALLBACK, used only if the dropdown template is unavailable.
-- The dropdown is preferred because its menu anchors to the widget itself, which is
-- the behaviour asked for; a context menu follows the cursor by design and so opens
-- in a different place depending on where in the button you clicked.
--
-- MenuUtil on this client (probed 2026-07-28) pairs each "...ContextMenu" with a
-- non-Context "...Menu" — CreateButtonContextMenu/CreateButtonMenu,
-- CreateCheckboxContextMenu/CreateCheckboxMenu — and the naming implies the plain
-- variants anchor to the owner. That is an INFERENCE from a naming pattern, not a
-- measured fact, so it is deliberately not what the shipped path relies on.
function VUI.ShowCopyMenu(owner)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        VUI.Print("VeritasUI", VUI.COL.RED .. "Menu API unavailable|r — use "
            .. VUI.COL.YELLOW .. "/vui copy|r instead.")
        return
    end
    MenuUtil.CreateContextMenu(owner, BuildCopyMenu)
end

----------------------------------------------------------------
--  One "VeritasUI" entry on the AddOns tab, with every module's page nested under it
--  (owner, 2026-10-30). Blizzard draws group headers only on the Game tab
--  (Blizzard_CategoryList.lua:411-417) and files every addon under one unheaded "AddOns"
--  group (Blizzard_Settings.lua:133-137), so a parent category with subcategories is the
--  AddOns-tab way to group a suite (Blizzard_ImplementationReadme.lua:9-19).
--   * The parent is a canvas page: a title styled like Blizzard's page header
--     (Blizzard_SettingsList.xml:9-23) and the installed modules with their TOC notes.
--     Canvas, not a vertical list, so it carries no Defaults button that would reset nothing.
--   * Subcategories inherit the AddOns tab from the parent (Blizzard_Category.lua:65-73).
--     Each module still calls Settings.RegisterAddOnCategory(subcategory): for a category with a
--     parent that only rebuilds the list (Blizzard_CategoryList.lua:299-305), which is what makes
--     a page registered after the parent appear.
--   * Expanded by default and sorted by name (SetExpanded / SetShouldSortAlphabetically,
--     Blizzard_Category.lua:114-136, read by CreateSection, Blizzard_CategoryList.lua:392-407).
----------------------------------------------------------------
local settingsParent
local SUITE_MODULES = {   -- folder, shown name; every installed module except Lib itself
    { "VeritasUI_AdvancedOptions",  "Advanced Options" },
    { "VeritasUI_AuctionHouse",     "Auction House" },
    { "VeritasUI_Interface",        "Interface" },
    { "VeritasUI_PriorityRotation", "Priority Rotation" },
    { "VeritasUI_QualityOfLife",    "Quality of Life" },
    { "VeritasUI_ZoneQuests",       "Zone Quests" },
}

local function BuildSuitePage()
    local page = CreateFrame("Frame")
    local title = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightHuge")
    title:SetPoint("TOPLEFT", 7, -22)
    title:SetJustifyH("LEFT")
    title:SetText("VeritasUI")
    local divider = page:CreateTexture(nil, "ARTWORK")
    divider:SetAtlas("Options_HorizontalDivider", true)
    divider:SetPoint("TOP", 0, -50)
    local version = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    version:SetPoint("TOPLEFT", 20, -70)
    version:SetText("Version " .. tostring(VUI.VERSION))

    local rows = {}
    page.OnRefresh = function()
        local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded
        local meta = C_AddOns and C_AddOns.GetAddOnMetadata
        local y, n = -100, 0
        for _, m in ipairs(SUITE_MODULES) do
            local okL, loaded = pcall(isLoaded, m[1])
            if okL and loaded then
                n = n + 1
                local row = rows[n]
                if not row then
                    row = {
                        name  = page:CreateFontString(nil, "ARTWORK", "GameFontNormal"),
                        notes = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"),
                    }
                    row.notes:SetJustifyH("LEFT")
                    rows[n] = row
                end
                row.name:SetPoint("TOPLEFT", 20, y)
                row.name:SetText(m[2])   -- no slash commands: owner, none or all, and none reads cleaner
                local okN, notes = pcall(meta, m[1], "Notes")
                notes = (okN and type(notes) == "string") and notes:gsub("%s*|c%x%x%x%x%x%x%x%x.-|r", "") or ""
                row.notes:SetPoint("TOPLEFT", 20, y - 18)
                row.notes:SetPoint("RIGHT", page, "RIGHT", -20, 0)
                row.notes:SetText(notes)
                row.name:Show(); row.notes:Show()
                y = y - 44
            end
        end
        for i = n + 1, #rows do rows[i].name:Hide(); rows[i].notes:Hide() end
    end
    page:SetScript("OnShow", page.OnRefresh)
    return page
end

-- Every module registers its options page through this instead of
-- Settings.RegisterVerticalLayoutCategory; returns the same (category, layout) pair.
-- Each category made here is remembered (VUI._settingsCategories): the Reload / Copy From... / Open buttons go
-- on THESE pages only. They were matched by name alone until 2026-11-12, so Blizzard's own Game > Interface page
-- (same name as ours) showed them too (owner's screenshot).
VUI._settingsCategories = {}
function VUI.RegisterSettingsCategory(name)
    local category, layout = VUI._RegisterSettingsCategory(name)
    if category then VUI._settingsCategories[category] = true end
    return category, layout
end

function VUI._RegisterSettingsCategory(name)
    local sub = Settings.RegisterVerticalLayoutSubcategory
    if not sub or not Settings.RegisterCanvasLayoutCategory then
        return Settings.RegisterVerticalLayoutCategory(name)
    end
    if not settingsParent then
        settingsParent = Settings.RegisterCanvasLayoutCategory(BuildSuitePage(), "VeritasUI")
        if settingsParent.SetExpanded then settingsParent:SetExpanded(true) end
        if settingsParent.SetShouldSortAlphabetically then settingsParent:SetShouldSortAlphabetically(true) end
        Settings.RegisterAddOnCategory(settingsParent)
    end
    return sub(settingsParent, name)
end

VUI._settingsLabels = {}
local reloadBtn
local copyBtn

-- opts (v1.58.0, owner's request): { open = function } for a module whose
-- settings live in its own window (Priority Rotation, Advanced Options). Its page shows no Reload UI or Copy
-- From... (Copy From... copies every module, so it stays reachable from the other pages). The window opens from a
-- Blizzard button row in the page's own list (CreateSettingsButtonInitializer, as Blizzard's Assisted Combat "View
-- Spellbook" row, Blizzard_SettingsDefinitions_Frame/AdvancedOptions.lua:30-50) calling VUI._OpenFromSettings(opts).
-- Until audit 2026-12-11 L5 an Open button sat in the page header, where a controller cannot reach (owner-measured).
function VUI.RegisterSettingsLabel(label, opts)
    VUI._settingsLabels[label] = (type(opts) == "table" and type(opts.open) == "function") and opts or true
    if not VUI._reloadBtnHooked then VUI._InitReloadButton() end
end

-- Open a module's window from its Settings page. While Blizzard's Settings window is up no other panel may
-- open (the owner measured it: the first test build's Open did nothing), so Settings is closed first the way
-- Blizzard's own Settings buttons do it: SettingsPanel:Close(true), as the Assisted Combat "view spellbook"
-- button does before opening the spellbook (Blizzard_SettingsDefinitions_Frame/AdvancedOptions.lua:39-43).
-- true = skipTransitionBackToOpeningPanel: Settings closes without bringing the Game Menu back
-- (ExitWithCommit, Blizzard_SettingsPanel.lua:259-267) -- the two Escape presses in one. If you have
-- unapplied changes, Blizzard asks first (Close, :231-237) and Settings stays: nothing opens, and Open
-- can be clicked again after answering. Otherwise the window opens on the next frame, once Settings is gone.
local pendingOpen, settingsHooked, combatOpenPending
local function OpenNow(opts) pcall(opts.open) end
function VUI._OpenFromSettings(opts)
    local panel = _G.SettingsPanel
    if not (panel and panel.IsShown and panel:IsShown() and panel.Close) then OpenNow(opts); return end
    -- In combat Blizzard refuses to close Settings for an AddOn (HideUIPanel -> CheckProtectedFunctionsAllowed,
    -- UIParentPanelManager.lua:858-865 live / :854-861 forever) and prints "Interface action failed" -- audit
    -- 2026-12-11 L6. So nothing is tried then: with the Gamepad UI on our windows stay shut in combat (landmine 214);
    -- otherwise Open runs again the moment combat ends.
    if InCombatLockdown() then
        if ForeverPadOn() then
            VUI.Print("VeritasUI", "This window can't be opened during combat.")
        else
            if combatOpenPending then return end   -- one open after combat, however often it is clicked
            combatOpenPending = true
            VUI.Print("VeritasUI", "This window opens when combat ends.")
            VUI.CombatQueue.Add(function()
                combatOpenPending = nil
                VUI._OpenFromSettings(opts)
            end)
        end
        return
    end
    pendingOpen = opts
    if not settingsHooked then
        settingsHooked = true
        panel:HookScript("OnHide", function()
            local o = pendingOpen
            pendingOpen = nil
            if o then C_Timer.After(0, function() OpenNow(o) end) end
        end)
    end
    VUI.PadStamp("settings close>")
    pcall(panel.Close, panel, true)
    VUI.PadStamp("settings close<")
    if panel:IsShown() then pendingOpen = nil end   -- Blizzard asked about unapplied changes
end

function VUI._InitReloadButton()
    if VUI._reloadBtnHooked then return end
    if not SettingsPanel then
        -- Deferred retry. RegisterSettingsLabel re-attempts on every call and
        -- all seven modules call it, but they all register in the same load
        -- phase — so seven retries at the same instant are one retry, and if
        -- SettingsPanel were ever absent then (LoD Blizzard_Settings) the
        -- Reload button would silently never exist for the whole session with
        -- nothing to trigger another attempt. PLAYER_LOGIN is strictly later
        -- than addon load, so it is the one retry point that adds a genuinely
        -- new opportunity. One-shot: the frame unregisters itself.
        if not VUI._reloadBtnRetry then
            VUI._reloadBtnRetry = CreateFrame("Frame")
            VUI._reloadBtnRetry:RegisterEvent("PLAYER_LOGIN")
            VUI._reloadBtnRetry:SetScript("OnEvent", function(self)
                self:UnregisterAllEvents()
                VUI._InitReloadButton()
            end)
        end
        return
    end
    VUI._reloadBtnHooked = true

    -- Blizzard's own Defaults button, reached by its parentKey path: SettingsPanel:GetSettingsList()
    -- (Blizzard_SettingsPanel.lua:823) -> .Header.DefaultsButton (Blizzard_SettingsList.xml:28).
    -- Until v1.17.7 this searched every child for a button labelled DEFAULTS, but Blizzard labels it
    -- SETTINGS_DEFAULTS (Blizzard_SettingsPanel.lua:78), so on a client where the two differ the
    -- search missed and the buttons fell back to a fixed offset. The label search survives only as a
    -- fallback for the day the path changes, and now matches the string Blizzard actually sets.
    local function FindDefaultsButton()
        local ok, list = pcall(SettingsPanel.GetSettingsList, SettingsPanel)
        local direct = ok and type(list) == "table" and type(list.Header) == "table"
                       and list.Header.DefaultsButton
        if direct then return direct end
        local label = SETTINGS_DEFAULTS or DEFAULTS
        if not label then return nil end
        local found
        local function Search(f)
            for _, child in ipairs({ f:GetChildren() }) do
                if child:IsObjectType("Button") and child:GetText() == label then
                    found = child; return
                end
                Search(child)
                if found then return end
            end
        end
        Search(SettingsPanel)
        return found
    end

    local function CreateButtons()
        local defaultsBtn = FindDefaultsButton()

        reloadBtn = CreateFrame("Button", nil, SettingsPanel, "UIPanelButtonTemplate")
        -- RELOADUI is Blizzard's localized "Reload UI" (Blizzard_AddOnList/AddonList.lua:527).
        reloadBtn:SetText(RELOADUI or "Reload UI")
        local okW, textW = pcall(reloadBtn.GetTextWidth, reloadBtn)
        reloadBtn:SetWidth(math.max(100, ((okW and tonumber(textW)) or 0) + 24))
        reloadBtn:SetScript("OnClick", ReloadUI)
        if defaultsBtn then
            reloadBtn:SetPoint("RIGHT", defaultsBtn, "LEFT", -8, 0)
        else
            reloadBtn:SetPoint("TOPRIGHT", SettingsPanel, "TOPRIGHT", -200, -58)
        end
        reloadBtn:Hide()

        -- "Copy From…" sits to the left of Reload UI, same visibility rule.
        --
        -- A DROPDOWN widget rather than a plain button, so the menu opens directly
        -- beneath it every time. A cursor-anchored context menu drifted with the
        -- click position, which is what prompted this. WowStyle1DropdownTemplate
        -- anchors its menu to itself by construction and is already proven in this
        -- suite (PriorityRotation's spec switcher), so the placement is structural
        -- rather than dependent on an API default.
        --
        -- ⚠ This does NOT reopen the dropdown objection from the copy-settings UI
        -- header. That objection is specific to a dropdown backed by a PERSISTED
        -- Settings value, which Blizzard's framework replays on load. This widget
        -- persists nothing — the entries are plain menu buttons and the copy is still
        -- gated by a confirmation — so there is no value to replay.
        local okDD
        okDD, copyBtn = pcall(CreateFrame, "DropdownButton", nil, SettingsPanel,
                              "WowStyle1DropdownTemplate")
        if okDD and copyBtn and copyBtn.SetupMenu then
            copyBtn:SetWidth(150)
            copyBtn:SetPoint("RIGHT", reloadBtn, "LEFT", -4, 0)
            if copyBtn.SetDefaultText then copyBtn:SetDefaultText(VUI.COPY_BUTTON_LABEL) end
            copyBtn:SetupMenu(VUI._BuildCopyMenu)
            -- Keep the label fixed. A DropdownButton normally shows the last thing
            -- clicked, and this widget is an action list, not a selection — a
            -- character name left in the label would read like a persisted choice.
            -- OverrideText is required rather than SetDefaultText: the default only
            -- applies until something has been clicked (see the dropdown landmine).
            if copyBtn.HookScript then
                copyBtn:HookScript("OnHide", function(self)
                    if self.OverrideText then self:OverrideText(VUI.COPY_BUTTON_LABEL) end
                end)
            end
        else
            -- Template unavailable: fall back to a plain button + cursor menu, which
            -- is the pre-1.12.1 behaviour. Positioning is worse, the feature works.
            copyBtn = CreateFrame("Button", nil, SettingsPanel, "UIPanelButtonTemplate")
            copyBtn:SetText(VUI.COPY_BUTTON_LABEL)
            copyBtn:SetWidth(110)
            copyBtn:SetPoint("RIGHT", reloadBtn, "LEFT", -4, 0)
            copyBtn:SetScript("OnClick", function(self) VUI.ShowCopyMenu(self) end)
        end
        copyBtn:Hide()
        VUI.AnnounceFrame("Lib.SettingsButton", reloadBtn)
        VUI.AnnounceFrame("Lib.SettingsButton", copyBtn)
    end

    -- Shown only while a VeritasUI category is the current one. Driven by Blizzard's own
    -- notification rather than the 4 Hz poll used until v1.17.7: SelectCategory fires
    -- "Settings.CategoryChanged" with the category on every change (Blizzard_SettingsPanel.lua:
    -- 799-809), and SettingsPanelMixin:OnShow re-selects with force=true (:153-157), so it fires
    -- on every open as well. The OnShow evaluation below covers the very first open, where
    -- Blizzard's event fires before our hook has created the buttons.
    local function UpdateButtons(category)
        if not reloadBtn then return end
        if category == nil then
            local ok, cur = pcall(SettingsPanel.GetCurrentCategory, SettingsPanel)
            category = ok and cur or nil
        end
        local info
        -- Ours only: a page Lib made (VUI.RegisterSettingsCategory), not any page that shares a module's name.
        if category and VUI._settingsCategories[category] and category.GetName then
            local ok, name = pcall(category.GetName, category)
            info = ok and name and VUI._settingsLabels[name] or nil
        end
        local opens = type(info) == "table"
        reloadBtn:SetShown(info ~= nil and not opens)
        if copyBtn then copyBtn:SetShown(info ~= nil and not opens) end
    end

    SettingsPanel:HookScript("OnShow", function()
        if not reloadBtn then CreateButtons() end
        UpdateButtons()
    end)

    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("Settings.CategoryChanged", function(_, category)
            UpdateButtons(category)
        end, {})
    end

    SettingsPanel:HookScript("OnHide", function()
        if reloadBtn then reloadBtn:Hide() end
        if copyBtn then copyBtn:Hide() end
    end)
end

----------------------------------------------------------------
--  Blocked / forbidden action recorder
--
--  ADDON_ACTION_FORBIDDEN (insecure code called a function it may NEVER call)
--  and ADDON_ACTION_BLOCKED (a protected call reached from tainted execution)
--  both name the offending addon AND the offending function.  That function
--  name is the single datum that turns "some VeritasUI module tainted
--  something" into an actionable defect, and Blizzard hands it over exactly
--  once, in an event that is gone the instant the session ends.
--
--  ALWAYS ON, deliberately NOT gated on VUI.debug.  Same reasoning as the AH
--  scan trace: you cannot ask a taint popup to happen on cue, so a debug flag
--  would be off precisely when it mattered.  Recorded to SavedVariables so it
--  survives /reload and logout -- a popup dismissed with "Ignore" days ago is
--  still readable with /vui taint.
--
--  This records; it never prints on the event.  ADDON_ACTION_BLOCKED can fire
--  hundreds of times on one zone entry (see the ActionButton taint landmine),
--  so printing would bury the user in the symptom.  Entries are deduped on
--  event|addon|function, which turns that flood into a counter increment rather
--  than table growth, and timestamps are stored as time() integers and
--  formatted only at dump time so date() never runs on the flood path.
----------------------------------------------------------------
local TAINT_LOG_MAX = 25   -- cap on DISTINCT signatures, not on occurrences

-- pairs/time/date/sort are deliberately NOT localized at file top: the only
-- per-event work here is a table lookup and an increment, and every other path
-- (new signature, dump) is cold.  Per the suite's hot-global policy, cold
-- globals stay global.
local function TaintDB()
    local db = _G.VeritasUI_LibDB
    if type(db) ~= "table" then return nil end
    if type(db.taintLog) ~= "table" then db.taintLog = {} end
    return db
end

local function CountTaintEntries(db)
    local n = 0
    for _ in pairs(db.taintLog) do n = n + 1 end
    return n
end

local function RecordTaintEvent(event, addonName, funcName)
    local db = TaintDB()
    if not db then return end   -- fired before SavedVariables loaded; nothing to do
    local key = event .. "|" .. tostring(addonName) .. "|" .. tostring(funcName)
    local entry = db.taintLog[key]
    if entry then
        entry.count = (entry.count or 0) + 1
        entry.last  = time()
        return
    end
    if CountTaintEntries(db) >= TAINT_LOG_MAX then
        -- Only reachable via many DISTINCT signatures; a repeat of a recorded
        -- one is handled above and never consumes a slot.
        --
        -- FORBIDDEN outranks BLOCKED for a full log.  BLOCKED is the noisy
        -- event (a tainted action bar throws it in volume, and each distinct
        -- function name takes its own slot) while FORBIDDEN is rare and names a
        -- call insecure code may never make -- the datum this recorder exists to
        -- capture.  A plain first-come cap would let BLOCKED noise fill the log
        -- and drop the one entry that matters, so a FORBIDDEN arriving at a full
        -- log evicts the least-seen BLOCKED entry instead of being discarded.
        -- FORBIDDEN never evicts FORBIDDEN.
        local evictKey
        if event == "ADDON_ACTION_FORBIDDEN" then
            local fewest
            for k, v in pairs(db.taintLog) do
                if v.event == "ADDON_ACTION_BLOCKED"
                   and (not fewest or (v.count or 0) < fewest) then
                    fewest, evictKey = (v.count or 0), k
                end
            end
        end
        if not evictKey then
            db.taintLogDropped = (db.taintLogDropped or 0) + 1
            return
        end
        db.taintLog[evictKey] = nil
        db.taintLogDropped = (db.taintLogDropped or 0) + 1
    end
    -- Context is gathered ONCE per signature and every read is pcall'd.  This
    -- code runs when something is already broken, so the recorder must never
    -- become the thing that errors -- the audit's "harden diagnostics
    -- generously" rule, at its most literal.
    local ctx = {}
    pcall(function() ctx.zone   = GetZoneText() end)
    pcall(function() ctx.player = UnitName("player") end)
    pcall(function() ctx.combat = InCombatLockdown() and true or false end)
    pcall(function()
        -- Whether Blizzard_AuctionHouseUI is loaded discriminates the two
        -- candidate taint sources for the 2026-07-28 housing-vault report:
        -- AuctionHouse/Tooltip.lua arms at PLAYER_LOGIN and needs no AH visit,
        -- while SellStrip's AuctionHouseFrame hooks cannot exist without one.
        ctx.ahui = (C_AddOns and C_AddOns.IsAddOnLoaded
            and C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI")) and true or false
    end)
    -- Frame under the cursor, and whether a target existed. Added after the
    -- 2026-07-28 ClearTarget() report, where the missing datum was WHICH frame's
    -- code was running: if a future occurrence names a unit frame here, that is
    -- close to conclusive. Best-effort — the cursor may have moved between the
    -- blocked call and this event.
    pcall(function()
        local f = GetMouseFocus and GetMouseFocus()
        if f and f.GetName then
            local ok, n = pcall(f.GetName, f)
            ctx.focus = (ok and n) or "<unnamed>"
        end
    end)
    pcall(function()
        ctx.hadTarget = (UnitExists and UnitExists("target")) and true or false
    end)
    db.taintLog[key] = {
        event   = event,
        addon   = tostring(addonName),
        func    = tostring(funcName),
        count   = 1,
        first   = time(),
        last    = time(),
        version = VUI.VERSION,
        ctx     = ctx,
    }
end

-- Programmatic read, for a future session that CAN reach the SavedVariables
-- file directly (or for another module that wants to react to the log).
function VUI.GetTaintLog()
    local db = TaintDB()
    return db and db.taintLog or nil
end

local function DumpTaintLog()
    local db = TaintDB()
    if not db then
        VUI.Print("VeritasUI", "Diagnostic log unavailable — saved variables not loaded yet.")
        return
    end
    local keys = {}
    for k in pairs(db.taintLog) do keys[#keys + 1] = k end
    if #keys == 0 then
        VUI.Print("VeritasUI", "No blocked-action events recorded.")
        return
    end
    table.sort(keys, function(a, b)
        return (db.taintLog[a].first or 0) < (db.taintLog[b].first or 0)
    end)
    VUI.Print("VeritasUI", format("Blocked-action log — %d distinct event%s:",
        #keys, #keys == 1 and "" or "s"))
    -- Body lines are raw print, NOT VUI.Print.  This is a diagnostic dump meant
    -- to be copy-pasted verbatim, and a per-line [VeritasUI] tag is noise in a
    -- paste -- the same split /zq debug and /ah diag already use.  Do not
    -- "unify" these onto VUI.Print.
    for i, k in ipairs(keys) do
        local e = db.taintLog[k]
        local c = e.ctx or {}
        print(format("%d) %s", i, e.event or "?"))
        print(format("   addon = %s", e.addon or "?"))
        print(format("   func  = %s", e.func or "?"))
        print(format("   seen %d time(s), first %s, last %s",
            e.count or 0,
            date("%Y-%m-%d %H:%M", e.first or 0),
            date("%Y-%m-%d %H:%M", e.last or 0)))
        print(format("   vui %s | char %s | zone %s | combat %s | ah-ui-loaded %s",
            e.version or "?", c.player or "?", c.zone or "?",
            tostring(c.combat), tostring(c.ahui)))
        print(format("   cursor-over %s | had-target %s",
            tostring(c.focus), tostring(c.hadTarget)))
    end
    if (db.taintLogDropped or 0) > 0 then
        print(format("   (%d further distinct signature(s) dropped — log caps at %d)",
            db.taintLogDropped, TAINT_LOG_MAX))
    end
    VUI.Print("VeritasUI", VUI.COL.GRAY .. "/vui taint clear|r to reset the log.")
end

----------------------------------------------------------------
--  WoW's own `taintLog` CVar is NOT touched here any more.
--
--  v1.17.3-v1.17.6 forced it to 1 at every login (ArmTaintLog) while the UseContainerItem
--  FORBIDDEN was being chased, because the CVar does not survive a logout (measured by the
--  owner 2026-08-30). That code was marked TEMPORARY and was removed in v1.17.7 once the
--  investigation closed (v1.17.4, 2026-09-13): forcing a Blizzard debug setting on for every
--  player diverges from the default client. Nothing needs undoing — the CVar resets itself on
--  the next logout. To capture a WoW-side log again, set `/console taintLog 1` by hand AFTER
--  logging in.
----------------------------------------------------------------

local taintFrame = CreateFrame("Frame")
taintFrame:RegisterEvent("ADDON_LOADED")
taintFrame:RegisterEvent("PLAYER_LOGIN")
taintFrame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
taintFrame:RegisterEvent("ADDON_ACTION_BLOCKED")
taintFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
        -- arg1 is the name of the addon Blizzard blames (RestrictedActionsDocumentation.lua;
        -- Blizzard passes it to AddonTooltip_ActionBlocked). Record ONLY our own modules:
        -- another addon's blocked actions are not ours to report, and recording them made the
        -- login nudge announce other addons' problems and let their noise fill the 25-entry cap.
        if type(arg1) ~= "string" or not arg1:find("^VeritasUI") then return end
        RecordTaintEvent(event, arg1, arg2)
        if VUI.PadStamp then VUI.PadStamp(event .. " " .. arg1 .. " " .. tostring(arg2)) end
    elseif event == "ADDON_LOADED" then
        if arg1 ~= "VeritasUI_Lib" then return end
        if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
        TaintDB()   -- seeds .taintLog
        -- Opt-out flag for the removed taintLog arming (see above). Dead data now.
        _G.VeritasUI_LibDB.taintLogArm = nil
    else
        -- PLAYER_LOGIN: a one-line nudge so a popup dismissed with "Ignore" long ago does
        -- not sit unread in the log forever.
        local db = TaintDB()
        if not db then return end
        local n = CountTaintEntries(db)
        if n > 0 then
            VUI.Print("VeritasUI", format(
                VUI.COL.ORANGE .. "%d blocked-action event%s recorded|r — "
                    .. VUI.COL.YELLOW .. "/vui taint|r to view.",
                n, n == 1 and "" or "s"))
        end
    end
end)

----------------------------------------------------------------
--  Per-character settings storage
--
--  Settings live in the ACCOUNT-WIDE saved variable, keyed by "Realm-Character",
--  with each character reading and writing only its own slot:
--
--      VeritasUI_<Module>DB = {
--          chars = { ["Hyjal-Khalthazar"] = { ...settings... }, ... },
--          <legacy top-level keys>        -- pre-1.11 account-wide layout, RETAINED
--      }
--
--  ⚠ Deliberately NOT `SavedVariablesPerCharacter`. Those files are only loaded
--  for the character you are logged into, so no character could ever read
--  another's settings — which makes copying settings between characters
--  impossible by construction. Account-wide-keyed is the only shape that supports
--  it. Do not "simplify" this to SavedVariablesPerCharacter.
--
--  ⚠ TIMING: the key needs UnitName("player"), whose availability at
--  ADDON_LOADED is NOT established. PriorityRotation — the one module already
--  per-character — sidesteps this by never resolving its key at ADDON_LOADED
--  (PR:InitDB only creates the profiles table) and first resolving at
--  PLAYER_LOGIN. Both binders follow that pattern, but they differ in what the early
--  call hands back, and the difference is the whole point:
--    VUI.BindScopedDB (current) returns the account table and NIL for the character
--      table, so per-character work cannot run before an identity exists.
--    VUI.BindCharDB (legacy; no shipped callers) returns the LEGACY ROOT as a
--      stand-in -- which is exactly how AdvancedOptions used to seed its
--      per-character CVar cache into account-wide storage at load time.
--  Either way a caller MUST re-bind at PLAYER_LOGIN to land on the real slot.
--
--  ⚠ Settings.RegisterAddOnSetting takes the TABLE as its 4th argument, so the
--  Settings framework holds a direct reference. A module registering settings
--  must do so AFTER its PLAYER_LOGIN re-bind and must pass the SLOT, not the
--  root — otherwise every change made in the options panel writes to the
--  account-wide root and per-character storage silently does nothing.
--  AuctionHouse already registered at PLAYER_LOGIN; that is the precedent.
----------------------------------------------------------------
function VUI.DeepCopy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do
        c[k] = (type(v) == "table") and VUI.DeepCopy(v) or v
    end
    return c
end

-- The player's realm name, or nil. WoW Forever (measured 2026-11-24, owner, every character):
-- GetRealmName() and GetNormalizedRealmName() return "" / nil and GetRealmID() 0, while
-- UnitFullName("player") still returns the realm ("Foehammer"). GetRealmName comes first so
-- keys already saved in Retail stay the same.
function VUI.RealmName()
    local ok, realm = pcall(GetRealmName)
    if ok and type(realm) == "string" and realm ~= "" then return realm end
    local okF, _, fullRealm = pcall(UnitFullName, "player")
    if okF and type(fullRealm) == "string" and fullRealm ~= "" then return fullRealm end
    return nil
end

-- "Realm-Character", or nil if the player's identity is not available yet.
function VUI.CharKey()
    local name  = UnitName and UnitName("player")
    local realm = VUI.RealmName()
    if type(name) ~= "string" or name == "" then return nil end
    if type(realm) ~= "string" or realm == "" then return nil end
    local key = realm .. "-" .. name
    -- Forever: remember every key seen since the blank-realm fix, so VUI.AdoptOldCharEntry never
    -- takes a live character's data for a same-named character on another realm.
    if VUI.IS_FOREVER and type(_G.VeritasUI_LibDB) == "table" then
        local live = _G.VeritasUI_LibDB.liveCharKeys
        if type(live) ~= "table" then live = {}; _G.VeritasUI_LibDB.liveCharKeys = live end
        live[key] = true
    end
    return key
end

-- WoW Forever renamed its realms and then left GetRealmName() blank (2026-11-24): data saved
-- before then sits under "<old realm>-<name>" or "-<name>" (blank realm), where this character's
-- new key no longer finds it. When `tbl` has nothing under `newKey`, MOVE the one older entry
-- ending in "-<name><suffix>" to it. Skipped when two entries match (no way to tell which is
-- this character) and for any key a character has used since the fix (liveCharKeys).
-- `isEmpty` (optional): an entry it calls empty is not a candidate, and an empty entry under
-- `newKey` may be replaced. Priority Rotation needs it: while the realm was blank it saved an
-- empty list under "-<name>-<spec>" for each character logged in, and that empty list tied
-- with the real one (owner, 2026-11-24: lists not carried over for those characters).
-- Forever only: Retail keys never changed, and there two same-named characters on different
-- realms are normal. Returns true when an entry was moved.
function VUI.AdoptOldCharEntry(tbl, newKey, suffix, isEmpty)
    if not VUI.IS_FOREVER or type(tbl) ~= "table" or type(newKey) ~= "string" then return false end
    if tbl[newKey] ~= nil and not (isEmpty and isEmpty(tbl[newKey])) then return false end
    suffix = suffix or ""
    local charKey = newKey:sub(1, #newKey - #suffix)
    local name = charKey:match("%-([^%-]+)$")
    if not name or charKey .. suffix ~= newKey then return false end
    local libdb = _G.VeritasUI_LibDB
    local live = type(libdb) == "table" and type(libdb.liveCharKeys) == "table" and libdb.liveCharKeys or {}
    local tail = "-" .. name .. suffix
    local found
    for k, v in pairs(tbl) do
        if type(k) == "string" and k ~= newKey and #k >= #tail and k:sub(-#tail) == tail
            and not live[k:sub(1, #k - #suffix)] and not (isEmpty and isEmpty(v)) then
            if found then return false end      -- two candidates: leave both alone
            found = k
        end
    end
    if not found then return false end
    tbl[newKey], tbl[found] = tbl[found], nil
    return true
end

-- Registry of per-character saved variables, populated BY THE BINDERS THEMSELVES
-- (VUI.BindScopedDB today; VUI.BindCharDB historically) so the copy feature's module list cannot
-- drift from the set of modules that actually use per-character storage. Adding a module to the
-- scheme enrols it automatically.
--
-- ⚠ BindScopedDB registers ONLY its per-character defaults. VUI.CopyCharSettings re-seeds from
-- this table, so registering the universal set would make /vui copy write account-wide values into
-- one character's slot. copy_scope_test asserts per module that no universal key appears here.
-- Value carries the module's defaults table, needed to re-seed keys the copy source
-- happens not to have.
VUI._charDBs = VUI._charDBs or {}

-- Bind a module's saved variables with PER-KEY scope: an account-wide set and a
-- per-character set. Returns `accountTable, charTable`.
--
--   local adb, cdb = VUI.BindScopedDB("VeritasUI_QualityOfLifeDB", UNIVERSAL, PERCHAR)
--
-- Call it at BOTH ADDON_LOADED and PLAYER_LOGIN. The first call seeds and returns the
-- account table with `cdb == nil` (no identity yet); the second returns both. That is
-- exactly the shape AdvancedOptions already uses by calling InitDB twice.
--
-- WHY THIS EXISTS instead of VUI.BindCharDB: BindCharDB scopes an ENTIRE module
-- per-character. That is how four modules became per-character to solve a two-setting
-- problem, and how the Delve count's placement ended up per-character when it should be
-- shared. The authority on which keys go where is
-- ~/.agents/skills/veritasui/references/setting-scope-map.md; only a handful of keys are
-- per-character (the map has the list). Do not reach for BindCharDB for new work.
--
-- ⚠ TWO CONTRACTS THAT ARE THE OPPOSITE OF BindCharDB'S. Both are deliberate, both are
-- enforced by scoped_db_test, and reverting either reintroduces a shipped defect:
--
--   1. NO ROOT FALLBACK. When VUI.CharKey() is unresolvable this returns nil for the
--      char table, where BindCharDB returns the root. If it fell back, the ADDON_LOADED
--      call would write per-character keys (cvarCache, cacheVersion) INTO the account
--      root -- pinning them there for every character, on the very keys the scope map
--      flags as paired. Callers must therefore defer per-character work to PLAYER_LOGIN
--      and tolerate a nil second return.
--
--   2. NO ROOT->SLOT COPY. BindCharDB seeds a fresh slot from every non-`chars` root key
--      (see below) so characters inherit account-wide setup. Once universal values live
--      on the root, that copy pulls them into per-character slots and pins them -- audit
--      finding D8, in a new place. A new character's slot here is seeded ONLY from
--      perCharDefaults, which is what "per-character" means: a new character starts from
--      the shipped default, not from whatever another character happened to set.
--
-- Table identity is stable across re-binds: Settings.RegisterAddOnSetting captures the
-- table it is handed, so handing back a fresh table would silently detach the panel.
--
-- keepOnCopy (optional, audit 2026-11-27 L1): a list of per-character keys that are this character's DATA or
-- state, not settings (Quality of Life's map notes, watched waypoint, AFK recovery flag). VUI.CopyCharSettings
-- and its undo leave them as they are; until then Copy From... replaced this character's map notes with the
-- other character's.
function VUI.BindScopedDB(globalName, universalDefaults, perCharDefaults, keepOnCopy)
    universalDefaults = universalDefaults or {}
    perCharDefaults   = perCharDefaults   or {}

    -- A key with two homes has no defined value. Silently preferring one would hide a
    -- scope-map violation for as long as both happened to agree.
    for k in pairs(perCharDefaults) do
        if universalDefaults[k] ~= nil then
            error(("VUI.BindScopedDB: key '%s' is in BOTH the universal and per-character "
                .. "defaults for %s. See references/setting-scope-map.md."):format(
                tostring(k), tostring(globalName)), 2)
        end
    end

    -- Registered with the PER-CHARACTER defaults only. VUI.CopyCharSettings re-seeds from
    -- this table, so registering the universal set would make /vui copy write
    -- account-wide values into a character's slot.
    local keep
    if type(keepOnCopy) == "table" then
        keep = {}
        for _, k in ipairs(keepOnCopy) do keep[k] = true end
    end
    VUI._charDBs[globalName] = { defaults = perCharDefaults, keep = keep }

    local root = _G[globalName]
    if type(root) ~= "table" then root = {}; _G[globalName] = root end
    if type(root.chars) ~= "table" then root.chars = {} end

    for k, v in pairs(universalDefaults) do
        if root[k] == nil then root[k] = VUI.DeepCopy(v) end
    end

    local key = VUI.CharKey()
    if not key then return root, nil end          -- contract 1: nil, never the root

    VUI.AdoptOldCharEntry(root.chars, key)
    local slot = root.chars[key]
    if not slot then
        slot = {}                                  -- contract 2: no root->slot copy
        root.chars[key] = slot
    end
    for k, v in pairs(perCharDefaults) do
        if slot[k] == nil then slot[k] = VUI.DeepCopy(v) end
    end

    return root, slot
end

-- A per-character table for THIS SESSION only, for when VUI.CharKey() is still nil at
-- PLAYER_LOGIN. Without it every options page registered its per-character settings against
-- nil and the login raised five Lua errors (WoW Forever, 2026-11-24: blank realm name).
-- Changes to per-character settings are not saved this session; one chat line says so.
function VUI.SessionCharDB(label, perCharDefaults)
    VUI.Print(label, VUI.COL.RED .. "Could not read this character's name and realm.|r "
        .. "Settings for this character will not be saved this session.")
    return VUI.DeepCopy(perCharDefaults or {})
end

-- ONE-WAY scope migration, for a module moving from VUI.BindCharDB to VUI.BindScopedDB.
-- Returns a { [key] = value } table of what it promoted, or nil if it had already run.
--
-- ⚠ The key lists are the SAME two defaults tables handed to VUI.BindScopedDB. That is
-- deliberate: it makes the migration list and the scope decision one thing, so they cannot
-- drift. Do NOT pass a hand-written list -- an earlier plan derived it from a module's
-- `defaults` table and would have silently skipped `mapCoordsPos`, which is a live saved
-- key that is not in `defaults`, losing the map readout's dragged position.
--
-- Three jobs, in order:
--   1. PROMOTE newly-universal keys. The CURRENT character's stored value wins and is written
--      to the account root, overwriting whatever auto-seeded default sits there. Owner-chosen
--      rule; see references/setting-scope-map.md. A character with no stored value promotes
--      NOTHING -- promoting a nil would silently reset the setting.
--   2. CLEAN those keys from EVERY character slot, not just the current one. Nothing reads
--      them there any more, but a stale per-character copy would resurrect the moment a key
--      were ever re-scoped back.
--   3. DELETE the per-character keys' VESTIGIAL ROOT copies. The old auto-seeding loop wrote
--      every default to the root, so a per-character key has an account-wide copy that is
--      dead data yet reads as authoritative.
--
-- ⚠ TIMING: call this AFTER VUI.BindScopedDB has returned a non-nil char table (i.e. at
-- PLAYER_LOGIN, not ADDON_LOADED) and BEFORE the module reads any universal key. Read
-- before, and the feature acts on the pre-migration value for that session.
function VUI.MigrateScopedDB(globalName, universalDefaults, perCharDefaults, flagKey)
    local root = _G[globalName]
    if type(root) ~= "table" then return nil end
    if root[flagKey] then return nil end            -- one-way: never re-run

    local key      = VUI.CharKey()
    local chars    = type(root.chars) == "table" and root.chars or nil
    local slot     = (chars and key) and chars[key] or nil
    local promoted = {}

    for k in pairs(universalDefaults or {}) do
        if slot ~= nil and slot[k] ~= nil then
            root[k] = slot[k]
            promoted[k] = slot[k]
        end
        if chars then
            for _, s in pairs(chars) do s[k] = nil end
        end
    end

    for k in pairs(perCharDefaults or {}) do
        root[k] = nil
    end

    root[flagKey] = true
    return next(promoted) ~= nil and promoted or nil
end

-- ⛔ LEGACY. ZERO SHIPPED CALLERS as of v1.14.6 -- all four modules moved to VUI.BindScopedDB
-- across v1.14.1-v1.14.5. Retained, not deleted, and the reasoning is on the record:
--
--   * Deleting it is TIDINESS WITH NO DEFECT ATTACHED, which this project's audit discipline
--     default-rejects (references/audit-cycle-discipline.md Part 1). Nothing calls it, so it cannot
--     misbehave.
--   * The cost of deleting lands entirely in TEST code: charDB_test exists to test this function,
--     and copy_test/copy_ui_test use it to build their fixtures. Rewriting three working suites is
--     churn in the layer that has produced the most defects during this refactor.
--   * Its remaining value is real: those copy suites exercise VUI.CopyCharSettings through it.
--
-- ⚠ BUT DO NOT USE IT FOR NEW WORK, and do not "restore" a module to it. Its two behaviours are
-- precisely the ones that caused the defects this refactor removed:
--   1. It returns the ACCOUNT ROOT when the character key is unresolvable, so anything called at
--      ADDON_LOADED writes per-character keys into account-wide storage. That is how
--      AdvancedOptions seeded its per-character CVar cache account-wide at load time.
--   2. It seeds a new character's slot from every non-`chars` root key, which pins whatever the
--      shipped default was at that moment -- audit finding D8, the reason a Delve position
--      confirmed on one character never reached any other.
-- VUI.BindScopedDB inverts both deliberately; see its header and scoped_db_test.
--
-- Binds (or re-binds) this character's settings slot inside `globalName`.
-- Returns the slot, or the legacy root if the key is not yet resolvable.
function VUI.BindCharDB(globalName, defaults)
    VUI._charDBs[globalName] = { defaults = defaults }
    local root = _G[globalName]
    if type(root) ~= "table" then root = {}; _G[globalName] = root end
    if type(root.chars) ~= "table" then root.chars = {} end

    local key = VUI.CharKey()
    if not key then return root end

    local slot = root.chars[key]
    if not slot then
        -- First bind for this character. Seed from the LEGACY top-level keys so it
        -- inherits whatever account-wide setup was in effect rather than bare
        -- defaults — without this, every character resets on upgrade.
        --
        -- The legacy block is deliberately NOT deleted: it remains the seed for
        -- characters that have not logged in since the change. Cost is a few
        -- hundred bytes; the alternative is those characters silently resetting.
        slot = {}
        for k, v in pairs(root) do
            if k ~= "chars" then slot[k] = VUI.DeepCopy(v) end
        end
        root.chars[key] = slot
    end

    if defaults then
        for k, v in pairs(defaults) do
            if slot[k] == nil then slot[k] = VUI.DeepCopy(v) end
        end
    end
    return slot
end

-- Characters that have a saved slot in `globalName`, sorted. Used by the
-- copy-settings feature; also handy for diagnostics.
function VUI.ListCharKeys(globalName)
    local root = _G[globalName]
    local out = {}
    if type(root) ~= "table" or type(root.chars) ~= "table" then return out end
    for k in pairs(root.chars) do out[#out + 1] = k end
    table.sort(out)
    return out
end

----------------------------------------------------------------
--  Copy settings between characters
--
--  Copies every registered per-character settings table from another character
--  onto this one, snapshotting this character's current values first so a single
--  undo can restore them.
--
--  ⚠ Slots are rewritten IN PLACE rather than replaced. Each module holds its slot
--  in a file-local `db`, and Blizzard's Settings framework holds the same table by
--  reference (see the "Per-character settings storage" header). Swapping in a new table would leave both
--  pointing at an orphan: the options panel would edit a table nobody reads, and
--  every module read would return pre-copy values until a reload. Keeping table
--  identity means the copy is live for anything that re-reads, and only Interface's
--  hook-based features need the reload they already require by policy.
--
--  Deliberately excluded: PriorityRotation (its rotations are keyed per character
--  AND per specialization, so they cannot map onto a different class) and
--  AuctionHouse (account-wide market data, nothing character-specific). Neither
--  calls VUI.BindScopedDB, which is what enrols a module here (VUI._charDBs), so both
--  are excluded automatically rather than by a list that could rot.
----------------------------------------------------------------

-- Characters that have a slot in ANY registered module, excluding this one.
function VUI.ListCopySources()
    local here, seen, out = VUI.CharKey(), {}, {}
    for globalName in pairs(VUI._charDBs) do
        for _, key in ipairs(VUI.ListCharKeys(globalName)) do
            if key ~= here and not seen[key] then
                seen[key] = true
                out[#out + 1] = key
            end
        end
    end
    table.sort(out)
    return out
end

local function LibDB()
    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    return _G.VeritasUI_LibDB
end

-- Rewrite `slot` in place to hold exactly `values`, then re-seed anything missing
-- from `defaults`. Table identity is preserved; see the section header.
-- `keep` (the module's keepOnCopy set): keys left exactly as they are in `slot`.
local function OverwriteSlot(slot, values, defaults, keep)
    keep = keep or {}
    for k in pairs(slot) do if not keep[k] then slot[k] = nil end end
    for k, v in pairs(values) do if not keep[k] then slot[k] = VUI.DeepCopy(v) end end
    if defaults then
        for k, v in pairs(defaults) do
            if slot[k] == nil then slot[k] = VUI.DeepCopy(v) end
        end
    end
end

-- Returns ok, message.
function VUI.CopyCharSettings(sourceKey)
    local destKey = VUI.CharKey()
    if not destKey then return false, "This character is not identified yet." end
    if not sourceKey or sourceKey == "" then return false, "No source character given." end
    if sourceKey == destKey then return false, "That is this character." end

    local snapshot, copied = {}, 0
    for globalName, info in pairs(VUI._charDBs) do
        local root = _G[globalName]
        local src  = root and root.chars and root.chars[sourceKey]
        local dest = root and root.chars and root.chars[destKey]
        -- A module the SOURCE has never populated is skipped rather than reset to
        -- defaults: the user asked to copy a character's settings, not to wipe
        -- settings that character never expressed an opinion about.
        if src and dest then
            snapshot[globalName] = VUI.DeepCopy(dest)
            OverwriteSlot(dest, src, info and info.defaults, info and info.keep)
            copied = copied + 1
        end
    end

    if copied == 0 then
        return false, "Nothing to copy from " .. sourceKey .. "."
    end

    LibDB().lastCopy = {
        source = sourceKey,
        dest   = destKey,
        when   = time(),
        snapshot = snapshot,
    }
    return true, ("Copied settings from " .. VUI.COL.YELLOW .. "%s|r (%d module%s)."):format(
        sourceKey, copied, copied == 1 and "" or "s")
end

-- Is there an undoable copy for THIS character?
function VUI.GetUndoableCopy()
    local last = LibDB().lastCopy
    if type(last) ~= "table" then return nil end
    if last.dest ~= VUI.CharKey() then return nil end
    return last
end

-- Returns ok, message.
function VUI.UndoCharSettingsCopy()
    local last = VUI.GetUndoableCopy()
    if not last then return false, "Nothing to undo on this character." end
    local restored = 0
    for globalName, values in pairs(last.snapshot or {}) do
        local root = _G[globalName]
        local dest = root and root.chars and root.chars[last.dest]
        if dest then
            local info = VUI._charDBs[globalName]
            OverwriteSlot(dest, values, info and info.defaults, info and info.keep)
            restored = restored + 1
        end
    end
    LibDB().lastCopy = nil
    if restored == 0 then return false, "Nothing could be restored." end
    return true, ("Restored this character's settings from before the copy (%d module%s)."):format(
        restored, restored == 1 and "" or "s")
end

----------------------------------------------------------------
--  /vui hover — mouse-focus parent-chain dump (diagnostic)
--
--  Answers "why did the bar fade while I was hovering that?" with the real
--  frame hierarchy instead of a guess. HookHoverFade keeps a bar visible when the
--  cursor is over the bar, a direct child, a DESCENDANT at any depth, or a known
--  flyout global; if a widget satisfies none of those, this names it and its whole
--  parent chain so the gap can be closed by measurement.
--
--  Sampling is DELAYED because a slash command necessarily leaves the cursor in
--  the chat box — there is no way to run it while hovering the thing in question.
----------------------------------------------------------------
local HOVER_PROBE_DELAY = 5

local function DumpHoverChain()
    local f = GetMouseFocus and GetMouseFocus()
    if not f then
        VUI.Print("VeritasUI", "Nothing under the cursor when sampled.")
        return
    end
    VUI.Print("VeritasUI", "Mouse-focus parent chain:")
    -- Raw print for copy-paste fidelity (suite print-split policy).
    local depth = 0
    while f and depth < 12 do
        local name = "<unnamed>"
        if f.GetName then
            local ok, n = pcall(f.GetName, f)
            if ok and n then name = n end
        end
        local kind = "?"
        if f.GetObjectType then
            local ok, t = pcall(f.GetObjectType, f)
            if ok and t then kind = t end
        end
        print(("   %d) %s  (%s)"):format(depth, name, kind))
        if not f.GetParent then break end
        local ok, parent = pcall(f.GetParent, f)
        if not ok then break end
        f = parent
        depth = depth + 1
    end
    for i = 1, #HOVER_FLYOUT_GLOBALS do
        local name = HOVER_FLYOUT_GLOBALS[i]
        local fo = _G[name]
        print(("   flyout global %s: %s"):format(name,
            fo and (fo.IsShown and fo:IsShown() and "SHOWN" or "hidden") or "absent"))
    end
end

function VUI.ProbeHoverChain()
    VUI.Print("VeritasUI", ("Move the cursor onto the element and hold still — sampling in %ds."):format(
        HOVER_PROBE_DELAY))
    C_Timer.After(HOVER_PROBE_DELAY, DumpHoverChain)
end

-- /vui padtrace (diagnostic, audit 2026-12-11 A2): "Interface action failed because of an AddOn" with a controller is
-- Blizzard's refusal message, and the taint log does not record it (it is not a blocked protected call). This records
-- where it came from: a post-hook on DisplayInterfaceActionBlockedMessage, which the controller code calls for it
-- (Blizzard_GamepadSmartNavigation/SmartNavigation.lua:83-84, SecureHelper.lua:17-20), saving the call stack into
-- VeritasUI_LibDB.padTrace (last 10) for reading after logout. Off until typed; one-way for the session (a /reload
-- ends it). Changes nothing Blizzard does: the hook runs after the message.
local padTraceOn = false
function VUI.PadTrace()
    if padTraceOn then VUI.Print("VeritasUI", "Pad trace is already on; /reload turns it off."); return end
    if type(_G.DisplayInterfaceActionBlockedMessage) ~= "function" then
        VUI.Print("VeritasUI", "Pad trace: this client has no DisplayInterfaceActionBlockedMessage."); return
    end
    padTraceOn = true
    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    _G.VeritasUI_LibDB.padTrace = {}
    hooksecurefunc("DisplayInterfaceActionBlockedMessage", function()
        local t = _G.VeritasUI_LibDB.padTrace
        if type(t) ~= "table" or #t >= 10 then return end
        -- Which of the controller code's own fields hold a value written by an AddOn (issecurevariable: false + the
        -- AddOn's name): the refusal means its path was already insecure, and the field it read says from where.
        local tainted = {}
        local function Scan(tbl, label)
            if type(tbl) ~= "table" or not _G.issecurevariable then return end
            for k in pairs(tbl) do
                if (type(k) == "string" or type(k) == "number") and #tainted < 80 then
                    local ok, secure, who = pcall(_G.issecurevariable, tbl, k)
                    if ok and secure == false then tainted[#tainted + 1] = label .. "." .. k .. "=" .. tostring(who) end
                end
            end
        end
        local fcm = _G.GamepadMode and _G.GamepadMode.FrameControlsManager
        Scan(_G.SmartNavigation, "SmartNavigation")
        Scan(fcm, "FrameControlsManager")
        if type(fcm) == "table" then
            Scan(fcm.shownFrames, "FCM.shownFrames")
            local ff = fcm.focusedFrame
            local okN, nm = pcall(function() return ff and ff.GetDebugName and ff:GetDebugName() end)
            tainted[#tainted + 1] = "focused=" .. tostring(okN and nm or ff)
        end
        -- Audit 2026-12-11 A18: which list the controller was scrolling, and which of its fields (and the Auction
        -- House's list objects) an AddOn wrote. Reads only.
        local function Name(f)
            local okD, nm = pcall(function() return f and f.GetDebugName and f:GetDebugName() end)
            return tostring(okD and nm or f)
        end
        local sn = _G.SmartNavigation
        if type(sn) == "table" then
            tainted[#tainted + 1] = "button=" .. Name(sn.currentButton)
            local info = sn.activeInfo
            Scan(info, "SN.activeInfo")
            local groups = type(info) == "table" and info.buttonGroups
            local main = type(groups) == "table" and groups.mainGroup
            local focused = type(groups) == "table" and groups.focusedGroup
            for gi, g in ipairs({ main or false, focused or false }) do
                if type(g) == "table" and type(g.scrollFrames) == "table" then
                    for i, sf in ipairs(g.scrollFrames) do
                        local fr = type(sf) == "table" and sf.scrollFrame
                        local label = "SF" .. gi .. "." .. i .. ":" .. Name(fr)
                        tainted[#tainted + 1] = label
                        Scan(sf, label .. "{info}")
                        Scan(fr, label)
                        local okV, view = pcall(function() return fr and fr.GetView and fr:GetView() end)
                        if okV and type(view) == "table" then Scan(view, label .. ".view") end
                    end
                end
            end
        end
        local ahf = _G.AuctionHouseFrame
        if type(ahf) == "table" then
            local lists = {
                { ahf.BrowseResultsFrame and ahf.BrowseResultsFrame.ItemList, "AH.Browse.ItemList" },
                { ahf.ItemBuyFrame and ahf.ItemBuyFrame.ItemList, "AH.ItemBuy.ItemList" },
                { ahf.CategoriesList, "AH.CategoriesList" },
                { ahf.SearchBar, "AH.SearchBar" },
                { ahf.SearchBar and ahf.SearchBar.SearchBox, "AH.SearchBox" },
            }
            for _, e in ipairs(lists) do
                local obj, label = e[1], e[2]
                if type(obj) == "table" then
                    Scan(obj, label)
                    if type(obj.ScrollBox) == "table" then
                        Scan(obj.ScrollBox, label .. ".ScrollBox")
                        local okV, view = pcall(function() return obj.ScrollBox:GetView() end)
                        if okV and type(view) == "table" then Scan(view, label .. ".view") end
                    end
                end
            end
        end
        t[#t + 1] = { at = date("%H:%M:%S"), stack = _G.debugstack(2, 30, 0), tainted = tainted }
        VUI.Print("VeritasUI", format("Pad trace: refusal #%d recorded.", #t))
    end)
    VUI.PadWatchStart()
    VUI.Print("VeritasUI", "Pad trace on: each \"Interface action failed\" is recorded until /reload.")
end

-- Pad watch (diagnostic, audit 2026-12-11 Q4, landmine 219), armed by /vui padtrace: WHEN the controller's state
-- first reads as written by an AddOn, not only that it did. Every frame it reads, without writing anything of
-- Blizzard's: the controller code's focus fields, the globals its focus path reads and every GamepadMode field. A
-- change is logged with the time; our own window opens and closes, the bag calls and every blocked action of ours
-- stamp the log (VUI.PadStamp), so a change inside one of our calls shows between its two stamps. (The key
-- binding buttons' click scripts were dropped from it: issecurevalue read every one as AddOn-made at arming, before
-- any code of ours ran, so it could not tell anything apart -- owner's log 2026-12-12 09:56.) Polling only: no hook
-- and no callback of ours goes into Blizzard's tables. Saved as VeritasUI_LibDB.padWatch (first 150), on /reload.
local PAD_GLOBALS = { "SmartNavigation", "GamepadMode", "InputUtil", "GetScaledCenter", "InGlue",
    "RaidTargetingFreeSelection" }
local PAD_FCM_KEYS = { "focusedFrame", "isUIFocused", "fallThroughCatcherActive", "shownFrames", "topSuspendedFrame",
    "gamepadBindings" }
local PAD_SHOWN = { "VeritasUI_JunkListsWindow", "ContainerFrameCombinedBags", "SettingsPanel", "SmartNavigation",
    "GamepadHudMode" }
local padWatchLog

local function PadSnapshot()
    local bad = {}
    local isv = _G.issecurevariable
    local function Var(tbl, k, label)
        if not isv then return end
        local ok, secure, who = pcall(isv, tbl, k)
        if ok and secure == false then bad[#bad + 1] = label .. "=" .. tostring(who) end
    end
    local gm = _G.GamepadMode
    local fcm = type(gm) == "table" and gm.FrameControlsManager
    if type(fcm) == "table" then
        for _, k in ipairs(PAD_FCM_KEYS) do Var(fcm, k, "FCM." .. k) end
    end
    for _, g in ipairs(PAD_GLOBALS) do Var(_G, g, g) end
    if type(gm) == "table" then
        for k in pairs(gm) do if type(k) == "string" then Var(gm, k, "GamepadMode." .. k) end end
    end
    -- Audit 2026-12-11 A18: the Auction House lists' data providers (what a full refresh writes), so the moment one
    -- is written by an AddOn shows between our stamps.
    local ahf = _G.AuctionHouseFrame
    if type(ahf) == "table" then
        local lists = {
            { ahf.BrowseResultsFrame and ahf.BrowseResultsFrame.ItemList, "Browse" },
            { ahf.ItemBuyFrame and ahf.ItemBuyFrame.ItemList, "ItemBuy" },
            { ahf.CategoriesList, "Categories" },
        }
        for _, e in ipairs(lists) do
            local box = type(e[1]) == "table" and e[1].ScrollBox
            if type(box) == "table" then
                Var(box, "dataProvider", e[2] .. ".box.dataProvider")
                local okV, view = pcall(function() return box:GetView() end)
                if okV and type(view) == "table" then Var(view, "dataProvider", e[2] .. ".view.dataProvider") end
            end
        end
        -- The browse list's own state, which the next refresh reads (Blizzard_AuctionHouseItemList.lua:255, :327), the
        -- results table (BrowseResultsFrame.lua:84-101), and whether the search box's text reads as AddOn-made
        -- (issecurevalue), which Blizzard's Search then sends (SearchBar.lua:202-206).
        local browse = ahf.BrowseResultsFrame
        local il = type(browse) == "table" and browse.ItemList
        if type(il) == "table" then
            Var(il, "state", "Browse.state")
            Var(il, "scrollFrameDirty", "Browse.scrollFrameDirty")
        end
        if type(browse) == "table" then Var(browse, "browseResults", "Browse.browseResults") end
        local sb = ahf.SearchBar and ahf.SearchBar.SearchBox
        local isval = _G.issecurevalue
        if type(sb) == "table" and sb.GetText and isval then
            local okT, text = pcall(sb.GetText, sb)
            if okT and text and text ~= "" then
                local okS, secure = pcall(isval, text)
                if okS and secure == false then bad[#bad + 1] = "SearchBox.text" end
            end
        end
    end
    table.sort(bad)
    local shown = {}
    for _, n in ipairs(PAD_SHOWN) do
        local f = _G[n]
        if type(f) == "table" and f.IsShown then
            local okI, s = pcall(f.IsShown, f)
            if okI and s then shown[#shown + 1] = n end
        end
    end
    local focus = "nil"
    if type(fcm) == "table" and fcm.focusedFrame then
        local ff = fcm.focusedFrame
        local okN, nm = pcall(function() return ff.GetDebugName and ff:GetDebugName() end)
        focus = tostring(okN and nm or ff)
    end
    return table.concat(bad, ", "), focus, table.concat(shown, " ")
end

local lastPadState
local function PadLog(event)
    if not padWatchLog then return end
    local bad, focus, shown = PadSnapshot()
    local state = bad .. "|" .. focus .. "|" .. shown
    if not event and state == lastPadState then return end
    lastPadState = state
    if #padWatchLog >= 150 then return end
    padWatchLog[#padWatchLog + 1] = { at = date("%H:%M:%S"), t = format("%.2f", GetTime()), event = event or "change",
        tainted = bad, focused = focus, shown = shown }
end

-- Our own code marks the log at its window opens and closes; a no-op unless /vui padtrace armed the watch.
function VUI.PadStamp(label)
    if padWatchLog then PadLog(label) end
end

function VUI.PadWatchStart()
    if padWatchLog then return end
    if type(_G.VeritasUI_LibDB) ~= "table" then _G.VeritasUI_LibDB = {} end
    padWatchLog = {}
    _G.VeritasUI_LibDB.padWatch = padWatchLog
    PadLog("armed")
    local f = CreateFrame("Frame")
    f:SetScript("OnUpdate", function() PadLog() end)
end

-- /vui stats (diagnostic, 2026-12-11): the stats the game reports for the item in the tooltip, and how Gear Score
-- scores them for this character -- which stats count and which do not. Delayed like /vui hover, so the owner can
-- hover the item after typing the command.
local function DumpItemStats()
    local okI, _, link = pcall(GameTooltip.GetItem, GameTooltip)
    if not (okI and link) then
        VUI.Print("VeritasUI", "No item in the tooltip when sampled.")
        return
    end
    VUI.Print("VeritasUI", "Item stats for " .. link .. ":")
    local okS, stats = pcall(C_Item.GetItemStats, link)
    if not (okS and type(stats) == "table") or next(stats) == nil then
        print("   (the game reports no stats -- details may not be loaded; hover it again and retry)")
    else
        for k, v in pairs(stats) do print(("   %s = %s"):format(tostring(k), tostring(v))) end
    end
    local GS = VUI.GearScore
    local W = GS and GS.Current and GS.Current()
    if not W then print("   Gear Score: no weights for this character"); return end
    print(("   Gear Score playstyle: %s"):format(tostring(W.profile and W.profile.name)))
    local okA, slot, new, worn = pcall(GS.AgainstWorn, link, W)
    if not okA then print("   AgainstWorn error: " .. tostring(slot)); return end
    print(("   AgainstWorn: slot %s, new %s, worn %s"):format(tostring(slot), tostring(new), tostring(worn)))
    local _, unscored = GS.Score(okS and stats or {}, nil, W)
    if type(unscored) == "table" then
        for k, v in pairs(unscored) do print(("   not scored for you: %s = %s"):format(tostring(k), tostring(v))) end
    end
end

function VUI.ProbeItemStats()
    VUI.Print("VeritasUI", ("Hover the item and hold still — sampling in %ds."):format(HOVER_PROBE_DELAY))
    C_Timer.After(HOVER_PROBE_DELAY, DumpItemStats)
end

----------------------------------------------------------------
--  TEMPORARY rectProbe (Forever Expert plan step 2, 2026-12-19): measured positions in BOTH games
----------------------------------------------------------------
-- Records exact rects of the controller-UI windows and pieces we place by hand, plus what each footer texture
-- draws (atlas, file, desaturation, vertex colour) and which hint-box entries show, into
-- VeritasUI_LibDB.rectProbe[game].snaps[n] (each snapshot its own table, with its time and reason; the latest per
-- reason kept, at most 300). Snapshots are taken 0.5 s after any watched window or page shows and on /vui rects.
-- Strip before merge, with the probe table in SavedVariables.
-- Forever's hint box is GamepadPersistentInputLegend, ours VUIGP_; Forever's bags start on the gamepad bag bar's
-- backpack button (ContainerFrame.lua:3564, Camelot/MainMenuBarBagButtons.xml:99-102).
-- Every window and page the audit (forever-expert/audit-2026-12-19.md) needs measured, in one pass; paths may be
-- dotted (child pages). Names are both games' unless noted; what a game lacks is skipped. Forever's stable is
-- PetStableFrame (Camelot), Retail's StableFrame; Forever's gamepad group loot is GamepadGroupLootRollFrame.
local RECT_WINDOWS = { "ProfessionsFrame", "ProfessionsFrame.CraftingPage", "ProfessionsFrame.BookPage",
    "ProfessionsFrame.SpecPage", "ProfessionsBookFrame", "StackSplitFrame", "ContainerFrameCombinedBags",
    "WorldMapFrame", "QuestLogPopupDetailFrame", "LootFrame", "MerchantFrame", "MailFrame", "InboxFrame",
    "SendMailFrame", "OpenMailFrame", "ClassTrainerFrame", "CharacterFrame", "PaperDollFrame", "ReputationFrame",
    "EquipmentFlyoutFrame", "PlayerSpellsFrame", "PlayerSpellsFrame.SpellBookFrame", "PlayerSpellsFrame.TalentsFrame",
    "GossipFrame", "QuestFrame", "ItemTextFrame", "GameMenuFrame", "TradeFrame", "InspectFrame", "MacroFrame",
    "MacroPopupFrame", "ChannelFrame", "CreateChannelPopup", "CommunitiesFrame", "FriendsFrame", "PVEFrame",
    "PetStableFrame", "StableFrame", "SettingsPanel", "ReadyCheckFrame", "RolePollPopup", "GuildInviteFrame",
    "GamepadGroupLootRollFrame", "GroupLootContainer", "GroupLootFrame1", "GroupLootFrame2", "GroupLootFrame3",
    "GroupLootFrame4", "GroupLootHistoryFrame", "PVPReadyDialog", "LFGDungeonReadyDialog", "LFGDungeonReadyPopup",
    "ScriptErrorsFrame", "TransmogFrame", "ColorPickerFrame", "ChatFrame1", "GeneralDockManager",
    "StaticPopup1", "StaticPopup2", "StaticPopup3", "StaticPopup4" }
local RECT_NUM_BAGS = _G.NUM_CONTAINER_FRAMES or 13
for i = 1, RECT_NUM_BAGS do RECT_WINDOWS[#RECT_WINDOWS + 1] = "ContainerFrame" .. i end
-- Recorded whenever shown (not watched for opening): bars, hint boxes, pointers, the item on the cursor, scroll
-- hints, footer owners parented elsewhere (Minimap tracking menu / buff footers sit on GameTooltip, Minimap.lua:688,
-- BuffFrame.lua:859).
local RECT_ROOTS = { "BagsBar", "MainMenuBarBackpackButton", "GamepadBagBar", "GamepadBackpackButton",
    "GamepadPersistentInputLegend", "VUIGP_GamepadPersistentInputLegend", "VUIGP_NavAmountPrompt",
    "VUIGP_NavFocusGlow", "SmartNavigation.Pointer", "VUIGP_NavPointer", "GamepadItemPickupCursor",
    "VUIGP_GamepadItemPickupCursor", "GamepadScrollBarHint", "VUIGP_GamepadScrollBarHint", "Minimap", "BuffFrame",
    "GameTooltip" }
for _, w in ipairs(RECT_WINDOWS) do RECT_ROOTS[#RECT_ROOTS + 1] = w end
-- Windows and pages watched for "just shown" (by our own OnUpdate below, never a hook on them).
local RECT_WATCHED_WINDOWS = RECT_WINDOWS
-- Forever's focus effects on a window (Blizzard_SharedXMLBase/FocusEffectTemplates.xml:70-75; header dialogs
-- FocusEffects.lua:58-73) and tab indicators; search boxes and their glyphs (Blizzard_ProfessionsFrame.lua:1122-1124,
-- Blizzard_ProfessionsRecipeList.xml:40, ContainerFrame.xml:341); popup buttons (GameDialog.xml:179-181,
-- StaticPopupGamepad.lua:46-80); the border pieces our glow traces (Glue/Prompts.lua:281-282).
local RECT_KEYS = {
    "CraftingPage", "CraftingPage.SchematicForm", "CraftingPage.RecipeList", "CraftingPage.CreateAllButton",
    "CraftingPage.CreateButton", "CraftingPage.CreateAllButton.Text", "CraftingPage.CreateButton.Text",
    "CraftingPage.CreateMultipleInputBox", "CraftingPage.GamepadCreateMultiple",
    "CraftingPage.GamepadCreateMultiple.ControlDescText.FontString", "CraftingPage.GamepadCreateMultiple.InputIcons",
    "CraftingPage.RecipeList.SearchBox", "CraftingPage.RecipeList.FilterDropdown",
    "CraftingPage.RecipeList.FilterDropdown.GamepadFocusIcon", "SearchBoxIcon",
    "ControlDescText.FontString", "InputIcon1", "FrameGlow", "FrameGlow.GlowTexture", "FrameGlow.HeaderGlowTexture",
    "LeftJumpHint", "RightJumpHint", "FocusJumpHint", "TabIndicators", "footer.inputLegend", "OkayButton",
    "CancelButton", "ScrollContainer", "QuestLog", "NineSlice", "Border", "Header", "CloseButton",
    "MaximizeMinimizeButton", "Inset", "TitleContainer",
    "ButtonContainer.Button1", "ButtonContainer.Button2", "ButtonContainer.Button3", "ButtonContainer.Button4",
    "ExtraButton",
}
-- Frames whose children are recorded (Forever's AddGamepadIconToButton glyphs, our craft glyphs, tab indicators,
-- popup buttons' glyphs).
local RECT_CHILDREN = { "CraftingPage.CreateAllButton", "CraftingPage.CreateButton", "TabIndicators",
    "ButtonContainer.Button1", "ButtonContainer.Button2", "ButtonContainer.Button3", "ButtonContainer.Button4",
    "ExtraButton" }
-- Our footer legends (parent keys on UIParent, CreateInputLegend's SetParentKey). Forever's footers are found on each
-- window: any field holding a PromptedBindingFooter (.inputLegend), any field that is a legend itself (.promptFrames:
-- a footer's legend is the child key debugName.."inputLegend" on its parent, PromptedBindingFooter.lua:283), or the
-- window's own .inputLegend (ScriptErrorsFrame, Blizzard_ScriptErrorsFrame.lua:293).
local RECT_LEGENDS = { "UIParent.VUIGP_NavFooterLegend", "UIParent.VUIGP_ChatFooterLegend" }
-- Our L2/R2/View jump hints and L1/R1 tab glyphs (Glue/Prompts.lua tables, TEMPORARY globals).
local RECT_OUR_SETS = { "VUIGP_NavProbeHints", "VUIGP_NavProbeIndicators", "VUIGP_NavProbeChatIndicators" }
-- Our lazily made glyphs (TEMPORARY getters in Glue/Nav.lua, Glue/Prompts.lua).
local RECT_OUR_GETTERS = { VUIGP_NavProbeGlyphs = { "search glyph", "menu glyph" },
    VUIGP_NavProbeChatHint = { "chat scroll hint" } }

local function RectResolve(path)
    local obj = _G
    for part in path:gmatch("[^%.]+") do
        if type(obj) ~= "table" then return end
        obj = obj[part]
    end
    if type(obj) == "table" then return obj end
end

local function Num(v) return type(v) == "number" and math.floor(v * 100 + 0.5) / 100 or nil end

local function RectOf(o)
    if type(o) ~= "table" or not o.GetLeft then return end
    local e = { shown = o.IsVisible and o:IsVisible() or false, objType = o.GetObjectType and o:GetObjectType() }
    local ok = pcall(function()
        e.l, e.r, e.t, e.b = Num(o:GetLeft()), Num(o:GetRight()), Num(o:GetTop()), Num(o:GetBottom())
        e.w, e.h = Num(o:GetWidth()), Num(o:GetHeight())
        e.es = Num(o.GetEffectiveScale and o:GetEffectiveScale())
        -- Forever dims by alpha (prompts 0.5, InputPrompts.lua:132,168; unfocused popups; the glow's opacity).
        e.a = Num(o.GetAlpha and o:GetAlpha())
        e.ea = Num(o.GetEffectiveAlpha and o:GetEffectiveAlpha())
        if o.GetText then e.text = o:GetText() end
        if o.GetStringWidth then e.sw = Num(o:GetStringWidth()) end
        -- What draws over what (the Set Amount text went missing at Forever's spot on 6c4762f).
        if o.GetFrameLevel then
            e.lvl = ("%s %s"):format(tostring(o:GetFrameStrata()), tostring(o:GetFrameLevel()))
        elseif o.GetDrawLayer then
            e.lvl = ("%s %s"):format(tostring((o:GetDrawLayer())), tostring(select(2, o:GetDrawLayer())))
        end
        if o.IsTruncated then e.trunc = o:IsTruncated() end
        if o.GetTextColor then
            local r, g, b, a = o:GetTextColor()
            e.tc = ("%s,%s,%s,%s"):format(Num(r), Num(g), Num(b), Num(a))
        end
        if o.GetFont then
            local font, size, flags = o:GetFont()
            e.font = ("%s %s %s"):format(tostring(font), tostring(Num(size)), tostring(flags))
        end
        if o.GetObjectType and o:GetObjectType() == "Texture" then
            e.atlas = o.GetAtlas and o:GetAtlas() or nil
            e.file = o.GetTexture and o:GetTexture() or nil
            e.desat = Num(o.GetDesaturation and o:GetDesaturation())
            local r, g, b, a = o:GetVertexColor()
            e.vc = ("%s,%s,%s,%s"):format(Num(r), Num(g), Num(b), Num(a))
            e.vuiAtlas = o.vuiAtlas
        end
        local n = o.GetNumPoints and o:GetNumPoints() or 0
        for i = 1, n do
            local p, rel, rp, x, y = o:GetPoint(i)
            e["pt" .. i] = ("%s %s %s %s %s"):format(tostring(p), rel and (rel.GetName and rel:GetName()
                or tostring(rel)) or "nil", tostring(rp), tostring(Num(x)), tostring(Num(y)))
        end
    end)
    if not ok then e.err = true end
    return e
end

-- Every texture under a footer legend (depth 4), and every prompt frame it holds.
local function LegendDump(out, path, legend)
    local n = 0
    local function walk(f, depth, label)
        if not f or depth > 4 then return end
        if f.GetRegions then
            for _, r in ipairs({ f:GetRegions() }) do
                if r.GetObjectType and r:GetObjectType() == "Texture" then
                    n = n + 1
                    out[path .. "#tex" .. n .. " " .. label] = RectOf(r)
                end
            end
        end
        if f.GetChildren then
            for i, c in ipairs({ f:GetChildren() }) do walk(c, depth + 1, label .. "." .. i) end
        end
    end
    walk(legend, 1, "")
    if type(legend.promptFrames) == "table" then
        for key, pf in pairs(legend.promptFrames) do
            local e = RectOf(pf)
            local fs = pf.ControlDescText and pf.ControlDescText.FontString
            if e and fs then e.text = fs:GetText() end
            out[path .. "#prompt " .. tostring(key)] = e
            if fs then out[path .. "#prompt " .. tostring(key) .. " text"] = RectOf(fs) end
        end
    end
end

-- Shown entries of the hint box (persistent legend): which groups are up.
local function HintDump(out, path, frame)
    local function walk(f, depth, label)
        if not f or depth > 5 then return end
        local fs = f.ControlDescText and f.ControlDescText.FontString
        if fs and f:IsVisible() then out[path .. "#entry " .. label] = RectOf(fs) end
        if f.GetChildren then
            for i, c in ipairs({ f:GetChildren() }) do walk(c, depth + 1, label .. "." .. i) end
        end
    end
    walk(frame, 1, "")
end

-- A button's child frames (glyphs) and their textures, one level down.
local function ChildDump(out, path, f)
    if not (f and f.GetChildren) then return end
    for i, c in ipairs({ f:GetChildren() }) do
        out[path .. "#child" .. i] = RectOf(c)
        if c.GetRegions then
            for j, r in ipairs({ c:GetRegions() }) do out[path .. "#child" .. i .. ".r" .. j] = RectOf(r) end
        end
    end
end

-- One window, page or frame: its rect, the keyed pieces, glyph children, hint entries, footers, and the focus
-- effects on its FocusFrameParent when it names one (the world map's are on BorderFrame, Blizzard_WorldMap.xml:69,
-- FocusEffects.lua:101).
local function RectWalk(f, key)
    local o = f
    for part in key:gmatch("[^%.]+") do o = type(o) == "table" and o[part] or nil end
    if type(o) == "table" then return o end
end

local RectSnapshot   -- defined below; the menu callback calls it

local function RecordRoot(snap, root, f, depth)
    snap[root] = RectOf(f)
    for _, key in ipairs(RECT_KEYS) do
        local o = RectWalk(f, key)
        if key == "CraftingPage.GamepadCreateMultiple.InputIcons" and o then
            for i, icon in ipairs(o) do snap[root .. "." .. key .. "." .. i] = RectOf(icon) end
        elseif o then
            snap[root .. "." .. key] = RectOf(o)
        end
    end
    for _, key in ipairs(RECT_CHILDREN) do
        local o = RectWalk(f, key)
        if o then
            ChildDump(snap, root .. "." .. key, o)
            -- Forever's Camelot buttons (SharedButtonSmallTemplate) have no .Text key.
            if o.GetFontString then snap[root .. "." .. key .. "#fontstring"] = RectOf(o:GetFontString()) end
        end
    end
    if root == "VUIGP_GamepadPersistentInputLegend" or root == "GamepadPersistentInputLegend" then
        HintDump(snap, root, f)
    end
    -- Forever's footers: the window's own .inputLegend, every field holding a footer (.inputLegend), every field
    -- that is a legend (.promptFrames). One pcall per field, so one bad field never hides the others.
    local function Footer(path, lg)
        if type(lg) == "table" and type(lg.promptFrames) == "table" and lg.IsVisible and lg:IsVisible() then
            snap[path] = RectOf(lg)
            LegendDump(snap, path, lg)
        end
    end
    pcall(Footer, root .. ".inputLegend", f.inputLegend)
    local okPairs, fields = pcall(function()
        local t = {}
        for k, v in pairs(f) do
            if type(k) == "string" and type(v) == "table" then t[#t + 1] = k end
        end
        return t
    end)
    if okPairs then
        for _, k in ipairs(fields) do
            pcall(function()
                local v = f[k]
                Footer(root .. "." .. k .. ".inputLegend", v.inputLegend)
                Footer(root .. "." .. k, v)
            end)
        end
    end
    local fp = type(f.FocusFrameParent) == "string" and f[f.FocusFrameParent]
    if type(fp) == "table" and not depth then
        RecordRoot(snap, root .. "." .. f.FocusFrameParent, fp, 1)
    end
end

local rectOpenMenu
if EventRegistry then
    EventRegistry:RegisterCallback("MenuProxy.OnShow", function(_, m)
        rectOpenMenu = m
        C_Timer.After(0.5, function() RectSnapshot("menu shown") end)
    end, RECT_LEGENDS)
end

RectSnapshot = function(reason)
    local db = LibDB()
    db.rectProbe = db.rectProbe or {}
    local game = VUI.IS_FOREVER and "forever" or "retail"
    local g = db.rectProbe[game] or { snaps = {} }
    db.rectProbe[game] = g
    local version, build = GetBuildInfo()
    local snap = { _build = tostring(version) .. " (" .. tostring(build) .. ")",
        _when = date("%Y-%m-%d %H:%M:%S"), _reason = tostring(reason),
        _uiparent = { es = Num(UIParent:GetEffectiveScale()), w = Num(UIParent:GetWidth()),
            h = Num(UIParent:GetHeight()) } }
    for i = #g.snaps, 1, -1 do
        if g.snaps[i]._reason == snap._reason then table.remove(g.snaps, i) end   -- the latest per reason
    end
    g.snaps[#g.snaps + 1] = snap
    while #g.snaps > 300 do table.remove(g.snaps, 1) end
    local count = 0
    for _, root in ipairs(RECT_ROOTS) do
        local f = RectResolve(root)
        if f and f.IsVisible and f:IsVisible() then
            RecordRoot(snap, root, f)
            count = count + 1
        end
    end
    -- The open Blizzard menu (our MenuProxy.OnShow callback below keeps it; Menu.lua:1848).
    if rectOpenMenu and rectOpenMenu.IsVisible and rectOpenMenu:IsVisible() then
        RecordRoot(snap, "#menu", rectOpenMenu)
        ChildDump(snap, "#menu", rectOpenMenu)
        count = count + 1
    end
    for _, path in ipairs(RECT_LEGENDS) do
        local lg = RectResolve(path)
        if lg and lg.IsVisible and lg:IsVisible() then
            snap[path] = RectOf(lg)
            LegendDump(snap, path, lg)
        end
    end
    -- Our jump hints and tab glyphs.
    for _, set in ipairs(RECT_OUR_SETS) do
        local t = _G[set]
        if type(t) == "table" then
            for k, fr in pairs(t) do
                if type(fr) == "table" and fr.IsVisible and fr:IsVisible() then
                    snap[set .. "." .. tostring(k)] = RectOf(fr)
                    ChildDump(snap, set .. "." .. tostring(k), fr)
                end
            end
        end
    end
    for getter, labels in pairs(RECT_OUR_GETTERS) do
        local fn = _G[getter]
        if type(fn) == "function" then
            local got = { fn() }
            for i, label in ipairs(labels) do
                local fr = got[i]
                if type(fr) == "table" and fr.IsVisible and fr:IsVisible() then
                    snap["#ours " .. label] = RectOf(fr)
                    ChildDump(snap, "#ours " .. label, fr)
                end
            end
        end
    end
    -- The button the controller is on (0.5 s after a window shows = its start button): Forever's SmartNavigation,
    -- ours VUIGP_NavProbeCurrent (Glue/Nav.lua).
    pcall(function()
        local sn = _G.SmartNavigation
        local b = sn and sn.GetCurrentButton and sn:GetCurrentButton()
        if b then
            local e = RectOf(b) or {}
            e.debugName = b.GetDebugName and b:GetDebugName() or nil
            local af = sn.GetActiveFrame and sn:GetActiveFrame()
            e.window = af and af.GetDebugName and af:GetDebugName() or nil
            snap["#current forever"] = e
        end
    end)
    pcall(function()
        local fn = _G.VUIGP_NavProbeCurrent
        local b, win
        if fn then b, win = fn() end
        if b then
            local e = RectOf(b) or {}
            e.debugName = b.GetDebugName and b:GetDebugName() or nil
            e.window = win and win.GetDebugName and win:GetDebugName() or nil
            snap["#current ours"] = e
        end
    end)
    return count
end

-- No script hook on any Blizzard frame (landmine 2: HookScript on a Blizzard frame is a taint source; landmine 114:
-- BagsBar). Our own frame looks every 0.25 s; a window that became visible is recorded 0.5 s later.
local rectWatch = CreateFrame("Frame")
local rectWasShown, rectElapsed = {}, 0
rectWatch:SetScript("OnUpdate", function(_, dt)
    rectElapsed = rectElapsed + dt
    if rectElapsed < 0.25 then return end
    rectElapsed = 0
    for _, root in ipairs(RECT_WATCHED_WINDOWS) do
        local f = RectResolve(root)
        local shown = f and f.IsVisible and f:IsVisible() or false
        if shown and not rectWasShown[root] then
            C_Timer.After(0.5, function() RectSnapshot("shown " .. root) end)
        end
        rectWasShown[root] = shown
    end
end)

-- label: "/vui rects buyback" keeps its own snapshot (the latest per reason is kept, so unlabelled manual
-- snapshots replace each other).
function VUI.ProbeRects(label)
    local reason = "/vui rects" .. ((label and label ~= "") and (" " .. label) or "")
    local n = RectSnapshot(reason)
    VUI.Print("VeritasUI", ("rectProbe: %d window(s) recorded as \"%s\" (%s). Saved at /reload or logout."):format(n,
        reason, VUI.IS_FOREVER and "Forever" or "Retail"))
end

----------------------------------------------------------------
--  /veritasui slash command
----------------------------------------------------------------
-- Each module's command, for the /vui listing. Only modules that are actually loaded are shown.
local MODULE_COMMANDS = {
    { "VeritasUI_AuctionHouse",     "/ah",  "Auction House" },
    { "VeritasUI_AdvancedOptions",  "/ao",  "Advanced Options" },
    { "VeritasUI_Interface",        "/interface", "Interface" },
    { "VeritasUI_PriorityRotation", "/pr",  "Priority Rotation" },
    { "VeritasUI_QualityOfLife",    "/qol", "Quality of Life" },
    { "VeritasUI_ZoneQuests",       "/zq",  "Zone Quests" },
}

SLASH_VERITASUI1 = "/veritasui"
SLASH_VERITASUI2 = "/vui"
SlashCmdList["VERITASUI"] = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(.-)%s*$")
    if cmd == "taint" then
        DumpTaintLog()
    elseif cmd == "taint clear" then
        local db = TaintDB()
        if db then
            db.taintLog = {}
            db.taintLogDropped = nil
        end
        VUI.Print("VeritasUI", "Blocked-action log cleared.")
    elseif cmd == "stats" then
        VUI.ProbeItemStats()
    elseif cmd == "hover" then
        VUI.ProbeHoverChain()
    elseif cmd == "pad" and VUI.ProbeGamepadNav then
        VUI.ProbeGamepadNav()
    elseif cmd == "padtrace" then
        VUI.PadTrace()
    elseif cmd == "rects clear" then   -- TEMPORARY rectProbe
        if type(_G.VeritasUI_LibDB) == "table" then _G.VeritasUI_LibDB.rectProbe = nil end   -- TEMPORARY rectProbe
        VUI.Print("VeritasUI", "rectProbe cleared.")   -- TEMPORARY rectProbe
    elseif cmd == "rects" or cmd:match("^rects%s") then   -- TEMPORARY rectProbe
        VUI.ProbeRects(cmd:match("^rects%s+(.-)$"))   -- TEMPORARY rectProbe
    elseif cmd == "probe search" and VUI.ProbeSearchTaint then
        VUI.ProbeSearchTaint()
    elseif cmd == "copy" or cmd:match("^copy%s") then
        -- Text fallback for the Settings-panel button. The button is anchored by
        -- searching for Blizzard's "Defaults" button, which has a fallback anchor but
        -- is not guaranteed to be found; without this there would be no way to reach
        -- the feature if that search ever failed.
        local target = (msg or ""):match("^%s*[Cc][Oo][Pp][Yy]%s+(.-)%s*$")
        if not target or target == "" then
            local sources = VUI.ListCopySources()
            if #sources == 0 then
                VUI.Print("VeritasUI", "No other characters have saved settings yet.")
            else
                VUI.Print("VeritasUI", "Copy settings from which character?")
                for _, key in ipairs(sources) do
                    print(("   /vui copy %s"):format(key))
                end
            end
        else
            StaticPopup_Show("VERITASUI_COPY_SETTINGS", target, VUI.CharKey() or "?", target)
        end
    elseif cmd == "debug" then
        -- Suite-wide debug switch (audit S3): lived only as /ah debug, so it vanished with the
        -- Auction House module. /ah debug still works.
        VUI.debug = not VUI.debug
        VUI.Print("VeritasUI", "Debug prints " .. (VUI.debug and VUI.COL.GREEN .. "ON|r (suite-wide)"
            or VUI.COL.RED .. "OFF|r"))
    elseif cmd == "undocopy" then
        local last = VUI.GetUndoableCopy()
        if not last then
            VUI.Print("VeritasUI", "Nothing to undo on this character.")
        else
            StaticPopup_Show("VERITASUI_UNDO_COPY", tostring(last.source))
        end
    else
        VUI.Print("VeritasUI", "Version " .. VUI.VERSION .. " loaded.")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui taint|r — show recorded blocked-action events.")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui taint clear|r — reset that log.")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui hover|r — dump the parent chain under the cursor (5s delay).")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui stats|r — show an item's stats and how they score (5s delay).")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui copy|r — copy another character's settings onto this one.")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui undocopy|r — undo the last copy on this character.")
        VUI.Print("VeritasUI", VUI.COL.YELLOW .. "/vui debug|r — toggle debug output for every module.")
        local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded
        local lines = {}
        for _, m in ipairs(MODULE_COMMANDS) do
            if isLoaded and isLoaded(m[1]) then
                lines[#lines + 1] = VUI.COL.YELLOW .. m[2] .. "|r " .. m[3]
            end
        end
        if #lines > 0 then
            VUI.Print("VeritasUI", "Modules: " .. table.concat(lines, "  ·  "))
        end
    end
end

-- The one login line for the whole suite (audit S2, owner-chosen 2026-10-11). Each module used
-- to print its own "vX loaded" line -- six lines at every login, where WoW's own UI prints none.
-- Warnings and one-time notices still come from the modules themselves.
local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_LOGIN")
loginFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    VUI.Print("VeritasUI", format("VeritasUI v%s loaded — " .. VUI.COL.YELLOW .. "/vui|r for commands", VUI.VERSION))
end)
