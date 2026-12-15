-- VeritasUI_ZoneQuests / ZoneQuests.lua
-- Filters the Objective Tracker to show only quests for your current zone.
-- Special quest types can be pinned so they always show regardless of zone.
--
-- Settings: Options → AddOns → VeritasUI → Zone Quests   |   /zq   |   /zonequests

local ADDON_NAME   = "VeritasUI_ZoneQuests"
local SETTINGS_LABEL = "Zone Quests"
local VUI = _G.VeritasUI
if not VUI then
    print(RED_FONT_COLOR:WrapTextInColorCode("[VeritasUI] Lib failed to load — " .. ADDON_NAME .. " disabled."))
    return
end

-- ── Saved variable defaults ────────────────────────────────────────
-- Saved settings, split by SCOPE. The authority on which key goes where is
-- ~/.agents/skills/veritasui/references/setting-scope-map.md; `scope_map_test` enforces it.
-- Shared by every character: which quest types to keep is about how the player wants the tracker
-- to behave, not about a particular character's progress.
local UNIVERSAL = {
    pinCampaign   = true,
    pinImportant  = true,
    pinLegendary  = true,
    pinMeta       = true,
    pinRepeatable = true,
    -- v1.74.0, a technical value, never offered as a choice: what a NEW character's `enabled` starts as on
    -- this account. An account that already had VeritasUI seeds `true`, so its new characters still
    -- filter; a first-ever install is given `false` at ADDON_LOADED, before this default could be seeded
    -- (owner, from player feedback: quests leaving the tracker unasked is confusing).
    newCharacterEnabled = true,
}

