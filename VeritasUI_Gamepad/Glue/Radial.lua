-- The class action radial. Forever's class action button (bottom right; Camelot/ClassSpellFlyout.lua, Druid / Paladin /
-- Warrior) opens on R1+R2 into an 8-slot radial (FlyoutRadial.lua): the right stick picks a slot, letting the stick
-- go back to the centre casts it, any other button closes it, R1+R2 again closes it. Forever casts with the radial
-- button's Click(), which AddOn code may not do, so here the whole thing runs in a secure handler:
--   * R1 is bound to a secure button that tells the handler when it is down; R2 is the press path's (Press.lua).
--   * R1+R2 opens the radial and binds the right stick's four directions (PADRSTICKUP/RIGHT/DOWN/LEFT) to one secure
--     spell button, down and up. The handler tracks which directions are held (two = a diagonal, Forever's 8 slots),
--     and lets the click through only when the last one is released, with that slot's spell: release casts.
--   * The radial's look is Forever's (FlyoutRadial.xml / CIRCLE_STYLE_PROPERTIES), drawn on a plain frame that the
--     handler's attributes show and hide, so nothing protected is touched outside the handler.
-- The slots are the stance bar's shapeshift forms, in its order (the class button lists the same: see PATCHES).
local _, NS = ...
-- luacheck: globals GetNumShapeshiftForms GetShapeshiftFormInfo IsPlayerSpell GameTooltip_SetDefaultAnchor C_GamePad

local FLYOUT_CLASSES = { DRUID = "LeftClassAction", PALADIN = "LeftClassAction", WARRIOR = "RightClassAction" }
local SEGMENTS = 8
local RADIUS, ARROW_OFFSET = 60, 38             -- CIRCLE_STYLE_PROPERTIES offsetRadius / cardinal+diagonalArrowOffset
local ART = "Interface\\AddOns\\VeritasUI_Gamepad\\Art\\"

local header = NS.pressHeader
if not header then return end
local mods = NS.pressMods

-- ── Secure part ───────────────────────────────────────────────────────────────
local shoulder = CreateFrame("Button", "VUIGP_ModRS", header, "SecureActionButtonTemplate")
shoulder:RegisterForClicks("AnyDown", "AnyUp")
shoulder:SetAttribute("useOnKeyDown", false)
-- R1 is also the hostile targeting shoulder (Glue/Press.lua tcheck): a release with nothing used is its tap macro.
header:WrapScript(shoulder, "OnClick", [[
    local was = owner:GetAttribute("rsdown") == 1
    owner:SetAttribute("rsdown", down and 1 or 0)
    owner:RunAttribute("radialcheck")
    owner:RunAttribute("tcheck")
    if not down and was and owner:GetAttribute("tused") ~= 1 then return "LeftButton" end
    return false
]])

local cast = CreateFrame("Button", "VUIGP_RadialCast", header, "SecureActionButtonTemplate")
cast:RegisterForClicks("AnyDown", "AnyUp")
cast:SetAttribute("type", "spell")
cast:SetAttribute("useOnKeyDown", false)      -- cast on the release (SecureTemplates.lua ShouldUseOnKeyDown)
-- Which slot: Forever's angle maths (FlyoutRadial.lua UpdateSelection: atan2(x, y), segment centred on its angle),
-- on the stick's real position, which the handler may read (RestrictedEnvironment.lua GetGamePadState =
-- C_GamePad.GetDeviceMappedState). The direction presses only say when to look. Owner 2026-12-15 on 40f5bea: with
-- the slot taken from which directions were held, letting go of a diagonal passed through its neighbour (one
-- direction lets go first), so the release cast a blank slot. A press always takes the stick's angle; a release
-- takes it only while the stick is still past Forever's TRIGGER_SENSITIVITY (0.5), so the spring back to the
-- centre does not move the selection.
header:WrapScript(cast, "OnClick", [[
    if owner:GetAttribute("radialopen") ~= 1 then return false end
    owner:SetAttribute("held" .. button, down and 1 or 0)
    local u = owner:GetAttribute("heldU") == 1
    local r = owner:GetAttribute("heldR") == 1
    local d = owner:GetAttribute("heldD") == 1
    local l = owner:GetAttribute("heldL") == 1
    local state = GetGamePadState()
    local stick = state and state.sticks and state.sticks[owner:GetAttribute("rstick") or 2]
    local released = not down and not (u or r or d or l)
    if stick and stick.len then
        local seg = owner:GetAttribute("rseg") or 0
        if stick.len > 0 and (down or stick.len >= 0.5) then
            local size = math.pi / 4
            local angle = (math.atan2(stick.x, stick.y) + size * 0.5) % (math.pi * 2)
            seg = floor(angle / size) + 1
            owner:SetAttribute("rseg", seg)
        end
        -- Owner 2026-12-15 on 71d0766: after letting go of up-right the radial stayed open with the slot picked;
        -- last event "U- len=0.13 seg=2", so the handler still had a direction held (the same stuck direction
        -- explains 40f5bea moving to the blank right-hand slot: R never came back up). Release is therefore also
        -- the stick being back inside Forever's deadzone on any let-go, whatever the held flags say (FlyoutRadial.lua
        -- UpdateSelection clicks the selection once the stick is under TRIGGER_SENSITIVITY). Owner 2026-12-15 on
        -- 59bcb7e (0.25 here): the first try after a reload, Defensive -> Berserker, still stayed open.
        -- Owner 2026-12-15 on 2595d1a, saved log: "U+ R+ R-(0.33,0.53,0.63)s2[U]" and nothing after -- the stick was
        -- let go, R's key-up came while it was still 0.63 out, and U's never came. Of 8 logged opens no diagonal
        -- ever delivered a second key-up, so a diagonal's first let-go is the only one there is. The handler only
        -- sees the stick at key events, not continuously as Forever does, so the line is set where sliding along
        -- the rim (about 1.06 on a DualSense, never under 0.86 in the log) and letting go (0.63 and under) part.
        if not down and stick.len < 0.8 then released = true end
        local ev = format("%s%s(%.2f,%.2f,%.2f)s%d[%s%s%s%s]", button, down and "+" or "-", stick.x, stick.y,
            stick.len, seg, u and "U" or "", r and "R" or "", d and "D" or "", l and "L" or "")
        local log = (owner:GetAttribute("rlast") or "") .. " " .. ev
        if strlen(log) > 240 then log = strsub(log, strlen(log) - 239) end
        owner:SetAttribute("rlast", log)
    else
        local seg = 0
        if u and r then seg = 2 elseif d and r then seg = 4 elseif d and l then seg = 6 elseif u and l then seg = 8
        elseif u then seg = 1 elseif r then seg = 3 elseif d then seg = 5 elseif l then seg = 7 end
        if seg > 0 then owner:SetAttribute("rseg", seg) end
        owner:SetAttribute("rlast", button .. (down and "+" or "-") .. " no stick state")
    end
    if not released then return false end
    local cur = owner:GetAttribute("rseg") or 0
    local spell = cur > 0 and owner:GetAttribute("form" .. cur) or nil
    owner:RunAttribute("radialclose")
    if not spell then return false end
    self:SetAttribute("spell", spell)
    return "LeftButton"
]])

