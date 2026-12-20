-- Window navigation, our own. Forever moves a highlight through a window's buttons with SmartNavigation, which
-- Retail ships but keeps off under keyboard-and-mouse style (Blizzard_GamepadSmartNavigation/SmartNavigation.lua:135;
-- `enabled` is set only in InitializeGamepad :189-194, reached from InputUtil's Gamepad transition, which Retail
-- never sends), and whose moving parts refuse AddOn callers (EnsureIsSecure: SelectButton, Navigate,
-- ActivateBinding). The windows' controller footers are never built either (ContainerFrame.lua:3669-3683), which is
-- why calling their FocusGamepad failed (build cd5c99d). So this file never runs a window's controller code.
--
-- It reads where the buttons are in the focused window, moves Blizzard's own SmartNavigation pointer art
-- (SmartNavigationPointerTemplate) between them with the D-pad, and locks the button's highlight as SmartNavigation
-- does (SelectButton: SetHighlightLocked). L2 / R2 move the focus to the previous / next open window, left to right
-- (FrameControlsManager.lua:183-184 and its screen-order sort, :409-410). A and X are bound to a secure
-- click proxy (SecureTemplates.lua SECURE_ACTIONS.click -> delegate:Click(button)), so the click itself is the
-- game's, from a key press. The proxy's target is set from normal code, so this works out of combat only; in
-- combat the D-pad goes back to the bars (Press.lua navcombat driver).
local _, NS = ...
-- luacheck: globals GetUIPanel GameMenuFrame UISpecialFrames ContainerFrameCombinedBags NUM_CONTAINER_FRAMES
-- luacheck: globals GameTooltip GetNumBuybackItems issecurevariable GetCVarNumberOrDefault C_GamePad SetCVar
-- luacheck: globals ERROR_NO_FRAME_TO_FOCUS GAMEPAD_MENU_LEFT GAMEPAD_MENU_RIGHT GAMEPAD_FACE_LEFT
-- luacheck: globals ContainerFrameItemButton_CalculateItemTooltipAnchors GameTooltip_ShowCompareItem
-- luacheck: globals EquipmentFlyout_SetTooltipAnchor ItemUtil IsGamePadCursorControlEnabled SetGamePadCursorControl
-- luacheck: globals UnitCastingInfo GAMEPAD_STICK_RIGHT_PRESS

local PANEL_SLOTS = { "left", "center", "right", "doublewide", "fullscreen" }

