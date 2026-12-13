-- luacheck: globals WarbandRatingsDB WarbandRatingsCharacterDB UnitName UnitGUID
-- luacheck: globals GetNormalizedRealmName time InCombatLockdown IsInInstance
-- luacheck: globals StaticPopupDialogs StaticPopup_Show DEFAULT_CHAT_FRAME
-- luacheck: globals CreateFrame

local now, playerGUID, inCombat, instanceType = 4000, "Player-1-1", false, "none"
UnitName = function() return "Newname" end
UnitGUID = function() return playerGUID end
GetNormalizedRealmName = function() return "Realm" end
time = function() return now end
InCombatLockdown = function() return inCombat end
IsInInstance = function() return instanceType ~= "none", instanceType end
StaticPopupDialogs = {}
CreateFrame = function()
    local frame = {}
    function frame:SetSize() end
    function frame:SetPoint(...) self.point = { ... } end
    function frame:EnableMouse() end
    function frame:GetLeft() return 380 end
    function frame:Show() self.shown = true end
    function frame:Hide() self.shown = false end
    function frame.CreateLine()
        local line = {}
        function line:SetThickness() end
        function line:SetStartPoint() end
        function line:SetEndPoint() end
        function line:SetColorTexture(...) self.color = { ... } end
        return line
    end
    return frame
