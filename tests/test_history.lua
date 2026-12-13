-- luacheck: globals time GetCurrentArenaSeason GetBuildInfo

local now = 1000
time = function() return now end
GetCurrentArenaSeason = function() return 41 end
GetBuildInfo = function() return "12.0.7", "", "", 120007 end

local specColumn = { key = "soloShuffle", bracketIndex = 7 }
local specBGColumn = { key = "soloBG", bracketIndex = 9 }
local globalColumn = { key = "arena2v2", bracketIndex = 1 }
local global3v3Column = { key = "arena3v3", bracketIndex = 2 }
local ns = {
    Utils = {
        CharKey = function(name, realm)
            return name .. "-" .. realm
        end,
    },
    Database = {
        SPEC_COLUMNS = { specColumn, specBGColumn },
        GLOBAL_COLUMNS = { globalColumn, global3v3Column },
        RATING_COLUMNS = { specColumn, specBGColumn, globalColumn, global3v3Column },
        IsSpecColumn = function(col)
            return col == specColumn or col == specBGColumn
        end,
        GetPVPColumnByBracketIndex = function(bracketIndex)
            if bracketIndex == 7 then return specColumn end
            if bracketIndex == 9 then return specBGColumn end
            if bracketIndex == 1 then return globalColumn end
            if bracketIndex == 2 then return global3v3Column end
        end,
        IsPVPColumn = function(col)
            return col and col.bracketIndex ~= nil
        end,
        IsValidSeasonKey = function(seasonKey)
            return type(seasonKey) == "string" and seasonKey ~= ""
        end,
        EnsureSeason = function(seasonKey)
            WarbandRatingsDB.seasons = WarbandRatingsDB.seasons or {}
            WarbandRatingsDB.seasons[seasonKey] = WarbandRatingsDB.seasons[seasonKey] or {
                seasonKey = seasonKey,
                characters = {},
            }
            return WarbandRatingsDB.seasons[seasonKey]
        end,
        GetSeasonCharacters = function(seasonKey)
            local season = WarbandRatingsDB.seasons and WarbandRatingsDB.seasons[seasonKey]
            return season and season.characters or {}
        end,
        Migrate = function() end,
    },
}

WarbandRatingsDB = {
    characters = {},
}

assert(loadfile("Season.lua"))("WarbandRatings", ns)
assert(loadfile("History.lua"))("WarbandRatings", ns)
local History = ns.History
local initialDatabase = WarbandRatingsDB
local malformedDatabases = {
    true,
    { schemaVersion = 2, history = true, seasons = {} },
    { schemaVersion = 2, history = {}, seasons = true },
    {
        schemaVersion = 2,
        history = {},
        seasons = {
            ["pvp-41"] = {
                seasonKey = "pvp-41",
                characters = {
                    ["Broken-Realm"] = {
                        seasonKey = "pvp-41",
                        series = { global = {}, specs = { [71] = true } },
                    },
                },
            },
        },
    },
}
for _, malformedDatabase in ipairs(malformedDatabases) do
    WarbandRatingsDB = malformedDatabase
    local callSucceeded, initialized, validationError = pcall(History.Init)
    assert(callSucceeded and not initialized and type(validationError) == "string",
        "malformed SavedVariables did not fail initialization cleanly")
end

WarbandRatingsDB = {
    schemaVersion = 2,
    history = { diagnostics = true },
    seasons = {},
}
assert(History.Init(), "malformed diagnostics container blocked initialization")
assert(type(WarbandRatingsDB.history.diagnostics) == "table",
    "malformed diagnostics container was not normalized")
History.RecordDiagnostic("normalizedDiagnostics")
assert(WarbandRatingsDB.history.diagnostics.normalizedDiagnostics.count == 1,
    "normalized diagnostics container was not writable")

