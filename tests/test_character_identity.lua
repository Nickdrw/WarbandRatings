-- luacheck: globals WarbandRatingsDB WarbandRatingsCharacterDB UnitGUID UnitName
-- luacheck: globals GetNormalizedRealmName time

local currentName, currentGUID = "Oldname", "Player-1-00000001"
UnitName = function() return currentName end
UnitGUID = function() return currentGUID end
GetNormalizedRealmName = function() return "Realm" end
time = function() return 2200 end

local ns = {
    Utils = {
        CharKey = function(name, realm) return name .. "-" .. realm end,
        IsEmptyRating = function(value) return not value or value == 0 end,
        FormatNumber = tostring,
    },
    Season = {
        GetCrests = function() return {} end,
        GetContentSeasonKey = function() return "pvp-42" end,
        GetSeasonInfo = function(key) return { key = key } end,
    },
}
assert(loadfile("Database.lua"))("WarbandRatings", ns)
assert(loadfile("History.lua"))("WarbandRatings", ns)
local Database = ns.Database

local function Character(seasonKey, name, guid)
    local key = name .. "-Realm"
    return {
        name = name, realm = "Realm", guid = guid, seasonKey = seasonKey,
        currentSpecID = 71,
        ratings = { arena2v2 = 1600 },
        pvpStats = { arena2v2 = { seasonPlayed = 10, ownerCharacterKey = key } },
        specRatings = { [71] = { soloShuffle = 1700 }, [72] = { soloShuffle = 1500 } },
        specPVPStats = {
            [71] = { soloShuffle = { seasonPlayed = 5, ownerCharacterKey = key, ownerSpecID = 71 } },
            [72] = { soloShuffle = { seasonPlayed = 3, ownerCharacterKey = key, ownerSpecID = 72 } },
        },
        lastMMR = { arena2v2 = 1650 },
        specLastMMR = { [72] = { soloShuffle = 1550 } },
        series = {
            global = { arena2v2 = { points = { { 2000, 1600, 1650 } } } },
            specs = { [71] = { soloShuffle = { summary = { peakRating = 1700 } } } },
        },
        titleProgress = { legend = { quantity = 12 } },
        itemCounts = { [253307] = 4 },
    }
end

local live = Character("pvp-42", "Oldname")
local archived = Character("pvp-41", "Oldname")
local other = Character("pvp-42", "Other", "Player-1-00000002")
local lastSession = { startTime = 1000, endTime = 2000 }
WarbandRatingsDB = {
    schemaVersion = 2,
    seasons = {
        ["pvp-42"] = { seasonKey = "pvp-42", characters = { ["Oldname-Realm"] = live, ["Other-Realm"] = other } },
        ["pvp-41"] = { seasonKey = "pvp-41", archived = true, characters = { ["Oldname-Realm"] = archived } },
    },
    history = { lastSessions = { ["Oldname-Realm"] = lastSession } },
}
WarbandRatingsCharacterDB = nil

-- Upgrading backfills identity into existing records without changing their data.
Database.Init()
assert(live.guid == currentGUID and archived.guid == currentGUID,
    "login must stamp the GUID on current and archived records with the current name")
local liveSeries, archivedSeries = live.series, archived.series
currentName = "Newname"
Database.Init()
for seasonKey, character in pairs({ ["pvp-42"] = live, ["pvp-41"] = archived }) do
    local characters = Database.GetSeasonCharacters(seasonKey)
    assert(characters["Oldname-Realm"] == nil and characters["Newname-Realm"] == character,
        "a rename must move the original record in every season")
    assert(character.name == "Newname" and character.realm == "Realm" and character.guid == currentGUID)
    assert(character.ratings.arena2v2 == 1600 and character.specRatings[72].soloShuffle == 1500,
        "a rename must preserve global ratings and inactive specializations")
    assert(character.lastMMR.arena2v2 == 1650 and character.specLastMMR[72].soloShuffle == 1550)
    assert(character.titleProgress.legend.quantity == 12 and character.itemCounts[253307] == 4)
    assert(ns.History.IsPVPStatsTrusted(character.pvpStats.arena2v2, "Newname-Realm"),
        "renamed global statistics must keep their ownership")
    assert(ns.History.IsPVPStatsTrusted(character.specPVPStats[72].soloShuffle, "Newname-Realm", 72),
        "renamed inactive-specialization statistics must keep their ownership")
end
assert(live.series == liveSeries and archived.series == archivedSeries,
    "a rename must preserve raw match points and archived summaries")
assert(WarbandRatingsDB.seasons["pvp-41"].archived, "renaming must not unarchive a season")
assert(WarbandRatingsDB.history.lastSessions["Newname-Realm"] == lastSession
        and WarbandRatingsDB.history.lastSessions["Oldname-Realm"] == nil,
    "a rename must move the saved graph session")
assert(Database.GetCurrentCharacters()["Other-Realm"] == other and other.name == "Other")