-- Forever keeps the stick off the camera while the radial is open by taking it on a frame (InputAxisBinding.lua,
-- EnableGamePadStick on its listener; measured 2026-12-15, a frame left stick-enabled kills both sticks' normal
-- use). Owner 2026-12-15 on 0909986: the camera still turned while picking (camera stick speed temp CVars at 0).
-- EnableGamePadStick is protected, so the handler turns it on and off through a frame handle
-- (RestrictedFrames.lua HANDLE:EnableGamePadStick), which works in combat. The left stick is taken too.
local trap = CreateFrame("Frame", "VUIGP_RadialStickTrap", UIParent, "SecureHandlerBaseTemplate")
trap:SetSize(1, 1)
trap:SetPoint("CENTER")
trap:SetScript("OnGamepadStick", function() end)
header:SetFrameRef("sticktrap", trap)

header:SetAttribute("radialclose", [[
    self:GetFrameRef("sticktrap"):EnableGamePadStick(false)
    if self:GetAttribute("radialopen") ~= 1 then return end
    local keys = newtable("PADRSTICKUP", "PADRSTICKRIGHT", "PADRSTICKDOWN", "PADRSTICKLEFT")
    local mods = newtable("", "ALT-", "CTRL-", "SHIFT-", "ALT-CTRL-", "ALT-SHIFT-", "CTRL-SHIFT-", "ALT-CTRL-SHIFT-")
    for n = 1, 8 do
        for k = 1, 4 do self:ClearBinding(mods[n] .. keys[k]) end
    end
    self:SetAttribute("heldU", 0)
    self:SetAttribute("heldR", 0)
    self:SetAttribute("heldD", 0)
    self:SetAttribute("heldL", 0)
    self:SetAttribute("rseg", 0)
    self:SetAttribute("radialopen", 0)
]])