local validDiagnostic = { count = 3, lastAt = 900 }
local preservedHistoryPoint = { 900, 1800, 1850, 0, 0, 1, true, 9, "postmatch", 71 }
WarbandRatingsDB = {
    schemaVersion = 2,
    history = {
        diagnostics = {
            valid = validDiagnostic,
            malformed = true,
            [7] = { count = 1 },
        },
    },
    seasons = {
        ["pvp-41"] = {
            seasonKey = "pvp-41",
            characters = {
                ["Preserved-Realm"] = {
                    seasonKey = "pvp-41",
                    series = {
                        global = { arena2v2 = { points = { preservedHistoryPoint } } },
                        specs = {},
                    },
                },
            },
        },
    },
}
assert(History.Init(), "malformed diagnostic entries blocked valid history")
assert(WarbandRatingsDB.history.diagnostics.valid == validDiagnostic,
    "valid diagnostics were changed during normalization")
assert(WarbandRatingsDB.history.diagnostics.malformed == nil
        and WarbandRatingsDB.history.diagnostics[7] == nil,
    "malformed diagnostic entries were retained")
assert(WarbandRatingsDB.seasons["pvp-41"].characters["Preserved-Realm"]
        .series.global.arena2v2.points[1] == preservedHistoryPoint,
    "diagnostics recovery discarded valid historical series")

WarbandRatingsDB = initialDatabase
assert(History.Init())

assert(History.RecordMatch(
    "pvp-41",
    "Tester",
    "Realm",
    71,
    7,
    1500,
    nil,
    1,
    100,
    false,
    10,
    "pending"
))

