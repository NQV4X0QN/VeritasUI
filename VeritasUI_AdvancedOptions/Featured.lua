-- VeritasUI_AdvancedOptions / Featured.lua
-- Curated hidden-settings categories with native controls.
--
-- Uses Blizzard's WowScrollBoxList + MinimalScrollBar for native
-- scrolling — same system as Talents, Professions, Housing.
--
-- Each category header and control is a separate list element.
-- Controls are created once by the factory functions and cached;
-- the initializer reparents them into whichever pool frame the
-- ScrollBox assigns on each layout pass.
--
-- Adding a new CVar is just one table entry in FEATURED_CATEGORIES.

local _, AO = ...
local VUI = _G.VeritasUI
if not VUI then return end

----------------------------------------------------------------
--  Localize hot globals
----------------------------------------------------------------
local ipairs         = ipairs
local pairs          = pairs
local CreateFrame    = CreateFrame
local InCombatLockdown = InCombatLockdown

----------------------------------------------------------------
--  Category definitions
--
--  Each category has a key (for collapse state persistence), a
--  display title, and an ordered list of controls.  Each control
--  is a table consumed by the matching factory in Controls.lua.
--
--  type = "checkbox" | "slider" | "dropdown" | "multiselect" | "button"
--  (plus any fields the factory expects — see Controls.lua)
----------------------------------------------------------------
-- Soft-target CVars take Enum.SoftTargetEnableFlags: None 0 / Gamepad 1 / Kbm 2 / Any 3
-- (SoftTargetConstantsDocumentation.lua:13-16; Blizzard writes Any/Gamepad at
-- Blizzard_SettingsDefinitions_Frame/Combat.lua:185-189 and Controls.lua:75-79). Until v1.17.13
-- these were labelled "Icon" / "Icon + Nameplate" / "Full", so "Enabled (Icon)" really set
-- controller-only and switched soft targeting OFF for keyboard players (audit O1).
local SOFT_TARGET_OPTIONS = {
    { value = "0", text = "Off" },
    { value = "1", text = "Controller only" },
    { value = "2", text = "Keyboard & mouse only" },
    { value = "3", text = "Always" },
}

-- Chat Timestamps: Blizzard's own list (Blizzard_SettingsDefinitions_Frame/Social.lua:190-218).
-- The values are the TIMESTAMP_FORMAT_* globals and each label is an example time drawn with that
-- format, so the box reads "03:27 PM", never "%I:%M %p" (audit O4: until v1.35.8 this list was our
-- own, missed "%I:%M %p", and a value not in it was shown raw). Same example time as Blizzard's.
local TIMESTAMP_EXAMPLE = { year = 2010, month = 12, day = 15, hour = 15, min = 27, sec = 32 }
local function TimestampLabel(fmt)
    if fmt == "none" then return TIMESTAMP_FORMAT_NONE or "None" end
    if TimeUtil and TimeUtil.BetterDate and time then
        local ok, label = pcall(TimeUtil.BetterDate, fmt, time(TIMESTAMP_EXAMPLE))
        if ok and type(label) == "string" and label ~= "" then return label end
    end
    return fmt
end
AO.TimestampLabel = TimestampLabel