-- Refreshing must update the moved record and keep inactive specs and history.
assert(Database.SaveCharacter("pvp-42", {
    name = "Newname", realm = "Realm", guid = currentGUID, currentSpecID = 71,
    ratings = { arena2v2 = 1610 }, currentSpecRatings = { soloShuffle = 1710 },
}))
assert(live.ratings.arena2v2 == 1610 and live.specRatings[72].soloShuffle == 1500 and live.series == liveSeries)
assert(Database.SaveCharacter("pvp-42", { name = "Newname", realm = "Realm", ratings = {} }))
assert(live.guid == currentGUID, "a snapshot without a GUID must not erase the stored identity")
Database.Init()
assert(Database.GetCurrentCharacters()["Newname-Realm"] == live, "repeated reconciliation must be idempotent")

-- A second rename is recognized even when it happens between rated seasons.
currentName = "Newest"
assert(Database.ReconcileCharacterIdentity(currentName, "Realm", currentGUID))
assert(Database.GetCurrentCharacters()["Newname-Realm"] == nil
    and Database.GetCurrentCharacters()["Newest-Realm"] == live)

-- Pre-GUID duplicates cannot be identified from matching class or ratings.
local legacy = Character("pvp-42", "Legacy")
WarbandRatingsDB.seasons["pvp-42"].characters["Legacy-Realm"] = legacy
assert(Database.ReconcileCharacterIdentity("Unknown", "Realm", "Player-1-00000003"))
assert(Database.GetCurrentCharacters()["Legacy-Realm"] == legacy and legacy.guid == nil)
assert(not Database.ReconcileCharacterIdentity("Newest", "Realm", nil))
assert(not Database.ReconcileCharacterIdentity("Newest", "Realm", ""))
assert(live.guid == currentGUID, "missing GUIDs must not change identity")

-- Detect destination conflicts across all seasons before making any moves.
local collision = Character("pvp-41", "Taken", "Player-1-00000004")
WarbandRatingsDB.seasons["pvp-41"].characters["Taken-Realm"] = collision
assert(not Database.ReconcileCharacterIdentity("Taken", "Realm", currentGUID))
assert(Database.GetCurrentCharacters()["Newest-Realm"] == live and live.name == "Newest")
assert(Database.GetSeasonCharacters("pvp-41")["Taken-Realm"] == collision)
assert(not Database.SaveCharacter("pvp-42", { name = "Taken", realm = "Realm", guid = currentGUID, ratings = {} }))
assert(Database.GetCurrentCharacters()["Newest-Realm"] == live)

local unownedDestination = Character("pvp-42", "Unowned")
WarbandRatingsDB.seasons["pvp-42"].characters["Unowned-Realm"] = unownedDestination
assert(not Database.ReconcileCharacterIdentity("Unowned", "Realm", currentGUID),
    "an unowned destination must not overwrite an existing GUID-backed record")
assert(Database.GetCurrentCharacters()["Newest-Realm"] == live
    and Database.GetCurrentCharacters()["Unowned-Realm"] == unownedDestination)

WarbandRatingsDB.storageMigrationError = "failed"
assert(not Database.ReconcileCharacterIdentity("Blocked", "Realm", currentGUID))
assert(Database.GetCurrentCharacters()["Newest-Realm"] == live)
assert(not Database.RemoveCharacter("Legacy-Realm"), "removal must respect failed storage validation")
WarbandRatingsDB.storageMigrationError = nil
assert(not Database.RemoveCharacter("Newest-Realm"), "the logged-in character must not be removable")
assert(Database.GetCurrentCharacters()["Newest-Realm"] == live)
assert(not Database.RemoveCharacter("Missing-Realm"), "unknown names must not report successful removal")
assert(not Database.RemoveCharacter(nil), "missing character keys must not remove data")
assert(not Database.RemoveCharacter(""), "empty character keys must not remove data")

WarbandRatingsDB.seasons["pvp-41"].characters["Legacy-Realm"] = Character("pvp-41", "Legacy")
WarbandRatingsDB.history.lastSessions["Legacy-Realm"] = lastSession
assert(Database.RemoveCharacter("Legacy-Realm"))
assert(Database.GetCurrentCharacters()["Legacy-Realm"] == nil
        and Database.GetSeasonCharacters("pvp-41")["Legacy-Realm"] == nil
        and WarbandRatingsDB.history.lastSessions["Legacy-Realm"] == nil,
    "manual removal must clear current, archived, and session data")
assert(Database.GetCurrentCharacters()["Newest-Realm"] == live
        and Database.GetCurrentCharacters()["Other-Realm"] == other,
    "manual removal must leave other characters unchanged")
assert(Database.ReconcileCharacterIdentity("Newest", "Realm", currentGUID))
assert(Database.GetCurrentCharacters()["Legacy-Realm"] == nil,
    "reconciliation must not resurrect a manually removed entry")