header:SetAttribute("radialcheck", [[
    local both = self:GetAttribute("rsdown") == 1 and self:GetAttribute("rdown") == 1
    if both then self:SetAttribute("tused", 1) end     -- R1+R2 is the radial, not an R1 tap
    local was = self:GetAttribute("rboth") == 1
    self:SetAttribute("rboth", both and 1 or 0)
    if not both or was then return end
    if self:GetAttribute("radialopen") == 1 then
        self:RunAttribute("radialclose")
        return
    end
    if (self:GetAttribute("nforms") or 0) == 0 then return end
    local keys = newtable("PADRSTICKUP", "PADRSTICKRIGHT", "PADRSTICKDOWN", "PADRSTICKLEFT")
    local btns = newtable("U", "R", "D", "L")
    local mods = newtable("", "ALT-", "CTRL-", "SHIFT-", "ALT-CTRL-", "ALT-SHIFT-", "CTRL-SHIFT-", "ALT-CTRL-SHIFT-")
    for n = 1, 8 do
        for k = 1, 4 do self:SetBindingClick(true, mods[n] .. keys[k], "VUIGP_RadialCast", btns[k]) end
    end
    self:SetAttribute("rseg", 0)
    self:SetAttribute("rlast", "")
    self:GetFrameRef("sticktrap"):EnableGamePadStick(true)
    self:SetAttribute("radialopen", 1)
]])

-- Forever closes the radial on any other button (FlyoutRadial.lua OnGamePadButtonDown) and still lets that press act.
local closer = [[ owner:RunAttribute("radialclose") ]]
for s = 0, 3 do
    for _, p in ipairs(NS.pressProxies[s]) do header:WrapScript(p, "OnClick", closer) end
end
if _G.VUIGP_PressBack then header:WrapScript(_G.VUIGP_PressBack, "OnClick", closer) end