-- ⚠ PER-CHARACTER, and not a preference: `untrackedBeforeFilter` records THIS character's
-- quest log ({ [questID] = true } for quests the player had NOT tracked when filtering was
-- switched on; `false` = no record). Sharing it would apply one character's choices to quests
-- an alt has never picked up. Replaced `manualWatched` in v1.17.12 (audit Z1).
-- ⚠ `enabled` is PER-CHARACTER too (v1.35.6, audit Z1): it must share its record's scope. While it
-- was shared, turning filtering off on one character restored only that character, and every alt
-- it had filtered stayed filtered. Characters first seen after the change take the old shared
-- value (`SeedEnabledFromShared`), so nothing flips on or off at the update.
-- `enabled` is written as a new install's value (off, v1.74.0) and set from the account's
-- newCharacterEnabled by ApplyNewCharacterEnabled before each bind.
local PERCHAR = {
    enabled               = false,
    untrackedBeforeFilter = false,
}
-- Not a setting: this character's own record. Lib's Copy From... and its Undo leave it as it is (audit 2026-12-11
-- Z1; QoL's map notes are the precedent, audit 2026-11-27 L1). Copied, turning filtering off put back the OTHER
-- character's choices.
local KEEP_ON_COPY = { "untrackedBeforeFilter" }

-- Sets PERCHAR.enabled, which the binder seeds a new character from and /vui copy re-seeds from. Read from
-- the saved root, so it works before the binder has seeded newCharacterEnabled (nil there = an account that
-- had VeritasUI before v1.74.0 = on).
local function ApplyNewCharacterEnabled()
    local root = _G.VeritasUI_ZoneQuestsDB
    PERCHAR.enabled = not (type(root) == "table" and root.newCharacterEnabled == false)
end

local db  = nil  -- ACCOUNT-wide table; assigned at ADDON_LOADED
-- ⚠ Declared HERE, above every function that reads it. `cdb` is the PER-CHARACTER table and is
-- nil until PLAYER_LOGIN. RecordTrackingBeforeFilter/RestoreTracking reference it below this
-- point but are DEFINED above the assignment, so without this declaration the assignment would
-- create a global and those reads would silently resolve to it -- the /way v1.6.33 trap.
local cdb = nil  -- PER-CHARACTER table (enabled, untrackedBeforeFilter); nil until PLAYER_LOGIN

local function Enabled() return cdb ~= nil and cdb.enabled == true end
-- v1.80.0 (graceful conflicts, VeritasUI_Lib/Conflicts.lua): another AddOn's tracker that keeps its own quest list
-- (in WoW Forever) cannot be filtered, so the filtering steps aside while it is on. The setting and the
-- record of your own tracking (untrackedBeforeFilter) are left as they are; Enabled() still reads the setting.
local function TakenOver()
    return VUI.OptionUnavailable and VUI.OptionUnavailable(ADDON_NAME, "enabled") or nil
end

-- ── No hot-global localization block here, on purpose ─────────────
-- Most modules in the suite open with a block of `local x = x` upvalues; this one
-- does not, and C_QuestLog, C_Map, pcall, table.insert, table.sort and GetTime are
-- consumed as bare globals, including inside the quest-log loops. That is the right
-- trade here and not an oversight: those blocks exist for genuinely hot paths — the
-- auction scan's per-row work runs hundreds of thousands of times, and the scan
-- progress bar's runs every frame — whereas this module's heaviest loop is driven by
-- a debounced event and walks a quest log of roughly 25-50 entries. Adding a block to
-- match the other modules would trade real lines for an unmeasurable saving.

-- ── Map-type constants (used by the location-based quest scan) ────
local MAP_TYPE_WORLD  = (Enum and Enum.UIMapType and Enum.UIMapType.World)  or 1
local MAP_TYPE_COSMIC = (Enum and Enum.UIMapType and Enum.UIMapType.Cosmic) or 0

-- ── Valid map set: current best map + descendant sub-areas ────────
-- The maps that count as "this zone" for the purpose of accepting a
-- POI. A city inside the current zone (Silvermoon City 2393 under
-- Eversong Woods 2395) is a descendant and counts; a SIBLING zone whose
-- art merely abuts the current map (Zul'Aman 2536) is NOT a descendant
-- and is rejected. Returns (set, bestMapID); bestMapID 0 if unresolved.
local function BuildValidMapSet()
    local set = {}
    local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
    if not ok or not mapID or mapID <= 0 then return set, 0 end
    set[mapID] = true
    local cok, children = pcall(C_Map.GetMapChildrenInfo, mapID, nil, true)
    if cok and children then
        for _, c in ipairs(children) do
            if c.mapID then set[c.mapID] = true end
        end
    end
    return set, mapID
end

-- ── Zone quest-ID set (location-based, per-POI mapID filtered) ────
-- Quest IDs whose POIs are on the current zone map (C_QuestLog.GetQuestsOnMap)
-- AND whose POI entry's own mapID belongs to the current zone or a
-- descendant sub-area. The per-POI mapID is the authoritative fix for the
-- sibling-bleed problem: when Zul'Aman (2536) terrain draws inside the
-- Eversong (2395) map, GetQuestsOnMap returns the Zul'Aman quests too, but
-- each carries mapID=2536, so the valid-map test rejects them. Verified
-- in-game (Eversong, best map 2395; via a temporary POI-struct probe):
--   Swords / Shrine (Zul'Aman)  → entry mapID 2536 → REJECTED
--   Windrunner (Eversong)        → entry mapID 2395 → kept
--   Stalkers / Veterans          → entry mapID 2393 (Silvermoon, a child) → kept
-- (GetQuestUiMapID was tried and REJECTED — it returns a quest's anchor/hub
-- map, not its objective zone; the per-POI mapID here is the objective's.)
-- Walks up to the closest non-empty map level, then filters that level.
-- Returns a set keyed by questID.
local function BuildMapQuestSet()
    local set = {}
    local validMaps, bestMap = BuildValidMapSet()
    if not bestMap or bestMap == 0 then return set end
    local mapID, seen, safety = bestMap, {}, 0
    while mapID and mapID > 0 and safety < 20 do
        if seen[mapID] then break end
        seen[mapID] = true
        safety = safety + 1
        local info = C_Map.GetMapInfo(mapID)
        if not info then break end
        local mt = info.mapType or -1
        if mt == MAP_TYPE_WORLD or mt == MAP_TYPE_COSMIC then break end
        -- POLICY (falsified "fix", 2026-07-04 — do not re-add it): validMaps
        -- stays anchored to the BEST map + its descendants even when the walk
        -- ascends.  A v1.9.2 audit-remediation draft extended the accept set
        -- with each walked ancestor level + its descendants (reasoning: "the
        -- tracker empties in quest-less micro-maps"); in-game it pulled
        -- parent-zone quests into sub-zones — standing in Silvermoon City
        -- surfaced Eversong's Windrunner Spire quest — and was reverted the
        -- same day.  The strict semantics are INTENDED: a map with no quests
        -- of its own shows only pinned quests, and the walk exists solely to
        -- catch quests filed at an ancestor level whose per-POI mapID points
        -- back INTO the best map or its sub-areas (the v1.7.14 "Stalkers of
        -- the Stars" case).  Future audits: treat ascent-level rejection as
        -- policy, not drift.
        local quests = C_QuestLog.GetQuestsOnMap(mapID)
        if quests and #quests > 0 then
            for _, e in ipairs(quests) do
                -- Accept only POIs whose own map is this zone or a sub-area;
                -- reject sibling-zone bleed-ins. If the entry has no mapID,
                -- fall back to accepting (the POI is on our map at all).
                if e.questID and (not e.mapID or e.mapID == 0 or validMaps[e.mapID]) then
                    set[e.questID] = true
                end
            end
            return set   -- stop at the closest level that actually has quests
        end
        local par = info.parentMapID
        if not par or par <= 0 then break end
        mapID = par
    end
    return set
end

-- ── Instance quests by quest-log header (owner's request, 2026-11-03) ──
-- Inside a dungeon, raid or other instance, a quest also counts as "here" when the quest log files it
-- under that instance's name. Owner's case: a Vault of the Incarnates "collect three of an item, one a
-- week" quest whose turn-in is outside the raid, so it has no marker on the raid's map and the map
-- scan above never sees it. C_QuestLog.GetInfo lists each header (isHeader, title) followed by the
-- quests filed under it (QuestLogDocumentation.lua QuestInfo). The names compared are the instance's
-- (GetInstanceInfo) and the real zone text, which inside an instance is the instance's name.
-- Instances only: outdoors the map scan is the rule (header names there were the pre-v1.7.14 design).
-- MEASURED (owner, 2026-11-03, v1.61.0 test build): the quest log header reads exactly "Vault of the
-- Incarnates", and inside the raid "Break a Few Eggs" was tracked by this rule.
local function IsSecret(v) return issecretvalue and issecretvalue(v) or false end
local function BuildInstanceHeaderSet(set)
    local okI, inInstance = pcall(IsInInstance)
    if not (okI and inInstance) then return end
    local names = {}
    local okN, instName = pcall(GetInstanceInfo)
    if okN and type(instName) == "string" and instName ~= "" and not IsSecret(instName) then names[instName] = true end
    local okZ, zone = pcall(GetRealZoneText)
    if okZ and type(zone) == "string" and zone ~= "" and not IsSecret(zone) then names[zone] = true end
    if not next(names) then return end
    local under = false
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local ok, info = pcall(C_QuestLog.GetInfo, i)
        if ok and info then
            if info.isHeader then
                local t = info.title
                under = type(t) == "string" and not IsSecret(t) and names[t] == true
            elseif under and info.questID and not set[info.questID] then
                set[info.questID] = "instance"
            end
        end
    end
end

-- The quests that count as "here": the map scan, plus (in an instance) the quests filed under its name.
-- Values: true from the map scan, "instance" from the header match (shown by /zq synctest).
local function BuildZoneQuestSet()
    local set = BuildMapQuestSet()
    BuildInstanceHeaderSet(set)
    return set
end

-- ── Watch type ────────────────────────────────────────────────────
local WATCH_TYPE = nil
local function GetWatchType()
    if WATCH_TYPE == nil then
        WATCH_TYPE = (Enum and Enum.QuestWatchType and Enum.QuestWatchType.Manual) or 0
    end
    return WATCH_TYPE
end

-- Enum-safe classification constants — avoid hardcoded magic numbers.
-- Meta keeps its in-game-verified numeric fallback (4); the others are
-- nil-guarded at the call site, so a missing enum key merely disables
-- that classification check instead of comparing against a guess.
local QC = (Enum and Enum.QuestClassification) or {}
local QC_CAMPAIGN  = QC.Campaign
local QC_IMPORTANT = QC.Important
local QC_LEGENDARY = QC.Legendary
local QC_META      = QC.Meta or 4
local QC_RECURRING = QC.Recurring

-- ── Always-track predicate ────────────────────────────────────────
-- questClassification is the ONLY trusted quest-type signal (falsified
-- alternative, 2026-07-19 — do not re-add): GetQuestTagInfo tagName
-- substring matching pinned normal quests as important. Probed in-game:
-- "Stalkers of the Stars" (96049) carries tagID 282 / "Important Quest"
-- yet questClassification = 7 (Normal) and renders with normal-quest
-- icons — the tag layer disagrees with the classification layer, and
-- classification is what drives the quest log's visual language (pink !,
-- campaign shield) that the player actually sees. The legacy is* /
-- campaignID field checks remain as a harmless backup for quests where
-- classification is absent (nil never matches them).
local function IsAlwaysTracked(info)
    -- WoW Forever has no campaign, important, legendary, meta, daily or weekly quests (owner, 2026-11-06), so
    -- nothing is pinned there and the five options are not offered. This also keeps Meta's numeric fallback (4)
    -- from matching whatever Forever's own classification 4 is.
    if not db or VUI.IS_FOREVER then return false, nil end

    local qc = info.questClassification

    if db.pinCampaign then
        if info.isCampaign or (info.campaignID and info.campaignID > 0) then
            return true, "campaign"
        end
        if QC_CAMPAIGN and qc == QC_CAMPAIGN then return true, "campaign" end
    end

    if db.pinImportant then
        if info.isImportant then return true, "important" end
        if QC_IMPORTANT and qc == QC_IMPORTANT then return true, "important" end
    end

    if db.pinLegendary then
        if info.isLegendary then return true, "legendary" end
        if QC_LEGENDARY and qc == QC_LEGENDARY then return true, "legendary" end
    end

    if db.pinMeta then
        if info.isMeta then return true, "meta" end
        if qc == QC_META then return true, "meta" end
    end

    if db.pinRepeatable then
        if (info.frequency and info.frequency ~= 0) or info.isRepeatable then
            return true, "repeatable"
        end
        if QC_RECURRING and qc == QC_RECURRING then return true, "repeatable" end
    end

    return false, nil
end

-- ── Timed quests (owner, 2026-11-17, Forever) ─────────────────────
-- A quest with a running timer often sends you to another zone, so filtering took it out of the tracker while the
-- game's Quest Timers box above it kept counting down with no quest name (Forever Blizzard_QuestTimer.lua: the row
-- shows only SecondsToTime; the title is in its tooltip). A timed quest is always tracked, and is made the focused
-- (super-tracked) quest once when its timer is first seen, so the player can still pick another afterwards.
-- C_QuestLog.GetTimeAllowed(questID) -> total, elapsed: read the same way by Blizzard's quest tracker to draw its
-- timer bar (Blizzard_QuestObjectiveTracker.lua:372-374, forever). QuestLogDocumentation.lua:635-650.
local focusedTimer = {}   -- [questID] = true once focused for this run of its timer
local timersSeeded = false   -- the first sync of the session counts running timers as focused (Z5)

local function TimeLeft(questID)
    if not (C_QuestLog and C_QuestLog.GetTimeAllowed) then return nil end
    local ok, total, elapsed = pcall(C_QuestLog.GetTimeAllowed, questID)
    if not ok or type(total) ~= "number" or type(elapsed) ~= "number" then return nil end
    if IsSecret(total) or IsSecret(elapsed) then return nil end
    if total <= 0 or elapsed >= total then return nil end
    return total - elapsed
end

-- The Quest Timers box (owner, 2026-11-17, Forever). Blizzard_QuestTimer loads in classic and camelot only (its TOC
-- AllowLoadGameType), so none of this runs in Retail. Not tied to Enable Zone Filtering.
--   * Always shown: QuestTimerFrame is a child of ObjectiveTrackerFrame (Mainline/Blizzard_QuestTimer.xml), and
--     Blizzard hides the whole tracker when no section has anything in it (Blizzard_ObjectiveTrackerContainer.lua
--     Update: no module with contents -> self:Hide()), so untracking the timed quest took its timer away. It is
--     moved under UIParent and keeps its anchor (TOP of the tracker, -10), so it stays in the same place, shown
--     whenever Blizzard shows it (UpdateQuestTimers: shown while any timer runs). It also leaves Interface's
--     tracker fade, which fades only the tracker's own children.
--   * Click to focus: Blizzard's click opens the quest (QuestTimerButtonMixin:OnClick ->
--     QuestMapFrame_OpenToQuestDetails, Mainline/Blizzard_QuestTimerOverrides.lua); ours runs after it and makes that
--     quest the focused one. The rows come from a pool (Blizzard_QuestTimer.lua OnLoad), so each new row is hooked
--     when UpdateQuestTimers lays it out (frame.activeElements). Neither frame is protected.
--   * ⚠ Full opacity, always (owner, 2026-11-17, test build 2: the box was invisible yet could be hovered and
--     clicked). Unmeasured cause, most likely: before the move the box was one of the tracker's children, which
--     Interface's tracker fade sets to the faded opacity (its "extras", Interface.lua SetupObjectiveTrackerFade);
--     once moved, the fade stops managing it and nothing puts it back, so it stays at 0. The box's own alpha is
--     put back to 1 whenever Blizzard updates it (every frame while a timer runs, QuestTimerMixin:OnUpdate), which
--     also outlasts a fade still running on it (Lib SmoothFade). Its frame level is the one it had as the
--     tracker's child (one above the tracker), in case the draw order was the cause instead.
--     `/zq timer` prints its opacity, visibility and layer if it is ever unseen again.
local timerFrameDone = false
local function SetupQuestTimerFrame()
    local qtf = _G.QuestTimerFrame
    if timerFrameDone or type(qtf) ~= "table" or not qtf.SetParent then return end
    timerFrameDone = true
    local otf = _G.ObjectiveTrackerFrame
    -- With the Gamepad UI on the box stays where Blizzard puts it (audit 2026-12-11 Z2): the controller reaches the
    -- tracker's rows only among the tracker's own children (D-pad Up -> FrameShown(ObjectiveTrackerFrame),
    -- ShortcutsActionBar.lua:64-71; Utility.lua:280-322 FindButtons walks GetChildren, forever), so moved under
    -- UIParent its rows could never be selected. With filtering on a timed quest is always tracked, so the tracker
    -- stays shown.
    -- Switching the Gamepad UI reloads the game (owner-measured), so this holds for the session.
    local padUI = VUI.GamepadUIOn and VUI.GamepadUIOn() or false
    if UIParent and qtf:GetParent() ~= UIParent and not padUI then
        qtf:SetParent(UIParent)
        if type(otf) == "table" then   -- Blizzard's own anchor, made explicit (the XML's is to its parent)
            qtf:ClearAllPoints()
            qtf:SetPoint("TOP", otf, "TOP", 0, -10)
            if otf.GetFrameLevel and qtf.SetFrameLevel then qtf:SetFrameLevel((otf:GetFrameLevel() or 0) + 1) end
        end
    end
    local function FullOpacity(self)
        if self.GetAlpha and (self:GetAlpha() or 1) < 1 then self:SetAlpha(1) end
    end
    FullOpacity(qtf)
    local hooked = {}
    -- The quest each row shows NOW (audit 2026-12-11 Z4). Blizzard sets a row's questID only when the row is first
    -- taken from the pool and afterwards just refreshes its text (Blizzard_QuestTimer.lua:64-87 forever), so when the
    -- first of two timers ends, row 1 shows timer 2's time but still holds quest 1. Row i shows the i-th entry of the
    -- list Blizzard lays out (C_QuestLog.GetQuestTimers, :42), which is what is kept here. Nothing written on the row.
    local rowQuest = setmetatable({}, { __mode = "k" })
    local function HookRows(self, questTimers)
        FullOpacity(self)
        local rows = type(self.activeElements) == "table" and self.activeElements or {}
        for i, row in pairs(rows) do
            local t = type(questTimers) == "table" and questTimers[i]
            if type(row) == "table" then rowQuest[row] = type(t) == "table" and t.questID or nil end
            if type(row) == "table" and row.HookScript and not hooked[row] then
                hooked[row] = true
                row:HookScript("OnClick", function(r)
                    local q = rowQuest[r] or r.questID
                    if type(q) == "number" and q > 0 and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
                        pcall(C_SuperTrack.SetSuperTrackedQuestID, q)
                    end
                end)
            end
        end
    end
    if type(qtf.UpdateQuestTimers) == "function" then hooksecurefunc(qtf, "UpdateQuestTimers", HookRows) end
    HookRows(qtf)
end

-- ── Core sync ─────────────────────────────────────────────────────
-- lastDirectSync prevents duplicate work when QUEST_LOG_UPDATE fires
-- immediately after a zone-change-triggered sync.
local lastDirectSync = 0
local SYNC_COOLDOWN  = 0.5
local cachedQuestSet = nil   -- built on ZONE_CHANGED*; every debounced sync clears it first (ScheduleSync, v1.88.2)

local function SyncTracking(verbose)
    if not db or not Enabled() or TakenOver() then
        if verbose then print("[ZQ sync] disabled, aborting.") end
        return
    end

    local questSet = cachedQuestSet
    if not questSet then
        questSet = BuildZoneQuestSet()
        cachedQuestSet = questSet  -- kept for the next direct sync (an option callback,
                                   -- /zq on); a debounced sync clears it first, so
                                   -- quest events always judge fresh markers (audit Z8)
    end
    local watchType = GetWatchType()
    local removed, added = 0, 0

    -- Preserve the quest the player is actively navigating to (minimap arrow).
    -- Checking at sync time avoids event-ordering and arg-capture issues.
    local superQuestID = (C_SuperTrack
        and C_SuperTrack.GetSuperTrackedQuestID
        and C_SuperTrack.GetSuperTrackedQuestID()) or 0

    local timedNow, focusID, focusLeft = {}, nil, nil
    -- Removes first, then adds (audit 2026-12-11 Z7): the game tracks at most 25 quests
    -- (Constants.QuestWatchConsts.MAX_QUEST_WATCHES), so in log order a new zone's quest listed above the old
    -- zone's could be refused before those were taken off.
    local toAdd = {}

    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local ok, info = pcall(C_QuestLog.GetInfo, i)
        if not ok or not info then
            if verbose then print("[ZQ sync] GetInfo(" .. i .. ") failed") end
        elseif not info.isHeader and not info.isHidden and info.questID then
            local pinned, tag = IsAlwaysTracked(info)
            local inZone = questSet[info.questID] or false
            local superTracked = superQuestID ~= 0 and info.questID == superQuestID
            local left = TimeLeft(info.questID)
            if left then
                timedNow[info.questID] = true
                -- Several timers at once: the one with the least time left is focused first.
                if not focusedTimer[info.questID] and (not focusLeft or left < focusLeft) then
                    focusID, focusLeft = info.questID, left
                end
            end

            if pinned or inZone or superTracked or left then
                local lbl = tag and (" (" .. tag .. ")")
                    or (left and " (timed)")
                    or (inZone == "instance" and " (instance)")
                    or (inZone and " (zone)")
                    or (superTracked and " (super-tracked)") or ""
                toAdd[#toAdd + 1] = { id = info.questID, title = info.title, lbl = lbl }
            else
                local ok2 = pcall(C_QuestLog.RemoveQuestWatch, info.questID)
                if verbose then
                    print("[ZQ sync] REMOVE '" .. tostring(info.title) .. "' ok=" .. tostring(ok2))
                end
                if ok2 then removed = removed + 1 end
            end
        end
    end

    for _, q in ipairs(toAdd) do
        local ok2 = pcall(C_QuestLog.AddQuestWatch, q.id, watchType)
        if verbose then print("[ZQ sync] ADD" .. q.lbl .. " '" .. tostring(q.title) .. "' ok=" .. tostring(ok2)) end
        if ok2 then added = added + 1 end
    end

    -- After a /reload or login, a timer already running is not "first seen" (audit 2026-12-11 Z5): the player may
    -- have picked another quest over it, and the focus is taken once per timer, not once per session.
    if not timersSeeded then
        timersSeeded = true
        for q in pairs(timedNow) do focusedTimer[q] = true end
        focusID = nil
    end
    -- A timer that ended (done, failed or abandoned) may focus again if it runs again.
    for q in pairs(focusedTimer) do if not timedNow[q] then focusedTimer[q] = nil end end
    if focusID and focusID ~= superQuestID and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
        pcall(C_SuperTrack.SetSuperTrackedQuestID, focusID)
        if verbose then print("[ZQ sync] FOCUS (timed) " .. focusID) end
    end
    -- Every running timer counts as seen now, so a second timer never takes the focus back from the first.
    for q in pairs(timedNow) do focusedTimer[q] = true end

    if verbose then print("[ZQ sync] Done. removed=" .. removed .. " added=" .. added) end
end

-- ── Remember / restore the player's own tracking (audit Z1, v1.17.12) ──
-- C_QuestLog.GetQuestWatchType(questID) reports whether a quest is watched (nil = not watched;
-- QuestLogDocumentation.lua:555-566). Until v1.17.12 this file claimed Midnight had removed any
-- way to ask, snapshotted EVERY quest at every login, and on "off" tracked that list and
-- UNtracked everything else -- so untracked quests came back and quests picked up since login
-- vanished from the tracker.
--
-- Now the record is taken only at the off -> on moment, and holds just the quests the player
-- had chosen NOT to track. Turning filtering off untracks those and tracks everything else
-- (new quests included, which is what Blizzard does with a freshly accepted quest). No record
-- (filtering was already on before this version) -> track everything, once.
local function RecordTrackingBeforeFilter()
    if not cdb then return end
    local rec = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local ok, info = pcall(C_QuestLog.GetInfo, i)
        if ok and info and not info.isHeader and not info.isHidden and info.questID then
            local okW, watchType = pcall(C_QuestLog.GetQuestWatchType, info.questID)
            if okW and watchType == nil then rec[info.questID] = true end
        end
    end
    cdb.untrackedBeforeFilter = rec
end

local function RestoreTracking()
    if not cdb then return end
    local rec = type(cdb.untrackedBeforeFilter) == "table" and cdb.untrackedBeforeFilter or nil
    local watchType = GetWatchType()
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local ok, info = pcall(C_QuestLog.GetInfo, i)
        if ok and info and not info.isHeader and not info.isHidden and info.questID then
            if rec and rec[info.questID] then
                pcall(C_QuestLog.RemoveQuestWatch, info.questID)
            else
                pcall(C_QuestLog.AddQuestWatch, info.questID, watchType)
            end
        end
    end
    cdb.untrackedBeforeFilter = false
end

-- One-time fix-up (audit Z1): a character that filtering was turned off for elsewhere, while
-- `enabled` was shared, logs in off but still holding its record and the filtered tracker. Put
-- its own tracking back -- only once the quest log has entries, so an empty log at login cannot
-- use up the record. Also run before a new record is taken, so the filtered state is never
-- recorded as the player's choice.
local restorePending = false
local function FinishPendingRestore()
    if not restorePending or not cdb then return end
    if type(cdb.untrackedBeforeFilter) ~= "table" then restorePending = false; return end
    if C_QuestLog.GetNumQuestLogEntries() == 0 then return end
    restorePending = false
    RestoreTracking()
end

-- Before BindScopedDB seeds this character's `enabled` with the default (at ADDON_LOADED when
-- the identity is already known, else at PLAYER_LOGIN), give a character not
-- seen since `enabled` became per-character (v1.35.6) the value that was shared until then.
-- The shared copy stays on the root as that seed; nothing reads it otherwise.
local function SeedEnabledFromShared()
    local root = _G.VeritasUI_ZoneQuestsDB
    local key = VUI.CharKey()
    if type(root) ~= "table" or type(root.enabled) ~= "boolean" or not key then return end
    if type(root.chars) ~= "table" then root.chars = {} end
    VUI.AdoptOldCharEntry(root.chars, key)
    local slot = root.chars[key]
    if type(slot) ~= "table" then slot = {}; root.chars[key] = slot end
    if slot.enabled == nil then slot.enabled = root.enabled end
end

local function ZoneName()
    return GetRealZoneText() or GetZoneText() or "Unknown"
end

-- ── Debounce ──────────────────────────────────────────────────────
local debounceTimer = nil
local function ScheduleSync(delay)
    if debounceTimer then debounceTimer:Cancel() end
    debounceTimer = C_Timer.NewTimer(delay or 0.3, function()
        debounceTimer = nil
        -- Inside a zone change's cooldown: look again when it ends, never drop it (freshness review
        -- 2026-11-14, Z1). Dropped, a marker update arriving just after the zone change left that zone's quest
        -- untracked until the next quest event or /reload.
        local wait = SYNC_COOLDOWN - (GetTime() - lastDirectSync)
        if wait > 0 then ScheduleSync(wait + 0.01); return end
        -- Judge against the markers the game shows NOW (v1.88.2). A set kept from the last zone change
        -- went stale while standing still: "Stalk With The Earthmother" (Forever, owner 2026-11-14) had its
        -- turn-in marker on Thunder Bluff (POI mapID 1456 = best map, /zq mapscan) yet stayed untracked
        -- until a /reload rebuilt the set. One rebuild per debounced burst, not per event.
        cachedQuestSet = nil
        SyncTracking(false)
    end)
end

-- ── Options Panel — Blizzard native vertical layout ───────────────
local settingsCategoryID

local function InitializeOptions()
    local category = VUI.RegisterSettingsCategory(SETTINGS_LABEL)

    local enableSetting = Settings.RegisterAddOnSetting(
        category,
        ADDON_NAME .. "_enabled",
        "enabled",
        cdb,                               -- PER-CHARACTER table: `enabled` is per-character
        type(PERCHAR.enabled),
        "Enable Zone Filtering",
        PERCHAR.enabled
    )
    enableSetting:SetValueChangedCallback(function(_, value)
        -- Another AddOn's tracker has taken over: the value is stored and nothing else happens (audit 2026-12-11
        -- Z6). Blizzard's Defaults button sets every setting on the page, greyed or not (Blizzard_SettingsPanel.lua
        -- :500-529 SetValueToDefault, forever), so the greyed row alone does not stop this.
        if TakenOver() then return end
        if value then
            FinishPendingRestore()
            RecordTrackingBeforeFilter()
            SyncTracking(false)
            VUI.Print("Zone Quests", VUI.COL.GREEN .. "On.|r Filtering to " .. VUI.COL.NORMAL .. ZoneName() .. "|r")
        else
            RestoreTracking()
            VUI.Print("Zone Quests", VUI.COL.RED .. "Off.|r Your own quest tracking is back.")
        end
    end)
    local enableTip = "Shows only quests for your current zone in the Objective Tracker. In a dungeon or raid, "
        .. "quests your quest log lists under its name count too. A quest with a timer always shows, and "
        .. "becomes your focused quest when its timer starts. Turning it off "
        .. "puts back the tracking you had before. Set for each character."
    local why = TakenOver()
    if type(why) == "string" then enableTip = enableTip .. "\n\n" .. VUI.COL.RED .. why .. "|r" end
    local enableInit = Settings.CreateCheckbox(category, enableSetting, enableTip)
    if why and enableInit and enableInit.AddModifyPredicate then
        enableInit:AddModifyPredicate(function() return false end)
    end

    local pins = {
        { key = "pinCampaign",
          name = "Always Show: Campaign Quests",
          tip  = "Campaign quests always appear in the tracker regardless of your current zone." },
        { key = "pinImportant",
          name = "Always Show: Important Quests",
          tip  = "Important (story-critical) quests always appear. These use a pink exclamation mark." },
        { key = "pinLegendary",
          name = "Always Show: Legendary Quests",
          tip  = "Legendary quests always appear. These use a golden icon." },
        { key = "pinMeta",
          name = "Always Show: Meta Quests",
          tip  = "Meta quests always appear. These use a cyan icon and are usually zone-wide activities." },
        { key = "pinRepeatable",
          name = "Always Show: Daily & Weekly Quests",
          tip  = "Repeatable quests (dailies and weeklies) always appear in the tracker." },
    }

    if VUI.IS_FOREVER then pins = {} end   -- none of these quest kinds exist there (IsAlwaysTracked)

    for _, opt in ipairs(pins) do
        local setting = Settings.RegisterAddOnSetting(
            category,
            ADDON_NAME .. "_" .. opt.key,
            opt.key,
            -- ACCOUNT table: every key in this loop is universal. Reading the default from
            -- UNIVERSAL rather than a union of both scopes means that adding a per-character key
            -- here fails loudly instead of silently registering it at account scope.
            db,
            type(UNIVERSAL[opt.key]),
            opt.name,
            UNIVERSAL[opt.key]
        )
        setting:SetValueChangedCallback(function(_, _)
            SyncTracking(false)
        end)
        Settings.CreateCheckbox(category, setting, opt.tip)
    end

    Settings.RegisterAddOnCategory(category)
    settingsCategoryID = category:GetID()
    VUI.RegisterSettingsLabel(SETTINGS_LABEL)
