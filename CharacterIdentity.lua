local _, ns = ...
ns.CharacterIdentity = {}
local Identity = ns.CharacterIdentity
local Database, History, Utils = ns.Database, ns.History, ns.Utils
-- luacheck: globals StaticPopupDialogs StaticPopup_Show

local POPUP_KEY = "WARBANDRATINGS_CHARACTER_RENAME"
local shownPairs = {}
local popupOpen = false
local COUNTERS = { "seasonBest", "seasonPlayed", "seasonWon", "roundsSeasonPlayed", "roundsSeasonWon" }

local function Copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = Copy(child) end
    return result
end

local function FillMissing(target, source)
    for key, value in pairs(source or {}) do
        if target[key] == nil then
            target[key] = Copy(value)
        elseif type(value) == "table" and type(target[key]) == "table" then
            FillMissing(target[key], value)
        end
    end
end

local function CurrentIdentity()
    local name = UnitName and UnitName("player")
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
        or GetRealmName and GetRealmName():gsub("%s", "")
    local guid = UnitGUID and UnitGUID("player")
    if not name or not realm or not guid then return nil end
    return Utils.CharKey(name, realm), name, realm, guid
end

local function CanReview()
    if not Database.IsStorageReady() or (InCombatLockdown and InCombatLockdown()) then return false end
    local inInstance, instanceType
    if IsInInstance then inInstance, instanceType = IsInInstance() end
    return not (inInstance and (instanceType == "arena" or instanceType == "pvp"))
end

local function KnownClass(character)
    local class = character and character.classFilename
    if class and class ~= "" then return class end
end

