-- VeritasUI_QualityOfLife / Trainer.lua
-- WoW Forever: new class skills at your trainer (owner's request, 2026-11-05). A class-icon button by the minimap
-- shows when your class trainer has something for your level; it opens a read-only copy of the trainer window
-- (no Train buttons) listing what you can learn now and what comes later. `/qol trainable` prints the same list.
-- Since 2026-11-28 (owner's request) your profession trainers too: a side tab per profession you know, and the
-- button shows the first ready trainer's icon (see "Profession trainers" below).
--
-- WHERE THE LIST COMES FROM -- the trainer, saved at each visit:
--   MEASURED (owner, Forever, level 7): the spellbook lists NO future spells, and shows no rank for ranked
--   spells (only "Racial" / "Passive"), so it can say neither what is coming nor which rank you know.
--   SOURCED (Gethe wow-ui-source, forever branch, Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua): the trainer
--   window reads each service with GetTrainerServiceInfo(i) -> name, serviceType ("available" / "unavailable" /
--   "used"), texture, reqLevel, subText (:618), GetTrainerServiceCost (:692), GetTrainerServiceNumAbilityReq /
--   GetTrainerServiceAbilityReq -> name, met (:648-660); C_Trainer.GetTrainerType() (General 0, Tradeskills 2,
--   Pet 3). They answer only while the trainer window is open, so the list is copied on TRAINER_SHOW and on every
--   TRAINER_UPDATE (which follows a purchase, :279-294). MEASURED (owner): 119 services, every later level
--   included, with the trainer's default filters (Available + Unavailable, not Already Known) -- so a spell you
--   buy drops out of the saved list at once. Learned without the trainer: a spellbook spell of the same name and
--   sub-text (works for unranked spells only).
--
-- THE BUTTON copies the AddOn button's look (Camelot/AddonCompartment.xml: 23 x 22, atlas
-- ui-hud-minimap-addon-indicator, the same atlas in ADD at 0.1 hover / 0.2 pressed) with the class icon
-- (Interface\Icons\ClassIcon_<CLASS>) in the frame's opening: measured from the art (atlas 3945, the -2x rect
-- 911-957 x 509-553) as 31 x 23 at 2x -> 11.5 tall at 1x, centred, 1 px above the frame's centre. PLACE: 1 px
-- under the tracking button (MinimapCluster.Tracking.Button, 23 x 23, left of the zone text; Mainline/Minimap.xml
-- forever), left of the mail icon -- owner moved it there in game (Forever's mail icon is much larger than
-- Retail's and the button looked odd under it) and set the gap to match the calendar-to-compartment gap.
-- Without a tracking button: the mail spot
-- (MinimapCluster.IndicatorFrame), or under the mail icon. Parented to UIParent and only READS Blizzard's frames
-- (MinimapCluster is an Edit Mode system, landmine 114).
--
-- THE WINDOW is our own frame built to the trainer window's measurements (Blizzard_TrainerUI.xml forever):
-- ButtonFrameTemplate 338 x 424; list 302 x 330 at the Inset's TOPLEFT +5,-5 with MinimalScrollBar; the
-- TrainerTextures backdrop around it (-3,4 / 3,-4); rows 47 high (CLASS_TRAINER_SKILL_HEIGHT) with the trainer
-- row art, a 36 px icon at LEFT 6, name GameFontNormal, "(Rank 2)" GameFontNormalSmall, requirements
-- SystemFont_Shadow_Small, cost SmallMoneyFrameTemplate TOPRIGHT 5,-7; your money bottom-left on the money border.
-- Blizzard's own ClassTrainerFrame is not used: it lives in a load-on-demand addon and its code reads the open
-- trainer.

local VUI = _G.VeritasUI
if not VUI then return end

local pcall, ipairs, format = pcall, ipairs, string.format

local function DB() return _G.VeritasUI_QualityOfLifeDB end
local function CharKey()
    local ok, name = pcall(UnitName, "player")
    return format("%s-%s", VUI.RealmName() or "?", ok and name or "?")
end
local function Level() local ok, l = pcall(UnitLevel, "player"); return ok and l or 0 end

-- ── Spellbook (learned without the trainer) ──────────────────
local function ForEachSpellBookItem(fn)
    local sb = _G.C_SpellBook
    if not (sb and sb.GetNumSpellBookSkillLines and sb.GetSpellBookSkillLineInfo and sb.GetSpellBookItemInfo) then
        return false
    end
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
    local okN, lines = pcall(sb.GetNumSpellBookSkillLines)
    for i = 1, (okN and lines or 0) do
        local okL, line = pcall(sb.GetSpellBookSkillLineInfo, i)
        if okL and type(line) == "table" and not line.isGuild then
            for slot = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
                local okI, info = pcall(sb.GetSpellBookItemInfo, slot, bank)
                if okI and type(info) == "table" then fn(info) end
            end
        end
    end
    return true
end

local SPELL = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell or 1

local function KnownSpells()
    local known = {}
    ForEachSpellBookItem(function(info)
        if info.itemType == SPELL and type(info.name) == "string" then
            known[info.name] = known[info.name] or {}
            known[info.name][info.subName or ""] = true
        end
    end)
    return known
end

local function IsKnown(known, e)
    local ranks = known[e.name]
    if not ranks then return false end
    if e.sub == nil or e.sub == "" then return true end
    return ranks[e.sub] == true
end

-- ── Capture at the trainer ───────────────────────────────────
-- The tooltip the trainer shows for a service (GameTooltip:SetTrainerService, Blizzard_TrainerUI.xml:134-139
-- forever) needs the trainer open, so its lines are saved too: C_TooltipInfo.GetTrainerService(i) -> TooltipData
-- (TooltipInfoDocumentation.lua forever :1148), each line's left/right text and colour, and drawn again on hover.
local function IsSecret(v) return issecretvalue and issecretvalue(v) or false end
local function Rgb(c)
    if type(c) ~= "table" or IsSecret(c.r) then return nil end
    return { tonumber(c.r) or 1, tonumber(c.g) or 1, tonumber(c.b) or 1 }
end
local function TipLines(i)
    local ti = _G.C_TooltipInfo
    if not (ti and ti.GetTrainerService) then return nil end
    local ok, data = pcall(ti.GetTrainerService, i)
    if not (ok and type(data) == "table" and type(data.lines) == "table") then return nil end
    local out = {}
    for _, line in ipairs(data.lines) do
        local l, r = line.leftText, line.rightText
        if IsSecret(l) or IsSecret(r) then return nil end
        if type(l) == "string" or type(r) == "string" then
            out[#out + 1] = { l = type(l) == "string" and l or nil, lc = Rgb(line.leftColor),
                r = (type(r) == "string" and r ~= "") and r or nil, rc = Rgb(line.rightColor),
                w = line.wrapText and true or nil }
        end
    end
    return out[1] and out or nil
end

-- CLASS TRAINER ONLY (owner, 2026-11-25: "We will only show the class trainer window, not pet trainers, weapons
-- trainers or anything else like that", in Blizzard's look and every suite's). v1.73.0-v1.89.x kept the pet
-- trainer's and the weapon master's lists too, each in a tab of its own; those tabs and lists are gone. Both
-- trainers still have to be recognised: each reports a General trainer at our capture, and an unrecognised visit
-- replaced the class list (owner, Forever Hunter 2026-11-07, Warrior 2026-11-15). So neither is ever saved.
-- THE PET TRAINER. MEASURED (`/qol trainable`, owner): every pet service's skill line reads "Beast Training"; the
-- class list's do not. A list is the pet trainer's when every service is on that line. (The Beast Training SPELL
-- opens the same window as type Pet, C_Trainer.GetTrainerType() == Enum.TrainerType.Pet: never saved either.)
local PET_LINE = "Beast Training"
local function IsPetList(list)
    if type(list) ~= "table" or not list[1] then return false end
    for _, e in ipairs(list) do if e.line ~= PET_LINE then return false end end
    return true
end
VUI.QoL_TrainerIsPetList = IsPetList   -- for qol_trainer_test

-- THE WEAPON MASTER. MEASURED (`/qol trainable`, owner, Archibald): each weapon skill's skill line is the skill
-- itself ("Daggers" on line "Daggers", "Polearms" on "Polearms"). A class trainer has a few such services too
-- (Dual Wield, Plate Mail, measured), never only those while it still teaches spells -- so a weapon master's list
-- is one where EVERY service is on its own line.
local function IsWeaponList(list)
    if type(list) ~= "table" or not list[1] then return false end
    for _, e in ipairs(list) do
        if type(e.line) ~= "string" or e.line ~= e.name then return false end
    end
    return true
end
VUI.QoL_TrainerIsWeaponList = IsWeaponList   -- for qol_trainer_test

-- YOUR CLASS TRAINER, for every class (owner, 2026-11-15: other classes must not lose their list to trainers we
-- have not met). MEASURED (owner's Warrior, Angela Curthas): the class list's skill lines are Arms, Protection,
-- Fury, Dual Wield, Plate Mail; the spellbook's tabs are General, Arms, Fury, Protection. A list counts as your
-- class trainer's when any service is on one of your own spellbook tabs other than General. Any other trainer's
-- list is not saved. Tabs unreadable (nil): every list not recognised otherwise counts as the class list, as before.
local function ClassTabs()
    local sb = _G.C_SpellBook
    if not (sb and sb.GetNumSpellBookSkillLines and sb.GetSpellBookSkillLineInfo) then return nil end
    local okN, n = pcall(sb.GetNumSpellBookSkillLines)
    if not (okN and type(n) == "number") then return nil end
    local tabs, general, any = {}, _G.GENERAL or "General", false
    for i = 1, n do
        local okL, info = pcall(sb.GetSpellBookSkillLineInfo, i)
        if okL and type(info) == "table" and type(info.name) == "string" and not info.isGuild
            and info.name ~= general then
            tabs[info.name], any = true, true
        end
    end
    return any and tabs or nil
end

local function IsClassList(list, tabs)
    if not tabs then return true end
    for _, e in ipairs(list) do if e.line and tabs[e.line] then return true end end
    return false
end
VUI.QoL_TrainerIsClassList = function(list) return IsClassList(list, ClassTabs()) end   -- for qol_trainer_test

-- Lists the class slot must not hold: a pet trainer's (saved there by v1.72.0 or earlier) or a weapon master's
-- (before v1.89.2) is dropped at read time; the next class trainer visit saves the real list. The pet and weapon
-- lists v1.73.0-v1.89.x kept apart (trainerPetCache, trainerWeaponCache) are deleted: nothing shows them now.
local function Refile(db, key)
    db.trainerPetCache, db.trainerWeaponCache = nil, nil
    -- Lists saved before WoW Forever's realm change sit under the old realm name (VUI.AdoptOldCharEntry).
    if VUI.RealmName() then VUI.AdoptOldCharEntry(db.trainerCache, key) end
    local c = db.trainerCache and db.trainerCache[key]
    if c and (IsPetList(c.list) or IsWeaponList(c.list)) then db.trainerCache[key] = nil end
end

-- ── Profession trainers (owner, 2026-11-28) ─────────────────
-- A tab per profession you know, in the window and on the button, beside the class trainer.
-- YOUR PROFESSIONS, any time: GetProfessions() -> prof1, prof2, then First Aid, Fishing, Cooking in WoW Forever
-- (Blizzard_ProfessionsBook/Camelot/Blizzard_ProfessionsBook.lua:21), each an index for GetProfessionInfo ->
-- name, texture, rank, maxRank (:55). Kept in that order: it is the order of the tabs and of the button's tooltip.
-- THE LIST, at the trainer: the same services as a class trainer's, plus each one's skill requirement,
-- GetTrainerServiceSkillReq(i) -> skill, rank, met (Blizzard_TrainerUI.lua:637-644 forever), saved per profession
-- in account trainerProfCache["Realm-Name"][profession name]. Which profession a trainer teaches: the profession
-- you know that its services' skill lines or skill requirements name. MEASURED (owner, 2026-11-28): the game fills
-- both (First Aid trainer: 7 services, "First Aid x14"); gathering trainers work the same (Journeyman Mining offered).
local function Professions()
    local out = {}
    if not (GetProfessions and GetProfessionInfo) then return out end
    local okP, a, b, c, d, e = pcall(GetProfessions)
    if not okP then return out end
    for _, index in ipairs({ a or false, b or false, c or false, d or false, e or false }) do
        if index then
            local ok, name, icon, rank, maxRank = pcall(GetProfessionInfo, index)
            if ok and type(name) == "string" and name ~= "" then
                out[#out + 1] = { name = name, icon = icon, rank = tonumber(rank) or 0,
                    maxRank = tonumber(maxRank) or 0 }
            end
        end
    end
    return out
end
VUI.QoL_TrainerProfessions = Professions   -- for qol_trainer_prof_test

local lastProfRead   -- what the last profession trainer visit read, for /qol trainable
local function CaptureProfession()
    local db = DB()
    local okN, n = pcall(GetNumTrainerServices)
    if type(db) ~= "table" or not okN or type(n) ~= "number" then return false end
    local list, votes = {}, {}
    -- The profession's rank service ("Journeyman First Aid"), drawn above the list as the trainer draws it:
    -- GetTrainerServiceStepIndex() (Blizzard_TrainerUI.lua:462-468 / :500-512 forever). MEASURED (owner, First
    -- Aid trainer, build 7): "7 services, rank row index 11" -- the known rank sits OUTSIDE the count the filters
    -- give (Already Known is off by default), so it is read on its own, by its index, as the trainer does.
    local okI, stepIndex = pcall(GetTrainerServiceStepIndex)
    if not okI or type(stepIndex) ~= "number" or stepIndex < 1 then stepIndex = nil end
    local function Read(i)
        local ok, name, stype, icon, level, sub = pcall(GetTrainerServiceInfo, i)
        if not (ok and name and stype ~= "header") then return nil end
        local e = { name = name, type = stype, icon = icon, level = level, sub = sub }
        if i == stepIndex then e.step = true end
        local okC, cost = pcall(GetTrainerServiceCost, i)
        e.cost = okC and cost or nil
        local okS, line = pcall(GetTrainerServiceSkillLine, i)
        e.line = okS and line or nil
        if type(e.line) == "string" then votes[e.line] = (votes[e.line] or 0) + 1 end
        local okK, skill, rank = pcall(GetTrainerServiceSkillReq, i)
        if okK and type(skill) == "string" and skill ~= "" then
            e.skill = { skill, tonumber(rank) or 0 }
            votes[skill] = (votes[skill] or 0) + 1
        end
        local okA, na = pcall(GetTrainerServiceNumAbilityReq, i)
        for a = 1, (okA and na or 0) do
            local okR, ability, met = pcall(GetTrainerServiceAbilityReq, i, a)
            if okR and ability then
                e.req = e.req or {}
                e.req[#e.req + 1] = { ability, met and true or false }
            end
        end
        e.tip = TipLines(i)
        return e
    end
    for i = 1, n do
        local e = Read(i)
        if e then list[#list + 1] = e end
    end
    -- Read even when nothing else is listed (owner, 2026-11-28: Journeyman Fishing bought, the button kept offering
    -- it). HYPOTHESIS, unmeasured: a trainer that teaches only ranks lists nothing once its rank is known (Already
    -- Known is filtered out), so the read after the purchase was empty and the empty-read rule kept the old list.
    -- A rank row is the trainer answering, so a read of it alone is saved.
    if stepIndex and stepIndex > n then
        local e = Read(stepIndex)
        if e then table.insert(list, 1, e) end
    end
    local prof, best = nil, 0
    for _, p in ipairs(Professions()) do
        if (votes[p.name] or 0) > best then prof, best = p.name, votes[p.name] end
    end
    local stepName
    for _, e in ipairs(list) do if e.step then stepName = e.name end end
    lastProfRead = { services = #list, profession = prof, votes = votes, trainer = UnitName("npc"), step = stepName }
    -- Empty read (no service and no rank row): never saved over the last list (the class trainer's rule, v1.77.3).
    -- A profession you do not know (a trainer offering its Apprentice rank): not saved; after you learn it, the
    -- trainer's update saves it.
    if not list[1] or not prof then return false end
    local key = CharKey()
    db.trainerProfCache = db.trainerProfCache or {}
    db.trainerProfCache[key] = db.trainerProfCache[key] or {}
    db.trainerProfCache[key][prof] = { list = list, level = Level(), trainer = UnitName("npc"), time = time() }
    return true
end

local function Capture()
    local db = DB()
    if type(db) ~= "table" then return false end
    local okT, ttype = pcall(C_Trainer.GetTrainerType)
    local TT = Enum and Enum.TrainerType
    local general = TT and TT.General or 0
    local tradeskills = TT and TT.Tradeskills or 2
    if not okT then return false end
    local okTS, trade = pcall(IsTradeskillTrainer)
    -- Profession trainers (owner, 2026-11-28): saved per profession, beside the class list (CaptureProfession).
    if ttype == tradeskills or (okTS and trade) then return CaptureProfession() end
    if ttype ~= general then return false end   -- Beast Training (Pet): not saved
    local okN, n = pcall(GetNumTrainerServices)
    if not okN or type(n) ~= "number" then return false end
    local list = {}
    for i = 1, n do
        local ok, name, stype, icon, level, sub = pcall(GetTrainerServiceInfo, i)
        if ok and name and stype ~= "header" then
            local e = { name = name, type = stype, icon = icon, level = level, sub = sub }
            local okC, cost = pcall(GetTrainerServiceCost, i)
            e.cost = okC and cost or nil
            local okS, line = pcall(GetTrainerServiceSkillLine, i)
            e.line = okS and line or nil
            local okA, na = pcall(GetTrainerServiceNumAbilityReq, i)
            for a = 1, (okA and na or 0) do
                local okR, ability, met = pcall(GetTrainerServiceAbilityReq, i, a)
                if okR and ability then
                    e.req = e.req or {}
                    e.req[#e.req + 1] = { ability, met and true or false }
                end
            end
            e.tip = TipLines(i)
            list[#list + 1] = e
        end
    end
    -- An empty list is never saved over the last one (owner, 2026-11-07, Forever level 14: `/qol trainable` read
    -- "list from Quel'dora Quickgale at level 14, 0 services" with the default filters, right after training).
    -- A class trainer's list with the default filters holds every later level's skills, so a read of none is the
    -- trainer answering before its list is ready, not a finished class.
    if not list[1] then return false end
    local filters = {}
    for _, f in ipairs({ "available", "unavailable", "used" }) do
        local okF, on = pcall(GetTrainerServiceTypeFilter, f)
        filters[f] = okF and on and true or false
    end
    -- Your class trainer's list only; a pet trainer, a weapon master or a trainer we don't know never replaces it.
    if IsPetList(list) or IsWeaponList(list) or not IsClassList(list, ClassTabs()) then return false end
    local key = CharKey()
    db.trainerCache = db.trainerCache or {}
    db.trainerCache[key] = { list = list, filters = filters, level = Level(),
        trainer = UnitName("npc"), time = time() }
    return true
end

-- ⚠ The probe build (9bc1946) saved each requirement as a bare name string, not { name, met }. Indexing
-- that string gives nil, and format(tmpl, nil) threw on every row redraw (owner, 2026-11-05). A list saved
-- that way says nothing about whether the requirement is met, so it counts as met (neither red nor
-- blocking) until the next trainer visit saves the list again.
local function ReqInfo(r)
    if type(r) == "string" then return r, true end
    if type(r) == "table" and type(r[1]) == "string" then return r[1], r[2] and true or false end
    return nil
end

local function ReqsMet(e)
    for _, r in ipairs(e.req or {}) do
        local name, met = ReqInfo(r)
        if name and not met then return false end
    end
    return true
end

-- The saved list for this character, split: `now` = at or below your level and not known; `later` = above it.
-- `shown` = both, in the trainer's own order (what the window lists).
local function Trainable()
    local db = DB()
    if type(db) ~= "table" then return nil end
    local key = CharKey()
    Refile(db, key)
    local cache = db.trainerCache and db.trainerCache[key]
    if not cache then return nil end
    local known, level = KnownSpells(), Level()
    local now, later, shown = {}, {}, {}
    for _, e in ipairs(cache.list or {}) do
        if e.type ~= "used" and not IsKnown(known, e) then
            shown[#shown + 1] = e
            if (e.level or 0) > level then later[#later + 1] = e else now[#now + 1] = e end
        end
    end
    return cache, now, later, shown
end
VUI.QoL_Trainable = Trainable

-- A profession service's skill requirement: met when your rank in that skill has reached it (read live, so the
-- list moves as you level the profession; the "met" the trainer gave at the visit is not kept).
local function SkillMet(e, ranks)
    if type(e.skill) ~= "table" then return true end
    local have = ranks[e.skill[1]]
    return have ~= nil and have >= (e.skill[2] or 0)
end

-- The saved list for one of your professions, split like Trainable: `now` = learnable now (level, skill and
-- ability requirements met), `later` = the rest; `shown` = both, in the trainer's order, without the rank
-- service; `step` = the rank service, known or not (drawn above the list). nil: no list saved yet.
local function TrainableProfession(name)
    local db = DB()
    if type(db) ~= "table" then return nil end
    local all = db.trainerProfCache and db.trainerProfCache[CharKey()]
    local cache = all and all[name]
    if not cache then return nil end
    local ranks = {}
    for _, p in ipairs(Professions()) do ranks[p.name] = p.rank end
    local level = Level()
    local now, later, shown, step = {}, {}, {}, nil
    for _, e in ipairs(cache.list or {}) do
        if e.step then step = e end
        if e.type ~= "used" then
            if not e.step then shown[#shown + 1] = e end
            if (e.level or 0) <= level and SkillMet(e, ranks) and ReqsMet(e) then now[#now + 1] = e
            else later[#later + 1] = e end
        end
    end
    return cache, now, later, shown, step
end
VUI.QoL_TrainableProfession = TrainableProfession

-- Every trainer with something learnable now, in tab order: your class trainer, then your professions in the
-- game's order. { kind = "class" or the profession's name, name = what the tooltip calls it, icon, now }.
local function ClassName()
    local ok, name = pcall(UnitClass, "player")
    return ok and name or "Class"
end
local function ReadyTrainers()
    local ready = {}
    local _, now = Trainable()
    if now and #now > 0 then
        local ok, _, classFile = pcall(UnitClass, "player")
        ready[#ready + 1] = { kind = "class", name = ClassName(), now = now,
            icon = "Interface\\Icons\\ClassIcon_" .. ((ok and classFile) or "WARRIOR") }
    end
    for _, p in ipairs(Professions()) do
        local _, pnow = TrainableProfession(p.name)
        if pnow and #pnow > 0 then ready[#ready + 1] = { kind = p.name, name = p.name, icon = p.icon, now = pnow } end
    end
    return ready
end
VUI.QoL_TrainerReady = ReadyTrainers

local function Line(tag, e)
    return format("  %s  %s%s (level %s, %s, cost %s%s)", tag, tostring(e.name),
        (e.sub and e.sub ~= "") and (" [" .. e.sub .. "]") or "", tostring(e.level), tostring(e.type),
        tostring(e.cost), e.line and (", " .. tostring(e.line)) or "")
end

VUI.QoL_TrainableProbe = function()
    local cache, now, later = Trainable()
    if not cache then
        VUI.Print("Quality of Life", "Trainer check: no trainer list saved yet -- talk to your class trainer once.")
        return
    end
    local f = cache.filters or {}
    VUI.Print("Quality of Life", format("Trainer check (level %d): list from %s at level %s, %d services; "
        .. "filters available %s, unavailable %s, known %s.", Level(), tostring(cache.trainer),
        tostring(cache.level), #(cache.list or {}), tostring(f.available), tostring(f.unavailable), tostring(f.used)))
    VUI.Print("Quality of Life", format("  %d to learn now, %d at later levels.", #now, #later))
    for _, e in ipairs(now) do VUI.Print("Quality of Life", Line("NOW", e)) end
    for i, e in ipairs(later) do
        if i > 8 then VUI.Print("Quality of Life", format("  ... and %d more later", #later - 8)); break end
        VUI.Print("Quality of Life", Line("LATER", e))
    end
    -- Professions: each one's skill and its saved list; then what the last profession trainer visit read, which
    -- profession it was filed under and its rank row (how the rank row past the count was found, build 7).
    for _, p in ipairs(Professions()) do
        local pc, pnow, plater = TrainableProfession(p.name)
        VUI.Print("Quality of Life", format("  %s %d/%d: %s", p.name, p.rank, p.maxRank,
            pc and format("%d now, %d later (list from %s at level %s)", #pnow, #plater, tostring(pc.trainer),
                tostring(pc.level)) or "no list yet"))
    end
    if lastProfRead then
        local v = {}
        for k, c in pairs(lastProfRead.votes) do v[#v + 1] = format("%s x%d", k, c) end
        VUI.Print("Quality of Life", format("  last profession trainer: %s, %d services, filed as %s, rank row %s; "
            .. "skill names: %s", tostring(lastProfRead.trainer), lastProfRead.services,
            tostring(lastProfRead.profession), tostring(lastProfRead.step), #v > 0 and table.concat(v, ", ") or "none"))
    end
end

if not VUI.IS_FOREVER then return end   -- Retail characters learn their class spells without a trainer

local function ClassIcon()
    local ok, _, classFile = pcall(UnitClass, "player")
    return "Interface\\Icons\\ClassIcon_" .. ((ok and classFile) or "WARRIOR")
end

-- ── The window ───────────────────────────────────────────────
local WIN_NAME = "VUIQoLTrainerListFrame"
-- pushable 2 (owner, 2026-11-07): Blizzard sorts pushable windows left to right by this value, lowest first
-- (UIParentPanelManager.lua:54-58), so Professions (1) takes the far left, then ours, then Character Info (3);
-- with 0 ours stayed leftmost and pushed Professions into the middle.
VUI.RegisterManagedPanel(WIN_NAME, { area = "left", pushable = 2 })

local TRAINER_TEX = "Interface\\ClassTrainerFrame\\TrainerTextures"
local ROW_H, LIST_W, LIST_H = 47, 302, 330
local win
local curKind = "class"   -- the tab shown: "class" or one of your professions' names
local curRanks = {}       -- your rank in each profession, read when the window is drawn

local function Requirements(e)
    local level, parts = Level(), {}
    if e.level and e.level > 1 then
        local tmpl = level >= e.level and (TRAINER_REQ_LEVEL or "Level %d") or (TRAINER_REQ_LEVEL_RED or "Level %d")
        parts[#parts + 1] = format(tmpl, e.level)
    end
    -- "First Aid (80)", the rank in red until you reach it: the trainer's own strings (Blizzard_TrainerUI.lua:637-644).
    if type(e.skill) == "table" and type(e.skill[1]) == "string" then
        local met = SkillMet(e, curRanks)
        local tmpl = met and (TRAINER_REQ_SKILL_RANK or "%s (%d)") or (TRAINER_REQ_SKILL_RANK_RED or "%s (%d)")
        parts[#parts + 1] = format(tmpl, e.skill[1], e.skill[2] or 0)
    end
    for _, r in ipairs(e.req or {}) do
        local name, met = ReqInfo(r)
        if name then
            local tmpl = met and (TRAINER_REQ_ABILITY or "%s") or (TRAINER_REQ_ABILITY_RED or "%s")
            parts[#parts + 1] = format(tmpl, name)
        end
    end
    if #parts == 0 then return "" end
    return (REQUIRES_LABEL or "Requires:") .. " " .. table.concat(parts, PLAYER_LIST_DELIMITER or ", ")
end

local function DrawTip(tt, lines)
    local W = HIGHLIGHT_FONT_COLOR or { r = 1, g = 1, b = 1 }
    for _, l in ipairs(lines) do
        local lc, rc = l.lc or { W.r, W.g, W.b }, l.rc or { W.r, W.g, W.b }
        if l.r then
            tt:AddDoubleLine(l.l or " ", l.r, lc[1], lc[2], lc[3], rc[1], rc[2], rc[3])
        else
            tt:AddLine((l.l and l.l ~= "") and l.l or " ", lc[1], lc[2], lc[3], l.w)
        end
    end
end

-- Hover: the trainer's own tooltip for the service, as saved at the last visit; anchored as the trainer's rows
-- anchor theirs (ANCHOR_RIGHT, 35). A list saved before v1.72.0 has no lines: name, rank and requirements then.
local function RowTooltip(row)
    local e = row.entry
    if not e then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT", 35)
    if type(e.tip) == "table" and e.tip[1] then
        DrawTip(GameTooltip, e.tip)
    else
        GameTooltip:SetText(tostring(e.name), HIGHLIGHT_FONT_COLOR:GetRGB())
        if e.sub and e.sub ~= "" then GameTooltip:AddLine(e.sub, GRAY_FONT_COLOR:GetRGB()) end
        local req = Requirements(e)
        if req ~= "" then GameTooltip:AddLine(req, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true) end
    end
    GameTooltip:Show()
end

local function BuildRow(row)
    row:SetScript("OnEnter", RowTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetSize(298, ROW_H)
    row:SetNormalTexture(TRAINER_TEX)
    row:GetNormalTexture():SetTexCoord(0.00195313, 0.57421875, 0.65820313, 0.75000000)
    row:SetHighlightTexture(TRAINER_TEX, "ADD")
    row:GetHighlightTexture():SetTexCoord(0.00195313, 0.57421875, 0.75390625, 0.84570313)
    local dis = row:CreateTexture(nil, "BACKGROUND")
    dis:SetPoint("TOPLEFT", 2, -2)
    dis:SetPoint("BOTTOMRIGHT", -2, 2)
    dis:SetColorTexture(0.55, 0.55, 0.55, 1)
    dis:SetBlendMode("MOD")
    row.disabledBG = dis
    local icon = row:CreateTexture(nil, "OVERLAY")
    icon:SetSize(36, 36)
    icon:SetPoint("LEFT", 6, 0)
    row.icon = icon
    local name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    name:SetJustifyH("LEFT")
    name:SetHeight(12)
    name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, -1)
    row.name = name
    local sub = row:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Small")
    sub:SetJustifyH("LEFT")
    sub:SetJustifyV("MIDDLE")
    sub:SetSize(240, 30)
    sub:SetPoint("LEFT", name, "LEFT", 0, -19)
    row.subText = sub
    local nameSub = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameSub:SetJustifyH("LEFT")
    nameSub:SetHeight(12)
    nameSub:SetPoint("BOTTOMLEFT", name, "BOTTOMRIGHT", 5, -1)
    row.nameSubText = nameSub
    local money = CreateFrame("Frame", nil, row, "SmallMoneyFrameTemplate")
    money:SetPoint("TOPRIGHT", 5, -7)
    if MoneyFrame_SetType then pcall(MoneyFrame_SetType, money, "STATIC") end
    row.money = money
    row.built = true
end

local function InitRow(row, e)
    if not row.built then BuildRow(row) end
    row.entry = e
    if GameTooltip:IsOwned(row) then RowTooltip(row) end   -- a refresh under the mouse (money, level)
    local level = Level()
    local known = e.type == "used"   -- the rank service you already have
    local available = known or ((e.level or 0) <= level and ReqsMet(e) and SkillMet(e, curRanks))
    row.icon:SetTexture(e.icon)
    row.icon:SetDesaturated(not available)
    row.disabledBG:SetShown(not available)
    -- The name stays gold on rows you can't learn yet: the trainer greys it, then sets it again plain
    -- (Blizzard_TrainerUI.lua:665-681 forever; owner's side-by-side, 2026-11-28).
    row.name:SetText(e.name)
    if e.sub and e.sub ~= "" then
        row.nameSubText:SetText((PARENS_TEMPLATE or "(%s)"):format(e.sub))
    else
        row.nameSubText:SetText("")
    end
    -- Known: "Already known" and no price, as the trainer shows it (:676-678).
    row.subText:SetText(known and (ITEM_SPELL_KNOWN or "Already known") or Requirements(e))
    if not known and e.cost and e.cost > 0 and MoneyFrame_Update then
        row.money:Show()
        pcall(MoneyFrame_Update, row.money, e.cost)
        if SetMoneyFrameColorByFrame then
            local okM, money = pcall(GetMoney)
            pcall(SetMoneyFrameColorByFrame, row.money, (okM and money or 0) >= e.cost and "white" or "red")
        end
    else
        row.money:Hide()
    end
end

local MAX_PROF_TABS = 5   -- WoW Forever: two professions, then First Aid, Fishing and Cooking (all of them, owner)

-- The portrait: your class icon on the class tab, the profession's icon on its tab. SetPortraitToClassIcon leaves
-- the class-circle texture coords on the portrait (Blizzard_SharedXML/PortraitFrame.lua:67-71; the pet tab's black
-- corner, 2026-11-07), so they are reset before any other portrait.
local function SetPortrait(icon)
    if not icon then
        local okC, _, classFile = pcall(UnitClass, "player")
        if okC and classFile and win.SetPortraitToClassIcon then win:SetPortraitToClassIcon(classFile) end
        return
    end
    local tex = win.GetPortrait and win:GetPortrait()
    if tex and tex.SetTexCoord then tex:SetTexCoord(0, 1, 0, 1) end
    if win.SetPortraitToAsset then pcall(win.SetPortraitToAsset, win, icon) end
end

local function RefreshWindow()
    if not (win and win:IsShown()) then return end
    local profs = Professions()
    curRanks = {}
    for _, p in ipairs(profs) do curRanks[p.name] = p.rank end
    local prof
    for _, p in ipairs(profs) do if p.name == curKind then prof = p end end
    if curKind ~= "class" and not prof then curKind = "class" end
    -- Tabs: your class trainer, then each profession you know (owner, 2026-11-28), stacked with no gaps (Lib
    -- CreateSideTabs: first at the window's TOPRIGHT 0,-30, each next 2 below the last). No profession: no tabs,
    -- and no room kept for them (VUI.SetManagedPanelExtraWidth; read by the manager when it places windows).
    if win.tabs then
        local prev
        for i, t in ipairs(win.tabs) do
            local p = i > 1 and profs[i - 1] or nil
            local show = #profs > 0 and (i == 1 or p ~= nil)
            t:SetShown(show)
            if p then
                t.Icon:SetTexture(p.icon)
                t.tooltipText = p.name
            end
            if show and t.ClearAllPoints then
                t:ClearAllPoints()
                if prev then t:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
                else t:SetPoint("TOPLEFT", win, "TOPRIGHT", 0, -30) end
                prev = t
            end
        end
        if win.selectTab then
            local sel = 1
            for i, p in ipairs(profs) do if p.name == curKind then sel = i + 1 end end
            win.selectTab(sel)
        end
    end
    if VUI.SetManagedPanelExtraWidth then
        VUI.SetManagedPanelExtraWidth(WIN_NAME, #profs > 0 and VUI.SIDE_TAB_PANEL_PADDING or nil)
    end
    local cache, shown, step
    if prof then
        local c, _, _, s, st = TrainableProfession(prof.name)
        cache, shown, step = c, s, st
    else
        local c, _, _, s = Trainable()
        cache, shown = c, s
    end
    -- The rank service above the list, the profession trainer's layout (Blizzard_TrainerUI.lua:499-519 forever):
    -- the Inset shrinks to hold it, a second Inset holds the list, 47 + 5 shorter. Without one, the class
    -- trainer's layout.
    local R = PANEL_INSET_RIGHT_OFFSET or -6
    win.ScrollBox:ClearAllPoints()
    if step then
        win.Inset:SetPoint("BOTTOMRIGHT", win, "TOPRIGHT", R, (PANEL_INSET_ATTIC_OFFSET or -60) - ROW_H)
        win.bottomInset:Show()
        win.ScrollBox:SetPoint("TOPLEFT", win.bottomInset, "TOPLEFT", 5, -5)
        win.ScrollBox:SetHeight(LIST_H - ROW_H - 5)
        InitRow(win.stepRow, step)
        win.stepRow:Show()
    else
        win.Inset:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", R, PANEL_INSET_BOTTOM_BUTTON_OFFSET or 26)
        win.bottomInset:Hide()
        win.ScrollBox:SetPoint("TOPLEFT", win.Inset, "TOPLEFT", 5, -5)
        win.ScrollBox:SetHeight(LIST_H)
        win.stepRow:Hide()
    end
    -- Titled with your character's name, not the trainer's: any of the class's trainers teaches this list
    -- (owner, 2026-11-05: naming one of them looked odd). First AND last name: Forever's UnitName returns the
    -- surname as a second value, and Blizzard joins them with NameUtil.FormatUnitNameForDisplay
    -- (Blizzard_FrameXMLUtil/Camelot/NameUtil.lua, forever).
    local okN, me = false, nil
    if NameUtil and NameUtil.FormatUnitNameForDisplay then
        okN, me = pcall(NameUtil.FormatUnitNameForDisplay, "player")
    end
    if not (okN and me) then okN, me = pcall(UnitName, "player") end
    SetPortrait(prof and prof.icon or nil)
    if okN and me and win.SetTitle then win:SetTitle(me) end
    -- A profession's skill bar under the title, as the profession trainer shows it (ClassTrainerStatusBar,
    -- Blizzard_TrainerUI.xml:167-216 / .lua:555-569 forever: "70/150", TRADESKILL_RANK).
    if win.status then
        win.status:SetShown(prof ~= nil)
        if prof then
            win.status:SetMinMaxValues(1, math.max(prof.maxRank, 1))
            win.status:SetValue(prof.rank)
            win.status.rankText:SetFormattedText(TRADESKILL_RANK or "%d/%d", prof.rank, prof.maxRank)
        end
    end
    win.rowList:SetData(shown or {}, true)
    if prof and not cache then
        win.empty:SetText(format("Talk to your %s trainer once to see its list here.", prof.name))
    else
        win.empty:SetText("Nothing left to learn from this trainer.")
    end
    win.empty:SetShown(not shown or #shown == 0)
    if MoneyFrame_Update then
        local okM, money = pcall(GetMoney)
        pcall(MoneyFrame_Update, win.money, okM and money or 0)
    end
end

-- The profession trainer's skill bar, copied from its art (Blizzard_TrainerUI.xml:167-216 forever): 130 x 18 at
-- the window's TOPLEFT 64,-35; GuildFrame end and middle pieces; the skills bar texture, blue at 0.5 over a dark
-- blue background; the rank in GameFontHighlightSmall. Not Blizzard's frame: it lives in a load-on-demand addon.
local function BuildStatusBar()
    local bar = CreateFrame("StatusBar", nil, win)
    bar:SetSize(130, 18)
    bar:SetPoint("TOPLEFT", 64, -35)
    bar:SetStatusBarTexture("Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar")
    bar:SetStatusBarColor(0, 0, 1, 0.5)
    -- The fill in the BACKGROUND layer, under the border pieces (ARTWORK), as Blizzard's drawLayer="BACKGROUND":
    -- left in ARTWORK it drew over the border's rounded ends (owner, 2026-11-28: the blue bled out of the pill).
    -- Sub-level 1 keeps it above the dark background texture in the same layer.
    local fill = bar.GetStatusBarTexture and bar:GetStatusBarTexture()
    if fill and fill.SetDrawLayer then fill:SetDrawLayer("BACKGROUND", 1) end
    local back = bar:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    -- Blizzard's <Color> AND its OnLoad SetVertexColor with the same values: the two multiply, so the unfilled
    -- part is a much darker, fainter blue than the fill (owner: ours read blue all the way across).
    back:SetColorTexture(0, 0, 0.75, 0.5)
    back:SetVertexColor(0, 0, 0.75, 0.5)
    local GUILD = "Interface\\GuildFrame\\GuildFrame"
    local left = bar:CreateTexture(nil, "ARTWORK")
    left:SetTexture(GUILD)
    left:SetWidth(18)
    left:SetPoint("TOPLEFT", -2, 0)
    left:SetPoint("BOTTOMLEFT", -2, 0)
    left:SetTexCoord(0.60742188, 0.62500000, 0.78710938, 0.82226563)
    local right = bar:CreateTexture(nil, "ARTWORK")
    right:SetTexture(GUILD)
    right:SetWidth(18)
    right:SetPoint("TOPRIGHT", 2, 0)
    right:SetPoint("BOTTOMRIGHT", 2, 0)
    right:SetTexCoord(0.60742188, 0.62500000, 0.82617188, 0.86132813)
    local mid = bar:CreateTexture(nil, "ARTWORK")
    mid:SetTexture(GUILD)
    mid:SetPoint("TOPLEFT", left, "TOPRIGHT")
    mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
    mid:SetTexCoord(0.60742188, 0.62500000, 0.74804688, 0.78320313)
    local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("CENTER")
    bar.rankText = text
    bar:Hide()
    win.status = bar
end

local function BuildWindow()
    win = CreateFrame("Frame", WIN_NAME, UIParent, "ButtonFrameTemplate")
    win:SetToplevel(true)
    win:EnableMouse(true)
    win:Hide()
    VUI.PadFooter(win)   -- the controller's Select / Close bar under the window (Lib)
    if win.CloseButton then
        win.CloseButton:SetScript("OnClick", function(self) VUI.CloseManagedPanel(self:GetParent()) end)
    end
    -- The trainer's own portrait needs the trainer present (SetPortraitTexture "npc"); the class icon stands in,
    -- through Blizzard's PortraitFrameMixin:SetPortraitToClassIcon (Blizzard_SharedXML/PortraitFrame.lua:67).
    local okC, _, classFile = pcall(UnitClass, "player")
    if okC and classFile and win.SetPortraitToClassIcon then win:SetPortraitToClassIcon(classFile) end
    if win.SetTitle then win:SetTitle(TRAINER or "Trainer") end

    local moneyBg = win:CreateTexture(nil, "ARTWORK")
    moneyBg:SetTexture("Interface\\MoneyFrame\\UI-MoneyFrame-Border")
    moneyBg:SetSize(148, 34)
    moneyBg:SetPoint("BOTTOMLEFT", 5, -9)
    local money = CreateFrame("Frame", nil, win, "SmallMoneyFrameTemplate")
    money:SetPoint("RIGHT", moneyBg, "RIGHT", 8, 6)
    win.money = money

    BuildStatusBar()
    -- Side tabs (owner, 2026-11-28): your class trainer, then one per profession you know -- all five fit
    -- (owner: assume every player has them all). Lib VUI.CreateSideTabs, as Priority Rotation and Advanced
    -- Options use in Forever; the profession tabs get their icon and name when the window is drawn.
    if VUI.CreateSideTabs then
        local specs = { { icon = ClassIcon(), tooltip = "Class Trainer" } }
        for _ = 1, MAX_PROF_TABS do specs[#specs + 1] = { icon = 134400, tooltip = "" } end   -- 134400: the "?" icon
        local select, tabs = VUI.CreateSideTabs(win, specs, function(i)
            local p = i > 1 and Professions()[i - 1] or nil
            curKind = p and p.name or "class"
            RefreshWindow()
        end)
        win.selectTab, win.tabs = select, tabs
    end

    -- Lib's controller-safe list, not a ScrollBox of ours (landmine 216, audit 2026-12-11 Q3: the controller refuses
    -- to move into a ScrollBox our code built). Same padding as the ScrollBox view had (1 top, 1 bottom, 1 right).
    local bar = CreateFrame("EventFrame", nil, win, "MinimalScrollBar")
    local rowList = VUI.CreateScrollList(win, bar, { extent = ROW_H, init = InitRow,
        pad = { top = 1, bottom = 1, left = 0, right = 1 } })
    local box = rowList.scroll
    box:SetSize(LIST_W, LIST_H)
    box:SetPoint("TOPLEFT", win.Inset or win, "TOPLEFT", 5, -5)
    win.ScrollBox, win.rowList, win.ScrollBar = box, rowList, bar
    -- The profession trainer's rank row and the second Inset under it (Blizzard_TrainerUI.xml:265-270, :283-288
    -- forever: skillStepButton 316 x 40 at the Inset's TOPLEFT 6,-5; bottomInset InsetFrameTemplate, BOTTOMRIGHT
    -- -6,26, TOPLEFT 3 under the Inset, at the window's own level). Shown by RefreshWindow on a profession tab.
    local bottom = CreateFrame("Frame", nil, win, "InsetFrameTemplate")
    bottom:SetFrameLevel(win:GetFrameLevel())
    bottom:SetPoint("BOTTOMRIGHT", -6, 26)
    bottom:SetPoint("TOPLEFT", win.Inset or win, "BOTTOMLEFT", 0, -3)
    bottom:Hide()
    win.bottomInset = bottom
    local stepRow = CreateFrame("Button", nil, win)
    BuildRow(stepRow)
    stepRow:SetSize(316, 40)
    stepRow:SetPoint("TOPLEFT", win.Inset or win, "TOPLEFT", 6, -5)
    stepRow:Hide()
    win.stepRow = stepRow
    bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 5, -2)
    bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 5, -2)

    local bg = win:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(TRAINER_TEX)
    bg:SetTexCoord(0.00195313, 0.58593750, 0.00195313, 0.65429688)
    bg:SetPoint("TOPLEFT", box, "TOPLEFT", -3, 4)
    bg:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 3, -4)


    local empty = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    empty:SetPoint("CENTER", box, "CENTER")
    empty:SetWidth(LIST_W - 40)
    empty:SetText("Nothing left to learn from this trainer.")
    win.empty = empty

    win:SetScript("OnShow", function()
        RefreshWindow()
        -- The right stick scrolls the list while the window has the controller (Lib VUI.PadScrollFrame).
        if VUI.PadScrollFrame then VUI.PadScrollFrame(win, win.ScrollBox, win.ScrollBar) end
    end)
    -- The class trainer window's own sound (Blizzard_TrainerUI.lua:239/:273), after SetScript.
    if VUI.AddWindowSounds and SOUNDKIT then
        VUI.AddWindowSounds(win, SOUNDKIT.IG_CHARACTER_INFO_OPEN, SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
    end
    win:RegisterEvent("PLAYER_MONEY")
    win:RegisterEvent("PLAYER_LEVEL_UP")
    win:SetScript("OnEvent", function() C_Timer.After(0, RefreshWindow) end)
    -- Built: an optional module can restyle it (Lib VUI.AnnounceFrame).
    if VUI.AnnounceFrame then VUI.AnnounceFrame("QualityOfLife.TrainerWindow", win) end
end

local function ToggleWindow()
    if not win then BuildWindow() end
    if win:IsShown() then VUI.CloseManagedPanel(win) else VUI.OpenManagedPanel(win) end
end
VUI.QoL_TrainerWindowToggle = ToggleWindow

-- ── The minimap button ───────────────────────────────────────
local SIZE_W, SIZE_H, ICON, GAP = 23, 22, 11.5, 2
local TRACK_GAP = 1   -- owner, in game: the trainer button's gap under tracking; the AddOn compartment follows it
local button, watcher, anchoredTo
local release   -- after the click that ends a pulse: { leftAt, fading } until it has faded with the row (Follow)
local RELEASE_GRACE, RELEASE_FADE = 0.15, 0.5   -- Lib's HOVER_LEAVE_GRACE and HOVER_FADE_OUT (Lib.lua:259-261)
local enabled, active, pendingLevel = false, false, nil
local hasNow = false   -- something on the saved list is learnable at your level

local function Shown(f) return f and f.IsShown and f:IsShown() end

-- The AddOn compartment under the calendar gets the trainer button's gap (owner, 2026-11-06: the space under the
-- calendar looked narrower than the space under tracking). Blizzard hangs it 1 unit INTO the calendar
-- (Camelot/Minimap.lua SetHeaderUnderneath: TOP to GameTimeFrame BOTTOM, 0, 1; BOTTOM to TOP, 0, -1 with the header
-- underneath); the trainer button sits TRACK_GAP clear of tracking. Both pairs are the same art: tracking and
-- calendar atlases share one rect and alpha box, and both lower buttons are ui-hud-minimap-addon-indicator
-- (atlas 3945, wowf), so equal frame gaps are equal visible gaps. Only y is changed, and only when it differs.
local function AlignCompartment(restore)
    local comp, cal = _G.AddonCompartmentFrame, _G.GameTimeFrame
    if not (comp and cal and comp.GetPoint and comp.GetNumPoints and comp:GetNumPoints() == 1) then return end
    local point, rel, relPoint, x, y = comp:GetPoint(1)
    if rel ~= cal or type(point) ~= "string" or type(y) ~= "number" then return end
    local below = point:find("TOP") ~= nil         -- hung under the calendar (header on top)
    local want
    if restore then want = below and 1 or -1 else want = below and -TRACK_GAP or TRACK_GAP end
    if math.abs(y - want) > 0.01 then
        comp:ClearAllPoints()
        comp:SetPoint(point, cal, relPoint, x, want)
    end
end
VUI.QoL_AlignCompartment = AlignCompartment   -- for qol_trainer_test

local function Follow()
    AlignCompartment(false)
    local cluster = _G.MinimapCluster
    local ind = cluster and cluster.IndicatorFrame
    if not (button and ind and active and ind:IsVisible()) then
        if button and button:IsShown() then button:Hide() end
        return
    end
    local point, target, rel, y = "TOP", ind, "TOP", 0
    local track = cluster.Tracking and cluster.Tracking.Button
    if track and track:IsVisible() then
        -- Under the tracking button, left of the mail icon (owner, 2026-11-05: Forever's mail icon is much larger
        -- and the button looked odd hung beneath it). Header Underneath (Edit Mode) puts the zone text below the
        -- map and the indicator ABOVE it (Camelot/Minimap.lua SetHeaderUnderneath: IndicatorFrame BOTTOMLEFT to
        -- ZoneTextButton TOPLEFT), so the button goes above the tracking button there.
        if ind:GetPoint(1) == "BOTTOMLEFT" then
            point, target, rel, y = "BOTTOM", track, "TOP", TRACK_GAP
        else
            point, target, rel, y = "TOP", track, "BOTTOM", -TRACK_GAP
        end
    elseif Shown(ind.MailFrame) then
        target, rel, y = ind.MailFrame, "BOTTOM", -GAP
    end
    local key = tostring(target) .. point .. rel
    if key ~= anchoredTo then
        button:ClearAllPoints()
        button:SetPoint(point, target, rel, 0, y)
        anchoredTo = key
    end
    -- A child of the minimap's container (Lib VUI.MinimapButtonParent): scale and alpha relative to it, so the row's
    -- look is matched without counting the parent's twice.
    local scale, rowAlpha = VUI.RelativeScaleAlpha(ind, button:GetParent() or VUI.MinimapButtonParent())
    if scale > 0 and math.abs(button:GetScale() - scale) > 0.001 then button:SetScale(scale) end
    -- The alerts row's alpha, so Interface's Fade Minimap Alerts fades it too -- except while it pulses (owner,
    -- 2026-11-28): faded, the pulse would be missed; a click ends the pulse and it fades with the row again.
    -- RELEASE after that click (owner: it vanished at once, jarring): it stays while the mouse is on it, then
    -- waits the Fade Delay and fades out the way every hover fade does -- Lib's hover fader: the larger of its
    -- 0.15 s leave grace and Fade Delay (VUI.GetFadeDelay), then VUI.SmoothFade over 0.5 s (Lib.lua:258-261,
    -- :521-529). Then it follows the row directly again.
    local pulsing = button.Glow and button.Glow:IsShown()
    -- Back to full while a release fade may still be running: SetAlpha alone does not stop VUI.SmoothFade, the fade
    -- would finish at its old target (landmine 211, audit 2026-12-11 Q15); the zero-length fade to 1 cancels it.
    local function Full()
        if button:GetAlpha() ~= 1 then button:SetAlpha(1) end
        if VUI.SmoothFade then VUI.SmoothFade(button, 0, 1) end
    end
    if pulsing then
        release = nil
        Full()
    elseif release then
        if button:IsMouseOver() then
            if release.fading then Full() end
            release.leftAt, release.fading = nil, nil
            if button:GetAlpha() ~= 1 then button:SetAlpha(1) end
        else
            local now = GetTime()
            release.leftAt = release.leftAt or now
            local delay = math.max(RELEASE_GRACE, VUI.GetFadeDelay and VUI.GetFadeDelay() or 0)
            if now - release.leftAt >= delay then
                if not release.fading then
                    release.fading = true
                    if VUI.SmoothFade then VUI.SmoothFade(button, RELEASE_FADE, rowAlpha) end
                end
                if not VUI.SmoothFade or math.abs(button:GetAlpha() - rowAlpha) < 0.01 then release = nil end
            end
        end
    elseif button:GetAlpha() ~= rowAlpha then
        button:SetAlpha(rowAlpha)
    end
    if not button:IsShown() then button:Show() end
end

-- ── The pulse (owner, 2026-11-28: the icon is small and easy to miss) ──
-- Blizzard's own on the calendar button beside ours, for a new calendar invite (Blizzard_Minimap
-- Camelot/GameTimeFrameTemplate.xml:23-28, Mainline/GameTime.lua:7, :117-129 and :136-145, both loaded in WoW
-- Forever): Interface\Calendar\EventNotificationGlow, 48 x 48 in ADD, 2 above the centre, its alpha
-- max(0, 0.5 + 0.5 * cos(2pi * t * 0.5)) -- in and out once every 2 s -- until the button is clicked. Here it
-- pulses while a trainer has something you have not been shown yet; a click shows it to you. What you have been
-- shown is kept per character (account trainerSeen["Realm-Name"], like trainerCache), so a /reload with the same
-- skills waiting does not pulse again; something new does.
local PULSE_SEC = 1.0 / (2.0 * 1.0)   -- Blizzard's INVITE_PULSE_SEC
local pulseTimer = 0

local function ReadyKeys(ready)
    local keys = {}
    for _, t in ipairs(ready) do
        for _, e in ipairs(t.now) do
            keys[#keys + 1] = t.kind .. "\1" .. tostring(e.name) .. "\1" .. tostring(e.sub or "")
        end
    end
    return keys
end

local function Unseen(ready)
    local db = DB()
    if type(db) ~= "table" then return false end
    local seen = db.trainerSeen and db.trainerSeen[CharKey()] or {}
    for _, k in ipairs(ReadyKeys(ready)) do if not seen[k] then return true end end
    return false
end

local function MarkSeen()
    local db = DB()
    if type(db) ~= "table" then return end
    local seen = {}
    for _, k in ipairs(ReadyKeys(ReadyTrainers())) do seen[k] = true end
    db.trainerSeen = db.trainerSeen or {}
    db.trainerSeen[CharKey()] = seen
end

local function PulseUpdate(_, elapsed)
    local index = 2 * math.pi * pulseTimer * PULSE_SEC
    if index >= 2 * math.pi then pulseTimer = 0 else pulseTimer = pulseTimer + (elapsed or 0) end
    if button and button.Glow then button.Glow:SetAlpha(math.max(0, 0.5 + 0.5 * math.cos(index))) end
end

local function SetPulse(on)
    if not (button and button.Glow) then return end
    if on == (button.Glow:IsShown() == true) then return end
    button.Glow:SetShown(on)
    if on then
        pulseTimer = 0
        button:SetScript("OnUpdate", PulseUpdate)
    else
        button:SetScript("OnUpdate", nil)
    end
end

-- Shown when something is learnable now; with Always Show Trainer Button (owner, 2026-11-05) also when nothing
-- is, the class icon then dimmed (desaturated, at 50%) so it reads at a glance that nothing is ready, as
-- Blizzard greys a button with nothing to act on. The icon is the first ready trainer's, in tab order (owner,
-- 2026-11-28): your class first, then your professions; nothing ready, your class.
local function Refresh()
    local ready = ReadyTrainers()
    local db = DB()
    local always = type(db) == "table" and db.trainerButtonAlways == true
    hasNow = #ready > 0
    active = enabled and (hasNow or always)
    if button and button.Icon then
        button.Icon:SetTexture(ready[1] and ready[1].icon or ClassIcon())
        button.Icon:SetDesaturated(not hasNow)
        button.Icon:SetAlpha(hasNow and 1 or 0.5)
    end
    SetPulse(active and hasNow and Unseen(ready))
    Follow()
end
VUI.QoL_TrainerButtonRefresh = Refresh

local function SetAdd(a) if button then button.AddTexture:SetAlpha(a) end end

local function SkillName(e) return (e.sub and e.sub ~= "") and format("%s (%s)", e.name, e.sub) or e.name end

-- The tooltip. Learnable now: those skills, in tooltip green (owner's colours) -- for every ready trainer, in
-- tab order, each under its name in gold once a profession is among them (owner, 2026-11-28: class, then First
-- Aid, then Cooking). Nothing yet: the class trainer's next level's skills, greyed. No saved list: how to get one.
local function ShowTip(self)
    local cache, _, later = Trainable()
    local ready = ReadyTrainers()
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    local gold, white = NORMAL_FONT_COLOR, HIGHLIGHT_FONT_COLOR
    if #ready > 0 then
        GameTooltip_SetTitle(GameTooltip, #ready > 1 and "New Skills at Your Trainers" or "New Skills at Your Trainer")
        local named = #ready > 1 or ready[1].kind ~= "class"
        for i, t in ipairs(ready) do
            if named then
                if i > 1 then GameTooltip:AddLine(" ") end
                GameTooltip:AddLine(t.name, gold:GetRGB())
            end
            for _, e in ipairs(t.now) do
                -- Skills in tooltip green (GREEN_FONT_COLOR, the green of Blizzard's tooltip instruction lines).
                GameTooltip:AddLine(SkillName(e), GREEN_FONT_COLOR:GetRGB())
            end
        end
    elseif not cache then
        GameTooltip_SetTitle(GameTooltip, "No Trainer List Yet")
        GameTooltip:AddLine("Talk to your class trainer once to see your skills here.", white.r, white.g, white.b, true)
    else
        -- Only the next level's skills, in the trainer's order, in Blizzard's grey for "not ready yet", with
        -- that level beside each (owner, 2026-11-06: no later levels, no "and N more").
        GameTooltip_SetTitle(GameTooltip, "No New Skills Yet")
        local nextLevel
        for _, e in ipairs(later or {}) do
            if e.level and (not nextLevel or e.level < nextLevel) then nextLevel = e.level end
        end
        local grey = GRAY_FONT_COLOR
        local r, g, b = 0.5, 0.5, 0.5   -- GRAY_FONT_COLOR's value, if the client's colour table lacks it
        if grey then r, g, b = grey:GetRGB() end
        for _, e in ipairs(later or {}) do
            if e.level == nextLevel then
                GameTooltip:AddDoubleLine(SkillName(e), format("Level %d", e.level), r, g, b, r, g, b)
            end
        end
    end
    -- The click line in gold, matching Blizzard's Tracking tooltip instruction above it (owner).
    GameTooltip:AddLine("Click to see the trainer's list.", gold:GetRGB())
    GameTooltip:Show()
end

local function Build()
    -- Inside the minimap's frames, so the minimap's Edit Mode box covers it like Blizzard's buttons (owner-measured
    -- 2026-12-13; Lib VUI.MinimapButtonParent). Its strata and level come from that parent.
    button = CreateFrame("Button", "VUIQoLTrainerButton", VUI.MinimapButtonParent())
    button:SetSize(SIZE_W, SIZE_H)
    local frameTex = button:CreateTexture(nil, "ARTWORK")
    frameTex:SetAtlas("ui-hud-minimap-addon-indicator", true)
    frameTex:SetPoint("CENTER")
    local icon = button:CreateTexture(nil, "OVERLAY")
    icon:SetTexture(ClassIcon())
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetSize(ICON, ICON)
    icon:SetPoint("CENTER", 0, 1)
    button.Icon = icon
    local add = button:CreateTexture(nil, "OVERLAY", nil, 1)
    add:SetAtlas("ui-hud-minimap-addon-indicator", true)
    add:SetPoint("CENTER")
    add:SetBlendMode("ADD")
    add:SetAlpha(0)
    button.AddTexture = add
    -- The calendar invite's glow (GameTimeFrameTemplate.xml:23-28 forever): ARTWORK, ADD, 0,2; listed before the
    -- button's ring there, so under it here too. SIZED TO OUR RING, not copied: Blizzard's 48 x 48 sits on the
    -- calendar's ring, and ours is smaller (owner, side by side, 2026-11-28: ours looked too big). MEASURED (atlas
    -- 3945, wowf 1.60.1.71139, alpha > 64 inside each -2x rect): calendar ring 42 x 41 at 2x = 21 x 20.5,
    -- addon-indicator ring 35 x 34 = 17.5 x 17 -- ours is 0.83 of it, so 48 x 0.83 = 40.
    local glow = button:CreateTexture(nil, "ARTWORK", nil, -1)
    glow:SetTexture("Interface\\Calendar\\EventNotificationGlow")
    glow:SetBlendMode("ADD")
    glow:SetSize(40, 40)
    -- Centred on the class icon (CENTER 0,1), not at the calendar's 0,2 (owner, 2026-11-28: sat high). MEASURED: the
    -- glow file (FileDataID 235437, 64 x 64 DXT1) is centred to under a pixel (brightness centroid 31.5, 32.5), and
    -- our ring's visible centre is 0.5 above the frame's, so the icon's 0,1 is the whole-pixel centre of both.
    glow:SetPoint("CENTER", 0, 1)
    glow:Hide()
    button.Glow = glow
    button:Hide()
    -- Opens on the tab of the trainer the icon shows (the first ready one), else your class trainer's. The click
    -- shows you what is waiting, so the pulse stops (as the calendar's does, GameTime.lua:136-145).
    button:SetScript("OnClick", function()
        if not (win and win:IsShown()) then
            local ready = ReadyTrainers()
            curKind = ready[1] and ready[1].kind or "class"
        end
        MarkSeen()
        if button.Glow and button.Glow:IsShown() then release = {} end
        SetPulse(false)
        ToggleWindow()
    end)
    button:SetScript("OnMouseDown", function() SetAdd(0.2) end)
    button:SetScript("OnMouseUp", function(self) SetAdd(self:IsMouseOver() and 0.1 or 0) end)
    button:SetScript("OnEnter", function(self)
        SetAdd(0.1)
        ShowTip(self)
    end)
    button:SetScript("OnLeave", function(self)
        SetAdd(0)
        if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
    end)

    watcher = CreateFrame("Frame")
    watcher:SetScript("OnUpdate", Follow)
end

function VUI.QoL_TrainerButtonSet(on)
    enabled = on and true or false
    if on and not button then Build() end
    if watcher then watcher:SetShown(enabled) end
    if not enabled then AlignCompartment(true) end   -- Blizzard's own gap back with the button off
    Refresh()
end

-- ── Events ───────────────────────────────────────────────────
local f = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED", "PLAYER_LEVEL_UP",
                     "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD", "SKILL_LINES_CHANGED" }) do
    pcall(f.RegisterEvent, f, e)
end
f:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        local db = DB()
        if type(db) == "table" and db.trainerButton ~= false then VUI.QoL_TrainerButtonSet(true) end
        return
    end
    if event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then Capture() end
    if event == "PLAYER_LEVEL_UP" then
        -- UnitLevel can still read the old level during the event; read again a moment later.
        if not pendingLevel then
            pendingLevel = true
            C_Timer.After(1, function() pendingLevel = nil; Refresh(); RefreshWindow() end)
        end
    end
    Refresh()
    RefreshWindow()
end)

-- ── Trainer and AddOns in the controller's Main Menu radial (owner's request R2, 2026-12-14; WoW Forever) ──
-- WHAT THE PLAYER DOES IS BLIZZARD'S: on the radial's right page (Clock, Calendar, PvP) two of the empty slots show
-- "Trainer" and "AddOns"; push the stick to one and release, the wheel closes and the window opens, exactly as the
-- page's own entries (owner: no extra press, nothing a player would not expect).
-- WHAT IS UNDERNEATH IS OURS, AND NOTHING OF OURS IS IN BLIZZARD'S RADIAL. The radial has no AddOn API. Putting our
-- entries in its page table worked but broke the controller (owner-measured, landmine 225): the radial then closed
-- itself as our code, its binding cleanup left our taint in the controller's binding stack, and the next window close
-- gave the "blocked from an action only available to the Blizzard UI" popup (Blizzard_Gamepad GamepadRadial.lua
-- :1014-1015 -> OnHide :567-583 -> InputBindingManager.lua:173-191 -> MainActionBarFrame.lua:369-373). So:
--   * The slots stay empty in Blizzard's table. Blizzard still highlights an empty slot (BeginSelection :953-979,
--     greyed because it is empty :971) and a release there does nothing (Trigger returns false :1083-1085, the wheel
--     stays open :1014). Our own frame draws the icon, label and a full-colour highlight on top, placed with Blizzard's
--     own numbers (segment centres GamepadRadial.xml Segment6/7; icon offset :1127-1136; label offset :1138-1153;
--     highlight :1117-1125; icon size :110-133). It only reads Blizzard's state.
--   * The pick: a post-hook on the slot's Trigger, which Blizzard calls only on a release in the dead zone (:1011-1014;
--     cancelling never calls it, :991-994). The hook does nothing but schedule our step for the next frame.
--   * The close: Blizzard's own secure-handler path, not our code. A SecureHandlerBaseTemplate frame of ours runs a
--     snippet in Blizzard's restricted environment (SecureHandlers.lua:680-699 -> :430-458 -> RestrictedExecution.lua
--     :444-482, secure or not at all) that hides the radial through its frame handle, allowed for an unprotected frame
--     out of combat (RestrictedFrames.lua:79-85, :402-408). The radial's OnHide then runs as Blizzard's code.
--   * Then our window opens from our own code, as `/qol trainer` does (owner-measured clean). AddOns opens Lib's
--     controller pick list (Blizzard's menu look) by the minimap's AddOns button with the same entries Blizzard's menu
--     has (a copy of AddonCompartmentFrame.registeredAddons, AddonCompartment.lua:102-150), each running the
--     AddOn's own function. Blizzard's own menu cannot be opened from our code under the controller (landmine 217).
--   * In combat both look greyed, like a Blizzard entry that cannot be used, and say why (the secure close and our
--     windows are out-of-combat only).
-- UNMEASURED until the owner's test: that the restricted-environment close leaves the controller clean.
local RADIAL_PAGE, SLOT_TRAINER, SLOT_ADDONS = 3, 6, 7
local radialUI   -- our overlay
local addonsAnchor   -- where the AddOns list opens while the minimap is hidden (OpenAddOnsList)
local closer     -- the secure-handler frame that closes the radial

local function CompartmentEntries()
    local acf = _G.AddonCompartmentFrame
    local list = {}
    for _, e in ipairs(type(acf) == "table" and type(acf.registeredAddons) == "table" and acf.registeredAddons or {}) do
        list[#list + 1] = e   -- a copy of the list: Blizzard's own table is never written or sorted here
    end
    local strip = _G.C_StringUtil and _G.C_StringUtil.StripHyperlinks or function(s) return s end
    local cmp = _G.strcmputf8i or function(a, b) return a < b and -1 or (a > b and 1 or 0) end
    table.sort(list, function(a, b)   -- Blizzard's own order (AddonCompartment.lua:5-7)
        return cmp(strip(tostring(a.text or "")), strip(tostring(b.text or ""))) < 0
    end)
    return list
end

local function OpenAddOnsList()
    local acf = _G.AddonCompartmentFrame
    local entries = CompartmentEntries()
    if not (acf and #entries > 0 and VUI.OpenPickList) then return end
    local items = {}
    for _, e in ipairs(entries) do
        items[#items + 1] = { label = e.text, button = true, pick = function()
            if type(e.func) == "function" then pcall(e.func, e, { buttonName = "LeftButton" }) end
        end }
    end
    -- The AFK screen hides the minimap (QualityOfLife.lua AFK_Enter: MinimapCluster:Hide()), and the list closes when
    -- its anchor isn't visible (SettingsCoverDropdown.lua pick list OnUpdate), so it shut at once (owner-measured
    -- 2026-12-14, audit Q14). Then it opens at the same place on screen, from a plain frame of ours over that spot.
    local anchor = acf
    if not acf:IsVisible() then
        addonsAnchor = addonsAnchor or CreateFrame("Frame", nil, UIParent)
        addonsAnchor:ClearAllPoints()
        local l, b, w, h = acf:GetRect()
        local k = (acf:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
        if l and b then
            addonsAnchor:SetSize((w or 1) * k, (h or 1) * k)
            addonsAnchor:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l * k, b * k)
        else
            addonsAnchor:SetSize(1, 1)
            addonsAnchor:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -220)
        end
        addonsAnchor:Show()
        anchor = addonsAnchor
    end
    VUI.OpenPickList(anchor, items, nil, 18 * (VUI.PICK_LIST_ROW_H or 20))
end

local function OpenTrainer()
    local onClick = button and button:GetScript("OnClick")
    if onClick then onClick(button) else ToggleWindow() end
end

local function SlotUsable(slot)
    if InCombatLockdown() then return false end
    if slot == SLOT_ADDONS then return #CompartmentEntries() > 0 end
    return true
end

local function Act(slot)
    if InCombatLockdown() or not closer then return end
    local okC = pcall(closer.Execute, closer,
        [[ local r = self:GetFrameRef("radial") if r and r:IsShown() then r:Hide(true) end ]])
    if not okC then return end
    if slot == SLOT_TRAINER then OpenTrainer() else OpenAddOnsList() end
end

local function BuildRadialUI(radial)
    local ui = CreateFrame("Frame", nil, UIParent)
    if VUI.AfkRevealFrames then table.insert(VUI.AfkRevealFrames, ui) end   -- shown on the AFK screen (audit Q14)
    ui:SetFrameStrata("DIALOG")
    ui:EnableMouse(false)
    ui:Hide()
    ui.slots = {}
    local hl = ui:CreateTexture(nil, "OVERLAY", nil, -2)
    hl:SetAtlas("gamepad-radial-menu-selected", true)
    hl:Hide()
    ui.highlight = hl
    for _, slot in ipairs({ SLOT_TRAINER, SLOT_ADDONS }) do
        local seg = radial.SegmentList and radial.SegmentList[slot]
        local s = { slot = slot, seg = seg }
        s.disabled = ui:CreateTexture(nil, "OVERLAY", nil, -1)
        s.disabled:SetAtlas("gamepad-radial-menu-disabled", true)
        s.icon = ui:CreateTexture(nil, "OVERLAY")
        s.label = ui:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        s.label:SetSize(80, 40)
        s.label:SetJustifyH("CENTER"); s.label:SetJustifyV("MIDDLE"); s.label:SetWordWrap(true)
        local kind
        if slot == SLOT_TRAINER then
            kind = "texture"
            s.icon:SetTexture(ClassIcon())
            s.icon:SetSize(38, 38)
            s.label:SetText(_G.TRAINER or "Trainer")
        else
            kind = "string"
            s.icon:SetAtlas("ui-hud-minimap-addon-indicator", true)
            s.count = ui:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            s.count:SetPoint("CENTER", s.icon, "CENTER", 0, 0)
            s.label:SetText(_G.ADDONS or "AddOns")
        end
        -- Blizzard's own placement for this slot (GamepadRadial.lua:1117-1153), relative to the wheel's background.
        local deg = (slot - 1) * 45
        local dist = kind == "string" and 50 or 20
        local cx, cy = 150 * math.cos(math.rad(deg)), 150 * math.sin(math.rad(deg))   -- Segment6/7 centres (xml)
        local ix, iy = -dist * math.cos(math.rad(deg)), -dist * math.sin(math.rad(deg))
        s.icon:SetPoint("CENTER", radial.Background, "CENTER", cx + ix, cy + iy)
        local lx, ly = (slot == SLOT_TRAINER) and -30 or 0, (slot == SLOT_TRAINER) and -45 or -60
        s.label:SetPoint("CENTER", s.icon, "CENTER", lx, ly)
        s.disabled:SetPoint("CENTER", radial.Background, "CENTER", cx, cy)
        s.disabled:SetRotation(math.rad(deg - 270))
        s.hx, s.hy, s.hrot = cx, cy, math.rad(deg - 270)
        ui.slots[slot] = s
    end
    return ui
end

local function SlotFree(radial, slot)
    local pages = radial.mainMenuPages
    local page = type(pages) == "table" and pages[RADIAL_PAGE]
    local seg = radial.SegmentList and radial.SegmentList[slot]
    return type(page) == "table" and type(page.buttons) == "table" and page.buttons[slot] == nil
        and seg ~= nil and seg.handler == nil
end

local function SyncRadialUI()
    local radial = _G.GamepadRadial
    if not (radialUI and radial) then return end
    local onPage = radial:IsShown() and radial.currentMainMenuPageIndex == RADIAL_PAGE
    if not onPage then radialUI:Hide(); return end
    radialUI:SetScale((radial:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1))
    radialUI:SetFrameLevel((radial:GetFrameLevel() or 0) + 20)
    local any = false
    for slot, s in pairs(radialUI.slots) do
        local free = SlotFree(radial, slot)
        local usable = free and SlotUsable(slot)
        for _, r in ipairs({ s.icon, s.label, s.disabled, s.count }) do r:SetShown(free) end
        if free then
            any = true
            s.disabled:SetShown(not usable)
            s.icon:SetDesaturated(not usable)
            s.label:SetTextColor(((usable and NORMAL_FONT_COLOR) or DISABLED_FONT_COLOR):GetRGB())
            if s.count then s.count:SetText(#CompartmentEntries()) end
        end
    end
    -- Our full-colour highlight over Blizzard's greyed one, on a usable slot of ours only.
    local idx = radial.currentIndex
    local s = radialUI.slots[idx]
    if s and SlotFree(radial, idx) and SlotUsable(idx) then
        radialUI.highlight:ClearAllPoints()
        radialUI.highlight:SetPoint("CENTER", radial.Background, "CENTER", s.hx, s.hy)
        radialUI.highlight:SetRotation(s.hrot)
        radialUI.highlight:Show()
    else
        radialUI.highlight:Hide()
    end
    radialUI:SetShown(any)
end

local function OnSlotTrigger(seg)
    local radial = _G.GamepadRadial
    if not radial or radial.currentMainMenuPageIndex ~= RADIAL_PAGE then return end
    local slot = seg and seg.GetID and seg:GetID()
    if not (slot == SLOT_TRAINER or slot == SLOT_ADDONS) or not SlotFree(radial, slot) then return end
    if InCombatLockdown() then
        -- As a Blizzard entry that cannot be used now (BasicSegmentHandler:Trigger, GamepadRadial.lua:51-72).
        local err = _G.UIErrorsFrame
        if err then err:AddMessage(_G.ERR_NOT_IN_COMBAT or "Not in combat.", 1, 0.1, 0.1, 1) end
        return
    end
    if slot == SLOT_ADDONS and #CompartmentEntries() == 0 then return end
    C_Timer.After(0, function() Act(slot) end)
end

local function SetupControllerRadial()
    local radial = _G.GamepadRadial
    if not (VUI.IS_FOREVER and VUI.GamepadUIOn and VUI.GamepadUIOn()) then return end
    if type(radial) ~= "table" or not radial.Background or type(radial.SegmentList) ~= "table" then return end
    if InCombatLockdown() then return end
    local okT, c = pcall(CreateFrame, "Frame", nil, UIParent, "SecureHandlerBaseTemplate")
    if not (okT and c and c.SetFrameRef and c.Execute) then return end
    if not pcall(c.SetFrameRef, c, "radial", radial) then return end
    closer = c
    radialUI = BuildRadialUI(radial)
    for _, slot in ipairs({ SLOT_TRAINER, SLOT_ADDONS }) do
        local seg = radial.SegmentList[slot]
        if seg and seg.Trigger then hooksecurefunc(seg, "Trigger", OnSlotTrigger) end
    end
    for _, m in ipairs({ "ActivateRadial", "BeginSelection", "EndSelection" }) do
        if type(radial[m]) == "function" then hooksecurefunc(radial, m, SyncRadialUI) end
    end
    local reg = _G.EventRegistry
    if reg and reg.RegisterCallback then
        reg:RegisterCallback("Gamepad.ShowMainMenu", SyncRadialUI, radialUI)
        reg:RegisterCallback("Gamepad.HideMainMenu", function() radialUI:Hide() end, radialUI)
    end
end
VUI.QoL_RadialForTest = function() return radialUI, closer, OnSlotTrigger, SyncRadialUI end   -- for qol_trainer_test
local radialSetup = CreateFrame("Frame")
radialSetup:RegisterEvent("PLAYER_LOGIN")
radialSetup:SetScript("OnEvent", function() pcall(SetupControllerRadial) end)