-- The radial's slots: the class's shapeshift forms, set out of combat (the list only changes with talents).
local playerClass = select(2, UnitClass("player"))
local formSpells = {}
local formsPending = false
local function SyncForms()
    if InCombatLockdown() then formsPending = true; return end
    formsPending = false
    wipe(formSpells)
    if FLYOUT_CLASSES[playerClass] then
        for i = 1, GetNumShapeshiftForms() or 0 do
            local _, _, _, spellID = GetShapeshiftFormInfo(i)
            if spellID and IsPlayerSpell(spellID) and #formSpells < SEGMENTS then
                formSpells[#formSpells + 1] = spellID
            end
        end
    end
    for seg = 1, SEGMENTS do header:SetAttribute("form" .. seg, formSpells[seg]) end
    header:SetAttribute("nforms", #formSpells)
end

-- The stick's directions only arrive as PADRSTICKUP/RIGHT/DOWN/LEFT key presses with CVar GamePadStickAxisButtons on
-- ("Enables virtual buttons for the GamePad stick cardinal directions", Retail client). Measured 2026-12-15: it is 0
-- in Retail, and the stick only turned the camera with the radial open; owner confirmed selection with it on.
local function TempCVar(cvar, val)
    local ok, err = pcall(function()
        if val ~= nil then C_CVar.SetTempCVar(cvar, val) else C_CVar.RemoveTempCVar(cvar) end
    end)
    -- TEMPORARY (test branch): whether the game refuses these in combat. /gamepad debug prints NS.refusals.
    if not ok and #NS.refusals < 20 then
        NS.refusals[#NS.refusals + 1] = { time = GetTime(), last = GetTime(), count = 1,
            stack = ("%s %s (combat=%s): %s"):format(cvar, tostring(val), tostring(InCombatLockdown()), tostring(err)) }
    end
end

local enabled = false
function NS.SetRadialPath(on)
    enabled = on and true or false
    header:Execute([[ self:RunAttribute("radialclose") ]])
    header:SetAttribute("rsdown", 0)
    header:SetAttribute("rboth", 0)
    TempCVar("GamePadStickAxisButtons", on and 1 or nil)
    if not on then return end
    -- The right stick's place in GetDeviceMappedState().sticks, found as Forever does (InputAxisBinding.lua
    -- IsStickCentered: StickIndexToConfigName, 0-based, "Camera"); the handler cannot call that.
    local state = C_GamePad.GetDeviceMappedState()
    for i = 1, state and state.stickCount or 0 do
        if C_GamePad.StickIndexToConfigName(i - 1) == "Camera" then header:SetAttribute("rstick", i) end
    end
    SyncForms()
    -- SetPressPath cleared every binding this header owns just before, so R1 is bound again here.
    for _, m in ipairs(mods) do
        SetOverrideBindingClick(header, true, m .. "PADRSHOULDER", "VUIGP_ModRS", "LeftButton")
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
events:SetScript("OnEvent", function(_, event)
    if not enabled then return end
    if event == "PLAYER_REGEN_ENABLED" then
        if formsPending then SyncForms() end
    elseif event == "UPDATE_SHAPESHIFT_FORM" then
        NS.RefreshRadial()
    else
        SyncForms()
    end
end)

-- ── Look (Forever's radial, insecure, follows the handler's attributes) ───────────
local function SegmentOffset(radius, seg)
    local angle = (math.pi / 4) * (seg - 1)
    return math.floor(radius * math.sin(angle) + 0.5), math.floor(radius * math.cos(angle) + 0.5)
end

local radial = CreateFrame("Frame", "VUIGP_ClassRadial", UIParent)
radial:SetSize(200, 200)
radial:SetFrameStrata("DIALOG")
radial:SetFrameLevel(10)
radial:Hide()

local bg = radial:CreateTexture(nil, "BACKGROUND", nil, 0)
bg:SetPoint("CENTER")
NS.SetAtlas(bg, "gamepad-flyout-circular-base", true)

local indicator = radial:CreateTexture(nil, "BACKGROUND", nil, 2)
indicator:SetTexture(ART .. "8244963")
indicator:SetTexCoord(0.7392578125, 0.8056640625, 0.0009765625, 0.1962890625)
indicator:SetSize(34, 100)
indicator:SetPoint("CENTER")
indicator:Hide()

local arrow = radial:CreateTexture(nil, "OVERLAY")
arrow:SetTexture(ART .. "6227249")
arrow:SetTexCoord(0.01708984375, 0.03759765625, 0.1298828125, 0.1982421875)
arrow:SetSize(21, 35)
arrow:Hide()

-- Layers as Forever's popup button (FlyoutRadial.lua UpdateButtonArt): normal and checked slot art under the
-- icon (BACKGROUND), icon (BORDER) masked by the slot mask at its atlas size, hover border (ARTWORK), checked
-- overlay on top.
-- Owner 2026-12-15: with the slot art over the icon (ARTWORK) the slots showed empty.
local function MakeSlot(parent)
    local slot = CreateFrame("Frame", nil, parent)
    slot:SetSize(56, 56)
    slot.ring = slot:CreateTexture(nil, "BACKGROUND", nil, 0)
    slot.ring:SetPoint("CENTER")
    NS.SetAtlas(slot.ring, "gamepad-flyout-circular-slot-normal", true)
    slot.checked = slot:CreateTexture(nil, "BACKGROUND", nil, 1)
    slot.checked:SetPoint("CENTER")
    NS.SetAtlas(slot.checked, "gamepad-flyout-circular-slot-selected", true)
    slot.icon = slot:CreateTexture(nil, "BORDER")
    slot.icon:SetSize(36, 36)
    slot.icon:SetPoint("CENTER")
    slot.mask = slot:CreateMaskTexture()
    slot.mask:SetTexture(ART .. "8244966", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    slot.mask:SetSize(56, 56)
    slot.mask:SetPoint("CENTER")
    slot.icon:AddMaskTexture(slot.mask)
    slot.highlight = slot:CreateTexture(nil, "ARTWORK")
    slot.highlight:SetPoint("CENTER")
    NS.SetAtlas(slot.highlight, "gamepad-flyout-circular-slot-over-border", true)
    slot.highlight:Hide()
    slot.checkedOverlay = slot:CreateTexture(nil, "OVERLAY")
    slot.checkedOverlay:SetPoint("CENTER")
    NS.SetAtlas(slot.checkedOverlay, "gamepad-flyout-circular-slot-highlight", true)
    return slot
end

local backdrops, slots = {}, {}
for seg = 1, SEGMENTS do
    local x, y = SegmentOffset(RADIUS, seg)
    local b = radial:CreateTexture(nil, "BACKGROUND", nil, 1)
    b:SetPoint("CENTER", x, y)
    NS.SetAtlas(b, "gamepad-flyout-circular-slot-backdrop", true)
    backdrops[seg] = b
    local s = MakeSlot(radial)
    s:SetPoint("CENTER", x, y)
    slots[seg] = s
end
local center = MakeSlot(radial)
center:SetPoint("CENTER")

local function ClassButton()
    local name = FLYOUT_CLASSES[playerClass]
    local pu = _G.VUIGP_GamepadMainActionBarFrame and _G.VUIGP_GamepadMainActionBarFrame.PageUnit
    return name and pu and pu[name]
end

function NS.RefreshRadial()
    local activeSpell
    for i = 1, GetNumShapeshiftForms() or 0 do
        local _, isActive, _, spellID = GetShapeshiftFormInfo(i)
        -- Combat may hand AddOn code secret values (owner 2026-12-15: IsActiveSpell, UnitAttackSpeed).
        if not issecretvalue(isActive) and not issecretvalue(spellID) and isActive then activeSpell = spellID end
    end
    for seg = 1, SEGMENTS do
        local spellID = formSpells[seg]
        local s = slots[seg]
        s:SetShown(spellID ~= nil)
        backdrops[seg]:SetShown(spellID == nil)
        if spellID then
            s.icon:SetTexture(C_Spell.GetSpellTexture(spellID))
            s.checked:SetShown(spellID == activeSpell)
            s.checkedOverlay:SetShown(spellID == activeSpell)
        end
    end
    local button = ClassButton()
    center.icon:SetTexture(button and button.icon and button.icon:GetTexture() or nil)
    center.checked:Hide()
    center.checkedOverlay:Hide()
end

local function ShowSelection(seg)
    for i = 1, SEGMENTS do slots[i].highlight:SetShown(i == seg and formSpells[i] ~= nil) end
    if seg and seg > 0 then
        local angle = (math.pi / 4) * (seg - 1)
        local x, y = SegmentOffset(ARROW_OFFSET, seg)
        arrow:ClearAllPoints()
        arrow:SetPoint("CENTER", radial, "CENTER", x, y)
        arrow:SetRotation(math.pi / 2 - angle)
        indicator:SetRotation(math.pi - angle)
        indicator:SetDesaturated(formSpells[seg] == nil)
        indicator:Show()
        arrow:SetShown(formSpells[seg] ~= nil)
        if formSpells[seg] then
            GameTooltip_SetDefaultAnchor(GameTooltip, radial)
            GameTooltip:SetSpellByID(formSpells[seg], false, true)
            GameTooltip:Show()
        else
            GameTooltip:Hide()
        end
    else
        indicator:Hide()
        arrow:Hide()
        if radial:IsShown() then GameTooltip:Hide() end
    end
end

local radialOpens = math.floor(GetTime() * 1000)     -- per-session start, so a reload never continues an old entry
header:HookScript("OnAttributeChanged", function(_, name, value)
    if name == "radialopen" then
        if value == 1 then
            radialOpens = radialOpens + 1
            local button = ClassButton()
            radial:ClearAllPoints()
            if button and button:GetCenter() then
                radial:SetPoint("CENTER", UIParent, "BOTTOMLEFT", button:GetCenter())
            else
                radial:SetPoint("CENTER", UIParent, "BOTTOM", 0, 300)
            end
            NS.RefreshRadial()
            ShowSelection(0)
            radial:Show()
        else
            ShowSelection(0)
            radial:Hide()
        end
    elseif name == "rseg" and radial:IsShown() then
        ShowSelection(value)
    elseif name == "rlast" and value and value ~= "" then
        -- TEMPORARY (test branch): each open's stick events, kept across a /reload for reading from the
        -- SavedVariables file (newest first, last 8 opens).
        local db = _G.VeritasUI_GamepadDB
        if db then
            db.radialLog = db.radialLog or {}
            local entry = date("%H:%M:%S") .. " " .. value
            if (db.radialLogOpen or 0) == radialOpens and db.radialLog[1] then
                db.radialLog[1] = entry
            else
                table.insert(db.radialLog, 1, entry)
                db.radialLog[9] = nil
                db.radialLogOpen = radialOpens
            end
        end
    end
end)