-- A recreated character can reuse a historical name with a different GUID.
-- The old season must remain separate without blocking current collection.
currentName, currentGUID = "Reused", "Player-1-new"
local formerCharacter = Character("pvp-41", "Reused", "Player-1-old")
formerCharacter.classFilename = "MONK"
local formerSeries = formerCharacter.series
WarbandRatingsDB = {
    schemaVersion = 2,
    seasons = {
        ["pvp-41"] = { seasonKey = "pvp-41", archived = true, characters = { ["Reused-Realm"] = formerCharacter } },
        ["pvp-42"] = { seasonKey = "pvp-42", characters = {} },
    },
}
Database.Init()
local replacement = Character("pvp-42", "Reused", currentGUID)
replacement.classFilename = "MAGE"
replacement.ratings.arena2v2 = 1200
replacement.specRatings = { [62] = { soloShuffle = 1300 } }
replacement.specPVPStats, replacement.specLastMMR = {}, {}
replacement.pvpStats = { arena2v2 = { ownerCharacterKey = "Reused-Realm", seasonPlayed = 2, seasonWon = 1 } }
replacement.currentSpecID = 62
assert(Database.SaveCharacter("pvp-42", replacement),
    "an archived name owned by a different GUID must not block a new current-season character")
replacement.ratings = { arena2v2 = 1210 }
assert(Database.SaveCharacter("pvp-42", replacement), "later updates must also ignore unrelated historical identities")
Database.Init()
assert(Database.GetCurrentCharacters()["Reused-Realm"].guid == currentGUID
        and Database.GetCurrentCharacters()["Reused-Realm"].ratings.arena2v2 == 1210
        and Database.GetCurrentCharacters()["Reused-Realm"].specRatings[72] == nil
        and Database.GetCurrentCharacters()["Reused-Realm"].specPVPStats[72] == nil
        and Database.GetCurrentCharacters()["Reused-Realm"].pvpStats.arena2v2.seasonPlayed == 2,
    "the new character must keep its own GUID, progression, and specializations")
assert(formerCharacter.guid == "Player-1-old" and formerCharacter.classFilename == "MONK"
        and formerCharacter.ratings.arena2v2 == 1600 and formerCharacter.series == formerSeries
        and WarbandRatingsDB.seasons["pvp-41"].archived,
    "a reused name must not reassign the historical character or alter its ratings and history")

local attemptedHistoricalOverwrite = Character("pvp-41", "Reused", currentGUID)
assert(not Database.SaveCharacter("pvp-41", attemptedHistoricalOverwrite),
    "writing to a season whose name slot belongs to a different GUID must still be rejected")
local conflictingCurrentGUID = Character("pvp-42", "Reused", "Player-1-other")
assert(not Database.SaveCharacter("pvp-42", conflictingCurrentGUID)
        and Database.GetCurrentCharacters()["Reused-Realm"].guid == currentGUID,
    "a different GUID must not overwrite an occupied current-season slot")

assert(ns.History.RecordMatch("pvp-42", "Reused", "Realm", 62, 1, 1210, nil, nil, 2150, false, 2, nil, currentGUID))
local points = replacement.series.global.arena2v2.points
local pending = points[#points]
local foreignGUID = conflictingCurrentGUID.guid
local previousLastUpdated = replacement.lastUpdated
assert(not Database.SaveLastMMR("pvp-42", "Reused", "Realm", 62, 1, 2000, 100, foreignGUID)
        and replacement.lastMMR.arena2v2 == 1650 and replacement.lastUpdated == previousLastUpdated,
    "MMR capture must preserve a same-name character's saved rating metadata")
assert(not ns.History.RecordMatch("pvp-42", "Reused", "Realm", 62, 1, 2000, nil, nil, 2160, false, 3, nil, foreignGUID)
        and #points == 2,
    "a different GUID must not add matches to an occupied same-season slot")
assert(not ns.History.EnrichPendingMMR("pvp-42", "Reused", "Realm", 62, 1, 2000, 2, foreignGUID)
        and not ns.History.EnrichMatchPostMMR("pvp-42", "Reused", "Realm", 62, 1, 2000, 2, foreignGUID)
        and pending[3] == 0 and pending[9] == "pending",
    "MMR enrichment must leave an occupied same-name character's recorded match untouched")
assert(ns.History.EnrichPendingMMR("pvp-42", "Reused", "Realm", 62, 1, 1260, 2, currentGUID)
        and ns.History.EnrichMatchPostMMR("pvp-42", "Reused", "Realm", 62, 1, 1270, 2, currentGUID)
        and pending[3] == 1270 and pending[9] == "postmatch"
        and Database.SaveLastMMR("pvp-42", "Reused", "Realm", 62, 1, 1270, 10, currentGUID),
    "the current owner must still be able to save and enrich MMR")

-- Subsequent genuine renames must still work while the earlier namesake stays
-- under its original name in the historical season.
currentName = "Reusednew"
Database.Init()
assert(Database.GetCurrentCharacters()["Reused-Realm"] == nil
        and Database.GetCurrentCharacters()["Reusednew-Realm"] == replacement
        and Database.GetSeasonCharacters("pvp-41")["Reused-Realm"] == formerCharacter,
    "renaming the replacement character must leave its historical namesake untouched")

print("character identity tests passed")
