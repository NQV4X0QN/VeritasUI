-- Window navigation, our own. Forever moves a highlight through a window's buttons with SmartNavigation, which
-- Retail ships but keeps off under keyboard-and-mouse style (Blizzard_GamepadSmartNavigation/SmartNavigation.lua:135;
-- `enabled` is set only in InitializeGamepad :189-194, reached from InputUtil's Gamepad transition, which Retail
-- never sends), and whose moving parts refuse AddOn callers (EnsureIsSecure: SelectButton, Navigate,
-- ActivateBinding). The windows' controller footers are never built either (ContainerFrame.lua:3669-3683), which is
-- why calling their FocusGamepad failed (build cd5c99d). So this file never runs a window's controller code.
--
-- It reads where the buttons are in every open window, moves Blizzard's own SmartNavigation pointer art
-- (SmartNavigationPointerTemplate) between them with the D-pad, and shows the button's highlight and tooltip as
-- SmartNavigation does (SelectButton: SetHighlightLocked, then the button's OnEnter). A and X are bound to a secure
-- click proxy (SecureTemplates.lua SECURE_ACTIONS.click -> delegate:Click(button)), so the click itself is the
-- game's, from a key press. The proxy's target is set from normal code, so this works out of combat only; in
-- combat the D-pad goes back to the bars (Press.lua navcombat driver).
local _, NS = ...
-- luacheck: globals GetUIPanel GameMenuFrame UISpecialFrames ContainerFrameCombinedBags NUM_CONTAINER_FRAMES
-- luacheck: globals GameTooltip

local PANEL_SLOTS = { "left", "center", "right", "doublewide", "fullscreen" }

local header = NS.pressHeader
local proxy = CreateFrame("Button", "VUIGP_NavClick", header or UIParent, "SecureActionButtonTemplate")
proxy:RegisterForClicks("AnyDown")
proxy:SetAttribute("type", "click")

local pointer = CreateFrame("Frame", "VUIGP_NavPointer", UIParent)
pointer:SetSize(32, 32)
pointer:SetFrameStrata("TOOLTIP")
pointer:Hide()
local art = CreateFrame("Frame", nil, pointer, "SmartNavigationPointerTemplate")
art:SetPoint("LEFT")
if art.Icon then art.Icon:SetFrameStrata("TOOLTIP") end

local current, active = nil, false

local function OpenWindows()
    local list, seen = {}, {}
    local function add(f)
        if f and not seen[f] and f.IsVisible and f:IsVisible() and not (f.IsForbidden and f:IsForbidden()) then
            seen[f] = true
            list[#list + 1] = f
        end
    end
    for _, key in ipairs(PANEL_SLOTS) do add(GetUIPanel(key)) end
    add(GameMenuFrame)
    add(ContainerFrameCombinedBags)
    for i = 1, NUM_CONTAINER_FRAMES or 13 do add(_G["ContainerFrame" .. i]) end
    for _, name in ipairs(UISpecialFrames or {}) do add(_G[name]) end
    return list
end

local function Candidates()
    local out, seen = {}, {}
    local function walk(f, depth)
        if depth > 14 or #out >= 600 or seen[f] then return end
        seen[f] = true
        if (f.IsForbidden and f:IsForbidden()) or not f:IsVisible() then return end
        if f:IsObjectType("Button") and f:IsMouseEnabled() and f:IsEnabled() and f:GetWidth() > 2 then
            out[#out + 1] = f
        end
        for _, child in ipairs({ f:GetChildren() }) do walk(child, depth + 1) end
    end
    for _, w in ipairs(OpenWindows()) do walk(w, 0) end
    return out
end

local function Deselect()
    if not current then return end
    pcall(current.UnlockHighlight, current)
    local leave = current:GetScript("OnLeave")
    if leave then pcall(leave, current) end
    if GameTooltip:GetOwner() == current then GameTooltip:Hide() end
    current = nil
end

local function Select(b)
    if b == current then return end
    Deselect()
    if not b then
        pointer:Hide()
        return
    end
    current = b
    proxy:SetAttribute("clickbutton", b)
    pcall(b.LockHighlight, b)
    -- Blizzard's own pointer position: its RIGHT on the button's LEFT, 10 in (SmartNavigation.xml cursorOffsetX,
    -- SmartNavigation.lua UpdateCursorPosition).
    pointer:ClearAllPoints()
    pointer:SetPoint("RIGHT", b, "LEFT", 10, 0)
    pointer:Show()
    if art.IntroAnim then art.IntroAnim:Play() end
    local enter = b:GetScript("OnEnter")
    if enter then pcall(enter, b, false) end
end

local function Contains(list, b)
    for _, c in ipairs(list) do if c == b then return true end end
end

-- The first button of a window, reading order (top row, then left), skipping its close button.
local function FirstButton(list)
    local best, bx, by
    for _, b in ipairs(list) do
        local x, y = b:GetCenter()
        local name = b:GetDebugName() or ""
        if x and not name:find("CloseButton") and not name:find("closeButton") then
            if not best or y > by + 4 or (math.abs(y - by) <= 4 and x < bx) then best, bx, by = b, x, y end
        end
    end
    return best
end

-- Nearest button in a direction: within a 60 degree-ish cone first, by distance along the direction plus twice the
-- sideways distance; if the cone is empty, anything on that side.
local DIRS = { Left = { -1, 0 }, Right = { 1, 0 }, Up = { 0, 1 }, Down = { 0, -1 } }
local function Neighbour(list, from, dir)
    local fx, fy = from:GetCenter()
    if not fx then return end
    local d = DIRS[dir]
    local best, bestScore, wide, wideScore
    for _, b in ipairs(list) do
        if b ~= from then
            local x, y = b:GetCenter()
            if x then
                local dx, dy = x - fx, y - fy
                local along = dx * d[1] + dy * d[2]
                local side = math.abs(dx * d[2] + dy * d[1])
                if along > 2 then
                    local score = along + 2 * side
                    if side <= along * 1.7 then
                        if not bestScore or score < bestScore then best, bestScore = b, score end
                    elseif not wideScore or score < wideScore then
                        wide, wideScore = b, score
                    end
                end
            end
        end
    end
    return best or wide
end

local function SetActive(on)
    if not header or on == active or InCombatLockdown() then return end
    active = on
    header:SetAttribute("navon", on and 1 or 0)
    if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
end

for dir in pairs(DIRS) do
    local b = CreateFrame("Button", "VUIGP_Nav" .. dir, header or UIParent)
    b:SetScript("OnClick", function()
        if InCombatLockdown() then return end
        local list = Candidates()
        if not current or not Contains(list, current) then
            Select(FirstButton(list))
            return
        end
        local n = Neighbour(list, current, dir)
        if n then Select(n) end
    end)
end

-- 0.1 s watch out of combat: windows come and go, buttons appear (bag slots, merchant pages).
local watch = CreateFrame("Frame")
local elapsed = 0
watch:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.1 or InCombatLockdown() then return end
    elapsed = 0
    local list = Candidates()
    if #list == 0 then
        Select(nil)
        SetActive(false)
        return
    end
    if not current or not Contains(list, current) then Select(FirstButton(list)) end
    SetActive(true)
end)
watch:RegisterEvent("PLAYER_REGEN_DISABLED")
watch:SetScript("OnEvent", function()
    -- Combat: the bars take the D-pad back (navcombat driver); the pointer goes with them.
    Deselect()
    pointer:Hide()
end)
watch:Hide()

function NS.SetNavPath(on)
    watch:SetShown(on)
    if not on then
        Select(nil)
        SetActive(false)
    end
end