end

-- ── Events ────────────────────────────────────────────────────────
local ef = CreateFrame("Frame")
ef:RegisterEvent("ADDON_LOADED")
ef:RegisterEvent("PLAYER_LOGIN")
ef:RegisterEvent("ZONE_CHANGED")
ef:RegisterEvent("ZONE_CHANGED_NEW_AREA")
ef:RegisterEvent("ZONE_CHANGED_INDOORS")
ef:RegisterEvent("QUEST_LOG_UPDATE")
ef:RegisterEvent("SUPER_TRACKING_CHANGED")
-- QUEST_ACCEPTED returns (removed v1.6.27, required again since v1.7.14):
-- the v1.6.27 removal was correct when the cache held the zone NAME set —
-- stable within a zone, so a newly accepted quest still matched by header.
-- v1.7.14 changed the cache to hold the zone QUEST-ID set, which changes on
-- every acceptance: a quest accepted in-zone was not in the stale set, and
-- the next QUEST_LOG_UPDATE sync actively UN-tracked it (undoing Blizzard's
-- auto-watch) until the next zone transition rebuilt the cache. This handler
-- only invalidates the cache and routes through the existing cancellable
-- debounce — NOT the stacked C_Timer.After the v1.6.27 removal eliminated.
-- Since v1.88.2 every debounced sync rebuilds the set (ScheduleSync): the debounce, not the
-- cache, keeps the map query to one per burst of objective ticks.
ef:RegisterEvent("QUEST_ACCEPTED")
-- A quest's map markers moved (objectives done -> turn-in marker, v1.88.2). Forever lists it
-- (Blizzard_APIDocumentationGenerated/QuestLogDocumentation.lua:1377-1381); pcall in case a client lacks it.
pcall(ef.RegisterEvent, ef, "QUEST_POI_UPDATE")