local function GetPair(sourceKey, targetKey, realm, guid)
    if not Database.IsStorageReady() or not sourceKey or sourceKey == targetKey then return nil end
    local pair = {}
    local targetFound = false
    local targetClass = UnitClass and select(2, UnitClass("player"))
    for seasonKey, season in pairs(WarbandRatingsDB.seasons or {}) do
        local characters = season.characters or {}
        local source, target = characters[sourceKey], characters[targetKey]
        local targetMatches = target and (not target.guid or target.guid == guid)
        if source then
            if not Database.GetSeasonCharacters(seasonKey)[sourceKey] then return nil end
            if source.realm ~= realm or (source.guid and source.guid ~= guid) then return nil end
            if target and not targetMatches then return nil end
            pair[#pair + 1] = { seasonKey = seasonKey, source = source, target = target }
        end
        -- A namesake in a season we won't merge cannot establish the target's class.
        if targetMatches and (source or Database.GetSeasonCharacters(seasonKey)[targetKey]) then
            targetFound = true
            local class = KnownClass(target)
            if class and (source or target.guid == guid) then
                if targetClass and targetClass ~= class then return nil end
                targetClass = class
            end
        end
    end
    if not targetFound or not targetClass then return nil end

    local sourceVerified = false
    for _, entry in ipairs(pair) do
        local class = KnownClass(entry.source)
        if class and class ~= targetClass then return nil end
        if class == targetClass or entry.source.guid == guid then sourceVerified = true end
    end
    if sourceVerified then return pair, targetClass end
end

local function ForEachBracket(character, callback)
    for key, stats in pairs(character.pvpStats or {}) do
        callback(key, nil, stats, character.ratings and character.ratings[key], character.lastMMR and character.lastMMR[key])
    end
    for specID, brackets in pairs(character.specPVPStats or {}) do
        for key, stats in pairs(brackets) do
            local ratings = character.specRatings and character.specRatings[specID]
            local mmrs = character.specLastMMR and character.specLastMMR[specID]
            callback(key, specID, stats, ratings and ratings[key], mmrs and mmrs[key])
        end
    end
end

local function BracketStats(character, key, specID)
    if specID then return character.specPVPStats and character.specPVPStats[specID] and character.specPVPStats[specID][key] end
    return character.pvpStats and character.pvpStats[key]
end

local function MatchingPoints(source, target)
    local count = 0
    local function Compare(a, b)
        local known = {}
        local function Key(point)
            return table.concat({ point[1] or 0, point[2] or 0, point[3] or 0, point[6] or -1,
                point[10] or 0 }, ":")
        end
        for _, point in ipairs(a and a.points or {}) do known[Key(point)] = point end
        for _, point in ipairs(b and b.points or {}) do
            local key = Key(point)
            local previous = known[key]
            if previous and ((tonumber(previous[8]) or 0) <= 0 or (tonumber(point[8]) or 0) <= 0 or previous[8] == point[8]) then
                count, known[key] = count + 1, nil
            end
        end
    end
    local a, b = source.series or {}, target.series or {}
    for key, series in pairs(a.global or {}) do Compare(series, b.global and b.global[key]) end
    for specID, brackets in pairs(a.specs or {}) do
        for key, series in pairs(brackets) do Compare(series, b.specs and b.specs[specID] and b.specs[specID][key]) end
    end
    return count
end

local function Evidence(source, target, sourceKey, targetKey)
    if (tonumber(source.lastUpdated) or 0) > (tonumber(target.lastUpdated) or 0) then return nil end
    local oldHK, newHK = tonumber(source.ratings and source.ratings.hk) or 0, tonumber(target.ratings and target.ratings.hk) or 0
    local fingerprints, progressed, contradiction, continuingHistory = 0, false, false, false
    ForEachBracket(source, function(key, specID, oldStats, oldRating, oldMMR)
        local newStats = BracketStats(target, key, specID)
        if not History.IsPVPStatsTrusted(oldStats, sourceKey, specID)
            or not History.IsPVPStatsTrusted(newStats, targetKey, specID) then return end
        if not continuingHistory and oldHK > 0 and oldHK == newHK then
            continuingHistory = History.HasContinuingMatchHistory(source, target, key, specID, oldStats.seasonPlayed, newStats.seasonPlayed)
        end
        for _, field in ipairs({ "seasonPlayed", "seasonWon", "roundsSeasonPlayed", "roundsSeasonWon" }) do
            if oldStats[field] ~= nil and newStats[field] ~= nil then
                local old, new = tonumber(oldStats[field]) or 0, tonumber(newStats[field]) or 0
                if old > new then contradiction = true end
                if new > old then progressed = true end
            end
        end
        local ratings = specID and target.specRatings and target.specRatings[specID] or target.ratings
        local mmrs = specID and target.specLastMMR and target.specLastMMR[specID] or target.lastMMR
        if (tonumber(oldRating) or 0) > 0 and (tonumber(oldMMR) or 0) > 0
            and oldRating == (ratings and ratings[key]) and oldMMR == (mmrs and mmrs[key])
            and (tonumber(oldStats.seasonPlayed) or 0) > 0
            and oldStats.seasonPlayed == newStats.seasonPlayed
            and oldStats.seasonWon == newStats.seasonWon
        then
            fingerprints = fingerprints + 1
        end
    end)
    if contradiction then return nil, true end
    local overlap = MatchingPoints(source, target)
    local lifetimeConsistent = oldHK > 0 and newHK >= oldHK
    local sameGUID = source.guid and source.guid == target.guid
    if not sameGUID and overlap < 2 and not continuingHistory and not (fingerprints >= 2 and progressed and lifetimeConsistent) then
        return nil
    end
    local reason
    if sameGUID then
        reason = "Both entries have the same character ID."
    elseif overlap >= 2 then
        reason = "Both entries share recorded matches."
    elseif continuingHistory then
        reason = "Recorded matches continue under the current name."
    else
        reason = "Ratings match across multiple PvP brackets."
    end
    return { reason = reason, score = (sameGUID and 1000 or 0) + math.min(overlap, 100) + fingerprints * 3 + (continuingHistory and 2 or 0) }
end

function Identity.GetCandidates(includeDismissed)
    local targetKey, _, realm, guid = CurrentIdentity()
    if not targetKey or not Database.IsStorageReady() then return {} end
    local dismissed = Database.GetSettings().dismissedCharacterRenames
    dismissed = type(dismissed) == "table" and dismissed[guid] or nil
    local keys, candidates = {}, {}
    for _, season in pairs(WarbandRatingsDB.seasons or {}) do
        for key in pairs(season.characters or {}) do keys[key] = true end
    end
    for sourceKey in pairs(keys) do
        if includeDismissed or not (type(dismissed) == "table" and dismissed[sourceKey]) then
            local pair, targetClass = GetPair(sourceKey, targetKey, realm, guid)
            local best, rejected
            for _, entry in ipairs(pair or {}) do
                if entry.target then
                    local evidence, contradiction = Evidence(entry.source, entry.target, sourceKey, targetKey)
                    if contradiction then rejected = true end
                    if evidence and (not best or evidence.score > best.score) then best = evidence end
                end
            end
            if best and not rejected then
                best.sourceKey, best.targetKey, best.guid = sourceKey, targetKey, guid
                best.classFilename = targetClass
                candidates[#candidates + 1] = best
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.sourceKey < b.sourceKey
    end)
    return candidates
end

local function MergeStats(older, newer, sourceKey, targetKey, specID)
    if not older and not newer then return nil end
    local result = Copy(newer or older)
    FillMissing(result, older)
    local function Trusted(stats)
        return History.IsPVPStatsTrusted(stats, stats and stats.ownerCharacterKey == sourceKey and sourceKey or targetKey, specID)
    end
    if older and Trusted(older) and newer and not Trusted(newer) then result = Copy(older) end
    if newer and Trusted(newer) and older and not Trusted(older) then result = Copy(newer) end
    if older and newer and Trusted(older) and Trusted(newer) then
        for _, field in ipairs(COUNTERS) do
            result[field] = math.max(tonumber(older[field]) or 0, tonumber(newer[field]) or 0)
        end
        if (tonumber(older.seasonMostPlayedSpecCount) or 0) > (tonumber(newer.seasonMostPlayedSpecCount) or 0) then
            result.seasonMostPlayedSpecCount, result.seasonMostPlayedSpecID = older.seasonMostPlayedSpecCount, older.seasonMostPlayedSpecID
        end
    end
    if result.ownerCharacterKey == sourceKey then result.ownerCharacterKey = targetKey end
    return result
end

local function MergeCharacter(source, target, sourceKey, targetKey, name, realm, guid)
    local older, newer = source, target
    if not target or (tonumber(source.lastUpdated) or 0) > (tonumber(target.lastUpdated) or 0) then older, newer = target, source end
    older = older or {}
    local result = Copy(newer)
    FillMissing(result, older)
    result.name, result.realm, result.guid = name, realm, guid
    result.ratings, result.specRatings = result.ratings or {}, result.specRatings or {}
    for _, column in ipairs(Database.GLOBAL_COLUMNS) do
        if column.statID then
            result.ratings[column.key] = math.max(tonumber(result.ratings[column.key]) or 0,
                tonumber(older.ratings and older.ratings[column.key]) or 0)
            for _, detail in ipairs(column.details or {}) do
                result.ratings[detail.key] = math.max(tonumber(result.ratings[detail.key]) or 0,
                    tonumber(older.ratings and older.ratings[detail.key]) or 0)
            end
        end
    end
    for feature, progress in pairs(older.titleProgress or {}) do
        local latest = result.titleProgress and result.titleProgress[feature]
        if latest and progress.achievementID == latest.achievementID then
            latest.quantity = math.max(tonumber(progress.quantity) or 0, tonumber(latest.quantity) or 0)
        end
    end
    result.pvpStats, result.specPVPStats = {}, {}
    local function MergeBracketMap(oldMap, newMap, specID)
        local merged, keys = {}, {}
        for key in pairs(oldMap or {}) do keys[key] = true end
        for key in pairs(newMap or {}) do keys[key] = true end
        for key in pairs(keys) do merged[key] = MergeStats(oldMap and oldMap[key], newMap and newMap[key], sourceKey, targetKey, specID) end
        return merged
    end
    result.pvpStats = MergeBracketMap(older.pvpStats, newer.pvpStats)
    local specKeys = {}
    for specID in pairs(older.specPVPStats or {}) do specKeys[specID] = true end
    for specID in pairs(newer.specPVPStats or {}) do specKeys[specID] = true end
    for specID in pairs(specKeys) do
        result.specPVPStats[specID] = MergeBracketMap(
            older.specPVPStats and older.specPVPStats[specID], newer.specPVPStats and newer.specPVPStats[specID], specID)
    end
    -- If one entry never received a fresh API response, its zero placeholder
    -- rating must not replace the other entry's verified bracket snapshot.
    for key, stats in pairs(result.pvpStats) do
        if stats.rating ~= nil then result.ratings[key] = stats.rating end
    end
    for specID, brackets in pairs(result.specPVPStats) do
        result.specRatings[specID] = result.specRatings[specID] or {}
        for key, stats in pairs(brackets) do
            if stats.rating ~= nil then result.specRatings[specID][key] = stats.rating end
        end
    end
    result.series = { global = {}, specs = {} }
    local function MergeSeriesMaps(oldMap, newMap, output)
        local keys = {}
        for key in pairs(oldMap or {}) do keys[key] = true end
        for key in pairs(newMap or {}) do keys[key] = true end
        for key in pairs(keys) do
            local series, reason = History.MergeRenameSeries(oldMap and oldMap[key], newMap and newMap[key])
            if not series then return false, reason end
            output[key] = series
        end
        return true
    end
    local a, b = older.series or {}, newer.series or {}
    local ok, reason = MergeSeriesMaps(a.global, b.global, result.series.global)
    if not ok then return nil, reason end
    specKeys = {}
    for specID in pairs(a.specs or {}) do specKeys[specID] = true end
    for specID in pairs(b.specs or {}) do specKeys[specID] = true end
    for specID in pairs(specKeys) do
        result.series.specs[specID] = {}
        ok, reason = MergeSeriesMaps(a.specs and a.specs[specID], b.specs and b.specs[specID], result.series.specs[specID])
        if not ok then return nil, reason end
    end
    return result
end

function Identity.Merge(sourceKey, expectedTargetKey, expectedGUID)
    if not CanReview() then return false, "Merge after leaving combat or the battleground." end
    local targetKey, name, realm, guid = CurrentIdentity()
    if not targetKey or targetKey ~= expectedTargetKey or guid ~= expectedGUID then
        return false, "The logged-in character changed. Review the merge again."
    end
    local pair, targetClass = GetPair(sourceKey, targetKey, realm, guid)
    if not pair then return false, "The entries no longer match, or have conflicting character IDs." end
    local staged, backup = {}, { sourceKey = sourceKey, targetKey = targetKey, guid = guid, createdAt = time(), seasons = {} }
    for _, entry in ipairs(pair) do
        local merged, reason = MergeCharacter(entry.source, entry.target, sourceKey, targetKey, name, realm, guid)
        if not merged then return false, reason end
        merged.classFilename = targetClass
        staged[entry.seasonKey] = merged
        backup.seasons[entry.seasonKey] = { source = Copy(entry.source), target = Copy(entry.target) }
    end
    local history = WarbandRatingsDB.history or {}
    local sessions = history.lastSessions or {}
    backup.sourceSession, backup.targetSession = Copy(sessions[sourceKey]), Copy(sessions[targetKey])
    WarbandRatingsDB.characterMergeBackup = backup
    for seasonKey, character in pairs(staged) do
        local characters = WarbandRatingsDB.seasons[seasonKey].characters
        characters[targetKey], characters[sourceKey] = character, nil
    end
    if sessions[sourceKey] then
        if not sessions[targetKey] or (sessions[sourceKey].endTime or 0) > (sessions[targetKey].endTime or 0) then
            sessions[targetKey] = sessions[sourceKey]
        end
        sessions[sourceKey] = nil
    end
    return true
end

function Identity.Dismiss(sourceKey, guid)
    local settings = Database.GetSettings()
    if type(settings.dismissedCharacterRenames) ~= "table" then settings.dismissedCharacterRenames = {} end
    if type(settings.dismissedCharacterRenames[guid]) ~= "table" then settings.dismissedCharacterRenames[guid] = {} end
    settings.dismissedCharacterRenames[guid][sourceKey] = true
end

local function Message(text)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage((ns.DISPLAY_NAME or "Warband PvP Companion") .. ": " .. text) end
end

local function ColoredText(text, color)
    return string.format("|cff%02x%02x%02x%s|r", math.floor(color[1] * 255 + 0.5),
        math.floor(color[2] * 255 + 0.5), math.floor(color[3] * 255 + 0.5), text)
end

local function OffsetReviewText(dialog)
    local fontString = dialog:GetTextFontString()
    local points = {}
    for index = 1, fontString:GetNumPoints() do points[index] = { fontString:GetPoint(index) } end
    dialog.renameOriginalTextPoints = points
    fontString:ClearAllPoints()
    for _, point in ipairs(points) do
        fontString:SetPoint(point[1], point[2], point[3], point[4], point[5] - 8)
    end
end

local function OffsetReviewButtons(dialog)
    local buttons, originals = {}, {}
    for index = 1, 3 do buttons[dialog:GetButton(index)] = true end
    for button in pairs(buttons) do
        local points = {}
        for index = 1, button:GetNumPoints() do points[index] = { button:GetPoint(index) } end
        originals[#originals + 1] = { button = button, points = points }
        button:ClearAllPoints()
        for _, point in ipairs(points) do
            -- Buttons anchored to another button follow the row's movement.
            local offset = buttons[point[2]] and 0 or 6
            button:SetPoint(point[1], point[2], point[3], point[4], point[5] + offset)
        end
    end
    dialog.renameOriginalButtonPoints = originals
end

local function ShowFusionIcon(dialog, color)
    local icon = dialog.renameFusionIcon
    if not icon then
        icon = CreateFrame("Frame", nil, dialog)
        icon:SetSize(76, 76)
        icon:SetPoint("TOPRIGHT", dialog, "TOPRIGHT", -26, -54)
        icon:EnableMouse(false)
        icon.lines = {}
        local function Segment(x1, y1, x2, y2, alpha)
            for layer = 1, 2 do
                local line = icon:CreateLine(nil, layer == 1 and "ARTWORK" or "OVERLAY")
                line:SetThickness(layer == 1 and 7 or 2)
                line:SetStartPoint("BOTTOMLEFT", icon, x1, y1)
                line:SetEndPoint("BOTTOMLEFT", icon, x2, y2)
                icon.lines[#icon.lines + 1] = { line = line, alpha = layer == 1 and alpha * 0.12 or alpha }
            end
        end
        local function Diamond(x, y, radius, alpha)
            Segment(x - radius, y, x, y + radius, alpha)
            Segment(x, y + radius, x + radius, y, alpha)
            Segment(x + radius, y, x, y - radius, alpha)
            Segment(x, y - radius, x - radius, y, alpha)
        end
        Segment(17, 59, 28, 59, 0.75)
        Segment(28, 59, 43, 38, 0.75)
        Segment(17, 17, 28, 17, 0.75)
        Segment(28, 17, 43, 38, 0.75)
        Segment(43, 38, 56, 38, 0.90)
        Diamond(11, 59, 6, 0.70)
        Diamond(11, 17, 6, 0.70)
        Diamond(65, 38, 9, 1)
        dialog.renameFusionIcon = icon
    end
    for _, entry in ipairs(icon.lines) do
        entry.line:SetColorTexture(color[1], color[2], color[3], entry.alpha)
    end
    -- Keep the ornament out of the text on unusually long character/realm names.
    local fontString = dialog:GetTextFontString()
    local textLeft, iconLeft = fontString:GetLeft(), icon:GetLeft()
    if textLeft and iconLeft and textLeft + fontString:GetStringWidth() + 12 > iconLeft then
        icon:Hide()
    else
        icon:Show()
    end
end

function Identity.Review(candidate)
    if not CanReview() or not candidate or not StaticPopupDialogs or not StaticPopup_Show then return false end
    StaticPopupDialogs[POPUP_KEY] = {
        text = "%s",
        button1 = "Merge", button2 = "Later", button3 = "Not the same",
        OnAccept = function(_, data)
            local merged, reason = Identity.Merge(data.sourceKey, data.targetKey, data.guid)
            if merged then
                if ns.UI then
                    if ns.UI.RefreshTable then ns.UI.RefreshTable() end
                    if ns.UI.RefreshHistoryGraph then ns.UI.RefreshHistoryGraph() end
                end
                Message("Merged " .. data.sourceKey .. " into " .. data.targetKey .. ".")
            else
                Message(reason)
            end
        end,
        OnAlt = function(_, data) Identity.Dismiss(data.sourceKey, data.guid) end,
        OnShow = function(dialog)
            local fontString = dialog:GetTextFontString()
            dialog.renameOriginalJustifyH = fontString:GetJustifyH()
            fontString:SetJustifyH("LEFT")
        end,
        OnHide = function(dialog)
            -- StaticPopup frames are shared with Blizzard and other addons.
            if dialog and dialog.renameFusionIcon then dialog.renameFusionIcon:Hide() end
            if dialog and dialog.renameOriginalButtonPoints then
                for _, original in ipairs(dialog.renameOriginalButtonPoints) do
                    original.button:ClearAllPoints()
                    for _, point in ipairs(original.points) do
                        original.button:SetPoint(point[1], point[2], point[3], point[4], point[5])
                    end
                end
                dialog.renameOriginalButtonPoints = nil
            end
            if dialog and dialog.renameOriginalTextPoints then
                local fontString = dialog:GetTextFontString()
                fontString:ClearAllPoints()
                for _, point in ipairs(dialog.renameOriginalTextPoints) do
                    fontString:SetPoint(point[1], point[2], point[3], point[4], point[5])
                end
                dialog.renameOriginalTextPoints = nil
            end
            if dialog and dialog.renameOriginalJustifyH then
                dialog:GetTextFontString():SetJustifyH(dialog.renameOriginalJustifyH)
                dialog.renameOriginalJustifyH = nil
            end
            popupOpen = false
        end,
        timeout = 0, whileDead = true, hideOnEscape = true, wide = true,
    }
    local theme = ns.HelperPanel and ns.HelperPanel.GetTheme()
    local titleColor = theme and theme.title or { 0.970, 0.820, 0.450 }
    local mutedColor = theme and theme.muted or { 0.560, 0.600, 0.650 }
    local classColor = { 1, 1, 1 }
    if candidate.classFilename and Utils.GetClassColor then
        classColor = { Utils.GetClassColor(candidate.classFilename) }
    end
    local text = ColoredText("Possible character rename", titleColor)
        .. "\n\n" .. ColoredText("Old name", mutedColor) .. "\n" .. ColoredText(candidate.sourceKey, classColor)
        .. "\n\n" .. ColoredText("Current name", mutedColor) .. "\n" .. ColoredText(candidate.targetKey, classColor)
        .. (candidate.reason and "\n\n" .. candidate.reason or "")
        .. "\n\nAre these the same character?"
        .. "\nProgression and history will be kept."
    local dialog = StaticPopup_Show(POPUP_KEY, text, nil, candidate)
    if dialog then
        OffsetReviewText(dialog)
        OffsetReviewButtons(dialog)
        ShowFusionIcon(dialog, classColor)
        popupOpen, shownPairs[candidate.sourceKey .. ":" .. candidate.guid] = true, true
    end
    return dialog ~= nil
end

function Identity.ReviewNamedMerge(sourceKey)
    if not Database.IsStorageReady() then return false, "Saved character data is unavailable." end
    if not CanReview() then return false, "Review the merge outside combat and PvP instances." end
    if popupOpen then return false, "Close the open rename review before starting another." end
    if type(sourceKey) ~= "string" or not sourceKey:match("^[^%s-]+%-%S+$") then
        return false, "Use /wpc merge Oldname-Realm with the exact spelling from the ratings list."
    end

    local targetKey, _, realm, guid = CurrentIdentity()
    if not targetKey then return false, "Log into the renamed character before reviewing a merge." end
    if sourceKey == targetKey then return false, "Enter the old Name-Realm instead of your current name." end
    local pair, targetClass = GetPair(sourceKey, targetKey, realm, guid)
    if not pair then
        return false, "Cannot review that pair. Check the exact old Name-Realm and log into the renamed character."
    end

    if Identity.Review({ sourceKey = sourceKey, targetKey = targetKey, guid = guid, classFilename = targetClass }) then return true end
    return false, "The merge review could not open. Close other dialogs and try again."
end

function Identity.CheckForRename(force)
    if not CanReview() or popupOpen then return false end
    for _, candidate in ipairs(Identity.GetCandidates(force)) do
        if force or not shownPairs[candidate.sourceKey .. ":" .. candidate.guid] then
            return Identity.Review(candidate)
        end
    end
    return false
end
