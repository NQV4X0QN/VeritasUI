-- VeritasUI_QualityOfLife / QualityOfLife.lua
-- Functional enhancements: item levels, auto-repair, auto-sell, AFK screen.
-- Settings: Options → AddOns → VeritasUI → Quality of Life  |  /qol

local ADDON_NAME     = "VeritasUI_QualityOfLife"
local SETTINGS_LABEL = "Quality of Life"

----------------------------------------------------------------
--  Localize hot globals
----------------------------------------------------------------
local _G               = _G
local ipairs, pairs    = ipairs, pairs
local pcall, type      = pcall, type
local format           = string.format
local math_min         = math.min
local CreateFrame      = CreateFrame
local C_Timer          = C_Timer
local C_Container      = C_Container
local C_Item           = C_Item
local C_Map            = C_Map
local GetCoinTextureString = GetCoinTextureString
local C_Navigation  = C_Navigation
local C_SuperTrack  = C_SuperTrack
-- Midnight moved IsAddOnLoaded under C_AddOns; shim to the modern path with a
-- legacy-global fallback (mirrors VeritasUI_AuctionHouse/UI/SellStrip.lua). Used
-- by the /way conflict check at PLAYER_LOGIN. Without the shim, a future
-- build that drops the global would make the check silently conclude "the other
-- AddOn is absent" and re-register /way, re-creating the slash-command clash the
-- v1.6.28 detection exists to prevent.
local IsAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded

----------------------------------------------------------------
--  Chat money output
----------------------------------------------------------------
-- Coins() is the single funnel for every money string this file prints (Auto Sell Junk
-- and Auto Repair), so the coin-rendering decision lives in exactly one place.
--
-- Renders through Blizzard's own GetMoneyString. It emits each denomination as
-- GOLD/SILVER/COPPER_AMOUNT_TEXTURE:format(n, 0, 0) -> "|T...:0:0|t" (sourced:
-- Blizzard_SharedXML/FormattingUtil.lua), and in a texture escape sequence height 0
-- AND width 0 means "size = the font's text height" (sourced: warcraft.wiki.gg, UI
-- escape sequences). So the coin is sized by the same mechanism Blizzard's own
-- "You gained:" money line uses -- we are not imitating it, we call it.
--
-- ⚠ WHY THIS AND NOT A HARDCODED SIZE -- both work TODAY; this one keeps working.
--   The alternative is GetCoinTextureString(copper, 12), whose second argument is an
--   absolute icon height in pixels (default 14, sourced: CurrencyInfoDocumentation.lua,
--   fontHeight Default = 14). At the default 14 our coins render one notch LARGER than
--   Blizzard's; an explicit 12 matches. And a fixed 12 does NOT break when the chat
--   font changes, because WoW's chat font-size setting scales the whole chat frame as
--   a unit rather than just the glyphs (owner-measured at chat font 14/16/18).
--
--   So the fixed size is not broken -- it is just OURS. It re-derives a number that
--   Blizzard already computes, which means any future change Blizzard makes to coin
--   sizing or coin art silently desyncs us until someone notices and re-tunes 12 by
--   eye. Calling GetMoneyString inherits that change for free. That is the whole
--   argument, and it is the project's "use Blizzard's own mechanism" rule applied
--   literally. Secondary benefit, sourced: GetMoneyString handles colorblind mode
--   explicitly (swaps coins for GOLD/SILVER/COPPER_AMOUNT_SYMBOL when colorblindMode
--   is set); GetCoinTextureString's behaviour in that mode is unmeasured.
--
-- Owner-confirmed in game, all three separately:
--   * GetMoneyString(n) printed beside GetCoinTextureString(n, 12) was pixel-identical
--     in BOTH coin art and size, and both matched Blizzard's "You gained:" line.
--   * That identity held across chat font 14, 16 and 18.
--   * This GetMoneyString build was run in game and renders correctly.
--
-- Keeps the OLD/legacy coin art either way, which is the correct match for CHAT --
-- Blizzard still uses it there. The modern |A:coin-*|a atlas art belongs to UI panels
-- only; see the AuctionHouse CraftingOrder note and the AutoSell landmine.
local COIN_SIZE_FALLBACK = 12

local function Coins(copper)
    -- Resolved per call rather than localized at file top: load order is not guaranteed
    -- to have Blizzard_SharedXML's globals in place when this file runs, and a nil
    -- captured at load time would silently pin us to the fallback for the whole session.
    -- This fires a handful of times per session, so the lookup costs nothing.
    local MoneyString = _G.GetMoneyString
    if MoneyString then return MoneyString(copper) end
    -- Fallback only. 12 (not the API default 14) is the owner-confirmed match.
    return GetCoinTextureString(copper, COIN_SIZE_FALLBACK)
end

local VUI = _G.VeritasUI
if not VUI then
    print(RED_FONT_COLOR:WrapTextInColorCode("[VeritasUI] Lib failed to load — " .. ADDON_NAME .. " disabled."))
    return
end

----------------------------------------------------------------
--  Defaults & state
----------------------------------------------------------------
-- Saved settings, split by SCOPE. Authority: references/setting-scope-map.md in the skill
-- directory; enforced by scope_map_test and module_scope_test.
--
-- ⚠ ALL of these are shared across characters. That is the point of the refactor: the
-- Delve count's placement in particular was per-character purely as a side effect of the whole
-- module being per-character, so a value tuned and confirmed on one character never reached any
-- other -- and a later change to the shipped default could never reach a character that already
-- held the key. Making them universal removes that class of defect instead of patching it.
local UNIVERSAL = {
    autoSellJunk   = true,
    autoRepair     = true,
    showItemLevels = true,
    afkScreen      = false,   -- OFF since v1.74.0: it hides the whole interface when you go AFK
    -- Paints the Nemesis groups-remaining count on the Delve plaque icon that
    -- otherwise only reveals it on hover, and a checkmark once all groups are down.
    delveNemesisCount = true,
    -- Where the Delve count sits, as insets from the icon's BOTTOM-RIGHT CORNER: pixels
    -- IN from the right edge and UP from the bottom edge. Persisted and live-nudgeable via
    -- /qol delvenudge, because dialling a cosmetic pixel offset through screenshot
    -- round-trips is slow and imprecise -- the captures arrive at different crops and
    -- scales, so they cannot be measured against each other.
    --
    -- ⚠ THIRD ORIGIN THIS SETTING HAS USED. Replaces delveCountCenterY/X (from the icon's
    -- CENTRE), which replaced delveCountOffsetY (from its BOTTOM EDGE). All superseded keys
    -- are dropped at login rather than reinterpreted -- see DELVE_COUNT_INSET_X.
    -- 0/0 is owner-settled in game (2026-08-15, see DELVE_COUNT_INSET_X); NEGATIVE values
    -- push the digit outside the icon's corner.
    delveCountInsetX = 0,
    delveCountInsetY = 0,
    -- Horizontal inset used ONLY when the count reads 1, overriding delveCountInsetX. Live
    -- via /qol delveone. See DELVE_COUNT_INSET_X_BY_COUNT for why one glyph needs its own
    -- value even though the count is corner-anchored.
    delveCountInsetX1 = 0,
    -- Pixels the completion checkmark extends past the icon's bounds on each side.
    -- Negative insets it. Live via /qol delvecheck. 0 is owner-confirmed in game.
    delveCheckOutset = 0,
    -- Points added to Blizzard's number font for the count. Live via /qol delvesize.
    delveFontDelta = -3,
    -- TYPEFACE for the count. Live via /qol delveface. Two values, both SOURCED:
    --   "plaque"   — the widget's own Text face (Friz Quadrata). Formerly the default, chosen
    --                when the owner reported ARIALN looked "weird" next to the plaque
    --                (2026-08-05); the shipped default is now "blizzard".
    --   "blizzard" — StackCount's own face, i.e. what Blizzard draws its count in:
    --                NumberFontNormal -> NumberFont_Outline_Med -> Fonts\ARIALN.TTF.
    -- This key exists so the two can be compared in game without a release round trip.
    delveCountFace = "blizzard",
    -- OUTLINE weight for the count. Live via /qol delveoutline. WoW has no bold flag, so the
    -- outline IS the weight knob. "OUTLINE" is the shipped default and
    -- is what Blizzard's NumberFont_Outline_Med declares (outline="NORMAL"); "THICKOUTLINE" is
    -- the heavier option.
    -- Stored as the literal SetFont flag string so nothing has to map it.
    delveCountOutline = "OUTLINE",
    -- Moves the reputation bar to the faction most recently gained with. OFF by default, unlike
    -- the toggles above: it overrides a faction the player chose to watch, and the suite ships
    -- to other players who never asked for that.
    followReputationGains = false,
    -- ON by default since v1.37.0 (owner, 2026-10-31: "People download the addon because they want a
    -- change"). Still OFF: options that act for the player in a way that is hard to undo or that
    -- remove game content -- Track Latest Reputation above, Fill In DELETE, Skip Cinematics, Auto
    -- Accept / Turn In Quests, and Interface's Talking Head and Top Banners hides. Defaults only
    -- seed missing keys, so existing players keep what they have.
    -- ⚠ v1.74.0 (owner, from player feedback that things changing unasked is jarring): also OFF for new
    -- installs -- AFK Screen, every Quests and Dialogue option, Auto Unwrap Collections and Timestamp
    -- Every Message, and every Interface fade and hide.
    repBarRenownLevel = true,     -- "[18/20]" beside the name on the reputation bar (owner, 2026-10-30)
    greatVaultButton  = true,     -- Great Vault button by the minimap's mail icon (owner, 2026-10-30)
    trainerButton     = true,     -- WoW Forever: new class skills button by the minimap (Trainer.lua, owner 2026-11-05)
    trainerButtonAlways = false,  -- sub-option: button always shown, dimmed while nothing is learnable (2026-11-05)
    -- /way was always on and had no option until v1.34.4 (owner: a feature we mention must be one the
    -- player can see and switch). ON by default, unlike the options above, so nobody loses it.
    wayCommand        = true,
    mapNotesEnabled   = true,     -- /note and the notes' map pins; same reason, on by default (v1.34.4)
    mapNotesMinimap   = true,     -- sub-option: notes' icons on the minimap within its view (MapNotesUI.lua)
    untrackWorldQuestsOnUnfocus = false,  -- WorldQuestUntrack.lua (v1.51.0, owner's request); off since v1.74.0
    -- Automation.lua (v1.52.0, feature batch Phase 3): accepting a resurrection someone cast on you.
    -- A battle res (caster in combat) only with the sub-option, off by default.
    autoAcceptRes       = true,
    autoAcceptResCombat = false,
    autoUnwrapCollections = false,  -- Automation.lua (v1.52.0): new mounts, pets and toys unwrapped; off since v1.74.0
    -- Invites.lua (v1.81.0): Accept Group Invites From (friends, guild) and Decline From Strangers (duels, invites,
    -- joins, bnet, quests), [rowId] = true. TABLE-typed, each PAIRED with its derived <key>Mask. Default none: they act
    -- for you (v1.74.0 rule). acceptInvitesFrom replaces autoAcceptGuildInvites (v1.72.0; deleted at login).
    acceptInvitesFrom = {},
    declineStrangers  = {},
    -- AutoEquip.lua (v1.67.0, owner's request): off until turned on; then Poor and Common count, the rest opt-in.
    autoEquip = false,
    autoEquipPoor = true,
    autoEquipCommon = true,
    autoEquipUncommon = false,
    autoEquipRare = false,
    autoEquipEpic = false,
    autoEquipLegendary = false,
    -- UpgradeMarks.lua (owner's request, 2026-11-27, WoW Forever only): display only, so on by default.
    upgradeArrows = true,
    upgradeGainTooltip = true,
    -- LootSparkles.lua (owner's request, 2026-11-27): the game's own loot sparkle. Off unless the game shows it.
    lootSparkles = false,
    -- NameplateAuraTips.lua (owner's request, 2026-11-28, WoW Forever only): hover only, so on by default.
    nameplateAuraTips = true,
    -- Automation.lua (v1.52.0): OFF by default -- it uses up items in your bags. Warbound containers are
    -- kept for you unless the sub-option is turned off.
    autoOpenContainers = false,
    autoOpenContainersExcludeWarbound = true,
    journeysShortcuts = true,     -- Journeys.lua's card checkbox and bar clicks; same (v1.34.4)
    -- feature plan phase 2 (v1.28.0). OFF by default: they change how two of
    -- Blizzard's own confirmations behave.
    fillDeleteConfirm = false,   -- types DELETE into the delete-item confirmation
    skipCinematics    = false,   -- Escape skips a cinematic or movie without asking
    -- Phase 3 (v1.29.0): NPC shortcuts; Shift held pauses the first three. All OFF since v1.74.0
    -- (Pick Only Dialogue Option was on from v1.37.0).
    pickOnlyGossip    = false,   -- pick an NPC's only dialogue option
    autoAcceptQuest   = false,   -- take offered quests (separate from turn-in, owner's request)
    autoTurnInQuest   = false,   -- hand in completed quests
    -- v1.52.0: Quest Options dropdown (Automation.lua), [id] = true. TABLE-typed, PAIRED with npcOptionsMask
    -- (derived). Default none: the shortcuts behave as before.
    npcOptions        = {},
    npcHoldKey        = "shift", -- v1.80.0 Hold Key (Automation.lua): the key that pauses the NPC shortcuts
    -- v1.80.0 Junk Lists (JunkLists.lua): [itemID] = true. TABLE-typed. Never Sell keeps a grey; Always Sell sells an
    -- item as junk. Keep Unbound Grey Gear: grey gear that is not bound is kept (off: sold as before).
    junkNeverSell       = {},
    junkAlwaysSell      = {},
    junkKeepUnboundGear = false,
    trainAllButton    = true,    -- Train All button on the trainer window
    -- Phase 4 (v1.30.0): extra unit tooltip lines, independent; on since v1.37.0.
    tooltipTarget     = true,    -- "Target: <name>", green "You" when it is you
    tooltipMount      = true,    -- the mount a player rides, check or red X for owned
    tooltipClassNames = true,    -- a player's name line in their class colour (v1.37.0)
    tooltipFactionColors = true, -- a player's Horde / Alliance line in Blizzard's faction colour (v1.46.0)
    tooltipWrapParagon   = true, -- wrap the max-renown reputation tooltip's long line (v1.46.1, Blizzard bug)
    tooltipGuildRank     = true, -- a player's guild line names their rank (v1.72.0, owner's request)
    tooltipGuildmates    = true, -- your own guild's name in your guild chat colour (v1.72.0)
    socialTooltips       = true, -- Social.lua (v1.72.0): who is online on the Guild and Social buttons
    socialGuildNotes     = false, -- Social.lua (v1.72.0): sub-option, each member's public note in the guild list
    -- Phase 6 (v1.32.0): character sheet details, independent; on since v1.37.0.
    charEnchants      = true,    -- each slot's enchant beside it
    charDurability    = true,    -- each slot's durability %, below 100%
    charMythicRating  = true,    -- Mythic+ rating under the item level
    charDiminishingReturns = true,   -- CharacterStats.lua (v1.53.0): DR lines in stat tooltips
    charStatHighlight = true,    -- CharacterStats.lua (v1.53.0): hovered stat lights its gear
    -- charLabelClassColor retired v1.69.0 (owner): "Enchant:" / "Gem:" are always plain; deleted at login.
    -- Phase 5 (v1.31.0): Blizzard's timestamp on system/loot/money/... lines too. On since v1.37.0.
    chatItemTooltips = true,      -- Chat.lua (v1.54.0): link tooltips on hover
    chatClassColorNames = true,   -- Chat.lua (v1.54.0): group names in class colour in message text
    chatRememberLines = true,     -- Chat.lua (v1.55.0): last 100 lines per window, per character
    chatRememberTyped = true,     -- Chat.lua (v1.56.0, owner request): last 5 typed lines, per character
    chatCopyButton = true,        -- CopyChat.lua (v1.57.0, owner request): copy button by the chat window
    -- Chat.lua (owner request): [G] for [Guild], [2] for [2. Trade]. Off by default: it changes how chat looks
    -- (v1.74.0 rule, as Timestamp Every Message).
    chatShortChannels = false,
    chatArrowKeys = true,         -- Chat.lua (v1.82.0): arrow keys move the chat box cursor without Alt
    chatNeverFade = false,        -- Chat.lua (v1.82.0): chat lines never fade (owner: off by default)
    whisperSound = "default",     -- Chat.lua (v1.54.0): "default" = Blizzard's own, untouched
    timestampAllMessages = false,   -- off since v1.74.0
    -- The icon the next /note starts with: the last one chosen from a note's menu.
    mapNoteIcon = "Waypoint-MapPin-Untracked",
}
-- RETIRED keys (audit Q1, v1.17.9): the world-map coordinate readout was removed in favour of
-- Blizzard's own. They are no longer defaults -- nothing seeds them -- but they stay in the
-- MIGRATION list so a value still sitting in a pre-scope per-character slot is promoted to the
-- account root first, where RetireWorldMapCoords reads it and hands the player Blizzard's
-- option. Remove them from here only together with RetireWorldMapCoords.
-- showMinimapCoords joined them in v1.17.19 (WoW 12.1.5 ships its own minimap readout), read
-- once by RetireMinimapCoords on the same terms.
local RETIRED_UNIVERSAL = { showMapCoords = true, mapCoordsPos = true, showMinimapCoords = true }

-- The migration list is UNIVERSAL plus the retired keys, BUILT from them rather than restated, so
-- it cannot drift from either. VUI.MigrateScopedDB only reads the KEYS of this table.
local MIGRATE_UNIVERSAL = {}
for k, v in pairs(UNIVERSAL)         do MIGRATE_UNIVERSAL[k] = v    end
for k    in pairs(RETIRED_UNIVERSAL) do MIGRATE_UNIVERSAL[k] = true end

-- ⚠ PER-CHARACTER -- exactly four keys, for two different reasons.
local PERCHAR = {
    -- A genuine per-character CHOICE: guild membership differs, and whether guild funds should be
    -- spent on repairs is a decision you may want to make differently on an alt.
    repairFunding  = "guild",   -- "guild" = Guild + Personal; "personal" = Personal Only

    -- A technical CONSTRAINT, not a preference. Never offer this as a user-facing choice.
    -- Set while the AFK overlay has the UI hidden, cleared when it restores it.
    -- Persisted so a crash or disconnect during AFK can be recovered at the next
    -- PLAYER_LOGIN without force-restoring the UI on every ordinary login.
    afkUIDirty     = false,

    -- Map notes (/note). CHARACTER DATA, like ZoneQuests' tracking: a note made inside an
    -- instance belongs to that character's run and is deleted when that character leaves it, so
    -- sharing the list would let an alt's login wipe a run still in progress on another.
    mapNotes       = {},

    -- A technical CONSTRAINT, not a preference (freshness review 2026-11-14, Q3, owner-confirmed bug): the
    -- waypoint VeritasUI is watching for arrival ({ m = uiMapID, x, y }; false = none). The game keeps the waypoint
    -- through a /reload while our watch was lost, so it never cleared. Per-character: the waypoint is.
    wayWatch       = false,

    -- A genuine per-character CHOICE (2026-11-26): the playstyle Auto Equip scores gear for (VeritasUI_Lib
    -- GearScore.lua). Two characters of one class can play differently. "" = the class's first playstyle.
    gearProfile    = "",
}


local db   -- ACCOUNT-wide table
-- ⚠ Declared here, above every reader. `cdb` is the PER-CHARACTER table (the four PERCHAR keys:
-- repairFunding, afkUIDirty, mapNotes, wayWatch) and is nil until PLAYER_LOGIN: VUI.BindScopedDB deliberately
-- does not fall
-- back to the account root.
local cdb  -- PER-CHARACTER table; nil before PLAYER_LOGIN

-- Options another addon has taken over (VUI.SetOptionUnavailable, set before InitializeOptions).
-- Callers: this file's own /way conflict check at PLAYER_LOGIN, and Lib's Conflicts.lua (v1.79.0) for what
-- another AddOn is already doing; a retired VeritasUI module also marked the merchant
-- features. The saved value is left alone; only whether the feature runs this session changes.
local function OptionUnavailable(key)
    return VUI.OptionUnavailable and VUI.OptionUnavailable(ADDON_NAME, key) or nil
end
local function SellJunkOn() return db and db.autoSellJunk and not OptionUnavailable("autoSellJunk") end
local function RepairOn()   return db and db.autoRepair   and not OptionUnavailable("autoRepair")   end
-- v1.79.0 (graceful conflicts): an option is live when it is on and no other AddOn is doing it
-- (VeritasUI_Lib/Conflicts.lua). Every feature that another AddOn can take over reads this, or Automation.lua's /
-- Chat.lua's own On(). A field, not a local: this chunk is at Lua's 200-locals limit.
VUI.QoL_Live = function(key) return db and db[key] and not OptionUnavailable(key) or false end
local settingsCategoryID
local frame = CreateFrame("Frame")

local itemLevelsSetup   = false  -- guards SetupItemLevels() re-entry

-- ── /way — proximity auto-clear state ───────────────────────
local wayTicker        = nil
local WAY_ARRIVAL_YARDS = 10
local WayCommand                       -- forward declaration; defined below frame:SetScript

-- The /way Waypoints option. Turning it on registers the command; turning it off mid-session leaves
-- the registration in place (the chat frame caches slash commands, so removing ours cleanly is not
-- possible) and the handler then answers that it is off. At the next login it is not registered.
local function SetWayCommand(on)
    if not on or OptionUnavailable("wayCommand") then return end
    SLASH_VERITASUI_WAY1 = "/way"
    SlashCmdList["VERITASUI_WAY"] = function(msg)
        if not (db and db.wayCommand) then
            VUI.Print("Quality of Life", VUI.COL.YELLOW .. "/way|r is turned off in Quality of Life's options.")
            return
        end
        WayCommand(msg)
    end
end

local function StopWaypointTracking()
    if wayTicker then wayTicker:Cancel(); wayTicker = nil end
    if cdb then cdb.wayWatch = false end
end

-- Watches the waypoint the game has NOW (/way's, or a map note's) and clears it within WAY_ARRIVAL_YARDS.
-- resume (PLAYER_LOGIN): only when the game still has the waypoint we were watching -- it survives a /reload,
-- our ticker does not (owner, 2026-11-14) -- so a map pin you placed yourself is never cleared by us. A waypoint
-- replaced by one of yours ends the watch, and the distance is read only while the waypoint is super-tracked
-- (C_Navigation.GetDistance is to whatever is super-tracked, InGameNavigationDocumentation both games).
local function StartWaypointTracking(resume)
    local function Current()
        if not (C_Map and C_Map.GetUserWaypoint) then return nil end
        local ok, wp = pcall(C_Map.GetUserWaypoint)
        local pos = ok and type(wp) == "table" and wp.position
        if not (pos and type(pos.x) == "number" and type(pos.y) == "number") then return nil end
        if issecretvalue and (issecretvalue(pos.x) or issecretvalue(pos.y) or issecretvalue(wp.uiMapID)) then
            return nil
        end
        return { m = wp.uiMapID, x = pos.x, y = pos.y }
    end
    local function Same(a, b)
        return type(a) == "table" and type(b) == "table" and a.m == b.m
            and math.abs(a.x - b.x) < 0.0005 and math.abs(a.y - b.y) < 0.0005
    end
    local now = Current()
    if resume then
        -- No waypoint readable yet (whether the game has it at login is unmeasured): keep the record, and
        -- USER_WAYPOINT_UPDATED tries again when it arrives. A different waypoint: not ours, forget the record.
        if not now then return end
        if not Same(cdb and cdb.wayWatch, now) then StopWaypointTracking(); return end
    end
    if wayTicker then wayTicker:Cancel(); wayTicker = nil end
    if not now then StopWaypointTracking(); return end
    if cdb then cdb.wayWatch = now end
    wayTicker = C_Timer.NewTicker(1, function()
        if not C_Map.HasUserWaypoint() or not Same(now, Current()) then
            StopWaypointTracking(); return
        end
        local st = C_SuperTrack.IsSuperTrackingUserWaypoint
        if st and not st() then return end
        local dist = C_Navigation.GetDistance()
        if dist and dist <= WAY_ARRIVAL_YARDS then
            C_Map.ClearUserWaypoint()
            C_SuperTrack.SetSuperTrackedUserWaypoint(false)
            StopWaypointTracking()
            VUI.Print("Quality of Life", "Waypoint reached — cleared.")
        end
    end)
end

-- ── Feature: Auto Sell Junk ─────────────────────────────────
-- Event-driven selling: each SellNextBatch call sells up to
-- SELL_BATCH grey items, then waits for BAG_UPDATE_DELAYED (or
-- the SELL_RETRY_SEC fallback) to re-enter and continue.
--
-- Gold accounting uses summed item sell prices (the pattern another
-- junk-selling AddOn's merchant button uses).  At sell
-- start we snapshot saleTotal = sum of every grey item's
-- sellPrice * stackCount.  On each call we recompute the remaining
-- junk value (excluding locked items mid-sale); the delta
-- saleTotal - remaining is the amount actually sold.  GetMoney()
-- is never used for the sell amount, so there is no race with a
-- concurrent repair deduction.
--
-- AutoRepair is independent — it is NOT chained off this code path.
-- That decoupling is intentional: at Delver's Supplies crates in
-- Delves, Blizzard disables item sales entirely while still
-- allowing repair.  If AutoRepair were chained off AutoSellJunk,
-- the inability to sell would also kill repair.
local SELL_BATCH         = 11    -- items per cycle. Verified working in-game on
                                 -- 12.0.7 (junk sells reliably, nothing stranded).
                                 -- Supersedes the conservative 9 from changelog
                                 -- v1.3.14 (12→9 era); the BAG_UPDATE_DELAYED +
                                 -- SELL_RETRY_SEC loop below paces successive batches,
                                 -- so the exact per-cycle count is not a hard ceiling.
local SELL_RETRY_SEC     = 0.5
local MAX_NO_PROGRESS    = 5     -- bail if no item is removed for this many seconds
local saleTotal              -- nil when idle; total value of junk at sell start
local saleCount              -- count of grey stacks at sell start (for print)
local lastRemainingValue     -- previous cycle's remaining value (progress detection)
local noProgressSince        -- GetTime() of last cycle that made progress (or sell start)
local sellRetryTimer         -- safety timer; fires if BAG_UPDATE_DELAYED is lost
local sellPending  = {}      -- [itemID] = true: grey whose GetItemInfo was a clean
                             -- cache miss during ScanJunk (all-cold first visit);
                             -- GET_ITEM_INFO_RECEIVED re-runs the scan when one lands
local coldSellTimer          -- debounce for GET_ITEM_INFO_RECEIVED bursts
local ScheduleColdSellRetry  -- forward declaration; defined after AutoSellJunk

local function CancelSellRetry()
    if sellRetryTimer then sellRetryTimer:Cancel(); sellRetryTimer = nil end
end

local function CancelColdSellRetry()
    if coldSellTimer then coldSellTimer:Cancel(); coldSellTimer = nil end
end

-- Walk bags once, return (totalValue, count) for every grey item that has
-- a cached sell price.  Locked items ARE counted — when UseContainerItem
-- runs, the client locks the item immediately while the server processes
-- the sale.  If we excluded locked items here, ScanJunk would report
-- "0 remaining" the instant the sell loop finishes, before the server
-- has actually removed (or rejected) anything.  Counting locked items
-- means we only declare the sale complete when items are physically gone
-- from the bag, which is the only signal that proves the server accepted
-- the request.  A report that excludes locked items would have
-- the same premature-print risk at any merchant that rejects a sell.
-- Blizzard's bag menu "Ignore this bag" for junk selling (SELL_ALL_JUNK_ITEMS_EXCLUDE_FLAG): the backpack keeps it
-- in C_Container.GetBackpackSellJunkDisabled, every other bag in Enum.BagSlotFlags.ExcludeJunkSell
-- (ContainerFrame.lua :627-645 live, :690-710 forever). Sell Junk leaves those bags alone, as Blizzard's own
-- Sell All Junk does (v1.78.1; before it, greys in an ignored bag were sold). A field, not a local: this chunk
-- is at Lua's 200-locals limit.
VUI.QoL_JunkBagIgnored = function(bag)
    local C = C_Container
    if not C then return false end
    if bag == 0 then
        if not C.GetBackpackSellJunkDisabled then return false end
        local ok, v = pcall(C.GetBackpackSellJunkDisabled)
        return ok and v == true
    end
    local flag = Enum and Enum.BagSlotFlags and Enum.BagSlotFlags.ExcludeJunkSell
    if not (flag and C.GetBagSlotFlag) then return false end
    local ok, v = pcall(C.GetBagSlotFlag, bag, flag)
    return ok and v == true
end

-- What Auto Sell Junk sells (v1.80.0 Junk Lists). A grey with a sell
-- price, as before, unless it is on Never Sell or, with Keep Unbound Grey Gear, it is a weapon or armor that is not
-- bound (ContainerItemInfo.isBound; equip location from C_Item.GetItemInfoInstant, ContainerDocumentation /
-- ItemDocumentation both games). An item on Always Sell is sold too, whatever its quality, unless it can still be
-- refunded (C_Container.GetContainerItemPurchaseInfo refundSeconds, the check ContainerFrame.lua:1425-1431 makes)
-- or traded with the group that looted it (its tooltip carries BIND_TRADE_TIME_REMAINING). Values the game hides
-- error out of the comparisons; every caller pcalls this, so such an item counts as not junk.
-- A field, not a local: this chunk is at Lua's 200-locals limit.
VUI.QoL_IsJunk = function(bag, slot, info)
    if info.hasNoValue then return false end
    local id = info.itemID
    local never = db and type(db.junkNeverSell) == "table" and db.junkNeverSell
    local always = db and type(db.junkAlwaysSell) == "table" and db.junkAlwaysSell
    if info.quality == 0 then
        if never and never[id] then return false end
        if db and db.junkKeepUnboundGear and not info.isBound and C_Item.GetItemInfoInstant then
            local _, _, _, equipLoc = C_Item.GetItemInfoInstant(id)
            if type(equipLoc) == "string" and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" then
                return false
            end
        end
        return true
    end
    if not (always and always[id]) then return false end
    if C_Container.GetContainerItemPurchaseInfo then
        local okR, p = pcall(C_Container.GetContainerItemPurchaseInfo, bag, slot, false)
        if okR and type(p) == "table" and (p.refundSeconds or 0) > 0 then return false end
    end
    local fmt = _G.BIND_TRADE_TIME_REMAINING
    local head = type(fmt) == "string" and fmt:match("^(.-)%%s")
    local ti = _G.C_TooltipInfo
    local tip = head and head ~= "" and ti and ti.GetBagItem and ti.GetBagItem(bag, slot)
    for _, line in ipairs(tip and tip.lines or {}) do
        if type(line.leftText) == "string" and line.leftText:find(head, 1, true) then return false end
    end
    return true
end

local function ScanJunk()
    local total, count = 0, 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local n = VUI.QoL_JunkBagIgnored(bag) and 0 or (C_Container.GetContainerNumSlots(bag) or 0)
        for slot = 1, n do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info then
                -- info.quality / info.hasNoValue may be secret values in
                -- raid encounters; guard the comparison.  Items that fail
                -- the check are skipped (treated as not-junk).  Mirrors the
                -- defensive pattern in IsEquippableGear, below.
                local okJ, isJunk = pcall(VUI.QoL_IsJunk, bag, slot, info)
                if okJ and isJunk then
                    local okP, _, _, _, _, _, _, _, _, _, _, price =
                        pcall(C_Item.GetItemInfo, info.itemID)
                    if okP then
                        if price == nil then
                            -- Clean cache miss (distinct from a secret value,
                            -- which is non-nil and caught by the pcall below).
                            -- Request the record and flag the itemID so
                            -- GET_ITEM_INFO_RECEIVED can re-run the junk scan
                            -- once it lands — otherwise a fully cold cache
                            -- (fresh client start straight to a vendor) sells
                            -- nothing for the visit. Mirrors the proven
                            -- SellStrip pending/RequestLoadItemDataByID pattern.
                            sellPending[info.itemID] = true
                            if C_Item.RequestLoadItemDataByID then
                                pcall(C_Item.RequestLoadItemDataByID, info.itemID)
                            end
                        end
                        -- price may be a secret value; guard arithmetic.
                        local okC, contrib = pcall(function()
                            if price and price > 0 then
                                return price * (info.stackCount or 1)
                            end
                        end)
                        if okC and contrib then
                            total = total + contrib
                            count = count + 1
                        end
                    end
                end
            end
        end
    end
    return total, count
end

local function ResetSellState()
    saleTotal          = nil
    saleCount          = nil
    lastRemainingValue = nil
    noProgressSince    = nil
    CancelSellRetry()
    frame:UnregisterEvent("BAG_UPDATE_DELAYED")
end

-- Emit a "sold N for X" print using the currently-observed remaining
-- value/count vs the captured saleTotal/saleCount.  Only prints when
-- the delta is positive (something actually sold).  Used by both the
-- normal-completion path and the hard-timeout bailout.
local function PrintSold(remainingValue, remainingCount)
    local soldCount = (saleCount or 0) - (remainingCount or 0)
    local soldValue = (saleTotal or 0) - (remainingValue or 0)
    if soldCount > 0 and soldValue > 0 then
        VUI.Print("Quality of Life", format(
            "Sold " .. VUI.COL.YELLOW .. "%d|r junk item%s for %s",
            soldCount, soldCount > 1 and "s" or "",
            Coins(soldValue)))
    end
end

local function SellNextBatch()
    if not saleTotal then return end
    if not MerchantFrame or not MerchantFrame:IsShown() then
        ResetSellState()
        return
    end

    -- Try to sell up to SELL_BATCH items.  Skip locked items (we can't
    -- sell them while they're mid-something) but include them in the
    -- remaining-value check below — they still occupy bag space and
    -- haven't been confirmed sold yet.
    local sold = 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local n = VUI.QoL_JunkBagIgnored(bag) and 0 or (C_Container.GetContainerNumSlots(bag) or 0)
        for slot = 1, n do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info then
                -- info.quality / info.hasNoValue / info.isLocked may be
                -- secret values in raid encounters; guard the comparison.
                -- Items that fail the check are skipped (treated as not-
                -- sellable).  Mirrors IsEquippableGear, below.
                local okJ, isSellable = pcall(function()
                    return VUI.QoL_IsJunk(bag, slot, info) and not info.isLocked
                end)
                if okJ and isSellable then
                    local okP, _, _, _, _, _, _, _, _, _, _, price =
                        pcall(C_Item.GetItemInfo, info.itemID)
                    if okP then
                        -- price may be a secret value; guard the comparison.
                        local okC, hasPrice = pcall(function()
                            return price and price > 0
                        end)
                        if okC and hasPrice then
                            C_Container.UseContainerItem(bag, slot)
                            sold = sold + 1
                            if sold >= SELL_BATCH then break end
                        end
                    end
                end
            end
        end
        if sold >= SELL_BATCH then break end
    end

    -- Full ScanJunk (locked items included) — we only declare completion
    -- when the server has actually removed items from the bag, not when
    -- they're transiently locked while the request is in flight.
    local remainingValue, remainingCount = ScanJunk()

    if remainingValue == 0 then
        PrintSold(0, 0)
        ResetSellState()
        return
    end

    -- Progress detection.  If remaining value dropped since the previous
    -- cycle, items are being removed from the bag — sales are working,
    -- reset the no-progress timer.  If it hasn't dropped for
    -- MAX_NO_PROGRESS seconds, the vendor is rejecting our requests
    -- (or some other persistent failure); bail out and report whatever
    -- partial value did sell.  This is correct for both small and very
    -- large junk piles — a 200-item drain that takes 8 seconds will
    -- keep resetting the timer with every confirmed batch, while a
    -- stuck vendor will time out cleanly after 5 idle seconds.
    if lastRemainingValue == nil or remainingValue < lastRemainingValue then
        lastRemainingValue = remainingValue
        noProgressSince    = GetTime()
    elseif noProgressSince and (GetTime() - noProgressSince) > MAX_NO_PROGRESS then
        PrintSold(remainingValue, remainingCount)
        ResetSellState()
    end
end

-- Safety retry: BAG_UPDATE_DELAYED can be coalesced or dropped under
-- server throttling; a 0.5s fallback re-drives the loop until selling
-- finishes.  Cancelled whenever BAG_UPDATE_DELAYED fires normally or
-- ResetSellState runs.
local function ScheduleSellRetry()
    CancelSellRetry()
    if saleTotal then
        sellRetryTimer = C_Timer.NewTimer(SELL_RETRY_SEC, function()
            sellRetryTimer = nil
            SellNextBatch()
            ScheduleSellRetry()
        end)
    end
end

local function AutoSellJunk()
    local total, count = ScanJunk()
    if total == 0 then return end   -- nothing to sell; print nothing
    saleTotal          = total
    saleCount          = count
    lastRemainingValue = nil
    noProgressSince    = GetTime()
    frame:RegisterEvent("BAG_UPDATE_DELAYED")
    SellNextBatch()
    ScheduleSellRetry()
end

-- Cold-cache retry: re-run AutoSellJunk once a pending grey's item record
-- streams in. Fires ONLY while idle (saleTotal nil) — AutoSellJunk resets the
-- sale accounting, so re-entering mid-sale would corrupt the report; a sale
-- already in progress re-scans the bags every cycle and needs no retry.
-- Debounced 0.1s: GET_ITEM_INFO_RECEIVED cache fills arrive in bursts.
ScheduleColdSellRetry = function()
    CancelColdSellRetry()
    coldSellTimer = C_Timer.NewTimer(0.1, function()
        coldSellTimer = nil
        if saleTotal then return end
        if not (MerchantFrame and MerchantFrame:IsShown()) then return end
        if SellJunkOn() then AutoSellJunk() end
    end)
end

-- ── Feature: Auto Repair ────────────────────────────────────
-- Fires independently from MERCHANT_SHOW; never chained off
-- AutoSellJunk.  Print uses GetRepairAllCost() directly — no
-- GetMoney() delta, no race condition, no PLAYER_MONEY listener.
--
-- Funding source is controlled by db.repairFunding:
--   "guild"    — try guild bank first, then personal covers any remainder.
--                Skipped if the guild's info text contains [noautorepair]
--                (a convention used by GMs to block auto-repairs against
--                the guild bank). The remainder left by the daily withdrawal
--                limit is checked against personal gold BEFORE repairing, so
--                we never claim a repair we couldn't pay for. The residual
--                case we deliberately do NOT predict is a guild bank whose
--                balance is below the withdrawal limit: GetGuildBankMoney()
--                is unreliable until the bank frame has been opened, and
--                trusting a stale zero there would refuse repairs that would
--                actually succeed.
--   "personal" — always use personal gold, skip guild entirely.
local function AutoRepair()
    if not CanMerchantRepair() then return end
    local cost, canRepair = GetRepairAllCost()
    if not canRepair or cost == 0 then return end

    -- ⚠ DO NOT append `or false` to make this a strict boolean. `and` binds tighter than `or`, so
    -- `cdb and X or false and IsInGuild() and ...` parses as `(cdb and X) or (false and ...)` --
    -- the entire guild-membership chain is short-circuited away and guild repair fires with no
    -- guild at all. That is exactly what happened during the v1.14.5 scope conversion, caught by
    -- qol_vendor_test case 7. `cdb ~= nil` keeps this one flat and-chain intact.
    local useGuild = cdb ~= nil
        and cdb.repairFunding ~= "personal"
        and IsInGuild()
        and CanGuildBankRepair()
        -- Case-insensitive, whitespace-tolerant `[noautorepair]` match.
        -- The user is at the mercy of whatever the GM typed in guild
        -- info — `[NoAutoRepair]`, `[ noautorepair ]`, `[NOAUTOREPAIR]`
        -- all mean the same thing and all suppress the guild-bank repair.
        -- Internal whitespace (`[no auto repair]`) is intentionally NOT
        -- matched so a GM who really did mean a different bracketed tag
        -- isn't accidentally interpreted as the suppression convention.
        and not (GetGuildInfoText() or ""):lower():find("%[%s*noautorepair%s*%]")

    if useGuild then
        -- Work out the split BEFORE repairing anything. GetRepairAllCost() must
        -- NOT be re-read after RepairAllItems(true) — that stale-cache race was
        -- removed in v1.3.21 — so the guild's share is derived from the daily
        -- withdrawal limit instead. A limit of -1 means unlimited.
        local limit     = GetGuildBankWithdrawMoney() or 0
        local guildPays = (limit < 0) and cost or math_min(limit, cost)
        local remainder = cost - guildPays

        if remainder > 0 and GetMoney() < remainder then
            VUI.Print("Quality of Life", format(
                "Can't repair — costs %s, the guild bank can cover %s and you "
                .. "don't have enough gold for the rest.",
                Coins(cost), Coins(guildPays)))
            return
        end

        RepairAllItems(true)              -- guild funds first
        if remainder > 0 then
            RepairAllItems(false)         -- personal gold covers the remainder
        end
        VUI.Print("Quality of Life", format(
            "Repaired for %s (guild bank)", Coins(cost)))
    else
        -- RepairAllItems silently no-ops when personal gold can't cover the
        -- bill, so an unconditional print would claim a repair that never
        -- happened. Synchronous read-once pre-check — no delta math, no
        -- PLAYER_MONEY listener (the v1.6.36 constraints are preserved).
        if GetMoney() < cost then
            VUI.Print("Quality of Life", format(
                "Can't repair — costs %s and you don't have enough gold.",
                Coins(cost)))
            return
        end
        RepairAllItems(false)
        VUI.Print("Quality of Life", format(
            "Repaired for %s", Coins(cost)))
    end
end

-- ── Feature: Show Item Levels ───────────────────────────────
-- Displays item level overlays on equippable gear in:
--   • Bags, bank, warband bank  (SetItemButtonQuality hook)
--   • Character panel           (SetItemButtonQuality hook)
--   • Merchant windows          (dedicated merchant scanner)
-- Quest reward buttons are explicitly excluded.
-- ─────────────────────────────────────────────────────────────
-- Sweeps every overlay we have painted, so "Show Item Levels" can be switched OFF without a
-- reload. Forward-declared here on purpose: it is ASSIGNED inside SetupItemLevels (which owns
-- the registry) but CALLED from InitializeOptions, and InitializeOptions runs FIRST at login.
-- ⚠ A local declared below the referencing closure would bind as a nil global -- the /way
-- v1.6.33 trap. Declare above both; assign later.
local HideAllItemLevelOverlays

local function SetupItemLevels()
    if itemLevelsSetup then return end
    itemLevelsSetup = true
    local GEAR_CLASSES   = { [2] = true, [4] = true }  -- Weapon, Armor
    -- Items whose GetDetailedItemLevelInfo returns a stale/wrong ilvl.
    -- Heart of Azeroth: BfA Azerite scaling is defunct; API returns old ilvl.
    local SKIP_ITEMS     = { [158075] = true }

    local function FindIcon(btn)
        return btn.icon or btn.Icon or btn.IconTexture
    end

    -- Every button we have ever painted. Weak-keyed so it never keeps a button alive on our
    -- account; WoW frames outlive the session anyway, but the registry has no business being
    -- the thing that holds them.
    local overlaid = setmetatable({}, { __mode = "k" })

    local function ApplyOverlay(btn, ilvl, quality)
        local anchor = FindIcon(btn) or btn
        local fs = btn._vui_ilvl
        if not fs then
            fs = btn:CreateFontString(nil, "OVERLAY")
            fs:SetFontObject(NumberFontNormal)
            fs:SetPoint("BOTTOM", anchor, "BOTTOM", 0, 2)
            fs:SetJustifyH("CENTER")
            fs:SetShadowColor(0, 0, 0, 1)
            fs:SetShadowOffset(1, -1)
            btn._vui_ilvl = fs

            -- Bottom-vignette gradient for readability on busy/bright
            -- item art.  Uses the Warcraft Wiki-documented pattern:
            -- WHITE8x8 base texture + SetGradient with colorRGBA.
            -- SetGradient acts as a vertex-color filter (multiplied
            -- with the texture), so WHITE8x8 × gradient = the gradient
            -- itself.  ARTWORK sublevel 7 sits behind the OVERLAY
            -- fontstring but above the icon texture.
            local bg = btn:CreateTexture(nil, "ARTWORK", nil, 7)
            bg:SetTexture("Interface/Buttons/WHITE8x8")
            bg:SetGradient("VERTICAL",
                CreateColor(0, 0, 0, 0.7),    -- bottom: opaque (behind text)
                CreateColor(0, 0, 0, 0))       -- top: transparent (fades out)
            bg:SetPoint("BOTTOMLEFT",  anchor, "BOTTOMLEFT",  0, 0)
            bg:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)
            bg:SetHeight(24)
            btn._vui_ilvlBG = bg
        end
        -- Read the global at draw time, never a copy taken at setup: Blizzard REPLACES the table
        -- whenever item-quality colours load or change (ColorManager.lua:19-26, :294-295), so a
        -- saved reference keeps the old colours until /reload (audit Q2).
        local colors = _G.ITEM_QUALITY_COLORS or {}
        local c = colors[quality or 1] or colors[1] or { r = 1, g = 1, b = 1 }
        fs:SetText(ilvl)
        fs:SetTextColor(c.r, c.g, c.b)
        fs:Show()
        if btn._vui_ilvlBG then btn._vui_ilvlBG:Show() end
        overlaid[btn] = true
    end

    local function HideOverlay(btn)
        -- Also CANCEL any pending cold-cache retry for this button.
        --
        -- This is the single choke point that every early return and every
        -- ProcessItem bail already calls, which is why the cancel lives here
        -- rather than at each caller. The v1.8.0 retry guarded button reuse with
        -- the _vui_pendingIlvl token, but the token was only ever cleared inside
        -- ProcessItem — and the hook's three early returns (nil item, Poor
        -- quality, quest-reward button) all return BEFORE reaching it. So a bank
        -- button that was emptied or reassigned kept its token armed, the pending
        -- ContinueOnItemLoad callback's guard still matched, and it stamped an
        -- item level onto a now-empty slot once the record streamed in. Clearing
        -- here makes that stale callback unreachable from every path at once
        -- instead of patching three of them.
        --
        -- Ordering note: ProcessItem calls HideOverlay and THEN QueueRetry, so a
        -- deliberate arm still lands. Do not reorder those two.
        btn._vui_pendingIlvl = nil
        if btn._vui_ilvl   then btn._vui_ilvl:Hide()   end
        if btn._vui_ilvlBG then btn._vui_ilvlBG:Hide() end
    end

    -- Registry entries are deliberately NOT cleared after a sweep: the same button must still
    -- be swept if the feature is toggled off a second time without being repainted in between.
    HideAllItemLevelOverlays = function()
        for btn in pairs(overlaid) do HideOverlay(btn) end
    end

    local function IsEquippableGear(itemIDOrLink)
        if not itemIDOrLink then return false end
        local ok, itemID, _, _, equipLoc, _, classID =
            pcall(C_Item.GetItemInfoInstant, itemIDOrLink)
        if not ok then return false end
        -- equipLoc/classID may be secret values in raid encounters; guard the comparison.
        local ok2, gear = pcall(function()
            return GEAR_CLASSES[classID] and equipLoc and equipLoc ~= ""
        end)
        if not ok2 or not gear then return false end
        return true, itemID
    end

    -- Resolve an item's quality from the item itself. Returns 0 for Poor, which
    -- matters: `(ok and q) or 1` looks like it would turn 0 into 1, but 0 is
    -- TRUTHY in Lua, so `0 or 1` is 0 and junk is reported correctly.
    --
    -- MUST be defined above ProcessItem. ProcessItem is a forward-assigned
    -- closure, so a local declared BELOW it would be captured as a global
    -- lookup and be nil at call time — the documented forward-reference trap
    -- that silently broke /way (see the Lua-scoping landmine).
    local function GetItemQuality(link)
        if not link then return 1 end
        local ok, _, _, q = pcall(C_Item.GetItemInfo, link)
        return (ok and q) or 1
    end

    -- Cosmetic gear carries a real item level of 1, so the `ilvl <= 0` filter
    -- lets it through and renders a meaningless "1" (reported at vendors).
    -- Deliberately NOT fixed by raising that threshold: a genuine low-level
    -- alt's gear legitimately sits in single digits, so a cutoff would hide
    -- numbers that are real. Conservative, mirroring SellStrip's Warband
    -- predicate: reject only on a definitive true, so a missing API or a cold
    -- record shows the item rather than hiding a legitimate one.
    local function IsCosmetic(itemIDOrLink)
        if not (C_Item and C_Item.IsCosmeticItem) then return false end
        local ok, cosmetic = pcall(C_Item.IsCosmeticItem, itemIDOrLink)
        return (ok and cosmetic) and true or false
    end

    -- Resolve the link the button is CURRENTLY displaying, from the button's own
    -- accessors. Extracted from the SetItemButtonQuality hook so the cold-cache
    -- retry can re-check what a button holds before painting it; the branch order
    -- and semantics are unchanged from the inline version.
    --
    -- Returns: link (or nil), knowable
    --   knowable = we successfully queried this button's slot, so a nil link
    --   means the slot is EMPTY rather than merely unresolved. That distinction
    --   is what lets the retry tell "this button was emptied" (bail) apart from
    --   "this button has no accessor I understand" (proceed) — merchant buttons
    --   are the latter, since their link is passed in rather than derived.
    local function ResolveButtonLink(btn)
        local link, knowable = nil, false
        -- Fall-through order preserved EXACTLY from the inline version: each
        -- accessor is tried only while no link has been found, so a button whose
        -- GetItemLink returns nil still gets its container queried. Returning on
        -- the first merely-callable accessor would silently downgrade such
        -- buttons to the bare itemID, and with it the effective item level.
        if btn.GetItemLink then
            local ok, r = pcall(btn.GetItemLink, btn)
            if ok then knowable = true; if r then link = r end end
        end
        if not link and btn.GetBagID and btn.GetID then
            local ok, r = pcall(C_Container.GetContainerItemLink,
                btn:GetBagID(), btn:GetID())
            if ok then knowable = true; if r then link = r end end
        end
        if not link and btn.GetBankTabID and btn.GetContainerSlotID then
            local ok, r = pcall(C_Container.GetContainerItemLink,
                btn:GetBankTabID(), btn:GetContainerSlotID())
            if ok then knowable = true; if r then link = r end end
        end
        if not link and btn.GetID
            and not btn.GetBagID and not btn.GetBankTabID then
            local slotID = btn:GetID()
            local pName = btn:GetParent()
                and btn:GetParent().GetName
                and btn:GetParent():GetName() or ""
            -- Blizzard bank container (-1) has slots 1–28 in Midnight.
            if slotID >= 1 and slotID <= 28 and pName:find("Bank") then
                local ok, r = pcall(C_Container.GetContainerItemLink, -1, slotID)
                if ok then knowable = true; if r then link = r end end
            end
        end
        if not link and btn.GetID then
            local bName = btn.GetName and btn:GetName() or ""
            if bName:find("Character") then
                local ok, r = pcall(GetInventoryItemLink, "player", btn:GetID())
                if ok then knowable = true; if r then link = r end end
            end
        end
        return link, knowable
    end

    -- Compare two item references by itemID. Full links are not compared
    -- directly: two links for the same item can differ in bonus/context strings
    -- while still being the same item, and the retry only needs to know the
    -- button has not been handed a DIFFERENT item.
    local function SameItemID(a, b)
        if not (a and b) then return false end
        local okA, idA = pcall(C_Item.GetItemInfoInstant, a)
        local okB, idB = pcall(C_Item.GetItemInfoInstant, b)
        return okA and okB and idA ~= nil and idA == idB
    end

    -- Forward-declared: QueueRetry's callback re-enters ProcessItem after the
    -- item record loads (same closure-sees-later-assignment pattern as WayCommand).
    local ProcessItem

    -- Cold item-data-cache retry. On the FIRST bank/warband-bank open of a session
    -- most item records aren't client-cached yet, so GetDetailedItemLevelInfo()
    -- returns nil and the overlay silently never appeared (it "fixed itself" on a
    -- tab flip only because the flip re-fired SetItemButtonQuality after the server
    -- had streamed the records in). Instead of dropping the button, re-process it
    -- the moment ITS record arrives, via the Blizzard-provided ItemMixin:
    -- ContinueOnItemLoad (fires immediately if already loaded, else on data arrival).
    -- The _vui_pendingIlvl token guards button reuse: any fresh ProcessItem call for
    -- this button supersedes the pending retry, making the stale callback a no-op,
    -- and HideOverlay now cancels it too (see the comment there).
    --
    -- Quality is deliberately NOT captured. v1.8.0 captured the quality argument
    -- alongside the item and replayed it, but on a cold cache Blizzard passes
    -- quality = nil, and that nil then (a) skipped the Poor filter entirely, so
    -- junk got an overlay, and (b) fell through ApplyOverlay's `quality or 1`
    -- to Common = WHITE, which is why retried items rendered white instead of
    -- their rarity colour. By the time this callback runs the record is loaded by
    -- definition, so ProcessItem re-resolves quality from the item instead.
    local function QueueRetry(btn, itemIDOrLink)
        local ok, item = pcall(function()
            if type(itemIDOrLink) == "string" then
                return Item:CreateFromItemLink(itemIDOrLink)
            end
            return Item:CreateFromItemID(itemIDOrLink)
        end)
        if not ok or not item or item:IsItemEmpty() then return end
        btn._vui_pendingIlvl = itemIDOrLink
        item:ContinueOnItemLoad(function()
            if btn._vui_pendingIlvl ~= itemIDOrLink then return end
            btn._vui_pendingIlvl = nil
            -- Re-check what the button holds NOW. The token alone cannot cover a
            -- button that Blizzard empties without calling SetItemButtonQuality
            -- for it — whether it always does is unverified, and this makes the
            -- question moot rather than betting on it.
            local curLink, knowable = ResolveButtonLink(btn)
            if knowable then
                if not curLink then HideOverlay(btn); return end
                if not SameItemID(curLink, itemIDOrLink) then return end
            end
            -- Prefer the freshly resolved LINK over the captured reference: if
            -- the hook was handed a bare itemID, the link yields the effective
            -- (upgraded) item level where the ID yields only the base. This
            -- aligns the retry path with the hook path, which has always
            -- resolved a link first.
            ProcessItem(btn, curLink or itemIDOrLink, nil, true)   -- one shot only
        end)
    end

    ProcessItem = function(btn, itemIDOrLink, quality, noRetry)
        -- Any fresh call supersedes a pending cold-cache retry for this button.
        btn._vui_pendingIlvl = nil
        if not itemIDOrLink then HideOverlay(btn); return end
        -- Resolve a nil quality from the item rather than trusting the argument.
        -- Blizzard passes nil while the record is cold, and every consumer below
        -- treats nil as "not Poor, colour it white" — see QueueRetry's note.
        if quality == nil then quality = GetItemQuality(itemIDOrLink) end
        if quality == 0 then HideOverlay(btn); return end
        local equippable, rawID = IsEquippableGear(itemIDOrLink)
        if not equippable then HideOverlay(btn); return end
        if rawID and SKIP_ITEMS[rawID] then HideOverlay(btn); return end
        if IsCosmetic(itemIDOrLink) then HideOverlay(btn); return end
        -- ITEM LEVEL SOURCE — GetItemInfo's index 4, NOT
        -- C_Item.GetDetailedItemLevelInfo. Changed in v1.9.17 on measurement, not
        -- reasoning; the numbers are recorded in PROBE_LIBRARY_AND_REFERENCE.md §2
        -- under /qol ilvl, dated 2026-07-28.
        --
        -- GetDetailedItemLevelInfo is WRONG on LEVEL-SCALING items: it returns the
        -- scaling CEILING. A Timewalking crossbow (226167) whose tooltip read 78
        -- returned 522. That was the reported "icon disagrees with the tooltip"
        -- bug, and it also appears to be the same class of problem that got quest
        -- reward item levels removed in v1.1.0 ("base vs. effective ilvl
        -- mismatch", CHANGELOG entry for 1.1.0).
        --
        -- Index 4 matched the tooltip on BOTH measured cases, including the hard
        -- one: an upgrade-track epic (250032) with a base of 44 and an effective
        -- 276 read 276, so index 4 is upgrade-aware rather than a naive base read.
        -- That was the specific risk of this change and it is disproven —
        -- GetDetailedItemLevelInfo's whole purpose is reporting upgraded levels,
        -- so it agrees there too; it is only the scaling case that diverges.
        --
        -- ⚠ Do NOT "restore" GetDetailedItemLevelInfo here, and do NOT add it as a
        -- fallback when index 4 is nil: nil means the record is not cached, which
        -- the retry below already handles correctly, whereas a fallback would
        -- reintroduce the 522 on exactly the items this fixes.
        --
        -- The C_TooltipInfo route (reading the tooltip's own data) was measured and
        -- REJECTED: it returns the same answer but costs 0.055–0.110 ms/call,
        -- i.e. ~11–22 ms per 200 bank slots, over a full frame at 60 fps, and it
        -- would need localized string parsing. No reason to pay that for a value a
        -- plain numeric call already gets right.
        local ok, _, _, _, ilvl = pcall(C_Item.GetItemInfo, itemIDOrLink)
        if not ok or not ilvl then
            -- nil ilvl on equippable gear = cold item-data cache, not "no ilvl".
            -- Hide for now; re-run this button once when the record loads. noRetry
            -- stops a second queue if the loaded record STILL yields no ilvl
            -- (ContinueOnItemLoad on a loaded item fires synchronously — requeueing
            -- there would recurse).
            HideOverlay(btn)
            if not noRetry then QueueRetry(btn, itemIDOrLink) end
            return
        end
        -- ilvl may be a secret value in raid encounters; guard the comparison.
        local cmpOk, tooLow = pcall(function() return ilvl <= 0 end)
        if not cmpOk or tooLow then HideOverlay(btn); return end
        ApplyOverlay(btn, ilvl, quality)
    end

    ----------------------------------------------------------------
    --  SetItemButtonQuality hook
    ----------------------------------------------------------------
    -- Name-based quest-reward exclusion. As of 2026-07-29 this is BELT AND BRACES,
    -- not the real defence: the supported-button gate in the hook below excludes
    -- every non-container button structurally, which subsumes these two patterns.
    -- Kept because it is cached and nearly free, and because it documents the v1.1.0
    -- policy explicitly. ⚠ Do NOT treat it as the exclusion that matters, and do NOT
    -- extend it with more frame names when a new bad surface appears -- fix the gate.
    local questBtnCache = {}
    local function IsQuestRewardButton(btn)
        local name = btn.GetName and btn:GetName()
        if not name then return false end
        local cached = questBtnCache[name]
        if cached ~= nil then return cached end
        if name:find("QuestInfoItem") then
            questBtnCache[name] = true
            return true
        end
        local p = btn:GetParent()
        for _ = 1, 3 do
            if not p then break end
            local pn = p.GetName and p:GetName()
            if pn and pn:find("QuestInfoRewardsFrame") then
                questBtnCache[name] = true
                return true
            end
            p = p:GetParent()
        end
        questBtnCache[name] = false
        return false
    end

    hooksecurefunc("SetItemButtonQuality", function(btn, quality, itemIDOrLink)
        if not db or not db.showItemLevels then
            -- ⚠ Do NOT bare-return here. Bag and bank buttons are RECYCLED across items, so an
            -- overlay painted while the feature was on stayed visible over whatever item later
            -- occupied that slot -- a wrong item level against an unrelated item, indefinitely,
            -- until /reload. The options sweep clears what is on screen at the moment of
            -- switching off; this clears anything Blizzard repaints afterwards.
            -- Gated on _vui_ilvl so the common disabled case stays a single field read: this
            -- hook fires on every quality set, on every button, everywhere.
            if btn and btn._vui_ilvl then HideOverlay(btn) end
            return
        end
        if not btn or not btn.CreateFontString then return end
        if not itemIDOrLink then HideOverlay(btn); return end
        if quality ~= nil and quality == 0 then HideOverlay(btn); return end
        if IsQuestRewardButton(btn) then HideOverlay(btn); return end

        -- ⚠ SUPPORTED-BUTTON GATE. Resolve the button FIRST and bail if we cannot
        -- identify which container slot it represents.
        --
        -- This is now the PRIMARY exclusion, replacing name matching. `knowable` is
        -- true only when one of ResolveButtonLink's container accessors was actually
        -- callable -- bag, bank, warband bank or character slot. A button satisfying
        -- none of them is not an inventory button at all, and an item level on it is
        -- always wrong.
        --
        -- Motivating defect (2026-07-29, owner-confirmed by disabling all addons): a
        -- World Quest reward in a map tooltip showed 26 against a tooltip reading
        -- 151. World Quest rewards are scaled BY THE QUEST, so asking the item for
        -- its level yields a meaningless template value -- there is no better API to
        -- reach for, which is exactly why quest reward item levels were removed
        -- wholesale in v1.1.0 ("base vs. effective ilvl mismatch makes reliable
        -- display impractical"). That removal named two frame patterns
        -- (QuestInfoItem, QuestInfoRewardsFrame); the World Quest tooltip uses
        -- EmbeddedItemTooltip under GameTooltip and matched neither, and
        -- IsQuestRewardButton additionally returned false for any UNNAMED button.
        --
        -- ⚠ Do NOT replace this with another frame-name list. A name list is what
        -- rotted: it can only exclude surfaces someone already thought of, whereas
        -- this excludes everything that is not a container slot, including surfaces
        -- that do not exist yet.
        --
        -- Cost: up to five pcall'd accessor calls per fire, where a passed-in link
        -- previously short-circuited them -- roughly 2 ms across a ~200-slot bank
        -- open, once. Accepted deliberately over caching the answer on the button,
        -- which would be faster but adds state for a saving that does not matter.
        --
        -- Merchants are unaffected: that path calls ProcessItem directly from
        -- UpdateMerchantItems, because SetItemButtonQuality does not fire for
        -- merchant buttons at all.
        local resolved, knowable = ResolveButtonLink(btn)
        if not knowable then HideOverlay(btn); return end

        -- Prefer a passed-in full link over the resolved one: both give the effective
        -- item level, and the caller's is authoritative for this fire.
        local link = (type(itemIDOrLink) == "string" and itemIDOrLink) or resolved

        -- Delegate to ProcessItem for equippability, skip, ilvl, and overlay.
        ProcessItem(btn, link or itemIDOrLink, quality)
    end)

    ----------------------------------------------------------------
    --  Merchant scanner
    ----------------------------------------------------------------
    local function FindMerchantButton(slot)
        local btn = _G["MerchantItem" .. slot .. "ItemButton"]
        if btn then return btn end
        local parent = _G["MerchantItem" .. slot]
        if not parent then return nil end
        btn = parent.ItemButton or parent.itemButton
        if btn then return btn end
        for _, child in ipairs({ parent:GetChildren() }) do
            if child:IsObjectType("Button")
                and (child.icon or child.Icon or child.IconTexture) then
                return child
            end
        end
    end

    local function UpdateMerchantItems()
        -- Every other consumer of this feature gates on the setting; this scanner did not, so
        -- vendor overlays kept being repainted after the feature was switched off.
        if not db or not db.showItemLevels then return end
        if not MerchantFrame or not MerchantFrame:IsShown() then return end
        if MerchantFrame.selectedTab and MerchantFrame.selectedTab ~= 1 then
            return
        end
        local numItems = GetMerchantNumItems and GetMerchantNumItems() or 0
        local perPage  = MERCHANT_ITEMS_PER_PAGE or 10
        local offset   = ((MerchantFrame.page or 1) - 1) * perPage

        for i = 1, perPage do
            local btn = FindMerchantButton(i)
            if not btn then break end
            local idx = offset + i
            if idx > numItems then
                HideOverlay(btn)
            else
                local ok, link = pcall(GetMerchantItemLink, idx)
                if ok and link then
                    ProcessItem(btn, link, GetItemQuality(link))
                else
                    HideOverlay(btn)
                end
            end
        end
    end

    for _, fn in ipairs({
        "MerchantFrame_Update",
        "MerchantFrame_UpdateMerchantInfo",
    }) do
        if _G[fn] then
            pcall(hooksecurefunc, fn, function()
                C_Timer.After(0.05, UpdateMerchantItems)
            end)
        end
    end

    if MerchantFrame then
        MerchantFrame:HookScript("OnShow", function()
            C_Timer.After(0.1, UpdateMerchantItems)
        end)
        for _, name in ipairs({
            "MerchantNextPageButton", "MerchantPrevPageButton",
            "MerchantFrameTab1", "MerchantFrameTab2",
        }) do
            local btn = _G[name]
            if btn then
                btn:HookScript("OnClick", function()
                    C_Timer.After(0.05, UpdateMerchantItems)
                end)
            end
        end
    end

    local mf = CreateFrame("Frame")
    mf:RegisterEvent("MERCHANT_UPDATE")
    mf:RegisterEvent("MERCHANT_FILTER_ITEM_UPDATE")
    mf:SetScript("OnEvent", function()
        C_Timer.After(0.1, UpdateMerchantItems)
    end)
end

-- ── Retired: World Map Coordinates (audit Q1, v1.17.9) ───────
-- WoW 12.1 ships its own readout (Options > Interface, map coordinates section; CVars
-- worldMapShowPlayerCoords / worldMapShowCursorCoords,
-- WorldMapCoordsPanelMixin in Blizzard_WorldMapTemplates.lua). Ours duplicated it and was
-- less correct: its player numbers came from the zone you stand in even while the map showed
-- another one, and it hid the map's quest-log toggle until /reload. So it is gone, and a
-- player who had ours on is handed Blizzard's, once.
--
-- ⚠ The keys are cleared only AFTER the CVars are written. At a /reload in combat the write
-- waits on the combat queue; clearing first would lose the intent if the player logged out
-- before combat ended. Running again is harmless: with the keys gone there is nothing to do.
local function RetireWorldMapCoords()
    if not db or db.showMapCoords == nil and db.mapCoordsPos == nil then return end
    if db.showMapCoords ~= true then
        db.showMapCoords, db.mapCoordsPos = nil, nil
        return
    end
    VUI.CombatQueue.Add(function()
        local cv  = _G.C_CVar
        local set = cv and cv.SetCVar
        if set then
            pcall(set, "worldMapShowPlayerCoords", "1")
            pcall(set, "worldMapShowCursorCoords", "1")
        end
        db.showMapCoords, db.mapCoordsPos = nil, nil
        VUI.Print("Quality of Life", "Map coordinates now use WoW's own option "
            .. "(Options > Interface) and have been turned on for you.")
    end)
end

-- ── Retired: Minimap Coordinates (v1.17.19) ─────────────────
-- WoW 12.1.5 ships its own readout under the minimap (Options > Interface, map coordinates
-- section; CVar minimapShowPlayerCoords, MinimapPlayerCoordsMixin in
-- Blizzard_Minimap/Mainline/Minimap.lua). It reads the same C_Map position at the same 10 Hz
-- ours did, so ours is gone and a player who had it on is handed Blizzard's, once. Same shape
-- and same combat-queue ordering as RetireWorldMapCoords above.
local function RetireMinimapCoords()
    if not db or db.showMinimapCoords == nil then return end
    if db.showMinimapCoords ~= true then
        db.showMinimapCoords = nil
        return
    end
    VUI.CombatQueue.Add(function()
        local cv  = _G.C_CVar
        local set = cv and cv.SetCVar
        if set then pcall(set, "minimapShowPlayerCoords", "1") end
        db.showMinimapCoords = nil
        VUI.Print("Quality of Life", "Minimap coordinates now use WoW's own option "
            .. "(Options > Interface) and have been turned on for you.")
    end)
end

-- ── Feature: AFK Screen ─────────────────────────────────────
-- Cinematic AFK overlay: hides all UI, shows character info
-- (name, level, item level, zone) with a slow camera orbit
-- to minimise OLED burn-in.
-- Triggered by PLAYER_FLAGS_CHANGED → UnitIsAFK("player").
-- Dismissed when AFK flag clears (any input), OR instantly on
-- PLAYER_STARTED_MOVING — see the fast-path note at that handler.
-- ─────────────────────────────────────────────────────────────
local afkOverlay          -- the fullscreen frame (created once, reused)
local afkClockTicker      -- 30s timer for real-world clock refresh
local afkActive = false   -- guard against re-entry

local AFK_REVEAL_POLL_RATE = 0.2   -- 5 Hz, AFK-only
-- Strata the overlay drops to while something is revealed. Panels are MEDIUM and
-- up, and the overlay sits at FULLSCREEN_DIALOG, so a revealed panel would render
-- BEHIND it. We lower the overlay rather than raise the panel: setting strata on a
-- UIPanel-managed frame fights the panel manager, which owns strata and produces
-- drift and flicker (documented landmine). BACKGROUND is chosen as the safest
-- floor — it is above WorldFrame (strata WORLD), so the overlay still covers the
-- 3D scene, and below every panel regardless of that panel's own strata. Nothing
-- is lost by being under the rest of the UI because the rest of the UI is at
-- alpha 0 and does not render at all.
local AFK_OVERLAY_STRATA     = "FULLSCREEN_DIALOG"
local AFK_OVERLAY_LOW_STRATA = "BACKGROUND"

-- Frames not registered in UIPanelWindows, so not covered by that enumeration.
local AFK_EXTRA_FRAMES = {
    "ContainerFrameCombinedBags",
    "GameMenuFrame",
    "ChatFrame1EditBox",
    -- The controller's Main Menu radial and its arrow are UIParent's children too (forever Blizzard_Gamepad/UI/
    -- Radials/GamepadRadial.xml:119, Blizzard_GamepadSmartNavigation/SmartNavigation.xml:59), so the blanket hid
    -- them: the radial did not show on the AFK screen (owner-measured 2026-12-14, audit Q14). Revealed only while
    -- Blizzard shows them.
    "GamepadRadial",
    "SmartNavigation",
}
for i = 1, 13 do
    AFK_EXTRA_FRAMES[#AFK_EXTRA_FRAMES + 1] = "ContainerFrame" .. i
end

local function AFK_CreateOverlay()
    if afkOverlay then return afkOverlay end

    local f = CreateFrame("Frame", "VeritasUI_AFKScreen", UIParent)
    f:SetAllPoints(UIParent)
    f:SetFrameStrata(AFK_OVERLAY_STRATA)
    f:SetFrameLevel(500)
    f:SetIgnoreParentAlpha(true)
    -- Keyboard is deliberately NOT captured (no EnableKeyboard). Dismissal is
    -- driven by PLAYER_FLAGS_CHANGED + the fallback poll, never by keystrokes,
    -- so capturing input added nothing — and the old OnKeyDown handler's
    -- SetPropagateKeyboardInput(true) is combat-protected (10.1.5+): a mob
    -- attacking the AFK player put us in combat, and the wake-up keypress
    -- then triggered a blocked-action error — and, if it was the session's
    -- first overlay keypress, the key was swallowed (propagation still at its
    -- default false), so the player couldn't move to clear AFK. With no
    -- keyboard capture, every key reaches the game directly.
    f:Hide()

    -- ── Vignette overlay ──
    -- Four edge gradients converging inward for a soft cinematic frame.
    -- Each strip is a percentage of the screen dimension and fades from
    -- dark edge to transparent interior.
    local VIG_ALPHA = 0.85

    -- Bottom
    local vigB = f:CreateTexture(nil, "BACKGROUND")
    vigB:SetTexture("Interface/Buttons/WHITE8x8")
    vigB:SetGradient("VERTICAL",
        CreateColor(0, 0, 0, VIG_ALPHA),
        CreateColor(0, 0, 0, 0))
    vigB:SetPoint("BOTTOMLEFT")
    vigB:SetPoint("BOTTOMRIGHT")

    -- Top
    local vigT = f:CreateTexture(nil, "BACKGROUND")
    vigT:SetTexture("Interface/Buttons/WHITE8x8")
    vigT:SetGradient("VERTICAL",
        CreateColor(0, 0, 0, 0),
        CreateColor(0, 0, 0, VIG_ALPHA))
    vigT:SetPoint("TOPLEFT")
    vigT:SetPoint("TOPRIGHT")

    -- Left
    local vigL = f:CreateTexture(nil, "BACKGROUND")
    vigL:SetTexture("Interface/Buttons/WHITE8x8")
    vigL:SetGradient("HORIZONTAL",
        CreateColor(0, 0, 0, VIG_ALPHA * 0.6),
        CreateColor(0, 0, 0, 0))
    vigL:SetPoint("TOPLEFT")
    vigL:SetPoint("BOTTOMLEFT")

    -- Right
    local vigR = f:CreateTexture(nil, "BACKGROUND")
    vigR:SetTexture("Interface/Buttons/WHITE8x8")
    vigR:SetGradient("HORIZONTAL",
        CreateColor(0, 0, 0, 0),
        CreateColor(0, 0, 0, VIG_ALPHA * 0.6))
    vigR:SetPoint("TOPRIGHT")
    vigR:SetPoint("BOTTOMRIGHT")

    -- Single OnSizeChanged handler sizes all four vignette strips.
    -- Also called explicitly on Show to handle the case where the frame
    -- is already at its final size (SetAllPoints resolves immediately)
    -- and OnSizeChanged never fires.
    local function SizeVignettes(w, h)
        if not w or w == 0 then return end
        vigB:SetHeight(h * 0.25)
        vigT:SetHeight(h * 0.25)
        vigL:SetWidth(w * 0.20)
        vigR:SetWidth(w * 0.20)
    end
    f:HookScript("OnSizeChanged", function(_, w, h) SizeVignettes(w, h) end)
    f:HookScript("OnShow", function(self) SizeVignettes(self:GetSize()) end)

    -- ── Info cluster (bottom-center) ──
    local cluster = CreateFrame("Frame", nil, f)
    cluster:SetPoint("BOTTOM", f, "BOTTOM", 0, 60)
    cluster:SetSize(400, 80)

    -- Character name — class-coloured, large
    local nameText = cluster:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    nameText:SetPoint("BOTTOM", cluster, "BOTTOM", 0, 24)
    nameText:SetJustifyH("CENTER")
    nameText:SetShadowColor(0, 0, 0, 1)
    nameText:SetShadowOffset(2, -2)
    f._nameText = nameText

    -- Level · Item Level · Zone — subdued white
    local infoText = cluster:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    infoText:SetPoint("TOP", nameText, "BOTTOM", 0, -4)
    infoText:SetJustifyH("CENTER")
    infoText:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
    infoText:SetShadowColor(0, 0, 0, 1)
    infoText:SetShadowOffset(1, -1)
    f._infoText = infoText

    -- Real-world clock — dim gray, below info line
    local clockText = cluster:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    clockText:SetPoint("TOP", infoText, "BOTTOM", 0, -6)
    clockText:SetJustifyH("CENTER")
    clockText:SetTextColor(GRAY_FONT_COLOR:GetRGB())
    clockText:SetShadowColor(0, 0, 0, 1)
    clockText:SetShadowOffset(1, -1)
    f._clockText = clockText

    -- No input scripts: mouse is not captured (EnableMouse stays false) and
    -- keyboard is not captured (see the note at frame creation), so movement
    -- keys and clicks all fall through to the game untouched.

    afkOverlay = f
    return f
end

-- Blizzard's own clock text (GameTimeUtil.lua:77-80): follows the player's 24-hour setting and
-- writes "7:30 PM", not "07:30 PM". os.date was hard-wired to 12-hour with a leading zero (audit Q3).
local function AFK_ClockText()
    if GameTime_GetLocalTime then
        local ok, s = pcall(GameTime_GetLocalTime, true)
        if ok and type(s) == "string" then return s end
    end
    return date("%I:%M %p")
end

local function AFK_RefreshInfo()
    if not afkOverlay then return end

    -- Character name in class colour
    local name = UnitName("player") or "Unknown"
    local _, classFile = UnitClass("player")
    local cc = C_ClassColor and C_ClassColor.GetClassColor(classFile)
    if cc then
        afkOverlay._nameText:SetText(cc:WrapTextInColorCode(name))
    else
        afkOverlay._nameText:SetText(name)
    end

    -- Level · ilvl · zone
    local level = UnitLevel("player") or "?"
    local ilvlStr = "—"
    local ok, _, equipped = pcall(GetAverageItemLevel)
    if ok and equipped then
        -- equipped may be a secret value; guard the format call
        local fmtOk, s = pcall(format, "%.0f", equipped)
        if fmtOk then ilvlStr = s end
    end

    local zone = GetZoneText() or ""
    local subZone = GetSubZoneText() or ""
    local zoneDisplay = zone
    if subZone ~= "" and subZone ~= zone then
        zoneDisplay = subZone .. ", " .. zone
    end

    -- Build info line; omit zone segment if zone data is unavailable
    -- (loading screen, instance transition) to avoid a trailing separator.
    local parts = {}
    -- Blizzard's translated labels, so a non-English client does not get English here.
    parts[#parts + 1] = (LEVEL or "Level") .. " " .. tostring(level)
    if VUI.IS_FOREVER then
        -- WoW Forever (v1.77.0, owner): no item level there as Retail has it; your guild rank and guild instead,
        -- in Blizzard's "<rank> of <guild>" (GUILD_TEMPLATE, as Show Guild Rank in Tooltips writes it). No guild:
        -- left out.
        local okG, guild, rank = pcall(_G.GetGuildInfo, "player")
        if okG and type(guild) == "string" and guild ~= "" and not (issecretvalue and issecretvalue(guild)) then
            if type(rank) == "string" and rank ~= "" then
                parts[#parts + 1] = (_G.GUILD_TEMPLATE or "%s of %s"):format(rank, guild)
            else
                parts[#parts + 1] = guild
            end
        end
    else
        parts[#parts + 1] = (STAT_AVERAGE_ITEM_LEVEL or "Item Level") .. " " .. ilvlStr
    end
    if zoneDisplay ~= "" then
        parts[#parts + 1] = zoneDisplay
    end
    afkOverlay._infoText:SetText(table.concat(parts, "  ·  "))

    -- Clock
    afkOverlay._clockText:SetText(AFK_ClockText())
end

-- ── AFK panel reveal ─────────────────────────────────────────
-- Let the player actually USE the UI while the AFK screen is up, without
-- dropping the screen and without capturing a single keystroke.
--
-- The whole feature is a visibility problem, not an input problem. AFK_Enter
-- hides the UI with UIParent:SetAlpha(0), and alpha 0 leaves children fully
-- FUNCTIONAL — so pressing C already opens the character sheet, B already opens
-- the bags and Enter already focuses chat. They are simply transparent. Making
-- one visible is the same lever the overlay uses on itself: SetIgnoreParentAlpha.
--
-- ⚠ Deliberately NO keyboard capture. EnableKeyboard / SetPropagateKeyboardInput
-- on a fullscreen insecure overlay is combat-protected and was removed in v1.9.2
-- for breaking the player's ability to move (see the AFK_CreateOverlay comment
-- and the matching landmine). Nothing here reintroduces it: we only observe
-- frames, never input.
--
-- Detection is a poll rather than per-frame hooks. Hooks would need separate
-- coverage for UIPanel frames, the container frames, the chat edit box and the
-- Escape menu, and would still miss anything new; the poll needs no maintenance
-- and self-corrects. Same reasoning as VUI.HookHoverFade. It runs ONLY while the
-- AFK screen is up, and SetIgnoreParentAlpha is called only on a transition.
--
-- NOTE on interaction with Interface: SetIgnoreParentAlpha bypasses the PARENT's
-- alpha, not the frame's own. A chat tab Interface has faded to alpha 0 stays
-- invisible, which is correct — we are undoing our own UIParent blanket, not
-- overriding another feature's deliberate choice.
local afkRevealed = {}     -- [frame] = true while we are overriding its alpha
-- .ticker = the 5 Hz panel poll; .SyncTips/.StartTips/.StopTips = the tooltip reveal below.
-- One table rather than separate locals: this file's main chunk is at Lua's 200-locals limit
-- (landmine 117), so the tooltip code also lives in an IIFE.
local AFKReveal = {}

-- A protected frame's alpha can't be changed by an AddOn in combat; it is left until combat ends (AFKReveal.Locked).
function AFKReveal.Locked(f)
    return InCombatLockdown() and f.IsProtected and f:IsProtected()
end

local function AFK_Reveal(f)
    if not (f and f.SetIgnoreParentAlpha) or afkRevealed[f] or AFKReveal.Locked(f) then return end
    afkRevealed[f] = true
    pcall(f.SetIgnoreParentAlpha, f, true)
end

local function AFK_Unreveal(f)
    if not (f and afkRevealed[f]) or AFKReveal.Locked(f) then return end
    afkRevealed[f] = nil
    pcall(f.SetIgnoreParentAlpha, f, false)
end

-- Revert every override. MUST run on AFK exit: leaving SetIgnoreParentAlpha(true)
-- on a Blizzard frame would make it ignore future alpha changes entirely, which
-- would silently break the next AFK session and Interface's fades.
local function AFK_UnrevealAll()
    for f in pairs(afkRevealed) do
        pcall(f.SetIgnoreParentAlpha, f, false)
        afkRevealed[f] = nil   -- clearing an existing key mid-pairs is legal
    end
end

local function AFK_SyncOverlayStrata()
    if not afkOverlay then return end
    if next(afkRevealed) ~= nil then
        if afkOverlay._afkLowered then return end
        afkOverlay._afkLowered = true
        afkOverlay:SetFrameStrata(AFK_OVERLAY_LOW_STRATA)
    elseif afkOverlay._afkLowered then
        afkOverlay._afkLowered = nil
        afkOverlay:SetFrameStrata(AFK_OVERLAY_STRATA)
    end
end

-- Tooltips are children of UIParent too, so the alpha-0 blanket hides them along with
-- everything else (owner, 2026-10-31: "I can see windows but I can't see tooltips"). A tooltip
-- is shown only when the thing it describes is visible: its owner, or one of the owner's
-- parents, is a frame we revealed. So hovering a bag slot or a chat link shows it, while
-- hovering the hidden action bars still shows nothing; a unit in the world shows since v1.77.0
-- (WorldTip). ItemRefTooltip
-- (a clicked chat link) is a window the player opened, so it shows whenever it is shown.
-- The comparison tooltips are owned by the tooltip they compare against, so they follow it;
-- they come after their owners in this list so their owner is already decided.
;(function()
    local TOOLTIPS = {
        "GameTooltip", "ItemRefTooltip",
        "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2",
    }
    local watcher

    local function OwnerRevealed(tip)
        local ok, owner = pcall(tip.GetOwner, tip)
        if not ok then return false end
        for _ = 1, 40 do
            if not owner then return false end
            if owner ~= tip and afkRevealed[owner] then return true end
            local okP, parent = pcall(owner.GetParent, owner)
            if not okP then return false end
            owner = parent
        end
        return false
    end

    -- ⚠ v1.77.0 (owner's request): a tooltip for something in the WORLD -- a player, NPC or object -- shows too.
    -- MEASURED (owner's /qol afkprobe, Forever, 2026-11-07): such a tooltip is owned by UIParent while no frame is
    -- under the mouse (GetMouseFoci()[1] nil); hovering the hidden player frame or a hidden bar has that frame under
    -- the mouse and as the owner, so those stay hidden as before.
    -- ⚠ RE-MEASURED (owner's /qol afkprobe, Forever 1.60.1.70888, 2026-11-12): over the world GetMouseFoci()[1] is now
    -- WorldFrame, not nil, so every world tooltip stayed hidden. WorldFrame is the 3D world itself, so it counts as
    -- "no frame". Owner still UIParent for NPCs, players and objects.
    local function WorldTip(tip)
        local ok, owner = pcall(tip.GetOwner, tip)
        if not (ok and owner == UIParent) then return false end
        local foci = GetMouseFoci and GetMouseFoci()
        local over = foci and foci[1]
        return over == nil or over == _G.WorldFrame
    end

    -- Returns true when any tooltip changed, so the caller can resync the overlay strata.
    function AFKReveal.SyncTips()
        local changed = false
        for _, name in ipairs(TOOLTIPS) do
            local tip = _G[name]
            if tip and tip.IsShown then
                local want = tip:IsShown()
                    and (name == "ItemRefTooltip" or OwnerRevealed(tip) or (name == "GameTooltip" and WorldTip(tip)))
                if want and not afkRevealed[tip] then AFK_Reveal(tip); changed = true
                elseif not want and afkRevealed[tip] then AFK_Unreveal(tip); changed = true end
            end
        end
        return changed
    end

    -- Tooltips appear the moment the mouse rests on something, so they are checked every
    -- frame rather than on the 5 Hz poll (a 0.2 s late tooltip is visibly late).
    function AFKReveal.StartTips(onChange)
        if not watcher then watcher = CreateFrame("Frame") end
        watcher:SetScript("OnUpdate", function()
            if AFKReveal.SyncTips() then onChange() end
        end)
    end

    function AFKReveal.StopTips()
        if watcher then watcher:SetScript("OnUpdate", nil) end
    end
end)()

local function AFK_ScanPanels()
    if not afkActive then return end

    -- Every UIPanel-managed frame. Enumerated from Blizzard's own registry so
    -- Character, Spellbook, Collections, Map, Bank, Merchant — and VeritasUI's own
    -- Priority Rotation / Advanced Options windows — are all covered with no list
    -- to maintain here.
    if UIPanelWindows then
        for name in pairs(UIPanelWindows) do
            local f = _G[name]
            if f and f.IsShown then
                if f:IsShown() then AFK_Reveal(f) else AFK_Unreveal(f) end
            end
        end
    end

    for _, name in ipairs(AFK_EXTRA_FRAMES) do
        local f = _G[name]
        if f and f.IsShown then
            if f:IsShown() then AFK_Reveal(f) else AFK_Unreveal(f) end
        end
    end
    -- Unnamed UIParent children of ours (Lib VUI.AfkRevealFrames): our Main Menu radial entries and the AddOns pick
    -- list were hidden by the blanket like Blizzard's radial (owner-measured 2026-12-14, audit Q14).
    for _, f in ipairs(VUI.AfkRevealFrames or {}) do
        if f.IsShown then
            if f:IsShown() then AFK_Reveal(f) else AFK_Unreveal(f) end
        end
    end

    -- Chat is driven by the EDIT BOX, not by the chat windows' own state: the
    -- windows are always shown, so keying off IsShown would reveal them for the
    -- entire AFK session. Pressing Enter opens the edit box and brings the
    -- conversation with it; sending (or Escape) closes the edit box and both go
    -- away again on the next tick.
    local eb = _G.ChatFrame1EditBox
    local typing = eb and eb.IsShown and eb:IsShown() and true or false
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local cf = _G["ChatFrame" .. i]
        if cf and cf.IsShown then
            if typing and cf:IsShown() then AFK_Reveal(cf) else AFK_Unreveal(cf) end
        end
    end
    -- The Social button belongs with the chat window but is UIParent's child, not the chat window's (MEASURED, owner's
    -- /qol afkprobe 2026-11-07: QuickJoinToastButton < UIParent, while the chat buttons sit under ChatFrame1), so it
    -- stayed hidden while they showed. It comes back with the main chat window and keeps its own alpha (Blizzard's,
    -- or Interface's chat fade), as the chat buttons do.
    local social, cf1 = _G.QuickJoinToastButton, _G.ChatFrame1
    if social and social.IsShown then
        if cf1 and afkRevealed[cf1] and social:IsShown() then AFK_Reveal(social) else AFK_Unreveal(social) end
    end

    AFKReveal.SyncTips()
    AFK_SyncOverlayStrata()
end

local function AFK_StartReveal()
    if AFKReveal.ticker then return end
    AFK_ScanPanels()   -- immediate first pass, so an already-open panel appears at once
    AFKReveal.ticker = C_Timer.NewTicker(AFK_REVEAL_POLL_RATE, AFK_ScanPanels)
    AFKReveal.StartTips(AFK_SyncOverlayStrata)
end

local function AFK_StopReveal()
    if AFKReveal.ticker then AFKReveal.ticker:Cancel(); AFKReveal.ticker = nil end
    AFKReveal.StopTips()
    AFK_UnrevealAll()
    if afkOverlay and afkOverlay._afkLowered then
        afkOverlay._afkLowered = nil
        afkOverlay:SetFrameStrata(AFK_OVERLAY_STRATA)
    end
end

-- ── AFK jump watch ───────────────────────────────────────────
-- A jump in place does not fire PLAYER_STARTED_MOVING (the owner saw walking dismiss the screen
-- at once while jumping waited the 1-2 s server round-trip for PLAYER_FLAGS_CHANGED), so jumping
-- is read directly: IsFalling() is true while airborne, rising or falling (UnitDocumentation.lua
-- "IsFalling"; Blizzard's own UI reads it, e.g. PaperDollFrame.lua). A read-only poll, AFK-only.
-- The jump key's own function (JumpOrAscendStart, Bindings_Standard.xml:53-55) is deliberately
-- NOT hooked: code of ours on Blizzard's movement path is what this suite has learned not to add.
-- Only a grounded -> airborne change counts, so going AFK in mid-air does not dismiss at once.
local AFK_JUMP_POLL_RATE = 0.1
local afkJumpTicker
local AFK_Exit   -- forward: the jump watch, started in AFK_Enter, calls it

-- Set when WE drop the screen ahead of the server (walking or jumping); cleared the moment the
-- AFK flag is seen off. Without it the 5 s fallback poll, landing in the 1-2 s before the server
-- clears the flag, still reads UnitIsAFK == true and brings the screen straight back.
local afkAwaitingServerClear = false
local function AFK_DismissLocally()
    if not afkActive then return end
    afkAwaitingServerClear = true
    AFK_Exit()
end

local function AFK_StartJumpWatch()
    if afkJumpTicker or not IsFalling then return end
    local grounded = false
    afkJumpTicker = C_Timer.NewTicker(AFK_JUMP_POLL_RATE, function()
        if not afkActive then return end
        local ok, falling = pcall(IsFalling, "player")
        if not ok or (issecretvalue and issecretvalue(falling)) then return end
        if not falling then
            grounded = true
        elseif grounded then
            AFK_DismissLocally()
        end
    end)
end

local function AFK_StopJumpWatch()
    if afkJumpTicker then afkJumpTicker:Cancel(); afkJumpTicker = nil end
end

local function AFK_Enter()
    if afkActive or afkAwaitingServerClear then return end
    if not db or not VUI.QoL_Live("afkScreen") then return end
    afkActive = true

    local overlay = AFK_CreateOverlay()

    -- Hide all standard UI
    UIParent:SetAlpha(0)

    -- MinimapCluster has SetIgnoreParentAlpha(true) in Blizzard code,
    -- so UIParent:SetAlpha(0) doesn't reach it.  Hide it explicitly.
    -- Save pre-AFK visibility so AFK_Exit restores the exact prior state
    -- rather than force-showing something another addon may have hidden.
    if MinimapCluster then
        afkOverlay._minimapWasShown = MinimapCluster:IsShown()
        MinimapCluster:Hide()
    end

    -- Mark the UI as ours-and-hidden so a crash while AFK can be recovered at
    -- the next login. AFK_Exit clears it, so a clean exit leaves nothing to undo.
    if cdb then cdb.afkUIDirty = true end

    -- Refresh info and show
    AFK_RefreshInfo()
    overlay:Show()

    -- Start slow camera orbit (pcall-guarded: may fail in cinematics or vehicle sequences).
    pcall(MoveViewRightStart, 0.03)

    -- Watch for panels the player opens while the screen is up, so they become
    -- visible instead of being invisible-but-functional. See AFK_ScanPanels.
    AFK_StartReveal()
    AFK_StartJumpWatch()

    -- Clock refresh every 30s
    if afkClockTicker then afkClockTicker:Cancel() end
    afkClockTicker = C_Timer.NewTicker(30, function()
        if afkOverlay and afkOverlay:IsShown() then
            afkOverlay._clockText:SetText(AFK_ClockText())
        end
    end)
end

function AFK_Exit()
    if not afkActive then return end
    afkActive = false
    AFK_StopJumpWatch()

    -- Stop camera orbit
    pcall(MoveViewRightStop)

    -- Drop every SetIgnoreParentAlpha override first. Ordered before the alpha
    -- restore deliberately: an override left in place would make that frame ignore
    -- alpha changes for the rest of the session, breaking the next AFK screen and
    -- Interface's fades.
    AFK_StopReveal()

    -- Restore UI; only show MinimapCluster if it was visible before AFK started.
    UIParent:SetAlpha(1)
    if MinimapCluster then
        if afkOverlay and afkOverlay._minimapWasShown then
            MinimapCluster:Show()
            -- ⚠ Hiding the cluster ran the mail icon's OnHide, which hides its envelope
            -- (MiniMapMailFrameMixin:ResetMailIcon, Blizzard_Minimap/Mainline/Minimap.lua:499-525);
            -- only new mail or the mail animation's finish shows it again, so the slot came back
            -- blank with its tooltip (audit Q5). Show it the way that finish does (:547-548).
            local ind = MinimapCluster.IndicatorFrame
            local mail = ind and ind.MailFrame
            if mail and mail.MailIcon and mail:IsShown() and HasNewMail then
                mail.MailIcon:SetShown(HasNewMail() and true or false)
            end
        end
    end
    if cdb then cdb.afkUIDirty = false end

    -- Hide overlay
    if afkOverlay then afkOverlay:Hide() end

    -- Stop clock ticker
    if afkClockTicker then afkClockTicker:Cancel(); afkClockTicker = nil end
end

-- ── AFK Fallback Poll ──────────────────────────────────────────
-- Belt-and-suspenders: PLAYER_FLAGS_CHANGED may not fire reliably
-- for server-originated idle AFK in all Midnight builds.  A 5s poll
-- guarantees we catch the transition regardless of event delivery.
-- Cost: one pcall(UnitIsAFK,"player") every 5 seconds — negligible.
local afkPollTicker
local function AFK_StartPoll()
    if afkPollTicker then return end
    afkPollTicker = C_Timer.NewTicker(5, function()
        if not db or not VUI.QoL_Live("afkScreen") then return end
        local ok, afk = pcall(UnitIsAFK, "player")
        if not ok or (issecretvalue and issecretvalue(afk)) then return end
        if not afk then afkAwaitingServerClear = false end
        if afk and not afkActive then
            AFK_Enter()
        elseif not afk and afkActive then
            AFK_Exit()
        end
    end)
end

----------------------------------------------------------------
--  Delve — show the Nemesis Strongbox groups-remaining count
--
--  Blizzard puts the remaining Nemesis enemy-group count in the TOOLTIP of the
--  middle circular icon on the Delve plaque, so it is only readable by hovering
--  mid-run. This paints the number permanently under that icon.
--
--  ── VERIFIED FROM BLIZZARD SOURCE (wow-ui-source live, 2026-08-04) ──
--  The plaque is ONE widget, not three. It is the ScenarioHeaderDelves widget
--  (Blizzard_UIWidgetTemplateScenarioHeaderDelves.lua) living in
--  ScenarioObjectiveTracker.StageBlock.WidgetContainer -- the StageBlock whose
--  texture kit is "delves-scenario" (Blizzard_ScenarioObjectiveTracker.lua). Its
--  `spells` table drives a pool of UIWidgetBaseSpellTemplate frames parented to
--  `SpellContainer`, one per icon, each carrying its own `spellInfo` table with
--  `spellID`, `tooltip`, `text` and `stackDisplay`.
--
--  ⚠ WHY THE NUMBER IS PARSED FROM A STRING RATHER THAN READ FROM A FIELD.
--  `spellInfo.stackDisplay` is a number and would be the obvious source -- but
--  UIWidgetBaseSpellTemplateMixin:Setup shows its StackCount fontstring
--  UNCONDITIONALLY whenever `stackDisplay > 0`. The owner's screenshot shows no
--  number on any of the three icons, so every one of them has stackDisplay == 0.
--  That is a deduction from Blizzard's own code plus the observed UI, not a
--  guess: if the count were in stackDisplay, Blizzard would already be drawing
--  it and this feature would not be needed. The count exists only in the
--  tooltip text. `/qol delve` dumps the live fields so this can be re-checked if
--  Blizzard ever populates the numeric field -- at which point PREFER it.
--
--  ⚠ IDENTIFIED BY PATTERN, NOT BY INDEX. The nemesis icon is the middle one
--  today, but "index 2" rests on a single screenshot and Blizzard owns the
--  ordering. Matching the icon whose tooltip contains an "N / M" pair is
--  self-validating: the thing that identifies the icon IS the number we want,
--  so we can never label the wrong icon with a real count.
----------------------------------------------------------------

-- 0.5s: kill credit is not frame-critical and the poll only runs while a Delve
-- plaque with a matching icon is on screen. Deliberately slower than the hover
-- and AFK pollers.
local DELVE_POLL_RATE = 0.5

-- ⚠ The seeding note that used to live here still applies to the replacement key
-- below: unlike AuctionHouse's scanEngine, a user-tunable POSITION should be seeded,
-- because a stored value ought to win over a later default change. Do not "fix" either
-- offset key by adding it to a seed exemption.

-- ── Where the number sits: BLIZZARD'S OWN CORNER, not a centred glyph ──
--
-- ⚠⚠ NEW KEYS, NEW UNITS AGAIN, AND THE THIRD ORIGIN THIS FEATURE HAS USED. These are
-- insets from the icon's BOTTOM-RIGHT CORNER. The predecessors (delveCountCenterY/X)
-- measured from the icon's CENTRE, and delveCountOffsetY before them from its BOTTOM
-- EDGE. A stored 6/6 that meant "6 down and 6 right of centre" is a completely different
-- position read as a corner inset, so the old keys are DROPPED at login rather than
-- carried across -- same call as last time, same reason: silently reinterpreting a stored
-- number in new units is the AH scanEngine class of quiet wrongness.
--
-- ⚠ WHY CENTRING WAS ABANDONED, so nobody "restores" it. Centring a digit on this icon
-- could not be made exact. Three rounds of by-eye offsets each fixed one digit and left
-- another reading off-centre (the last was a per-glyph override for 1 alone), because the
-- API centres a string's METRICS BOX and no accessor exposes glyph INK bounds --
-- GetStringWidth and GetUnboundedStringWidth both report metrics. Any residual difference
-- between a glyph's ink and its advance box is therefore uncorrectable in general, and
-- dividing the icon's width by two to centre also lands on fractional pixels that round
-- per-digit. Owner-observed across v1.12.20 and the 2026-08-07 test build.
--
-- VERIFIED FROM BLIZZARD SOURCE (wow-ui-source live, 2026-08-07) -- this is Blizzard's own
-- placement for the count on THIS EXACT TEMPLATE, in both the XML and the Setup:
--     Blizzard_UIWidgetTemplateBase.xml:177-181
--         <FontString parentKey="StackCount" inherits="NumberFontNormal">
--             <Anchor point="BOTTOMRIGHT" relativeKey="$parent.Icon" x="-2" y="2"/>
--     Blizzard_UIWidgetTemplateBase.lua:511
--         self.StackCount:SetPoint("BOTTOMRIGHT", self.Icon, -2, 2);
-- A SINGLE corner anchor. No width, no justifyH, no centring, and therefore no width
-- division and no per-digit variation: the string's right edge is pinned to a fixed point,
-- so every digit lands identically by construction. Blizzard does not solve the centring
-- problem on this template -- they avoid it, and matching them is both exact and more
-- native than a centred digit ever was.
--
-- ⚠⚠ SETTLED AT 0/0 IN GAME (owner, 2026-08-15) -- the digit sits exactly ON the icon's
-- bottom-right corner, neither inset nor outset. Note what this does NOT mean: Blizzard's own
-- -2/+2 was chosen for a 36px icon, and its proportional equivalent on this 24px icon is 1.33,
-- so 0/0 is a deliberate choice near-but-not-equal to the scaled value, arrived at by eye at
-- the settled 11px font size. Do not restore -1/-1 (the pre-v1.14.13 default) and do not
-- "correct" it to Blizzard's 2/2.
--
-- ⚠ WHAT IS SOURCED HERE AND WHAT IS NOT -- the distinction cost a test round trip.
-- SOURCED: the anchoring METHOD (one BOTTOMRIGHT point, no span), which is what removed the
-- per-digit drift. OWNER-TUNED: the offsets below. Blizzard's literal -2/+2 shipped as the
-- default first on an unstated assumption that the owner's hand-dialled position was
-- equivalent to theirs; it was not -- he reported it "too close to the center". Evidence for
-- the construction is not evidence for the constants, and adopting both from one reading was
-- the error. (-1/-1 was confirmed in game 2026-08-07, then superseded by 0/0 on 2026-08-15.)
--
-- Insets are stored POSITIVE-inward (in from the right edge, up from the bottom edge) so the
-- numbers read the same as the /qol delvenudge arguments; NEGATIVE pushes the digit outside
-- the icon's bottom-right corner. 0/0 is a deliberate departure from Blizzard's inset
-- placement, in the same spirit as the checkmark departing from their 16x16 corner EarnedCheck. Do not "correct" them back to 2/2 on the grounds that Blizzard
-- uses 2/2: that exact move is what this comment exists to prevent.
local DELVE_COUNT_INSET_X = 0
local DELVE_COUNT_INSET_Y = 0

-- Per-glyph X override, keyed by the displayed count. The digit 1 alone reads further RIGHT
-- than the others and needs pulling left. The value below is the owner's, confirmed in
-- game; it is deliberately NOT restated in prose here, because the previous wording
-- named "1" and went stale the moment v1.13.4 tuned it to 3.
--
-- ⚠⚠ THIS SURVIVED THE MOVE TO CORNER ANCHORING, WHICH I PREDICTED IT WOULD NOT.
-- v1.13.0 deleted the centred design's equivalent override as "made meaningless by corner
-- anchoring", on the claim that one edge anchor makes "every digit land identically by
-- construction". That claim was wrong, and the owner falsified it immediately: the 1 still
-- hovered right. What corner anchoring actually fixed was the WIDTH DIVISION and its
-- per-digit pixel rounding. It pins the advance BOX's right edge -- it cannot touch where the
-- INK sits inside that box, and that is the one cause no accessor can measure.
--
-- ⚠ MECHANISM STILL UNMEASURED -- do not write it as fact anywhere. The consistent reading
-- is that 1's ink sits right of centre within its advance box (a smaller right side bearing
-- than the other digits), which would explain the SAME glyph needing the SAME direction of
-- correction under two completely different anchoring schemes -- centred (v1.12.20, needed
-- pulling left) and right-edge-anchored (v1.13.0, needs pulling left again). That
-- cross-scheme consistency is real evidence that the cause is the GLYPH and not the
-- construction, which is more than was known before. It is still not a measurement: nobody
-- has read Friz Quadrata's metrics, and GetStringWidth/GetUnboundedStringWidth report the
-- advance, not the ink. Treated as a per-glyph OPTICAL correction, which is standard
-- typographic practice and stays correct whether or not the reading above is right.
--
-- ⚠ X ONLY, and that is deliberate rather than an omission: all digits share a baseline and
-- none has a descender, so the vertical position is not glyph-dependent. If a vertical
-- difference is ever REPORTED, that reasoning is what to re-examine first.
--
-- ⚠ A TABLE keyed by count, so a second exception needs no new key and no new command. An
-- absent key means "use the global inset"; do not collapse this into a plain number.
local DELVE_COUNT_INSET_X_BY_COUNT = { [1] = 0 }

-- Atlases, both confirmed to RESOLVE on the live client via /qol delve (2026-08-05:
-- common-icon-checkmark 25x25, UI-Frame-IconMask 64x64) rather than trusted from
-- Blizzard's XML. The Midnight reagent-tier markers are why: those names still existed
-- but rendered the previous expansion's art.
local DELVE_CHECK_ATLAS = "common-icon-checkmark"

-- Pixels the checkmark extends past the icon on each side; NEGATIVE insets it. The owner
-- asked for it to cover the whole icon, which is a DELIBERATE departure from Blizzard's
-- own 16x16 corner EarnedCheck on this same template -- that intent still stands, this
-- knob only trims how far past the ring it spills.
--
-- ⚠ 0 (was 2, i.e. 28x28 over a 24px icon) is CONFIRMED GOOD IN GAME by the owner
-- (2026-08-07): "the checkmark looks great". Do not re-tune it as part of unrelated work.
--
-- ⚠ Sized by ANCHORING to the icon's bounds, never by SetSize. The template declares a
-- 36x36 Icon but the live Delve plaque measured 24x24 -- the layout rescales it -- so
-- any hardcoded size would be wrong on the only surface this ships to.
-- Fallback only; the live value is db.delveCheckOutset.
local DELVE_CHECK_OUTSET = 0

-- Points added to Blizzard's own number font. A DELTA rather than an absolute size, so
-- the number still tracks the client's font if Blizzard restyles it.
--
-- ⚠ Now 0 (was -1). The -1 existed because the number used to sit BELOW the icon,
-- where StackCount's size read a shade large against the plaque's other text. It sits ON
-- the icon now -- which is precisely the placement StackCount is sized for -- so that
-- rationale is void by its own terms and Blizzard's native size is correct.
-- Fallback only; the live value is db.delveFontDelta (see /qol delvesize).
--
-- ⚠⚠ THE SENTENCE ABOVE -- "it sits ON the icon now, which is precisely the placement
-- StackCount is sized for" -- IS NOW KNOWN TO BE ONLY HALF TRUE, AND THE MISSING HALF IS
-- THE ICON SIZE. MEASURED on the entrance placard 2026-08-15 via /qol delveplacard:
--
--     Blizzard's own count:  ARIALN.TTF  size 14  flags "OUTLINE"  white (1,1,1,1)
--                            anchors BOTTOMRIGHT -> BOTTOMRIGHT  -2,+2
--                            on an Icon measuring 36x36     -> ratio 14/36 = 0.389
--
-- Blizzard chose 14 FOR A 36px ICON. We inherit that absolute 14 from StackCount's font
-- object and apply it to the in-Delve plaque, whose Icon the layout RESCALES SMALLER (the
-- checkmark comment below records 24x24 measured 2026-08-05, unconfirmed since). At 24px
-- our number is 14/24 = 0.583 of the icon -- about 1.5x Blizzard's proportion; the ratio-
-- matched size would be ~9px.
--
-- ⚠ The irony is that the checkmark comment ~15 lines below already states this exact
-- principle -- "any hardcoded size would be wrong on the only surface this ships to" --
-- and solves it by ANCHORING rather than SetSize. That reasoning was never carried across
-- to the FONT size, which is the same hardcoded-absolute mistake in a different property.
--
-- ⚠⚠ BOTH HALVES NOW MEASURED (/qol delve in-Delve, 2026-08-15). The 24x24 above is
-- CONFIRMED, not stale:
--     in-Delve:  Icon 24x24, our count FRIZQT__.TTF at 13.99, stringHeight 13.9
--                -> 13.9/24 = 0.579  vs  Blizzard's 14/36 = 0.389   = 1.50x their proportion
--     ratio-matched size on a 24px icon = 9.33px, i.e. delveFontDelta about -5
--
-- ⚠ THE INSET IS A 36px CONSTANT TOO. Blizzard's -2,+2 was chosen for a 36px icon; the
-- proportional equivalent on 24px is 1.33, which is close to the owner's hand-dialled x=1.
-- So "correct the inset to Blizzard's 2" would move it AWAY from proportional truth.
--
-- ⚠⚠ SETTLED IN GAME AT -3, NOT THE RATIO-MATCHED -5 (owner, 2026-08-15): "in keeping with
-- the spirit without sacrificing visibility". That is 11px on a 24px icon = ratio 0.458
-- against Blizzard's 0.389 -- deliberately larger than proportional, because a proportionally
-- exact 9px digit was not legible enough on a 24px icon at normal viewing distance.
--
-- ⚠ DO NOT "CORRECT" THIS TO 0.389 OR TO -5. The ratio arithmetic was the tool for finding the
-- right neighbourhood, not the answer -- matching Blizzard's proportion and reading well at
-- 24px turned out to be different goals, and legibility won on the surface that ships. This is
-- the same trap as the inset: evidence for a construction is not evidence for its constants.
--
-- ⚠ Still stored as a DELTA off StackCount's live base, so a Blizzard restyle still carries
-- through. A ratio-of-icon-height implementation was considered and NOT built: the in-Delve
-- Icon has now measured 24x24 twice (2026-08-05 and 2026-08-15), so it would add a division
-- and per-icon rounding to solve a rescaling nobody has ever observed.
local DELVE_COUNT_FONT_DELTA = -3

-- Outline weight for the number. WoW has NO bold flag: SetFont's flags argument takes
-- OUTLINE / THICKOUTLINE / MONOCHROME and combinations, never a weight, so a heavier
-- outline is the native way to make a number read bolder. THICKOUTLINE is what Blizzard
-- itself uses on nameplate and floating-damage numbers.
-- Set back to "OUTLINE" if it ever reads too heavy at this size.
local DELVE_COUNT_OUTLINE = "OUTLINE"

-- The number's colour. WHITE, unconditionally, and NOT a count-based ramp.
--
-- ⚠ THIS REPLACES A FOUR-STEP COLOUR RAMP (4 red / 3 orange / 2 yellow / 1 green) that
-- shipped from 2026-08-05. Removed at the owner's request 2026-08-07 along with the scrim:
-- once the digit moved to Blizzard's own corner it reads as a stack badge, and a stack
-- badge that changes colour is not something the default UI does anywhere. Do not
-- reintroduce the ramp as a "nice to have" -- it was deliberately dropped, not lost.
--
-- VERIFIED FROM BLIZZARD SOURCE (wow-ui-source live, 2026-08-07): this is what Blizzard's
-- own count on this template is coloured. Their Setup NEVER calls SetTextColor on
-- StackCount (Blizzard_UIWidgetTemplateBase.lua around 507-548 sets only the point, the
-- text and the shown state), so it renders in the colour its font object declares --
-- NumberFontNormal, which is HIGHLIGHT_FONT_COLOR (Blizzard_Fonts_Shared FontStyles.xml
-- :389-391). So the global below is not "white by taste", it is the exact colour Blizzard
-- draws this number in.
--
-- Literal fallback because we set the colour explicitly rather than inheriting the font
-- object: the face and size come from the plaque's own Text, so nothing would supply the
-- colour if the global were missing.
local DELVE_COUNT_COLOR_GLOBAL = "HIGHLIGHT_FONT_COLOR"

local function DelveCountColor()
    local obj = _G[DELVE_COUNT_COLOR_GLOBAL]
    if type(obj) == "table" and obj.r and obj.g and obj.b then
        return obj.r, obj.g, obj.b
    end
    return 1, 1, 1
end

local delveTicker
local delveWarnedNoFont = false
-- Forward-declared: DelveCountString references it, and a local declared BELOW a
-- referencing function binds as a nil global (the /way trap).
local DelveAnchorCount

-- Locate the live Delve plaque's icon frames. Every level is guarded: this is a
-- Blizzard layout we do not own, and a restructure must cost us the feature
-- rather than throw inside their tracker's update.
--
-- ⚠ SEARCHED BY SHAPE, NOT BY PATH -- and that is a CORRECTION, not a flourish.
-- v1.12.15 looked only in ScenarioObjectiveTracker.StageBlock.WidgetContainer and
-- found nothing, because Blizzard's XML declares THREE sibling widget containers
-- (StageBlock.WidgetContainer, TopWidgetContainerBlock.WidgetContainer and
-- BottomWidgetContainerBlock.WidgetContainer) and the Delve header lives in one of
-- the others. I picked one of three by inference and shipped it.
--
-- Rather than swap in a different hardcoded path -- a one-in-three guess again --
-- this walks the tracker's descendants for the SHAPE the plaque actually has: a
-- frame with a `SpellContainer` whose children carry `spellInfo`. That is
-- self-validating (the thing we search for is the thing we need) and it survives
-- Blizzard moving the widget between containers, which is exactly what caught us.
local DELVE_SEARCH_DEPTH = 6
local delveCachedWidget

local function DelveSpellsFromWidget(w)
    if type(w) ~= "table" then return nil end
    -- A widget Blizzard has hidden or released back to its pool is not a plaque.
    -- Without this the cache can outlive the Delve: the frames still answer
    -- GetChildren after release, so a stale widget would keep validating.
    if w.IsShown and not w:IsShown() then return nil end
    local sc = w.SpellContainer
    if not (sc and sc.GetChildren) then return nil end
    local spells = { sc:GetChildren() }
    if #spells == 0 then return nil end
    -- Require the spellInfo shape: a SpellContainer alone could belong to another
    -- scenario header, and labelling someone else's icons would be worse than
    -- showing nothing.
    for i = 1, #spells do
        if spells[i] and spells[i].spellInfo then return spells end
    end
    return nil
end

-- Parameter is `node`, not `frame`: `frame` is this file's module-wide event frame
-- and shadowing it inside a recursive walk is exactly the kind of confusion that
-- reads fine and then bites during a later edit.
local function DelveFindWidget(node, depth)
    if not node or depth > DELVE_SEARCH_DEPTH or not node.GetChildren then return nil end
    if DelveSpellsFromWidget(node) then return node end
    local kids = { node:GetChildren() }
    for i = 1, #kids do
        local found = DelveFindWidget(kids[i], depth + 1)
        if found then return found end
    end
    return nil
end

local function DelveSpellFrames()
    -- The tracker itself going away (leaving the Delve, a UI reload of the module)
    -- invalidates any cached widget outright -- checked BEFORE the fast path, so a
    -- released frame that still answers GetChildren cannot keep the cache alive.
    local root = _G.ScenarioObjectiveTracker or _G.ObjectiveTrackerFrame
    if not root then delveCachedWidget = nil; return nil end

    -- Fast path: re-validate the cached widget instead of re-walking every tick.
    local spells = delveCachedWidget and DelveSpellsFromWidget(delveCachedWidget)
    if spells then return spells end

    delveCachedWidget = nil
    -- Roots tried in order. The scenario module is where the plaque lives today;
    -- the manager frame is a cheap hedge against Blizzard reparenting it, and
    -- costs one nil check when absent.
    local roots = { _G.ScenarioObjectiveTracker, _G.ObjectiveTrackerFrame }
    for i = 1, #roots do
        local w = DelveFindWidget(roots[i], 1)
        if w then
            delveCachedWidget = w
            return DelveSpellsFromWidget(w)
        end
    end
    return nil
end

-- Pull the REMAINING count out a tooltip carrying an "N / M" pair.
-- Returns nil when the tooltip has no such pair, which is how non-nemesis icons
-- are rejected. Only the first number is used -- the owner asked for a bare
-- countdown (4, 3, 2, 1, 0), not a fraction.
--
-- ⚠ Takes the LAST pair, not the first. The observed tooltip contains exactly
-- one ("Enemy groups remaining: 4 / 4"), but that is a SINGLE sample of a
-- localized, server-authored string: the prose paragraphs above it could
-- legitimately contain another fraction, and a counter is conventionally the
-- trailing line. Anchoring to the first match would silently report a number
-- lifted out of a sentence. Neither choice is provably right, so this takes the
-- one that fails more gracefully -- and says so rather than looking deliberate.
-- Where the count text actually lives.
--
-- ⚠ MEASURED, NOT ASSUMED (/qol delve on a live Delve, 2026-08-04):
-- spellInfo.tooltip is EMPTY ("") on all three icons, and so is spellInfo.text.
-- v1.12.15 read spellInfo.tooltip and therefore had nothing to parse. Blizzard's
-- own UIWidgetBaseSpellTemplateMixin:OnEnter explains why:
--     local shouldUseSpellOrLootObjectTooltip = not self.tooltip or self.tooltip == "";
--     ... EmbeddedItemTooltip:SetSpellByID(self.spellID, false, true);
-- i.e. when the widget string is empty the tooltip is rendered FROM THE SPELL, so
-- the "Enemy groups remaining: N / M" line is the spell's DESCRIPTION, which the
-- server fills with the live value.
--
-- The widget string is still preferred when present: Blizzard prefers it too, and a
-- future patch could start supplying it.
local function DelveCountText(info)
    if type(info) ~= "table" then return nil end
    if type(info.tooltip) == "string" and info.tooltip ~= "" then
        return info.tooltip
    end
    local id = info.spellID
    if type(id) ~= "number" or not C_Spell then return nil end

    -- A description can be empty until the spell's data is cached. Ask once and let
    -- the next poll tick pick it up -- no event plumbing needed, because we are
    -- already polling.
    if C_Spell.GetSpellDescription then
        local ok, desc = pcall(C_Spell.GetSpellDescription, id)
        if ok and type(desc) == "string" and desc ~= "" then return desc end
    end
    if C_Spell.RequestLoadSpellData then pcall(C_Spell.RequestLoadSpellData, id) end
    return nil
end

local function DelveParseRemaining(tooltip)
    if type(tooltip) ~= "string" then return nil end
    local last
    for n in tooltip:gmatch("(%d+)%s*/%s*%d+") do last = n end
    return last and tonumber(last) or nil
end

-- ── Labyrinth Treasure Room (WoW 12.1.5) ────────────────────
-- A Labyrinth uses the SAME Delve plaque, so it is found by the same widget walk above.
-- MEASURED (/qol delve inside The Labyrinth of Kindo'jan, owner, 2026-10-25): two icons; the
-- Treasure Room is spellID 1318775, stackDisplay 0, empty widget tooltip, and its spell
-- description begins "Chambers Completed: 0" followed by prose that contains more numbers
-- ("Complete 3 more Chambers...", "Small Trunks: 0"). It carries NO "N / M" pair, which is
-- why the Nemesis parser leaves it alone.
-- The count runs UP and the run is complete at 9 chambers (the 10th, the boss, is not
-- counted); 9 is the owner's figure, not sourced from the client.
local LABYRINTH_TREASURE_SPELLS = { [1318775] = true }
local LABYRINTH_CHAMBERS_TOTAL  = 9

-- Returns the chambers completed, or nil if this icon is not a Treasure Room.
-- Identified by spellID first (locale-independent), with the English label as the fallback
-- for a Labyrinth whose Treasure Room uses a spell we have not seen. For a known spellID the
-- count is the FIRST number in the description -- it is the first line -- after stripping
-- escape sequences, whose hex colour codes can contain digits.
local function LabyrinthChambers(info, text)
    if type(text) ~= "string" then return nil end
    local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")
    local labelled = plain:match("Chambers Completed:%s*(%d+)")
    if labelled then return tonumber(labelled) end
    if type(info) == "table" and LABYRINTH_TREASURE_SPELLS[info.spellID] then
        local first = plain:match("(%d+)")
        return first and tonumber(first) or nil
    end
    return nil
end

-- Our own fontstring, never Blizzard's StackCount. StackCount is hidden on every
-- Setup pass while stackDisplay is 0, so writing to it would be a fight we lose
-- on the next widget update -- and would also destroy the native path if
-- Blizzard ever does populate the field. We do, however, put it exactly where
-- Blizzard puts theirs; see DELVE_COUNT_INSET_X for the sourced anchor.
--
-- Re-anchor only when the inset actually changed, so the 0.5s poll is not calling
-- SetPoint on every tick. ClearAllPoints first: SetPoint ADDS a point rather than
-- replacing one, so re-anchoring without clearing would leave the old point fighting
-- the new one.
DelveAnchorCount = function(fs, anchor, count)
    local y = (db and tonumber(db.delveCountInsetY)) or DELVE_COUNT_INSET_Y
    local x = (db and tonumber(db.delveCountInsetX)) or DELVE_COUNT_INSET_X
    -- Per-glyph optical correction; see DELVE_COUNT_INSET_X_BY_COUNT. Only the digit 1 has
    -- one, and only on the X axis.
    --
    -- ⚠⚠ A DELTA ADDED TO THE GLOBAL INSET, NOT A REPLACEMENT FOR IT (changed v1.14.14).
    -- It used to assign `x = <the override>` outright, which made the correction ABSOLUTE --
    -- and an optical correction is inherently RELATIVE ("this glyph needs N px more inset than
    -- the others"), so absolute was simply the wrong shape. Two concrete costs:
    --   1. Moving the global silently changed the correction's magnitude. When the owner set
    --      /qol delvenudge 0 0 in v1.14.13, the digit 1's correction went from +2 to +3 with
    --      nothing touching it.
    --   2. It made a 0 default UNSAFE. With absolute semantics, inset1=0 matches the global
    --      only while the global is also 0; the first /qol delvenudge would tear the digit 1
    --      away from every other digit. As a delta, 0 means "no correction" permanently.
    -- ⚠ Behaviour-preserving at the shipped 0/0: a stored 3 read as an absolute gave x=3, and
    -- read as a delta off 0 also gives x=3. So no migration is needed for existing accounts.
    local d1 = (db and tonumber(db.delveCountInsetX1))
               or DELVE_COUNT_INSET_X_BY_COUNT[1] or 0
    if count == 1 then
        x = x + d1
    elseif DELVE_COUNT_INSET_X_BY_COUNT[count] ~= nil then
        x = x + DELVE_COUNT_INSET_X_BY_COUNT[count]
    end
    -- ⚠ The cache key must include the RESOLVED x, not just the stored settings, or a count
    -- ticking 2 -> 1 would keep the previous digit's offset: the early-out would see the same
    -- db numbers and skip the re-anchor the new glyph needs.
    if fs._vuiInsetY == y and fs._vuiInsetX == x then return end
    fs._vuiInsetY, fs._vuiInsetX = y, x
    fs:ClearAllPoints()
    -- ⚠ ONE point, BOTTOMRIGHT to BOTTOMRIGHT -- Blizzard's own anchor for the count on
    -- this template (Blizzard_UIWidgetTemplateBase.lua:511). Insets are stored positive
    -- and negated here, so the stored numbers read as "in from the right, up from the
    -- bottom" and match the /qol delvenudge arguments.
    --
    -- ⚠⚠ DO NOT REINTRODUCE CENTRING. This deliberately replaced a LEFT+RIGHT span with
    -- SetJustifyH("CENTER"). Centring acts on the METRICS box, no API exposes glyph ink
    -- bounds, and halving the icon width lands on fractional pixels that round per digit --
    -- so it could not be made exact and cost three rounds of by-eye offsets. Corner
    -- anchoring pins the box's RIGHT EDGE instead, with no width division and no justify.
    --
    -- ⚠⚠ WHAT THAT DOES AND DOES NOT BUY -- AN EARLIER VERSION OF THIS COMMENT OVERCLAIMED.
    -- It said "every digit lands identically by construction". That is true of the ADVANCE
    -- BOX and false of the visible INK: corner anchoring removes the width division and the
    -- per-digit rounding, but a glyph whose ink sits off-centre INSIDE its own box is still
    -- off. The owner falsified the claim on 2026-08-07 -- the digit 1 still read further
    -- right than the others -- which is why the per-glyph override above exists in the
    -- corner-anchored design too. Corner anchoring removed two of the three causes, not all
    -- three, and the remaining one is exactly the one no accessor can measure.
    --
    -- ⚠ Historical, still true and still a trap: anchoring all four sides (tried 2026-08-05
    -- to give the string a height so justifyV would apply) put the number in the icon's
    -- UPPER-LEFT corner -- BOTH justifications stopped applying, not just the vertical one.
    -- Owner-observed. The mechanism was never understood. Single-point anchoring sidesteps
    -- it entirely, and there is now no reason to go back and find out.
    fs:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -x, y)
end

-- Does an atlas actually RESOLVE on this client? SetAtlas does not report a bad name --
-- it silently leaves the texture blank -- so a pcall around it proves nothing. This is
-- the only way to fail loudly instead of drawing nothing.
--
-- ⚠ Namespace-guarded, not merely pcall'd: indexing a nil C_Texture raises before pcall
-- can catch it (the C_Console trap).
local function DelveAtlasExists(name)
    local ns = _G.C_Texture
    if not (ns and ns.GetAtlasInfo) then return false end
    local ok, info = pcall(ns.GetAtlasInfo, name)
    return (ok and info) and true or false
end

-- ⚠ THE CIRCULAR SCRIM IS GONE ON PURPOSE (removed 2026-08-07, owner's request).
-- A black masked texture used to sit under the number at 60% so a centred digit stayed
-- readable over the icon art. It went with the centring: the number now sits in Blizzard's
-- own corner, where their StackCount has no backing texture either, and the digit's
-- THICKOUTLINE plus its drop shadow are what carry contrast -- which is exactly how
-- Blizzard's own numbers read against artwork.
--
-- ⚠ DO NOT REINTRODUCE IT without re-reading this: the deleted code carried a hard-won
-- mask fix (attach to BOTH IconMask and CircleMask, because Setup shows exactly one and a
-- hidden MaskTexture does not mask -- binding only to IconMask is why the scrim once
-- rendered SQUARE on a circular icon). That detail is preserved in git history at
-- the v1.12.20 tag, which is permanent -- read DelveTint there first. Recreating a scrim from
-- scratch would very likely reintroduce the square-scrim bug.

-- Size the checkmark against the icon's live bounds. Split out of DelveCheck so the
-- outset is tunable without a reload: DelveCheck early-outs on its cached texture, so
-- anchors set only at creation could never change. Same shape as DelveAnchorCount --
-- cache the applied value, ClearAllPoints first (SetPoint ADDS a point rather than
-- replacing one), and no-op when nothing moved so the 0.5s poll stays cheap.
local function DelveAnchorCheck(tex, icon)
    local o = (db and tonumber(db.delveCheckOutset)) or DELVE_CHECK_OUTSET
    if tex._vuiOutset == o then return end
    tex._vuiOutset = o
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", icon, "TOPLEFT", -o, o)
    tex:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", o, -o)
end

-- The completion checkmark.
--
-- ⚠ Deliberately NOT Blizzard's own EarnedCheck, even though it exists on this frame
-- and uses this very atlas: their Setup runs SetShown(spellInfo.showAsEarned) on every
-- widget update, so driving it ourselves is the same fight-we-lose that already rules
-- out writing to StackCount. Owning the texture also leaves their native path intact
-- if the server ever does set showAsEarned.
local function DelveCheck(spellFrame)
    if spellFrame._vuiNemesisCheck then return spellFrame._vuiNemesisCheck end
    local icon = spellFrame.Icon
    if not icon or not DelveAtlasExists(DELVE_CHECK_ATLAS) then return nil end

    -- OVERLAY sublevel 2: above the Border ring AND above Blizzard's EarnedCheck
    -- (sublevel 1), because this one covers the whole icon by design.
    local tex = spellFrame:CreateTexture(nil, "OVERLAY", nil, 2)
    if not tex then return nil end
    if not pcall(tex.SetAtlas, tex, DELVE_CHECK_ATLAS) then return nil end
    DelveAnchorCheck(tex, icon)
    tex:Hide()

    spellFrame._vuiNemesisCheck = tex
    return tex
end

-- Last-resort typeface if no Blizzard object can be read. Friz Quadrata is the standard
-- Midnight UI face and what the rest of the Delve plaque uses.
local DELVE_FALLBACK_FONT_FILE = "Fonts\\FRIZQT__.TTF"

-- Resolve the TYPEFACE for the count.
--
-- ⚠ Deliberately NOT StackCount's, BY DEFAULT. StackCount is NumberFontNormal (ARIALN, a
-- narrow stack-badge face), which made the count the only number on the plaque not in Friz
-- Quadrata -- owner-reported 2026-08-05 as looking "weird" next to everything else.
-- The widget's OWN Text fontstring is the authoritative source for that: reading its file
-- gives us the plaque's live face and follows Blizzard if they restyle the standard UI font.
--
-- ⚠ As of v1.14.11 this is SWITCHABLE via db.delveCountFace ("plaque" | "blizzard"), so the
-- owner can A/B it in game against the number Blizzard itself draws on the pre-entry
-- placard. The shipped default is "blizzard". See the key's comment in the defaults table.
--
-- ⚠ CORRECTION (sourced 2026-08-15, Blizzard_UIWidgetTemplateBase.lua:531): the old comment
-- here said the template "declares it inherits=GameFontNormal, so reading its file gives us
-- exactly the plaque's face". Reading the file IS right, but the reasoning was not: Setup
-- calls `self.Text:Setup(text, self.spellInfo.textFontType, self.spellInfo.textSizeType, ...)`,
-- so the live face is chosen by SERVER-SUPPLIED font-type fields, not fixed by the template's
-- inherit. Reading the live fontstring is therefore the ONLY correct way to get it -- do not
-- "simplify" this to a hardcoded GameFontNormal lookup on the strength of the inherit.
--
-- Only the FILE comes from here; the SIZE still comes from StackCount (see
-- DelveCountString), so switching typeface changes one variable and not two.
local function DelveNumberFontFile(spellFrame)
    -- Blizzard's own count face, when asked for it. StackCount's live font first (that is
    -- literally the object Blizzard draws the number with), NumberFontNormal as the fallback.
    if db and db.delveCountFace == "blizzard" then
        local sc = spellFrame and spellFrame.StackCount
        if sc and sc.GetFont then
            local ok, file = pcall(sc.GetFont, sc)
            if ok and type(file) == "string" and file ~= "" then return file end
        end
        local nfn = _G.NumberFontNormal
        if nfn and nfn.GetFont then
            local ok, file = pcall(nfn.GetFont, nfn)
            if ok and type(file) == "string" and file ~= "" then return file end
        end
        -- Fall through to the plaque face rather than returning nothing: a missing number
        -- font would leave an invisible digit, which reads as the feature being broken.
    end
    local candidates = { spellFrame.Text, _G.GameFontNormal }
    for i = 1, #candidates do
        local src = candidates[i]
        if src and src.GetFont then
            local ok, file = pcall(src.GetFont, src)
            if ok and type(file) == "string" and file ~= "" then return file end
        end
    end
    return DELVE_FALLBACK_FONT_FILE
end

-- Apply the size delta, typeface and outline weight, from the base size captured at creation.
--
-- ⚠ Reads fs._vuiBaseSize, NEVER GetFont. Once we have called SetFont, GetFont reports
-- the size WE wrote, so deriving the new size from it would compound the delta on every
-- change -- one tap of /qol delvesize would keep growing the number.
--
-- ⚠⚠ THE EARLY-OUT CACHE KEY MUST COVER EVERY INPUT SetFont CONSUMES -- delta, FACE and
-- OUTLINE. It covered the delta alone until v1.14.11, which was correct only while the other
-- two were compile-time constants. Now that /qol delveface and /qol delveoutline can change
-- them live, a delta-only key would make both commands silently no-op until the delta
-- happened to move -- the same class of bug the anchor helper's key documents (a count
-- ticking 2 -> 1 keeping the old glyph's offset). If another SetFont input is ever added,
-- add it here in the same breath.
--
-- ⚠ The FACE is re-resolved on every call rather than read from a value captured at
-- creation, because the face knob changes what DelveNumberFontFile returns. The SIZE is
-- still the captured base -- that one genuinely must not be re-read (see above).
local function DelveApplyFont(fs, spellFrame)
    local d = (db and tonumber(db.delveFontDelta)) or DELVE_COUNT_FONT_DELTA
    local outline = (db and db.delveCountOutline) or DELVE_COUNT_OUTLINE
    local file = spellFrame and DelveNumberFontFile(spellFrame) or fs._vuiBaseFile
    if fs._vuiFontDelta == d and fs._vuiOutline == outline and fs._vuiFaceFile == file then
        return
    end
    fs._vuiFontDelta, fs._vuiOutline, fs._vuiFaceFile = d, outline, file
    local base = fs._vuiBaseSize
    if not (file and type(base) == "number") then return end
    local sz = base + d
    if sz < 1 then sz = 1 end
    -- ⚠ SetFont takes file, size and flags TOGETHER: a resize that forgets the flags
    -- silently drops the outline. "NONE" is passed as nil, which is how you ask for no
    -- outline at all -- the empty string is not a documented flag value.
    pcall(fs.SetFont, fs, file, sz, (outline ~= "NONE") and outline or nil)
end

-- `count` is forwarded to DelveAnchorCount only so the per-glyph override is right on the
-- very first frame; nothing else here depends on the value.
local function DelveCountString(spellFrame, count)
    if spellFrame._vuiNemesisCount then return spellFrame._vuiNemesisCount end
    local anchor = spellFrame.Icon or spellFrame
    local fs = spellFrame:CreateFontString(nil, "OVERLAY")

    -- Adopt Blizzard's StackCount font object first, purely to inherit its SIZE -- the
    -- scale Blizzard chose for a number sitting inside this icon. Its TYPEFACE is then
    -- replaced below, because StackCount is ARIALN and every other number on this plaque
    -- is Friz Quadrata. NumberFontNormal is the fallback, and a missing font object is
    -- reported once rather than leaving an invisible fontstring to look like a bug.
    local src = spellFrame.StackCount and spellFrame.StackCount.GetFontObject
                and spellFrame.StackCount:GetFontObject()
    if src then
        fs:SetFontObject(src)
    elseif _G.NumberFontNormal then
        fs:SetFontObject(_G.NumberFontNormal)
    elseif not delveWarnedNoFont then
        delveWarnedNoFont = true
        VUI.Print("Quality of Life",
            "Delve count: no usable number font found; the count may be invisible.")
    end
    -- ⚠ Capture the base size ONCE, here, BEFORE any delta is applied.
    -- DelveApplyFont re-reads these rather than GetFont, because after we have written to
    -- the fontstring GetFont reports OUR size -- so re-deriving the delta from it would
    -- compound the adjustment every time the knob moved.
    local okf, _, size = pcall(fs.GetFont, fs)
    if okf and type(size) == "number" then
        -- SIZE from Blizzard's stack badge, FILE from the plaque's own typeface. The two
        -- deliberately come from different objects: the badge is the right SCALE for a
        -- number sitting inside a 24px icon, but the wrong FACE for this panel.
        fs._vuiBaseSize = size
    end
    fs._vuiBaseFile = DelveNumberFontFile(spellFrame)
    DelveApplyFont(fs, spellFrame)

    -- Drop shadow, on the same reasoning as the map coordinates -- and now load-bearing
    -- rather than decorative: the black scrim that used to guarantee contrast is gone, so
    -- the shadow and the THICKOUTLINE are the only things separating a white digit from
    -- bright icon art. This is how Blizzard's own numbers read against artwork.
    --
    -- ⚠ Its (1, -1) offset was once suspected of biasing PERCEIVED centring, an experiment
    -- that never ran. That question died with centring itself -- the digit is corner-anchored
    -- now, so there is no centre to be biased away from. Do not remove the shadow on the
    -- strength of that old note: its job here is contrast.
    fs:SetShadowColor(0, 0, 0, 1)
    fs:SetShadowOffset(1, -1)
    -- ⚠ NO SetJustifyH / SetJustifyV, deliberately. Both were here to serve centring, and
    -- both are no-ops on a single-point-anchored string with no width or height -- the box
    -- IS the text. Blizzard sets neither on their own StackCount. Setting them anyway would
    -- read as though justification were doing work, which is how the last round of wrong
    -- assumptions started.
    spellFrame._vuiNemesisCount = fs
    DelveAnchorCount(fs, anchor, count)
    return fs
end

local function DelveUpdate()
    local spells = DelveSpellFrames()
    if not spells then return end
    for i = 1, #spells do
        local f    = spells[i]
        local info = f and f.spellInfo
        local text = info and DelveCountText(info)
        -- `left` is the number drawn; `done` selects the checkmark. A Labyrinth Treasure Room
        -- counts chambers UP to LABYRINTH_CHAMBERS_TOTAL; a Nemesis icon counts groups DOWN
        -- to 0. Treasure Room is tested first so its prose can never reach the Nemesis parser.
        local left, done
        local chambers = info and LabyrinthChambers(info, text)
        if chambers then
            left, done = chambers, chambers >= LABYRINTH_CHAMBERS_TOTAL
        else
            left = info and DelveParseRemaining(text)
            done = left == 0
        end

        -- Prefer the numeric field the moment Blizzard ever populates it, and
        -- stand down entirely in that case: their StackCount is then already
        -- drawing the number and a second copy would be clutter.
        local nativeShows = info and type(info.stackDisplay) == "number"
                            and info.stackDisplay > 0

        -- Three states, mutually exclusive: nothing / number / checkmark.
        local showCount, showCheck = false, false
        if left and not nativeShows then
            if done then showCheck = true else showCount = true end
        end

        -- Cleared: the checkmark stands alone, replacing the digit rather than joining it.
        local chk = (showCheck and DelveCheck(f)) or (f and f._vuiNemesisCheck)
        if chk then
            -- Re-anchor even while hidden: picks up a /qol delvecheck live, and keeps the
            -- size correct if the layout rescales the icon between runs.
            if f.Icon then DelveAnchorCheck(chk, f.Icon) end
            chk:SetShown(showCheck)
        end

        -- Atlas unavailable (DelveCheck returned nil) -- fall back to drawing the digit 0,
        -- which is what this looked like before the checkmark existed. Failing to a working
        -- older behaviour beats failing to a blank icon.
        if showCheck and not chk then showCount = true end

        local fs = (showCount and DelveCountString(f, left)) or (f and f._vuiNemesisCount)
        if fs then
            if showCount then
                -- `left` is passed rather than read back off the fontstring: this runs BEFORE
                -- SetText, so the string still holds the PREVIOUS count at this point.
                DelveAnchorCount(fs, f.Icon or f, left)  -- picks up /qol delvenudge+delveone
                DelveApplyFont(fs, f)   -- picks up /qol delvesize+delveface+delveoutline live
                fs:SetText(left)
                -- Set every tick rather than once at creation: DelveApplyFont can re-read
                -- the font object, and a colour is cheap. Unconditional white -- there is
                -- no longer a per-count ramp; see DELVE_COUNT_COLOR_GLOBAL.
                fs:SetTextColor(DelveCountColor())
                fs:Show()
            else
                fs:Hide()
            end
        end
    end
end

local function DelveStopCount()
    if delveTicker then delveTicker:Cancel(); delveTicker = nil end
    local spells = DelveSpellFrames()
    if not spells then return end
    for i = 1, #spells do
        local f = spells[i]
        if f then
            if f._vuiNemesisCount then f._vuiNemesisCount:Hide() end
            if f._vuiNemesisCheck then f._vuiNemesisCheck:Hide() end
        end
    end
end

local function DelveStartCount()
    if delveTicker then return end
    delveTicker = C_Timer.NewTicker(DELVE_POLL_RATE, function()
        if not (db and db.delveNemesisCount) then return end
        DelveUpdate()
    end)
end

-- PERMANENT diagnostic. The whole feature rests on where Blizzard keeps this
-- number, and that is only knowable by reading the live widget -- so the tool
-- that reads it stays shipped, exactly like /ah check and /qol ilvl.
----------------------------------------------------------------
--  /qol delveplacard  — measure the number Blizzard draws itself
--
--  WHY A SECOND PROBE. `/qol delve` (below) starts from ScenarioObjectiveTracker and gives
--  up with "run this while inside a Delve" if it finds nothing. The surface this one exists
--  for is the placard that pops up when you WALK UP TO a Delve entrance, i.e. BEFORE the
--  scenario tracker holds anything -- so the existing probe is structurally blind to it.
--  That is the recorded landmine "a probe only covers the question it was built for", and
--  extending the old one was the wrong shape: its whole discovery path is the thing that
--  cannot reach here.
--
--  WHAT IT ANSWERS. On the pre-entry placard Blizzard populates the count itself, which
--  means `spellInfo.stackDisplay > 0` and its own StackCount fontstring is doing the work
--  (Blizzard_UIWidgetTemplateBase.lua:543-545). Inside a Delve stackDisplay is 0 -- measured
--  2026-08-04 -- which is why we draw our own digit there at all. So this dumps, for every
--  spell widget it can find anywhere in the UI, the three things needed to make ours match
--  theirs: the FONT (file/size/flags), the ANCHOR (point + offsets), and the COLOUR.
--
--  ⚠ DISCOVERY IS BY SHAPE, FROM UIParent -- deliberately not from a named container. I do
--  not know what frame hosts the pre-entry placard, and guessing a path is exactly how
--  v1.12.16 shipped a fix for a non-bug. A frame carrying a `SpellContainer` whose children
--  have `spellInfo` is the signature; the walk reports what it found so a miss is diagnosable
--  rather than silent.
--
--  ⚠⚠ EVERY WIDGET CALL IS pcall'd AND THE WALK IS DEPTH-CAPPED. A sweep from UIParent WILL
--  meet FORBIDDEN objects -- that is not hypothetical, it is the v1.14.10 bug: a House Editor
--  pin raised "Attempt to access forbidden object from code tainted by an AddOn" on a bare
--  GetParent(). Note the asymmetry that makes it easy to get wrong: `node.SpellContainer` is a
--  table read and is safe, while `node:GetChildren()` is a widget call and is not.
----------------------------------------------------------------
local DELVE_PLACARD_MAX_DEPTH = 12

-- Font facts for one FontString, or nil. Returned as a table so the caller decides layout.
local function DelveFontFacts(fs)
    if not (fs and fs.GetFont) then return nil end
    local ok, file, size, flags = pcall(fs.GetFont, fs)
    if not ok then return nil end
    local t = { file = file or "?", size = size or 0, flags = flags or "" }
    -- Strip the directory so the FACE is readable in a screenshot; the full path is noise
    -- at photo resolution and the filename is the part that identifies the typeface.
    t.face = tostring(t.file):match("([^\\/]+)$") or tostring(t.file)
    local okc, r, g, b, a = pcall(fs.GetTextColor, fs)
    if okc and r then t.color = ("%.2f,%.2f,%.2f,%.2f"):format(r, g, b, a or 1) end
    local oks, shown = pcall(fs.IsShown, fs)
    if oks then t.shown = shown end
    local okt, txt = pcall(fs.GetText, fs)
    if okt then t.text = txt end
    local okn, n = pcall(fs.GetNumPoints, fs)
    if okn and type(n) == "number" and n > 0 then
        local parts = {}
        for i = 1, n do
            local okp, pt, _, relPt, x, y = pcall(fs.GetPoint, fs, i)
            if okp then
                parts[#parts + 1] = ("%s->%s %+.0f,%+.0f")
                    :format(tostring(pt), tostring(relPt), x or 0, y or 0)
            end
        end
        t.anchors = table.concat(parts, "  ")
    end
    return t
end

-- ⚠⚠ THE SIGNATURE IS `StackCount`, NOT `SpellContainer` -- CORRECTED v1.14.12 AFTER THE
-- v1.14.11 PROBE FOUND NOTHING. `SpellContainer` is a parentKey on the ScenarioHeaderDelves
-- template alone (Blizzard_UIWidgetTemplateScenarioHeaderDelves.xml:40), i.e. the IN-DELVE
-- plaque. The entrance placard's icons live in a generic `UIWidgetContainerTemplate`
-- (Blizzard_DelvesDifficultyPicker.xml:136) whose widget frames are
-- `UIWidgetTemplateSpellDisplay`, and THAT template holds the spell frame one level down
-- under parentKey `Spell` (Blizzard_UIWidgetTemplateSpellDisplay.xml:8). So the old sweep
-- missed the placard twice over: wrong wrapper, and one level too shallow.
--
-- ⚠ The lesson is the recorded one, hit while writing a probe specifically to avoid it: a
-- probe only covers the question it was built for. The signature was generalised from the
-- ONE surface already known, so it could only ever re-find that surface. Matching on
-- StackCount -- the thing actually being measured -- is signature-by-GOAL rather than
-- signature-by-example, and it matches all three nestings.
local function DelvePlacardSweep(node, depth, out, seen, stats)
    if not node or depth > DELVE_PLACARD_MAX_DEPTH then return end
    if seen[node] then return end
    seen[node] = true
    stats.visited = stats.visited + 1
    if depth > stats.deepest then stats.deepest = depth end
    -- Table reads: safe even on a forbidden object. Any of the three shapes counts.
    local why
    if node.StackCount ~= nil then why = "StackCount"
    elseif node.SpellContainer ~= nil then why = "SpellContainer"
    elseif node.widgetFrames ~= nil then why = "widgetFrames" end
    if why then out[#out + 1] = { frame = node, why = why, depth = depth } end
    -- Widget CALL: must be pcall'd. A forbidden object raises here.
    if not node.GetChildren then return end
    local ok, kids = pcall(function() return { node:GetChildren() } end)
    if not ok then stats.forbidden = stats.forbidden + 1; return end
    for i = 1, #kids do
        DelvePlacardSweep(kids[i], depth + 1, out, seen, stats)
    end
end

-- Dump the count-bearing fontstrings for ONE spell frame. Shared by the named-lookup path
-- and the sweep, so both report identically and a discrepancy between them is meaningful.
local function DelveDumpSpellFrame(indent, sf)
    local rows = { { "StackCount", sf.StackCount }, { "Text", sf.Text },
                   { "ours", sf._vuiNemesisCount } }
    for r = 1, #rows do
        local lbl, tgt = rows[r][1], rows[r][2]
        local ft = DelveFontFacts(tgt)
        if not tgt then
            print(("%s%-11s ABSENT"):format(indent, lbl))
        elseif not ft then
            print(("%s%-11s unreadable"):format(indent, lbl))
        else
            print(("%s%-11s face=%s size=%.0f flags=%q shown=%s text=%q")
                :format(indent, lbl, ft.face, ft.size, ft.flags,
                        tostring(ft.shown), tostring(ft.text)))
            print(("%s%-11s color=%s  anchors: %s")
                :format(indent, "", tostring(ft.color), tostring(ft.anchors)))
        end
    end
end

local function DumpDelvePlacardProbe()
    print(VUI.COL.BRIGHTBLUE .. "[VeritasUI Delve placard probe]|r")
    print("  Stand at a Delve ENTRANCE with the placard showing, then run this.")

    -- The two reference font objects, printed unconditionally so the comparison table is
    -- complete even if no placard is found. These are what Blizzard's own count and the
    -- plaque's own text resolve to, and they are the two candidates /qol delveface switches
    -- between.
    for _, name in ipairs({ "NumberFontNormal", "GameFontNormal" }) do
        local f = DelveFontFacts(_G[name])
        print(("  %-17s %s"):format(name,
            f and ("face=%s size=%.0f flags=%q color=%s")
                :format(f.face, f.size, f.flags, tostring(f.color)) or "ABSENT"))
    end
    local face = (db and db.delveCountFace) or "blizzard"
    local outl = (db and db.delveCountOutline) or "?"
    print(("  our settings:    face=%s outline=%s sizeDelta=%s inset=%s,%s inset1=%s")
        :format(face, outl, tostring(db and db.delveFontDelta),
                tostring(db and db.delveCountInsetX), tostring(db and db.delveCountInsetY),
                tostring(db and db.delveCountInsetX1)))

    ----------------------------------------------------------------
    --  PATH 1 — NAMED LOOKUP (sourced, primary)
    --
    --  Blizzard_DelvesDifficultyPicker.lua:651 registers the placard's "Map Properties"
    --  icons via  self.DelveModifiersWidgetContainer:RegisterForWidgetSet(
    --      self.selectedTierInfo.modifierUIWidgetSetID)
    --  and UIWidgetContainerMixin keeps them in `self.widgetFrames`
    --  (Blizzard_UIWidgetManager.lua:262), keyed by widgetID. Each frame is a
    --  UIWidgetTemplateSpellDisplay, which holds the actual spell frame one level down
    --  under parentKey `Spell` (Blizzard_UIWidgetTemplateSpellDisplay.xml:8).
    --
    --  A named lookup is used IN PREFERENCE to the sweep now that source supplies the name:
    --  it cannot be missed by a wrong signature or a depth cap, which is exactly how the
    --  v1.14.11 sweep reported "found 0" on a placard that was plainly on screen.
    ----------------------------------------------------------------
    local picker = _G.DelvesDifficultyPickerFrame
    print(("  DelvesDifficultyPickerFrame: %s"):format(tostring(picker ~= nil)))
    if picker then
        local shown = "?"
        local oks, s = pcall(picker.IsShown, picker)
        if oks then shown = tostring(s) end
        local mc = picker.DelveModifiersWidgetContainer
        print(("    shown=%s  DelveModifiersWidgetContainer=%s")
            :format(shown, tostring(mc ~= nil)))
        if mc then
            -- widgetFrames is a plain table: pairs() is a table read, no widget call.
            local wf = mc.widgetFrames
            local n = 0
            if type(wf) == "table" then for _ in pairs(wf) do n = n + 1 end end
            print(("    widgetFrames=%s count=%d"):format(type(wf), n))
            if type(wf) == "table" then
                for id, wframe in pairs(wf) do
                    -- The spell frame is under .Spell on a SpellDisplay widget; fall back to
                    -- the frame itself in case a different widget type is in use here.
                    -- ⚠ named wframe, not frame: `frame` is an upvalue in this file.
                    local sf = wframe and (wframe.Spell or wframe)
                    local info = sf and sf.spellInfo
                    print(("    widget id=%s  hasSpell=%s stackDisplay=%s spellID=%s")
                        :format(tostring(id), tostring(wframe and wframe.Spell ~= nil),
                                tostring(info and info.stackDisplay),
                                tostring(info and info.spellID)))
                    if sf then
                        local iw, ih = 0, 0
                        if sf.Icon then
                            local okg, a, b = pcall(function()
                                return sf.Icon:GetWidth(), sf.Icon:GetHeight()
                            end)
                            if okg then iw, ih = a or 0, b or 0 end
                        end
                        local ab = "n/a"
                        if sf.AmountBorder then
                            local okab, v = pcall(sf.AmountBorder.IsShown, sf.AmountBorder)
                            if okab then ab = tostring(v) end
                        end
                        print(("        Icon %.0fx%.0f  amountBorderShown=%s")
                            :format(iw, ih, ab))
                        DelveDumpSpellFrame("        ", sf)
                    end
                end
            end
        end
    end

    ----------------------------------------------------------------
    --  PATH 2 — SHAPE SWEEP (backstop)
    --
    --  Retained even though PATH 1 is authoritative, because it is the only thing that
    --  would notice Blizzard MOVING the count somewhere else. Signature widened in
    --  v1.14.12 from SpellContainer to StackCount/SpellContainer/widgetFrames, and the
    --  deepest depth reached is now reported so a cap miss is visible rather than silent.
    ----------------------------------------------------------------
    local out, stats = {}, { visited = 0, forbidden = 0, deepest = 0 }
    DelvePlacardSweep(_G.UIParent, 0, out, {}, stats)
    print(("  sweep: %d frames, deepest=%d (cap %d), %d forbidden, %d candidate(s)")
        :format(stats.visited, stats.deepest, DELVE_PLACARD_MAX_DEPTH,
                stats.forbidden, #out))
    if stats.deepest >= DELVE_PLACARD_MAX_DEPTH then
        print("    ⚠ hit the depth cap — something may lie deeper and be unreported.")
    end
    for i = 1, #out do
        local rec = out[i]
        local w = rec.frame
        local nm = "<unnamed>"
        if w.GetName then
            local okn, nn = pcall(w.GetName, w)
            if okn and nn then nm = nn end
        end
        local vis = "?"
        local okv, v = pcall(w.IsVisible, w)
        if okv then vis = tostring(v) end
        print(("   [%d] %s  matched=%s depth=%d visible=%s")
            :format(i, nm, rec.why, rec.depth, vis))
        -- Only a StackCount match is directly measurable here; the other two shapes are
        -- reported so their existence is known, and PATH 1 covers the placard properly.
        if rec.why == "StackCount" then
            DelveDumpSpellFrame("        ", w)
        end
    end
end

local function DumpDelveProbe()
    local tracker = _G.ScenarioObjectiveTracker
    print(VUI.COL.BRIGHTBLUE .. "[VeritasUI Delve probe]|r")
    print(("  ScenarioObjectiveTracker: %s   StageBlock: %s   WidgetContainer: %s")
        :format(tostring(tracker ~= nil),
                tostring(tracker and tracker.StageBlock ~= nil),
                tostring(tracker and tracker.StageBlock
                         and tracker.StageBlock.WidgetContainer ~= nil)))
    local hasDelve = C_DelvesUI and C_DelvesUI.HasActiveDelve
    if hasDelve then
        local ok, active = pcall(C_DelvesUI.HasActiveDelve)
        print("  C_DelvesUI.HasActiveDelve: " .. (ok and tostring(active) or "error"))
    else
        print("  C_DelvesUI.HasActiveDelve: absent")
    end

    -- Report ALL THREE widget containers by name. v1.12.15 searched only the
    -- StageBlock's and silently found nothing; had the probe printed this, the
    -- wrong-container bug would have been one photo instead of a release.
    if tracker then
        for _, path in ipairs({ "StageBlock", "TopWidgetContainerBlock", "BottomWidgetContainerBlock" }) do
            local blk = tracker[path]
            local wc  = blk and blk.WidgetContainer
            local n   = 0
            local hit = "no"
            if wc and wc.GetChildren then
                local kids = { wc:GetChildren() }
                n = #kids
                for i = 1, #kids do
                    if kids[i] and kids[i].SpellContainer then hit = "YES" end
                end
            end
            print(("  %-26s block=%s container=%s children=%d hasSpellContainer=%s")
                :format(path, tostring(blk ~= nil), tostring(wc ~= nil), n, hit))
        end
    end
    print("  cached widget: " .. tostring(delveCachedWidget ~= nil))

    local spells = DelveSpellFrames()
    if not spells then
        print("  No Delve plaque icons found — run this while inside a Delve.")
        print("  If you ARE in a Delve, the three lines above say which container holds it.")
        return
    end
    print(("  icons found: %d"):format(#spells))
    -- Atlases any icon-overlay treatment would need. Read from the live client
    -- rather than trusted from Blizzard's XML: the template says these exist, but
    -- an atlas that renders old art or has been renamed is exactly the trap the
    -- Midnight reagent-tier markers hit.
    for _, a in ipairs({ "common-icon-checkmark", "UI-Frame-IconMask" }) do
        -- ⚠ Namespace-guarded, NOT merely pcall'd: indexing a nil C_Texture raises
        -- before pcall can catch it, exactly like the C_Console trap. Reached via
        -- _G because this file does not localize C_Texture.
        local ai
        local ns = _G.C_Texture
        if ns and ns.GetAtlasInfo then
            local oka, r = pcall(ns.GetAtlasInfo, a)
            if oka then ai = r end
        end
        print(("  atlas %s: %s"):format(a,
            ai and ("%dx%d"):format(ai.width or 0, ai.height or 0) or "ABSENT"))
    end
    for i = 1, #spells do
        local info = spells[i] and spells[i].spellInfo
        if not info then
            print(("   [%d] no spellInfo on the frame"):format(i))
        else
            local desc = ""
            if C_Spell and C_Spell.GetSpellDescription and type(info.spellID) == "number" then
                local okd, d = pcall(C_Spell.GetSpellDescription, info.spellID)
                if okd and type(d) == "string" then desc = d end
            end
            print(("   [%d] spellID=%s stackDisplay=%s text=%q parsed=%s chambers=%s")
                :format(i, tostring(info.spellID), tostring(info.stackDisplay),
                        tostring(info.text or ""),
                        tostring(DelveParseRemaining(DelveCountText(info))),
                        tostring(LabyrinthChambers(info, DelveCountText(info)))))
            print(("        tooltip=%q"):format(tostring(info.tooltip or ""):sub(1, 120)))
            -- The field the count actually comes from; see DelveCountText.
            print(("        spellDesc=%q"):format(desc:gsub("\n", " | "):sub(1, 200)))
        end

        -- Frame STRUCTURE, not widget data -- what an icon overlay could anchor to
        -- and mask against. Printed for every icon including the ones we reject: a
        -- missing parentKey means the live frames are not the template we read, and
        -- that is the single fact worth knowing before designing against it.
        local f = spells[i]
        if f then
            local iw, ih = 0, 0
            if f.Icon then
                local okg, w, h = pcall(function()
                    return f.Icon:GetWidth(), f.Icon:GetHeight()
                end)
                if okg then iw, ih = w or 0, h or 0 end
            end
            print(("        Icon=%s %.0fx%.0f  IconMask=%s CircleMask=%s EarnedCheck=%s Border=%s")
                :format(tostring(f.Icon ~= nil), iw, ih,
                        tostring(f.IconMask ~= nil), tostring(f.CircleMask ~= nil),
                        tostring(f.EarnedCheck ~= nil), tostring(f.Border ~= nil)))
            -- WHICH mask is live decides whether any overlay we add clips circular or
            -- square: Setup() shows exactly one, per iconDisplayType, and a hidden
            -- MaskTexture does not mask. Nothing we draw is masked any more (the scrim that
            -- was is gone), so this is retained purely as the measurement that would be
            -- needed AGAIN before adding any masked overlay -- attaching to the hidden one
            -- is what once made the scrim render square over a circular icon.
            local function shownOf(m)
                if not m then return "absent" end
                local oks, sh = pcall(function() return m:IsShown() end)
                return oks and tostring(sh) or "?"
            end
            print(("        mask shown: IconMask=%s CircleMask=%s  (exactly one should be true)")
                :format(shownOf(f.IconMask), shownOf(f.CircleMask)))
            -- Digit widths in the LIVE font. Informational now, not load-bearing: the count
            -- is corner-anchored, so its placement does not depend on any digit's width.
            --
            -- ⚠ RETAINED AS THE EPITAPH FOR CENTRING, because the reasoning that once lived
            -- here was wrong twice and could be re-derived by anyone tempted to centre the
            -- digit again. The original claim was that equal widths mean "one x offset suits
            -- every digit". Equal widths establish no such thing: a glyph's ink can sit off
            -- centre inside its own width when its side bearings differ, so a tabular font
            -- can report identical widths for 1 and 4 while 1 still reads right of centre --
            -- exactly what the owner observed (2026-08-07). And this dump cannot settle it
            -- either way: GetStringWidth and GetUnboundedStringWidth both report METRICS, and
            -- no accessor in the API exposes ink bounds, so equal numbers here are consistent
            -- with a centred glyph AND an off-centre one. That is why centring was abandoned
            -- rather than tuned further -- see DELVE_COUNT_INSET_X.
            local cfs = f._vuiNemesisCount
            if cfs and cfs.GetStringWidth then
                local saved, widths = cfs:GetText(), {}
                for d = 0, 4 do
                    cfs:SetText(tostring(d))
                    local okw, w = pcall(cfs.GetStringWidth, cfs)
                    widths[#widths + 1] =
                        ("%d=%s"):format(d, okw and ("%.1f"):format(w or 0) or "?")
                end
                cfs:SetText(saved)
                print("        digit widths: " .. table.concat(widths, " "))
                -- The actual rendered font, so "what size is the number" is answerable
                -- from the client instead of inferred from the font object we copied.
                local okg2, gfile, gsize, gflags = pcall(cfs.GetFont, cfs)
                if okg2 then
                    print(("        font: %s %s %s  (Blizzard base %s %+d)")
                        :format(tostring(gfile), tostring(gsize), tostring(gflags),
                                tostring(cfs._vuiBaseSize),
                                (db and tonumber(db.delveFontDelta)) or 0))
                end
                -- The count's rect against the icon's, which is what makes a placement
                -- complaint diagnosable instead of a matter of opinion. justify is dumped
                -- too and BOTH SHOULD READ AS BLIZZARD'S DEFAULTS: we deliberately set
                -- neither any more, because a single corner anchor gives the string no width
                -- or height for justification to act on. If either ever reads as something
                -- we set, someone has reintroduced the centring apparatus -- see
                -- DelveAnchorCount.
                local function num(v)
                    return (type(v) == "number") and ("%.1f"):format(v) or tostring(v)
                end
                local function rect(o, label)
                    if not o then print(("        %s: absent"):format(label)); return end
                    local okr, w, h, l, t = pcall(function()
                        return o:GetWidth(), o:GetHeight(), o:GetLeft(), o:GetTop()
                    end)
                    if okr then
                        print(("        %s: w=%s h=%s left=%s top=%s")
                            :format(label, num(w), num(h), num(l), num(t)))
                    else
                        print(("        %s: unreadable"):format(label))
                    end
                end
                local okj, jh = pcall(cfs.GetJustifyH, cfs)
                local okv, jv = pcall(cfs.GetJustifyV, cfs)
                print(("        justify: H=%s V=%s")
                    :format(okj and tostring(jh) or "?", okv and tostring(jv) or "?"))
                rect(cfs, "count rect")
                rect(f.Icon, "icon  rect")
                local oksh, sh = pcall(cfs.GetStringHeight, cfs)
                print(("        stringHeight=%s  (line box; digits do not use the descent)")
                    :format(oksh and num(sh) or "?"))
                -- Every live cosmetic knob in one place, so "what is it set to" is answered
                -- from the client rather than from the saved-variables file.
                -- ⚠ The shipped defaults are FORMATTED FROM THE CONSTANTS, never written as
                -- literals. This line read "[default -1/-1, digit 1 at 1]" while the shipped
                -- digit-1 default was 3: v1.13.4 changed the value in the two places that
                -- affect rendering and missed this third copy, so the one tool whose whole
                -- job is answering "what is this set to" reported a wrong default. A literal
                -- here cannot be kept in sync by hand -- do not reintroduce one.
                print(("        insets from icon BOTTOMRIGHT: y=%s x=%s  x(digit 1)=%s"
                       .. "  applied=(%s,%s)   [default %s/%s, digit 1 at %s]")
                    :format(num(db and db.delveCountInsetY),
                            num(db and db.delveCountInsetX),
                            num(db and db.delveCountInsetX1),
                            num(cfs._vuiInsetX), num(cfs._vuiInsetY),
                            num(DELVE_COUNT_INSET_Y), num(DELVE_COUNT_INSET_X),
                            num(DELVE_COUNT_INSET_X_BY_COUNT[1])))
            end
            local cchk = f._vuiNemesisCheck
            print(("        check outset: %s  applied=%s  (texture %s)")
                :format(tostring((db and db.delveCheckOutset) or DELVE_CHECK_OUTSET),
                        tostring(cchk and cchk._vuiOutset),
                        cchk and "created" or "not yet created"))
        end
    end
end

-- ── Follow Reputation Gains ─────────────────────────────────
-- Switches the reputation status bar to whichever faction the player most recently gained
-- reputation with: earn Hara'ti rep and the bar shows Hara'ti; move on and earn Singularity
-- rep and it shows The Singularity.
--
-- MEASURED IN GAME 2026-10-24 (temporary RepProbe addon on the owner's client; Hara'ti 2704
-- and The Singularity 2699, both major factions at paragon):
--   * FACTION_STANDING_CHANGED (factionID, updatedStanding) fires on EVERY gain -- +10 and
--     +50 alike, not only on a rank change -- in the same frame as the "reputation with X
--     increased by N" chat line. Payload documented in ReputationInfoDocumentation.lua.
--   * Blizzard does not switch the bar itself: gaining Singularity rep left Hara'ti watched.
-- SOURCED (wow-ui-source live):
--   * StatusTrackingManagerMixin registers UPDATE_FACTION (StatusTrackingManagerOverrides.lua:3)
--     and rebuilds every bar from its own OnEvent (Shared/StatusTrackingManager.lua:36-47).
--     So we make ONE call, SetWatchedFactionByID, and let Blizzard's event redraw the bar.
--     ⚠ Never call StatusTrackingBarManager:UpdateBarsShown() from here: those bars are Edit
--     Mode system frames, and driving them from our execution is the shape that tainted Edit
--     Mode at v1.15.1 (landmine 114).
--   * SetWatchedFactionByID is not protected (Journeys probe, 2026-08-24) and is ASYNC: the
--     watched faction must never be read back in the same frame to "confirm" the write
--     (landmine 110). The equality check below only skips a redundant call.
-- NOT MEASURED, so handled conservatively instead of assumed:
--   * Calling it in combat. Deferred to PLAYER_REGEN_ENABLED, keeping only the LATEST faction,
--     so a fight spanning several factions ends on the last one -- what it would be out of combat.
--   * Order when one reward touches several factions: whichever is reported last wins.
local repFollowFrame
local repPendingID
local repDrainQueued = false

local function RepFollowApply()
    repDrainQueued = false
    local id = repPendingID
    repPendingID = nil
    if not id or not (db and db.followReputationGains) then return end
    -- Resolved per call, same reasoning as Journeys.lua's Rep(): pcall(C_Reputation.Foo)
    -- evaluates the index before pcall, so a missing namespace would error outside it.
    local ns  = _G.C_Reputation
    local set = ns and ns.SetWatchedFactionByID
    if not set then return end
    local get = ns.GetWatchedFactionData
    if get then
        local ok, watched = pcall(get)
        if ok and watched and watched.factionID == id then return end
    end
    pcall(set, id)
end

local function RepFollowOnEvent(_, _, factionID)
    -- Secret values cannot be compared or passed on from tainted code; skip rather than error.
    if issecretvalue and issecretvalue(factionID) then return end
    if type(factionID) ~= "number" or factionID <= 0 then return end
    repPendingID = factionID
    if repDrainQueued then return end
    repDrainQueued = true
    VUI.CombatQueue.Add(RepFollowApply)   -- runs now out of combat, else on PLAYER_REGEN_ENABLED
end

local function RepFollowStart()
    if not repFollowFrame then
        repFollowFrame = CreateFrame("Frame")
        repFollowFrame:SetScript("OnEvent", RepFollowOnEvent)
    end
    repFollowFrame:RegisterEvent("FACTION_STANDING_CHANGED")
end

local function RepFollowStop()
    if repFollowFrame then repFollowFrame:UnregisterEvent("FACTION_STANDING_CHANGED") end
    -- A queued drain still runs after combat but finds nothing to do: the db gate in
    -- RepFollowApply refuses, and the pending ID is cleared here.
    repPendingID = nil
end

-- ── Renown level on the reputation bar ──────────────────────
-- "Hara'ti (Warband) 985 / 2500 [18/20]": the renown level at the END of the bar's text, so the eye
-- always finds overall progress in the same place (owner, v1.34.5; it sat after the name in v1.33.0),
-- and past the top, the levels earned beyond it ("Amani Tribe (Warband) [21/20]"). Owner, 2026-10-30.
-- SOURCED (wow-ui-source live):
--   * The text is Blizzard's own: ReputationStatusBarMixin:Update builds `name .. " %d / %d"` (or
--     the name alone when capped), with REPUTATION_STATUS_BAR_LABEL_ACCOUNT_WIDE after the name for
--     warband factions, and SetBarText puts it on `bar.OverlayFrame.Text`
--     (Shared/ReputationBar.lua, Shared/StatusTrackingBar.lua:20-21). OnEnter rewrites it from
--     `self.name` (UpdateCurrentText). We only insert our "[L/M]" after the name.
--   * Level: C_MajorFactions.GetMajorFactionData().renownLevel; max = the last entry of
--     GetRenownLevels, as Blizzard's own GetMaxLevel reads it. Past the max the faction is paragon:
--     every full paragon threshold earned (GetFactionParagonInfo's currentValue / threshold, the
--     same pair the bar itself uses) counts as one level beyond.
-- ⚠ Those bars are Edit Mode system frames (landmine 114): no hook, no HookScript, no field written
--   on them. The one write is SetText on their text FontString, from our own ticker -- never from
--   inside their execution. Checked EVERY FRAME (OnUpdate on our own frame), not on a timer or an
--   event: Blizzard rewrites the text on every hover and every gain, and owner-reported at the
--   0.1 s-ticker build (2026-10-30) the text visibly jumped when the level arrived a moment later.
--   OnUpdate runs after that frame's input and events and before it is drawn, so the rewrite and
--   our insert land in the same drawn frame. Cheap: one GetText per bar per frame, and the level is
--   only looked up when the text differs from what we last wrote (or once a second, for a level
--   change that left the text the same).
local SetRenownOnRepBar
;(function()
    local watcher, sinceFull = nil, 0
    local painted = {}   -- [fontString] = the text we last wrote (or found already right)
    local function RepBars()
        local manager, info = _G.StatusTrackingBarManager, _G.StatusTrackingBarInfo
        if not (manager and manager.barContainers and info and info.BarsEnum) then return {} end
        local out = {}
        for _, container in ipairs(manager.barContainers) do
            local bar = container.bars and container.bars[info.BarsEnum.Reputation]
            local fs = bar and bar.OverlayFrame and bar.OverlayFrame.Text
            if fs then out[#out + 1] = fs end
        end
        return out
    end
    local function Secret(v) return issecretvalue and issecretvalue(v) end

    -- The name exactly as Blizzard writes it at the start of the text, and "[L/M]", or nil.
    local function NameAndLevel()
        local rep, mf = _G.C_Reputation, _G.C_MajorFactions
        if not (rep and mf and rep.GetWatchedFactionData and rep.IsMajorFaction) then return end
        local ok, w = pcall(rep.GetWatchedFactionData)
        if not ok or not w or Secret(w.factionID) or not w.factionID or w.factionID == 0 then return end
        local id = w.factionID
        local okM, isMajor = pcall(rep.IsMajorFaction, id)
        if not (okM and isMajor) then return end
        local okD, data = pcall(mf.GetMajorFactionData, id)
        local okL, levels = pcall(mf.GetRenownLevels, id)
        if not (okD and data and okL and type(levels) == "table" and #levels > 0) then return end
        local level, maxLevel = data.renownLevel, levels[#levels].level
        if Secret(level) or Secret(maxLevel) or type(level) ~= "number" or type(maxLevel) ~= "number" then
            return
        end
        local okP, isPara = pcall(rep.IsFactionParagonForCurrentPlayer, id)
        if okP and isPara and level >= maxLevel then
            local okV, value, threshold = pcall(rep.GetFactionParagonInfo, id)
            if okV and not Secret(value) and not Secret(threshold) and type(value) == "number"
                and type(threshold) == "number" and threshold > 0 then
                level = maxLevel + math.floor(value / threshold)
            end
        end
        local name = w.name
        if Secret(name) or type(name) ~= "string" then return end
        local okA, wide = pcall(rep.IsAccountWideReputation, id)
        if okA and wide and REPUTATION_STATUS_BAR_LABEL_ACCOUNT_WIDE then
            name = name .. " " .. REPUTATION_STATUS_BAR_LABEL_ACCOUNT_WIDE
        end
        return name, "[" .. level .. "/" .. maxLevel .. "]"
    end

    -- Our addition is " [L/M]" at the end of the text; strip it (turning off) or add it. The name
    -- check stays: it is what tells us the text is the watched faction's, not one mid-change.
    local function Paint(on, force)
        local bars = RepBars()
        if not force then
            local stale = false
            for _, fs in ipairs(bars) do
                local ok, text = pcall(fs.GetText, fs)
                if not ok or text ~= painted[fs] then stale = true; break end
            end
            if not stale then return end
        end
        local name, tag = NameAndLevel()
        for _, fs in ipairs(bars) do
            local ok, text = pcall(fs.GetText, fs)
            painted[fs] = nil
            if ok and type(text) == "string" and not Secret(text) then
                local stripped = text:gsub(" %[%d+/%d+%]", "", 1)
                local want = stripped
                if on and name and stripped:sub(1, #name) == name then
                    want = stripped .. " " .. tag
                end
                if want ~= text then pcall(fs.SetText, fs, want) end
                painted[fs] = want
            end
        end
    end

    SetRenownOnRepBar = function(on)
        if on then
            if not watcher then
                watcher = CreateFrame("Frame")
                watcher:SetScript("OnUpdate", function(_, elapsed)
                    sinceFull = sinceFull + (elapsed or 0)
                    local force = sinceFull >= 1
                    if force then sinceFull = 0 end
                    Paint(true, force)
                end)
            end
            watcher:Show()
            Paint(true, true)
        else
            if watcher then watcher:Hide() end
            Paint(false, true)
        end
    end
end)()

-- ── Great Vault button beside the minimap ───────────────────
-- A click opens the Great Vault. Shown whenever the vault holds anything: a slot unlocked this
-- week, or last week's rewards still waiting. Gone when there is nothing at all (owner, 2026-10-30).
-- SOURCED (wow-ui-source live):
--   * Look: the Journeys window's own vault button, atlases ui-journeys-greatvault-button and
--     -pressed (Blizzard_EncounterJournal.xml:1435-1441).
--   * Click: WeeklyRewards_ShowUI(), exactly what that button calls (Blizzard_EncounterJournal.lua
--     :3684-3687; Blizzard_WeeklyRewards_Bootstrap.lua:7-12 loads the addon and shows the panel).
--     ShowUIPanel from addon code is refused in combat (landmine 125), so a click there does nothing.
--   * Unlocked slot: progress >= threshold, the vault's own test (Blizzard_WeeklyRewards.lua:428).
--     Last week's rewards: C_WeeklyRewards.HasAvailableRewards (the vault's own check, :95).
--   * Place: MinimapCluster.IndicatorFrame, a HorizontalLayoutFrame of fixed 20x15 holding the
--     mail icon (layoutIndex 1) and the crafting-order icon (2) (Blizzard_Minimap Minimap.xml:83-149).
--     With neither shown we take that spot; otherwise we sit under the row.
-- ⚠ MinimapCluster is an Edit Mode system frame (landmine 114): nothing of Blizzard's is moved,
--   hooked or written. Our button is parented to UIParent and only READS their frames, from our
--   own OnUpdate, to follow their position, scale, visibility and alpha.
local GreatVault = {}
;(function()
    -- OPACITY: full, like the mail icon beside it (owner, 2026-10-31: back to 100% now that Clean
    -- Solo's Fade Minimap Alerts has its own opacity slider). 0.8 from 2026-10-30 to v1.43.0.
    -- SIZE: the vault art is 36 px with 32 px visible (incl. its soft edge); the mail icon is
    -- drawn at its 20 px atlas size with 18 px visible. 20 puts the vault at 17.8 wide vs the
    -- mail's 18 (measured from both atlas textures, 2026-10-30; 22 drew it 19.6 wide).
    local SIZE, GAP, OPACITY = 20, 2, 1
    local button, watcher, anchoredTo, sinceCheck = nil, nil, nil, 0
    local enabled, active = false, false
    local function Secret(v) return issecretvalue and issecretvalue(v) end

    local function VaultHasAnything()
        local wr = _G.C_WeeklyRewards
        if not wr then return false end
        if wr.HasAvailableRewards then
            local ok, has = pcall(wr.HasAvailableRewards)
            if ok and has == true then return true end
        end
        if not wr.GetActivities then return false end
        local ok, acts = pcall(wr.GetActivities)
        if not ok or type(acts) ~= "table" then return false end
        for _, a in ipairs(acts) do
            local p, t = a and a.progress, a and a.threshold
            if not Secret(p) and not Secret(t) and type(p) == "number" and type(t) == "number"
                and t > 0 and p >= t then
                return true
            end
        end
        return false
    end

    local function Shown(f) return f and f.IsShown and f:IsShown() end

    local function Follow()
        local ind = _G.MinimapCluster and _G.MinimapCluster.IndicatorFrame
        if not (ind and active and ind:IsVisible()) then
            if button:IsShown() then button:Hide() end
            return
        end
        local target, point, rel, y = ind, "TOP", "TOP", 0
        if Shown(ind.MailFrame) then
            target, rel, y = ind.MailFrame, "BOTTOM", -GAP
        elseif Shown(ind.CraftingOrderFrame) then
            target, rel, y = ind.CraftingOrderFrame, "BOTTOM", -GAP
        end
        local key = tostring(target) .. rel
        if key ~= anchoredTo then
            button:ClearAllPoints()
            button:SetPoint(point, target, rel, 0, y)
            anchoredTo = key
        end
        -- A child of the minimap's container (Lib VUI.MinimapButtonParent): scale and alpha relative to it.
        local scale, rowAlpha = VUI.RelativeScaleAlpha(ind, button:GetParent() or VUI.MinimapButtonParent())
        if scale > 0 and math.abs(button:GetScale() - scale) > 0.001 then button:SetScale(scale) end
        local alpha = rowAlpha * OPACITY
        if button:GetAlpha() ~= alpha then button:SetAlpha(alpha) end
        if not button:IsShown() then button:Show() end
    end

    local function Refresh()
        active = enabled and VaultHasAnything()
        sinceCheck = 0
        Follow()
    end

    local function Build()
        -- Inside the minimap's frames, under its Edit Mode box like Blizzard's buttons (Lib VUI.MinimapButtonParent;
        -- the Trainer button's owner-measured fix, 2026-12-13). Strata and level come from that parent.
        button = CreateFrame("Button", "VUIQoLGreatVaultButton", VUI.MinimapButtonParent())
        button:SetSize(SIZE, SIZE)
        button:SetNormalAtlas("ui-journeys-greatvault-button")
        button:SetPushedAtlas("ui-journeys-greatvault-button-pressed")
        local pushed = button:GetPushedTexture()
        if pushed and pushed.SetBlendMode then pushed:SetBlendMode("ADD") end
        -- AlphaHighlightButtonMixin's behaviour (SharedUIPanelTemplates.lua:1648-1673): the
        -- highlight is the button's own art, switching to the pressed art while held.
        button:SetHighlightAtlas("ui-journeys-greatvault-button")
        button:SetScript("OnMouseDown", function(self)
            self:SetHighlightAtlas("ui-journeys-greatvault-button-pressed")
        end)
        button:SetScript("OnMouseUp", function(self)
            self:SetHighlightAtlas("ui-journeys-greatvault-button")
        end)
        button:Hide()
        button:SetScript("OnClick", function()
            if InCombatLockdown() then return end
            local vault = _G.WeeklyRewardsFrame
            if vault and vault:IsShown() then
                pcall(HideUIPanel, vault)
            elseif _G.WeeklyRewards_ShowUI then
                pcall(_G.WeeklyRewards_ShowUI)
            end
        end)
        button:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip_SetTitle(GameTooltip, GREAT_VAULT_REWARDS or "Great Vault")
            if InCombatLockdown() then
                GameTooltip_AddErrorLine(GameTooltip, ERR_NOT_IN_COMBAT or "You can't do that while in combat")
            else
                GameTooltip_AddInstructionLine(GameTooltip,
                    WEEKLY_REWARDS_CLICK_TO_PREVIEW_INSTRUCTIONS or "Click to open the Great Vault.")
            end
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function(self)
            if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
        end)

        -- Parentless, so hiding the button never stops it. Events refresh at once; the 10 s
        -- re-read catches a weekly reset that arrives without one (not measured either way).
        watcher = CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "WEEKLY_REWARDS_UPDATE",
                             "CHALLENGE_MODE_COMPLETED", "CHALLENGE_MODE_MAPS_UPDATE" }) do
            pcall(watcher.RegisterEvent, watcher, e)
        end
        watcher:SetScript("OnEvent", Refresh)
        watcher:SetScript("OnUpdate", function(_, elapsed)
            sinceCheck = sinceCheck + (elapsed or 0)
            if sinceCheck >= 10 then Refresh() else Follow() end
        end)
    end

    -- Hidden frames still get events, so `enabled` (not the watcher's visibility) is the gate.
    function GreatVault.Set(on)
        enabled = on and true or false
        if on then
            if not button then Build() end
            watcher:Show()
            Refresh()
        elseif button then
            watcher:Hide()
            active = false
            button:Hide()
        end
    end
end)()

-- ── Map Notes (/note) ───────────────────────────────────────
-- `/note <text>` drops a note where the player is standing; it shows as a pin on the World Map
-- with the text in its tooltip, and a click on the pin offers "Remove Note". Notes made inside
-- an instance (Labyrinths, Delves, dungeons) are deleted when the character leaves it, because
-- those layouts change between runs; open-world notes stay until removed.
--
-- BUILT THE WAY BLIZZARD BUILDS ITS OWN MAP PIN (wow-ui-source live,
-- Blizzard_SharedMapDataProviders/WaypointLocationDataProvider.lua + .xml): a data provider
-- from MapCanvasDataProviderMixin whose RefreshAllData removes our pins by template and
-- re-acquires one per note on the displayed map, and a pin mixin from MapCanvasPinMixin
-- declared by an XML virtual template (MapNotes.xml) -- AcquirePin needs a real template
-- because it builds a frame pool from it (Blizzard_MapCanvas.lua:251-255).
-- ⚠ Clicks: the map canvas routes pin clicks through OnMouseClickAction (MapCanvas_
-- DataProviderBase.lua:234-243); RIGHT-click passes through to the map by default (:284-286),
-- which is Blizzard's zoom-out, so the menu is on LEFT-click and right-click is left alone.
-- ⚠ The menu is an addon-built MenuUtil menu, so its generator sets a minimum width first
-- (WoWUIBugs #783, same defence as the PR Tools dropdown).
-- MEASURED (owner, 2026-10-25): the World Map and WoW's coordinates work inside a Labyrinth,
-- i.e. the player has a map position there.
local MAP_NOTE_TEMPLATE = "VeritasUI_MapNotePinTemplate"
-- Shared with MapNotesUI.lua (the Shift-click window and the minimap icons) as NS.MapNotes, filled in below.
-- It also holds the text cap, so the table costs no extra file-level local: this file is at Lua's 200-locals
-- limit (locals_headroom_test).
local MapNotesAPI = { MAX_TEXT = 120 }
local mapNotesProvider

-- The icons a note can use, chosen from its menu. Every atlas except the first was READ OFF A
-- LIVE BLIZZARD PIN with /qol mappins (owner, 2026-10-25: Labyrinth of Kindo'jan map 2647 and
-- Silvermoon map 2393), so each is art Blizzard draws on the World Map itself. The first is
-- Blizzard's own map-pin art, sourced from WaypointLocationDataProvider.xml, and is the default
-- and the fallback for an atlas this client no longer has. Labels are ours.
-- ⚠ A key icon was asked for but none was seen on a live map, so none is offered: do not add an
-- atlas name to this list without a /qol mappins (or GetAtlasInfo) measurement behind it.
-- WoW Forever has no Labyrinths or Delves (owner, 2026-11-06): their icons are not offered there. A note
-- saved with one would still draw it if the client has the atlas, else the default.
-- The four skulls (owner's request 2026-11-12, all four to judge in game) were measured in the game DATA instead:
-- UiTextureAtlasMember in both games (wago.tools, live + wowf 1.60.1.70888), all in the map-icon atlas 647 with
-- VignetteLoot. VignetteKill / VignetteKillElite are the map's own rare and elite-rare markers (64x64 art drawn
-- at its OverrideWidth 32, as Blizzard's vignette pins do, VignetteDataProvider.lua ApplyTextures);
-- DungeonSkull and QuestSkull are 32x32.
local MAP_NOTE_ICONS = (function(list)
    if not VUI.IS_FOREVER then return list end
    local kept = {}
    for _, icon in ipairs(list) do if not icon.retailOnly then kept[#kept + 1] = icon end end
    return kept
end)({
    { atlas = "Waypoint-MapPin-Untracked", label = "Map Pin" },
    { atlas = "labyrinth-locked-64x64",    label = "Locked Door", retailOnly = true },
    { atlas = "labyrinth-active-64x64",    label = "Open Door",   retailOnly = true },
    { atlas = "VignetteLoot",              label = "Treasure" },
    -- size: drawn this many px square on the World Map instead of the atlas's own size, for the two whose art fills
    -- its frame while the others show ~21-25 px (owner, 2026-11-12: "a bit bigger" / "too large"). MEASURED from
    -- the art (atlas 647, FileDataID 1121272, alpha > 64), aiming at Monster's 22.5 px: QuestNormal's "!" is 29 of
    -- 32 px, so 25 px; DungeonSkull is 28 of 32 px, so 26 px (22.8). The other icons keep Blizzard's own sizes.
    { atlas = "QuestNormal",               label = "Quest", size = 25 },
    { atlas = "Dungeon",                   label = "Dungeon" },
    { atlas = "delves-regular",            label = "Delve",       retailOnly = true },
    { atlas = "Quartermaster",             label = "Vendor" },
    { atlas = "TaxiNode_Neutral",          label = "Flight Point" },
    { atlas = "poi-hub",                   label = "Quest Hub" },
    { atlas = "VignetteKill",              label = "Monster" },
    { atlas = "VignetteKillElite",         label = "Elite Monster" },
    { atlas = "DungeonSkull",              label = "Skull", size = 26 },
    -- The atlas is named QuestSkull but draws a plain gold disc (owner, 2026-11-12), so it is named for its look.
    { atlas = "QuestSkull",                label = "Gold Marker" },
})
local MAP_NOTE_DEFAULT_ICON = MAP_NOTE_ICONS[1].atlas

-- The atlas a note draws with: its own if this client has it, else the default.
local function MapNoteAtlas(note)
    local a = note and note.icon
    if a and DelveAtlasExists(a) then return a end
    return MAP_NOTE_DEFAULT_ICON
end

-- The World Map size for an icon given one in MAP_NOTE_ICONS (QuestNormal), else nil: Blizzard's own size.
function MapNotesAPI.DrawSize(atlas)
    for _, icon in ipairs(MAP_NOTE_ICONS) do
        if icon.atlas == atlas then return icon.size end
    end
    return nil
end

local function MapNotesRefresh()
    if mapNotesProvider and mapNotesProvider:GetMap() then mapNotesProvider:RefreshAllData() end
end

-- The instance the player is in, or nil in the open world. GetInstanceInfo also answers in
-- the open world (with the continent), so IsInInstance decides.
local function CurrentInstanceID()
    if not (IsInInstance and IsInInstance()) then return nil end
    local id = select(8, GetInstanceInfo())
    return id
end

local function RemoveMapNote(note)
    local list = cdb and cdb.mapNotes
    if not list then return end
    -- A note that is the waypoint takes Blizzard's map pin with it (MapNotesUI.lua owns the waypoint).
    if MapNotesAPI.IsWaypoint and MapNotesAPI.IsWaypoint(note) then MapNotesAPI.ClearWaypoint() end
    for i = #list, 1, -1 do
        if list[i] == note then table.remove(list, i) end
    end
    MapNotesRefresh()
end

-- Drops instance notes for any instance the player is no longer in: a /reload inside the run
-- keeps them; walking out deletes them, so a new run of the same Labyrinth starts clean.
-- MEASURED (owner, /qol notes, 2026-10-25): walking out of a Labyrinth fires NO
-- PLAYER_ENTERING_WORLD -- the only prune logged was the login one, while outside the game
-- already reported inInstance=false. So prune also runs on ZONE_CHANGED_NEW_AREA and
-- GROUP_ROSTER_UPDATE. MEASURED (same day): on exit GROUP_ROSTER_UPDATE fires first while the
-- game still reports the Labyrinth, then ZONE_CHANGED_NEW_AREA with here=nil does the removal.
-- pruneLog names the event; read it with /qol notes.
local pruneLog = {}

local function PruneInstanceNotes(event)
    local list = cdb and cdb.mapNotes
    local here = CurrentInstanceID()
    local removed = 0
    for i = #(list or {}), 1, -1 do
        local inst = list[i].instance
        if inst and inst ~= here then
            table.remove(list, i)
            removed = removed + 1
        end
    end
    pruneLog[#pruneLog + 1] = ("%s %s here=%s removed=%d%s"):format(date("%H:%M:%S"),
        tostring(event), tostring(here), removed, list and "" or " (no notes table)")
    if #pruneLog > 8 then table.remove(pruneLog, 1) end
    if removed > 0 then MapNotesRefresh() end
end

-- /qol notes -- probe: what the game says about where you are, each note's instance tag, and
-- the prunes run since login.
local function DumpMapNotes()
    local name, instType, _, _, _, _, _, instID = GetInstanceInfo()
    print((VUI.COL.BRIGHTBLUE .. "[VeritasUI notes]|r inInstance=%s type=%s instanceID=%s name=%s map=%s")
        :format(tostring(IsInInstance()), tostring(instType), tostring(instID), tostring(name),
                tostring(C_Map.GetBestMapForUnit("player"))))
    for _, n in ipairs((cdb and cdb.mapNotes) or {}) do
        print(("  note %q map=%s instance=%s"):format(n.text, tostring(n.mapID), tostring(n.instance)))
    end
    for _, line in ipairs(pruneLog) do print("  prune " .. line) end
end

-- MapNotesAPI (declared with the text cap above) is what MapNotesUI.lua gets as NS.MapNotes.
function MapNotesAPI.Enabled() return (db and db.mapNotesEnabled) and true or false end
function MapNotesAPI.MinimapEnabled() return MapNotesAPI.Enabled() and db.mapNotesMinimap and true or false end
function MapNotesAPI.Notes() return (cdb and cdb.mapNotes) or {} end
MapNotesAPI.Icons       = MAP_NOTE_ICONS
MapNotesAPI.AtlasExists = DelveAtlasExists
MapNotesAPI.NoteAtlas   = MapNoteAtlas
MapNotesAPI.Refresh     = MapNotesRefresh
MapNotesAPI.Remove      = RemoveMapNote
-- A note's Set as Waypoint clears on arrival as /way's does (owner, 2026-11-14: a note waypoint never cleared).
MapNotesAPI.StartArrivalWatch = StartWaypointTracking
-- The icon a new note starts with: the last one chosen, so a run of door notes needs one pick.
function MapNotesAPI.LastIcon() return MapNoteAtlas({ icon = db and db.mapNoteIcon }) end
-- "|" starts an escape sequence in a tooltip; doubling it shows it literally. Undone for the edit box.
function MapNotesAPI.EscapeText(text) return (text:sub(1, MapNotesAPI.MAX_TEXT):gsub("|", "||")) end
function MapNotesAPI.UnescapeText(text) return (text:gsub("||", "|")) end
-- The optional notes under a note's name (owner, 2026-11-12: "256 characters or less, like a macro"). Stored
-- escaped as the name is; nil when empty.
MapNotesAPI.DESC_MAX = 256
function MapNotesAPI.EscapeDesc(text)
    text = text and strtrim(text) or ""
    if text == "" then return nil end
    return (text:sub(1, MapNotesAPI.DESC_MAX):gsub("|", "||"))
end

-- The instance a note at this spot belongs to, or nil (kept for good). Owner's rule (2026-11-12): only a note
-- inside the instance you are in -- your own map, or any map of that instance (another floor): such a map's
-- world position is on the instance's own map ID, which is the instance ID GetInstanceInfo reports.
-- ⚠ That last equality is UNMEASURED; /qol notes prints each note's instance tag to check it.
function MapNotesAPI.InstanceFor(mapID, x, y)
    local here = CurrentInstanceID()
    if not here then return nil end
    if mapID == C_Map.GetBestMapForUnit("player") then return here end
    if C_Map.GetWorldPosFromMapPos and CreateVector2D then
        local ok, cont = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
        if ok and cont == here then return here end
    end
    return nil
end

-- Where a note sits on the map shown, or nil when it is not on it. A note is drawn on every map that holds its
-- spot, as Blizzard draws its own map pin (WaypointLocationDataProvider.lua RefreshAllData:
-- C_Map.GetUserWaypointPositionForMap for the displayed map). Owner, Retail 2026-11-14: a note filed on
-- Thaldraszus (2025) was missing from the Valdrakken map (2112) while the minimap and Blizzard's pin showed it.
-- Same world position on the shown map (GetWorldPosFromMapPos -> GetMapPosFromWorldPos, MapDocumentation both
-- games), only when the shown map is on the same continent and the spot falls inside it.
function MapNotesAPI.PosOnMap(note, mapID)
    if not (note and mapID) then return nil end
    if note.mapID == mapID then return note.x, note.y end
    if not (C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
    local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, note.mapID, CreateVector2D(note.x, note.y))
    if not (ok and cont and world) then return nil end
    local okM, mapCont = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0.5, 0.5))
    if not (okM and mapCont == cont) then return nil end
    local okP, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, mapID)
    if not (okP and pos and pos.GetXY) then return nil end
    local x, y = pos:GetXY()
    if type(x) ~= "number" or type(y) ~= "number" or (issecretvalue and (issecretvalue(x) or issecretvalue(y))) then
        return nil
    end
    if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    return x, y
end

function MapNotesAPI.Add(mapID, x, y, text, icon, desc)
    if not cdb then return nil end
    cdb.mapNotes = cdb.mapNotes or {}
    local note = { mapID = mapID, x = x, y = y, text = MapNotesAPI.EscapeText(text),
                   icon = icon or MAP_NOTE_DEFAULT_ICON, instance = MapNotesAPI.InstanceFor(mapID, x, y),
                   desc = MapNotesAPI.EscapeDesc(desc) }
    table.insert(cdb.mapNotes, note)
    if db and icon then db.mapNoteIcon = icon end
    MapNotesRefresh()
    return note
end

-- Saves the window's edit of a note. A note pruned while its window was open is added back.
function MapNotesAPI.Update(note, mapID, x, y, text, icon, desc)
    local list = cdb and cdb.mapNotes
    if not list then return nil end
    local found = false
    for _, n in ipairs(list) do if n == note then found = true break end end
    if not found then return MapNotesAPI.Add(mapID, x, y, text, icon, desc) end
    if note.mapID ~= mapID or note.x ~= x or note.y ~= y then
        -- A note that is the waypoint takes it along when moved.
        local wasWaypoint = MapNotesAPI.IsWaypoint and MapNotesAPI.IsWaypoint(note)
        note.mapID, note.x, note.y = mapID, x, y
        note.instance = MapNotesAPI.InstanceFor(mapID, x, y)
        if wasWaypoint then MapNotesAPI.SetWaypoint(note) end
    end
    note.text = MapNotesAPI.EscapeText(text)
    note.icon = icon or note.icon
    note.desc = MapNotesAPI.EscapeDesc(desc)
    if db and icon then db.mapNoteIcon = icon end
    MapNotesRefresh()
    return note
end

local function AddMapNote(text)
    if not cdb then
        VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        return
    end
    local mapID = C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    local x, y
    if pos then x, y = pos:GetXY() end
    if not (x and y) or (issecretvalue and (issecretvalue(x) or issecretvalue(y))) then
        VUI.Print("Quality of Life", "Can't read your position here, so no note was added.")
        return
    end
    local note = MapNotesAPI.Add(mapID, x, y, text, (db and db.mapNoteIcon) or MAP_NOTE_DEFAULT_ICON)
    VUI.Print("Quality of Life", "Map note added: " .. note.text)
end

local function MapNoteCommand(msg)
    -- Registered while the option is on; unticked mid-session it stays registered (slash commands
    -- are cached by the chat frame), so it answers that it is off.
    if not (db and db.mapNotesEnabled) then
        VUI.Print("Quality of Life", VUI.COL.YELLOW .. "/note|r is turned off in Quality of Life's options.")
        return
    end
    local text = strtrim(msg or "")
    if text == "" then
        VUI.Print("Quality of Life", VUI.COL.YELLOW .. "/note <text>|r leaves a note on the map where you're "
            .. "standing, and Shift-clicking the World Map leaves one anywhere, with a name and an icon. "
            .. "Click a note on the map to edit it, change its icon or remove it, and Shift-right-click the map "
            .. "to remove the notes on it, or all of them. "
            .. VUI.COL.YELLOW .. "/note clear|r removes "
            .. "the notes on your current map.")
        return
    end
    if text:lower() == "clear" then
        local list = cdb and cdb.mapNotes
        local mapID = C_Map.GetBestMapForUnit("player")
        if list and mapID then
            for i = #list, 1, -1 do
                if list[i].mapID == mapID then table.remove(list, i) end
            end
        end
        VUI.Print("Quality of Life", "Map notes on this map removed.")
        MapNotesRefresh()
        return
    end
    AddMapNote(text)
end

-- Pin mixin: a GLOBAL because the XML template names it (mixin="..."), as Blizzard's does.
-- ⚠ Starts as a plain table holding only OUR methods: MapCanvasPinMixin lives in Blizzard's
-- map code, which is load-on-demand with the World Map, so it may not exist yet. MapNotesInstall
-- copies the base methods in underneath ours -- before any pin can be created, since pins only
-- come from the provider it installs.
VeritasUI_MapNotePinMixin = {}

function VeritasUI_MapNotePinMixin:OnLoad()
    self:SetScalingLimits(1, 1.0, 1.2)   -- Blizzard's waypoint pin values
end

function VeritasUI_MapNotePinMixin:OnAcquired(note)
    self.note = note
    -- The waypoint note is drawn one layer above Blizzard's map pin (PIN_FRAME_LEVEL_WAYPOINT_LOCATION, then
    -- PIN_FRAME_LEVEL_GROUP_MEMBER, Blizzard_WorldMap.lua:283-284), so it is the one seen, hovered and clicked.
    local isWaypoint = MapNotesAPI.IsWaypoint and MapNotesAPI.IsWaypoint(note)
    self:UseFrameLevelType(isWaypoint and "PIN_FRAME_LEVEL_GROUP_MEMBER" or "PIN_FRAME_LEVEL_WAYPOINT_LOCATION")
    -- Exactly VignettePinBaseMixin:ApplyTextures (VignetteDataProvider.lua:280-290): the atlas
    -- at its native size on both textures, the pin sized to it, and the highlight desaturated
    -- .75 as their in-view vignettes are (:381).
    local atlas = MapNoteAtlas(note)
    self.Icon:SetAtlas(atlas, true)
    self.HighlightTexture:SetAtlas(atlas, true)
    local size = MapNotesAPI.DrawSize(atlas)   -- our one exception to the atlas size (QuestNormal)
    if size then self.Icon:SetSize(size, size) end
    local w, h = self.Icon:GetSize()
    self.HighlightTexture:SetSize(w, h)
    self:SetSize(w, h)
    self.HighlightTexture:SetDesaturation(.75)
end

function VeritasUI_MapNotePinMixin:OnMouseEnter()
    if not self.note then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT", -16, -4)
    GameTooltip_SetTitle(GameTooltip, self.note.text)
    -- The note's own notes, in gold and wrapped as Blizzard's descriptions are (Settings.InitTooltip style).
    if self.note.desc then GameTooltip_AddNormalLine(GameTooltip, self.note.desc, true) end
    GameTooltip_AddColoredLine(GameTooltip, "Click to edit it, change its icon or remove it.", GREEN_FONT_COLOR)
    GameTooltip_AddColoredLine(GameTooltip, "Shift-click the map to add another note.", GREEN_FONT_COLOR)
    GameTooltip:Show()
end

-- ⚠ SetPassThroughButtons is a PROTECTED function (SimpleScriptRegionAPIDocumentation.lua:617-621,
-- IsProtectedFunction), and the map calls it through CheckMouseButtonPassthrough on every AcquirePin
-- (Blizzard_MapCanvas.lua AcquirePin; MapCanvas_DataProviderBase.lua:288-301). Our pins are acquired from our
-- code, so in combat that call would be blocked. A pin keeps its passthrough between uses, so it is set once,
-- out of combat; a pin first made in combat lets right-click (the map's zoom-out) through from its next use
-- out of combat.
function VeritasUI_MapNotePinMixin:CheckMouseButtonPassthrough(...)
    if self.vuiPassThroughSet or InCombatLockdown() then return end
    local base = _G.MapCanvasPinMixin and _G.MapCanvasPinMixin.CheckMouseButtonPassthrough
    if base then
        self.vuiPassThroughSet = true
        base(self, ...)
    end
end

function VeritasUI_MapNotePinMixin:OnMouseLeave()
    GameTooltip:Hide()
end

function VeritasUI_MapNotePinMixin:OnMouseClickAction(button)
    if button ~= "LeftButton" or not self.note then return end
    local note = self.note
    MenuUtil.CreateContextMenu(self, function(_, root)
        root:SetMinimumWidth(1)
        root:CreateTitle(note.text)
        -- Edit Note (owner, 2026-11-12): the Shift-click window, filled in, to rename, re-icon or move it.
        if MapNotesAPI.OpenEditor then
            root:CreateButton("Edit Note", function() MapNotesAPI.OpenEditor(note) end)
        end
        -- Set as Waypoint (owner, 2026-11-12): Blizzard's own map pin + super-tracking (its minimap arrow and
        -- on-screen marker), not an arrow of ours. Greyed where Blizzard refuses map pins (instances, Labyrinths).
        if MapNotesAPI.IsWaypoint then
            if MapNotesAPI.IsWaypoint(note) then
                root:CreateButton("Clear Waypoint", function() MapNotesAPI.ClearWaypoint() end)
            else
                local wp = root:CreateButton("Set as Waypoint", function() MapNotesAPI.SetWaypoint(note) end)
                if wp and wp.SetEnabled and not MapNotesAPI.CanWaypoint(note) then wp:SetEnabled(false) end
            end
        end
        local icons = root:CreateButton("Change Icon")
        icons:SetMinimumWidth(1)   -- an addon-built submenu, same WoWUIBugs #783 defence
        for _, choice in ipairs(MAP_NOTE_ICONS) do
            if DelveAtlasExists(choice.atlas) then
                -- |A:atlas:h:w|a draws the icon itself beside its label, so the choice is seen.
                icons:CreateRadio(("|A:%s:16:16|a %s"):format(choice.atlas, choice.label),
                    function() return MapNoteAtlas(note) == choice.atlas end,
                    function()
                        note.icon = choice.atlas
                        if db then db.mapNoteIcon = choice.atlas end
                        MapNotesRefresh()
                        return MenuResponse.Close
                    end)
            end
        end
        root:CreateButton("Remove Note", function() RemoveMapNote(note) end)
    end)
end

local function MapNotesInstall()
    if mapNotesProvider or not (_G.WorldMapFrame and WorldMapFrame.AddDataProvider) then return end
    if not (_G.MapCanvasPinMixin and _G.MapCanvasDataProviderMixin) then return end
    for k, v in pairs(MapCanvasPinMixin) do
        if VeritasUI_MapNotePinMixin[k] == nil then VeritasUI_MapNotePinMixin[k] = v end
    end
    mapNotesProvider = CreateFromMixins(MapCanvasDataProviderMixin)
    function mapNotesProvider:RemoveAllData()
        self:GetMap():RemoveAllPinsByTemplate(MAP_NOTE_TEMPLATE)
    end
    function mapNotesProvider:RefreshAllData()
        self:RemoveAllData()
        if not (db and db.mapNotesEnabled) then return end   -- hidden, not deleted, while off
        local list = cdb and cdb.mapNotes
        if not list then return end
        local mapID = self:GetMap():GetMapID()
        for _, note in ipairs(list) do
            -- The note open in the window is drawn by the window's own pin (MapNotesUI.lua), where it is going.
            local x, y = nil, nil
            if note ~= MapNotesAPI.editing then x, y = MapNotesAPI.PosOnMap(note, mapID) end
            if x then
                local pin = self:GetMap():AcquirePin(MAP_NOTE_TEMPLATE, note)
                pin:SetPosition(x, y)
            end
        end
    end
    WorldMapFrame:AddDataProvider(mapNotesProvider)
end

-- WorldMapFrame is load-on-demand (landmine 35): install when it arrives, one frame later,
-- through Blizzard's own helper (Blizzard_SharedXML/EventUtil.lua:67-75), which also runs at
-- once if the map is already loaded.
if EventUtil and EventUtil.ContinueOnAddOnLoaded then
    EventUtil.ContinueOnAddOnLoaded("Blizzard_WorldMap", function()
        C_Timer.After(0, MapNotesInstall)
    end)
end

local mapNotesFrame = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "GROUP_ROSTER_UPDATE" }) do
    pcall(mapNotesFrame.RegisterEvent, mapNotesFrame, ev)
end
mapNotesFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then MapNotesInstall() end
    PruneInstanceNotes(event)
end)

-- /note and /mapnote are registered at PLAYER_LOGIN, and only while the Map Notes option is on.

-- MapNotesUI.lua (loaded after this file) adds OpenEditor, CloseEditor and MinimapRefresh to this table.
do
    local ns = select(2, ...)
    if type(ns) == "table" then ns.MapNotes = MapNotesAPI end
end

-- ── Fill In DELETE (v1.28.0, feature plan phase 2) ──
-- Deleting a rare-or-better item opens DELETE_GOOD_ITEM / DELETE_GOOD_QUEST_ITEM, which make you
-- type DELETE (Blizzard_Game/Mainline/EventImplementation.lua:315-329). This types it for you, so
-- Yes is enabled and Enter confirms. Nothing is deleted without your own click or key press: the
-- delete is still Blizzard's own OnAccept / EditBoxOnEnterPressed (GameDialogDefs.lua:583-652).
--
-- Mechanism, from source: a post-hook on the global StaticPopup_Show (StaticPopup.lua:300) finds
-- the shown dialog with Blizzard's StaticPopup_FindVisible (:148) and sets its edit box text to
-- DELETE_ITEM_CONFIRM_STRING. Blizzard's own EditBoxOnTextChanged then enables Yes
-- (StaticPopup_StandardConfirmationTextHandler, :132-136). The dialog's OnHide clears the box with
-- Blizzard's own SetText("") (GameDialogDefs.lua:620), so the text we wrote does not outlive it.
-- ⚠ Never hook the dialog DEFINITION (StaticPopupDialogs[...].OnShow): that rewrites Blizzard's
-- table from addon code, the shape of the v1.12.5 taint.
local DELETE_POPUPS = { DELETE_GOOD_ITEM = true, DELETE_GOOD_QUEST_ITEM = true }
local deleteHooked = false

local function SetupDeleteFill()
    if deleteHooked or not StaticPopup_Show then return end
    deleteHooked = true
    hooksecurefunc("StaticPopup_Show", function(which)
        if not (db and VUI.QoL_Live("fillDeleteConfirm") and DELETE_POPUPS[which]) then return end
        local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible(which)
        local box = dialog and dialog.GetEditBox and dialog:GetEditBox()
        if box and DELETE_ITEM_CONFIRM_STRING then box:SetText(DELETE_ITEM_CONFIRM_STRING) end
    end)
end

-- ── Skip Cinematics (v1.28.0) ───────────────────────────────
-- Escape during a cinematic or movie normally asks "are you sure?"; this skips straight away.
--   In-game cinematics (Blizzard_FrameXML/Shared/CinematicFrame.lua): Escape shows closeDialog
--   (:117-130). When it shows for a REAL cinematic (isRealCinematic) we call StopCinematic(), the
--   call Blizzard's own confirm makes (:136-138). Scenes and vehicle "cinematics" keep the
--   question: their confirm exits a vehicle or cancels a scene, which this leaves alone.
--   Movies (MovieFrame.lua): Escape, Space or Enter calls ShowCloseDialog (:86-90, :100-112).
--   We call the frame's own StopMovie() rather than its confirm (FinishMovie, :52-57): FinishMovie
--   hides the frame, and its OnHide shows UIParent (:67-75) -- doing that from addon code would
--   run every UIParent child's OnShow tainted. If StopMovie does not end the movie, the question
--   is simply still there.
local cinematicHooked = false

local function SetupSkipCinematics()
    if cinematicHooked then return end
    cinematicHooked = true
    local dlg = CinematicFrame and CinematicFrame.closeDialog
    if dlg and dlg.HookScript then
        dlg:HookScript("OnShow", function()
            if db and VUI.QoL_Live("skipCinematics") and CinematicFrame.isRealCinematic and StopCinematic then
                StopCinematic()
            end
        end)
    end
    if MovieFrame and MovieFrame.ShowCloseDialog then
        hooksecurefunc(MovieFrame, "ShowCloseDialog", function(self)
            if db and VUI.QoL_Live("skipCinematics") and self.StopMovie then self:StopMovie() end
        end)
    end
end

-- ── NPC shortcuts (v1.29.0, feature plan phase 3) ──
-- Three independent options, all paused while Shift is held as you talk to the NPC:
--   pickOnlyGossip  -- an NPC with ONE dialogue option and no quests: pick it.
--   autoAcceptQuest -- take offered quests.          (separate from turn-in: owner, 2026-10-29)
--   autoTurnInQuest -- hand in completed quests.
-- Every call below is the one Blizzard's own buttons make, sourced:
--   Gossip (Blizzard_UIPanels_Game/Shared/GossipFrameShared.lua:192-202): Blizzard already picks
--   the only option when it is flagged selectOptionWhenOnlyOption, under exactly the conditions
--   used here (no quests, one option, not ForceGossip) -- this drops the flag requirement and
--   also requires the option to be Available (Enum.GossipOptionStatus, GossipInfoDocumentation).
--   A gold-cost option still raises Blizzard's own confirmation.
--   Quest frame (Blizzard_UIPanels_Game/Mainline/QuestFrame.lua): accept = AcknowledgeAutoAccept-
--   Quest / AcceptQuest (:566-578), skipped for PvP quests, which Blizzard confirms first;
--   progress = CompleteQuest (:164-167) when IsQuestCompletable; reward = GetQuestReward
--   (:145-162) ONLY with 0 or 1 reward choices and no gold to pay -- a real choice, or a quest that
--   costs gold, is left for you. Greeting lists use SelectActive/AvailableQuest by index
--   (:348-394, :449-455). Trivial (grey) quests are never auto-accepted.
local npcFrame = CreateFrame("Frame")
local NPC_EVENTS = { "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE" }

-- /qol npc -- what the NPC shortcuts saw and decided, last 12 lines (owner report 2026-10-30: one
-- grey quest, "Fuselight, Ho!", was accepted where every other grey quest nearby was refused).
-- Kept on npcFrame, not as new locals: this file's main chunk is near Lua's 200-locals limit.
npcFrame._log = {}
npcFrame.Note = function(fmt, ...)
    local ok, line = pcall(string.format, fmt, ...)
    local log = npcFrame._log
    log[#log + 1] = date("%H:%M:%S ") .. (ok and line or tostring(fmt))
    if #log > 12 then table.remove(log, 1) end
end

-- Turn-in safety (v1.78.1). Auto Turn In leaves a quest for you
-- when handing it in would spend what you may want to keep: any currency it asks for, an account-bound
-- (warbound) item, or -- on a REPEATABLE quest only (reputation hand-ins) -- a crafting reagent; owner's choice
-- 2026-11-08, so levelling quests that ask for meat or cloth still hand in. What the quest asks for is read with
-- the calls Blizzard's progress page makes (QuestFrame.lua:230-297 both games: GetNumQuestItems, GetQuestItemInfo
-- "required" -- itemID is its 6th return, Mainline/QuestInfo.lua:525 -- and GetNumQuestCurrencies); repeatable
-- from C_QuestLog.IsRepeatableQuest (QuestLogDocumentation, both games); bind type and isCraftingReagent from
-- C_Item.GetItemInfo (14th / 17th returns). An item whose data is not loaded yet is left for you, never guessed.
-- Returns why the quest is kept, or nil to hand it in.
npcFrame.TurnInKept = function()
    local okC, nCur = pcall(function() return GetNumQuestCurrencies and GetNumQuestCurrencies() or 0 end)
    if okC and type(nCur) == "number" and nCur > 0 then return "asks for currency" end
    local okN, nItems = pcall(function() return GetNumQuestItems and GetNumQuestItems() or 0 end)
    if not (okN and type(nItems) == "number") or nItems < 1 then return nil end
    local repeatable = false
    local qid = GetQuestID and GetQuestID()
    if type(qid) == "number" and C_QuestLog and C_QuestLog.IsRepeatableQuest then
        local okR, r = pcall(C_QuestLog.IsRepeatableQuest, qid)
        repeatable = okR and r == true
    end
    local B = Enum and Enum.ItemBind or {}
    local CI = _G.C_Item
    if not (CI and CI.GetItemInfo and GetQuestItemInfo) then return "item data not loaded" end
    for i = 1, nItems do
        local okI, _, _, _, _, _, itemID = pcall(GetQuestItemInfo, "required", i)
        if okI and type(itemID) == "number" then
            local okG, name, _, _, _, _, _, _, _, _, _, _, _, _, bindType, _, _, isReagent =
                pcall(CI.GetItemInfo, itemID)
            if not okG or name == nil then return "item data not loaded" end
            if bindType ~= nil and (bindType == B.ToWoWAccount or bindType == B.ToBnetAccount
                    or bindType == B.ToBnetAccountUntilEquipped) then
                return "asks for an account-bound item"
            end
            if repeatable and isReagent == true then return "repeatable, asks for a crafting reagent" end
        end
    end
    return nil
end

-- v1.52.0: Quest Options (Automation.lua) can invert Shift and turn the shortcuts off in instances.
local function NpcPaused()
    if VUI.QoL_NpcPaused then return VUI.QoL_NpcPaused() end
    return IsShiftKeyDown and IsShiftKeyDown()
end

local function OnGossipShow()
    local G = C_GossipInfo
    if not G then return end
    if VUI.QoL_Live("autoTurnInQuest") and G.GetActiveQuests then
        for _, q in ipairs(G.GetActiveQuests() or {}) do
            if q.isComplete and q.questID then G.SelectActiveQuest(q.questID); return end
        end
    end
    if VUI.QoL_Live("autoAcceptQuest") and G.GetAvailableQuests then
        for _, q in ipairs(G.GetAvailableQuests() or {}) do
            npcFrame.Note("gossip offer %q id=%s isTrivial=%s", tostring(q.title), tostring(q.questID),
                tostring(q.isTrivial))
        end
        -- Quest Options: older-expansion quests left for you; an NPC offering several left to you.
        local offers = {}
        for _, q in ipairs(G.GetAvailableQuests() or {}) do
            if not q.isTrivial and q.questID and not (VUI.QoL_NpcSkipOffer and VUI.QoL_NpcSkipOffer(q.questID)) then
                offers[#offers + 1] = q
            end
        end
        if VUI.QoL_NpcSeveralBlocked and VUI.QoL_NpcSeveralBlocked(#offers) then
            npcFrame.Note("gossip -> %d offers, left for you (Not When an NPC Offers Several)", #offers)
        elseif offers[1] then
            local q = offers[1]
            npcFrame.Note("gossip -> select %q id=%s", tostring(q.title), tostring(q.questID))
            G.SelectAvailableQuest(q.questID); return
        end
    end
    if VUI.QoL_Live("pickOnlyGossip") and G.GetOptions then
        if G.GetNumAvailableQuests() ~= 0 or G.GetNumActiveQuests() ~= 0 then return end
        if G.ForceGossip and G.ForceGossip() then return end
        local options = G.GetOptions() or {}
        local only = options[1]
        local available = Enum and Enum.GossipOptionStatus and Enum.GossipOptionStatus.Available or 0
        if #options == 1 and only.status == available and only.orderIndex then
            G.SelectOptionByIndex(only.orderIndex)
        end
    end
end

local function OnQuestGreeting()
    if VUI.QoL_Live("autoTurnInQuest") and GetNumActiveQuests then
        for i = 1, GetNumActiveQuests() do
            local _, isComplete = GetActiveTitle(i)
            if isComplete then SelectActiveQuest(i); return end
        end
    end
    if VUI.QoL_Live("autoAcceptQuest") and GetNumAvailableQuests then
        if VUI.QoL_NpcSeveralBlocked and VUI.QoL_NpcSeveralBlocked(GetNumAvailableQuests()) then
            npcFrame.Note("greeting -> several offers, left for you")
            return
        end
        for i = 1, GetNumAvailableQuests() do
            local isTrivial = GetAvailableQuestInfo(i)
            npcFrame.Note("greeting offer %d %q isTrivial=%s", i,
                tostring(GetAvailableTitle and GetAvailableTitle(i)), tostring(isTrivial))
            if not isTrivial then SelectAvailableQuest(i); return end
        end
    end
end

npcFrame:SetScript("OnEvent", function(_, event)
    -- A new conversation step forgets a quest kept at its hand-in (turn-in safety, below).
    if event == "GOSSIP_SHOW" or event == "QUEST_GREETING" or event == "QUEST_DETAIL" then npcFrame.kept = nil end
    if not db or NpcPaused() then return end
    if event == "GOSSIP_SHOW" then
        OnGossipShow()
    elseif event == "QUEST_GREETING" then
        OnQuestGreeting()
    elseif event == "QUEST_DETAIL" then
        if not VUI.QoL_Live("autoAcceptQuest") then return end
        -- v1.81.0: a quest a stranger shares is declined by Decline From Strangers (Invites.lua), never accepted here.
        if VUI.QoL_StrangerShare and VUI.QoL_StrangerShare() then
            npcFrame.Note("detail -> shared by a stranger, declined"); return
        end
        if QuestFlagsPVP and QuestFlagsPVP() then return end
        -- An NPC with one quest opens it straight away (QuestFrame.lua:37-63), skipping the
        -- gossip/greeting lists that filter grey quests, so check here too (audit Q1).
        local QL = C_QuestLog
        local qid = GetQuestID and GetQuestID()
        local okT, trivial
        if QL and QL.IsQuestTrivial and GetQuestID then
            okT, trivial = pcall(function() return QL.IsQuestTrivial(GetQuestID()) end)
        end
        local auto = QuestGetAutoAccept and QuestGetAutoAccept()
        npcFrame.Note("detail %q id=%s IsQuestTrivial=%s(%s) autoAccept=%s",
            tostring(GetTitleText and GetTitleText()), tostring(qid), tostring(trivial),
            okT and "ok" or "err", tostring(auto))
        if okT and trivial == true then npcFrame.Note("detail -> left for you (grey)"); return end
        if VUI.QoL_NpcSkipOffer and VUI.QoL_NpcSkipOffer(qid) then
            npcFrame.Note("detail -> left for you (older expansion)"); return
        end
        if VUI.QoL_NpcSeveralBlocked and VUI.QoL_NpcSeveralBlocked(nil) then
            npcFrame.Note("detail -> left for you (NPC offered several)"); return
        end
        npcFrame.Note("detail -> accepted")
        if auto then
            if AcknowledgeAutoAcceptQuest then AcknowledgeAutoAcceptQuest() end
        else
            AcceptQuest()
        end
    elseif event == "QUEST_PROGRESS" then
        if not (VUI.QoL_Live("autoTurnInQuest") and IsQuestCompletable and IsQuestCompletable()) then return end
        local why = npcFrame.TurnInKept()
        npcFrame.kept = why and (GetQuestID and GetQuestID()) or nil
        if why then npcFrame.Note("progress -> left for you (%s)", why); return end
        CompleteQuest()
    elseif event == "QUEST_COMPLETE" then
        if not VUI.QoL_Live("autoTurnInQuest") then return end
        local qid = GetQuestID and GetQuestID()
        local kept = npcFrame.kept
        npcFrame.kept = nil   -- one hand-in's memory: used by the reward page that follows it, then gone
        if kept ~= nil and qid == kept then
            npcFrame.Note("complete -> left for you (kept at the hand-in)"); return
        end
        local why = npcFrame.TurnInKept()
        if why then npcFrame.Note("complete -> left for you (%s)", why); return end
        local choices = GetNumQuestChoices and GetNumQuestChoices() or 0
        local money = GetQuestMoneyToGet and GetQuestMoneyToGet() or 0
        if choices <= 1 and not (money and money > 0) then GetQuestReward(choices) end
    end
end)

-- Registered only while one of the three is on; called at login and from each checkbox.
local function UpdateNpcEvents()
    local on = db and (db.pickOnlyGossip or db.autoAcceptQuest or db.autoTurnInQuest)
    for _, ev in ipairs(NPC_EVENTS) do
        if on then npcFrame:RegisterEvent(ev) else npcFrame:UnregisterEvent(ev) end
    end
end

-- ── Train All button (v1.29.0) ──────────────────────────────
-- A Train All button beside Blizzard's Train on the trainer window (Blizzard_TrainerUI, load on
-- demand). Learns every service Blizzard lists as "available" that you can afford, in DESCENDING
-- index order so a purchase that re-indexes the list never skips one. Learning a NEW profession
-- (GetTrainerServiceCost's isProfession) is skipped: Blizzard asks for confirmation for that
-- (Blizzard_TrainerUI.lua:13-30, :398-404). Calls the same BuyTrainerService Train does (:402).
local trainAllButton

-- WoW Forever's Beast Training spell opens this window as a Pet trainer (C_Trainer.GetTrainerType() ==
-- Enum.TrainerType.Pet, Blizzard_TrainerUI.lua:444/:571 forever). MEASURED (owner, v1.74.0, `/vui taint`): there
-- BuyTrainerService from our button is ADDON_ACTION_FORBIDDEN, once per skill. Train All is not offered there:
-- the list comes back empty with a third value `true`. (Inline, not its own function: this file is at the
-- 200-locals limit, landmine in locals_headroom_test.)
local function TrainableServices()
    local list, total = {}, 0
    if not GetNumTrainerServices then return list, total end
    if C_Trainer and C_Trainer.GetTrainerType then
        local ok, t = pcall(C_Trainer.GetTrainerType)
        if ok and t == (Enum and Enum.TrainerType and Enum.TrainerType.Pet or 3) then return list, total, true end
    end
    local wallet = GetMoney and GetMoney() or 0
    for i = GetNumTrainerServices(), 1, -1 do
        local _, serviceType = GetTrainerServiceInfo(i)
        local cost, isProfession = GetTrainerServiceCost(i)
        cost = cost or 0
        if serviceType == "available" and not isProfession and cost <= wallet then
            list[#list + 1] = i
            wallet, total = wallet - cost, total + cost
        end
    end
    return list, total
end

local function RefreshTrainAll()
    if not trainAllButton then return end
    local list, _, beast = TrainableServices()
    local on = db and VUI.QoL_Live("trainAllButton") and not beast
    trainAllButton:SetShown(on and true or false)
    if on then trainAllButton:SetEnabled(#list > 0) end
end

local function CreateTrainAll()
    if trainAllButton or not (ClassTrainerFrame and ClassTrainerTrainButton) then return end
    trainAllButton = CreateFrame("Button", nil, ClassTrainerFrame, "MagicButtonTemplate")
    trainAllButton:SetText("Train All")
    trainAllButton:SetSize(80, ClassTrainerTrainButton:GetHeight() or 22)
    trainAllButton:SetPoint("RIGHT", ClassTrainerTrainButton, "LEFT", 0, 0)
    trainAllButton:SetScript("OnClick", function()
        for _, i in ipairs((TrainableServices())) do BuyTrainerService(i) end
    end)
    trainAllButton:SetScript("OnEnter", function(self)
        local list, total = TrainableServices()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Train All")
        GameTooltip:AddLine(string.format("Learn %d skill%s for %s", #list, #list == 1 and "" or "s",
            Coins(total)), 1, 1, 1)
        GameTooltip:Show()
    end)
    trainAllButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    if ClassTrainerFrame_Update then hooksecurefunc("ClassTrainerFrame_Update", RefreshTrainAll) end
    RefreshTrainAll()
end

local trainerLoader = CreateFrame("Frame")
trainerLoader:SetScript("OnEvent", function(self, _, name)
    if name == "Blizzard_TrainerUI" then self:UnregisterEvent("ADDON_LOADED"); CreateTrainAll() end
end)

local function SetupTrainAll()
    if trainAllButton then RefreshTrainAll(); return end
    if ClassTrainerFrame then CreateTrainAll() else trainerLoader:RegisterEvent("ADDON_LOADED") end
end

-- ── Tooltip lines: Target and Mount (v1.30.0, feature plan phase 4) ──
-- Two independent options adding a line to unit tooltips:
--   tooltipTarget -- who the hovered unit is targeting; "You" in green when it is you.
--   tooltipMount  -- the mount a player is riding, with a check if you own it, a red X if not.
--   tooltipClassNames (v1.37.0) -- recolours a player's NAME line in their class colour (hostile
--     players too: owner, 2026-10-31 -- the nameplate already shows hostility). Blizzard colours that
--     line by reaction in a secure line pre-call (TooltipDataRules.UnitName -> GameTooltip_UnitColor,
--     Blizzard_SharedXMLGame/Tooltip/TooltipDataRules.lua:7-16). We do NOT write lineData from an
--     insecure line pre-call (Blizzard reads it back while rendering, and an addon-written value in
--     that path is how tooltip taint starts); the post-call below only recolours the line's font
--     string once the tooltip is built, the same insulated hook as the two lines above.
--   tooltipFactionColors (v1.46.0, owner's request) -- recolours the "Horde" / "Alliance" line Blizzard
--     already puts in a player's tooltip, in Blizzard's own faction colours: GetFactionColor
--     (Blizzard_SharedXML/ColorUtil.lua:86-88) -> PLAYER_FACTION_COLORS (SharedColorConstants.lua:15-19),
--     built from the client's GlobalColor constants PLAYER_FACTION_COLOR_HORDE (255, 41, 52) and
--     PLAYER_FACTION_COLOR_ALLIANCE (0, 173, 240) (GlobalColor DB2 rows 76-77, wago.tools, 2026-11-01).
--     The line is found by its text, the localized name UnitFactionGroup returns; no line with that
--     text, no change.
-- Hook: TooltipDataProcessor.AddTooltipPostCall(Unit) -- Blizzard's insulated path (landmine:
-- never HookScript a shared tooltip). The unit comes from the tooltip data's GUID the way
-- Blizzard's own TooltipUtil.GetDisplayedUnit does (Blizzard_SharedXMLGame/Tooltip/TooltipUtil.lua
-- :34-42). Mount: the player's buffs are matched to a mount with C_MountJournal.GetMountFromSpell,
-- then GetMountInfoByID's isCollected (MountJournalDocumentation).
-- ⚠ WoW 12 hides much of this from addons in combat and in instances (Secret Values: aura data is
-- "SecretWhenUnitAuraRestricted"; GetMountInfoByID refuses a secret argument from addon code).
-- EVERY value is pcall'd and issecretvalue-checked BEFORE any test, and the line is simply left
-- out when it cannot be read -- never an error, never a guess.
local tooltipHooked = false
local MOUNT_OWNED   = "|A:common-icon-checkmark:14:14|a"   -- both atlases are Blizzard's own
local MOUNT_MISSING = "|A:common-icon-redx:14:14|a"        -- (Blizzard_GuildRename.lua)
local MAX_BUFFS = 40
local unpack = unpack or table.unpack   -- luacheck: ignore 143 (WoW's Lua 5.1 global; tests run 5.4)

local function Readable(...)
    if not issecretvalue then return true end
    for i = 1, select("#", ...) do
        if issecretvalue((select(i, ...))) then return false end
    end
    return true
end

-- pcall + secret check in one: returns the call's results only when every one is readable.
local function Read(fn, ...)
    if type(fn) ~= "function" then return nil end
    local res = { pcall(fn, ...) }
    if not res[1] then return nil end
    for i = 2, #res do if not Readable(res[i]) then return nil end end
    return select(2, unpack(res))
end

local function TargetLine(tooltip, unit)
    local t = unit .. "target"
    if not Read(UnitExists, t) then return end
    if Read(UnitIsUnit, t, "player") then
        tooltip:AddLine((TARGET or "Target") .. ": You", GREEN_FONT_COLOR:GetRGB())
        return
    end
    local name = Read(UnitName, t)
    if not name then return end
    local r, g, b = HIGHLIGHT_FONT_COLOR:GetRGB()
    if Read(UnitIsPlayer, t) then
        local _, class = Read(UnitClass, t)
        local c = class and C_ClassColor and C_ClassColor.GetClassColor and Read(C_ClassColor.GetClassColor, class)
        if c then r, g, b = c.r, c.g, c.b end
    end
    tooltip:AddLine((TARGET or "Target") .. ": " .. name, r, g, b)
end

local function MountLine(tooltip, unit)
    if not Read(UnitIsPlayer, unit) then return end
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex and C_MountJournal) then return end
    for i = 1, MAX_BUFFS do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
        if not ok or not aura or not Readable(aura) then return end
        local spellID = aura.spellId
        if not (spellID and Readable(spellID)) then return end
        local mountID = Read(C_MountJournal.GetMountFromSpell, spellID)
        if mountID then
            local name, _, icon, _, _, _, _, _, _, _, isCollected = Read(C_MountJournal.GetMountInfoByID, mountID)
            if not name then return end
            tooltip:AddLine(string.format("%s: |T%s:0|t %s %s", MOUNT or "Mount", tostring(icon), name,
                isCollected and MOUNT_OWNED or MOUNT_MISSING), 1, 1, 1)
            return
        end
    end
end

local function OnUnitTooltip(tooltip, data)
    if not db or not (db.tooltipTarget or db.tooltipMount or db.tooltipClassNames
                      or db.tooltipFactionColors or db.tooltipGuildRank or db.tooltipGuildmates) then return end
    if tooltip ~= GameTooltip or not (data and data.guid) or not Readable(data.guid) then return end
    local unit = Read(UnitTokenFromGUID, data.guid)
    if not unit then return end
    -- Inline, not a file-level helper: this file's main chunk is near Lua's 200-locals limit
    -- (locals_headroom_test).
    if VUI.QoL_Live("tooltipClassNames") then pcall(function()
        local first = data.lines and data.lines[1]
        local nameType = Enum.TooltipDataLineType and Enum.TooltipDataLineType.UnitName
        if not (first and nameType and first.type == nameType) then return end
        if not Read(UnitIsPlayer, unit) then return end
        local _, class = Read(UnitClass, unit)
        local c = class and C_ClassColor and C_ClassColor.GetClassColor and Read(C_ClassColor.GetClassColor, class)
        local line = _G.GameTooltipTextLeft1
        if c and line then line:SetTextColor(c.r, c.g, c.b) end
    end) end
    if VUI.QoL_Live("tooltipFactionColors") then pcall(function()
        if not Read(UnitIsPlayer, unit) then return end
        local faction, localized = Read(_G.UnitFactionGroup, unit)
        if type(faction) ~= "string" or type(localized) ~= "string" or localized == "" then return end
        local c = (_G.GetFactionColor and _G.GetFactionColor(faction))
            or (_G.PLAYER_FACTION_COLORS and _G.PLAYER_FACTION_GROUP
                and _G.PLAYER_FACTION_COLORS[_G.PLAYER_FACTION_GROUP[faction]])
        if not (c and c.r) then return end      -- Neutral (unchosen Pandaren) has no colour
        for i = 2, tooltip:NumLines() do
            local line = _G["GameTooltipTextLeft" .. i]
            local text = line and line:GetText()
            if text and Readable(text) and text == localized then
                line:SetTextColor(c.r, c.g, c.b)
                return
            end
        end
    end) end
    if VUI.QoL_Live("tooltipTarget") then pcall(TargetLine, tooltip, unit) end
    if db.tooltipMount then pcall(MountLine, tooltip, unit) end
    -- Guild line (v1.72.0, owner's request): the line Blizzard writes with the player's guild is found by the
    -- guild name GetGuildInfo(unit) returns (the call Blizzard's TabardFrame.lua makes); no such line, no change.
    -- Show Guild Rank rewrites it in Blizzard's own "<rank> of <guild>" wording (GUILD_TEMPLATE, GlobalStrings,
    -- both games), once per tooltip build. Highlight Guildmates colours it in your guild chat colour
    -- (ChatTypeInfo.GUILD) when UnitIsInMyGuild (UnitDocumentation.lua, both games). Secret values: left alone.
    if (VUI.QoL_Live("tooltipGuildRank") or VUI.QoL_Live("tooltipGuildmates"))
        and Read(UnitIsPlayer, unit) then pcall(function()
        local guild, rank = Read(_G.GetGuildInfo, unit)
        if type(guild) ~= "string" or guild == "" then return end
        for i = 2, tooltip:NumLines() do
            local line = _G["GameTooltipTextLeft" .. i]
            local text = line and line:GetText()
            if text and Readable(text) and text:find(guild, 1, true) then
                if VUI.QoL_Live("tooltipGuildRank") and type(rank) == "string" and rank ~= "" then
                    local want = (_G.GUILD_TEMPLATE or "%s of %s"):format(rank, text)
                    if not text:find(rank, 1, true) then line:SetText(want) end
                end
                local info = _G.ChatTypeInfo and _G.ChatTypeInfo.GUILD
                if VUI.QoL_Live("tooltipGuildmates") and info and info.r and Read(_G.UnitIsInMyGuild, unit) then
                    line:SetTextColor(info.r, info.g, info.b)
                end
                return
            end
        end
    end) end
end

local function SetupTooltipLines()
    if tooltipHooked then return end
    if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
            and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit) then return end
    tooltipHooked = true
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnUnitTooltip)
end

-- ── Wrap the max-renown reputation tooltip (v1.46.1, a Blizzard bug) ──
-- Hovering the reputation bar of a faction past its last rank shows Blizzard's paragon tooltip
-- (ReputationParagonWatchBar_OnEnter -> ReputationUtil.AddParagonRewardsToTooltip,
-- Blizzard_UIPanels_Game/Mainline/ReputationFrame.lua:680-694, Blizzard_FrameXMLUtil/Mainline
-- /ReputationUtil.lua:12-57): a wrapping "Continue earning reputation with ..." line, a progress bar,
-- and the reward item embedded below. The line runs off the right edge, with or without VeritasUI.
-- MEASURED in game (owner, with a temporary /qol tipprobe dump, 2026-11-01; removed at release):
--   * as Blizzard leaves it: tooltip 372.5 wide, right padding 133 (room for the 363.5-wide reward item,
--     GameTooltip_CalculatePadding, GameTooltip.lua:236-291); the line 460 wide, one line.
--   * test build 1 (line breaks + re-Show): every line laid out at 230.4 = the width left of that
--     padding, so the tooltip's text area is 230 and the sentence came out on THREE lines.
--   * test build 2 (breaks + word wrap off): "\n" is ignored on a non-wrapping line -- one line,
--     truncated "Dra...", and the tooltip pulsed (our re-Show fighting Blizzard's refresh).
--   * test build 3 (minimum width only, no re-Show): padding 0 and the tooltip 373 wide, but the line
--     again 460 wide on one line -- and EVERY line at its unwrapped width (127.2, 121.1, 460, 50.6),
--     exactly as Blizzard leaves it. In build 1, after a Show(), every line was laid out (230.4).
-- So: the lines are wrapped only when the tooltip is SHOWN. Blizzard shows it once on hover, then
-- rebuilds it every refresh (frame.UpdateTooltip = ReputationParagonFrame_SetupParagonTooltip,
-- ReputationFrame.lua:691) without showing it, which leaves the long line unwrapped: the bug.
-- Fix: the text is never touched. After each build we raise the tooltip's MINIMUM WIDTH to the reward
-- item's own width (its width + the 9 Blizzard adds, GameTooltip.lua:259, minus the 10 px text inset
-- each side) -- so the wrap width is the whole tooltip and the item's padding drops to 0, which keeps
-- the size steady -- and show it again so it lays its lines out. Blizzard re-sets the minimum width to
-- 140 on every rebuild (GameTooltip_AddProgressBar, :544); our hook runs straight after, in the same
-- call, so no frame is drawn in between. Build 4 (this): owner-confirmed, two lines, no pulsing.
-- WHERE: the hook is on ReputationUtil.AddParagonRewardsToTooltip itself, so it covers all three
-- places Blizzard shows this tooltip -- the reputation bar and the Reputation panel's rows (both through
-- ReputationParagonFrame_SetupParagonTooltip, ReputationFrame.lua:330-335, :680-694) and the Renown
-- buttons of the expansion landing page (Blizzard_MajorFactionsLandingTemplates.lua:390-395). All three
-- hide it with EmbeddedItemTooltip_Hide (ReputationFrame.lua:697-700, :401-407, Landing :305-318), which
-- is where the minimum width is put back to 0, so it never carries over to EmbeddedItemTooltip's next use
-- (world map quest rewards and the like).
;(function()
    local hooked, widened, busy = false, false, false
    local function Widen(tip)
        if tip ~= _G.EmbeddedItemTooltip then return end
        if busy or not (db and db.tooltipWrapParagon) or not (tip and tip.SetMinimumWidth) then return end
        local item = tip.ItemTooltip
        if not (item and item:IsShown()) then return end
        local w = (item:GetWidth() or 0) + 9 - 20
        if w <= 140 then return end
        tip:SetMinimumWidth(w)
        widened = true
        if tip:IsShown() then
            busy = true
            pcall(tip.Show, tip)
            busy = false
        end
    end
    -- Installed once at login whatever the option says (no top-level local is left for a handle: the
    -- main chunk is at Lua's 200-locals limit); the option is read on every call, so it applies at once.
    local loader = CreateFrame("Frame")
    loader:RegisterEvent("PLAYER_LOGIN")
    loader:SetScript("OnEvent", function()
        local util = _G.ReputationUtil
        if VUI.IS_FOREVER or hooked then return end
        if not (util and type(util.AddParagonRewardsToTooltip) == "function") then return end
        hooked = true
        hooksecurefunc(util, "AddParagonRewardsToTooltip", function(tooltip) pcall(Widen, tooltip) end)
        if type(_G.EmbeddedItemTooltip_Hide) == "function" then
            hooksecurefunc("EmbeddedItemTooltip_Hide", function()
                local tip = _G.EmbeddedItemTooltip
                if widened and tip and not tip:IsShown() then
                    widened = false
                    pcall(tip.SetMinimumWidth, tip, 0)
                end
            end)
        end
    end)
end)()

-- ── Timestamp Every Message (v1.31.0, feature plan phase 5) ──
-- Blizzard timestamps player chat itself (Blizzard_ChatFrameBase/Mainline/ChatFrameOverrides.lua
-- :659-663) but adds system, loot, money, currency, skill, achievement, XP/reputation and similar
-- lines with no timestamp (:402-417). This adds Blizzard's OWN timestamp to those, in the format
-- chosen in Blizzard's Chat Timestamps option (ChatFrameUtil.GetTimestampFormat, ChatFrameUtil.lua
-- :845-851; TimeUtil.BetterDate, as Blizzard uses). With that option at None, nothing is added.
--
-- Mechanism: Blizzard's message filter registry (ChatFrameUtil.AddMessageEventFilter,
-- Shared/ChatFrameFilters.lua). Blizzard calls every filter through securecallfunction and SKIPS
-- it entirely when any argument is a hidden value (canaccessvalue), so a hidden encounter line
-- never reaches this code. The filter only returns a new first argument; it never touches a chat
-- frame. VeritasUI's own lines are stamped by Lib (VUI.SetPrintTimestamps). NOT covered, by
-- design: lines the chat window writes itself without a chat event -- /played (TIME_PLAYED_MSG ->
-- ChatFrameUtil.DisplayTimePlayed, ChatFrameOverrides.lua:196-198), server and Battle.net status
-- (:211-259) -- and other addons' prints. Reaching those means replacing the chat window's
-- AddMessage, which would run every chat line through addon code (taint).
local STAMP_EVENTS = {
    "CHAT_MSG_SYSTEM", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "CHAT_MSG_CURRENCY", "CHAT_MSG_SKILL",
    "CHAT_MSG_OPENING", "CHAT_MSG_TRADESKILLS", "CHAT_MSG_PET_INFO", "CHAT_MSG_TARGETICONS",
    "CHAT_MSG_ACHIEVEMENT", "CHAT_MSG_GUILD_ACHIEVEMENT",
    "CHAT_MSG_COMBAT_XP_GAIN", "CHAT_MSG_COMBAT_HONOR_GAIN", "CHAT_MSG_COMBAT_FACTION_CHANGE",
    "CHAT_MSG_COMBAT_MISC_INFO", "CHAT_MSG_COMBAT_GUILD_XP_GAIN",
    "CHAT_MSG_BG_SYSTEM_NEUTRAL", "CHAT_MSG_BG_SYSTEM_ALLIANCE", "CHAT_MSG_BG_SYSTEM_HORDE",
}
local stampsOn = false

local function StampFilter(_, _, msg, ...)
    if not (db and db.timestampAllMessages) or type(msg) ~= "string" then return false end
    local fmt = ChatFrameUtil and ChatFrameUtil.GetTimestampFormat and ChatFrameUtil.GetTimestampFormat()
    if not fmt or not (TimeUtil and TimeUtil.BetterDate) then return false end
    local ok, stamp = pcall(TimeUtil.BetterDate, fmt, time())
    if not ok or type(stamp) ~= "string" then return false end
    -- Achievement lines are a format string Blizzard fills in afterwards (:413-417); a timestamp
    -- has no "%", so prepending to it is safe.
    return false, stamp .. msg, ...
end

local function SetTimestampAll(on)
    local add = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter
    local remove = ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter
    if not (add and remove) then return end
    if on and not stampsOn then
        for _, ev in ipairs(STAMP_EVENTS) do add(ev, StampFilter) end
    elseif not on and stampsOn then
        for _, ev in ipairs(STAMP_EVENTS) do remove(ev, StampFilter) end
    end
    stampsOn = on and true or false
    -- VeritasUI's own lines (Lib's VUI.Print): print() writes straight to the chat window, so no
    -- filter sees them; Lib stamps them itself when this is on.
    if VUI.SetPrintTimestamps then VUI.SetPrintTimestamps(stampsOn) end
end

-- ── Character sheet details (v1.32.0, feature plan phase 6) ──
-- Three independent options for the character window:
--   charEnchants   -- ONE enchant-and-gem status icon beside each slot (check / red X; hover says
--                     what is there or missing). Owner's redesign 2026-10-30: enchant NAMES beside
--                     the slots were unreadable, and two icons per slot looked busy.
--   charDurability -- each slot's durability %, when below 100%
--   charMythicRating -- your Mythic+ rating, just below the item level
-- Sources (Blizzard_UIPanels_Game/Mainline):
--   PaperDollItemSlotButton_Update (PaperDollFrame.lua:1694) runs for a slot whenever it changes;
--   a post-hook (hooksecurefunc on the global) repaints that slot. Slot sides come from the
--   templates' own IsLeftSide key (PaperDollFrame.xml:76-107: true = left column, false = right,
--   nil = the two weapon slots). The status icons sit beside each slot on the side facing the model.
--   Enchant: the ItemEnchantmentPermanent line (TooltipDataLineType 15) of the slot's tooltip
--   data, with Blizzard's own "Enchanted: " prefix (ENCHANTED_TOOLTIP_LINE) removed.
--   Durability colours: Blizzard's own INVENTORY_ALERT_COLORS via GetInventoryAlertStatus, the
--   same as the armour man (Blizzard_DurabilityFrame/DurabilityFrame.lua:1-16, :73); white otherwise.
--   Rating: C_ChallengeMode.GetOverallDungeonScore + GetDungeonScoreRarityColor, as the Mythic+
--   window shows it (Blizzard_ChallengesUI.lua:224-231). The line sits between the item level
--   and Attributes; PaperDollFrame_UpdateStats re-anchors Attributes under the item level every
--   time (PaperDollFrame.lua:1904-1911), so a post-hook on it moves Attributes below the line.
-- Only our own font strings, icon frames and rating frame are created; no Blizzard frame is hidden.
-- ⚠ Built inside its own FUNCTION, not a do-block: this file sits near Lua's 200-active-locals
-- limit for its main chunk (WoW's Lua 5.1 enforces it too; a file over it fails to load). A do-block
-- does not help -- its locals are still active in the main chunk while it runs -- but a function has
-- its own 200. Only SetupCharacterSheet escapes. (locals_headroom_test guards the main chunk.)
local SetupCharacterSheet
;(function()
    local SLOT_ALERT_INDEX = { [1] = 1, [3] = 2, [5] = 3, [6] = 4, [7] = 5, [8] = 6, [9] = 7,
                               [10] = 8, [16] = 9, [17] = 10, [18] = 11 }   -- slot ID -> INVENTORY_ALERT_STATUS_SLOTS
    -- 18 -> 11 "Ranged" (Blizzard_DurabilityFrame/DurabilityFrame.lua:12, both trees; WoW Forever's ranged slot, Q9)
    local ENCHANT_LINE = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.ItemEnchantmentPermanent or 15
    -- Slots that take an enchant this season. NOT in Blizzard's UI source (it is game data): the
    -- owner's list from Wowhead's Havoc enchants guide, 2026-10-30 -- weapon, helm, shoulders,
    -- chest, legs (armour kit / spellthread), boots, both rings. The off-hand only counts when it
    -- holds a weapon (a shield or held-in-off-hand item takes none). Update here each season.
    -- This list only decides where a MISSING enchant shows a red X; an enchant on any other slot
    -- (12.1.5 glove scrolls) still gets its green check.
    local ENCHANTABLE = { [16] = true, [1] = true, [3] = true, [5] = true, [7] = true, [8] = true,
                          [11] = true, [12] = true, [17] = "weapon" }
    local ICON_OK, ICON_MISSING = "common-icon-checkmark", "common-icon-redx"   -- Blizzard's own atlases
    local ICON_SIZE = 14
    local charHooked = false
    local PaintStatus   -- assigned below, used by PaintSlot
    local ratingFrame
    local ratingShown = false   -- our own record: whether WE moved Attributes below the rating line
    local slotDataID = {}       -- [slotID] = dataInstanceID of the tooltip data last read for that slot

    local function EnchantText(slotID)
        if not (C_TooltipInfo and C_TooltipInfo.GetInventoryItem) then return nil end
        local ok, data = pcall(C_TooltipInfo.GetInventoryItem, "player", slotID)
        if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
        slotDataID[slotID] = data.dataInstanceID
        for _, line in ipairs(data.lines) do
            if line.type == ENCHANT_LINE and type(line.leftText) == "string" then
                local text = line.leftText
                local prefix = ENCHANTED_TOOLTIP_LINE and ENCHANTED_TOOLTIP_LINE:match("^(.-)%%s")
                if prefix and prefix ~= "" and text:sub(1, #prefix) == prefix then text = text:sub(#prefix + 1) end
                -- The line's own colour, exactly as the item tooltip draws it (TooltipDataHandler.lua
                -- :340: lineData.leftColor) -- green for most enchants, purple for some.
                return text, line.leftColor
            end
        end
        return nil
    end

    local function SlotText(btn, key, point, relPoint, x, y, justify)   -- durability text
        local fs = btn[key]
        if not fs then
            fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetPoint(point, btn, relPoint, x, y)
            fs:SetJustifyH(justify)
            btn[key] = fs
        end
        return fs
    end

    local function SlotIsEnchantable(slotID)
        local rule = ENCHANTABLE[slotID]
        if rule ~= "weapon" then return rule == true end
        local link = GetInventoryItemLink("player", slotID)
        if not link then return false end
        local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, link)
        return ok and classID == 2   -- Enum.ItemClass.Weapon
    end

    local RED = "ffff2222"
    local function Wrap(hex, text) return "|c" .. hex .. text .. "|r" end
    local function ColorHex(c)
        if c and c.GenerateHexColor then return c:GenerateHexColor() end
        if c and c.r then
            local function B(x) return math.floor(x * 255 + 0.5) end
            return string.format("ff%02x%02x%02x", B(c.r), B(c.g), B(c.b))
        end
        return "ffffffff"
    end

    -- The item tooltip's filled-socket lines (TooltipDataRules.lua:18-33: a GemSocket line with
    -- gemIcon set is a filled socket, one without is empty), each with its own colour.
    local GEM_LINE = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.GemSocket or 3
    local function GemLines(slotID)
        local out = {}
        if not (C_TooltipInfo and C_TooltipInfo.GetInventoryItem) then return out end
        local ok, data = pcall(C_TooltipInfo.GetInventoryItem, "player", slotID)
        if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return out end
        for _, line in ipairs(data.lines) do
            if line.type == GEM_LINE and line.gemIcon and type(line.leftText) == "string" and line.leftText ~= "" then
                out[#out + 1] = { text = line.leftText, color = line.leftColor }
            end
        end
        return out
    end

    -- Gems the way Blizzard's own socket display reads them (PaperDollFrame.lua:2775-2780).
    -- Returns numSockets, numFilled, gem texts (for the tooltip): the gem's line from the item
    -- tooltip, else its name. GetItemNameByID is nil until the gem's item data is cached, which
    -- is how a bare "gem 240908" reached the owner (2026-11-18).
    local function GemState(slotID)
        local link = GetInventoryItemLink("player", slotID)
        if not (link and C_Item and C_Item.GetItemNumSockets) then return 0, 0, {} end
        local ok, n = pcall(C_Item.GetItemNumSockets, link)
        if not ok or type(n) ~= "number" then return 0, 0, {} end
        local lines = GemLines(slotID)
        local filled, names = 0, {}
        for i = 1, n do
            local okG, gemID = pcall(C_Item.GetItemGemID, link, i)
            if okG and gemID then
                filled = filled + 1
                local line = lines[filled]
                if line then
                    names[#names + 1] = line.color and Wrap(ColorHex(line.color), line.text) or line.text
                else
                    local okN, name = pcall(C_Item.GetItemNameByID, gemID)
                    names[#names + 1] = (okN and type(name) == "string" and name ~= "") and name or "Gem"
                end
            end
        end
        return n, filled, names
    end

    -- ONE status icon per slot (owner's design, 2026-10-30; two icons side by side looked busy):
    -- it covers everything the item can carry -- its enchant (slot on the ENCHANTABLE list, or the
    -- item already has one) and its gems (any sockets). Green check = all of it there; red X = any
    -- of it missing. Nothing applies -> no icon. The tooltip leads with what is missing, in red
    -- ("Enchant Missing", "Gem Missing"), then lists what is there ("Enchant: ...", "Gem: ...").
    local function StatusIcon(btn)
        local f = btn._vui_status
        if not f then
            f = CreateFrame("Frame", nil, btn)
            f:SetSize(ICON_SIZE, ICON_SIZE)
            f._tex = f:CreateTexture(nil, "OVERLAY")
            f._tex:SetAllPoints()
            f:SetScript("OnEnter", function(self)
                if not self._tip or #self._tip == 0 then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                -- The item's name is the title (Blizzard's tooltip draws line 1 in its larger
                -- header font), so every Enchant / Gem line below is the same body size.
                GameTooltip:SetText(self._title or " ", self._tr or HIGHLIGHT_FONT_COLOR.r,
                    self._tg or HIGHLIGHT_FONT_COLOR.g, self._tb or HIGHLIGHT_FONT_COLOR.b)
                for _, line in ipairs(self._tip) do GameTooltip:AddLine(line, HIGHLIGHT_FONT_COLOR:GetRGB()) end
                GameTooltip:Show()
            end)
            f:SetScript("OnLeave", function() GameTooltip:Hide() end)
            -- Beside the slot on the side facing the model. Left column: to its right; right column
            -- and the main hand: to its left; the off-hand: to its right.
            local outward = (btn.IsLeftSide == true or (btn.IsLeftSide == nil and btn:GetID() ~= 16))
            if outward then
                f:SetPoint("LEFT", btn, "RIGHT", 8, 0)
            else
                f:SetPoint("RIGHT", btn, "LEFT", -8, 0)
            end
            btn._vui_status = f
        end
        return f
    end

    local ENCHANT_GREEN = { r = 0.1, g = 1, b = 0.1 }

    PaintStatus = function(btn, slotID)
        local f = StatusIcon(btn)
        if not GetInventoryItemLink("player", slotID) then f:Hide(); return end
        local missing, present = {}, {}
        local applies = false
        -- Only Epic and Legendary gear is expected to be enchanted and gemmed (owner, 2026-10-30):
        -- on anything else a missing enchant or gem is never flagged, but one that IS there still
        -- shows the green check. Quality as PaperDollFrame.lua:1733 reads it (Enum.ItemQuality,
        -- ItemQualitiesDocumentation.lua: Epic 4, Legendary 5).
        local quality = GetInventoryItemQuality("player", slotID)
        local expected = quality == 4 or quality == 5
        -- Enchant. The game can say an item IS enchanted, not whether a slot could be, so a missing
        -- enchant only counts on the ENCHANTABLE list; an enchant anywhere else (12.1.5's glove
        -- scrolls) still counts as present.
        local enchant, enchantColor = EnchantText(slotID)
        if enchant then
            applies = true
            present[#present + 1] = "Enchant: " .. Wrap(ColorHex(enchantColor or ENCHANT_GREEN), enchant)
        elseif expected and SlotIsEnchantable(slotID) then
            applies = true
            missing[#missing + 1] = Wrap(RED, "Enchant Missing")
        end
        -- Gems, read the way Blizzard's own socket display reads them.
        local n, filled, names = GemState(slotID)
        if n > 0 and (expected or filled > 0) then
            applies = true
            for _, g in ipairs(names) do present[#present + 1] = "Gem: " .. g end
            local empty = expected and (n - filled) or 0
            if empty == 1 then missing[#missing + 1] = Wrap(RED, "Gem Missing")
            elseif empty > 1 then missing[#missing + 1] = Wrap(RED, empty .. " Gems Missing") end
        end
        if not applies then f:Hide(); return end
        local tip = {}
        for _, l in ipairs(missing) do tip[#tip + 1] = l end
        for _, l in ipairs(present) do tip[#tip + 1] = l end
        f._tex:SetAtlas(#missing == 0 and ICON_OK or ICON_MISSING)
        f._tip = tip
        -- Title: the item's own name in its quality colour.
        local link = GetInventoryItemLink("player", slotID)
        local okI, itemName = pcall(C_Item.GetItemInfo, link)
        local qc = okI and quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
        f._title = (okI and itemName) or " "
        f._tr, f._tg, f._tb = qc and qc.r or 1, qc and qc.g or 1, qc and qc.b or 1
        f:Show()
    end

    local function PaintSlot(btn)
        if not (btn and btn.GetID) then return end
        local slotID = btn:GetID()
        -- The enchant-and-gem status icon, beside the slot on the side facing the model.
        if db and VUI.QoL_Live("charEnchants") then
            PaintStatus(btn, slotID)
        elseif btn._vui_status then
            btn._vui_status:Hide()
        end
        -- Durability %, top of the icon, only below 100%.
        if db and VUI.QoL_Live("charDurability") then
            local fs = SlotText(btn, "_vui_durability", "TOP", "TOP", 0, -2, "CENTER")
            local ok, cur, max = pcall(GetInventoryItemDurability, slotID)
            if ok and cur and max and max > 0 and cur < max then
                fs:SetText(string.format("%d%%", math.floor(cur / max * 100)))
                local idx = SLOT_ALERT_INDEX[slotID]
                local okA, status = pcall(GetInventoryAlertStatus, idx or 0)
                local c = idx and okA and INVENTORY_ALERT_COLORS and INVENTORY_ALERT_COLORS[status]
                if c then fs:SetTextColor(c.r, c.g, c.b) else fs:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB()) end
                fs:Show()
            else
                fs:Hide()
            end
        elseif btn._vui_durability then
            btn._vui_durability:Hide()
        end
    end

    -- The slot buttons by their global names (PaperDollFrame.xml:820-914).
    local CHARACTER_SLOTS = { "Head", "Neck", "Shoulder", "Back", "Chest", "Shirt", "Tabard", "Wrist",
                              "Hands", "Waist", "Legs", "Feet", "Finger0", "Finger1", "Trinket0", "Trinket1",
                              "MainHand", "SecondaryHand", "Ranged" }   -- Ranged: WoW Forever only (Q9)

    local function RepaintAllSlots()
        for _, name in ipairs(CHARACTER_SLOTS) do
            local b = _G["Character" .. name .. "Slot"]
            if b then pcall(PaintSlot, b) end
        end
    end

    local function UpdateRating()
        local pane = CharacterStatsPane
        if not (pane and pane.ItemLevelFrame and pane.AttributesCategory) then return end
        local on = db and db.charMythicRating and pane.ItemLevelFrame:IsShown()
        local score = 0
        if on and C_ChallengeMode and C_ChallengeMode.GetOverallDungeonScore then
            local ok, s = pcall(C_ChallengeMode.GetOverallDungeonScore)
            score = (ok and type(s) == "number") and s or 0
        end
        if not on or score <= 0 then
            if ratingFrame and ratingShown then
                ratingFrame:Hide()
                ratingShown = false
                -- Put Attributes back where Blizzard puts it (PaperDollFrame.lua:1910-1911), so turning
                -- this off mid-session leaves no gap until Blizzard's next stats update.
                if pane.ItemLevelFrame:IsShown() then
                    pane.AttributesCategory:ClearAllPoints()
                    pane.AttributesCategory:SetPoint("TOP", pane.ItemLevelFrame, "BOTTOM", 0, 0)
                end
            end
            return
        end
        if not ratingFrame then
            ratingFrame = CreateFrame("Frame", nil, pane)
            ratingFrame:SetSize(187, 18)
            ratingFrame:SetPoint("TOP", pane.ItemLevelFrame, "BOTTOM", 0, 0)
            ratingFrame.text = ratingFrame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
            ratingFrame.text:SetPoint("CENTER")
        end
        local hex = "ffffffff"
        local okC, color = pcall(C_ChallengeMode.GetDungeonScoreRarityColor, score)
        if okC and color and color.GenerateHexColor then hex = color:GenerateHexColor() end
        -- Blizzard's own translated label, "Mythic+ Rating: %s" in English, filled the way
        -- ItemRef.lua:266 fills it (audit Q2, 2026-11-01).
        ratingFrame.text:SetText((_G.DUNGEON_SCORE_LINK_RATING or "Mythic+ Rating: %s")
            :format(("|c%s%d|r"):format(hex, score)))
        ratingFrame:Show()
        ratingShown = true
        pane.AttributesCategory:ClearAllPoints()
        pane.AttributesCategory:SetPoint("TOP", ratingFrame, "BOTTOM", 0, 0)
    end

    SetupCharacterSheet = function()
        if not charHooked then
            if PaperDollItemSlotButton_Update then
                hooksecurefunc("PaperDollItemSlotButton_Update", function(btn) pcall(PaintSlot, btn) end)
            end
            if PaperDollFrame_UpdateStats then
                hooksecurefunc("PaperDollFrame_UpdateStats", function() pcall(UpdateRating) end)
            end
            -- An item's tooltip data can arrive after the slot was painted (owner, 2026-12-01, the 12.1.7 patch
            -- day: red X on boots, chest, shoulders while hovering showed the enchant; reopening the window
            -- fixed it). The game then sends TOOLTIP_DATA_UPDATE, and Blizzard's item tooltip refreshes on it
            -- when the ID is nil or matches its data's dataInstanceID (GameTooltip.lua:969-975,
            -- TooltipDataHandler.lua:423-426). Same rule here, only while the character sheet is shown, and at
            -- most one repaint per 0.2 s (an update without an ID matches everything).
            local tipFrame, queued = CreateFrame("Frame"), false
            pcall(tipFrame.RegisterEvent, tipFrame, "TOOLTIP_DATA_UPDATE")
            tipFrame:SetScript("OnEvent", function(_, _, dataInstanceID)
                local pdf = _G.PaperDollFrame
                if queued or not (pdf and pdf:IsVisible()) then return end
                local match = dataInstanceID == nil
                for _, id in pairs(slotDataID) do
                    if id == dataInstanceID then match = true; break end
                end
                if not match then return end
                queued = true
                C_Timer.After(0.2, function() queued = false; RepaintAllSlots() end)
            end)
            charHooked = true
        end
        RepaintAllSlots()
        pcall(UpdateRating)
    end
end)()

-- ── Options Panel ───────────────────────────────────────────
local function InitializeOptions()
    local category, layout = VUI.RegisterSettingsCategory(SETTINGS_LABEL)

    -- Section headers, the way Blizzard's own Options pages are laid out and as Interface does
    -- (layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(...)),
    -- Blizzard_SettingsDefinitions_Frame/Interface.lua:18). Owner's request, 2026-10-30: the page
    -- was one long list. Every section holds at least two options (his rule; qol_sections_test).
    -- Order is presentation only; every key is unchanged.
    local function Header(name)
        if layout and layout.AddInitializer and CreateSettingsListSectionHeaderInitializer then
            layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(name))
        end
    end

    -- An option another addon has taken over (VUI.SetOptionUnavailable; /way when another AddOn
    -- handles it, and Lib's Conflicts.lua -- a retired VeritasUI module also used it for repair and grey-selling):
    -- greyed, with the reason added to the tooltip. The runtime gates are SellJunkOn / RepairOn.
    local function TipWithReason(tip, key)
        local reason = OptionUnavailable(key)
        if type(reason) ~= "string" then return tip end
        return tip .. "\n\n" .. VUI.COL.RED .. reason .. "|r"
    end
    local function GreyIfUnavailable(initializer, key)
        if OptionUnavailable(key) and initializer and initializer.AddModifyPredicate then
            initializer:AddModifyPredicate(function() return false end)
        end
    end

    -- Quest Options, Repair Funding and Whisper Sound are drawn by Lib's cover dropdown (v1.59.0,
    -- VeritasUI_Lib/SettingsCoverDropdown.lua): no Blizzard dropdown row on the page, because a Blizzard dropdown
    -- row filled in with our data is reused by Blizzard's own pages and taints them (Options > Social's
    -- IsUserOAuthed blocked). Blizzard's own dropdown only if Lib is older than this module.

    local function AddCheckbox(key, name, tip, onChange)
        local setting = Settings.RegisterAddOnSetting(
            category, ADDON_NAME .. "_" .. key, key,
            db, type(UNIVERSAL[key]), name, UNIVERSAL[key])   -- ACCOUNT table: every
        setting:SetValueChangedCallback(function(_, value)
            -- Live variant: every QoL toggle applies mid-session (v1.6.28
            -- pattern) — the old PrintOnOff instructed a needless /reload.
            VUI.PrintOnOffLive("Quality of Life", name, value)
            if onChange then onChange(value) end
        end)
        local init = Settings.CreateCheckbox(category, setting, TipWithReason(tip, key))
        GreyIfUnavailable(init, key)
        return init
    end

    Header("Character and Gear")
    AddCheckbox("showItemLevels", "Show Item Levels",
        "Shows item levels on gear in your bags, bank, character panel and at merchants.",
        function(value)
            -- Live-apply BOTH ways. Enable-only was the bug: the module's stated contract is
            -- that every QoL toggle applies mid-session, and this one needed a /reload to take
            -- effect in the off direction.
            if value then
                SetupItemLevels()
            elseif HideAllItemLevelOverlays then
                HideAllItemLevelOverlays()
            end
        end)

    -- Each one repaints the open character window at once; the hooks are installed on first use.
    local function CharSheetChanged() SetupCharacterSheet() end

    AddCheckbox("charEnchants", "Show Enchants and Gems on Character Sheet",
        "Beside each slot on the character window that can hold an enchant or gems: a green check "
        .. "when they are all there, a red X when one is missing. Hover it to see which.",
        CharSheetChanged)

    AddCheckbox("charDurability", "Show Durability on Character Sheet",
        "Shows each item's durability on its slot when it is below 100%, in yellow when it is low "
        .. "and red when it is broken, the same colours as the armour figure.",
        CharSheetChanged)

    -- Not in WoW Forever: no Mythic+ there (Blizzard_ChallengesUI loads in standard and mists only, Gethe
    -- forever 1.60.1.70790; the owner's probe found no Mythic+ dungeons).
    if not VUI.IS_FOREVER then
        AddCheckbox("charMythicRating", "Show Mythic+ Rating on Character Sheet",
            "Shows your Mythic+ rating just below your item level, in its rating colour. Hidden while "
            .. "you have no rating.",
            CharSheetChanged)
    end

    -- CharacterStats.lua reads both at hover time, so they apply at once with no callback.
    -- Not in WoW Forever: rating converts at a flat rate there (owner's probe 2026-11-06), nothing to show.
    if not VUI.IS_FOREVER then
        AddCheckbox("charDiminishingReturns", "Show Diminishing Returns",
            "In the character window's Critical Strike, Haste, Mastery, Versatility, Leech, Avoidance and "
            .. "Speed tooltips: how much of your rating diminishing returns take away, and how much more "
            .. "rating you can add before the next penalty.")
    end

    AddCheckbox("charStatHighlight", "Highlight Gear for Stats",
        "Hover a stat in the character window, such as Stamina or Critical Strike, to highlight the gear "
        .. "that has it.")

    -- AutoEquip.lua (v1.67.0, owner's request): one checkbox to turn it on, then one per quality under it.
    -- WoW Forever only (owner, 2026-11-26): pieces are compared by score (VeritasUI_Lib GearScore.lua), for the
    -- playstyle below; on Retail the options are not shown until it has its own stat weights.
    if VUI.IS_FOREVER then
        local equipTip = "Puts on gear from your bags that beats what you're wearing in that slot, or fills an "
            .. "empty slot. Each piece is scored by how much its stats are worth to your playstyle at your level, "
            .. "and the higher score wins. Only gear you can use, never gear that would bind when equipped, never a "
            .. "lighter armor type. Trinkets are left alone, and weapons only replace one of the same kind. Not in "
            .. "combat. Each swap is named in chat. Choose which qualities count and your playstyle below."
        local equipInit = AddCheckbox("autoEquip", "Auto Equip Upgrades", equipTip,
            function(value) if value and VUI.QoL_AutoEquipRun then VUI.QoL_AutoEquipRun() end end)
        local QUALITY_ROWS = {
            { "autoEquipPoor",      "Poor (Grey)" },
            { "autoEquipCommon",    "Common (White)" },
            { "autoEquipUncommon",  "Uncommon (Green)" },
            { "autoEquipRare",      "Rare (Blue)" },
            { "autoEquipEpic",      "Epic (Purple)" },
            { "autoEquipLegendary", "Legendary (Orange)" },
        }
        for _, q in ipairs(QUALITY_ROWS) do
            local init = AddCheckbox(q[1], q[2], q[2] .. " gear counts as an upgrade.",
                function(value) if value and VUI.QoL_AutoEquipRun then VUI.QoL_AutoEquipRun() end end)
            if init and equipInit and VUI.SettingsSubOption then
                VUI.SettingsSubOption(init, ADDON_NAME .. "_autoEquip", function() return db.autoEquip end)
            end
        end
        -- The playstyle Auto Equip scores for, per character (PERCHAR.gearProfile; "" = the first).
        local gearProfiles = VUI.GearScore and VUI.GearScore.Profiles
            and VUI.GearScore.Profiles(select(2, UnitClass("player")))
        if gearProfiles and gearProfiles[1] and VUI.AddCoverDropdown and cdb then
            local profSetting = Settings.RegisterAddOnSetting(category, ADDON_NAME .. "_gearProfile", "gearProfile",
                cdb, "string", "Playstyle", PERCHAR.gearProfile)
            profSetting:SetValueChangedCallback(function()
                if db.autoEquip and VUI.QoL_AutoEquipRun then VUI.QoL_AutoEquipRun() end
                if VUI.QoL_UpgradeMarksRefresh then VUI.QoL_UpgradeMarksRefresh() end
            end)
            -- Not greyed by Auto Equip (audit 2026-12-11 Q6): Upgrade Arrows, Gain in Tooltips and the Auction
            -- House's Upgrades all score by it too, and they are on while Auto Equip is off (its default).
            VUI.AddCoverDropdown(layout, { category = category, setting = profSetting, name = "Playstyle",
                tooltip = "How you play this character. Auto Equip, Upgrade Arrows, Gain in Tooltips and the Auction "
                    .. "House's Upgrades score each piece by what its stats are worth to this playstyle at your level. "
                    .. "Each character keeps its own.",
                getOptions = function()
                    local c = Settings.CreateControlTextContainer()
                    for i, p in ipairs(gearProfiles) do c:Add(i == 1 and "" or p.id, p.name) end
                    return c:GetData()
                end })
        end
    end
    -- UpgradeMarks.lua: Show Upgrade Arrows, Show Gain in Tooltips (WoW Forever only; it checks).
    if VUI.QoL_UpgradeOptions then VUI.QoL_UpgradeOptions(AddCheckbox) end

    Header("Merchants and Trainers")
    -- Mid-session enable: MERCHANT_SHOW/CLOSED are registered at PLAYER_LOGIN
    -- only if a merchant feature was already on.  If BOTH were off at login,
    -- enabling one later did nothing until /reload — the only QoL toggle that
    -- violated the module's live-apply pattern.  RegisterEvent is idempotent,
    -- so registering again from the callback is safe; disable needs no
    -- unregister (the MERCHANT_SHOW handler gates on the db flags).
    local function EnsureMerchantEvents(value)
        if value then
            frame:RegisterEvent("MERCHANT_SHOW")
            frame:RegisterEvent("MERCHANT_CLOSED")
        end
    end

    AddCheckbox("autoSellJunk", "Auto Sell Junk",
        "Sells your grey items when you visit a merchant. Bags you set to ignore junk selling in their "
        .. "bag menu are left alone. Pick items to keep or to sell anyway in Junk Lists.",
        EnsureMerchantEvents)
    -- v1.80.0 (JunkLists.lua): a sub-option and the Junk Lists window's Open button (Blizzard's own button row,
    -- CreateSettingsButtonInitializer, as Advanced Options' page). No new locals: this function is long.
    if VUI.QoL_JunkOptions then
        VUI.QoL_JunkOptions(layout, AddCheckbox(
            "junkKeepUnboundGear", "Keep Unbound Grey Gear",
            "Grey weapons and armor that are not bound to you are kept, so you can sell them on the Auction "
            .. "House instead. Other greys are still sold."))
    end

    AddCheckbox("autoRepair", "Auto Repair",
        "Repairs your gear at repair vendors. Choose who pays under Repair Funding.",
        EnsureMerchantEvents)

    -- Repair Funding dropdown — appears directly below the Auto Repair checkbox.
    local repairSetting = Settings.RegisterAddOnSetting(
        category,
        ADDON_NAME .. "_repairFunding",
        "repairFunding",
        -- ⚠ One of the two per-character Settings controls in this module (Playstyle, gearProfile, is the other;
        -- audit 2026-12-11 Q15). Every other setting here
        -- goes through AddCheckbox, which correctly targets the ACCOUNT table -- so unlike
        -- Interface there is no mixed loop, just this one registration that must not use `db`.
        cdb,
        type(PERCHAR.repairFunding),
        "Repair Funding",
        PERCHAR.repairFunding
    )
    repairSetting:SetValueChangedCallback(function(_, value)
        local label = value == "guild" and "Guild + Personal" or "Personal Only"
        VUI.Print("Quality of Life", "Repair Funding: " .. label)
    end)
    local function GetRepairFundingOptions()
        local container = Settings.CreateControlTextContainer()
        container:Add("guild",    "Guild + Personal")
        container:Add("personal", "Personal Only")
        return container:GetData()
    end
    local repairTip = TipWithReason("Guild + Personal uses guild funds first when your guild allows it, then "
        .. "your own gold. Personal Only always uses your own gold.", "autoRepair")
    if VUI.AddCoverDropdown then
        VUI.AddCoverDropdown(layout, { category = category, setting = repairSetting, name = "Repair Funding",
            getOptions = GetRepairFundingOptions, tooltip = repairTip,
            isEnabled = function() return not OptionUnavailable("autoRepair") end })
    else
        GreyIfUnavailable(Settings.CreateDropdown(category, repairSetting, GetRepairFundingOptions, repairTip),
            "autoRepair")
    end

    AddCheckbox("trainAllButton", "Train All Button",
        "Adds a Train All button beside Train at trainers, learning everything available that you "
        .. "can afford. Learning a new profession still asks first.",
        function(value) if value then SetupTrainAll() else RefreshTrainAll() end end)

    Header("Quests and Dialogue")
    AddCheckbox("pickOnlyGossip", "Pick Only Dialogue Option",
        "When an NPC has just one dialogue option and no quests, it is picked for you. Hold the Hold "
        .. "Key (Shift unless you change it below) while talking to the NPC to see the dialogue instead.",
        UpdateNpcEvents)

    AddCheckbox("autoAcceptQuest", "Auto Accept Quests",
        "Accepts quests when an NPC offers them. Grey (trivial) quests and PvP quests are left for "
        .. "you. Hold the Hold Key while talking to the NPC to choose yourself.",
        UpdateNpcEvents)

    AddCheckbox("autoTurnInQuest", "Auto Turn In Quests",
        "Hands in completed quests. If you have to choose a reward, the quest costs gold, or handing "
        .. "it in would spend currency, an account-bound item or, on a repeatable quest, crafting "
        .. "reagents, you still choose. Hold the Hold Key while talking to the NPC to do it yourself.",
        UpdateNpcEvents)

    if VUI.QoL_NpcOptionsDropdown then
        VUI.QoL_NpcOptionsDropdown(category, db, ADDON_NAME, TipWithReason, layout)
    end
    if VUI.QoL_NpcHoldKeyDropdown then   -- v1.80.0 (Automation.lua)
        VUI.QoL_NpcHoldKeyDropdown(category, db, ADDON_NAME, TipWithReason, layout)
    end

    -- Not in WoW Forever: no world quests there (owner, 2026-11-06; its published feature list has none).
    if not VUI.IS_FOREVER then
        AddCheckbox("untrackWorldQuestsOnUnfocus", "Untrack World Quests When Unfocused",
            "A world quest you clicked on the map leaves the objective tracker when you click it again, the "
            .. "way other quests stop being highlighted. World quests you tracked yourself (Shift-click or "
            .. "Track) stay.")
    end

    Header("Progress")
    AddCheckbox("followReputationGains", "Track Latest Reputation",
        "The reputation bar switches to whichever faction you most recently earned "
        .. "reputation with. During combat, it switches once combat ends.",
        function(value)
            if value then RepFollowStart() else RepFollowStop() end
        end)

    -- WoW Forever: the bar clicks of Journeys Shortcuts work there (owner uses them), but there is no Journeys
    -- window, so the same option is offered as Bar Shortcuts (audit 2026-11-09 Q5, owner). Retail's row is below.
    if VUI.IS_FOREVER then
        -- No honor bar shortcut in WoW Forever: it has no PvP window to open (audit 2026-12-11 Q10, Journeys.lua).
        AddCheckbox("journeysShortcuts", "Bar Shortcuts",
            "Click the experience bar to open Character Info, or the reputation bar to open that faction's page.")
    end

    -- WoW Forever only: Retail characters learn their class spells without a trainer. Under Progress (it is
    -- about your level), which in Forever would otherwise hold Track Latest Reputation alone (v1.70.0).
    if VUI.IS_FOREVER then
        AddCheckbox("trainerButton", "Show Trainer Button by the Minimap",
            "Shows a button by the minimap when your class trainer or one of your profession trainers has "
            .. "something new for you to learn, with that trainer's icon. Click it to see the trainers' lists, with "
            .. "what you can learn now and what comes later. Each list is saved when you talk to that trainer. "
            .. "You can also type /qol trainer.",
            function(value) if VUI.QoL_TrainerButtonSet then VUI.QoL_TrainerButtonSet(value) end end)
        -- Sub-option (owner, 2026-11-05): the list one click away even with nothing new to learn.
        local alwaysInit = AddCheckbox("trainerButtonAlways", "Always Show Trainer Button",
            "Keeps the trainer button by the minimap even when there is nothing new to learn, dimmed until "
            .. "there is. Hover it to see your next skills and the levels they come at.",
            function() if VUI.QoL_TrainerButtonRefresh then VUI.QoL_TrainerButtonRefresh() end end)
        if alwaysInit and VUI.SettingsSubOption then
            VUI.SettingsSubOption(alwaysInit, ADDON_NAME .. "_trainerButton", function() return db.trainerButton end)
        end
    end

    -- Not in WoW Forever: no renown and no Great Vault there (owner, 2026-11-06), nor Delves (Blizzard_Delves*
    -- load in standard only) or a Journeys window (Blizzard_EncounterJournal loads in standard and classic
    -- only; Gethe forever 1.60.1.70790).
    if not VUI.IS_FOREVER then
        AddCheckbox("repBarRenownLevel", "Show Renown Level on Reputation Bar",
            "Adds your renown level to the end of the reputation bar's text, such as [18/20]. Past the "
            .. "top renown, it counts the levels earned beyond it, such as [21/20].",
            SetRenownOnRepBar)

        AddCheckbox("greatVaultButton", "Show Great Vault Button by the Minimap",
            "Shows the Great Vault button under the minimap's mail icon whenever your vault holds "
            .. "something, including last week's rewards. Click it to open the vault.",
            GreatVault.Set)

        -- Key stays `delveNemesisCount` (saved on every account); only the label widened when
        -- Labyrinth chambers joined it in v1.20.0.
        AddCheckbox("delveNemesisCount", "Show Delve Counts",
            -- The /qol delve* tuning commands are deliberately not listed here: they are the
            -- owner's placement knobs, and the shipped defaults are already tuned.
            "Shows the count on the objective icon without hovering it: Nemesis groups left in "
            .. "a Delve, or chambers completed in a Labyrinth. A checkmark replaces the number "
            .. "when you're done.",
            function(value)
                if value then DelveStartCount() else DelveStopCount() end
            end)

        AddCheckbox("journeysShortcuts", "Journeys Shortcuts",
            "Adds the Show as Experience Bar checkbox to the Delve and Prey cards in the Journeys window, "
            .. "and lets you click the reputation bar to open that faction's page, the honor bar to "
            .. "open the PvP window, or the experience bar to open Character Info.")
    end

    Header("Maps")
    AddCheckbox("wayCommand", "/way Waypoints",
        "Type /way and map coordinates, such as /way 45.2 56.3, to place WoW's own map pin and "
        .. "arrow there. Add a map number for another zone, such as /way #2351 45.2 56.3, and type "
        .. "/way clear to remove it.",
        SetWayCommand)

    local notesOptInit = AddCheckbox("mapNotesEnabled", "Map Notes",
        "Leave notes on the World Map with a name, an icon and your own notes: click the Notes button under the "
        .. "map's Map Pin button and then the map, or Shift-click the map, or type /note and a few words to leave "
        .. "one where you're standing. Click a note to edit it, set it as your waypoint or remove it, and "
        .. "Shift-right-click the map to remove the notes on it, or all of them. Turning this off hides your notes "
        .. "until you turn it back on.",
        function(value)
            if value then
                SLASH_VERITASUI_MAPNOTE1, SLASH_VERITASUI_MAPNOTE2 = "/note", "/mapnote"
                SlashCmdList["VERITASUI_MAPNOTE"] = MapNoteCommand
            elseif MapNotesAPI.CloseEditor then
                MapNotesAPI.CloseEditor()
            end
            MapNotesRefresh()
            if MapNotesAPI.MinimapRefresh then MapNotesAPI.MinimapRefresh() end
            if MapNotesAPI.RefreshMapButton then MapNotesAPI.RefreshMapButton() end
        end)
    local notesMinimapInit = AddCheckbox("mapNotesMinimap", "Show Map Notes on Minimap",
        "Shows your notes' icons on the minimap while they are close enough to be in its view. Hover one to "
        .. "see its name and notes.",
        function() if MapNotesAPI.MinimapRefresh then MapNotesAPI.MinimapRefresh() end end)
    if notesMinimapInit and notesOptInit and VUI.SettingsSubOption then
        VUI.SettingsSubOption(notesMinimapInit, ADDON_NAME .. "_mapNotesEnabled",
            function() return db.mapNotesEnabled end)
    end

    Header("Tooltips")
    AddCheckbox("tooltipTarget", "Show Target in Tooltips",
        "Adds who a player or NPC is targeting to their tooltip, in green when it's you. Left out "
        .. "where the game hides it from addons, such as some fights in instances.",
        function(value) if value then SetupTooltipLines() end end)

    AddCheckbox("tooltipMount", "Show Mount in Tooltips",
        "Adds the mount a player is riding to their tooltip, with a check if you own it and a red X "
        .. "if you don't. Left out where the game hides buffs from addons, such as in instances.",
        function(value) if value then SetupTooltipLines() end end)

    AddCheckbox("tooltipClassNames", "Class-Colored Names in Tooltips",
        "Shows a player's name in their class color when you hover them, friend or foe. The rest of "
        .. "the tooltip is unchanged. Left as it is where the game hides a player's class from addons.",
        function(value) if value then SetupTooltipLines() end end)

    -- Not in WoW Forever: the long line is a renown reputation's, and Forever has no renown (owner, 2026-11-06).
    if not VUI.IS_FOREVER then
        AddCheckbox("tooltipWrapParagon", "Wrap Long Reputation Tooltip Lines",
            "Fixes the tooltip of a reputation past its last rank, whose long line runs off the right edge: "
            .. "the line is wrapped to fit inside the tooltip.")
    end

    AddCheckbox("tooltipFactionColors", "Faction Colors in Tooltips",
        "Shows a player's faction, Horde or Alliance, in the game's own faction red or blue when you "
        .. "hover them. The rest of the tooltip is unchanged.",
        function(value) if value then SetupTooltipLines() end end)

    -- NameplateAuraTips.lua: WoW Forever only (it checks).
    if VUI.QoL_NameplateAuraTipsOption then VUI.QoL_NameplateAuraTipsOption(AddCheckbox) end

    -- v1.72.0 (owner's request, joining a guild): one place for the guild options.
    Header("Guild and Friends")
    if VUI.QoL_InvitesDropdowns then   -- v1.81.0 (Invites.lua): replaces Accept Invites from Guildmates
        VUI.QoL_InvitesDropdowns(category, db, layout, TipWithReason)
    end

    AddCheckbox("tooltipGuildRank", "Show Guild Rank in Tooltips",
        "A player's guild line in their tooltip names their rank too, such as Officer of <Your Guild>.",
        function(value) if value then SetupTooltipLines() end end)

    AddCheckbox("tooltipGuildmates", "Highlight Guildmates in Tooltips",
        "The guild line of someone in your own guild is shown in your guild chat color, so you can spot "
        .. "guildmates at a glance.",
        function(value) if value then SetupTooltipLines() end end)

    local socialInit = AddCheckbox("socialTooltips", "Online Lists on the Guild and Social Buttons",
        "Hover the Guild & Communities button on the micro menu to see who in your guild is online, or the "
        .. "Social button beside the chat window to see your friends who are in game. Click a name to whisper, "
        .. "Shift-click to invite.",
        function(value) if VUI.QoL_SocialTooltipsSet then VUI.QoL_SocialTooltipsSet(value) end end)
    local notesInit = AddCheckbox("socialGuildNotes", "Show Guild Notes",
        "Each guild member's public note follows their name in the guild list.")
    if notesInit and socialInit and VUI.SettingsSubOption then
        VUI.SettingsSubOption(notesInit, ADDON_NAME .. "_socialTooltips", function() return db.socialTooltips end)
    end

    Header("General")
    -- LootSparkles.lua: only where the game has the setting (it checks).
    if VUI.QoL_LootSparklesOption then VUI.QoL_LootSparklesOption(AddCheckbox) end
    AddCheckbox("afkScreen", "AFK Screen",
        "When you go AFK, hides the UI and slowly circles the camera, showing your name, level, "
            .. (VUI.IS_FOREVER and "guild rank" or "item level") .. " and zone. Also helps prevent screen burn-in.",
        function(value)
            if value then AFK_StartPoll() end
        end)

    AddCheckbox("skipCinematics", "Skip Cinematics",
        "Pressing Escape during a cinematic or movie skips it straight away instead of asking "
        .. "first. Scenes you can only leave by exiting a vehicle still ask.",
        function(value) if value then SetupSkipCinematics() end end)

    -- Both hooks check the saved value each time, so turning either off applies at once; turning
    -- one on installs its hook the first time.
    AddCheckbox("fillDeleteConfirm", "Fill In DELETE",
        "When you delete a valuable item, types DELETE into the confirmation for you, so you only "
        .. "have to press Enter or click Yes.",
        function(value) if value then SetupDeleteFill() end end)

    local resInit = AddCheckbox("autoAcceptRes", "Auto Accept Resurrection",
        "Accepts a resurrection another player casts on you, as soon as the game allows it. A "
        .. "resurrection cast in combat is left to you unless Also in Combat is on.")
    local resCombatInit = AddCheckbox("autoAcceptResCombat", "Also in Combat",
        "Also accepts a resurrection cast during combat, such as a battle resurrection in a raid or "
        .. "Mythic+ dungeon.")
    if resCombatInit and resInit and VUI.SettingsSubOption then
        VUI.SettingsSubOption(resCombatInit, ADDON_NAME .. "_autoAcceptRes",
            function() return VUI.QoL_Live("autoAcceptRes") end)
    end

    AddCheckbox("autoUnwrapCollections", "Auto Unwrap Collections",
        "New mounts, pets and toys are unwrapped for you, so they are ready to use without clicking the "
        .. "gift in the Collections journal first.")

    local openInit = AddCheckbox("autoOpenContainers", "Auto Open Containers",
        "Opens bags, satchels and other items marked Right Click to Open as they reach your bags, one "
        .. "at a time. Never in combat, and never while a vendor, bank, mailbox, guild bank, auction "
        .. "house or trade window is open. Locked lockboxes are left alone.",
        function(value) if value and VUI.QoL_OpenContainers then VUI.QoL_OpenContainers() end end)
    -- Not in WoW Forever: no warbound items there (owner, 2026-11-06).
    local warboundInit = not VUI.IS_FOREVER
        and AddCheckbox("autoOpenContainersExcludeWarbound", "Not Warbound Containers",
        "Leaves warbound containers (bound to your account) for you to open on the character you choose.")
    if warboundInit and openInit and VUI.SettingsSubOption then
        VUI.SettingsSubOption(warboundInit, ADDON_NAME .. "_autoOpenContainers",
            function() return db.autoOpenContainers end)
    end

    Header("Chat")
    -- Chat.lua reads these two at the moment they apply, so they take effect at once with no callback.
    AddCheckbox("chatItemTooltips", "Item Tooltips in Chat",
        "Hover a link in chat, such as an item, spell, achievement or quest, to see its tooltip without "
        .. "clicking it.")

    AddCheckbox("chatClassColorNames", "Class-Colored Names in Messages",
        "The names of people in your group are shown in their class colour where they appear in a "
        .. "chat message, not only as the sender.")

    AddCheckbox("chatShortChannels", "Abbreviate Channel Names",
        "Chat shows short channel names: [G] for Guild, [O] for Officer, [P] for Party, [R] for Raid, [I] "
        .. "for Instance, and the number for numbered channels, such as [2] for Trade. New lines only.")

    AddCheckbox("chatArrowKeys", "Arrow Keys in Chat",
        "While you type in the chat box, the Left and Right arrow keys move the cursor instead of turning your "
        .. "character, without holding Alt. Alt+Up and Alt+Down still bring back the lines you typed before.",
        function() if VUI.QoL_ChatArrowKeys then VUI.QoL_ChatArrowKeys() end end)

    AddCheckbox("chatNeverFade", "Messages Never Fade",
        "Chat messages stay in the chat window instead of fading away after two minutes.",
        function() if VUI.QoL_ChatNeverFade then VUI.QoL_ChatNeverFade() end end)

    if VUI.QoL_HideAddonsDropdown then
        VUI.QoL_HideAddonsDropdown(category, db, ADDON_NAME, layout)
    end

    if VUI.QoL_ChatSpamDropdown then
        VUI.QoL_ChatSpamDropdown(category, db, layout, TipWithReason)
    end

    if VUI.QoL_WhisperSoundDropdown then
        VUI.QoL_WhisperSoundDropdown(category, db, ADDON_NAME, layout)
    end

    AddCheckbox("chatRememberLines", "Remember Chat History",
        "Each chat window's last 100 lines come back, in grey, when you log in or reload. They are kept "
        .. "for each character on this computer, whispers included. Turning this off deletes them.",
        function(value) if VUI.QoL_ChatRemember then VUI.QoL_ChatRemember(value) end end)

    AddCheckbox("chatRememberTyped", "Remember Typed History",
        "The last 5 lines you typed in the chat box, commands included, stay in its history after you log "
        .. "in or reload, so you can bring them back as you do this session's. Kept for each character on "
        .. "this computer, whispers included. Turning this off deletes them.",
        function(value) if VUI.QoL_ChatRememberTyped then VUI.QoL_ChatRememberTyped(value) end end)

    AddCheckbox("chatCopyButton", "Copy Chat Button",
        "Adds a button beside the chat window, above the chat menu button, that shows the chat tab's text, "
        .. "ready to copy.",
        function(value) if VUI.QoL_CopyChatButtonShown then VUI.QoL_CopyChatButtonShown(value) end end)

    AddCheckbox("timestampAllMessages", "Timestamp Every Message",
        "Adds the chat timestamp to system, loot, money, achievement, experience and reputation "
        .. "messages, and VeritasUI's own messages, not just player chat. Uses the format chosen in "
        .. "Options > Social > Chat Timestamps; with that at None, nothing is added. A few lines the "
        .. "chat window writes itself, such as /played, can't be stamped.",
        SetTimestampAll)

    Settings.RegisterAddOnCategory(category)
    settingsCategoryID = category:GetID()
    VUI.RegisterSettingsLabel(SETTINGS_LABEL)
end

-- ── Events ──────────────────────────────────────────────────
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("USER_WAYPOINT_UPDATED")
frame:RegisterEvent("PLAYER_FLAGS_CHANGED")
frame:RegisterEvent("PLAYER_STARTED_MOVING")

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        -- Account table only: no identity yet, so cdb comes back nil. VUI.BindScopedDB replaces
        -- the hand-rolled seeding loop that used to live here -- that loop wrote EVERY default
        -- into the account root, which is the mechanism behind the pinning defect (audit D8), so
        -- it had to go rather than sit alongside the binder. It also deep-copies, where this loop
        -- assigned table defaults by reference.
        db = VUI.BindScopedDB("VeritasUI_QualityOfLifeDB", UNIVERSAL, PERCHAR,
            { "mapNotes", "wayWatch", "afkUIDirty" })   -- not settings: Copy From... leaves them (audit L1)
        -- InitializeOptions moved to PLAYER_LOGIN: Settings.RegisterAddOnSetting
        -- captures the table it is handed, so it must receive the per-character
        -- slot, which does not exist yet here.
        self:UnregisterEvent("ADDON_LOADED")

    elseif event == "PLAYER_LOGIN" then
        -- Identity is available: bind BOTH tables. `db` is account-wide, so every universal
        -- read site below is unchanged; `cdb` holds repairFunding, afkUIDirty and mapNotes.
        -- This character's map notes, watched waypoint and AFK recovery flag are its own, not settings: Lib's
        -- Copy From... and its Undo leave them as they are (audit 2026-11-27 L1).
        db, cdb = VUI.BindScopedDB("VeritasUI_QualityOfLifeDB", UNIVERSAL, PERCHAR,
            { "mapNotes", "wayWatch", "afkUIDirty" })
        cdb = cdb or VUI.SessionCharDB("Quality of Life", PERCHAR)
        -- Gear scoring (VeritasUI_Lib GearScore.lua) reads this character's playstyle from here.
        if VUI.GearScore then VUI.GearScore.GetChoice = function() return cdb and cdb.gearProfile end end

        -- ⚠ MUST run before any universal read below, or every feature acts on the pre-migration
        -- value for the whole session. Note MIGRATE_UNIVERSAL, not UNIVERSAL: the retired map-coordinate
        -- keys are absent from UNIVERSAL but must still be promoted, so RetireWorldMapCoords sees a
        -- pre-scope player's real choice.
        --
        -- THIS IS WHERE AUDIT FINDING D8 DISSOLVES. The Delve placement keys stop being
        -- per-character at all, so nothing can pin a stale copy of a shipped default ever again --
        -- and the digit-1 value confirmed in game at v1.13.4 finally reaches every character
        -- instead of only the one it was tuned on.
        local promoted = VUI.MigrateScopedDB("VeritasUI_QualityOfLifeDB", MIGRATE_UNIVERSAL,
                                             PERCHAR, "__vuiScopeMigrated")
        if promoted then
            local names = {}
            for k in pairs(promoted) do names[#names + 1] = k end
            table.sort(names)
            VUI.Print("Quality of Life", "settings now shared across characters: "
                .. table.concat(names, ", ") .. "  (taken from this character)")
        end
        -- Drop every superseded Delve key. Each measured the count's position from an
        -- origin that no longer exists -- delveCountOffsetY from the icon's bottom edge,
        -- then delveCountCenterY/X from its centre. delveCountCenterX1 was the centred design's
        -- per-glyph correction; its replacement is delveCountInsetX1, in corner-inset units,
        -- so the old key must go for the same reason as the others. Keeping any of
        -- them would be a silent lie about where the number is: a stored "6 right of centre"
        -- is a completely different place read as "6 in from the right edge". delveTintAlpha
        -- goes too -- the scrim it controlled no longer exists. Same self-clean the AH
        -- module does for its orphaned db.shopping.
        db.delveCountOffsetY  = nil
        db.delveCountCenterY  = nil
        db.delveCountCenterX  = nil
        db.delveCountCenterX1 = nil
        db.delveTintAlpha     = nil
        db.charLabelClassColor = nil   -- v1.69.0: the Class-Colored Labels option is gone (owner)
        db.autoAcceptGuildInvites = nil   -- v1.81.0: replaced by Accept Group Invites From (Invites.lua)
        if _G.TomTom or (IsAddOnLoaded and IsAddOnLoaded("TomTom")) then
            VUI.SetOptionUnavailable(ADDON_NAME, "wayCommand", "Another AddOn is installed that handles /way.")
        end
        InitializeOptions()
        -- Belt-and-suspenders: if we crashed or disconnected while the AFK
        -- screen was up, UIParent alpha and MinimapCluster are left hidden.
        -- Gated on the persisted dirty flag rather than run unconditionally:
        -- UIParent:SetAlpha(1) genuinely is a no-op at the default, but
        -- MinimapCluster:Show() is not — running it on every login un-hid a
        -- minimap that another addon or an Edit Mode layout had deliberately
        -- hidden, which is precisely what AFK_Exit goes out of its way to avoid.
        if cdb and cdb.afkUIDirty then
            UIParent:SetAlpha(1)
            if MinimapCluster then MinimapCluster:Show() end
            cdb.afkUIDirty = false
        end

        if db.showItemLevels then SetupItemLevels()     end
        RetireWorldMapCoords()
        RetireMinimapCoords()

        if SellJunkOn() or RepairOn() then
            self:RegisterEvent("MERCHANT_SHOW")
            self:RegisterEvent("MERCHANT_CLOSED")
        end

        if VUI.QoL_Live("afkScreen") then AFK_StartPoll() end

        -- Starts unconditionally when enabled: the ticker's own body is cheap and
        -- early-outs unless a Delve plaque is on screen, so there is nothing to
        -- register or unregister on zone changes.
        -- Not in WoW Forever: no Delves, renown or Great Vault there (the options are not offered either).
        if db.delveNemesisCount and not VUI.IS_FOREVER then DelveStartCount() end

        if db.followReputationGains then RepFollowStart() end
        if db.repBarRenownLevel and not VUI.IS_FOREVER then SetRenownOnRepBar(true) end
        if db.greatVaultButton and not VUI.IS_FOREVER then GreatVault.Set(true) end
        if VUI.QoL_Live("fillDeleteConfirm") then SetupDeleteFill() end
        if VUI.QoL_Live("skipCinematics") then SetupSkipCinematics() end
        UpdateNpcEvents()
        if VUI.QoL_Live("trainAllButton") then SetupTrainAll() end
        if db.tooltipTarget or db.tooltipMount or db.tooltipClassNames or db.tooltipFactionColors
            or db.tooltipGuildRank or db.tooltipGuildmates then
            SetupTooltipLines()
        end
        if db.timestampAllMessages then SetTimestampAll(true) end
        if db.charEnchants or db.charDurability or db.charMythicRating then SetupCharacterSheet() end

        -- /way: registered only while the option is on and the other /way AddOn is absent (both claim it).
        if OptionUnavailable("wayCommand") then
            VUI.Print("Quality of Life",
                VUI.COL.YELLOW .. "/way|r is handled by another AddOn you have installed.")
        elseif db.wayCommand then
            SetWayCommand(true)
        end
        if db.mapNotesEnabled then
            SLASH_VERITASUI_MAPNOTE1, SLASH_VERITASUI_MAPNOTE2 = "/note", "/mapnote"
            SlashCmdList["VERITASUI_MAPNOTE"] = MapNoteCommand
        end
        -- The waypoint we were watching before a /reload or relog (Q3): watch it again.
        if C_Map and C_Map.GetUserWaypoint then StartWaypointTracking(true) end

        self:UnregisterEvent("PLAYER_LOGIN")
        -- Login line removed (suite-wide audit S2): Lib prints the one "VeritasUI vX loaded" line.

    elseif event == "PLAYER_LOGOUT" then
        -- Ensure UI is fully restored before the client saves frame state.
        AFK_Exit()

    elseif event == "MERCHANT_SHOW" then
        -- Defer one frame so MerchantFrame is fully shown before we
        -- check repair capability or scan bags.  MERCHANT_SHOW fires
        -- before Blizzard's MerchantFrame_OnShow handler runs.
        --
        -- AutoRepair and AutoSellJunk are fully independent — neither
        -- depends on the other.  This matters at repair-only vendors
        -- such as Delver's Supplies crates in Delves, where Blizzard
        -- disables item sales entirely; AutoRepair must still fire.
        -- Same pattern as another junk-selling AddOn's merchant
        -- handler.
        --
        -- GET_ITEM_INFO_RECEIVED is registered only for the merchant visit:
        -- it fires far too often to listen to globally, and it's only needed
        -- to catch greys whose item data was cold when ScanJunk ran.
        if SellJunkOn() then
            self:RegisterEvent("GET_ITEM_INFO_RECEIVED")
        end
        C_Timer.After(0, function()
            if RepairOn()   then AutoRepair()  end
            if SellJunkOn() then AutoSellJunk() end
        end)

    elseif event == "MERCHANT_CLOSED" then
        self:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
        CancelColdSellRetry()
        wipe(sellPending)
        if saleTotal then ResetSellState() end

    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- arg1 = itemID whose record just arrived. Only react to itemIDs
        -- flagged as cold-cache misses by ScanJunk, and only while idle —
        -- see ScheduleColdSellRetry for the mid-sale guard rationale.
        if arg1 and sellPending[arg1] then
            sellPending[arg1] = nil
            if not saleTotal then ScheduleColdSellRetry() end
        end

    elseif event == "BAG_UPDATE_DELAYED" then
        CancelSellRetry()
        SellNextBatch()
        ScheduleSellRetry()

    elseif event == "PLAYER_FLAGS_CHANGED" then
        -- arg1 is the unit whose flags changed; ignore non-player units.
        -- Note: idle-timeout AFK can fire with arg1=nil (server-originated),
        -- so treat nil as "self" and only bail on an explicit other-unit token.
        if arg1 and arg1 ~= "player" then return end
        -- UnitIsAFK can return a Secret Value under Midnight's
        -- ChatMessagingLockdown restriction.  Guard with pcall +
        -- issecretvalue (added in 12.0.0) to guarantee we get a real bool.
        local ok, afk = pcall(UnitIsAFK, "player")
        if not ok or (issecretvalue and issecretvalue(afk)) then
            afk = nil -- treat as unknown; fallback poll will catch it
        end
        if afk then
            AFK_Enter()
        elseif afk == false then
            afkAwaitingServerClear = false
            AFK_Exit()
        end

    elseif event == "PLAYER_STARTED_MOVING" then
        -- Fast path: PLAYER_FLAGS_CHANGED depends on a server round-trip
        -- confirming the AFK flag cleared, which is why dismissal felt
        -- sometimes instant and sometimes several-seconds-late (up to the
        -- 5s fallback poll interval) — the round-trip time varies with
        -- latency/server load. Movement is detected client-side the moment
        -- it happens, so drop the overlay immediately without waiting for
        -- the server to confirm. Not keyboard capture (no EnableKeyboard
        -- on the frame), so this doesn't touch the combat-protection issue
        -- that got the old OnKeyDown handler removed in v1.9.2.
        AFK_DismissLocally()

    elseif event == "USER_WAYPOINT_UPDATED" then
        -- Fired when the waypoint is cleared externally (e.g. map right-click UI).
        if not C_Map.HasUserWaypoint() then
            StopWaypointTracking()
        elseif not wayTicker and cdb and type(cdb.wayWatch) == "table" then
            StartWaypointTracking(true)   -- the remembered waypoint arrived after login
        end
    end
end)

-- ── Slash commands ──────────────────────────────────────────
----------------------------------------------------------------
--  /qol ilvl — item-level source comparison (diagnostic)
--
--  Answers one question with measurement instead of argument: when the tooltip
--  and the icon disagree (reported 2026-07-28: a Timewalking item whose tooltip
--  read 120 while the overlay read 78), WHICH source is right, and can we afford
--  to use the tooltip one?
--
--  GetDetailedItemLevelInfo answers "what is this item's level", from the item
--  record plus the link's upgrade/bonus data. The tooltip answers "what is this
--  item's level FOR ME, RIGHT NOW". For ordinary current-content gear the two
--  agree, which is why those numbers have always looked correct. They diverge
--  wherever the displayed level depends on context the link does not carry —
--  Timewalking scaling, heirlooms, level-scaled loot.
--
--  So this dumps both, side by side, plus C_TooltipInfo's answer (the modern
--  structured tooltip-data API — reading the tooltip without showing one) and
--  the cost of that call, since it would have to run across ~200 bank slots.
--  RETAINED as a permanent diagnostic (v1.9.17), not removed after answering its
--  original question. Two reasons: "this number looks wrong" recurs in this
--  feature by nature, since the correct source is only knowable by comparison
--  against the tooltip; and the suite already keeps equivalent permanent probes
--  (/ah check, /ah find, /ah diag). It reads nothing and changes nothing.
----------------------------------------------------------------
local function DumpIlvlDiag(link)
    local TAG = "Quality of Life"
    if not link or link == "" then
        VUI.Print(TAG, "Usage: " .. VUI.COL.YELLOW .. "/qol ilvl|r then SHIFT-CLICK an item into the chat box.")
        VUI.Print(TAG, "  Compares the overlay's item-level source against the tooltip's.")
        return
    end
    VUI.Print(TAG, "Item-level sources for " .. link .. ":")
    -- Body lines raw-print for clean copy-paste (suite print-split policy).
    local okI, itemID, _, _, equipLoc, _, classID, subClassID =
        pcall(C_Item.GetItemInfoInstant, link)
    print(("   itemID = %s   class/subclass = %s/%s   equipLoc = %s"):format(
        tostring(okI and itemID), tostring(okI and classID),
        tostring(okI and subClassID), tostring(okI and equipLoc)))

    local okQ, _, _, quality = pcall(C_Item.GetItemInfo, link)
    print(("   quality = %s"):format(tostring(okQ and quality)))

    -- The comparison that matters: link (effective) vs bare itemID (base).
    local okL, byLink = pcall(C_Item.GetDetailedItemLevelInfo, link)
    print(("   GetDetailedItemLevelInfo(link)   = %s   <- WRONG on scaling items (ceiling)"):format(
        tostring(okL and byLink)))
    if okI and itemID then
        local okD, byID = pcall(C_Item.GetDetailedItemLevelInfo, itemID)
        print(("   GetDetailedItemLevelInfo(itemID) = %s   <- base only"):format(
            tostring(okD and byID)))
    end
    local okG, _, _, _, giLvl = pcall(C_Item.GetItemInfo, link)
    print(("   GetItemInfo ilvl (index 4)       = %s   <- what the overlay uses"):format(
        tostring(okG and giLvl)))

    print(("   IsCosmeticItem = %s   (API present: %s)"):format(
        tostring(C_Item and C_Item.IsCosmeticItem
            and select(2, pcall(C_Item.IsCosmeticItem, link))),
        tostring(C_Item and C_Item.IsCosmeticItem ~= nil)))

    -- Tooltip route.
    if not (C_TooltipInfo and C_TooltipInfo.GetHyperlink) then
        print("   C_TooltipInfo.GetHyperlink = ABSENT on this client")
        return
    end
    local okT, data = pcall(C_TooltipInfo.GetHyperlink, link)
    if not okT or not data then
        print("   C_TooltipInfo.GetHyperlink returned nothing")
        return
    end
    if TooltipUtil and TooltipUtil.SurfaceArgs then
        pcall(TooltipUtil.SurfaceArgs, data)
    end
    local lines = data.lines or {}
    -- Build the match pattern from the LOCALIZED global rather than a literal.
    local pat = type(ITEM_LEVEL) == "string"
        and ITEM_LEVEL:gsub("%%d", "(%%d+)") or "Item Level (%d+)"
    local found
    for _, line in ipairs(lines) do
        if TooltipUtil and TooltipUtil.SurfaceArgs then
            pcall(TooltipUtil.SurfaceArgs, line)
        end
        local t = line.leftText
        if type(t) == "string" then
            local n = t:match(pat) or t:match("[Ii]tem [Ll]evel%s*(%d+)")
            if n and not found then found = n end
        end
    end
    print(("   C_TooltipInfo item level = %s   <- what the TOOLTIP shows (%d lines)"):format(
        tostring(found), #lines))

    -- Cost: is this affordable across a full bank + warband bank?
    if debugprofilestop then
        local t0 = debugprofilestop()
        for _ = 1, 50 do pcall(C_TooltipInfo.GetHyperlink, link) end
        local per = (debugprofilestop() - t0) / 50
        print(("   cost = %.3f ms/call  ->  ~%.1f ms for 200 slots"):format(per, per * 200))
    end
end

----------------------------------------------------------------
--  Slash commands
----------------------------------------------------------------
SLASH_VERITASUI_QOL1 = "/qol"
SLASH_VERITASUI_QOL2 = "/qualityoflife"
-- /qol mappins -- probe: the atlas of every icon on the World Map's displayed map, so the
-- note icon set is chosen from art Blizzard actually uses there rather than guessed names.
local function DumpMapPins()
    -- ⚠ v1 of this probe tested for a map:EnumerateAllPins() that DOES NOT EXIST and reported
    -- the missing method as "open the map". The canvas only has EnumeratePinsByTemplate
    -- (Blizzard_MapCanvas.lua:344-349) over its pinPools table (:12, :252-255), so walk that,
    -- and report each failure as itself.
    local map = _G.WorldMapFrame
    if not (map and map:IsShown()) then
        VUI.Print("Quality of Life", "Open the World Map (M) first, then run /qol mappins.")
        return
    end
    if type(map.pinPools) ~= "table" or not map.EnumeratePinsByTemplate then
        VUI.Print("Quality of Life", "mappins: this client's map has no pin pools to read.")
        return
    end
    print((VUI.COL.BRIGHTBLUE .. "[VeritasUI map pins]|r map %s"):format(tostring(map:GetMapID())))
    local all = {}
    for template in pairs(map.pinPools) do
        for pin in map:EnumeratePinsByTemplate(template) do all[#all + 1] = pin end
    end
    local seen = {}
    for _, pin in ipairs(all) do
        local atlases = {}
        for _, region in ipairs({ pin:GetRegions() }) do
            local a = region.GetAtlas and region:GetAtlas()
            if a and a ~= "" and not atlases[a] then atlases[a] = true; atlases[#atlases + 1] = a end
        end
        local key = tostring(pin.pinTemplate) .. " " .. table.concat(atlases, ", ")
        if #atlases > 0 and not seen[key] then
            seen[key] = true
            print(("  %s: %s"):format(tostring(pin.pinTemplate), table.concat(atlases, ", ")))
        end
    end
end

SlashCmdList["VERITASUI_QOL"] = function(msg)
    local arg = (msg and strtrim(msg)) or ""
    if arg:lower() == "mappins" then DumpMapPins(); return end
    if arg:lower() == "notes" then DumpMapNotes(); return end
    if arg:lower() == "equipcheck" then
        if VUI.QoL_EquipCheck then VUI.QoL_EquipCheck() end
        return
    end
    if arg:lower() == "trainable" then
        if VUI.QoL_TrainableProbe then VUI.QoL_TrainableProbe() end
        return
    end
    if arg:lower() == "trainer" then   -- the trainer list window (WoW Forever; owner, 2026-11-05)
        if VUI.QoL_TrainerWindowToggle then VUI.QoL_TrainerWindowToggle()
        else VUI.Print("Quality of Life", "The trainer list is for WoW Forever.") end
        return
    end
    if arg:lower() == "junk" then      -- the Junk Lists window (v1.80.0, JunkLists.lua)
        if VUI.QoL_JunkListsToggle then VUI.QoL_JunkListsToggle() end
        return
    end
    if arg:lower() == "npc" then
        print(VUI.COL.BRIGHTBLUE .. "[VeritasUI NPC shortcuts]|r last decisions (oldest first):")
        if #npcFrame._log == 0 then print("  nothing yet - talk to a quest giver") end
        for _, line in ipairs(npcFrame._log) do print("  " .. line) end
        return
    end
    local ntail = arg:lower():match("^delvenudge%s*(.*)$")
    if ntail then
        -- Guarded: these branches return before the handler's own db nil-check below,
        -- and a /qol delvenudge typed during the login burst would otherwise index nil.
        --
        -- ⚠ UNITS CHANGED 2026-08-07. These are insets from the icon's BOTTOM-RIGHT
        -- CORNER now (in from the right, up from the bottom), not offsets from its centre.
        -- Argument ORDER is unchanged (vertical first) so the muscle memory still works.
        local ny, nx = ntail:match("^(-?%d+)%s+(-?%d+)$")
        if not ny then ny = ntail:match("^(-?%d+)$") end
        if not db then
            VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        elseif not ny then
            VUI.Print("Quality of Life", format(
                "Delve count sits " .. VUI.COL.YELLOW .. "%d|r px up from the icon's bottom edge and "
                .. VUI.COL.YELLOW .. "%d|r px in from its right edge. "
                .. VUI.COL.YELLOW .. "/qol delvenudge <up> [left]|r to change it "
                .. "(negatives push it outside the icon).",
                tonumber(db.delveCountInsetY) or DELVE_COUNT_INSET_Y,
                tonumber(db.delveCountInsetX) or DELVE_COUNT_INSET_X))
        else
            db.delveCountInsetY = tonumber(ny)
            if nx then db.delveCountInsetX = tonumber(nx) end
            -- Applies on the next poll tick (<=0.5s) with no reload: the anchor
            -- helper re-anchors as soon as it sees a different value.
            VUI.Print("Quality of Life", format(
                "Delve count set to " .. VUI.COL.YELLOW .. "%d|r px up, " .. VUI.COL.YELLOW .. "%d|r px in from the "
                .. "icon's bottom-right corner.",
                db.delveCountInsetY,
                tonumber(db.delveCountInsetX) or DELVE_COUNT_INSET_X))
        end
        return
    end
    local fsize = arg:lower():match("^delvesize%s*(-?%d*)")
    if fsize then
        if not db then
            VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        elseif fsize == "" then
            VUI.Print("Quality of Life", format(
                "Delve count font is Blizzard's size " .. VUI.COL.YELLOW .. "%+d|r. "
                .. VUI.COL.YELLOW .. "/qol delvesize <n>|r to change it (0 = Blizzard's own size). "
                .. "Run " .. VUI.COL.YELLOW .. "/qol delve|r to see the resulting pixel size.",
                tonumber(db.delveFontDelta) or 0))
        else
            -- Clamped to a sane band: the number has to stay inside a 24px circle, and a
            -- huge value would render as a blob rather than look like a mistake.
            local v = tonumber(fsize) or 0
            if v < -6 then v = -6 elseif v > 6 then v = 6 end
            db.delveFontDelta = v
            VUI.Print("Quality of Life", format(
                "Delve count font set to Blizzard's size " .. VUI.COL.YELLOW .. "%+d|r.", v))
        end
        return
    end
    -- ⚠ MUST be matched before the bare "^delve" probe fallback below, which would
    -- otherwise swallow it and dump the probe instead.
    local chk = arg:lower():match("^delvecheck%s*(-?%d*)")
    if chk then
        if not db then
            VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        elseif chk == "" then
            VUI.Print("Quality of Life", format(
                "Delve checkmark extends " .. VUI.COL.YELLOW .. "%+d|r px past the icon. "
                .. VUI.COL.YELLOW .. "/qol delvecheck <n>|r to change it "
                .. "(0 = flush with the icon, negatives shrink it further).",
                tonumber(db.delveCheckOutset) or DELVE_CHECK_OUTSET))
        else
            -- Clamped, not rejected, for the same reason delvesize is: the intent of an
            -- out-of-range number is obvious, and doing nothing would read as a bug. The
            -- band keeps it recognisable as a checkmark on a 24px icon.
            local v = tonumber(chk) or DELVE_CHECK_OUTSET
            if v < -8 then v = -8 elseif v > 8 then v = 8 end
            db.delveCheckOutset = v
            VUI.Print("Quality of Life", format(
                "Delve checkmark outset set to " .. VUI.COL.YELLOW .. "%+d|r px.", v))
        end
        return
    end
    local one = arg:lower():match("^delveone%s*(-?%d*)")
    if one then
        if not db then
            VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        elseif one == "" then
            -- ⚠ Reports a DELTA and the resulting absolute, since v1.14.14. The old wording
            -- said "sits N px in from the right edge", which described the absolute semantics
            -- and is now wrong -- and a stale help string is how a user learns the wrong model.
            local g  = tonumber(db.delveCountInsetX) or DELVE_COUNT_INSET_X
            local d1 = tonumber(db.delveCountInsetX1) or DELVE_COUNT_INSET_X_BY_COUNT[1] or 0
            VUI.Print("Quality of Life", format(
                "The digit " .. VUI.COL.YELLOW .. "1|r is nudged "
                    .. VUI.COL.YELLOW .. "%+d|r px relative to the other "
                .. "digits, so it sits at " .. VUI.COL.YELLOW .. "%d|r px in while they sit at "
                .. VUI.COL.YELLOW .. "%d|r. " .. VUI.COL.YELLOW .. "0|r means no correction. "
                .. VUI.COL.YELLOW .. "/qol delveone <n>|r to change it. Only the horizontal axis: "
                .. "digits share a baseline, so the vertical never differs.",
                d1, g + d1, g))
        else
            db.delveCountInsetX1 = tonumber(one) or 0
            -- Worded as the status line above words it: a DELTA relative to the other digits.
            -- The old "N px in from the right edge" described the pre-v1.14.14 absolute model.
            local g = tonumber(db.delveCountInsetX) or DELVE_COUNT_INSET_X
            VUI.Print("Quality of Life", format(
                "The digit " .. VUI.COL.YELLOW .. "1|r is now nudged "
                    .. VUI.COL.YELLOW .. "%+d|r px relative to the other "
                .. "digits (" .. VUI.COL.YELLOW .. "%d|r px in).", db.delveCountInsetX1, g + db.delveCountInsetX1))
        end
        return
    end
    -- ⚠⚠ ORDERING: every `delve*` subcommand MUST be matched BEFORE the `^delve` catch-all
    -- below, which is a PREFIX match and would otherwise swallow it into the old probe.
    -- Adding one after that line makes it silently run the wrong command.
    local dface = arg:lower():match("^delveface%s*(%a*)$")
    if dface then
        if not db then
            VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        elseif dface == "" then
            VUI.Print("Quality of Life", format(
                "Delve count typeface is " .. VUI.COL.YELLOW .. "%s|r. " .. VUI.COL.YELLOW .. "/qol delveface "
                .. "blizzard|r uses the face Blizzard draws its own count in (ARIALN, from "
                .. "NumberFontNormal); " .. VUI.COL.YELLOW .. "/qol delveface plaque|r uses the plaque's "
                .. "own face (Friz Quadrata). Applies within half a second, no reload.",
                tostring(db.delveCountFace)))
        elseif dface ~= "blizzard" and dface ~= "plaque" then
            VUI.Print("Quality of Life",
                "Use " .. VUI.COL.YELLOW .. "/qol delveface blizzard|r or "
                    .. VUI.COL.YELLOW .. "/qol delveface plaque|r.")
        else
            db.delveCountFace = dface
            VUI.Print("Quality of Life", format(
                "Delve count typeface set to " .. VUI.COL.YELLOW .. "%s|r.", dface))
        end
        return
    end
    local doutline = arg:lower():match("^delveoutline%s*(%a*)$")
    if doutline then
        -- Typed as friendly words, stored as the literal SetFont flag so nothing has to map
        -- it at draw time. WoW has NO bold flag -- the outline IS the weight control.
        local OUTLINE_MAP = { thick = "THICKOUTLINE", normal = "OUTLINE", none = "NONE" }
        local OUTLINE_REV = { THICKOUTLINE = "thick", OUTLINE = "normal", NONE = "none" }
        if not db then
            VUI.Print("Quality of Life", "Still loading — try again in a moment.")
        elseif doutline == "" then
            VUI.Print("Quality of Life", format(
                "Delve count outline is " .. VUI.COL.YELLOW .. "%s|r. " .. VUI.COL.YELLOW .. "/qol delveoutline "
                .. "thick, normal or none|r — " .. VUI.COL.YELLOW .. "normal|r is what Blizzard's own count "
                .. "uses (NumberFont_Outline_Med declares outline=\"NORMAL\").",
                tostring(OUTLINE_REV[db.delveCountOutline] or db.delveCountOutline)))
        elseif not OUTLINE_MAP[doutline] then
            VUI.Print("Quality of Life",
                "Use " .. VUI.COL.YELLOW .. "thick|r, "
                    .. VUI.COL.YELLOW .. "normal|r or " .. VUI.COL.YELLOW .. "none|r.")
        else
            db.delveCountOutline = OUTLINE_MAP[doutline]
            VUI.Print("Quality of Life", format(
                "Delve count outline set to " .. VUI.COL.YELLOW .. "%s|r.", doutline))
        end
        return
    end
    if arg:lower():match("^delveplacard") then
        DumpDelvePlacardProbe()
        return
    end
    if arg:lower():match("^delve") then
        DumpDelveProbe()
        return
    end
    if arg:lower():match("^ilvl") then
        -- Accept a shift-clicked item link, matching /ah check's pattern.
        DumpIlvlDiag(arg:match("(|c%x+|H.-|h.-|h|r)") or arg:match("(|H.-|h)"))
        return
    end
    -- Guard against nil (options init not yet run, or failed) — same
    -- "still loading" pattern as PriorityRotation / ZoneQuests / AH.
    -- In combat Blizzard refuses to open Options for an AddOn ("Interface action failed", owner-measured for /pr and
    -- /interface, audit 2026-12-11 P7 / C7): the same refusal (suite-wide pass).
    if InCombatLockdown() then
        VUI.Print("Quality of Life", VUI.COL.RED .. "Can't open Options in combat.|r")
        return
    end
    if settingsCategoryID then
        Settings.OpenToCategory(settingsCategoryID)
    else
        VUI.Print("Quality of Life",
            "Settings are still loading — try again in a moment.")
    end
end

-- ── /way — waypoint command in the common guide format ──────
-- Registered at PLAYER_LOGIN, after the conflict check; see PLAYER_LOGIN handler.
-- Supported formats (the syntax guides use):
--   /way #2351 45.2 56.3              -- explicit map ID
--   /way #2351 45.2 56.3 Some Label   -- with optional label
--   /way 45.2 56.3                    -- current zone
--   /way 45.2 56.3 Some Label         -- current zone with label
--   /way clear                        -- remove waypoint
--
-- Uses Blizzard's native user-waypoint APIs so the pin appears on
-- the World Map and the minimap arrow activates automatically
-- (same behaviour as right-clicking the map and choosing "Set Waypoint").
WayCommand = function(msg)
    msg = strtrim(msg or ""):gsub(",", ".")

    -- ── Clear ──────────────────────────────────────────────
    if msg:lower() == "clear" or msg == "" then
        if C_Map.HasUserWaypoint() then
            C_Map.ClearUserWaypoint()
            C_SuperTrack.SetSuperTrackedUserWaypoint(false)
            StopWaypointTracking()
            VUI.Print("Quality of Life", "Waypoint cleared.")
        else
            VUI.Print("Quality of Life", "No waypoint is set.")
        end
        return
    end

    -- ── Parse: /way #mapID x y [label] ────────────────────
    local mapID, x, y, label
    local mID, mX, mY, mLabel = msg:match("^#(%d+)%s+(%d+%.?%d*)%s+(%d+%.?%d*)%s*(.*)")
    if mID then
        mapID = tonumber(mID)
        x     = tonumber(mX)
        y     = tonumber(mY)
        label = strtrim(mLabel or "")
    else
        -- ── Parse: /way x y [label] ───────────────────────
        local cX, cY, cLabel = msg:match("^(%d+%.?%d*)%s+(%d+%.?%d*)%s*(.*)")
        if cX then
            mapID = C_Map.GetBestMapForUnit("player")
            x     = tonumber(cX)
            y     = tonumber(cY)
            label = strtrim(cLabel or "")
        end
    end

    if not (mapID and x and y) then
        VUI.Print("Quality of Life",
            "Usage: " .. VUI.COL.YELLOW .. "/way #mapID x y|r or " .. VUI.COL.YELLOW .. "/way x y|r  "
            .. "(coordinates must be positive 0–100, e.g. " .. VUI.COL.YELLOW .. "/way #2351 45.2 56.3|r)  —  "
            .. VUI.COL.YELLOW .. "/way clear|r to remove.")
        return
    end

    -- Validate map ID exists.
    local mapInfo = C_Map.GetMapInfo(mapID)
    if not mapInfo then
        VUI.Print("Quality of Life",
            format("Unknown map ID " .. VUI.COL.YELLOW .. "%d|r.", mapID))
        return
    end

    -- Coordinates are in 0-100 scale; WoW API expects 0-1.
    local nx, ny = x / 100, y / 100
    if nx < 0 or nx > 1 or ny < 0 or ny > 1 then
        VUI.Print("Quality of Life", "Coordinates must be between 0 and 100.")
        return
    end

    -- Set the native Blizzard user waypoint. Both checks are the ones Blizzard's own /mappin
    -- makes (WaypointLocationDataProvider.lua:214-220): some maps refuse pins, and the set
    -- itself reports whether it happened. Without them /way announced a waypoint that did
    -- not exist and started the arrival ticker for it (audit Q2).
    local invalid = MAP_PIN_INVALID_MAP or "Map pins cannot be placed on this map."
    if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(mapID) then
        VUI.Print("Quality of Life", invalid)
        return
    end
    local mapPoint = UiMapPoint.CreateFromVector2D(mapID, CreateVector2D(nx, ny))
    if not C_Map.SetUserWaypoint(mapPoint) then
        VUI.Print("Quality of Life", invalid)
        return
    end
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    StartWaypointTracking()

    -- Build confirmation message.
    local zoneName = mapInfo.name or ("Map " .. mapID)
    local desc = (label ~= "") and (" " .. LIGHTGRAY_FONT_COLOR:WrapTextInColorCode("(" .. label .. ")")) or ""
    VUI.Print("Quality of Life",
        format("Waypoint set: " .. VUI.COL.NORMAL .. "%s|r — " .. VUI.COL.GREEN .. "%.1f, %.1f|r%s",
            zoneName, x, y, desc))
end

-- ── Addon Compartment (minimap dropdown) ────────────────────
-- The same combat refusal as /qol (suite-wide pass).
function VeritasUI_QualityOfLife_OnAddonCompartmentClick()
    C_Timer.After(0, function()
        if InCombatLockdown() then
            VUI.Print("Quality of Life", VUI.COL.RED .. "Can't open Options in combat.|r")
            return
        end
        if settingsCategoryID then Settings.OpenToCategory(settingsCategoryID) end
    end)
end