ef:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        -- Account table only: no identity yet, so cdb comes back nil. VUI.BindScopedDB
        -- replaces the hand-rolled seeding loop that used to live here -- that loop wrote
        -- EVERY default into the account root, which is the mechanism behind the pinning
        -- defect this refactor fixes, so it had to go rather than sit alongside the binder.
        -- It also deep-copies table defaults, so the local DeepCopy is no longer needed.
        -- BindScopedDB seeds this character's slot here already when its identity is known, so
        -- the shared `enabled` must be copied in first (see SeedEnabledFromShared).
        -- v1.74.0: a first-ever install (no saved table yet) starts new characters unfiltered.
        if type(_G.VeritasUI_ZoneQuestsDB) ~= "table" then
            _G.VeritasUI_ZoneQuestsDB = { newCharacterEnabled = false }
        end
        SeedEnabledFromShared()
        ApplyNewCharacterEnabled()
        db = VUI.BindScopedDB("VeritasUI_ZoneQuestsDB", UNIVERSAL, PERCHAR, KEEP_ON_COPY)
        -- InitializeOptions stays at PLAYER_LOGIN: Settings.RegisterAddOnSetting captures the
        -- table it is handed, and the per-character table (`enabled`) does not exist yet here.
        ef:UnregisterEvent("ADDON_LOADED")
        return
    end

    if not db then return end

    if event == "PLAYER_LOGIN" then
        -- Identity is available: bind BOTH tables. `db` is account-wide (every universal read
        -- below is unchanged); `cdb` is this character's slot: enabled and untrackedBeforeFilter.
        SeedEnabledFromShared()
        ApplyNewCharacterEnabled()
        db, cdb = VUI.BindScopedDB("VeritasUI_ZoneQuestsDB", UNIVERSAL, PERCHAR, KEEP_ON_COPY)
        cdb = cdb or VUI.SessionCharDB("Zone Quests", PERCHAR)

        -- ⚠ MIGRATION MUST RUN HERE: after the char table exists, and BEFORE anything reads a
        -- universal key. Read first and the feature acts on the pre-migration value for the
        -- whole session. Promotes this character's stored values for the newly-universal keys
        -- and clears the vestigial account-wide copies of per-character keys.
        local promoted = VUI.MigrateScopedDB("VeritasUI_ZoneQuestsDB", UNIVERSAL, PERCHAR,
                                            "__vuiScopeMigrated")
        if promoted then
            local names = {}
            for k in pairs(promoted) do names[#names + 1] = k end
            table.sort(names)
            VUI.Print("Zone Quests", "settings now shared across characters: "
                .. table.concat(names, ", ") .. "  (taken from this character)")
        end

        -- Retire the pre-v1.17.12 login snapshot (audit Z1): it listed every quest, not the
        -- player's choices, so it cannot seed the new record.
        if cdb then cdb.manualWatched = nil end
        db.manualWatched = nil

        InitializeOptions()
        if _G.QuestTimerFrame then SetupQuestTimerFrame()
        elseif EventUtil and EventUtil.ContinueOnAddOnLoaded then
            EventUtil.ContinueOnAddOnLoaded("Blizzard_QuestTimer", SetupQuestTimerFrame)
        end
        restorePending = not Enabled() and type(cdb and cdb.untrackedBeforeFilter) == "table"
        C_Timer.After(2.0, function()
            -- No snapshot here: the record is taken only when filtering is switched on.
            FinishPendingRestore()
            SyncTracking(false)
            -- Login line removed (suite-wide audit S2): Lib prints the one "VeritasUI vX loaded" line.
        end)

    elseif event == "ZONE_CHANGED"
        or event == "ZONE_CHANGED_NEW_AREA"
        or event == "ZONE_CHANGED_INDOORS" then
        -- Always invalidate the cache so the next sync uses fresh zone data.
        cachedQuestSet = nil
        if not Enabled() then return end
        if debounceTimer then debounceTimer:Cancel(); debounceTimer = nil end
        cachedQuestSet = BuildZoneQuestSet()
        lastDirectSync = GetTime()
        SyncTracking(false)

    elseif event == "QUEST_ACCEPTED" then
        -- Rebuild the zone quest set so the just-accepted quest is judged
        -- against fresh map data instead of being removed by a stale cache
        -- (see the registration comment above). One rebuild per acceptance
        -- burst — the debounce collapses the accompanying QUEST_LOG_UPDATEs.
        cachedQuestSet = nil
        if Enabled() then ScheduleSync() end

    elseif event == "SUPER_TRACKING_CHANGED" then
        -- Player set or cleared the minimap direction arrow. Re-sync so the
        -- quest appears/disappears from the tracker promptly.
        ScheduleSync()

    elseif event == "QUEST_LOG_UPDATE" or event == "QUEST_POI_UPDATE" then
        FinishPendingRestore()
        ScheduleSync()
    end
end)