local series = History.GetCurrentSeries("Tester-Realm", "soloShuffle", 71)
assert(#series.points == 1, "rating-only match was not recorded")
assert(series.points[1][2] == 1500, "rating was not stored")
assert(series.points[1][3] == 0, "missing MMR should use the zero sentinel")
assert(series.points[1][8] == 10, "match sequence was not stored")
assert(series.points[1][9] == "pending", "missing MMR was not marked pending")
assert(series.points[1][10] == 71, "the specialization active during the match was not stored")
assert(series.points[1][11] == nil, "a historical timestamp was assigned the current client version")

assert(History.RecordMatch(
    "pvp-41",
    "Tester",
    "Realm",
    71,
    7,
    1500,
    nil,
    -1,
    105,
    false,
    10,
    "pending"
))
assert(#series.points == 1, "same match sequence created a duplicate")
assert(series.points[1][6] == 1, "unknown retry replaced a known result")

assert(History.EnrichPendingMMR("pvp-41", "Tester", "Realm", 71, 7, 1540, 10))
assert(series.points[1][3] == 1540, "next-lobby MMR did not enrich the pending point")
assert(series.points[1][7] == true, "enriched MMR was not aligned to the completed match")
assert(series.points[1][9] == "nextPrematch", "MMR provenance was not stored")

assert(History.EnrichMatchPostMMR("pvp-41", "Tester", "Realm", 71, 7, 1555, 10))
assert(series.points[1][3] == 1555 and series.points[1][7] == true,
    "late post-match MMR did not replace the provisional enrichment")
assert(series.points[1][9] == "postmatch",
    "late post-match MMR provenance was not stored")

assert(History.RecordMatch(
    "pvp-41",
    "Tester",
    "Realm",
    71,
    7,
    1510,
    nil,
    -1,
    110,
    false,
    11,
    "pending"
))
assert(#series.points == 2, "a distinct match sequence was incorrectly deduplicated")
assert(series.points[2][4] == 10, "rating delta was not recalculated")

assert(History.RecordMatch(
    "pvp-41",
    "Tester",
    "Realm",
    71,
    7,
    1500,
    nil,
    -1,
    115,
    false,
    10,
    "pending"
))
assert(series.points[1][3] == 1555, "a retry without MMR erased an enriched value")
assert(series.points[1][9] == "postmatch", "a retry erased MMR provenance")
assert(series.points[1][10] == 71, "a retry erased the match specialization")

now = 2000
GetBuildInfo = function() return "12.0.7", "61111", "", 120007 end
assert(History.RecordMatch(
    "pvp-41", "Tester", "Realm", 71, 7, 1520, nil, 1, now, false, 12, "pending"
))
assert(series.points[3][11] == "12.0.7" and series.points[3][12] == "61111",
    "the client version was not stored with a newly recorded match")
GetBuildInfo = function() return "12.1.0", "62222", "", 120100 end
assert(History.RecordMatch(
    "pvp-41", "Tester", "Realm", 71, 7, 1520, nil, -1, now + 10, false, 12, "pending"
))
assert(series.points[3][11] == "12.0.7" and series.points[3][12] == "61111",
    "a retry changed the version assigned to the original match")
now = 1000
GetBuildInfo = function() return "12.0.7", "", "", 120007 end

local seasonKey = History.GetContentSeasonKey()
local function SaveSeasonCharacter(charKey, character)
    character.seasonKey = seasonKey
    character.series = character.series or { global = {}, specs = {} }
    WarbandRatingsDB.seasons[seasonKey].characters[charKey] = character
end

SaveSeasonCharacter("PeakMonk-Realm", {
    name = "PeakMonk",
    realm = "Realm",
    classFilename = "MONK",
    currentSpecID = 268,
    ratings = {
        arena2v2 = 3000,
        arena3v3 = 1967,
    },
    pvpStats = {
        arena2v2 = { seasonPlayed = 11, seasonWon = 8, seasonBest = 3000 },
        arena3v3 = { seasonPlayed = 474, seasonWon = 241, seasonBest = 2414 },
    },
    specRatings = {
        [268] = { soloShuffle = 2000, soloBG = 3000 },
    },
    specPVPStats = {
        [268] = {
            soloShuffle = { roundsSeasonPlayed = 11, roundsSeasonWon = 6, seasonBest = 2000 },
            soloBG = { seasonPlayed = 11, seasonWon = 7, seasonBest = 3000 },
        },
    },
})
SaveSeasonCharacter("PeakShaman-Realm", {
    name = "PeakShaman",
    realm = "Realm",
    classFilename = "SHAMAN",
    currentSpecID = 262,
    ratings = {
        arena2v2 = 2100,
        arena3v3 = 2414,
    },
    pvpStats = {
        arena2v2 = { seasonPlayed = 11, seasonWon = 7, seasonBest = 2100 },
        arena3v3 = { seasonPlayed = 474, seasonWon = 241, seasonBest = 2414 },
    },
    specRatings = {
        [262] = { soloShuffle = 2200, soloBG = 2300 },
    },
    specPVPStats = {
        [262] = {
            soloShuffle = { roundsSeasonPlayed = 11, roundsSeasonWon = 7, seasonBest = 2200 },
            soloBG = { seasonPlayed = 11, seasonWon = 7, seasonBest = 2300 },
        },
    },
})
SaveSeasonCharacter("SecondShaman-Realm", {
    name = "SecondShaman",
    realm = "Realm",
    classFilename = "SHAMAN",
    currentSpecID = 262,
    ratings = {},
    pvpStats = {},
    specRatings = {
        [262] = { soloShuffle = 2400 },
    },
    specPVPStats = {
        [262] = {
            soloShuffle = { roundsSeasonPlayed = 11, roundsSeasonWon = 7, seasonBest = 2400 },
        },
    },
})
SaveSeasonCharacter("Threshold-Realm", {
    name = "Threshold",
    realm = "Realm",
    classFilename = "WARRIOR",
    ratings = {
        arena2v2 = 3000,
        arena3v3 = 1000,
    },
    pvpStats = {
        arena2v2 = { seasonPlayed = 10, seasonWon = 10, seasonBest = 3000 },
        arena3v3 = { seasonPlayed = 100, seasonWon = 50, seasonBest = 1000 },
    },
    specRatings = {},
    specPVPStats = {},
})

History.AuditPVPStatOwnership()

local snapshots = History.GetSeasonCharacters(seasonKey)
assert(snapshots["PeakMonk-Realm"].pvpStats.arena3v3.seasonTotalsUntrusted,
    "copied legacy 3v3 totals were not quarantined")
assert(not snapshots["PeakShaman-Realm"].pvpStats.arena3v3.seasonTotalsUntrusted,
    "the unambiguous owner of legacy 3v3 totals was quarantined")

local arena3v3
for _, bracket in ipairs(History.GetSeasonStatistics(seasonKey)) do
    if bracket.key == "arena3v3" then arena3v3 = bracket end
end
assert(arena3v3 and arena3v3.maxRating == 2414,
    "3v3 season-best aggregation returned the wrong rating")
assert(arena3v3.maxRatingClassFilename == "SHAMAN",
    "copied season totals assigned the 3v3 peak to the wrong class")
assert(arena3v3.total.games == 574 and arena3v3.total.wins == 291,
    "copied legacy 3v3 totals were counted twice")

SaveSeasonCharacter("VersatileMage-Realm", {
    name = "VersatileMage",
    realm = "Realm",
    classFilename = "MAGE",
    currentSpecID = 63,
    ratings = {
        arena2v2 = 2800,
        arena3v3 = 2900,
    },
    pvpStats = {
        arena2v2 = {
            seasonPlayed = 20,
            seasonWon = 13,
            seasonBest = 2800,
            seasonMostPlayedSpecID = 63,
        },
        arena3v3 = {
            seasonPlayed = 30,
            seasonWon = 19,
            seasonBest = 2900,
            seasonMostPlayedSpecID = 63,
        },
    },
    specRatings = {
        [63] = { soloShuffle = 2700 },
    },
    specPVPStats = {
        [63] = {
            soloShuffle = { roundsSeasonPlayed = 60, roundsSeasonWon = 37, seasonBest = 2700 },
        },
    },
})

SaveSeasonCharacter("DuplicateRogueOne-Realm", {
    name = "DuplicateRogueOne",
    realm = "Realm",
    classFilename = "ROGUE",
    specRatings = {
        [259] = { soloShuffle = 3000, soloBG = 3000 },
    },
    specPVPStats = {
        [259] = {
            soloShuffle = { roundsSeasonPlayed = 60, roundsSeasonWon = 40, seasonBest = 3000 },
            soloBG = { seasonPlayed = 20, seasonWon = 14, seasonBest = 3000 },
        },
    },
})
SaveSeasonCharacter("DuplicateRogueTwo-Realm", {
    name = "DuplicateRogueTwo",
    realm = "Realm",
    classFilename = "ROGUE",
    specRatings = {
        [259] = { soloShuffle = 3100 },
    },
    specPVPStats = {
        [259] = {
            soloShuffle = { roundsSeasonPlayed = 60, roundsSeasonWon = 42, seasonBest = 3100 },
        },
    },
})

local mvSpec = History.GetSeasonMVSpec(seasonKey)
assert(mvSpec and mvSpec.specID == 63 and mvSpec.classFilename == "MAGE",
    "MV Spec should recognize one specialization across solo and global brackets")
assert(mvSpec.activeBracketCount == 3 and mvSpec.ratingTotal == 8400,
    "MV Spec should aggregate a character's qualifying solo, 2v2, and 3v3 ratings")
assert(mvSpec.ratingsByBracket.soloShuffle == 2700
        and mvSpec.ratingsByBracket.arena2v2 == 2800
        and mvSpec.ratingsByBracket.arena3v3 == 2900,
    "MV Spec should expose one best rating per qualifying bracket")
assert(mvSpec.averageRating == 2800,
    "MV Spec average does not match rating total divided by active brackets")

assert(ns.Season.IsRatedSeasonActive(), "active rated season was not detected")
SaveSeasonCharacter("Offseason-Realm", {
    name = "Offseason",
    realm = "Realm",
    classFilename = "PRIEST",
    currentSpecID = 258,
    ratings = { arena3v3 = 1964 },
    pvpStats = {
        arena3v3 = { seasonPlayed = 2, seasonWon = 1, seasonBest = 1816 },
    },
    specRatings = {
        [258] = { soloShuffle = 1900, soloBG = 1750 },
    },
    specPVPStats = {
        [258] = {
            soloShuffle = { seasonPlayed = 2, seasonBest = 1800 },
            soloBG = { seasonPlayed = 2, seasonBest = 1700 },
        },
    },
    series = {
        global = {
            arena3v3 = {
                points = {
                    { 900, 1800 },
                    { 950, 1816 },
                },
            },
        },
        specs = {
            [258] = {
                soloShuffle = { points = { { 900, 1790 }, { 950, 1800 } } },
                soloBG = { points = { { 900, 1690 }, { 950, 1700 } } },
            },
        },
    },
})
GetCurrentArenaSeason = function() return 0 end
assert(not ns.Season.IsRatedSeasonActive(), "offseason was not detected")
local displaySnapshots = History.GetSeasonDisplayCharacters(seasonKey)
assert(displaySnapshots["Offseason-Realm"].ratings.arena3v3 == 1816,
    "offseason table did not use the last completed match rating")
assert(displaySnapshots["Offseason-Realm"].specRatings[258].soloShuffle == 1800
        and displaySnapshots["Offseason-Realm"].specRatings[258].soloBG == 1700,
    "offseason table did not preserve repaired ratings across spec brackets")
assert(History.GetSeasonCharacters(seasonKey)["Offseason-Realm"].ratings.arena3v3 == 1964,
    "display repair mutated the saved snapshot")

assert(History.SaveLastSession("Tester-Realm", now - 100, now - 10),
    "a played session should be saved in account-wide history")
assert(History.SaveLastSession("Tester-OtherRealm", now - 200, now - 150),
    "session metadata should distinguish namesakes on different realms")
local savedSession = History.GetLastSession("Tester-Realm")
assert(savedSession.startTime == now - 100 and savedSession.endTime == now - 10,
    "shared session metadata should retain both bounds")
assert(History.GetLastSession("Tester-OtherRealm").startTime == now - 200
    and History.GetLastSession("Missing-Realm") == nil,
    "each character should have its own saved session")
assert(History.Init() and History.GetLastSession("Tester-Realm").startTime == savedSession.startTime,
    "initializing history should preserve shared session metadata")
assert(not History.SaveLastSession("Tester-Realm", now, now - 1)
    and not History.SaveLastSession("Tester-Realm", now, now + 1)
    and not History.SaveLastSession("Tester-Realm", "invalid", now)
    and not History.SaveLastSession("", now - 1, now),
    "invalid session bounds or character keys should not overwrite a saved session")
assert(History.GetLastSession("Tester-Realm").startTime == savedSession.startTime,
    "invalid writes should preserve the last valid session")
WarbandRatingsDB.history.lastSessions["Broken-Realm"] = { startTime = now, endTime = now - 1 }
assert(History.GetLastSession("Broken-Realm") == nil, "malformed saved sessions should be ignored")

do
    local function Match(timestamp, rating, sequence)
        return { timestamp, rating, 0, 0, 0, 1, false, sequence }
    end
    local oldSeries = { points = { Match(100, 1500), Match(200, 1510, 1), Match(300, 1520, 2) } }
    local newSeries = { points = { Match(500, 1530, 3), Match(600, 1540, 5), Match(700, 1550, 6) } }
    local old = { lastUpdated = 400, series = { global = { arena2v2 = oldSeries } } }
    local new = { series = { global = { arena2v2 = newSeries } } }
    assert(History.HasContinuingMatchHistory(old, new, "arena2v2", nil, 2, 6),
        "a missing legacy sequence and an unrecorded game must not invalidate a chronological handoff")
    newSeries.points[2][8] = 2
    assert(not History.HasContinuingMatchHistory(old, new, "arena2v2", nil, 2, 6),
        "an interior target sequence from before the handoff must invalidate it")
    newSeries.points[2][8] = 5
    oldSeries.points[1][8] = 3
    assert(not History.HasContinuingMatchHistory(old, new, "arena2v2", nil, 2, 6),
        "an interior source sequence from after the handoff must invalidate it")
    oldSeries.points[1][8] = nil

    local overlap = { points = { Match(330, 1521, 2), Match(500, 1530, 3) } }
    local merged = assert(History.MergeRenameSeries(oldSeries, overlap))
    assert(#merged.points == 4 and merged.points[3][1] == 300 and merged.points[3][2] == 1521,
        "a sequence overlap within the duplicate window must retain one match and keep its original timestamp")
    overlap.points[1][1] = 331
    local refused, mergeError = History.MergeRenameSeries(oldSeries, overlap)
    assert(refused == nil and mergeError:find("match 2", 1, true),
        "a sequence collision outside the duplicate window must refuse the merge")
    assert(#oldSeries.points == 3 and oldSeries.points[3][1] == 300 and oldSeries.points[3][2] == 1520
        and #overlap.points == 2 and overlap.points[1][1] == 331 and overlap.points[1][2] == 1521,
        "refusing a collision must preserve both source graphs")
end

print("history tests passed")