end
local dialog, refreshes, messages = nil, 0, {}
StaticPopup_Show = function(key, text, _, data)
    local fontString = { justification = "CENTER" }
    function fontString:GetJustifyH() return self.justification end
    function fontString:SetJustifyH(value) self.justification = value end
    function fontString:GetLeft() return 70 end
    function fontString:GetStringWidth() return 230 end
    function fontString:GetNumPoints() return #self.points end
    function fontString:GetPoint(index) return unpack(self.points[index]) end
    function fontString:ClearAllPoints() self.points = {} end
    function fontString:SetPoint(...) self.points[#self.points + 1] = { ... } end
    dialog = { key = key, text = text, data = data }
    fontString.points = { { "TOP", dialog, "TOP", 0, -16 } }
    local buttons = {}
    for index = 1, 3 do
        local button = {}
        button.points = index == 1 and { { "BOTTOMLEFT", dialog, "BOTTOMLEFT", 16, 8 } }
            or { { "LEFT", buttons[index - 1], "RIGHT", 8, 0 } }
        function button:GetNumPoints() return #self.points end
        function button:GetPoint(pointIndex) return unpack(self.points[pointIndex]) end
        function button:ClearAllPoints() self.points = {} end
        function button:SetPoint(...) self.points[#self.points + 1] = { ... } end
        buttons[index] = button
    end
    function dialog:GetButton(index) return buttons[index] end
    function dialog:GetTextFontString() return fontString end
    StaticPopupDialogs[key].OnShow(dialog)
    return dialog
end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) messages[#messages + 1] = text end }

local ns = {
    Utils = {
        CharKey = function(name, realm) return name .. "-" .. realm end,
        IsEmptyRating = function(value) return not value or value == 0 end,
        FormatNumber = tostring,
        GetClassColor = function() return 0.78, 0.61, 0.43 end,
    },
    Season = {
        GetCrests = function() return {} end,
        GetContentSeasonKey = function() return "pvp-42" end,
        GetSeasonInfo = function(key) return { key = key } end,
    },
    UI = { RefreshTable = function() refreshes = refreshes + 1 end },
}
assert(loadfile("Database.lua"))("WarbandRatings", ns)
assert(loadfile("History.lua"))("WarbandRatings", ns)
assert(loadfile("CharacterIdentity.lua"))("WarbandRatings", ns)
local Identity, History = ns.CharacterIdentity, ns.History

local function Copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = Copy(child) end
    return result
end

local function Character(name, guid, played)
    local key = name .. "-Realm"
    local points = {}
    for index = 1, played do
        points[index] = { 1000 + index * 100, 1500 + index * 10, 1600 + index * 10, 10, 10, 1, true, index, "postmatch", 71 }
    end
    return {
        seasonKey = "pvp-42", name = name, realm = "Realm", guid = guid, classFilename = "WARRIOR",
        level = 90, currentSpecID = 71, lastUpdated = played * 1000,
        ratings = { hk = 10000, honor = played == 2 and 5000 or 2000, conquest = played * 100 },
        pvpStats = {}, lastMMR = {}, specLastMMR = { [71] = { soloShuffle = 1600 + played * 10 } },
        specRatings = { [71] = { soloShuffle = 1500 + played * 10 } },
        specPVPStats = { [71] = { soloShuffle = {
            ownerCharacterKey = key, ownerSpecID = 71, seasonBest = 1800,
            seasonPlayed = played, seasonWon = played, roundsSeasonPlayed = played * 6, roundsSeasonWon = played * 3,
        } } },
        series = { global = {}, specs = { [71] = { soloShuffle = { points = points } } } },
        titleProgress = { legend = { quantity = played } },
    }
end

local source, target
local function Reset()
    source, target = Character("Oldname", nil, 2), Character("Newname", "Player-1-1", 3)
    WarbandRatingsDB = {
        schemaVersion = 2, settings = {},
        seasons = { ["pvp-42"] = { seasonKey = "pvp-42", characters = { ["Oldname-Realm"] = source, ["Newname-Realm"] = target } } },
        history = { lastSessions = {
            ["Oldname-Realm"] = { startTime = 1000, endTime = 2000 },
            ["Newname-Realm"] = { startTime = 3000, endTime = 3500 },
        } },
    }
    WarbandRatingsCharacterDB = {}
end

Reset()
local candidates = Identity.GetCandidates()
assert(#candidates == 1 and candidates[1].sourceKey == "Oldname-Realm",
    "two matching historical matches with continuing progression must suggest a rename")
assert(WarbandRatingsDB.seasons["pvp-42"].characters["Oldname-Realm"] == source,
    "finding a candidate must not change saved characters")
assert(Identity.CheckForRename())
assert(dialog.text:find("Oldname-Realm", 1, true) and dialog.text:find("Newname-Realm", 1, true))
assert(dialog.text:find("|cffc79c6eOldname-Realm|r", 1, true)
    and dialog.text:find("|cffc79c6eNewname-Realm|r", 1, true), "both names must use their class color")
assert(dialog:GetTextFontString():GetJustifyH() == "LEFT", "the rename review must use left-aligned text")
assert(dialog.renameFusionIcon.shown, "the review must display its fusion ornament")
assert(dialog:GetButton(1).points[1][5] == 14 and dialog:GetButton(2).points[1][5] == 0
    and dialog:GetButton(3).points[1][5] == 0, "extra bottom padding must keep the chained buttons aligned")
assert(WarbandRatingsDB.characterMergeBackup == nil, "showing the review must not merge or back up data")
assert(not Identity.CheckForRename(), "an open dialog must not be replaced")
StaticPopupDialogs[dialog.key].OnHide(dialog)
assert(not dialog.renameFusionIcon.shown, "the ornament must be hidden when the shared popup is reused")
assert(dialog:GetTextFontString():GetJustifyH() == "CENTER", "closing the review must restore the shared popup's alignment")
assert(dialog:GetTextFontString().points[1][5] == -16, "closing the review must restore the shared popup's text position")
assert(dialog:GetButton(1).points[1][5] == 8, "closing the review must restore the shared popup's button positions")
assert(not Identity.CheckForRename(), "Later must suppress this pair for the rest of the login")
assert(Identity.CheckForRename(true), "the explicit merge command must allow another review")
StaticPopupDialogs[dialog.key].OnAlt(nil, dialog.data)
StaticPopupDialogs[dialog.key].OnHide()
assert(#Identity.GetCandidates() == 0 and #Identity.GetCandidates(true) == 1,
    "Not the same must persist dismissal without disabling explicit review")

Reset()
inCombat = true
assert(not Identity.CheckForRename(true))
assert(not Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))
inCombat = false
instanceType = "arena"
assert(not Identity.CheckForRename(true), "review must wait until after a PvP instance")
instanceType = "none"
playerGUID = "Player-1-other"
assert(not Identity.Merge("Oldname-Realm", "Newname-Realm", "Player-1-1"), "a stale dialog must not merge another character")
playerGUID = "Player-1-1"
source.classFilename = "MAGE"
assert(#Identity.GetCandidates() == 0)
source.classFilename, source.realm = "WARRIOR", "OtherRealm"
assert(#Identity.GetCandidates() == 0)
source.realm, source.guid = "Realm", "Player-1-other"
assert(#Identity.GetCandidates() == 0 and not Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))

Reset()
source.series.specs[71].soloShuffle.points = {}
assert(#Identity.GetCandidates() == 0, "class, realm, and increasing counters alone must not suggest a merge")
local function AddFingerprint(key, rating, mmr)
    source.specRatings[71][key], target.specRatings[71][key] = rating, rating
    source.specLastMMR[71][key], target.specLastMMR[71][key] = mmr, mmr
    source.specPVPStats[71][key] = { ownerCharacterKey = "Oldname-Realm", ownerSpecID = 71, seasonPlayed = 5, seasonWon = 3 }
    target.specPVPStats[71][key] = { ownerCharacterKey = "Newname-Realm", ownerSpecID = 71, seasonPlayed = 5, seasonWon = 3 }
end
AddFingerprint("soloBG", 1500, 1600)
assert(#Identity.GetCandidates() == 0, "one unchanged bracket must not be enough without matching matches")
AddFingerprint("anotherBracket", 1700, 1800)
assert(#Identity.GetCandidates() == 1, "multiple nonzero fingerprints, lifetime statistics, and advancing counters should suggest a rename")
target.specPVPStats[71].soloShuffle.seasonPlayed = 1
assert(#Identity.GetCandidates() == 0, "decreasing season counters must veto a heuristic suggestion")

Reset()
-- Archived evidence must not hide contradictory current-season progression.
local oldArchive, newArchive = Copy(source), Copy(source)
oldArchive.seasonKey, newArchive.seasonKey = "pvp-41", "pvp-41"
newArchive.name, newArchive.guid = "Newname", playerGUID
newArchive.specPVPStats[71].soloShuffle.ownerCharacterKey = "Newname-Realm"
WarbandRatingsDB.seasons["pvp-41"] = {
    seasonKey = "pvp-41", archived = true,
    characters = { ["Oldname-Realm"] = oldArchive, ["Newname-Realm"] = newArchive },
}
target.specPVPStats[71].soloShuffle.seasonPlayed = 1
assert(#Identity.GetCandidates() == 0, "a contradiction must veto the pair even when an archived season matches")
target.specPVPStats[71].soloShuffle.seasonPlayed = 3
oldArchive.guid = "Player-1-other"
assert(not Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))
assert(WarbandRatingsDB.seasons["pvp-42"].characters["Oldname-Realm"] == source
    and WarbandRatingsDB.characterMergeBackup == nil, "an archived identity conflict must leave every season untouched")
oldArchive.guid = nil

-- Keep a specialization that has never been collected under the new name.
source.specRatings[72], source.specLastMMR[72] = { soloShuffle = 1400 }, { soloShuffle = 1450 }
source.specPVPStats[72] = { soloShuffle = { ownerCharacterKey = "Oldname-Realm", ownerSpecID = 72, seasonPlayed = 5 } }
source.series.specs[72] = { soloShuffle = { points = { { 1100, 1400, 1450, 0, 0, 1, true, 5, "postmatch", 72 } } } }
assert(Identity.CheckForRename(true))
StaticPopupDialogs[dialog.key].OnAccept(nil, dialog.data)
StaticPopupDialogs[dialog.key].OnHide(dialog)
assert(refreshes == 1 and messages[#messages]:find("Merged", 1, true), "only confirmation should commit and refresh")
local characters = WarbandRatingsDB.seasons["pvp-42"].characters
local merged = characters["Newname-Realm"]
assert(characters["Oldname-Realm"] == nil and merged.guid == playerGUID)
assert(merged.ratings.honor == 2000 and merged.ratings.conquest == 300 and merged.titleProgress.legend.quantity == 3,
    "latest current values must win even when a spendable currency decreased")
assert(merged.specPVPStats[71].soloShuffle.seasonPlayed == 3
    and merged.specPVPStats[71].soloShuffle.roundsSeasonPlayed == 18, "cumulative counters must not be summed")
assert(#merged.series.specs[71].soloShuffle.points == 3, "overlapping matches must appear exactly once")
assert(merged.specRatings[72].soloShuffle == 1400 and merged.specLastMMR[72].soloShuffle == 1450
    and merged.specPVPStats[72].soloShuffle.ownerCharacterKey == "Newname-Realm", "inactive specializations must survive with updated ownership")
assert(WarbandRatingsDB.seasons["pvp-41"].characters["Oldname-Realm"] == nil
    and WarbandRatingsDB.seasons["pvp-41"].archived, "archived seasons must merge independently")
assert(WarbandRatingsDB.history.lastSessions["Oldname-Realm"] == nil
    and WarbandRatingsDB.history.lastSessions["Newname-Realm"].endTime == 3500)
local backup = WarbandRatingsDB.characterMergeBackup
assert(backup.seasons["pvp-42"].source.name == "Oldname" and backup.seasons["pvp-42"].target.name == "Newname")
merged.ratings.conquest = 1
assert(backup.seasons["pvp-42"].target.ratings.conquest == 300, "the backup must not share tables with the merged record")
assert(#Identity.GetCandidates(true) == 0 and not Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))

Reset()
source.specPVPStats[71].soloShuffle.seasonPlayed = 999
source.specPVPStats[71].soloShuffle.seasonTotalsUntrusted = true
assert(Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))
assert(WarbandRatingsDB.seasons["pvp-42"].characters["Newname-Realm"].specPVPStats[71].soloShuffle.seasonPlayed == 3,
    "untrusted old cached counters must not contaminate the verified destination")

-- Refuse unresolvable compacted history before changing any character.
Reset()
source.series.specs[71].soloShuffle = { archived = true, summary = { games = 5, peakRating = 1800 } }
target.series.specs[71].soloShuffle = { archived = true, summary = { games = 7, peakRating = 1900 } }
assert(not Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))
assert(WarbandRatingsDB.seasons["pvp-42"].characters["Oldname-Realm"] == source
    and WarbandRatingsDB.seasons["pvp-42"].characters["Newname-Realm"] == target
    and WarbandRatingsDB.characterMergeBackup == nil, "a failed history merge must be atomic")

local summarySeries = { archived = true, summary = { games = 5, peakRating = 1800, generatedAt = 1 } }
local duplicateSummary = Copy(summarySeries)
duplicateSummary.summary.generatedAt = 2
local summaryMerge = assert(History.MergeRenameSeries(summarySeries, duplicateSummary))
assert(summaryMerge.summary.games == 5, "identical compacted summaries must not be doubled")

local known = { points = { { 1000, 1500, 1600, 0, 0, 1, true, 1, "postmatch", 71 } } }
local pending = { points = {
    { 1001, 1500, 0, 0, 0, -1, false, 1, "pending", 71 },
    { 1200, 1490, 1610, -10, 0, 0, true, 2, "postmatch", 71 },
} }
local series = assert(History.MergeRenameSeries(known, pending))
assert(#series.points == 2 and series.points[1][1] == 1000 and series.points[1][3] == 1600
    and series.points[1][6] == 1 and series.points[1][7], "deduplication must retain confirmed MMR, result, and original match time")
assert(series.points[1][4] == 0 and series.points[2][4] == -10 and series.points[2][5] == 10,
    "merged history must recalculate rating and confirmed-MMR deltas")
assert(known.points[1][3] == 1600 and pending.points[1][3] == 0, "history merge must not mutate its input")
local legacyPoint = Copy(known)
legacyPoint.points[1][8] = 0
series = assert(History.MergeRenameSeries(legacyPoint, known))
assert(#series.points == 1 and series.points[1][8] == 1,
    "a legacy match without a sequence must deduplicate against its sequenced copy")
local differentGame = Copy(known)
differentGame.points[1][8] = 2
series = assert(History.MergeRenameSeries(known, differentGame))
assert(#series.points == 2, "different known game numbers must not be collapsed by timestamp alone")

Reset()
source.specPVPStats[71].soloShuffle.rating = 1520
target.specPVPStats[71] = nil
target.specRatings[71].soloShuffle = 0
source.titleProgress.legend.quantity = 12
target.ratings.hk = 0
assert(Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))
merged = WarbandRatingsDB.seasons["pvp-42"].characters["Newname-Realm"]
assert(merged.specRatings[71].soloShuffle == 1520 and merged.titleProgress.legend.quantity == 12 and merged.ratings.hk == 10000,
    "unavailable API data must preserve verified ratings, lifetime statistics, and earned title progress")

Reset()
local sourceOnly = Copy(source)
sourceOnly.seasonKey = "pvp-40"
sourceOnly.classFilename = ""
sourceOnly.recoveredFromHistory = true
WarbandRatingsDB.seasons["pvp-40"] = { seasonKey = "pvp-40", archived = true, characters = { ["Oldname-Realm"] = sourceOnly } }
local archivedNamesake = Character("Newname", "Player-1-other", 3)
archivedNamesake.seasonKey = "pvp-39"
archivedNamesake.classFilename = "MAGE"
WarbandRatingsDB.seasons["pvp-39"] = { seasonKey = "pvp-39", archived = true, characters = { ["Newname-Realm"] = archivedNamesake } }
assert(Identity.ReviewNamedMerge("Oldname-Realm"), "an unrelated archived namesake and missing class on older history must not block review")
StaticPopupDialogs[dialog.key].OnHide(dialog)
assert(Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))
local recoveredSeason = WarbandRatingsDB.seasons["pvp-40"].characters["Newname-Realm"]
assert(recoveredSeason and recoveredSeason.seasonKey == "pvp-40" and recoveredSeason.guid == playerGUID
    and recoveredSeason.classFilename == "WARRIOR"
    and recoveredSeason.specPVPStats[71].soloShuffle.ownerCharacterKey == "Newname-Realm",
    "a season known only under the old name must be preserved under the new identity")
assert(WarbandRatingsDB.seasons["pvp-39"].characters["Newname-Realm"] == archivedNamesake,
    "an archived namesake in an unaffected season must stay separate")

-- A real rename can split the saved graph at a match sequence boundary, with
-- the same lifetime HKs and no matching ratings, MMR, or recorded matches.
Reset()
source, target = Character("Oldname", nil, 16), Character("Newname", playerGUID, 36)
source.lastUpdated = 2650
local charactersByName = WarbandRatingsDB.seasons["pvp-42"].characters
charactersByName["Oldname-Realm"], charactersByName["Newname-Realm"] = source, target
local postRenamePoints = {}
for index, point in ipairs(target.series.specs[71].soloShuffle.points) do
    if index >= 17 and index ~= 31 then postRenamePoints[#postRenamePoints + 1] = point end
end
target.series.specs[71].soloShuffle.points = postRenamePoints
target.ratings.hk = source.ratings.hk + 1
assert(#Identity.GetCandidates() == 0, "a continuing sequence alone must not suggest merging distinct entries")
target.ratings.hk = source.ratings.hk
postRenamePoints[1][8] = 18
assert(#Identity.GetCandidates() == 0, "history with no exact sequence handoff must not suggest a rename")
postRenamePoints[1][8] = 17
source.lastUpdated = 2750
assert(#Identity.GetCandidates() == 0, "the first match under the current name must follow the old snapshot")
source.lastUpdated = 2650
source.specPVPStats[71].soloShuffle.seasonTotalsUntrusted = true
assert(#Identity.GetCandidates() == 0, "untrusted counters must not establish a sequence handoff")
source.specPVPStats[71].soloShuffle.seasonTotalsUntrusted = nil

candidates = Identity.GetCandidates()
assert(#candidates == 1 and candidates[1].sourceKey == "Oldname-Realm",
    "a verified match sequence handoff must suggest a rename even without overlapping recorded matches")
assert(Identity.CheckForRename(true), "the handoff should open the existing merge confirmation")
assert(dialog.text:find("Recorded matches continue", 1, true), "the review must explain why it suggested this pair")
assert(charactersByName["Oldname-Realm"] == source, "the suggestion must wait for confirmation before merging")
StaticPopupDialogs[dialog.key].OnAccept(nil, dialog.data)
StaticPopupDialogs[dialog.key].OnHide(dialog)
merged = charactersByName["Newname-Realm"]
assert(charactersByName["Oldname-Realm"] == nil
    and #merged.series.specs[71].soloShuffle.points == 35
    and merged.specPVPStats[71].soloShuffle.seasonPlayed == 36,
    "the confirmed merge must keep both parts of the graph and the current cumulative game total")

Reset()
source.series.specs[71].soloShuffle.points = {}
assert(#Identity.GetCandidates() == 0, "manual review must also work for records with insufficient evidence")
source.guid = "Player-1-other"
assert(not Identity.ReviewNamedMerge("Oldname-Realm"), "an explicit review cannot override a conflicting GUID")
source.guid = nil
assert(not Identity.ReviewNamedMerge("Oldnam-Realm"), "an explicit review requires the exact saved key")
assert(Identity.ReviewNamedMerge("Oldname-Realm"), "the named command should open a confirmation without an automatic match")
assert(dialog.data.sourceKey == "Oldname-Realm" and WarbandRatingsDB.characterMergeBackup == nil
    and WarbandRatingsDB.seasons["pvp-42"].characters["Oldname-Realm"] == source,
    "manual review must leave the named records intact until confirmation")
StaticPopupDialogs[dialog.key].OnHide(dialog)

Reset()
local sourceArchive = Copy(source)
sourceArchive.seasonKey = "pvp-41"
WarbandRatingsDB.seasons["pvp-41"] = { seasonKey = "pvp-41", archived = true, characters = { ["Oldname-Realm"] = sourceArchive } }
target.series.specs[71].soloShuffle.points[1][1] = 1250
assert(Identity.ReviewNamedMerge("Oldname-Realm"))
StaticPopupDialogs[dialog.key].OnAccept(nil, dialog.data)
StaticPopupDialogs[dialog.key].OnHide(dialog)
assert(WarbandRatingsDB.seasons["pvp-42"].characters["Oldname-Realm"] == source
    and WarbandRatingsDB.seasons["pvp-42"].characters["Newname-Realm"] == target
    and WarbandRatingsDB.seasons["pvp-41"].characters["Oldname-Realm"] == sourceArchive
    and not WarbandRatingsDB.characterMergeBackup,
    "conflicting timestamps for one game number must abort the whole merge, including other seasons")

Reset()
WarbandRatingsDB.storageMigrationError = "failed"
assert(#Identity.GetCandidates() == 0 and not Identity.Merge("Oldname-Realm", "Newname-Realm", playerGUID))

print("character rename suggestion and merge tests passed")
