-- VeritasUI_QualityOfLife / NameplateAuraTips.lua
-- Tooltips on Nameplate Auras (owner's request, 2026-11-28): hover a buff or debuff icon on a nameplate to see its
-- tooltip. WoW Forever only. Kept out of QualityOfLife.lua, whose main chunk is at Lua's 200-locals limit.
--
-- Retail already does this (Blizzard_NamePlateAuras.xml:4 enableMouse, :48 OnEnter; .lua:9-28: the tooltip is
-- SetUnitAuraByAuraInstanceID on the plate's unit). Forever's copy of the same template has no mouse, no OnEnter, and
-- its SetAura keeps only the spell ID (Gethe forever 1.60.1 Blizzard_NamePlateAuras.xml:4, .lua:9-28). What it still
-- has: the aura data passed to SetAura carries auraInstanceID (.lua:158), the icon's parent list sits on the
-- AurasFrame that holds unitToken (.lua:70-71, 275), and TooltipInfo has GetUnitAuraByAuraInstanceID
-- (TooltipInfoDocumentation.lua:1218, both games).
--
--   * Post-hooks on NamePlateAuraItemMixin.OnLoad and .SetAura, installed before any plate exists: the icons are
--     made by the AurasFrame's pool from the template, which copies the mixin's functions when each icon is created.
--     Icons on plates the game keeps from addons are made in its forbidden environment and never reach these hooks.
--   * Hover is switched on in OnLoad, as the icon is made and before it is first shown, the way Retail's template
--     has the mouse on from creation. Switched on later (in SetAura, build 1-3) a new icon ignored the first hover
--     until the game redrew its icons (owner: the tooltip came at Sunder Armor's next stack); OnLoad fixed it (owner,
--     build 4, every new debuff). SetAura still covers icons made while the option was off.
--   * Mouse MOTION only (hover), never clicks, so a click on the icon is left to the plate.
--   * Nothing written into Blizzard's frames: the aura ID per icon is kept in a local weak table.
--   * Off: the icons this file switched on are switched off again; the hooks stay (no inverse) and do nothing.
--
-- MEASURED (owner, Forever, builds 1 and 4): the aura's own tooltip with time left, on the first hover; clicks still
-- target the plate; works in combat; dungeons fine; the option switches it off and on.

local VUI = _G.VeritasUI
if not VUI then return end

local function DB() return _G.VeritasUI_QualityOfLifeDB end

local function On()
    local db = DB()
    return VUI.IS_FOREVER == true and type(db) == "table" and db.nameplateAuraTips == true
end

local auraIDs = setmetatable({}, { __mode = "k" })   -- icon -> auraInstanceID from its last SetAura
local enabled = setmetatable({}, { __mode = "k" })   -- icons whose hover this file switched on
local scripted = setmetatable({}, { __mode = "k" })  -- icons given our OnEnter / OnLeave

-- The plate's unit: icon -> its list (DebuffListFrame, BuffListFrame, CrowdControlListFrame, LossOfControlFrame)
-- -> the AurasFrame.
local function UnitOf(icon)
    local list = icon.GetParent and icon:GetParent()
    local auras = list and list.GetParent and list:GetParent()
    local unit = auras and auras.unitToken
    if type(unit) == "string" then return unit end
    return nil
end

-- A set call that finds no data hides the tooltip, and nothing rebuilds it when the data arrives
-- (TooltipDataHandler.lua InternalProcessInfo / RebuildFromTooltipInfo, forever). So while the mouse stays on the
-- icon an empty tooltip is asked again, every RETRY_GAP seconds up to RETRY_MAX times. Added in build 2 for the
-- first-hover problem, whose cause turned out to be the late hover (above); kept as a guard -- whether the game
-- ever answers empty here is unmeasured.
local RETRY_GAP, RETRY_MAX = 0.1, 10
local hovering = setmetatable({}, { __mode = "k" })  -- icon -> number of this hover (a later hover ends a retry)

local function Filled(tip)
    return tip:IsShown() and (not tip.NumLines or tip:NumLines() > 0)
end

local function TryTip(icon, tip)
    if _G.GameTooltip_SetDefaultAnchor then
        pcall(_G.GameTooltip_SetDefaultAnchor, tip, icon)
    else
        tip:SetOwner(icon, "ANCHOR_RIGHT")
    end
    local unit, id, set = UnitOf(icon), auraIDs[icon], false
    if unit and id ~= nil and tip.SetUnitAuraByAuraInstanceID then
        set = pcall(tip.SetUnitAuraByAuraInstanceID, tip, unit, id)
    end
    if not set and type(icon.spellID) == "number" and tip.SetSpellByID then
        set = pcall(tip.SetSpellByID, tip, icon.spellID)
    end
    if set then tip:Show() end
    if set and Filled(tip) then return true end
    tip:Hide()
    return false
end

local function ShowTip(icon)
    if not On() then return end
    local tip = _G.GameTooltip
    if not tip then return end
    local hover = (hovering[icon] or 0) + 1
    hovering[icon] = hover
    if TryTip(icon, tip) then return end
    local tries = 0
    local function again()
        if hovering[icon] ~= hover or not On() then return end
        tries = tries + 1
        if TryTip(icon, tip) or tries >= RETRY_MAX then return end
        C_Timer.After(RETRY_GAP, again)
    end
    C_Timer.After(RETRY_GAP, again)
end

local function HideTip(icon)
    hovering[icon] = (hovering[icon] or 0) + 1
    local tip = _G.GameTooltip
    if tip and tip.IsOwned and tip:IsOwned(icon) then tip:Hide() end
end

local function SetHover(icon, on)
    if not icon.SetMouseMotionEnabled then return end
    if on then
        if pcall(icon.SetMouseMotionEnabled, icon, true) then enabled[icon] = true end
        if icon.SetMouseClickEnabled then pcall(icon.SetMouseClickEnabled, icon, false) end
    elseif enabled[icon] then
        pcall(icon.SetMouseMotionEnabled, icon, false)
        enabled[icon] = nil
    end
end

-- Hover on, and our scripts hooked, for one icon.
local function Prepare(icon)
    if not On() then return end
    if not scripted[icon] and icon.HookScript then
        scripted[icon] = true
        icon:HookScript("OnEnter", ShowTip)
        icon:HookScript("OnLeave", HideTip)
    end
    if not enabled[icon] then SetHover(icon, true) end
end

local function OnSetAura(icon, aura)
    if type(aura) == "table" then auraIDs[icon] = aura.auraInstanceID end
    Prepare(icon)
end

local hooked = false
local function Hook()
    if hooked or not VUI.IS_FOREVER then return end
    local mixin = _G.NamePlateAuraItemMixin
    if type(mixin) ~= "table" or type(mixin.SetAura) ~= "function" then return end
    hooked = true
    hooksecurefunc(mixin, "SetAura", function(icon, aura) pcall(OnSetAura, icon, aura) end)
    if type(mixin.OnLoad) == "function" then
        hooksecurefunc(mixin, "OnLoad", function(icon) pcall(Prepare, icon) end)
    end
end

Hook()
if not hooked and VUI.IS_FOREVER then
    local f = CreateFrame("Frame")
    f:RegisterEvent("ADDON_LOADED")
    f:SetScript("OnEvent", function(self, _, name)
        if name ~= "Blizzard_NamePlates" then return end
        Hook()
        self:UnregisterEvent("ADDON_LOADED")
    end)
end

-- Off: the hover goes from every icon switched on; on: icons pick it up at their next SetAura.
local function Changed(value)
    if value then return end
    for icon in pairs(enabled) do SetHover(icon, false) end
    for icon in pairs(scripted) do HideTip(icon) end
end

-- Options (QualityOfLife.lua InitializeOptions, Tooltips). WoW Forever only: Retail's nameplates already do it.
VUI.QoL_NameplateAuraTipsOption = function(AddCheckbox)
    if not VUI.IS_FOREVER then return end
    AddCheckbox("nameplateAuraTips", "Tooltips on Nameplate Auras",
        "Hover a buff or debuff on a nameplate to see its tooltip, the way your target's frame shows it. Left out "
        .. "where the game keeps nameplates from addons, such as some instances.",
        Changed)
end

VUI.QoL_NameplateAuraTips = { On = On, ShowTip = ShowTip, HideTip = HideTip, Changed = Changed,
    IsHooked = function() return hooked end }   -- for qol_nameplatetips_test