local header = NS.pressHeader
local proxy = CreateFrame("Button", "VUIGP_NavClick", header or UIParent, "SecureActionButtonTemplate")
proxy:RegisterForClicks("AnyDown")
proxy:SetAttribute("type", "click")
-- Mouse-script widgets (no Click: the quest log's track checkbox, QuestMapFrame.lua:2341 OnMouseUp) get their own
-- mouse scripts run from here after the (empty) secure click -- AddOn code, so only for such widgets.
local function RunMouse(f, button)
    if not f or not f:IsVisible() then return end
    -- An edit box (a window's search box, selected by View): A puts the cursor in it, as the mouse's click does.
    if f:IsObjectType("EditBox") then
        f:SetFocus()
        return
    end
    local down, up = f:GetScript("OnMouseDown"), f:GetScript("OnMouseUp")
    if down then pcall(down, f, button) end
    if up then pcall(up, f, button, true) end
end
proxy:SetScript("PostClick", function(self, button)
    local b = self.smartTarget
    if b then
        if not b:IsVisible() then return end
        if button ~= "RightButton" then
            local ok, handled = pcall(b.OnSmartNavClick, b)
            if ok and handled then return end
        end
        pcall(b.Click, b, button)   -- X, or A the AddOn passed on: a plain click, as Forever's PerformClick
        return
    end
    RunMouse(self.mouseTarget, button)
end)

-- L1 / R1: the focused window's previous / next tab, clicked the same secure way.
local tabPrev = CreateFrame("Button", "VUIGP_NavTabPrev", header or UIParent, "SecureActionButtonTemplate")
local tabNext = CreateFrame("Button", "VUIGP_NavTabNext", header or UIParent, "SecureActionButtonTemplate")
-- Side tabs (the map's Quests / Events / Legend: SidePanelTabButton.xml LargeSideTabButtonTemplate) are Frames
-- driven by OnMouseDown / OnMouseUp, with no Click for the secure proxy to call (SecureTemplates.lua:561-562), so
-- for those the proxy has no action and its PostClick runs the tab's own mouse scripts. That is AddOn code running
-- the map's tab switch (tainted, unmeasured); clickable tabs keep the secure click.
-- TEMPORARY (test branch): owner 2026-12-16, L1 "hesitates" on the talents window where R1 does not. Per press:
-- which proxy, which tab it was set to click, the longest frame in the next second (a render hitch) and when the
-- window showed the new tab selected (input delay). Saved to VeritasUI_GamepadDB.tabTrace.
NS.tabTrace = {}
local trace = CreateFrame("Frame")
trace:Hide()
local open = {}         -- presses still being watched (each watched 0.6 s, independently)
local function Flush(p)
    local t = p.target
    local row = ("%.2f %s -> %s: longest frame %.0f ms, selected after %s ms, hint box %s"):format(p.at, p.key,
        t and (t:GetDebugName() or "?") or "nil", p.maxFrame * 1000,
        p.selectedAt and ("%.0f"):format(p.selectedAt * 1000) or "never", p.legend and "changed" or "same")
    table.insert(NS.tabTrace, row)
    if #NS.tabTrace > 60 then table.remove(NS.tabTrace, 1) end
    local db = _G.VeritasUI_GamepadDB
    if db then db.tabTrace = NS.tabTrace end
end
local function LegendShown()
    local lg = _G.VUIGP_GamepadPersistentInputLegend
    if not (lg and lg.groups) then return "" end
    local out = {}
    for name, group in pairs(lg.groups) do
        if group[1] and group[1]:IsShown() then out[#out + 1] = name end
    end
    return table.concat(out, ",")
end
trace:SetScript("OnUpdate", function(self, dt)
    local now = GetTime()
    for i = #open, 1, -1 do
        local p = open[i]
        p.maxFrame = math.max(p.maxFrame, dt)
        local t = p.target
        local selected = t and ((t.IsSelected and t:IsSelected()) or (t:IsObjectType("Button") and not t:IsEnabled())
            or (t.SelectedTexture and t.SelectedTexture:IsShown()))
        if selected and not p.selectedAt then p.selectedAt = now - p.at end
        if LegendShown() ~= p.legend0 then p.legend = true end
        if now - p.at > 0.6 then Flush(p); table.remove(open, i) end
    end
    if #open == 0 then self:Hide() end
end)

for _, b in ipairs({ tabPrev, tabNext }) do
    b:RegisterForClicks("AnyDown")
    b:SetAttribute("type", "click")
    -- A post-hook, never PreClick: insecure code before the secure click would run in the click's execution.
    b:HookScript("OnClick", function(self)
        open[#open + 1] = { key = self == tabPrev and "L1" or "R1", at = GetTime(), maxFrame = 0,
            target = self:GetAttribute("clickbutton") or self.mouseTarget, legend0 = LegendShown() }
        trace:Show()
    end)
    b:SetScript("PostClick", function(self)
        local f = self.mouseTarget
        if not f or not f:IsVisible() then return end
        local down, up = f:GetScript("OnMouseDown"), f:GetScript("OnMouseUp")
        if down then pcall(down, f, "LeftButton") end
        if up then pcall(up, f, "LeftButton", true) end
    end)
end

local pointer = CreateFrame("Frame", "VUIGP_NavPointer", UIParent)
pointer:SetSize(32, 32)
pointer:SetFrameStrata("TOOLTIP")
pointer:Hide()
local art = CreateFrame("Frame", nil, pointer, "SmartNavigationPointerTemplate")
art:SetPoint("LEFT")
if art.Icon then art.Icon:SetFrameStrata("TOOLTIP") end

local current, active, focus = nil, false, nil
_G.VUIGP_NavProbeCurrent = function() return current, focus end   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)
local known = {}            -- windows open at the last look, to notice a new one
-- The controller given back to the game with the window left open (Forever TOGGLEUIFOCUS on View / the touchpad:
-- FrameControlsManager.lua ToggleUIFocus -> SetUIFocusState). A window opening takes it again.
local uiOff = false

NS.navMenus = {}
if EventRegistry then
    EventRegistry:RegisterCallback("MenuProxy.OnShow", function(_, m) NS.navMenus[m] = true end, NS.navMenus)
    EventRegistry:RegisterCallback("MenuProxy.OnHide", function(_, m) NS.navMenus[m] = nil end, NS.navMenus)
end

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
    -- Windows that are neither (the clock; owner 2026-12-17: no glow, no footer): Press.lua MANUAL_CLOSE.
    for _, name in ipairs(NS.manualWindows or {}) do add(_G[name]) end
    -- Popups (Log Out's Cancel, owner 2026-12-16: no way to reach it): StaticPopup1-4 (GameDialog.xml:348-363).
    for i = 1, 4 do add(_G["StaticPopup" .. i]) end
    -- Blizzard's menus (dropdowns, the minimap's tracking menu): their frames have no parent (Menu.lua:2187
    -- SetParent(nil); AcquireMenu only copies UIParent's scale, :2278), so they are not UIParent children (owner
    -- 2026-12-16: no pointer in the tracking menu). Each one announces itself (Menu.lua:1848 / 1852
    -- EventRegistry "MenuProxy.OnShow" / "MenuProxy.OnHide").
    -- VeritasUI's own Options dropdown list (Lib SettingsCoverDropdown.lua; owner 2026-12-17: its choices could not
    -- be reached) counts as one of those menus while shown: focus, menu glow, the window switch. So do its pick
    -- lists (VUI.OpenPickList), which A opens on Priority Rotation's slots and Advanced Options' rows.
    for _, name in ipairs({ "VeritasUI_SettingsDropdownList", "VeritasUI_PickList" }) do
        local list2 = _G[name]
        if list2 then NS.navMenus[list2] = list2:IsVisible() or nil end
    end
    for m in pairs(NS.navMenus) do add(m) end
    return list
end

-- Window chrome. Forever's gamepad setup of each window hides its close button and its expand / shrink button --
-- Circle closes the window instead (e.g. Blizzard_WorldMap.lua:1284-1286 CloseButton + MaximizeMinimizeFrame,
-- Blizzard_ProfessionsFrame.lua:1106, ContainerFrame.lua:3083, CharacterFrame.lua:679, MerchantFrame.lua:1323; about
-- 30 windows). Owner 2026-12-19: on all windows while the Gamepad UI is on. Popups keep theirs (Forever's
-- GameDialog.lua:188 shows it when the dialog asks for one). Checked every look: some windows show them again
-- themselves (Blizzard_ProfessionsFrame.lua:413 on a tab change). Only what was hidden here is shown again.
local chromeHidden = {}
local function IsChrome(f, wname)
    local name = f:GetDebugName() or ""
    local last = name:match("([^%.]+)$") or name
    return last == "CloseButton" or last == "MaximizeMinimize" or last == "MaximizeMinimizeFrame"
        or (wname ~= "" and (last == wname .. "CloseButton"))
end
local function HideChrome(windows)
    for _, w in ipairs(windows) do
        local wname = w:GetName() or ""
        if not wname:match("^StaticPopup%d$") and not NS.navMenus[w] then
            local function walk(f, depth)
                if depth > 3 then return end
                for _, c in ipairs({ f:GetChildren() }) do
                    if not (c.IsForbidden and c:IsForbidden()) then
                        if IsChrome(c, wname) then
                            if c:IsShown() then
                                c:Hide()
                                chromeHidden[c] = true
                            end
                        else
                            walk(c, depth + 1)
                        end
                    end
                end
            end
            walk(w, 0)
        end
    end
end
local function RestoreChrome()
    for f in pairs(chromeHidden) do pcall(f.Show, f) end
    chromeHidden = {}
end

-- Seen: its centre inside every ancestor that clips its children (a scroll list's window), and on screen. Owner
-- 2026-12-16 on 5fabfbc: rows a list had scrolled out of view are still IsVisible(), so Down walked off the window.
local function Seen(f)
    local x, y = f:GetCenter()
    if not x then return false end
    local p = f:GetParent()
    while p do
        -- A ScrollFrame cuts its scroll child off at its edges without reporting DoesClipChildren (owner 2026-12-16,
        -- navwhat: the map's quest rows are QuestScrollFrame.Contents children and still counted as seen).
        if p:IsObjectType("ScrollFrame") or (p.DoesClipChildren and p:DoesClipChildren()) then
            local l, r, t, b = p:GetLeft(), p:GetRight(), p:GetTop(), p:GetBottom()
            if not l or x < l or x > r or y > t or y < b then return false end
        end
        p = p:GetParent()
    end
    return x >= 0 and y >= 0 and x <= UIParent:GetRight() and y <= UIParent:GetTop()
end

-- Buttons the pointer never lands on, as Forever's SmartNavigation_MarkFrameIgnored (e.g. Create / Create All in
-- professions, Blizzard_ProfessionsFrame.lua:1127-1128: Square presses them instead).
NS.navIgnored = setmetatable({}, { __mode = "k" })
local function Candidates(w)
    local out, seen = {}, {}
    local function walk(f, depth)
        if depth > 14 or #out >= 600 or seen[f] then return end
        seen[f] = true
        if (f.IsForbidden and f:IsForbidden()) or not f:IsVisible() then return end
        if NS.navIgnored[f] then return end
        if f:IsObjectType("Button") then
            -- Disabled too, as Forever's (SmartNavigation_CanFocusFrame, Utility.lua:263-277, never asks): owner
            -- 2026-12-17, the Auction House's Scan button greys while it scans and the arrow was bumped off it.
            if f:IsMouseEnabled() and f:GetWidth() > 2 and Seen(f) then out[#out + 1] = f end
        elseif f:IsMouseEnabled() and f:GetScript("OnMouseUp") and f:GetWidth() > 2 and f:GetWidth() <= 80
            and f:GetHeight() <= 80 and Seen(f) then
            out[#out + 1] = f       -- a small mouse-script widget (checkbox, side tab)
        end
        for _, child in ipairs({ f:GetChildren() }) do walk(child, depth + 1) end
    end
    if w then walk(w, 0) end
    return out
end

-- Tooltips. Running the button's own OnEnter from here is what SmartNavigation does from secure code; from ours it
-- tainted the bag button, and its next use was refused (owner 2026-12-16: ADDON_ACTION_FORBIDDEN
-- UseContainerItem() after a tooltip had been shown by build 95c456b). So the tooltip is our own call, for the
-- buttons that carry an item: bag slots, equipment slots, merchant goods and the buyback slot.
-- Placed and filled exactly as the button's own tooltip code does it, because that code takes over: GameTooltip's
-- OnUpdate calls owner:UpdateTooltip() (live GameTooltip.lua:457), which every one of these buttons has
-- (ContainerFrame.lua:1653 -> OnUpdate, PaperDollFrame.lua:1722 -> PaperDollItemSlotButton_OnEnter, MerchantFrame.lua
-- 669 -> MerchantItemButton_OnEnter). Placed any other way, the tooltip jumped there a moment later (owner
-- 2026-12-18: right of the item, then left). Bag slots: left or right by screen half
-- (ContainerFrameItemButton_CalculateItemTooltipAnchors, ContainerFrame.lua:1622-1632, reads the button only).
local function ShowTooltip(b)
    local name = b:GetName() or ""
    local id = b:GetID()
    local ok = pcall(function()
        local bag = b.GetBagID and b:GetBagID()
        if type(bag) == "number" then
            -- Only real bag slots: other item buttons carry the same mixin method with no bag (owner 2026-12-16:
            -- C_TooltipInfo.GetBagItem bad argument #1 when R2 moved to the merchant).
            GameTooltip:SetOwner(b, "ANCHOR_NONE")
            ContainerFrameItemButton_CalculateItemTooltipAnchors(b, GameTooltip)
            GameTooltip:SetBagItem(bag, id)
            if TooltipUtil.ShouldDoItemComparison(GameTooltip) then GameTooltip_ShowCompareItem(GameTooltip) end
        elseif name:match("^Character.+Slot$") then
            if not EquipmentFlyout_SetTooltipAnchor(b) then GameTooltip:SetOwner(b, "ANCHOR_RIGHT") end
            ItemUtil.DisplayEquipSlotTooltip(b, GameTooltip, id, true, b.checkRelic)
        elseif name:match("^MerchantItem%d+ItemButton$") then
            GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
            if MerchantFrame.selectedTab == 1 then
                GameTooltip:SetMerchantItem(id)
                GameTooltip_ShowCompareItem(GameTooltip)
            else
                GameTooltip:SetBuybackItem(id)
            end
        elseif name == "MerchantBuyBackItemItemButton" then
            GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
            GameTooltip:SetBuybackItem(GetNumBuybackItems())
        else
            return
        end
        GameTooltip:Show()
    end)
    if not ok and GameTooltip:GetOwner() == b then GameTooltip:Hide() end
end

-- An AddOn's own button (VeritasUI's sell strip, Junk Lists rows, the Scan button): its OnEnter / OnLeave already
-- run as AddOn code under the mouse, so running them from here taints nothing new, and the button shows its own
-- tooltip as it does under Forever's SmartNavigation (FocusEnter / FocusExit, SmartNavigation.lua:747-757; owner
-- 2026-12-17: no tooltips on the sell strip or in Junk Lists). Told by the first named frame from the button up:
-- a global an AddOn created is not secure (issecurevariable). Blizzard's buttons keep ShowTooltip above.
local function IsAddonButton(b)
    local f = b
    while f do
        local name = f.GetName and f:GetName()
        if name and _G[name] == f then return not issecurevariable(_G, name) end
        f = f:GetParent()
    end
    return false
end

local function RunScript(b, script, ...)
    local fn = b:GetScript(script)
    if fn then pcall(fn, b, ...) end
end

local function Deselect()
    if not current then return end
    local b = current
    pcall(b.UnlockHighlight, b)
    current = nil
    if b._vuiNavAddon then
        b._vuiNavAddon = nil
        RunScript(b, "OnLeave", false)
    end
    -- Forever's selection callbacks (SmartNavigation.lua:680 OnSmartNavDeselect, :710 OnSmartNavSelect): an AddOn
    -- sets them on its own buttons (VeritasUI's Scan button shows its scan progress).
    if type(b.OnSmartNavDeselect) == "function" then pcall(b.OnSmartNavDeselect, b) end
    if GameTooltip:GetOwner() == b then GameTooltip:Hide() end
end

-- Where a button is measured from and the arrow points. A frame can name its own spot (Blizzard's cursor anchor,
-- Blizzard_GamepadSmartNavigation Utility.lua SmartNavigation_SetCustomCursorAnchorPointForFrame, which Retail loads):
-- every Options control is measured from its row's left (SettingsListElementMixin:SetSmartNavCursorAnchor,
-- Blizzard_SettingControls.lua:472-475), and VeritasUI's Options dropdowns and Advanced Options rows set the same
-- (Lib SettingsCoverDropdown.lua / AdvancedOptions Controls.lua NavAnchor). Measured from their centres, a dropdown
-- sat far right of the checkboxes above and below (owner 2026-12-17: the D-pad hung on the Gamepad page's
-- dropdown rows). Read as Forever does: the anchor's relativeTo at its relativePoint (SmartNavigation.lua:1220-1222,
-- :1261-1263), the arrow placed by the anchor itself (:787-791).
local function CursorAnchor(b)
    local get = _G.SmartNavigation_GetCustomCursorAnchorPointForFrame
    if not get then return end
    local ok, a = pcall(get, b)
    if ok and type(a) == "table" and a.relativeTo and a.relativeTo.GetRect then return a end
end
local function NavPoint(b)
    local a = CursorAnchor(b)
    if a then
        local l, btm, w, h = a.relativeTo:GetRect()
        if l then
            local p = a.relativePoint or "CENTER"
            local x = p:find("LEFT") and l or (p:find("RIGHT") and l + w) or l + w / 2
            local y = p:find("TOP") and btm + h or (p:find("BOTTOM") and btm) or btm + h / 2
            return x, y
        end
    end
    return b:GetCenter()
end

local function Select(b)
    if b == current then return end
    Deselect()
    if not b then
        pointer:Hide()
        return
    end
    current = b
    if focus and NS.navLastButton then NS.navLastButton(focus, b) end
    -- What A / X press. A button that only passes its clicks to its parent (propagateMouseInput, no OnClick of its
    -- own: the quest log's +/- CollapseButtonTemplate, ListTemplates.xml:3) would ignore Click(), so its parent is
    -- clicked, as the mouse does. A widget without Click runs its mouse scripts (RunMouse above).
    -- Owner 2026-12-16 on 2f4aed7: walking up only while GetPropagateMouseClicks said so still left +/- dead, so
    -- the test is now what the mouse would reach: the nearest ancestor Button with an OnClick that lies under the
    -- same spot (the header row behind its +/-; ListHeaderCodeTemplate OnClick, ListTemplates.xml:45-48).
    local target = b
    if b:IsObjectType("Button") and not b:GetScript("OnClick") then
        local x, y = b:GetCenter()
        local up = b:GetParent()
        while up do
            if up:IsObjectType("Button") and up:GetScript("OnClick") then
                local l, r, t, btm = up:GetLeft(), up:GetRight(), up:GetTop(), up:GetBottom()
                if x and l and x >= l and x <= r and y <= t and y >= btm then target = up end
                break
            end
            up = up:GetParent()
        end
    end
    proxy.smartTarget = nil
    if type(b.OnSmartNavClick) == "function" then
        -- The button's AddOn answers A itself (Forever: SmartNavigation:Click calls OnSmartNavClick first and clicks
        -- only when it returns false, SmartNavigation.lua:1646-1652): Priority Rotation's slots, Advanced Options'
        -- rows and dropdowns open their pick lists. AddOn code on an AddOn's own button, so run from PostClick.
        proxy:SetAttribute("type", nil)
        proxy:SetAttribute("clickbutton", nil)
        proxy.mouseTarget = nil
        proxy.smartTarget = b
    elseif target:IsObjectType("Button") then
        proxy:SetAttribute("type", "click")
        proxy:SetAttribute("clickbutton", target)
        proxy.mouseTarget = nil
    else
        proxy:SetAttribute("type", nil)
        proxy:SetAttribute("clickbutton", nil)
        proxy.mouseTarget = target
    end
    pcall(b.LockHighlight, b)
    -- Blizzard's own pointer position: its RIGHT on the button's LEFT, 10 in (SmartNavigation.xml cursorOffsetX,
    -- SmartNavigation.lua UpdateCursorPosition), unless the button names its own spot (CursorAnchor above).
    pointer:ClearAllPoints()
    local anchor = CursorAnchor(b)
    if not (anchor and anchor.SetPoint and pcall(anchor.SetPoint, anchor, pointer, true)) then
        pointer:ClearAllPoints()
        pointer:SetPoint("RIGHT", b, "LEFT", 10, 0)
    end
    pointer:Show()
    if art.IntroAnim then art.IntroAnim:Play() end
    if IsAddonButton(b) then
        b._vuiNavAddon = true
        RunScript(b, "OnEnter", false)
    else
        ShowTooltip(b)
    end
    if current == b and type(b.OnSmartNavSelect) == "function" then pcall(b.OnSmartNavSelect, b) end
end

-- What the controller is on, for VeritasUI's modules (Lib VUI.PadCurrentButton: Priority Rotation lights the row).
if _G.VeritasUI then _G.VeritasUI._padRetailCurrent = function() return current end end

-- The arrow on something that is not a navigator button (Glue/Prompts.lua: the chat edit box), while the navigator
-- has nothing selected.
function NS.NavPointAt(f)
    if current then return end
    pointer:ClearAllPoints()
    if f then
        pointer:SetPoint("RIGHT", f, "LEFT", 10, 0)
        pointer:Show()
        if art.IntroAnim then art.IntroAnim:Play() end
    else
        pointer:Hide()
    end
end

local function Contains(list, b)
    for _, c in ipairs(list) do if c == b then return true end end
end

-- The first button of a window, reading order (top row, then left), skipping its close button and its help ("?")
-- button (owner 2026-12-17: a window opened with the arrow on its close button or its help button).
local function IsCornerButton(b)
    local name = b:GetDebugName() or ""
    if name:find("[Cc]lose") or name:find("Tutorial") or name:find("HelpButton") or name:find("HelpPlate")
        or name:find("MaximizeMinimize") then
        return true
    end
    return b.mainHelpPlateButtonTooltipText ~= nil or b.helpPlate ~= nil   -- MainHelpPlateButton (HelpPlate.xml)
end
local function FirstButton(list)
    local best, bx, by
    for _, b in ipairs(list) do
        local x, y = b:GetCenter()
        if x and not IsCornerButton(b) then
            if not best or y > by + 4 or (math.abs(y - by) <= 4 and x < bx) then best, bx, by = b, x, y end
        end
    end
    return best
end

-- A window with no button of its own to start on starts top-left, as Forever's SelectFirstButton falls back to
-- FindTopLeftButton (SmartNavigation.lua:956, :1711-1745). Forever's loop keeps a button only if it is both left of
-- and above the one kept so far, which depends on the order buttons were registered; here it is the button whose
-- top-left corner is nearest the window's own (owner 2026-12-19: the professions window opens on its first list row,
-- the header, as in Forever -- not on the top-right tiles Retail's window adds).
local function TopLeftButton(w, list)
    local wl, wt = w:GetLeft(), w:GetTop()
    if not (wl and wt) then return FirstButton(list) end
    local best, bestD
    for _, b in ipairs(list) do
        local l, t = b:GetLeft(), b:GetTop()
        if l and t and not IsCornerButton(b) then
            local dx, dy = l - wl, wt - t
            local d = dx * dx + dy * dy
            if not bestD or d < bestD then best, bestD = b, d end
        end
    end
    return best
end

-- Where the arrow starts in a window, as Forever's SmartNavigation picks it (SmartNavigation.lua:949-964
-- SelectFirstButton): the window's last button if it is still there, else the button the window names for itself
-- (SetTargetButtonForFrame), else the first button. Forever's Options names its selected category
-- (Blizzard_SettingsPanel.lua:208-211 SmartNavPanelInfoAdded -> GetCategoryList():GetSelectedCategoryButton());
-- that call, the only one for a window Retail has, is made here (owner 2026-12-17: Forever opens Options on
-- Controls). Forever forgets a window's last button when the window closes (RemovePanelInfo); so does this.
local lastButton = setmetatable({}, { __mode = "k" })
NS.navLastButton = function(w, b) lastButton[w] = b end
-- The map opens on the quest log's first row (a quest or a header: the pooled rows parented to
-- QuestScrollFrame.Contents, QuestMapFrame.lua:1237-1245), not the window's corner buttons; a bag opens on its
-- first item slot (ContainerFrameItemButtonMixin:GetSlotAndBagID, ContainerFrame.lua:1882), not its portrait
-- (owner 2026-12-17 on 24714d1: Maps landed on Expand, bags on the portrait).
local function FirstOf(list, keep)
    local picked = {}
    for _, b in ipairs(list) do if keep(b) then picked[#picked + 1] = b end end
    return FirstButton(picked)
end
local function TargetButton(w, list)
    if w == _G.WorldMapFrame then
        local contents = _G.QuestScrollFrame and _G.QuestScrollFrame.Contents
        if contents then
            return FirstOf(list, function(b) return b:GetParent() == contents end)
        end
    end
    if w == ContainerFrameCombinedBags or (w.GetBagID and w:GetName() and w:GetName():match("^ContainerFrame%d+$")) then
        return FirstOf(list, function(b) return b.GetSlotAndBagID ~= nil end)
    end
    if w == _G.SettingsPanel and w.GetCategoryList then
        local ok, cats = pcall(w.GetCategoryList, w)
        if ok and cats and cats.GetSelectedCategoryButton then
            local ok2, b = pcall(cats.GetSelectedCategoryButton, cats)
            if ok2 then return b end
        end
    end
end
local function StartButton(w, list, noLast)
    local last = not noLast and w and lastButton[w]
    if last and Contains(list, last) then return last end
    local target = w and TargetButton(w, list)
    if target and Contains(list, target) then return target end
    return w and TopLeftButton(w, list) or FirstButton(list)
end
local startPick         -- the start just picked by the look, re-picked while the window settles (see the look)

-- Nearest button in a direction: within a 60 degree-ish cone first, by distance along the direction plus twice the
-- sideways distance; if the cone is empty, anything on that side.
local DIRS = { Left = { -1, 0 }, Right = { 1, 0 }, Up = { 0, 1 }, Down = { 0, -1 } }
local function Neighbour(list, from, dir)
    local fx, fy = NavPoint(from)
    if not fx then return end
    local d = DIRS[dir]
    local best, bestScore, wide, wideScore
    for _, b in ipairs(list) do
        if b ~= from then
            local x, y = NavPoint(b)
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

-- A window's tabs. Every Retail kind, from a source audit of every tabbed window (2026-12-16, owner: "go through every
-- window with tabs"); each test reads only fields and methods Blizzard's own tab code defines:
--   TabSystem  parent.tabs + GetTabID; selected IsSelected()            (TabSystemTemplates.lua:255, :272, :283-285)
--   Panel      PanelTabButtonTemplate (LeftActive) owned by the nearest frame with numTabs, found through its Tabs
--              array or "<owner>Tab<id>"; selected = owner.selectedTab == index (PanelTemplates_SetTab,
--              SharedUIPanelTemplates.lua:308-311). Not "disabled": SetDisabledTabState disables too (:524), which
--              broke Group Finder / Inspect / Friends / Garrison tabs, and digit-less names (Auction House, Adventure
--              Guide, Customer Orders) and PvP scoreboards (tabs one frame below numTabs) were missed.
--   Minimal    MinimalTabTemplate (Settings): selectedLeftTexture; selected IsSelected()   (MinimalTab.xml:3-12)
--   RightSide  RightSideTabTemplate CheckButtons (Communities, Club Finder): iconTexture + IconOverlay; GetChecked()
--   ArtTab     TabSystem art with no TabSystem (Professions specialisations / order types): SetTabSelected +
--              LeftActive, no GetTabID; selected = .isSelected                  (TabSystemTemplates.lua:48)
--   SideTab    SidePanelTabButton (map, Housing, Cooldown settings, new Social window): SelectedTexture +
--              SetCustomOnMouseUpHandler; selected = SelectedTexture shown        (SidePanelTabButton.lua:66, :84-94)
-- A window can hold more than one set (owner 2026-12-16: the spellbook's category tabs mixed into Specialization /
-- Talents / Spellbook). Tabs are grouped by owner and the set nearest the window's top level is the one the
-- shoulders page, as Forever pages the window's main tabs.
local function IndexIn(list, b)
    if type(list) ~= "table" then return end
    for i, v in ipairs(list) do if v == b then return i end end
end

local function PanelOwner(b)
    if not b.LeftActive then return end
    local p = b:GetParent()
    for _ = 1, 2 do
        if not p then return end
        if p.numTabs then
            local index = IndexIn(p.Tabs, b) or IndexIn(b:GetParent().Tabs, b)
            local name, owner = b:GetName(), p:GetName()
            if not index and name and owner and name == owner .. "Tab" .. b:GetID() then index = b:GetID() end
            if index then return p, index end
        end
        p = p:GetParent()
    end
end

local function TabKind(f)
    local parent = f:GetParent()
    if f.SelectedTexture and type(f.SetCustomOnMouseUpHandler) == "function" then
        return parent, f.SelectedTexture:IsShown()
    end
    if not f:IsObjectType("Button") then return end
    if parent and type(parent.tabs) == "table" and f.GetTabID then
        return parent, f.IsSelected and f:IsSelected() or false
    end
    local owner, index = PanelOwner(f)
    if owner then
        if owner.selectedTab ~= nil then return owner, owner.selectedTab == index end
        return owner, f.LeftActive:IsShown()
    end
    if f.selectedLeftTexture and type(f.IsSelected) == "function" then return parent, f:IsSelected() end
    if f:IsObjectType("CheckButton") and f.iconTexture and f.IconOverlay then return parent, f:GetChecked() end
    if f.SetTabSelected and f.LeftActive and not f.GetTabID then return parent, f.isSelected and true or false end
end

local function Tabs(w)
    local groups, seen = {}, {}
    local function add(parent, button, selected, depth)
        local g = groups[parent]
        if not g then
            g = { depth = depth, tabs = {} }
            groups[parent] = g
        end
        if depth < g.depth then g.depth = depth end
        g.tabs[#g.tabs + 1] = { button = button, selected = selected }
    end
    local function walk(f, depth)
        if depth > 10 or seen[f] then return end
        seen[f] = true
        if (f.IsForbidden and f:IsForbidden()) or not f:IsVisible() then return end
        local owner, selected = TabKind(f)
        if owner then add(owner, f, selected and true or false, depth) end
        for _, child in ipairs({ f:GetChildren() }) do walk(child, depth + 1) end
    end
    if w then walk(w, 0) end
    local best
    for _, g in pairs(groups) do
        if #g.tabs > 1 and (not best or g.depth < best.depth
            or (g.depth == best.depth and #g.tabs > #best.tabs)) then
            best = g
        end
    end
    local tabs = best and best.tabs or {}
    -- A column of tabs pages top to bottom, a row left to right.
    local minX, maxX, minY, maxY
    for _, t in ipairs(tabs) do
        local x, y = t.button:GetCenter()
        x, y = x or 0, y or 0
        minX, maxX = math.min(minX or x, x), math.max(maxX or x, x)
        minY, maxY = math.min(minY or y, y), math.max(maxY or y, y)
    end
    local vertical = minX and (maxY - minY) > (maxX - minX)
    table.sort(tabs, function(a, b)
        local ax, ay = a.button:GetCenter()
        local bx, by = b.button:GetCenter()
        if vertical then return (ay or 0) > (by or 0) end
        if math.abs((ax or 0) - (bx or 0)) > 2 then return (ax or 0) < (bx or 0) end
        return (ay or 0) > (by or 0)
    end)
    tabs.vertical = vertical and true or false
    return tabs
end

local tabsOn = false
local pagedTabs             -- the tabs L1 / R1 page now (Glue/Prompts.lua draws their L1 / R1 glyphs)
local function UpdateTabs()
    if not header or InCombatLockdown() then return end
    local tabs = Tabs(focus)
    local sel
    for i, t in ipairs(tabs) do if t.selected then sel = i end end
    local on = #tabs > 1 and sel ~= nil
    pagedTabs = on and tabs or nil
    if on then
        -- Forever stops at the ends and steps over disabled tabs (TabIndicators.lua Tab: newIndex past 1 / maxTabs
        -- returns; isDisabled skipped); owner 2026-12-16: ours wrapped round. A shoulder with no tab that way gets
        -- no click (type nil) and its glyph greys (tabs.prevOff / nextOff, Glue/Prompts.lua ShowIndicators).
        local function step(dir)
            local i = sel + dir
            while tabs[i] do
                local b = tabs[i].button
                if not (b.isDisabled or (b:IsObjectType("Button") and not b:IsEnabled())) then return b end
                i = i + dir
            end
        end
        local prev, nxt = step(-1), step(1)
        tabs.prevOff, tabs.nextOff = prev == nil, nxt == nil
        for p, target in pairs({ [tabPrev] = prev or false, [tabNext] = nxt or false }) do
            local clickable = target and target:IsObjectType("Button")
            p:SetAttribute("type", clickable and "click" or nil)
            p:SetAttribute("clickbutton", clickable and target or nil)
            p.mouseTarget = target and not clickable and target or nil
        end
    end
    if on ~= tabsOn then
        tabsOn = on
        header:SetAttribute("navtabs", on and 1 or 0)
        if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
    end
end

-- Forever's bars give up their highlight while a window has the controller: the active bar shows expanded and
-- highlighted only while the bars are usable (ActionBar.lua ShowHighlight -> IsActionBarUsable; MainActionBarFrame.lua
-- AreActionBarsUsable = only the core binding set active, i.e. no window holding focus). Owner 2026-12-16: the
-- top-centre bar stays large with a window open in Retail, and goes back to normal size in Forever. Our windows never
-- push a binding set, so the bars are told directly: collapsed while the navigator holds a window, the active bar
-- re-picked (RefreshActiveActionBar) when it lets go. Out of combat only (button sizes).
-- Edit Mode is the exception, as in Forever (AreActionBarsUsable: editModeActive first): the bars stay usable there
-- so the bar's settings show as they are toggled. Owner 2026-12-18, measured (db.editModeTrace): in Edit Mode
-- editModeActive=true but usable=false, because the navigator held Edit Mode as a window.
local barsHeld = false
local function HoldBars(on)
    local frame = _G.VUIGP_GamepadMainActionBarFrame
    if InCombatLockdown() or not (frame and frame.GetActionBars) then return end
    barsHeld = on
    for _, bar in pairs(frame:GetActionBars()) do
        if not bar.vuiNavUsable and bar.IsActionBarUsable then
            local usable = bar.IsActionBarUsable
            bar.vuiNavUsable = true
            bar:SetIsActionBarUsableFunc(function(...)
                return (frame.editModeActive or not barsHeld) and usable(...)
            end)
        end
        if on and bar.HideHighlight and not frame.editModeActive then bar:HideHighlight() end
    end
    if not on and frame.RefreshActiveActionBar then frame:RefreshActiveActionBar() end
end

-- A radial pick that opens a window (Glue/MenuRadial.lua) holds the bars across the hand-over: the radial's binding
-- set comes off as it hides (GamepadRadial.lua OnHide -> DeactivateBindingGroup), which re-expands the bars, and the
-- window it opens is taken a few frames later. Owner 2026-12-16: the top bar flashed large in between. Released if
-- no window is taken within `seconds`.
local holdUntil
function NS.NavHoldBarsFor(seconds)
    if active or InCombatLockdown() then return end
    HoldBars(true)
    holdUntil = GetTime() + seconds
end

local function SetActive(on)
    if not header or on == active or InCombatLockdown() then return end
    active = on
    holdUntil = nil
    HoldBars(on)
    -- Units under the reticle get their tooltip / hover only while no window holds the controller, as Forever's
    -- RefreshGamepadCursorHovering (FrameControlsManager.lua:897-901: not isUIFocused).
    pcall(C_GamePad.SetAllowHoverEventsWithFreeLook, not on)
    header:SetAttribute("navon", on and 1 or 0)
    if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
end

-- The game's stick cursor stays off while the navigator holds a window, as Forever's SmartNavigation turns it off
-- (SmartNavigation.lua:379-380 ShowCursor). Retail turns it on for a UI panel that opens (UIParentPanelManager.lua
-- 878-879, CVar GamePadCursorAutoEnable; owner 2026-12-18: a glowing mouse cursor in the middle of the professions
-- window, moved by the right stick). Checked on every look, as the panel may turn it on after the window shows.
local function NoStickCursor()
    if IsGamePadCursorControlEnabled and IsGamePadCursorControlEnabled() then
        pcall(SetGamePadCursorControl, false)
    end
end

local function ByScreenOrder(windows)
    table.sort(windows, function(a, b)
        local ax, bx = a:GetLeft() or 0, b:GetLeft() or 0
        if ax ~= bx then return ax < bx end
        return (a:GetTop() or 0) > (b:GetTop() or 0)
    end)
    return windows
end

-- Keeps `focus` on an open window that has buttons: a window that just opened takes it -- a UI panel first (at a
-- merchant the bags open with it), then the backpack (owner 2026-12-16: Open All Bags put the focus on the reagent
-- bag), then any other; if the focused one closed, the first open one in screen order.
local function FocusRank(w)
    local name = w:GetName() or ""
    if name:match("^StaticPopup%d$") then return 5 end                                      -- a popup
    if NS.navMenus[w] then return 4 end                                                      -- a menu
    for _, key in ipairs(PANEL_SLOTS) do if GetUIPanel(key) == w then return 3 end end
    if w == ContainerFrameCombinedBags then return 2 end
    local bag = w.GetBagID and w:GetBagID()
    if bag == 0 then return 2 end
    return 1
end

local openedFrom = {}      -- window -> the window that held the controller when it opened
local function UpdateFocus()
    local windows = ByScreenOrder(OpenWindows())
    local now, fresh, freshRank = {}, nil, 0
    for _, w in ipairs(windows) do
        now[w] = true
        if not known[w] then
            local rank = FocusRank(w)
            if rank > freshRank then fresh, freshRank = w, rank end
        end
    end
    local back
    for w in pairs(known) do
        if not now[w] then
            lastButton[w] = nil                         -- closed: forgotten, as Forever's RemovePanelInfo does
            if w == focus then back = openedFrom[w] end
            openedFrom[w] = nil
        end
    end
    known = now
    if fresh and #Candidates(fresh) > 0 then
        if fresh == _G.StackSplitFrame and focus == _G.ProfessionsFrame then openedFrom[fresh] = focus end
        focus = fresh
        uiOff = false
    elseif back and now[back] and #Candidates(back) > 0 then
        -- The Set Amount box opened from professions gives the controller back to professions. Forever goes to the
        -- leftmost window (FrameControlsManager.lua:526-529; the box is a plain frame, StackSplitFrame.lua:280),
        -- which there is professions itself: Forever's book is a page of it. Retail's book is a window of its own,
        -- left of professions. Opened from bags / merchant / bank the box keeps Forever's rule.
        focus = back
    elseif not (focus and now[focus] and #Candidates(focus) > 0) then
        focus = nil
        for _, w in ipairs(windows) do
            if #Candidates(w) > 0 then focus = w; break end
        end
    end
    return windows
end

-- The windows L2 / R2 step through, left to right. Forever stops at the ends (FrameControlsManager.lua
-- FocusPreviousFrame / FocusNextFrame return at index 1 / #shownFrames), as its jump hints show (RefreshJumpHints:
-- L2 only on a window before, R2 only on one after).
local function Steppable()
    local windows = {}
    for _, w in ipairs(ByScreenOrder(OpenWindows())) do
        if #Candidates(w) > 0 then windows[#windows + 1] = w end
    end
    return windows
end

local function Cycle(step)
    local windows = Steppable()
    local i
    for n, w in ipairs(windows) do if w == focus then i = n end end
    if not i or not windows[i + step] then return end
    focus = windows[i + step]
    Select(nil)
    local list = Candidates(focus)
    Select(StartButton(focus, list))
end

for name, step in pairs({ Prev = -1, Next = 1 }) do
    local b = CreateFrame("Button", "VUIGP_Nav" .. name, header or UIParent)
    b:SetScript("OnClick", function()
        if not InCombatLockdown() then Cycle(step) end
    end)
end

-- The focus toggle, View / the PlayStation touchpad (Press.lua apply binds PADBACK to it whenever the Gamepad UI is
-- on). Applied on the next look (0.1 s). With no window to focus it says so, as Forever's SetUIFocusState does
-- (FrameControlsManager.lua:632-634).
-- In a window that gives View its own job, View does that job while the window holds the controller, as Forever's
-- window bindings replace TOGGLEUIFOCUS there (owner 2026-12-18 "exactly Forever"), with Forever's View glyph left
-- of the box while the job is available.
--   * Bags: View puts the cursor in the bag search box and, while it is there, takes it out again
--     (ContainerFrame.lua:3386-3427 enterSearchBox / unfocusSearch); glyph ContainerFrame.xml:341-349 SearchBoxIcon,
--     18 x 18, RIGHT to the box's LEFT -7.
--   * Professions: View selects the recipe search box and puts the cursor in it, unless it is already the selected
--     button -- then View is the focus toggle again (Blizzard_ProfessionsFrame.lua:986-996, :1036-1039); glyph
--     Blizzard_ProfessionsRecipeList.xml:63-71 GamepadFocusIcon, 28 x 28, RIGHT to the box's LEFT -8. Forever moves the
--     box right to make room (Blizzard_ProfessionsFrame.lua:1122-1124: TOPLEFT of the list 42, -8; Retail's own
--     anchor is 13, -8, Blizzard_ProfessionsRecipeList.xml:58-59, RIGHT to the Filter dropdown's LEFT -4).
-- A box with no Forever position whose glyph would fall outside the window is narrowed from the left just enough
-- (owner 2026-12-19: make the box narrower, never put the glyph in it). Moved boxes get their own anchors back when
-- the Gamepad UI goes off.
local function Inside(f, w)
    local p = f:GetParent()
    while p and p ~= UIParent do
        if p == w then return true end
        p = p:GetParent()
    end
    return false
end

local SEARCHES = {
    { box = function() return _G.BagItemSearchBox end, size = 18, x = -7, bags = true },
    { box = function()
        local p = _G.ProfessionsFrame
        return p and p.CraftingPage and p.CraftingPage.RecipeList and p.CraftingPage.RecipeList.SearchBox
    end, size = 28, x = -8, room = function(box)
        -- Forever, Blizzard_ProfessionsFrame.lua:1122-1124: TOPLEFT 42, -8 of the list; RIGHT to the Filter
        -- dropdown's Menu glyph (FilterDropdown.GamepadFocusIcon, Blizzard_ProfessionsRecipeList.xml:39-49: 28 x 28,
        -- RIGHT to the dropdown's LEFT -2) LEFT -2.
        local list = box:GetParent()
        box:SetPoint("TOPLEFT", list, "TOPLEFT", 42, -8)
        local glyph = NS.MenuJobGlyph and NS.MenuJobGlyph(list.FilterDropdown)
        if glyph then box:SetPoint("RIGHT", glyph, "LEFT", -2, 0) end
    end,
    -- Menu (Options) opens the Filter menu while the window holds the controller (Blizzard_ProfessionsFrame.lua
    -- 982-985 OpenFilter, :1032 GAMEPAD_MENU_RIGHT).
    menu = function(box) return box:GetParent().FilterDropdown end },
}

local movedBoxes = {}       -- box -> its own anchors, as GetPoint returned them
local function SavePoints(box)
    if movedBoxes[box] then return end
    local pts = {}
    for i = 1, box:GetNumPoints() do pts[i] = { box:GetPoint(i) } end
    movedBoxes[box] = pts
end
function NS.RestoreSearchBoxes()
    if InCombatLockdown() then return end
    for box, pts in pairs(movedBoxes) do
        box:ClearAllPoints()
        for _, p in ipairs(pts) do box:SetPoint(unpack(p)) end
    end
    movedBoxes = {}
end

-- Room for the glyph left of the box, inside its window: Forever's position where it has one, else the box's left
-- edge moved right by what is missing. Applied every look while the box shows, as Forever moves its boxes for as long
-- as the gamepad UI is on (a window may lay its box out again).
local function MakeRoom(s, box, w)
    if InCombatLockdown() or not w then return end
    local scale = box:GetEffectiveScale()
    local need = (w:GetLeft() or 0) * w:GetEffectiveScale() / scale - ((box:GetLeft() or 0) + s.x - s.size)
    if s.room then
        if movedBoxes[box] and need <= 0.5 then return end
        SavePoints(box)
        box:ClearAllPoints()
        s.room(box)
        return
    end
    if need <= 0.5 then return end
    SavePoints(box)
    local pts = {}
    for i = 1, box:GetNumPoints() do pts[i] = { box:GetPoint(i) } end
    box:ClearAllPoints()
    for _, p in ipairs(pts) do
        if p[1]:find("LEFT") then p[4] = (p[4] or 0) + need end
        box:SetPoint(unpack(p))
    end
end
local function MakeRoomAll(windows)
    for _, s in ipairs(SEARCHES) do
        local box = s.box()
        if box and box:IsVisible() then
            for _, w in ipairs(windows) do
                if Inside(box, w) then MakeRoom(s, box, w) break end
            end
        end
    end
end

-- The search job of the window the navigator holds: its spec and box, or nil.
local function SearchJob()
    if not focus then return end
    for _, s in ipairs(SEARCHES) do
        local box = s.box()
        if box and box:IsVisible() and Inside(box, focus) then return s, box end
    end
end

local function BagSearchWindow()
    local s, box = SearchJob()
    return s and s.bags and box or nil
end

-- The Menu (Options) glyph of a window whose Menu has a job, Forever's FilterDropdown.GamepadFocusIcon: 28 x 28,
-- RIGHT to the dropdown's LEFT -2 (Blizzard_ProfessionsRecipeList.xml:39-49). Created at the dropdown so the search
-- box can be anchored to it as Forever's is; shown while the window holds the controller.
local menuGlyph
function NS.MenuJobGlyph(dropdown)
    if not dropdown then return end
    if not menuGlyph then
        menuGlyph = CreateFrame("Frame", nil, dropdown, "VUIGP_InputIconTextureFrameTemplate")
        menuGlyph:SetSize(28, 28)
        menuGlyph:EnableDropShadow()
        menuGlyph:SetInputKey(GAMEPAD_MENU_RIGHT)
        menuGlyph:Hide()
    end
    if menuGlyph:GetParent() ~= dropdown then menuGlyph:SetParent(dropdown) end
    menuGlyph:ClearAllPoints()
    menuGlyph:SetPoint("RIGHT", dropdown, "LEFT", -2, 0)
    menuGlyph:SetFrameLevel(dropdown:GetFrameLevel() + 5)
    return menuGlyph
end

-- Press.lua apply gives Menu to VUIGP_NavMenuJob while "menujob" is set.
local function SetMenuJob(on)
    if not header or InCombatLockdown() then return end
    if (header:GetAttribute("menujob") == 1) == on then return end
    header:SetAttribute("menujob", on and 1 or 0)
    if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
end
local menuJobButton = CreateFrame("Button", "VUIGP_NavMenuJob", header or UIParent)
menuJobButton:SetScript("OnClick", function()
    local s, box = SearchJob()
    local dd = s and s.menu and s.menu(box)
    -- What the mouse's press does on a dropdown (DropdownButton.lua:100-106 OnMouseDown_Intrinsic).
    if dd and dd.SetMenuOpen and dd.IsMenuOpen then pcall(dd.SetMenuOpen, dd, not dd:IsMenuOpen()) end
end)

-- Professions crafting, as Forever's SetUpGamepadCraftingPageFooter / InitializeGamepad (Blizzard_ProfessionsFrame
-- .lua:998-1055, 1124-1128): Square taps Create, held 0.5 s Create All (CreateTapOrHoldPromptedBinding); a Square
-- glyph on each button (AddGamepadIconToButton, FrameReformUtility.lua: height x 0.8, RIGHT to the label's LEFT -3,
-- label moved right by half the glyph; Create All's glyph is a hold glyph), shown while the button can be pressed;
-- both buttons 130 wide and skipped by the pointer. Our own glyphs, placed the same way: Forever's helper replaces the
-- buttons' OnEnable / OnDisable scripts, which from AddOn code would taint them. Put back when the Gamepad UI is off.
local CRAFT_HOLD = 0.5
local craftGlyphs, craftSaved = {}, {}
local function CraftPage()
    local pf = _G.ProfessionsFrame
    local page = pf and pf.CraftingPage
    if page and page:IsVisible() and focus == pf and not uiOff then return page end
end
NS.navCraftPage = CraftPage
-- The crafting page's Forever layout (button widths and places, Set Amount) stays for as long as the page shows with
-- the Gamepad UI on, as Forever lays it out once in gamepad mode (InitializeGamepad); only the Square glyphs and the
-- jobs follow the controller (owner 2026-12-19 on 6c4762f: with the stack split window holding the controller the
-- amount box was back under it; Forever's out-of-focus screenshot: no Square glyphs, Set Amount still shown).
local navPathOn = false
local function LayoutPage()
    local pf = _G.ProfessionsFrame
    local page = pf and pf.CraftingPage
    if navPathOn and page and page:IsVisible() then return page end
end
local function CraftGlyph(b, hold)
    local g = craftGlyphs[b]
    if not g then
        g = CreateFrame("Frame", nil, b, "VUIGP_InputIconTextureFrameTemplate")
        g:SetInputKey(GAMEPAD_FACE_LEFT)
        if hold and g.SetIsHoldAction then g:SetIsHoldAction(true) end
        craftGlyphs[b] = g
    end
    return g
end
-- One button's Forever layout. Blizzard sets the buttons' text and width again whenever it re-checks the recipe
-- (ValidateControls -> SetTextToFit -> SetText + FitToText -> SetWidth, Blizzard_ProfessionsCrafting.lua:776-787,
-- SecureUIPanelTemplates.lua:83-92); applied only once a look, ours and Blizzard's took turns (owner 2026-12-19: the
-- buttons flickered). So it is also applied straight after each of those calls (post hooks), in the same frame.
local craftHooked, craftApplying = {}, false
local function ApplyCraft(b, hold)
    if craftApplying or InCombatLockdown() or not craftSaved[b] then return end
    craftApplying = true
    if math.abs(b:GetWidth() - 130) > 0.5 then b:SetWidth(130) end
    local fs = b.GetFontString and b:GetFontString()
    local g = CraftGlyph(b, hold)
    local size = math.floor(b:GetHeight() * 0.8)
    g:SetSize(size, size)
    -- Glyph only while the window holds the controller; without it the label is centred again (Forever's
    -- UpdateGamepadIconAnchor hideFontOffset 0, FrameReformUtility.lua).
    local shown = b:IsEnabled() and fs and CraftPage() and true or false
    if fs then
        local x = shown and (size + 3) * 0.5 or 0
        local p, rel, rp, px = fs:GetPoint(1)
        if fs:GetNumPoints() ~= 1 or p ~= "CENTER" or rel ~= b or rp ~= "CENTER" or math.abs((px or 0) - x) > 0.1 then
            fs:ClearAllPoints()
            fs:SetPoint("CENTER", b, "CENTER", x, 0)
        end
    end
    if shown then
        if select(2, g:GetPoint(1)) ~= fs then
            g:ClearAllPoints()
            g:SetPoint("RIGHT", fs, "LEFT", -3, 0)
        end
        g:Show()
    else
        g:Hide()
    end
    craftApplying = false
end
local function RefreshCraft()
    local page = not InCombatLockdown() and LayoutPage()
    for _, key in ipairs({ "CreateAllButton", "CreateButton" }) do
        local b = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
            and _G.ProfessionsFrame.CraftingPage[key]
        if b then
            local fs = b.GetFontString and b:GetFontString()
            local hold = key == "CreateAllButton"
            if page then
                if not craftSaved[b] then
                    local pts = {}
                    for i = 1, fs and fs:GetNumPoints() or 0 do pts[i] = { fs:GetPoint(i) } end
                    craftSaved[b] = { width = b:GetWidth(), font = pts }
                    NS.navIgnored[b] = true
                end
                if not craftHooked[b] then
                    craftHooked[b] = true
                    local function again() ApplyCraft(b, hold) end
                    hooksecurefunc(b, "SetWidth", again)
                    hooksecurefunc(b, "SetText", again)
                    hooksecurefunc(b, "SetEnabled", again)
                    hooksecurefunc(b, "Enable", again)
                    hooksecurefunc(b, "Disable", again)
                end
                ApplyCraft(b, hold)
            elseif craftSaved[b] then
                local saved = craftSaved[b]
                if not InCombatLockdown() then
                    craftSaved[b] = nil         -- first: the post hooks re-apply only while saved
                    NS.navIgnored[b] = nil
                    b:SetWidth(saved.width)
                    if fs and #saved.font > 0 then
                        fs:ClearAllPoints()
                        for _, p in ipairs(saved.font) do fs:SetPoint(unpack(p)) end
                    end
                end
                if craftGlyphs[b] then craftGlyphs[b]:Hide() end
            end
        end
    end
    if NS.RefreshSetAmount then NS.RefreshSetAmount(page) end
    local job = not InCombatLockdown() and CraftPage()
    if header and not InCombatLockdown() and (header:GetAttribute("craftjob") == 1) ~= (job and true or false) then
        header:SetAttribute("craftjob", job and 1 or 0)
        if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
        -- TEMPORARY (test branch): each switch of the crafting layout, VeritasUI_GamepadDB.viewTrace (a flicker
        -- from the layout switching on and off would show as a run of lines).
        local db = _G.VeritasUI_GamepadDB
        if db then
            db.viewTrace = db.viewTrace or {}
            table.insert(db.viewTrace, ("%s craft layout %s (focus %s, controller to %s)"):format(date("%H:%M:%S"),
                job and "on" or "off", tostring(focus and focus:GetDebugName()), uiOff and "game" or "window"))
            if #db.viewTrace > 30 then table.remove(db.viewTrace, 1) end
        end
    end
end
NS.RefreshCraft = RefreshCraft

-- Square in professions (Press.lua apply binds it while "craftjob" is set): down and up both arrive.
local craftButton = CreateFrame("Button", "VUIGP_NavCraft", header or UIParent)
craftButton:RegisterForClicks("AnyDown", "AnyUp")
local craftDownAt, craftAll, craftWant, craftStarts, craftAmount
local function ClickCraft(key)
    local page = CraftPage()
    local b = page and page[key]
    if b and b:IsEnabled() then
        b:Click()
        return true
    end
end
-- TEMPORARY (test branch, owner 2026-12-19 on f3511fe: a short tap still made several): what the stop did,
-- VeritasUI_GamepadDB.craftTrace.
local function CraftTrace(line)
    local db = _G.VeritasUI_GamepadDB
    if not db then return end
    db.craftTrace = db.craftTrace or {}
    table.insert(db.craftTrace, date("%H:%M:%S ") .. line)
    if #db.craftTrace > 30 then table.remove(db.craftTrace, 1) end
end
local function Repeating()
    local ok, r = pcall(C_TradeSkillUI.IsRecipeRepeating)
    return ok and tostring(r) or "err"
end
local function StopRepeat(why)
    local before = Repeating()
    local ok, err = pcall(C_TradeSkillUI.StopRecipeRepeat)
    CraftTrace(("stop (%s): ok=%s err=%s repeating %s -> %s"):format(why, tostring(ok), tostring(err), before,
        Repeating()))
    craftWant, craftStarts = nil, 0
end
-- Forever's hold makes all the moment the hold time is reached, from its own secure binding code. Here a craft has
-- to come from the button press itself: started from a timer, Create All was refused ("Interface action failed
-- because of an AddOn", owner 2026-12-19 on 98bfe2f), and deciding on release left the player holding the button
-- with nothing happening (owner on 988b7c0). EXPERIMENT: the press starts Create All at once (a press, so allowed);
-- let go before 0.5 s and the repeat is stopped once the amount Create would have made has started
-- (C_TradeSkillUI.StopRecipeRepeat; the amount box, 1 by default; casts counted on UNIT_SPELLCAST_START). Held 0.5 s
-- or more: it runs to the end, as Forever's Create All. Unmeasured: StopRecipeRepeat from AddOn code; crafts with no
-- cast time (several could finish inside 0.5 s).
local craftWatch = CreateFrame("Frame")
craftWatch:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
craftWatch:SetScript("OnEvent", function()
    CraftTrace(("cast start (want %s, starts %s)"):format(tostring(craftWant), tostring(craftStarts)))
    if not craftWant then return end
    craftStarts = (craftStarts or 0) + 1
    if craftStarts >= craftWant then StopRepeat("cast " .. craftStarts) end
end)
craftButton:SetScript("OnClick", function(_, _, down)
    if down then
        craftDownAt, craftWant, craftStarts = GetTime(), nil, 0
        -- The amount Create would make, read before Create All runs: during the repeat Blizzard shows the whole
        -- count in the box (craftTrace 2026-12-19 on c5e2567: "want 8" after a tap, the repeat never stopped).
        local page = CraftPage()
        local box = page and page.CreateMultipleInputBox
        craftAmount = math.max(1, box and box.GetValue and tonumber(box:GetValue()) or 1)
        craftAll = ClickCraft("CreateAllButton")
        if not craftAll then ClickCraft("CreateButton") end
        CraftTrace(("down: all=%s amount=%d repeating=%s"):format(tostring(craftAll), craftAmount, Repeating()))
    elseif craftDownAt then
        local held = GetTime() - craftDownAt
        craftDownAt = nil
        CraftTrace(("up after %.2f s"):format(held))
        if craftAll and held < CRAFT_HOLD then
            craftWant = craftAmount
            -- The first craft's cast began with the press (counted 1 if it has started already).
            if pcall(function() assert(UnitCastingInfo("player")) end) then craftStarts = 1 end
            CraftTrace(("tap: want %d, casting now %s"):format(craftWant, tostring(craftStarts == 1)))
            if craftStarts >= craftWant then StopRepeat("release") end
        end
    end
end)

-- Set Amount, as Forever's crafting page in gamepad mode (owner's Forever screenshot 2026-12-19):
--   * the amount box and its arrows give way to an R3 "Set Amount" prompt (Blizzard_ProfessionsCrafting.xml:210-218
--     GamepadCreateMultiple, BOTTOMRIGHT of the page x 10, y 10; :731-732 choose by interface style). Retail's copy of
--     that prompt draws no R3 glyph (its icons follow Retail's interface style, which stays keyboard-and-mouse;
--     owner's Retail screenshot on bef9d67: text only), so the prompt shown is ours, the port's
--     VUIGP_InputPromptOneIconWithTextTemplate, and Retail's stays hidden. Text 60 wide on two lines
--     (Blizzard_ProfessionsFrame.lua:1129-1130), "Set Amount" as Forever's XML;
--   * Create at the page's BOTTOMRIGHT x -96 (Retail's own gamepad offset, live Blizzard_ProfessionsCrafting.lua:1020,
--     1038; the same in Forever) and Create All 6 left of Create (Forever's Camelot SetControlAnchors -362 with both
--     130 wide, Camelot/Blizzard_ProfessionsCrafting.lua:32-38; measured 6 in Forever, forever-expert 1f section 1) --
--     Retail's own anchors keep Create All left of the hidden box (owner on bef9d67: a wide gap);
--   * R3 opens the stack split window for the amount (SetAmount, Blizzard_ProfessionsFrame.lua:1009-1023).
-- Blizzard sets these again on every re-check, so post hooks put ours back in the same frame (as the craft buttons
-- above). The split window reports to a frame of ours, so no field of Blizzard's frames is written. Everything is
-- put back when the Gamepad UI is off.
local amountOn, amountWanted, amountApplying, amountHooked = false, false, false, false
local createY
local savedPoints = {}      -- button -> its own anchors
local amountAnchor = CreateFrame("Frame", nil, UIParent)
amountAnchor:SetSize(1, 1)
local amountPrompt
local function AmountParts()
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    if page then
        return page, page.CreateMultipleInputBox, page.GamepadCreateMultiple, page.CreateButton, page.CreateAllButton
    end
end
local function OurPrompt(page)
    if not amountPrompt then
        amountPrompt = CreateFrame("Frame", nil, page, "VUIGP_InputPromptOneIconWithTextTemplate")
        amountPrompt:SetPromptInputIconKey(1, GAMEPAD_STICK_RIGHT_PRESS)
        amountPrompt:SetPromptText("Set Amount")
        local fs = amountPrompt.ControlDescText and amountPrompt.ControlDescText.FontString
        if fs then
            fs:SetWidth(60)
            fs:SetMaxLines(2)
            amountPrompt.ControlDescText:SetWidth(60)
        end
        -- Placed in ApplyAmount.
        amountPrompt:Hide()
        _G.VUIGP_NavAmountPrompt = amountPrompt   -- TEMPORARY rectProbe (VeritasUI_Lib /vui rects)
    end
    return amountPrompt
end
local function SaveAnchors(b)
    if savedPoints[b] then return end
    local pts = {}
    for i = 1, b:GetNumPoints() do pts[i] = { b:GetPoint(i) } end
    savedPoints[b] = pts
end
local function Anchored(b, p, rel, rp, x, y)
    local p1, rel1, rp1, x1, y1 = b:GetPoint(1)
    return b:GetNumPoints() == 1 and p1 == p and rel1 == rel and rp1 == rp and math.abs((x1 or 0) - x) < 0.1
        and math.abs((y1 or 0) - y) < 0.1
end
local function ApplyAmount()
    if amountApplying or InCombatLockdown() or not amountOn then return end
    local page, box, retailPrompt, create, createAll = AmountParts()
    if not (page and box and create and createAll) then return end
    amountApplying = true
    if box:IsShown() then box:Hide() end
    if retailPrompt and retailPrompt:IsShown() then retailPrompt:Hide() end
    local prompt = OurPrompt(page)
    prompt:SetShown(amountWanted)
    prompt:EnableOrDisablePrompt(box:IsEnabled())
    -- Blizzard's own height for Create (7, or 13 minimized: Blizzard_ProfessionsCrafting.lua:1027-1038), read while
    -- the button is still on Blizzard's anchor (to the page), kept once ours is on.
    local _, rel, _, _, by = create:GetPoint(1)
    if rel == page and by then createY = by end
    local cy = createY or 7
    -- The prompt: NOT Forever's spot (Blizzard_ProfessionsCrafting.xml:216, page BOTTOMRIGHT +10, +10): in Retail its
    -- text does not show there (owner, twice: 6c4762f and 1b7e708; cause unmeasured). Inside the page it showed
    -- (owner on 068165f reported only the position): at Retail's own right inset for this page's rightmost bottom
    -- control, -9 (Blizzard_ProfessionsCrafting.lua:1020, Create's keyboard-and-mouse x). Its bottom on Create's
    -- (Blizzard's y): with Retail's 22-high buttons its centre sits 1 above Create's, as Forever's (forever-expert
    -- 1f section 1: 512 vs 511).
    if not Anchored(prompt, "BOTTOMRIGHT", page, "BOTTOMRIGHT", -9, cy) then
        prompt:ClearAllPoints()
        prompt:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -9, cy)
    end
    SaveAnchors(create)
    -- Create 6 left of the prompt's glyph (Forever measured 6.3, 1f section 1).
    if not Anchored(create, "BOTTOMRIGHT", prompt, "BOTTOMLEFT", -6, 0) then
        create:ClearAllPoints()
        create:SetPoint("BOTTOMRIGHT", prompt, "BOTTOMLEFT", -6, 0)
    end
    SaveAnchors(createAll)
    -- Create All 6 left of Create (forever-expert 1f section 1).
    if not Anchored(createAll, "BOTTOMRIGHT", create, "BOTTOMLEFT", -6, 0) then
        createAll:ClearAllPoints()
        createAll:SetPoint("BOTTOMRIGHT", create, "BOTTOMLEFT", -6, 0)
    end
    amountApplying = false
end
local function Track(frame, isBox)
    local function after()
        if amountApplying then return end
        -- What Blizzard asked for: the box shown or not ("this recipe takes an amount").
        if isBox then amountWanted = frame:IsShown() end
        ApplyAmount()
    end
    hooksecurefunc(frame, "Show", after)
    hooksecurefunc(frame, "Hide", after)
    hooksecurefunc(frame, "SetShown", after)
end
local function Restore(b)
    local pts = savedPoints[b]
    if not pts then return end
    b:ClearAllPoints()
    for _, p in ipairs(pts) do b:SetPoint(unpack(p)) end
    savedPoints[b] = nil
end
function NS.RefreshSetAmount(page)
    if InCombatLockdown() then return end
    local _, box, retailPrompt, create, createAll = AmountParts()
    if not (box and create and createAll) then return end
    local on = page and true or false
    if on and not amountHooked then
        amountHooked = true
        Track(box, true)
        if retailPrompt then Track(retailPrompt, false) end
        local function again() if not amountApplying then ApplyAmount() end end
        hooksecurefunc(create, "SetPoint", again)
        hooksecurefunc(createAll, "SetPoint", again)
        hooksecurefunc(box, "SetEnabled", again)
        hooksecurefunc(box, "Enable", again)
        hooksecurefunc(box, "Disable", again)
    end
    if on ~= amountOn then
        if on then
            amountWanted = box:IsShown()
            amountOn = true
            ApplyAmount()
        else
            amountOn = false
            amountApplying = true
            box:SetShown(amountWanted)
            if amountPrompt then amountPrompt:Hide() end
            Restore(create)
            Restore(createAll)
            amountApplying = false
        end
    elseif on then
        ApplyAmount()
    end
    local can = amountOn and amountWanted and box:IsEnabled()
    if header and (header:GetAttribute("craftamount") == 1) ~= (can and true or false) then
        header:SetAttribute("craftamount", can and 1 or 0)
        if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
    end
end
amountAnchor.SplitStack = function(_, amount)
    local _, box = AmountParts()
    if box and box.SetValue then pcall(box.SetValue, box, amount) end
end
local setAmount = CreateFrame("Button", "VUIGP_NavSetAmount", header or UIParent)
setAmount:SetScript("OnClick", function()
    local _, box = AmountParts()
    local split = _G.StackSplitFrame
    if not (box and amountPrompt and split and split.OpenStackSplitFrame and box.GetMaxValue) then return end
    -- The split window sits on the prompt's top right, as Forever's (Blizzard_ProfessionsFrame.lua:1019 anchors to
    -- GamepadCreateMultiple; measured: window bottom = prompt top, rights equal, forever-expert 1f section 2).
    amountAnchor:ClearAllPoints()
    amountAnchor:SetAllPoints(amountPrompt)
    pcall(split.OpenStackSplitFrame, split, box:GetMaxValue(), amountAnchor, "BOTTOMRIGHT", "TOPRIGHT")
end)

-- The stack split window in Forever's gamepad mode (Blizzard_FrameXML/Mainline/StackSplitFrame.lua:40-112, owner's
-- Forever screenshot 2026-12-19): no Okay / Cancel buttons (InitializeGamepad hides them), no pointer (custom
-- navigation), the D-pad left / right change the amount (StackSplitLeft/RightButton_OnClick), Cross is Okay, Circle is
-- Cancel, footer Okay / Amount / Cancel. Press.lua apply binds those while "splitting" is set.
local function SplitWindow()
    local f = _G.StackSplitFrame
    if f and f:IsVisible() then return f end
end
local function HideSplitButtons()
    local f = SplitWindow()
    if not f then return end
    for _, key in ipairs({ "OkayButton", "CancelButton" }) do
        local b = f[key]
        if b and b:IsShown() then
            b:Hide()
            chromeHidden[b] = true
        end
    end
end
local function SetSplitting(on)
    if not header or InCombatLockdown() then return end
    if (header:GetAttribute("splitting") == 1) == on then return end
    header:SetAttribute("splitting", on and 1 or 0)
    if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
end
for name, fn in pairs({ SplitLeft = "StackSplitLeftButton_OnClick", SplitRight = "StackSplitRightButton_OnClick",
    SplitOkay = "StackSplitOkayButton_OnClick", SplitCancel = "StackSplitCancelButton_OnClick" }) do
    local b = CreateFrame("Button", "VUIGP_" .. name, header or UIParent)
    b:SetScript("OnClick", function()
        if SplitWindow() and type(_G[fn]) == "function" then _G[fn]() end
    end)
end

local searchGlyph
_G.VUIGP_NavProbeGlyphs = function() return searchGlyph, menuGlyph end   -- TEMPORARY rectProbe (/vui rects)
local function RefreshSearchGlyph(show)
    local s, box = SearchJob()
    local dd = show and s and s.menu and s.menu(box)
    if dd then NS.MenuJobGlyph(dd):Show() elseif menuGlyph then menuGlyph:Hide() end
    SetMenuJob(dd and true or false)
    if not (show and s) or (not s.bags and current == box) then
        if searchGlyph then searchGlyph:Hide() end
        return
    end
    if not searchGlyph then
        searchGlyph = CreateFrame("Frame", nil, UIParent, "VUIGP_InputIconTextureFrameTemplate")
        searchGlyph:EnableDropShadow()
        searchGlyph:SetInputKey(GAMEPAD_MENU_LEFT)
    end
    searchGlyph:SetParent(box)
    searchGlyph:SetSize(s.size, s.size)
    searchGlyph:SetFrameLevel(box:GetFrameLevel() + 5)
    MakeRoom(s, box, focus)
    searchGlyph:ClearAllPoints()
    searchGlyph:SetPoint("RIGHT", box, "LEFT", s.x, 0)
    searchGlyph:Show()
end
NS.RefreshSearchGlyph = RefreshSearchGlyph

-- While the bag search box has the typing cursor, Forever suspends the bags (ContainerFrame.lua:3412-3424: the box
-- becomes the focused frame): no pointer, no glow on the bags, an L2 glyph on them (back to the bags), and the
-- search footer A Search / Square Clear (with text) / Circle Back. Press.lua apply binds those while "searching".
local function Searching()
    local box = _G.BagItemSearchBox
    return box and box:HasFocus() and BagSearchWindow() and true or false
end
NS.navSearching = Searching
local function SetSearching(on)
    if not header or InCombatLockdown() then return end
    if (header:GetAttribute("searching") == 1) == on then return end
    header:SetAttribute("searching", on and 1 or 0)
    if (header:GetAttribute("barstate") or 0) == 0 then header:Execute([[ self:RunAttribute("apply") ]]) end
end
local searchNoop = CreateFrame("Button", "VUIGP_SearchNoop", header or UIParent)
searchNoop:SetScript("OnClick", function() end)
local searchClear = CreateFrame("Button", "VUIGP_SearchClear", header or UIParent)
searchClear:SetScript("OnClick", function()
    local box = _G.BagItemSearchBox
    if box and box:GetText() ~= "" then
        box:SetText("")
        box:SetFocus()
    end
end)
local searchBack = CreateFrame("Button", "VUIGP_SearchBack", header or UIParent)
searchBack:SetScript("OnClick", function()
    local box = _G.BagItemSearchBox
    if box then box:ClearFocus() end
end)
if _G.BagItemSearchBox then
    _G.BagItemSearchBox:HookScript("OnEditFocusGained", function() SetSearching(Searching()) end)
    _G.BagItemSearchBox:HookScript("OnEditFocusLost", function() SetSearching(false) end)
end

local focusToggle = CreateFrame("Button", "VUIGP_NavFocus", header or UIParent)
focusToggle:RegisterForClicks("AnyUp")
focusToggle:SetScript("OnClick", function()
    local combat = InCombatLockdown()
    local box = _G.BagItemSearchBox
    -- TEMPORARY (test branch): what View did, VeritasUI_GamepadDB.viewTrace.
    local db = _G.VeritasUI_GamepadDB
    local function Trace(what)
        if not db then return end
        db.viewTrace = db.viewTrace or {}
        table.insert(db.viewTrace, date("%H:%M:%S ") .. what)
        if #db.viewTrace > 20 then table.remove(db.viewTrace, 1) end
    end
    if box and box:HasFocus() then
        box:ClearFocus()
        Trace("search box focus off")
        return
    end
    if not focus or (not combat and #Candidates(focus) == 0) then
        UIErrorsFrame:AddExternalErrorMessage(ERROR_NO_FRAME_TO_FOCUS)
        Trace("no window")
        return
    end
    if not uiOff and BagSearchWindow() then
        box:SetFocus()
        Trace("search box focus on")
        return
    end
    local s, sbox = SearchJob()
    if not uiOff and not combat and s and current ~= sbox then
        Select(sbox)
        sbox:SetFocus()
        Trace("recipe search selected + focus on")
        return
    end
    if not combat then uiOff = not uiOff end
    Trace("focus toggle, controller to " .. (uiOff and "game" or "window"))
end)

-- Scrolling: Up / Down with nothing further that way, inside a scrolling list, turn the list by one mouse-wheel
-- notch -- the list's own OnMouseWheel script (ScrollBox: ScrollController.lua:93 OnMouseWheel -> ScrollIncrease /
-- ScrollDecrease; old ScrollFrames: their template's OnMouseWheel), then the move is tried again on what scrolled in.
-- Forever's SmartNavigation scrolls from secure code (HandleScroll); this runs as AddOn code (unmeasured for lists
-- where a later click is protected).
-- A button laid OVER a list rather than inside it scrolls with the list under it: VeritasUI's Options dropdowns sit
-- in a clipping frame above Blizzard's settings list (Lib SettingsCoverDropdown.lua Clipper), so walking up found no
-- list and Down stopped whenever a dropdown was the bottom row in view (owner 2026-12-17, Quality of Life and Gamepad
-- pages). Then the smallest scrolling frame of the window under the button's centre is the list -- only for a button
-- inside a clipping frame (an overlay cut to a list's edges), so a plain button over the map does not zoom it.
local function WheelUnder(b)
    local x, y = b:GetCenter()
    if not (x and focus) then return end
    local clipped, p = false, b:GetParent()
    while p and p ~= focus and not clipped do
        clipped = p.DoesClipChildren and p:DoesClipChildren() or false
        p = p:GetParent()
    end
    if not clipped then return end
    local best, bestArea
    local function walk(f, depth)
        if depth > 12 or f == b or (f.IsForbidden and f:IsForbidden()) or not f:IsVisible() then return end
        if f:GetScript("OnMouseWheel") and f:IsMouseWheelEnabled() then
            local l, btm, w, h = f:GetRect()
            if l and x >= l and x <= l + w and y >= btm and y <= btm + h and (not bestArea or w * h < bestArea) then
                best, bestArea = f, w * h
            end
        end
        for _, child in ipairs({ f:GetChildren() }) do walk(child, depth + 1) end
    end
    walk(focus, 0)
    return best
end

local function WheelTarget(b)
    local f = b:GetParent()
    while f and f ~= UIParent do
        if f:GetScript("OnMouseWheel") and f:IsMouseWheelEnabled() then return f end
        f = f:GetParent()
    end
    return WheelUnder(b)
end

-- How far a list has turned: a ScrollBox's offset (ScrollBox.lua GetDerivedScrollOffset), an old ScrollFrame's
-- GetVerticalScroll, else where the button now sits.
local function ScrollPos(wheel, b)
    for _, m in ipairs({ "GetDerivedScrollOffset", "GetScrollPercentage", "GetVerticalScroll" }) do
        if type(wheel[m]) == "function" then
            local ok, v = pcall(wheel[m], wheel)
            if ok and type(v) == "number" then return v end
        end
    end
    local _, y = NavPoint(b)
    return y
end

local function Move(dir, retried)
    if InCombatLockdown() then return end
    local list = Candidates(focus)
    if not current or not (Contains(list, current) or current == select(2, SearchJob())) then
        Select(StartButton(focus, list))
        return
    end
    -- A jump the button's AddOn set (VUI.PadJumpOverride, VeritasUI_Lib/Lib.lua): a frame to go to, or a function
    -- answering one, true (it handled the press -- the sell strip paged: stay) or nil (move on as usual), read as
    -- Forever's SmartNavigation_GetNavigationOverrideFrame does (Utility.lua:513-525).
    local jump = current._vuiPadJump and current._vuiPadJump[dir:upper()]
    if type(jump) == "function" then
        local ok, answer = pcall(jump)
        jump = ok and answer or nil
    end
    if jump == true then return end
    if type(jump) == "table" and jump.IsVisible and jump:IsVisible() and Contains(list, jump) then
        Select(jump)
        return
    end
    local n = Neighbour(list, current, dir)
    -- A neighbour outside the list the current button scrolls in is "further that way" only after the list ends:
    -- one notch can bring in only a section header and part of the next row (owner 2026-12-17 on f2ca298: Options
    -- jumped to Close below "Tooltips" / "Raid Targeting Options"), so the list turns notch by notch until a button
    -- of its own is reached, and the window's other buttons count only once a notch no longer moves it (its end).
    local wheel = (dir == "Up" or dir == "Down") and WheelTarget(current)
    if n and wheel and WheelTarget(n) ~= wheel then n = nil end
    if n then Select(n); return end
    if not wheel then return end
    local pos = ScrollPos(wheel, current)
    local moved = retried and pos and retried.pos and math.abs(pos - retried.pos) > 0.001
    if retried and (not moved or retried.notches >= 12) then
        local fallback = Neighbour(list, current, dir)
        if fallback then Select(fallback) end
        return
    end
    pcall(wheel:GetScript("OnMouseWheel"), wheel, dir == "Down" and -1 or 1)
    local state = { pos = pos, notches = (retried and retried.notches or 0) + 1 }
    C_Timer.After(0.05, function() Move(dir, state) end)
end

for dir in pairs(DIRS) do
    local b = CreateFrame("Button", "VUIGP_Nav" .. dir, header or UIParent)
    b:SetScript("OnClick", function() Move(dir) end)
end

-- The right stick scrolls the focused window's list, as Forever's SmartNavigation does once a window names its
-- scroll frame (SetRightStickScrollingEnabled / OnGamepadRightStick, SmartNavigation.lua:300-317, :1696-1708: speed =
-- stick Y x SmartNavigationScrollSpeed; ScrollFrames moved with SetVerticalScroll, :486-499), and the arrow moves to
-- the nearest row still in view (UpdateScrollSelection :61-71). The list: the one a VeritasUI window names (Lib
-- VUI.PadScrollFrame: Advanced Options, the trainer), else the one the selected button scrolls in (Options, the
-- quest log). Out of combat only, as the rest of the navigator.
-- The right stick goes through BLIZZARD'S stick listener, never a frame of ours. Owner 2026-12-17: a frame of ours
-- holding the stick (OnGamePadStick + EnableGamePadStick) killed both sticks -- the left one too, although our
-- handler answered true ("not used") for "Left" / "Movement" (Retail sends both names per stick, saved trace); and
-- reading the stick while holding the camera by its turn speeds (5d2a2cb) left the camera turning. Retail loads
-- Forever's listener (Blizzard_GamepadSharedUtility InputAxisBinding.lua, AllowLoad Both): frame
-- inputBindingAxisListener, whose own handler answers for the Movement stick without any AddOn code and calls
-- .right.func for the Camera stick -- Forever's right-stick scrolling with the left stick free. Its .right slot is
-- filled and emptied here as its InputAxisBinding:Bind / Unbind do (ReplaceAxisFunction): waitForCentering keeps
-- the camera off the stick until it is back in the centre, so a push for the list never turns the camera.
local stick = CreateFrame("Frame", "VUIGP_NavStick", UIParent)
local stickOn, stickY = false, 0
local stickList, lastY      -- the list the stick scrolls, and where the selected row last was (screen y)
local chatAcc = 0           -- chat's part-line of scrolling carried between frames
pcall(stick.EnableGamePadStick, stick, false)

local DEADZONE = 0.2
local function OnRight(_, y)
    stickY = (y and math.abs(y) >= DEADZONE) and y or 0
    return false
end
local function TakeRight(on)
    local l = _G.inputBindingAxisListener
    if not (l and type(l.right) == "table" and type(l.left) == "table") then return end
    l.right.func = on and OnRight or nil
    l.right.waitForCentering = not l.right.isCentered
    local need = l.left.func or l.right.func or l.left.waitForCentering or l.right.waitForCentering
    pcall(l.EnableGamePadStick, l, need and true or false)
end

-- 5d2a2cb held the camera by its turn speeds; put back any it left held (a reload or crash mid-scroll).
local camGuard = CreateFrame("Frame")
camGuard:RegisterEvent("PLAYER_LOGIN")
camGuard:SetScript("OnEvent", function()
    local db = _G.VeritasUI_GamepadDB
    if not (db and db.camHeld) then return end
    for c, v in pairs(db.camHeld) do pcall(SetCVar, c, v) end
    db.camHeld, db.camTrace = nil, nil
end)

local function ScrollList()
    -- Chat open (Glue/Prompts.lua): its window, as Forever's chat names itself its scroll frame
    -- (FloatingChatFrame.lua SetupGamepad: SetScrollFrameForFrame(self, self)).
    local chat = NS.navChatScroll
    if chat and chat:IsVisible() then return chat end
    local s = focus and focus._vuiPadScroll
    if s and s.IsVisible and s:IsVisible() then return s end
    local t = current and WheelTarget(current)
    if t and (t.ScrollToOffset or t.SetVerticalScroll) then return t end
end

local function CanScroll(t)
    if t.GetMaxScrollRange then                          -- a ScrollingMessageFrame (chat): range in lines
        local ok, r = pcall(t.GetMaxScrollRange, t)
        return ok and type(r) == "number" and r > 0
    end
    if t.GetDerivedScrollRange then
        local ok, r = pcall(t.GetDerivedScrollRange, t)
        return ok and type(r) == "number" and r > 0.01
    end
    return t.GetVerticalScrollRange and (t:GetVerticalScrollRange() or 0) > 0.01 or false
end

local function SetStick(on)
    if on == stickOn then return end
    stickOn, stickY = on, 0
    if not on then stickList = nil end
    TakeRight(on)
end

local function MaxScrollSpeed()
    local ok, v = pcall(GetCVarNumberOrDefault, "SmartNavigationScrollSpeed")
    return ok and type(v) == "number" and v > 0 and v or 700
end

-- The list the stick is scrolling and where the selected row last was (screen y). Owner 2026-12-17 on c54312e: at
-- the end of Quality of Life the arrow left the list for Options' category list (the selection had scrolled out,
-- no row of the "same list" was found, and the watch put the arrow back on the window's start button); that let
-- the stick go to the camera mid-push, which jerked the camera. So a lost selection is replaced from inside the
-- list's own area, and the stick is kept until it is let go (see the watch).
local function InList(b, t)
    local x, y = b:GetCenter()
    local l, btm, w, h = t:GetRect()
    return x and l and x >= l and x <= l + w and y >= btm and y <= btm + h
end
local function NearestInList(t, y)
    if not (t and y and t:IsVisible()) then return end
    local best, bestD
    for _, b in ipairs(Candidates(focus)) do
        if InList(b, t) then
            local _, by = b:GetCenter()
            local d = math.abs(by - y)
            if not bestD or d < bestD then best, bestD = b, d end
        end
    end
    return best
end
NS.navNearestInStickList = function()
    if stickOn and stickList then return NearestInList(stickList, lastY) end
end

stick:SetScript("OnUpdate", function(_, dt)
    if not stickOn or InCombatLockdown() then return end
    if current and Seen(current) then lastY = select(2, current:GetCenter()) end
    if stickY == 0 then return end
    local t = ScrollList() or (stickList and stickList:IsVisible() and stickList) or nil
    if not t then return end
    stickList = t
    if t.GetMaxScrollRange and t.ScrollByAmount then
        -- A ScrollingMessageFrame scrolls in whole lines, at up to its own speed (ScrollingMessageFrame.xml
        -- smartNavRightStickMaxScrollSpeed 25 lines/s), the fraction kept between frames, as Forever's
        -- SmartNavigation.lua:501-545 does. Its offset counts up from the newest line, so stick up = older lines.
        chatAcc = chatAcc + stickY * (t.smartNavRightStickMaxScrollSpeed or 25) * dt
        local whole = chatAcc > 0 and math.floor(chatAcc) or math.ceil(chatAcc)
        if whole ~= 0 then
            local before = t:GetScrollOffset()
            pcall(t.ScrollByAmount, t, whole)
            chatAcc = t:GetScrollOffset() == before and 0 or chatAcc - whole
        end
        return
    end
    local step = stickY * (t.smartNavRightStickMaxScrollSpeed or MaxScrollSpeed()) * dt
    if t.ScrollToOffset then
        local off, range = t:GetDerivedScrollOffset(), t:GetDerivedScrollRange()
        pcall(t.ScrollToOffset, t, math.max(0, math.min(range, off - step)), true)
    else
        local range = t:GetVerticalScrollRange() or 0
        t:SetVerticalScroll(math.max(0, math.min(range, (t:GetVerticalScroll() or 0) - step)))
    end
    -- The selected row scrolled out of view: the nearest row inside the list's area.
    if not (current and Seen(current) and InList(current, t)) then
        local best = NearestInList(t, lastY)
        if best and best ~= current then Select(best) end
    end
end)

-- 0.1 s watch out of combat: windows come and go, buttons appear (bag slots, merchant pages).
local watch = CreateFrame("Frame")
local elapsed = 0
watch:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.1 or InCombatLockdown() then return end
    elapsed = 0
    HideChrome(OpenWindows())
    MakeRoomAll(OpenWindows())
    RefreshCraft()
    UpdateFocus()
    local list = Candidates(focus)
    if #list == 0 then
        if holdUntil and GetTime() < holdUntil then return end
        if holdUntil then
            holdUntil = nil
            HoldBars(false)
        end
        Select(nil)
        local chat = ScrollList()
        SetStick(chat ~= nil and CanScroll(chat) or (stickOn and stickY ~= 0))
        SetActive(false)
        NS.navWindow = nil
        uiOff = false
        if NS.RefreshNavFooter then NS.RefreshNavFooter(nil) end
        if NS.RefreshFocusArt then NS.RefreshFocusArt(nil) end
        RefreshSearchGlyph(false)
        SetSearching(false)
        return
    end
    if uiOff then
        -- The window stays open, the D-pad and A / B / X go back to the bars; the toggle's glyph marks the window.
        Select(nil)
        SetStick(false)
        SetActive(false)
        NS.navWindow = nil
        if NS.RefreshNavFooter then NS.RefreshNavFooter(nil) end
        if NS.RefreshFocusArt then NS.RefreshFocusArt(Steppable(), focus, false) end
        RefreshSearchGlyph(false)
        SetSearching(false)
        -- No typing cursor left in a search box of a window the controller has left (owner's Forever screenshot
        -- 2026-12-19, out of focus: the box shows no cursor; ours kept it).
        local _, sbox = SearchJob()
        if sbox and sbox:HasFocus() then sbox:ClearFocus() end
        return
    end
    NS.navWindow = focus        -- the window the navigator holds (Glue/Prompts.lua: chat gives way to it)
    NoStickCursor()
    HideSplitButtons()
    if focus == SplitWindow() then
        SetSplitting(true)
        Select(nil)
        SetStick(false)
        SetActive(true)
        if NS.RefreshNavFooter then NS.RefreshNavFooter(focus, nil, nil, nil, true) end
        if NS.RefreshFocusArt then NS.RefreshFocusArt(Steppable(), focus, true) end
        RefreshSearchGlyph(false)
        return
    end
    SetSplitting(false)
    if Searching() then
        SetSearching(true)
        Select(nil)
        SetStick(false)
        SetActive(true)
        if NS.RefreshNavFooter then NS.RefreshNavFooter(focus, nil, nil, _G.BagItemSearchBox) end
        if NS.RefreshFocusArt then NS.RefreshFocusArt(Steppable(), focus, true, true) end
        RefreshSearchGlyph(false)
        return
    end
    SetSearching(false)
    -- A window's search box stays selected once View put the pointer on it (professions), though it is not one of
    -- the navigator's buttons (Forever marks it smartNavigationIgnored and selects it by hand).
    if not current or not (Contains(list, current) or current == select(2, SearchJob())) then
        local remembered = lastButton[focus] and Contains(list, lastButton[focus])
        local stickPick = NS.navNearestInStickList and NS.navNearestInStickList()
        Select(stickPick or StartButton(focus, list))
        startPick = not (remembered or stickPick) and { w = focus, b = current, untilT = GetTime() + 1 } or nil
    elseif startPick and startPick.w == focus and startPick.b == current and GetTime() < startPick.untilT then
        -- A window lays out its parts over its first moments (owner 2026-12-19 on 6e8742d: professions opened on its
        -- Journal tab -- the recipe list was not in yet at the first look). Until the player moves, the start is
        -- picked again for one second, so it lands where it would on the finished window.
        local again = StartButton(focus, list, true)
        if again and again ~= current then
            Select(again)
            startPick.b = current
        end
    end
    SetActive(true)
    local list2 = ScrollList()
    -- Let go of the stick only once it is back in the centre: handing a pushed stick to the camera turns it at once.
    SetStick((list2 ~= nil and CanScroll(list2)) or (stickOn and stickY ~= 0))
    UpdateTabs()
    -- Forever's prompt footer under the window, its glow, and L2 / R2 on the windows either side (Glue/Prompts.lua).
    if NS.RefreshNavFooter then NS.RefreshNavFooter(focus, current, pagedTabs) end
    if NS.RefreshFocusArt then NS.RefreshFocusArt(Steppable(), focus, true) end
    RefreshSearchGlyph(true)
end)
watch:RegisterEvent("PLAYER_REGEN_DISABLED")
watch:SetScript("OnEvent", function()
    -- Combat: the bars take the D-pad back (navcombat driver); the pointer goes with them, the stick back to the
    -- camera (before the lockdown, as below).
    SetStick(false)
    Deselect()
    pointer:Hide()
    NS.navWindow = nil
    if NS.RefreshNavFooter then NS.RefreshNavFooter(nil) end
    if NS.RefreshFocusArt then NS.RefreshFocusArt(nil) end
    RefreshSearchGlyph(false)
    -- PLAYER_REGEN_DISABLED comes before the lockdown: the bars get their highlight back for the fight, and the
    -- navigator takes the window again (SetActive) when it ends.
    if active or holdUntil then
        holdUntil = nil
        HoldBars(false)
        active = false
    end
end)
watch:Hide()

function NS.SetNavPath(on)
    watch:SetShown(on)
    navPathOn = on and true or false
    if not on then
        Select(nil)
        SetActive(false)
        if holdUntil and not InCombatLockdown() then
            holdUntil = nil
            HoldBars(false)
        end
        if NS.RefreshNavFooter then NS.RefreshNavFooter(nil) end
        if NS.RefreshFocusArt then NS.RefreshFocusArt(nil) end
        RefreshSearchGlyph(false)
        RestoreChrome()
        if NS.RestoreSearchBoxes then NS.RestoreSearchBoxes() end
        focus, known, openedFrom = nil, {}, {}
        RefreshCraft()
    end
end

-- TEMPORARY (test branch): /gamepad navwhat -- what the pointer is on and what the focused window offers, for the
-- cases measured wrong twice (owner 2026-12-16: Down walked off the map's quest list even with the clip test;
-- L1/R1 did nothing in Collections). Saved to VeritasUI_GamepadDB.navWhat.
function NS.NavWhat()
    local out = {}
    local function add(s) out[#out + 1] = s end
    local function name(f) return f and (f:GetDebugName() or "?") or "nil" end
    add("focus: " .. name(focus))
    if current then
        local x, y = current:GetCenter()
        add(("current: %s at %.0f,%.0f size %.0fx%.0f shown=%s visible=%s seen=%s alpha=%.2f"):format(name(current),
            x or -1, y or -1, current:GetWidth(), current:GetHeight(), tostring(current:IsShown()),
            tostring(current:IsVisible()), tostring(Seen(current)), current:GetEffectiveAlpha()))
        local p, depth = current:GetParent(), 1
        while p and depth <= 12 do
            local ok, clips = pcall(p.DoesClipChildren, p)
            add(("  parent %d: %s clips=%s rect=%.0f,%.0f,%.0f,%.0f wheel=%s"):format(depth, name(p),
                ok and tostring(clips) or "n/a", p:GetLeft() or -1, p:GetRight() or -1, p:GetTop() or -1,
                p:GetBottom() or -1, tostring(p:GetScript("OnMouseWheel") ~= nil)))
            p, depth = p:GetParent(), depth + 1
        end
    end
    local tabs = Tabs(focus)
    add(("tabs used: %d"):format(#tabs))
    for _, t in ipairs(tabs) do add("  " .. name(t.button) .. " selected=" .. tostring(t.selected)) end
    -- Every tab-like button in the window, whatever set it belongs to, to see what the set test missed.
    local seen = {}
    local function walk(f, depth)
        if depth > 10 or seen[f] then return end
        seen[f] = true
        if f:IsObjectType("Button") and (f:GetName() or ""):find("Tab") then
            local parent = f:GetParent()
            add(("  tab-named: %s parent=%s numTabs=%s tabs=%s enabled=%s"):format(name(f), name(parent),
                tostring(parent and parent.numTabs), tostring(parent and type(parent.tabs)), tostring(f:IsEnabled())))
        end
        for _, child in ipairs({ f:GetChildren() }) do walk(child, depth + 1) end
    end
    if focus then walk(focus, 0) end
    local db = _G.VeritasUI_GamepadDB
    if db then
        db.navWhat = db.navWhat or {}
        db.navWhat[#db.navWhat + 1] = out
    end
    _G.VeritasUI.Print("Gamepad", ("navwhat saved (%d lines): %s"):format(#out, out[2] or out[1]))
end