-- ── Slash commands ────────────────────────────────────────────────
-- POLICY — output channel. User-facing messages go through VUI.Print, which tags them
-- [Zone Quests]. The diagnostic commands (synctest, dumpquest, debug) deliberately use
-- raw print: they are multi-line dumps with their own inline colouring, and a per-line
-- module tag would be noise in output whose purpose is to be copy-pasted. This split is
-- intentional, not drift — do not "unify" it. The one other bare print, in the header,
-- fires only when VUI itself is nil and therefore cannot use VUI.Print at all.
SLASH_VERITASUI_ZONEQUESTS1 = "/zq"
SLASH_VERITASUI_ZONEQUESTS2 = "/zonequests"
SlashCmdList["VERITASUI_ZONEQUESTS"] = function(msg)
    msg = strtrim(msg or ""):lower()

    if msg == "off" or msg == "disable" then
        if not cdb then VUI.Print("Zone Quests", "Not ready."); return end
        if not cdb.enabled then VUI.Print("Zone Quests", "Already off."); return end
        local whyOff = TakenOver()   -- as /zq on (Z6)
        if type(whyOff) == "string" then VUI.Print("Zone Quests", whyOff); return end
        cdb.enabled = false
        RestoreTracking()
        VUI.Print("Zone Quests", VUI.COL.RED .. "Off.|r  /zq on to re-enable.")

    elseif msg == "on" or msg == "enable" then
        if not cdb then VUI.Print("Zone Quests", "Not ready."); return end
        local why = TakenOver()
        if type(why) == "string" then VUI.Print("Zone Quests", why); return end
        if cdb.enabled then VUI.Print("Zone Quests", "Already on."); return end
        cdb.enabled = true
        FinishPendingRestore()
        RecordTrackingBeforeFilter()
        SyncTracking(false)
        VUI.Print("Zone Quests", VUI.COL.GREEN .. "On.|r  " .. ZoneName())

    elseif msg == "refresh" then
        if not db then VUI.Print("Zone Quests", "Not ready."); return end
        -- A manual refresh should judge against fresh map data, not the
        -- cache — previously even /zq refresh couldn't rescue a quest the
        -- stale set had dropped.
        cachedQuestSet = nil
        SyncTracking(false)
        VUI.Print("Zone Quests", "Refreshed — " .. ZoneName())

    elseif msg == "timer" then
        -- The Quest Timers box's state in one line (owner, 2026-11-17: a long /run cannot be typed on the PC).
        local f = _G.QuestTimerFrame
        if type(f) ~= "table" then VUI.Print("Zone Quests", "No Quest Timers box in this game."); return end
        local p = f.GetParent and f:GetParent()
        VUI.Print("Zone Quests", string.format(
            "Quest Timers: alpha %.2f, seen %.2f, shown %s, visible %s, %s level %s, in %s",
            f:GetAlpha() or -1, (f.GetEffectiveAlpha and f:GetEffectiveAlpha()) or -1, tostring(f:IsShown()),
            tostring(f:IsVisible()), tostring(f:GetFrameStrata()), tostring(f:GetFrameLevel()),
            tostring(p and p.GetName and p:GetName())))

    elseif msg == "synctest" then
        VUI.Print("Zone Quests", VUI.COL.YELLOW .. "Running verbose sync...|r")
        SyncTracking(true)

    elseif msg:sub(1, 9) == "dumpquest" then
        local search = strtrim(msg:sub(10)):lower()
        if search == "" then
            VUI.Print("Zone Quests", "Usage: /zq dumpquest " .. VUI.COL.NORMAL .. "<partial quest name>|r")
            return
        end
        local found = 0
        VUI.Print("Zone Quests", VUI.COL.YELLOW .. "Searching for '|r" .. search .. VUI.COL.YELLOW .. "'...|r")
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local ok, info = pcall(C_QuestLog.GetInfo, i)
            if ok and info and not info.isHeader and info.title then
                if info.title:lower():find(search, 1, true) then
                    found = found + 1
                    print(VUI.COL.NORMAL .. "[" .. i .. "] Quest: |r" .. tostring(info.title))
                    local keys = {}
                    for k in pairs(info) do table.insert(keys, k) end
                    table.sort(keys)
                    for _, k in ipairs(keys) do
                        if info[k] ~= nil then
                            print("  " .. VUI.COL.GREEN .. tostring(k) .. "|r = "
                                .. VUI.COL.HIGHLIGHT .. tostring(info[k]) .. "|r")
                        end
                    end
                    if info.questID then
                        local tok, tagInfo = pcall(C_QuestLog.GetQuestTagInfo, info.questID)
                        if tok and tagInfo then
                            print("  " .. VUI.COL.LIGHTBLUE .. "--- GetQuestTagInfo ---")
                            local tkeys = {}
                            for k in pairs(tagInfo) do table.insert(tkeys, k) end
                            table.sort(tkeys)
                            for _, k in ipairs(tkeys) do
                                if tagInfo[k] ~= nil then
                                    print("  " .. VUI.COL.LIGHTBLUE .. tostring(k) .. "|r = "
                                        .. VUI.COL.HIGHLIGHT .. tostring(tagInfo[k]) .. "|r")
                                end
                            end
                        end
                    end
                end
            end
        end
        if found == 0 then
            VUI.Print("Zone Quests", "No quests found matching '" .. search .. "'.")
        else
            VUI.Print("Zone Quests", "Found " .. found .. " quest(s).")
        end

    elseif msg == "debug" then
        VUI.Print("Zone Quests", VUI.COL.YELLOW .. "Debug:|r")
        print("  RealZone: " .. (GetRealZoneText() or "nil"))
        print("  Zone:     " .. (GetZoneText()     or "nil"))
        print("  SubZone:  " .. (GetSubZoneText()  or "nil"))
        local ok0, bestMap = pcall(C_Map.GetBestMapForUnit, "player")
        if ok0 and bestMap then
            local mi = C_Map.GetMapInfo(bestMap)
            print("  Best map: " .. bestMap .. " (" .. (mi and mi.name or "?") .. ")")
        end
        local qs = BuildZoneQuestSet()
        local qn = 0
        for _ in pairs(qs) do qn = qn + 1 end
        print("  Zone quest set: " .. qn .. " quest(s)")
        -- Per-quest dispositions deliberately live in /zq synctest, not here. This
        -- loop used to recompute them, and the copy had already drifted from
        -- SyncTracking in three ways at once: it had no super-tracked branch, so a
        -- quest kept solely by super-tracking was reported as dropped while it was in
        -- fact tracked; it tested zone before pin, inverting the precedence the real
        -- code uses for its label; and it built a fresh quest set, bypassing the cache
        -- the live tracker reads. /zq synctest calls SyncTracking in verbose mode, so
        -- its per-quest ADD/REMOVE lines come from the code that actually decides. Do
        -- not restore the loop by adding the missing super-tracked branch - that keeps
        -- the second copy alive and guarantees the next drift.
        print("  Per-quest dispositions: run " .. VUI.COL.YELLOW .. "/zq synctest|r")
        print("  WatchType: " .. tostring(GetWatchType()))
        print("  enabled (this character): " .. tostring(cdb and cdb.enabled))

    else
        -- In combat Blizzard refuses to open Options for an AddOn ("Interface action failed", owner-measured for
        -- /pr and /interface, audit 2026-12-11 P7 / C7): the same refusal (Z3).
        if InCombatLockdown() then
            VUI.Print("Zone Quests", VUI.COL.RED .. "Can't open Options in combat.|r")
            return
        end
        if settingsCategoryID then
            Settings.OpenToCategory(settingsCategoryID)
        else
            VUI.Print("Zone Quests", "Settings not ready yet.")
        end
    end
end

-- ── Addon Compartment (minimap dropdown) ────────────────────
-- Through the slash command, so the combat refusal applies here too (Z3).
function VeritasUI_ZoneQuests_OnAddonCompartmentClick()
    C_Timer.After(0, function() SlashCmdList["VERITASUI_ZONEQUESTS"]("") end)
end