local TIMESTAMP_OPTIONS = { { value = "none", text = TimestampLabel("none") } }
for _, key in ipairs({ "TIMESTAMP_FORMAT_HHMM", "TIMESTAMP_FORMAT_HHMMSS", "TIMESTAMP_FORMAT_HHMM_AMPM",
                       "TIMESTAMP_FORMAT_HHMMSS_AMPM", "TIMESTAMP_FORMAT_HHMM_24HR",
                       "TIMESTAMP_FORMAT_HHMMSS_24HR" }) do
    local fmt = _G[key]
    if type(fmt) == "string" and fmt ~= "" then
        TIMESTAMP_OPTIONS[#TIMESTAMP_OPTIONS + 1] = { value = fmt, text = TimestampLabel(fmt) }
    end
end

AO.FEATURED_CATEGORIES = {
    {
        key   = "camera",
        title = "Camera",
        controls = {
            {
                type    = "slider",
                cvar    = "cameraDistanceMaxZoomFactor",
                label   = "Max Camera Distance",
                tooltip = "How far the camera can zoom out. Higher values let you see more of the battlefield.",
                min     = 1.0, max = 2.6, step = 0.1, decimals = 1,
            },
            {
                type    = "checkbox",
                cvar    = "cameraWaterCollision",
                label   = "Camera Collides with Water",
                tooltip = "When enabled, the camera treats water surfaces as solid and won't clip below them.",
            },
            {
                type    = "checkbox",
                cvar    = "cameraReduceUnexpectedMovement",
                label   = "Reduce Unexpected Movement",
                tooltip = "Dampens abrupt camera swings caused by terrain transitions or tight spaces.",
            },
        },
    },
    {
        key   = "nameplates",
        title = "Nameplates",
        controls = {
            {
                type    = "slider",
                cvar    = "nameplateMaxDistance",
                label   = "Render Distance",
                tooltip = "Maximum distance (in yards) at which nameplates are visible.",
                min     = 10, max = 100, step = 5, decimals = 0,
            },
            {
                type    = "slider",
                cvar    = "nameplateMinScale",
                label   = "Min Scale (at distance)",
                tooltip = "How small nameplates shrink at maximum range.",
                min     = 0.3, max = 1.0, step = 0.05, decimals = 2,
            },
            {
                type    = "slider",
                cvar    = "nameplateMaxScale",
                label   = "Max Scale (at close range)",
                tooltip = "How large nameplates grow when you are close to the unit.",
                min     = 0.5, max = 2.0, step = 0.05, decimals = 2,
            },
            {
                type    = "slider",
                cvar    = "nameplateSelectedScale",
                label   = "Selected Target Scale",
                tooltip = "Scale multiplier for the nameplate of your current target.",
                min     = 0.8, max = 2.0, step = 0.05, decimals = 2,
            },
            {
                type    = "slider",
                cvar    = "nameplateOccludedAlphaMult",
                label   = "Occluded Opacity",
                tooltip = "Opacity of nameplates hidden behind walls or terrain. 0 = fully invisible, 1 = fully opaque.",
                min     = 0.0, max = 1.0, step = 0.05, decimals = 2,
            },
            -- nameplateMotion, nameplateOverlapH/V, nameplateOtherTopInset,
            -- nameplateOtherBottomInset were removed in Midnight. Stacking
            -- is now per-unit-type (Enemy/Friendly) in Options → Nameplates.
        },
    },
    {
        key   = "combattext",
        title = "Combat Text",
        controls = {
            -- One row: the master checkbox, with the dropdown of the per-type CVars Blizzard_CombatText
            -- reads for its own scrolling text beside it (Shared/CombatTextConstants.lua:29-66 and the
            -- CombatTextCachableCVars list, :109-124). None of them is in Blizzard's Options. Rows grey
            -- out while the master is off; a CVar this client does not have is left out. Owner,
            -- 2026-11-01: no separate "Combat Text Shows" row, the dropdown sits next to the master.
            -- ⚠ The two number checkboxes below are NOT part of this: Blizzard_CombatText never reads
            -- them (no reference anywhere in Blizzard's Lua); they are engine CVars of their own.
            {
                type     = "multiselect",
                cvar     = "enableFloatingCombatText",
                label    = "Enable Floating Combat Text",
                tooltip  = "Scrolling text over your character. The list beside it picks what it shows.",
                options  = {
                    { cvar = "floatingCombatTextDodgeParryMiss_v2",      text = "Dodge, Parry & Miss" },
                    { cvar = "floatingCombatTextDamageReduction_v2",     text = "Resist, Block & Absorb" },
                    { cvar = "floatingCombatTextAuras_v2",               text = "Auras Gained & Lost" },
                    { cvar = "floatingCombatTextReactives_v2",           text = "Abilities Ready to Use" },
                    { cvar = "floatingCombatTextLowManaHealth_v2",       text = "Low Health & Mana" },
                    { cvar = "floatingCombatTextEnergyGains_v2",         text = "Power Gains" },
                    { cvar = "floatingCombatTextPeriodicEnergyGains_v2", text = "Power Gains Over Time" },
                    { cvar = "floatingCombatTextComboPoints_v2",         text = "Combo Points" },
                    { cvar = "floatingCombatTextCombatState_v2",         text = "Entering & Leaving Combat" },
                    { cvar = "floatingCombatTextRepChanges_v2",          text = "Reputation Changes" },
                    { cvar = "floatingCombatTextHonorGains_v2",          text = "Honor Gains" },
                    { cvar = "floatingCombatTextFriendlyHealers_v2",     text = "Names of Friendly Healers" },
                },
            },
            -- _v2 names: owner's All CVars search, 2026-11-01, found only floatingCombatTextCombatDamage_v2
            -- and ..._CombatHealing_v2. The old names (used until v1.46.4) do not exist in Midnight, so
            -- these two checkboxes did nothing: unticked, the numbers still showed.
            {
                type    = "checkbox",
                cvar    = "floatingCombatTextCombatDamage_v2",
                label   = "Show Damage Numbers",
                tooltip = "Display outgoing damage as floating text on targets.",
            },
            {
                type    = "checkbox",
                cvar    = "floatingCombatTextCombatHealing_v2",
                label   = "Show Healing Numbers",
                tooltip = "Display outgoing healing as floating text on targets.",
            },
            -- WorldTextScale and floatingCombatTextFloatMode were removed
            -- in Midnight. Combat text scale and float direction are no
            -- longer exposed as CVars.
        },
    },
    {
        key   = "actionbars",
        title = "Action Bars",
        controls = {
            {
                type    = "checkbox",
                cvar    = "ActionButtonUseKeyDown",
                label   = "Cast on Key Down",
                tooltip = "When enabled, abilities fire on key press. When disabled, they fire on key release.",
            },
            {
                type    = "checkbox",
                cvar    = "lockActionBars",
                label   = "Lock Action Bars",
                tooltip = "Prevents dragging spells off your action bars accidentally.",
            },
            {
                type    = "checkbox",
                cvar    = "alwaysShowActionBars",
                label   = "Always Show Action Bars",
                tooltip = "Keeps all enabled action bars visible even when empty.",
            },
            {
                type    = "checkbox",
                cvar    = "countdownForCooldowns",
                label   = "Show Cooldown Numbers",
                tooltip = "Displays remaining seconds on ability cooldown swipes.",
            },
        },
    },
    {
        key   = "targeting",
        title = "Targeting & Mouse",
        controls = {
            {
                type    = "checkbox",
                cvar    = "deselectOnClick",
                label   = "Deselect on Terrain Click",
                tooltip = "Clears your current target when you click on empty terrain.",
            },
            {
                type    = "checkbox",
                cvar    = "autoLootDefault",
                label   = "Auto-Loot",
                tooltip = "Automatically pick up all loot when opening a corpse.",
            },
            {
                type    = "checkbox",
                cvar    = "lootUnderMouse",
                label   = "Loot Window at Cursor",
                tooltip = "Positions the loot window at your mouse cursor instead of center-screen.",
            },
            {
                type    = "dropdown",
                cvar    = "SoftTargetEnemy",
                label   = "Soft Target Enemy",
                tooltip = "Who gets automatic enemy targeting assistance: controller players, keyboard and "
                       .. "mouse players, or both.",
                options = SOFT_TARGET_OPTIONS,
            },
            {
                type    = "dropdown",
                cvar    = "SoftTargetFriend",
                label   = "Soft Target Friendly",
                tooltip = "Who gets automatic friendly targeting assistance: controller players, keyboard and "
                       .. "mouse players, or both.",
                options = SOFT_TARGET_OPTIONS,
            },
            {
                type    = "dropdown",
                cvar    = "SoftTargetInteract",
                label   = "Soft Target Interact",
                tooltip = "Who gets automatic NPC/object interaction targeting: controller players, keyboard and "
                       .. "mouse players, or both.",
                options = SOFT_TARGET_OPTIONS,
            },
        },
    },
    {
        key   = "tooltipsui",
        title = "Tooltips & UI",
        controls = {
            {
                type    = "checkbox",
                cvar    = "UberTooltips",
                label   = "Enhanced Tooltips",
                tooltip = "Show extended information in item and spell tooltips.",
            },
            {
                type    = "checkbox",
                cvar    = "showTargetOfTarget",
                label   = "Show Target of Target",
                tooltip = "Display who your current target is targeting.",
            },
            {
                type    = "checkbox",
                cvar    = "showToastWindow",
                label   = "Show Toast Notifications",
                tooltip = "Display pop-up toast notifications for social events, achievements, etc.",
            },
            -- Find Yourself Mode (findYourselfMode) and Character Outline (OutlineEngineMode) were
            -- removed in v1.35.9 (audit O5): owner-tested 2026-10-30, neither did anything. Blizzard
            -- drives both through other CVars and already shows them in Options: Combat -> Self
            -- Highlight (findYourselfModeCircle/Outline/Icon, CombatOverrides.lua:3-48) and
            -- Interface -> Object/NPC Outline ("Outline", Interface.lua:43-55). Both names stay
            -- searchable on All CVars. Do not re-add them here.
            {
                type    = "checkbox",
                cvar    = "showTutorials",
                label   = "Show Tutorials",
                tooltip = "Display tutorial pop-ups and hints.",
            },
            -- HelpTip:AreHelpTipsEnabled reads hideHelptips (Blizzard_SharedXML/HelpTip.lua:162);
            -- Show Tutorials above drives only the tutorial manager. Not in Blizzard's Options.
            -- ⚠ The game does NOT create hideHelptips (owner's All CVars search, 2026-11-01: nothing),
            -- so `register` makes AO create it (Core.lua AO:RegisterAddOnCVars); until then the
            -- untick was dropped and the box came back ticked.
            {
                type    = "checkbox",
                cvar    = "hideHelptips",
                register = "0",
                invert  = true,
                restart = true,   -- owner-tested 2026-11-01: applies only after a /reload
                label   = "Show Help Tips",
                tooltip = "Show the yellow help boxes that point at new buttons and features.",
            },
        },
    },
    {
        key   = "chat",
        title = "Chat",
        controls = {
            {
                type    = "checkbox",
                cvar    = "chatBubbles",
                label   = "Show Chat Bubbles",
                tooltip = "Display speech bubbles above characters' heads.",
            },
            {
                type    = "checkbox",
                cvar    = "chatBubblesParty",
                label   = "Show Party Chat Bubbles",
                tooltip = "Display speech bubbles for party member messages.",
            },
            {
                type    = "checkbox",
                cvar    = "profanityFilter",
                label   = "Profanity Filter",
                tooltip = "Censor profanity in chat messages.",
            },
            {
                type    = "checkbox",
                cvar    = "removeChatDelay",
                label   = "Remove Chat Delay",
                tooltip = "Removes the new-account chat throttle that prevents sending messages too quickly.",
            },
            {
                type    = "dropdown",
                cvar    = "showTimestamps",
                label   = "Chat Timestamps",
                tooltip = "Show a timestamp next to each chat message.",
                options = TIMESTAMP_OPTIONS,
                -- A format not in the list (set by another addon or by hand) is shown as an
                -- example time too, not as its raw codes.
                valueText = TimestampLabel,
            },
        },
    },
    {
        key   = "graphics",
        title = "Graphics",
        controls = {
            {
                type    = "checkbox",
                cvar    = "RAIDsettingsEnabled",
                label   = "Use Raid Graphics Settings",
                tooltip = "Automatically switches to lower graphics settings in raids and battlegrounds.",
            },
            {
                type    = "checkbox",
                cvar    = "ffxGlow",
                label   = "Full-Screen Glow Effect",
                tooltip = "Enables the bloom/glow post-processing filter.",
                restart = true,
            },
            {
                type    = "checkbox",
                cvar    = "ffxDeath",
                label   = "Full-Screen Death Effect",
                tooltip = "Shows the desaturation screen effect when your character dies.",
                restart = true,
            },
            {
                type    = "checkbox",
                cvar    = "ffxNether",
                label   = "Full-Screen Nether Effect",
                tooltip = "Shows the nether warp visual effect in Outland and similar zones.",
                restart = true,
            },
            -- On/off, not Off/Low/High: owner-tested 2026-10-31, Off turns the rays off but Low and
            -- High look the same. A "2" saved by the old dropdown still shows as on (anyNonZero).
            {
                type    = "checkbox",
                cvar    = "sunShafts",
                label   = "Sun Shafts",
                tooltip = "Shows rays of sunlight (god rays).",
                restart = true,
                anyNonZero = true,
            },
            -- Owner-tested 2026-11-01 at 100% render scale: with this at 0, moving Options ->
            -- Graphics -> Resample Sharpness changed nothing; at 1 the picture sharpened. Applies
            -- without a reload. Blizzard has only the slider (Graphics.lua:1414-1436).
            {
                type    = "checkbox",
                cvar    = "ResampleAlwaysSharpen",
                label   = "Sharpen at Full Resolution",
                tooltip = "Lets Options > Graphics > Resample Sharpness sharpen the picture when Render "
                       .. "Scale is 100%. Without it, the slider does nothing at 100%.",
            },
        },
    },
    {
        key   = "accessibility",
        title = "Accessibility",
        controls = {
            -- In 12.1 colorblindMode is on/off and the filter is a separate CVar,
            -- colorblindSimulator 0-3 (Blizzard_SettingsDefinitions_Frame/Colorblind.lua:7-20).
            -- Until v1.17.13 the filter names were written into colorblindMode, which only
            -- switched the mode on (audit O1). Labels are Blizzard's own strings.
            {
                type    = "checkbox",
                cvar    = "colorblindMode",
                label   = "Colorblind Mode",
                -- Blizzard's own tooltip text for this checkbox (Colorblind.lua:7).
                tooltip = OPTION_TOOLTIP_USE_COLORBLIND_MODE or "Turns on WoW's colorblind mode.",
            },
            {
                type    = "dropdown",
                cvar    = "colorblindSimulator",
                label   = "Colorblind Filter",
                tooltip = "Applies a color correction filter for a type of color vision deficiency.",
                options = {
                    { value = "0", text = COLORBLIND_OPTION_NONE         or "None" },
                    { value = "1", text = COLORBLIND_OPTION_PROTANOPIA   or "Protanopia" },
                    { value = "2", text = COLORBLIND_OPTION_DEUTERANOPIA or "Deuteranopia" },
                    { value = "3", text = COLORBLIND_OPTION_TRITANOPIA   or "Tritanopia" },
                },
            },
            {
                type    = "checkbox",
                cvar    = "reducedMotion",
                label   = "Reduce Motion",
                tooltip = "Reduces or disables non-essential UI animations for comfort and accessibility.",
            },
            {
                type    = "checkbox",
                cvar    = "screenEdgeFlash",
                label   = "Screen Edge Flash on Damage",
                tooltip = "Flashes red at the screen edges when you take damage.",
            },
        },
    },
    -- UI Replacements (owner's design, 2026-11-14): put back what a UI suite changed, only when the player asks.
    -- One button per suite, Blizzard's button-row style for an action (CreateSettingsButtonInitializer,
    -- Blizzard_SettingsDefinitions_Frame/AdvancedOptions.lua:333-342). The confirm and the suites: Browser.lua
    -- AO.SUITES / AO:AskSuiteReset.
    {
        key   = "uireplacements",
        title = "UI Replacements",
        controls = {
            {
                type       = "button",
                suite      = "elvui",
                label      = "ElvUI",
                buttonText = "Reset Changes",
                tooltip    = "Puts the settings ElvUI changes back to Blizzard's defaults, for when you have stopped "
                          .. "using it. Asks first, and Review lists them so you can keep any.",
            },
            {
                type       = "button",
                suite      = "ellesmere",
                label      = "EllesmereUI",
                buttonText = "Reset Changes",
                tooltip    = "Puts the settings EllesmereUI changes back to Blizzard's defaults, for when you have "
                          .. "stopped using it. Asks first, and Review lists them so you can keep any.",
            },
            {
                type       = "button",
                suite      = "daylight",
                label      = "DaylightUI",
                buttonText = "Reset Changes",
                tooltip    = "Puts the settings DaylightUI changes back to Blizzard's defaults, for when you have "
                          .. "stopped using it. Asks first, and Review lists them so you can keep any.",
            },
        },
    },
}

----------------------------------------------------------------
--  Layout constants
----------------------------------------------------------------
local HEADER_H    = 30         -- Blizzard's section bar: its Button is 30 high (audit O2)
local SECTION_GAP = 14         -- extra gap between categories
local GAP         = 4          -- gap between controls; added to AO.CONTROL_HEIGHTS in extents
local PAD_X       = 8
-- A slider's label sits at the top of its row, so a slider straight under a section bar touched it
-- (owner, 2026-10-30: Max Camera Distance, Render Distance). That first slider is pushed down this
-- far; checkboxes and dropdowns are centred in their rows and need none.
local FIRST_SLIDER_DROP = 6
-- A slider's own row leaves room under its bar for the reset button, so a checkbox or dropdown
-- after a slider sat further off than rows do elsewhere (owner, 2026-10-30: Max Camera Distance ->
-- Camera Collides with Water). That slider row is this much shorter. Sliders after sliders keep it.
local SLIDER_THEN_OTHER_TIGHTEN = 10
-- Room above the first section bar, so Camera does not touch the top of the panel (owner, 2026-10-30).
local TOP_GAP = 10

----------------------------------------------------------------
--  Renderer — builds the Featured tab content inside a native
--  Blizzard WowScrollBoxList + MinimalScrollBar.
--
--  The content is modeled as a flat list:
--    { type="header",  catIdx=N }
--    { type="control", catIdx=N, ctrlIdx=M, cfg={...} }
--    { type="gap" }                                      -- between categories
--
--  Controls are created once by the factory functions and cached.
--  The initializer reparents them into the ScrollBox pool frame.
----------------------------------------------------------------

-- Caches — controls and headers persist across relayouts
local headerCache  = {}    -- [catIdx] = { btn=, arrowDown=, arrowRight=, text=, div= }
local controlCache = {}    -- ["catIdx-ctrlIdx"] = control frame

-- One-shot dedupe for the unknown-control-type warning: the initializer runs on
-- every layout pass, and an uncached control would otherwise reprint each time.
local warnedControls = {}  -- ["catIdx-ctrlIdx"] = true once warned

-- buttonBar: the window, whose ButtonFrameTemplate bottom bar holds Collapse All (Settings.lua).
function AO:BuildFeaturedContent(parent, buttonBar)
    -- ── ScrollBox + MinimalScrollBar ────────────────────────
    local SB_INSET = AO.SB_INSET   -- shared with Browser tab for visual alignment

    -- ⚠ A NATIVE ScrollFrame, not a ScrollBox (audit 2026-12-11 A1, landmine 216, owner-measured on AH Upgrades):
    -- the controller scrolls a ScrollBox by running the ScrollBox's own Lua on state our code wrote, and Blizzard's
    -- controller code then refuses ("Interface action failed", forever SmartNavigation.lua:1087-1171, :74-88). A
    -- ScrollFrame is scrolled with the client's own methods (:1100-1109). Every row of this tab is a cached control
    -- (about 45), so they are simply stacked in the scroll child at their heights -- no pool frames.
    local scrollBox = CreateFrame("ScrollFrame", nil, parent)
    scrollBox:SetPoint("TOPLEFT",     parent, "TOPLEFT",      0, 0)
    scrollBox:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -SB_INSET, 0)
    local content = CreateFrame("Frame", nil, scrollBox)
    content:SetSize(1, 1)
    scrollBox:SetScrollChild(content)
    scrollBox:SetScript("OnSizeChanged", function(_, w) if w and w > 0 then content:SetWidth(w) end end)

    local scrollBar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT",    scrollBox, "TOPRIGHT",    4, 0)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 4, 0)

    -- ── Build the flat data list ────────────────────────────
    local function BuildDataList()
        local list = { { type = "gap", height = TOP_GAP } }
        for catIdx, cat in ipairs(self.FEATURED_CATEGORIES) do
            list[#list + 1] = { type = "header", catIdx = catIdx }
            if not self:IsCollapsed(cat.key) then
                -- A setting this client does not have is left out (WoW Forever has no alwaysShowActionBars,
                -- reducedMotion or removeChatDelay: owner's /vui forever probe, 2026-11-04). A dropdown
                -- with no master CVar of its own keeps the check per option (Controls.lua).
                local shown = {}
                for ctrlIdx, cfg in ipairs(cat.controls) do
                    if not cfg.cvar or self:GetCVarInfo(cfg.cvar) ~= nil then
                        shown[#shown + 1] = { idx = ctrlIdx, cfg = cfg }
                    end
                end
                for i, s in ipairs(shown) do
                    local cfg, ctrlIdx = s.cfg, s.idx
                    local nextCfg = shown[i + 1] and shown[i + 1].cfg
                    list[#list + 1] = {
                        type     = "control",
                        catIdx   = catIdx,
                        ctrlIdx  = ctrlIdx,
                        dropBelowHeader = (i == 1 and cfg.type == "slider") and FIRST_SLIDER_DROP or 0,
                        tighten  = (cfg.type == "slider" and nextCfg and nextCfg.type ~= "slider")
                                   and SLIDER_THEN_OTHER_TIGHTEN or 0,
                        cfg      = cfg,
                    }
                end
            end
            list[#list + 1] = { type = "gap" }
        end
        return list
    end

    -- ── Expand All / Collapse All (owner's request, 2026-10-30) ──
    -- In the window's bottom button bar, bottom RIGHT (owner, 2026-10-30), at ButtonFrameTemplate's
    -- own corner offset (MagicButton_OnLoad's -6,4, SharedUIPanelTemplates.lua:36-39) -- the same
    -- spot as the All CVars tab's Reset buttons. Parented to this tab, so it shows with it only.
    -- While any category is open it folds them all; once every one is folded it opens them all.
    local allBtn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    allBtn:SetSize(120, 22)
    allBtn:SetPoint("BOTTOMRIGHT", buttonBar or parent, "BOTTOMRIGHT", -6, 4)
    local function AnyOpen()
        for _, cat in ipairs(self.FEATURED_CATEGORIES) do
            if not self:IsCollapsed(cat.key) then return true end
        end
        return false
    end
    local function UpdateAllButton()
        allBtn:SetText(AnyOpen() and "Collapse All" or "Expand All")
    end

    -- ── Reload UI (owner's request, 2026-11-01) ──
    -- Hidden until a setting marked with the orange "!" is changed on this tab, then shown left of
    -- Collapse All until the reload. Blizzard's own "Reload UI" text (RELOADUI) and button, sized
    -- as Lib's Options-panel Reload button; one pixel apart, as MagicButton_OnLoad spaces bottom-bar
    -- buttons (SharedUIPanelTemplates.lua:25-29).
    local reloadBtn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    reloadBtn:SetText(RELOADUI or "Reload UI")
    local okW, textW = pcall(reloadBtn.GetTextWidth, reloadBtn)
    reloadBtn:SetSize(math.max(100, ((okW and tonumber(textW)) or 0) + 24), 22)
    reloadBtn:SetPoint("RIGHT", allBtn, "LEFT", -1, 0)
    reloadBtn:SetScript("OnClick", ReloadUI)
    reloadBtn:Hide()
    AO.reloadButton = reloadBtn
    function AO:ReloadNeeded() reloadBtn:Show() end

    -- ── Refresh: lay the rows out again ─────────────────────
    -- Forward-declared: the header click and Expand All call it, and Layout (below) builds the headers.
    local Layout
    local function Refresh()
        UpdateAllButton()
        Layout()
    end

    allBtn:SetScript("OnClick", function()
        local fold = AnyOpen()
        for _, cat in ipairs(self.FEATURED_CATEGORIES) do self:SetCollapsed(cat.key, fold) end
        Refresh()
    end)

    -- ── Refresh values only — no relayout ────────────────────
    --  The factories in Controls.lua read their CVar exactly once, at creation,
    --  and the element initializer below only reparents cached controls. Without
    --  this pass a control keeps displaying whatever the value was the first time
    --  the panel was built, which is wrong (and writes the wrong value on the next
    --  click) because many of these CVars are also editable from Blizzard's own
    --  Options panel and from the Browser tab.
    --
    --  Values only, deliberately: rebuilding the DataProvider here would reset the
    --  scroll position every time the tab is shown.
    --
    --  Skipped in combat so a combat-deferred write (see AO:SetCVar) keeps showing
    --  the pending value instead of snapping back to the not-yet-updated CVar.
    local function RefreshValues()
        if InCombatLockdown() then return end
        for _, ctrl in pairs(controlCache) do
            if ctrl.Refresh then ctrl.Refresh() end
        end
    end
    -- After a UI Replacements reset (ElvUIChanges.lua / EllesmereUIChanges.lua): the rows it touched follow.
    function AO:RefreshFeaturedValues() RefreshValues() end

    -- ── Layout ──────────────────────────────────────────────
    -- Row heights: unchanged from the ScrollBox's extent calculator (v1.6.26: AO.CONTROL_HEIGHTS is the one
    -- definition of control heights).
    local function Extent(elementData)
        if elementData.type == "header" then return HEADER_H end
        if elementData.type == "gap"    then return elementData.height or SECTION_GAP end
        return (AO.CONTROL_HEIGHTS[elementData.cfg.type] or AO.CONTROL_HEIGHTS.checkbox) + GAP
            + (elementData.dropBelowHeader or 0) - (elementData.tighten or 0)
    end

    local function Place(f, y)
        f:SetParent(content)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT",  content, "TOPLEFT",  PAD_X, -y)
        f:SetPoint("TOPRIGHT", content, "TOPRIGHT", -PAD_X, -y)
        f:Show()
    end

    Layout = function()
        -- Everything cached starts hidden; what this pass lists is shown at its place. A folded category's
        -- controls stay hidden, the rest move up.
        for _, h in pairs(headerCache) do h.btn:Hide() end
        for _, c in pairs(controlCache) do c:Hide() end
        local w = scrollBox:GetWidth()
        if w and w > 0 then content:SetWidth(w) end
        local y = 0
        for _, elementData in ipairs(BuildDataList()) do
            if elementData.type == "header" then
                local catIdx = elementData.catIdx
                local cat    = self.FEATURED_CATEGORIES[catIdx]
                if not headerCache[catIdx] then
                    local h = {}
                    local okT, sec = pcall(CreateFrame, "EventFrame", nil, content, "SettingsExpandableSectionTemplate")
                    if okT and sec and sec.Button then
                        h.btn, h.clicker, h.right = sec, sec.Button, sec.Button.Right
                        if sec.Button.Text then sec.Button.Text:SetText(cat.title) end
                    else
                        h.btn = CreateFrame("Button", nil, content)
                        h.btn:SetHeight(20)
                        h.clicker = h.btn
                        local text = h.btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
                        text:SetPoint("LEFT", h.btn, "LEFT", 4, 0)
                        text:SetText(cat.title)
                    end

                    h.clicker:SetScript("OnClick", function()
                        self:ToggleCollapsed(cat.key)
                        Refresh()
                    end)

                    headerCache[catIdx] = h
                    if AO.NavAnchor then AO.NavAnchor(h.clicker, h.btn) end   -- measured like the rows (Controls.lua)
                    VUI.AnnounceFrame("AdvancedOptions.FeaturedHeader", h.btn)
                end
                local h = headerCache[catIdx]
                Place(h.btn, y)
                if h.right then
                    h.right:SetAtlas(self:IsCollapsed(cat.key) and "Options_ListExpand_Right"
                        or "Options_ListExpand_Right_Expanded", true)
                end
            elseif elementData.type == "control" then
                local key = elementData.catIdx .. "-" .. elementData.ctrlIdx
                local cfg = elementData.cfg
                if not controlCache[key] then
                    -- Pass the real container as the factory parent. The factories only
                    -- read parent:GetWidth() (and fall back to 400 when it is zero), and
                    -- the reparent+anchor block below overrides the row's width outright,
                    -- so the throwaway sizing frame this used to create per control was
                    -- computing a value that was immediately discarded — while orphaning
                    -- one permanent frame each, since WoW frames cannot be destroyed.
                    -- The control is only a child of `parent` until the reparent below.
                    local ctrl
                    if cfg.type == "checkbox" then
                        ctrl = self:CreateCheckbox(content, cfg)
                    elseif cfg.type == "slider" then
                        ctrl = self:CreateSlider(content, cfg)
                    elseif cfg.type == "dropdown" then
                        ctrl = self:CreateDropdown(content, cfg)
                    elseif cfg.type == "multiselect" then
                        ctrl = self:CreateMultiSelect(content, cfg)
                    elseif cfg.type == "button" then
                        ctrl = self:CreateButtonRow(content, cfg)
                    end
                    if ctrl then
                        controlCache[key] = ctrl
                    elseif not warnedControls[key] then
                        -- Unrecognised cfg.type: nothing gets cached, so this branch runs
                        -- again on every layout pass while the row renders empty. Say it
                        -- once rather than failing silently.
                        warnedControls[key] = true
                        VUI.Print("Advanced Options",
                            "unknown control type '" .. tostring(cfg.type)
                            .. "' for " .. tostring(cfg.cvar) .. " — row left empty.")
                    end
                end
                local ctrl = controlCache[key]
                if ctrl then Place(ctrl, y + (elementData.dropBelowHeader or 0)) end
            end
            y = y + Extent(elementData)
        end
        content:SetHeight(math.max(1, y))
        -- Folding shrinks the list: keep the place, but never past the new end (the ScrollBox did this itself).
        local range = scrollBox:GetVerticalScrollRange() or 0
        if (scrollBox:GetVerticalScroll() or 0) > range then scrollBox:SetVerticalScroll(range) end
    end

    AO._featuredTest = { list = BuildDataList, extent = Extent, headers = headerCache, controls = controlCache,
                         content = content }   -- for ao_featured_test

    -- ── Wire ScrollFrame + ScrollBar (Blizzard's way for a ScrollFrame, also the mouse wheel) ──
    ScrollUtil.InitScrollFrameWithScrollBar(scrollBox, scrollBar)
    if scrollBox.SetPanExtent then scrollBox:SetPanExtent(AO.CONTROL_HEIGHTS.checkbox + GAP) end

    -- Re-read every control's CVar whenever the tab becomes visible.
    -- Mirrors Browser.lua's OnShow → FullRefresh wiring; fires on both window
    -- show and tab switch, because ActivateTab uses contFeatured:SetShown().
    parent:SetScript("OnShow", function()
        RefreshValues()
        -- The right stick scrolls this tab while the window has the controller (Lib VUI.PadScrollFrame).
        if VUI.PadScrollFrame then VUI.PadScrollFrame(AO.MainWindow, scrollBox, scrollBar) end
    end)

    -- Initial populate
    Refresh()

    return scrollBox
end
