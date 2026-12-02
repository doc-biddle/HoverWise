-- HoverWise: more useful tooltips.
--  * tooltips follow the cursor, at the size and background opacity you choose,
--  * unit tooltips: class colours, a level line coloured by difficulty, health numbers, the unit's target and its
--    target's target, who in your group targets it, guild rank, and your standing with its faction,
--  * ore veins, herbs, beasts and lockboxes show the skill they need, coloured against yours, when you have that
--    profession; recipes show theirs always,
--  * damage spells show whether they beat your equipped wand, per second of casting,
--  * the game's own "Sell Price" line can be hidden, always or only when another addon shows vendor prices.
--
-- Only hooks are used (hooksecurefunc, HookScript and the tooltip data post-calls): no Blizzard function is replaced.

local ADDON = ...

local DEFAULTS = {
	anchor = true,         -- tooltips follow the cursor
	anchorUI = true,       -- interface tooltips (skills, buttons) too, not only the game world
	offsetX = 0,
	offsetY = 0,
	scale = 100,           -- tooltip size, percent
	opacity = 100,         -- background opacity, percent of Blizzard's
	classColors = true,    -- player names in class colours
	border = true,         -- border tinted by class (players) or reaction (everything else)
	levelColor = true,     -- level line coloured by difficulty, with elite and rare marked
	healthText = true,     -- health numbers on the health bar
	hideHealthBar = false, -- no health bar at all
	target = true,         -- "Target: <name>"
	targetTarget = true,   -- "Target: <name> > <its target>"
	targetedBy = true,     -- "Targeted by: <group members>"
	rank = true,           -- guild rank for members of your own guild
	rankAll = false,       -- guild rank for every guild
	faction = true,        -- your standing with an NPC's faction
	profession = true,     -- required profession level on nodes and corpses
	skinLiving = true,     -- skinning level on living beasts too
	recipes = true,        -- recipe skill coloured against yours, with known / learnable
	lockpicking = true,    -- lockpicking level on lockboxes and junkboxes
	wandCompare = true,    -- damage spells: compare damage per second of casting with your wand
	vendorPrice = "always", -- the game's "Sell Price" line: "always", "auto" (not when another addon shows it) or "never"
}

local function DB()
	HoverWiseDB = HoverWiseDB or {}
	local db = HoverWiseDB
	for k, v in pairs(DEFAULTS) do
		if db[k] == nil then db[k] = v end
	end
	return db
end

-- Helpers ------------------------------------------------------------------------------------------------------

-- Values the game keeps secret from addons (some health and unit values, in some situations) can be shown but not
-- compared or calculated with.
local function Secret(v)
	return issecretvalue ~= nil and issecretvalue(v) == true
end

-- A value the game returned, or nil when it is secret (it can't be tested or compared then).
local function Plain(v)
	if Secret(v) then return nil end
	return v
end

-- Runs a feature without letting its errors break the tooltip; each different error is printed once per session
-- and passed to the game's error handler (so error-collecting addons such as BugSack see it), from inside the
-- failing call so the handler still sees where it happened.
local reported = {}
local function OnError(err)
	local message = tostring(err)
	if not reported[message] then
		reported[message] = true
		print("|cff40c0ffHoverWise|r error (shown once): " .. message)
		local handler = geterrorhandler and geterrorhandler()
		if handler then pcall(handler, message) end
	end
	return err
end
local function Try(fn, ...)
	local n, args = select("#", ...), { ... }
	local ok, a, b = xpcall(function() return fn(unpack(args, 1, n)) end, OnError)
	if ok then return a, b end
end

-- Whether two unit tokens are the same unit. Falls back to comparing GUIDs when the game keeps the answer secret.
local function SameUnit(a, b)
	local ok, same = pcall(UnitIsUnit, a, b)
	if ok and not Secret(same) then return same and true or false end
	local ga, gb = UnitGUID(a), UnitGUID(b)
	if ga and gb and not Secret(ga) and not Secret(gb) then return ga == gb end
	return false
end

local function Hex(r, g, b)
	return ("|cff%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local function ClassColor(unit)
	if not Plain(UnitIsPlayer(unit)) then return nil end
	local _, class = UnitClass(unit)
	class = Plain(class)
	return class and (CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS)[class]
end

local function ReactionColor(unit)
	local reaction = Plain(UnitReaction(unit, "player"))
	return reaction and FACTION_BAR_COLORS and FACTION_BAR_COLORS[reaction]
end

-- A unit's name in its class colour (players) or reaction colour (everything else).
local function ColoredName(unit)
	if not Plain(UnitExists(unit)) then return nil end
	local name = Plain(UnitName(unit))
	if not name then return nil end
	if SameUnit(unit, "player") then return "|cffff4040>> You <<|r" end
	local c = ClassColor(unit) or ReactionColor(unit)
	if c then return Hex(c.r, c.g, c.b) .. name .. "|r" end
	return name
end

local function Line(tooltip, i)
	local name = tooltip:GetName()
	return name and _G[name .. "TextLeft" .. i]
end

local function FindLine(tooltip, test, from)
	for i = from or 1, tooltip:NumLines() do
		local fs = Line(tooltip, i)
		local text = fs and fs:GetText()
		if text and not Secret(text) and test(text) then return fs, i end
	end
end

-- Your rank in a skill, by name (nil if you don't have it).
local function SkillRank(name)
	-- This client: C_SkillInfo, one table per line ({ name, rank, maxRank, isHeader, skillID, ... }).
	local SI = C_SkillInfo
	if SI and SI.GetNumSkillLines and SI.GetSkillLineInfo then
		for i = 1, SI.GetNumSkillLines() do
			local info = SI.GetSkillLineInfo(i)
			if info and not info.isHeader and info.name == name then return info.rank end
		end
		return nil
	end
	-- Other clients: the old globals.
	if GetNumSkillLines and GetSkillLineInfo then
		for i = 1, GetNumSkillLines() do
			local skill, isHeader, _, rank = GetSkillLineInfo(i)
			if not isHeader and skill == name then return rank end
		end
	end
	return nil
end

-- Gathering colours: red can't, orange always gives a skill-up, yellow usually, green rarely, grey never.
local function SkillColor(rank, need)
	if not rank or rank < need then return "|cffff2020" end
	if rank < need + 25 then return "|cffff8040" end
	if rank < need + 50 then return "|cffffff00" end
	if rank < need + 100 then return "|cff40bf40" end
	return "|cff808080"
end

local function SkillText(profession, need, unsure)
	return SkillColor(SkillRank(profession), need) .. profession .. " " .. need .. (unsure and " ?" or "") .. "|r"
end

-- Looks ---------------------------------------------------------------------------------------------------------

-- Tooltips that would go to the default corner spot follow the cursor instead.
if GameTooltip_SetDefaultAnchor then
	hooksecurefunc("GameTooltip_SetDefaultAnchor", function(tooltip, parent)
		local db = DB()
		if not db.anchor or not tooltip or not parent then return end
		local overWorld = WorldFrame.IsMouseMotionFocus and WorldFrame:IsMouseMotionFocus()
		if not overWorld and not db.anchorUI then return end
		tooltip:SetOwner(parent, "ANCHOR_CURSOR_RIGHT", db.offsetX, db.offsetY)
	end)
end

local defaultCenter, defaultBorder

local function NineSlice(tooltip)
	local ns = tooltip.NineSlice
	if ns and ns.SetCenterColor and ns.GetCenterColor then return ns end
end

-- Size and background opacity, put back each time the tooltip shows (Blizzard restyles it then).
local function ApplyLooks(tooltip)
	local db = DB()
	tooltip:SetScale(db.scale / 100)
	local ns = NineSlice(tooltip)
	if ns then
		local r, g, b, a = ns:GetCenterColor()
		if r and not defaultCenter then defaultCenter = { r, g, b, a or 1 } end
		if defaultCenter then
			ns:SetCenterColor(defaultCenter[1], defaultCenter[2], defaultCenter[3], defaultCenter[4] * db.opacity / 100)
		end
	end
end

local function SetBorder(tooltip, c)
	local ns = NineSlice(tooltip)
	if not (ns and ns.SetBorderColor) then return end
	if not defaultBorder and ns.GetBorderColor then
		local r, g, b, a = ns:GetBorderColor()
		if r then defaultBorder = { r, g, b, a or 1 } end
	end
	if c then
		ns:SetBorderColor(c.r, c.g, c.b, 1)
	elseif defaultBorder then
		ns:SetBorderColor(unpack(defaultBorder))
	end
end

-- Units ---------------------------------------------------------------------------------------------------------

local TARGET = (TARGET or "Target") .. ": "
local TARGETED_BY = "Targeted by: "

local function StyleName(tooltip, unit)
	local db = DB()
	local c = ClassColor(unit)
	if db.classColors and c then
		local fs = Line(tooltip, 1)
		if fs then fs:SetTextColor(c.r, c.g, c.b) end
	end
	if db.border then SetBorder(tooltip, c or ReactionColor(unit)) end
end

local CLASSIFICATION = {
	elite = ELITE or "Elite",
	rareelite = "Rare " .. (ELITE or "Elite"),
	rare = "Rare",
	worldboss = BOSS or "Boss",
}

-- "Level 24" becomes a difficulty-coloured "Level 24 Elite".
local function StyleLevel(tooltip, unit)
	if not DB().levelColor then return end
	local levelWord = LEVEL or "Level"
	local fs = FindLine(tooltip, function(text) return text:find(levelWord, 1, true) == 1 end, 2)
	if not fs then return end
	local raw = UnitLevel(unit)
	if Secret(raw) then return end   -- the game's own line already shows it; ours would read "??"
	local level = raw
	local c
	if level and level > 0 then
		c = (GetCreatureDifficultyColor or GetQuestDifficultyColor)(level)
	else
		c = { r = 1, g = 0.1, b = 0.1 }
	end
	local text = fs:GetText()
	local shown = level and level > 0 and tostring(level) or "??"
	text = text:gsub("^(" .. levelWord .. "%s+)(%S+)", function(word) return word .. Hex(c.r, c.g, c.b) .. shown .. "|r" end, 1)
	local classification = UnitClassification and Plain(UnitClassification(unit))
	local class = classification and CLASSIFICATION[classification]
	if class and not text:find(class, 1, true) then
		text = text:gsub("^(" .. levelWord .. "%s+%S+)", "%1 |cffffd100" .. class .. "|r", 1)
	end
	fs:SetText(text)
end

local function AddGuildRank(tooltip, unit)
	local db = DB()
	if not db.rank or not Plain(UnitIsPlayer(unit)) then return end
	local guild, rank = GetGuildInfo(unit)
	guild, rank = Plain(guild), Plain(rank)
	if not (guild and rank) then return end
	if not db.rankAll and guild ~= GetGuildInfo("player") then return end
	local fs = FindLine(tooltip, function(text) return text:find(guild, 1, true) ~= nil end)
	if fs and not fs:GetText():find(rank, 1, true) then
		fs:SetText(fs:GetText() .. " |cffaaaaaa- " .. rank .. "|r")
	end
end

-- Your reputation, by faction name. Rebuilt when it changes.
local standings
local function Standings()
	if standings then return standings end
	standings = {}
	if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
		for i = 1, C_Reputation.GetNumFactions() do
			local f = C_Reputation.GetFactionDataByIndex(i)
			if f and f.name and not f.isHeader then standings[f.name] = f.reaction end
		end
	elseif GetNumFactions and GetFactionInfo then
		for i = 1, GetNumFactions() do
			local name, _, standing, _, _, _, _, _, isHeader = GetFactionInfo(i)
			if name and not isHeader then standings[name] = standing end
		end
	end
	return standings
end

-- "Orgrimmar" becomes "Orgrimmar - Honored", in the standing's colour.
local function AddFaction(tooltip, unit)
	if not DB().faction or Plain(UnitIsPlayer(unit)) then return end
	local list = Standings()
	local fs, _ = FindLine(tooltip, function(text) return list[text] ~= nil end, 2)
	if not fs then return end
	local standing = list[fs:GetText()]
	local label = _G["FACTION_STANDING_LABEL" .. standing]
	local c = FACTION_BAR_COLORS and FACTION_BAR_COLORS[standing]
	if label then
		fs:SetText(fs:GetText() .. " - " .. (c and Hex(c.r, c.g, c.b) or "") .. label .. "|r")
	end
end

-- "Target: Grunt > Doc": the unit's target, and that target's own target.
local function TargetText(unit)
	local db = DB()
	if not db.target then return nil end
	local name = ColoredName(unit .. "target")
	if not name then return nil end
	if db.targetTarget then
		local next = ColoredName(unit .. "targettarget")
		if next then name = name .. " |cffaaaaaa>|r " .. next end
	end
	return TARGET .. name
end

-- Members of your party or raid (and you) whose target is the unit.
local function TargetedByText(unit)
	if not DB().targetedBy then return nil end
	local names = {}
	local prefix, count = "party", 0
	if IsInRaid and IsInRaid() then
		prefix, count = "raid", GetNumGroupMembers()
	elseif IsInGroup and IsInGroup() then
		count = GetNumSubgroupMembers and GetNumSubgroupMembers() or 0
	end
	-- "playertarget" doesn't match in this client, so your own target is checked as "target".
	local function Check(member)
		if Plain(UnitExists(member)) and SameUnit(member == "player" and "target" or member .. "target", unit) then names[#names + 1] = ColoredName(member) end
	end
	if prefix == "party" then Check("player") end
	for i = 1, count do Check(prefix .. i) end
	if #names == 0 then return nil end
	return TARGETED_BY .. table.concat(names, ", ")
end

-- Lines that change while the tooltip is up, kept at fixed positions so they can be rewritten in place.
local function SetDynamicLine(tooltip, key, text)
	local index = tooltip[key]
	if index then
		local fs = Line(tooltip, index)
		if not fs then return false end
		local old = fs:GetText()
		if Secret(text) or Secret(old) or old ~= (text or " ") then fs:SetText(text or " "); return not Secret(text) end
	elseif text then
		tooltip:AddLine(text, 1, 1, 1)
		tooltip[key] = tooltip:NumLines()
		return true
	end
	return false
end

local function UpdateDynamic(tooltip, unit)
	local changed = SetDynamicLine(tooltip, "hoverWiseTarget", TargetText(unit))
	changed = SetDynamicLine(tooltip, "hoverWiseTargetedBy", TargetedByText(unit)) or changed
	return changed
end

-- Health numbers on the tooltip's health bar. Creatures often only report a percentage (max 100).
local bar = GameTooltipStatusBar
local function UpdateHealth()
	if not bar or not bar.hoverWiseText then return end
	local unit = GameTooltip.hoverWiseUnit
	if not (DB().healthText and unit and Plain(UnitExists(unit))) then bar.hoverWiseText:SetText("") return end
	local hp, max = UnitHealth(unit), UnitHealthMax(unit)
	if Secret(hp) or Secret(max) then
		-- Can be shown, not worked with: plain numbers, no percentage.
		if not pcall(bar.hoverWiseText.SetFormattedText, bar.hoverWiseText, "%s / %s", hp, max) then bar.hoverWiseText:SetText("") end
		return
	end
	if not max or max <= 0 then bar.hoverWiseText:SetText("") return end
	local pct = math.floor(hp / max * 100 + 0.5)
	if max == 100 then
		bar.hoverWiseText:SetText(pct .. "%")
	else
		local fmt = AbbreviateLargeNumbers or tostring
		bar.hoverWiseText:SetText(fmt(hp) .. " / " .. fmt(max) .. " (" .. pct .. "%)")
	end
end

if bar then
	bar.hoverWiseText = bar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
	bar.hoverWiseText:SetPoint("CENTER", bar, "CENTER", 0, 0)
	bar:HookScript("OnValueChanged", function() Try(UpdateHealth) end)
	bar:HookScript("OnShow", function(self)
		if DB().hideHealthBar then self:Hide() end
	end)
end

-- Professions ---------------------------------------------------------------------------------------------------

-- Skill needed to gather each node, by its name (English client).
local NODES = {
	-- Mining
	["Copper Vein"] = { "Mining", 1 },
	["Tin Vein"] = { "Mining", 65 },
	["Incendicite Mineral Vein"] = { "Mining", 65 },
	["Silver Vein"] = { "Mining", 75 },
	["Ooze Covered Silver Vein"] = { "Mining", 75 },
	["Lesser Bloodstone Deposit"] = { "Mining", 75 },
	["Iron Deposit"] = { "Mining", 125 },
	["Indurium Mineral Vein"] = { "Mining", 150 },
	["Gold Vein"] = { "Mining", 155 },
	["Ooze Covered Gold Vein"] = { "Mining", 155 },
	["Mithril Deposit"] = { "Mining", 175 },
	["Ooze Covered Mithril Deposit"] = { "Mining", 175 },
	["Truesilver Deposit"] = { "Mining", 230 },
	["Ooze Covered Truesilver Deposit"] = { "Mining", 230 },
	["Dark Iron Deposit"] = { "Mining", 230 },
	["Small Thorium Vein"] = { "Mining", 245 },
	["Ooze Covered Thorium Vein"] = { "Mining", 245 },
	["Rich Thorium Vein"] = { "Mining", 275 },
	["Ooze Covered Rich Thorium Vein"] = { "Mining", 275 },
	["Hakkari Thorium Vein"] = { "Mining", 275 },
	["Heavy Thorium Vein"] = { "Mining", 300 },   -- new in WoW Forever (Mount Hyjal)
	["Small Obsidian Chunk"] = { "Mining", 305 },
	["Large Obsidian Chunk"] = { "Mining", 305 },
	-- Herbalism
	["Peacebloom"] = { "Herbalism", 1 },
	["Silverleaf"] = { "Herbalism", 1 },
	["Bloodthistle"] = { "Herbalism", 1 },
	["Earthroot"] = { "Herbalism", 15 },
	["Mageroyal"] = { "Herbalism", 50 },
	["Briarthorn"] = { "Herbalism", 70 },
	["Stranglekelp"] = { "Herbalism", 85 },
	["Bruiseweed"] = { "Herbalism", 100 },
	["Wild Steelbloom"] = { "Herbalism", 115 },
	["Grave Moss"] = { "Herbalism", 120 },
	["Kingsblood"] = { "Herbalism", 125 },
	["Liferoot"] = { "Herbalism", 150 },
	["Fadeleaf"] = { "Herbalism", 160 },
	["Goldthorn"] = { "Herbalism", 170 },
	["Khadgar's Whisker"] = { "Herbalism", 185 },
	["Wintersbite"] = { "Herbalism", 195 },
	["Firebloom"] = { "Herbalism", 205 },
	["Purple Lotus"] = { "Herbalism", 210 },
	["Arthas' Tears"] = { "Herbalism", 220 },
	["Sungrass"] = { "Herbalism", 230 },
	["Blindweed"] = { "Herbalism", 235 },
	["Ghost Mushroom"] = { "Herbalism", 245 },
	["Gromsblood"] = { "Herbalism", 250 },
	["Golden Sansam"] = { "Herbalism", 260 },
	["Dreamfoil"] = { "Herbalism", 270 },
	["Mountain Silversage"] = { "Herbalism", 280 },
	["Plaguebloom"] = { "Herbalism", 285 },
	["Icecap"] = { "Herbalism", 290 },
	["Black Lotus"] = { "Herbalism", 300 },
}

-- Lockpicking needed to open each lockbox or junkbox, by item name.
local LOCKBOXES = {
	["Ornate Bronze Lockbox"] = 1,
	["Battered Junkbox"] = 1,
	["Heavy Bronze Lockbox"] = 25,
	["Iron Lockbox"] = 70,
	["Worn Junkbox"] = 70,
	["Strong Iron Lockbox"] = 125,
	["Steel Lockbox"] = 175,
	["Sturdy Junkbox"] = 175,
	["Reinforced Steel Lockbox"] = 225,
	["Mithril Lockbox"] = 225,
	["Thorium Lockbox"] = 225,
	["Eternium Lockbox"] = 225,
	["Heavy Junkbox"] = 250,
}

-- Skinning needs 1 up to level 10, then 10 per level to 100 at level 20, then 5 per level.
local function SkinningNeed(level)
	if level <= 10 then return 1 end
	if level <= 20 then return (level - 10) * 10 end
	return level * 5
end

local SKINNABLE = UNIT_SKINNABLE_LEATHER or "Skinnable"
local SKINNED = UNIT_ALREADY_SKINNED_LEATHER
local BEAST = "Beast"

-- The game doesn't say whether a living creature can be skinned, and not every beast can. So what corpses show is
-- remembered by kind of creature (HoverWiseDB.skinnable[npcID] = true or false), for every character.
local function CreatureID(unit)
	local id = UnitCreatureID and Plain(UnitCreatureID(unit))
	if type(id) == "number" and id > 0 then return id end
	local guid = Plain(UnitGUID(unit))
	local kind, npc = (type(guid) == "string" and guid or ""):match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
	if kind == "Creature" or kind == "Vehicle" then return tonumber(npc) end
end

-- A corpse you could have looted with nothing left on it. One that is still being looted, or that belongs to
-- someone else, says nothing yet about skinning.
local function Emptied(unit)
	local guid = Plain(UnitGUID(unit))
	if type(guid) ~= "string" or not CanLootUnit then return false end
	local hasLoot = CanLootUnit(guid)
	if Secret(hasLoot) or hasLoot then return false end
	local denied = UnitIsTapDenied and UnitIsTapDenied(unit)
	if Secret(denied) or denied then return false end
	return true
end

local function AddSkinning(tooltip, unit)
	local db = DB()
	if not db.profession or Plain(UnitIsPlayer(unit)) then return end
	-- Not a skinner: the level it needs is no use to you. The game's own "Skinnable" line on corpses stays.
	if not SkillRank("Skinning") then return end
	-- Hunter pets, warlock demons and other player-controlled units can't be skinned (a secret answer: don't know).
	local controlled = UnitPlayerControlled and UnitPlayerControlled(unit)
	if Secret(controlled) or controlled then return end
	local level = Plain(UnitLevel(unit))
	if not level or level <= 0 then return end
	local text = SkillText("Skinning", SkinningNeed(level))
	local id = CreatureID(unit)
	db.skinnable = db.skinnable or {}
	local beast = UnitCreatureType and Plain(UnitCreatureType(unit)) == BEAST
	if Plain(UnitIsDead(unit)) then
		local fs = FindLine(tooltip, function(t) return t == SKINNABLE end)
		if fs then
			fs:SetText(text)
			if id then db.skinnable[id] = true end
		elseif id and FindLine(tooltip, function(t) return t == SKINNED end) then
			db.skinnable[id] = true
		elseif id and beast and db.skinnable[id] == nil and Emptied(unit) then
			-- Looted bare and still no "Skinnable" line: this kind can't be skinned. (A corpse that has been skinned
			-- looks the same, so a kind already known to be skinnable stays so, and seeing the line later corrects it.)
			db.skinnable[id] = false
		end
	elseif db.skinLiving and beast and not (id and db.skinnable[id] == false)
		-- only beasts you can fight: not quest givers such as the Great Cat Spirit, or other friendly beasts
		and UnitCanAttack and Plain(UnitCanAttack("player", unit)) then
		-- A question mark until a corpse of this kind has shown that it can be skinned.
		tooltip:AddLine((id and db.skinnable[id]) and text or SkillText("Skinning", SkinningNeed(level), true))
	end
end

-- Nodes: the tooltip's first line is the node's name.
local function AddNode(tooltip)
	if not DB().profession or tooltip.hoverWiseNode then return end
	-- Only world objects: not items (Peacebloom is an item too), units or spells, and not tooltips owned by a button.
	local owner = tooltip:GetOwner()
	if owner ~= UIParent and owner ~= WorldFrame then return end
	if (tooltip.GetItem and tooltip:GetItem()) or (tooltip.GetUnit and tooltip:GetUnit()) then return end
	if tooltip.GetSpell and tooltip:GetSpell() then return end
	local first = Line(tooltip, 1)
	local node = first and NODES[Plain(first:GetText()) or ""]
	if not node then return end
	tooltip.hoverWiseNode = true
	if not SkillRank(node[1]) then return end   -- not a miner or herbalist: the game's own line is left as it is
	-- Replace Blizzard's "Requires Mining" or "Mining" line if there is one, otherwise add a line.
	local fs = FindLine(tooltip, function(text) return text ~= first:GetText() and text:find(node[1], 1, true) ~= nil end)
	if fs then fs:SetText(SkillText(node[1], node[2])) else tooltip:AddLine(SkillText(node[1], node[2])) end
	tooltip:Show()
end

-- Items: recipes and lockboxes.
local REQUIRES = (ITEM_MIN_SKILL or "Requires %s (%d)"):gsub("[%(%)%.%-%+%[%]]", "%%%0"):gsub("%%s", "(.-)"):gsub("%%d", "(%%d+)")
local KNOWN = ITEM_SPELL_KNOWN or "Already known"

local function AddItem(tooltip)
	if tooltip.hoverWiseItem then return end
	tooltip.hoverWiseItem = true
	local db = DB()
	local name, link = tooltip:GetItem()
	if not name then return end

	if db.lockpicking and LOCKBOXES[name] and SkillRank("Lockpicking") then
		tooltip:AddLine(SkillText("Lockpicking", LOCKBOXES[name]))
		tooltip:Show()
		return
	end

	if not db.recipes or not link then return end
	-- GetItemInfo is gone as a global in this client; the instant lookup also works for items not yet cached
	local itemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	if not itemInfoInstant then return end
	local _, _, _, _, _, classID = itemInfoInstant(link)
	local recipeClass = (Enum and Enum.ItemClass and Enum.ItemClass.Recipe) or 9
	if classID ~= recipeClass then return end
	local known = FindLine(tooltip, function(text) return text == KNOWN end) ~= nil
	local fs, _ = FindLine(tooltip, function(text) return text:match("^" .. REQUIRES .. "$") ~= nil end, 2)
	if not fs then return end
	local profession, need = fs:GetText():match("^" .. REQUIRES .. "$")
	need = tonumber(need)
	if not (profession and need) then return end
	local rank = SkillRank(profession)
	local status
	if known then
		status = "|cff808080" .. profession .. " " .. need .. " - known|r"
	elseif rank and rank >= need then
		status = "|cff40ff40" .. profession .. " " .. need .. " - learnable|r"
	elseif rank then
		status = "|cffff2020" .. profession .. " " .. need .. " - you have " .. rank .. "|r"
	else
		status = "|cffff2020" .. profession .. " " .. need .. "|r"
	end
	fs:SetText(status)
	tooltip:Show()
end

-- Spells: compare with your wand ------------------------------------------------------------------------------

local WAND_SLOT = INVSLOT_RANGED or 18
local GCD = 1.5

-- Your wand's damage per second: average hit times the damage modifier (which carries talents such as Wand
-- Specialization), divided by the attack speed the game reports (which carries any ranged haste). The character
-- sheet also adds bonusPos/bonusNeg, but real wand hits don't get them (on WoW Forever they carry about 39 a shot at
-- level 25, more than doubling the figure), so they are left out. nil without a wand.
local function WandDPS()
	local itemID = GetInventoryItemID("player", WAND_SLOT)
	if not itemID then return nil end
	local _, _, _, _, _, classID, subclassID = (C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant)(itemID)
	local wandClass = (Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Wand) or 19
	if classID ~= 2 or subclassID ~= wandClass then return nil end
	local speed, minDamage, maxDamage, bonusPos, bonusNeg, percent = UnitRangedDamage("player")
	for _, v in ipairs({ speed, minDamage, maxDamage, bonusPos, bonusNeg, percent }) do
		if Secret(v) then return nil end
	end
	if not speed or speed <= 0 or not minDamage then return nil end
	local hit = (minDamage + maxDamage) / 2 * (percent or 1)
	return math.max(hit, 1) / speed, speed, minDamage, maxDamage, percent, bonusPos, bonusNeg
end

-- The speed printed on the wand's own tooltip ("Speed 1.80"), for /hoverwise wand. nil if it can't be read.
local function WandTooltipSpeed()
	local data = C_TooltipInfo and C_TooltipInfo.GetInventoryItem and C_TooltipInfo.GetInventoryItem("player", WAND_SLOT)
	for _, line in ipairs(data and data.lines or {}) do
		for _, text in ipairs({ line.leftText, line.rightText }) do
			if type(text) == "string" and not Secret(text) then
				local speed = text:match("^%s*%a+%s+(%d+[%.,]%d+)%s*$")
				if speed then return tonumber((speed:gsub(",", "."))) end
			end
		end
	end
end

local function Number(text) return tonumber((text:gsub(",", ""))) end

-- What a damage spell does, read from its own description: direct damage ("14 to 22 Fire damage"), damage over time
-- ("2 Fire damage over 4 sec"), how long it takes to cast (at least the global cooldown) and whether it is channelled.
-- nil for spells that don't deal damage.
local function SpellDamage(tooltip, spellID)
	local text = {}
	local channelled = false
	for i = 2, tooltip:NumLines() do
		local left = Line(tooltip, i)
		local t = left and left:GetText()
		if t and not Secret(t) then
			text[#text + 1] = t
			if t:find(SPELL_CAST_CHANNELED or "Channeled", 1, true) then channelled = true end
		end
		local right = _G[tooltip:GetName() .. "TextRight" .. i]
		local r = right and right:IsShown() and right:GetText()
		if r and not Secret(r) and r:find(SPELL_CAST_CHANNELED or "Channeled", 1, true) then channelled = true end
	end
	-- Spell texts can have doubled spaces ("28 to 32  Frost damage"), so runs of spaces count as one.
	local all = table.concat(text, " "):gsub("%s+", " ")

	-- Each "N <school> damage" or "N to M <school> damage" in the text is either damage over time (directly followed by
	-- "over N sec") or an up-front hit: "Burns the enemy for 11 Fire damage and then an additional 20 Fire damage over
	-- 15 sec" is 11 up front and 20 over 15 seconds.
	local direct, dot, secs = 0, 0, nil
	local pos = 1
	while true do
		local first, last = all:find("damage", pos, true)
		if not first then break end
		local before = all:sub(math.max(1, first - 40), first - 1)
		local lo, hi = before:match("([%d,]+) to ([%d,]+) %a*%s?$")
		local one = not lo and before:match("([%d,]+) %a*%s?$")
		local amount = lo and (Number(lo) + Number(hi)) / 2 or (one and Number(one))
		if amount then
			local after = all:sub(last + 1, last + 40)
			local over = after:match("^ over ([%d%.]+) sec")
			-- "25 Arcane damage each second for 3 sec" or "every 2 sec for 10 sec": damage per tick.
			local perSecondFor = after:match("^ each second for ([%d%.]+) sec") or after:match("^ per second for ([%d%.]+) sec")
			local every, everyFor = after:match("^ every ([%d%.]+) sec%a* for ([%d%.]+) sec")
			if over then
				dot, secs = dot + amount, tonumber(over)
			elseif perSecondFor then
				dot, secs = dot + amount * tonumber(perSecondFor), tonumber(perSecondFor)
			elseif every and tonumber(every) > 0 then
				dot, secs = dot + amount * tonumber(everyFor) / tonumber(every), tonumber(everyFor)
			else
				direct = direct + amount
			end
		end
		pos = last + 1
	end
	-- Health drains don't say "damage": "Transfers 10 health every 1 sec from the target to the caster. Lasts 5 sec."
	-- or "drains 55 health over 5 sec".
	if direct <= 0 and dot <= 0 then
		local each, every = all:match("([%d,]+) health every ([%d%.]+) sec")
		local lasts = all:match("[Ll]asts ([%d%.]+) sec") or all:match("for ([%d%.]+) sec")
		if each and every and lasts and tonumber(every) > 0 then
			dot, secs = Number(each) * tonumber(lasts) / tonumber(every), tonumber(lasts)
		else
			local amount, over = all:match("([%d,]+) health[^%.]- over ([%d%.]+) sec")
			if amount then dot, secs = Number(amount), tonumber(over) end
		end
	end
	if direct <= 0 and dot <= 0 then return nil end

	-- The cast time as the tooltip shows it ("1.5 sec cast", "Instant"), which already includes talents such as Improved
	-- Frostbolt; the spell data is only asked when the tooltip has no cast line.
	local castTime
	for i = 2, math.min(4, tooltip:NumLines()) do
		for _, side in ipairs({ "TextLeft", "TextRight" }) do
			local fs = _G[tooltip:GetName() .. side .. i]
			local t = fs and fs:IsShown() and fs:GetText()
			if t and not Secret(t) then
				local castSecs = t:match("^([%d%.]+) sec cast") or t:match("^([%d%.]+) seconds? cast")
				if castSecs then castTime = tonumber(castSecs)
				elseif t == (SPELL_CAST_TIME_INSTANT or "Instant") or t == "Instant cast" then castTime = 0 end
			end
		end
	end
	if not castTime then
		castTime = 0
		local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)
		if info and info.castTime then
			castTime = info.castTime / 1000
		elseif GetSpellInfo then
			castTime = (select(4, GetSpellInfo(spellID)) or 0) / 1000
		end
	end
	return { direct = direct, dot = dot, dotSeconds = secs, cast = math.max(castTime, GCD), channelled = channelled }
end

-- Heals, buffs and the like are left alone (Renew's text says "46 damage over 15 sec").
local function Harmful(spellID, name)
	if C_Spell and C_Spell.IsSpellHarmful then
		local ok, harmful = pcall(C_Spell.IsSpellHarmful, spellID)
		if ok and harmful ~= nil then return harmful end
	end
	if IsHarmfulSpell and name then
		local ok, harmful = pcall(IsHarmfulSpell, name)
		if ok and harmful ~= nil then return harmful and true or false end
	end
	return nil
end

local function Verdict(spell, wand)
	if spell > wand then
		return ("|cff40ff40Beats your wand:|r %.1f vs %.1f damage per second"):format(spell, wand)
	end
	return ("|cffff8040Your wand does more:|r %.1f vs %.1f damage per second"):format(wand, spell)
end

local function AddWandCompare(tooltip)
	if not DB().wandCompare or tooltip.hoverWiseSpell then return end
	tooltip.hoverWiseSpell = true
	local name, spellID = tooltip:GetSpell()
	if not spellID then return end
	local wand = WandDPS()
	if not wand then return end
	local harmful = Harmful(spellID, name)
	if harmful == false then return end
	local d = SpellDamage(tooltip, spellID)
	if not d then return end
	if harmful == nil then
		-- Without the game's answer, anything whose text talks about healing is left alone.
		for i = 2, tooltip:NumLines() do
			local fs = Line(tooltip, i)
			local t = fs and fs:GetText()
			if t and not Secret(t) and t:lower():find("heal", 1, true) then return end
		end
	end

	if d.channelled and d.dotSeconds then
		-- Channelled: all of it comes during the channel.
		tooltip:AddLine(Verdict((d.direct + d.dot) / math.max(d.dotSeconds, GCD), wand))
	elseif d.direct > 0 then
		-- Only the up-front hit counts: Immolate's initial burn, not its damage over time.
		tooltip:AddLine(Verdict(d.direct / d.cast, wand))
	else
		return   -- damage over time only: no comparison
	end
	tooltip:Show()
end

-- The game's own "Sell Price" line ---------------------------------------------------------------------------------

-- The other addon, if any, that is set to add its own vendor price line to item tooltips.
local function OtherVendorLine()
	local A = Auctionator
	if type(A) == "table" and A.Config and A.Config.Get and A.Config.Options and A.Config.Options.VENDOR_TOOLTIPS then
		local ok, on = pcall(A.Config.Get, A.Config.Options.VENDOR_TOOLTIPS)
		if ok and on == true then return "Auctionator" end
	end
	-- TradeSkillMaster has no call to ask; these are the keys it saves its two tooltip settings under.
	local T = TradeSkillMasterDB
	local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	if type(T) == "table" and T["g@ @tooltipOptions@vendorSellTooltip"] == true and T["g@ @tooltipOptions@enabled"] ~= false
		and loaded and loaded("TradeSkillMaster") then
		return "TradeSkillMaster"
	end
end

-- Whether to leave the game's line out of the tooltip being built. At a merchant the game's line is the price for
-- the whole stack you are about to sell, which the other addons don't show, so "auto" keeps it there.
local function HideSellPrice()
	local mode = DB().vendorPrice
	if mode == "never" then return true end
	if mode ~= "auto" then return false end
	if MerchantFrame and MerchantFrame:IsShown() then return false end
	return OtherVendorLine() ~= nil
end

-- A line pre-call that returns true makes the game skip that line; nothing of Blizzard's is replaced.
if TooltipDataProcessor and TooltipDataProcessor.AddLinePreCall and Enum and Enum.TooltipDataLineType
	and Enum.TooltipDataLineType.SellPrice then
	TooltipDataProcessor.AddLinePreCall(Enum.TooltipDataLineType.SellPrice, function()
		return Try(HideSellPrice) == true
	end)
end

-- Wiring ---------------------------------------------------------------------------------------------------------

local function OnUnit(tooltip)
	if tooltip ~= GameTooltip then return end
	local _, unit = tooltip:GetUnit()
	if not unit then return end
	-- In some places (dungeons, for one) the game hands addons the unit as a secret value, which no unit function
	-- accepts. A tooltip for something under the cursor is the mouseover unit; any other secret unit is left alone.
	if Secret(unit) then
		local owner = tooltip:GetOwner()
		if (owner == UIParent or owner == WorldFrame) and UnitExists("mouseover") then
			unit = "mouseover"
		else
			return
		end
	end
	tooltip.hoverWiseUnit = unit
	tooltip.hoverWiseTarget = nil
	tooltip.hoverWiseTargetedBy = nil
	Try(StyleName, tooltip, unit)
	Try(StyleLevel, tooltip, unit)
	Try(AddGuildRank, tooltip, unit)
	Try(AddFaction, tooltip, unit)
	Try(AddSkinning, tooltip, unit)
	Try(UpdateDynamic, tooltip, unit)
	Try(UpdateHealth)
end

local function OnItem(tooltip)
	if tooltip == GameTooltip or tooltip == ItemRefTooltip then Try(AddItem, tooltip) end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnUnit)
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnItem)
	if Enum.TooltipDataType.Spell then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip)
			if tooltip == GameTooltip then Try(AddWandCompare, tooltip) end
		end)
	end
	if Enum.TooltipDataType.Object then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(tooltip)
			if tooltip == GameTooltip then Try(AddNode, tooltip) end
		end)
	end
else
	GameTooltip:HookScript("OnTooltipSetUnit", OnUnit)
	GameTooltip:HookScript("OnTooltipSetItem", OnItem)
	if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", OnItem) end
end

-- World objects don't always come through the data post-calls; their name is in place once the tooltip shows.
GameTooltip:HookScript("OnShow", function(tooltip)
	Try(ApplyLooks, tooltip)
	Try(AddNode, tooltip)
end)
for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
	if tip then
		tip:HookScript("OnTooltipCleared", function(tooltip)
			tooltip.hoverWiseNode = nil
			tooltip.hoverWiseItem = nil
			tooltip.hoverWiseSpell = nil
			tooltip.hoverWiseUnit = nil
			tooltip.hoverWiseTarget = nil
			tooltip.hoverWiseTargetedBy = nil
			Try(SetBorder, tooltip, nil)
			if tooltip == GameTooltip and bar and bar.hoverWiseText then bar.hoverWiseText:SetText("") end
		end)
	end
end

-- Keep target lines and health current while the tooltip stays up.
local elapsed = 0
GameTooltip:HookScript("OnUpdate", function(tooltip, dt)
	elapsed = elapsed + dt
	if elapsed < 0.2 then return end
	elapsed = 0
	local unit = tooltip.hoverWiseUnit
	if not unit or not UnitExists(unit) then return end
	if Try(UpdateDynamic, tooltip, unit) then tooltip:Show() end
	Try(UpdateHealth)
end)

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("UPDATE_FACTION")

-- Settings -------------------------------------------------------------------------------------------------------

local category
local VENDOR_CHOICES = { { "always", "Always" }, { "auto", "Unless another addon shows them" }, { "never", "Never" } }

local function BuildOptions()
	if category or not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterProxySetting) then return end
	local cat, layout = Settings.RegisterVerticalLayoutCategory("HoverWise")
	local VT = Settings.VarType or {}
	local Checkbox = Settings.CreateCheckbox or Settings.CreateCheckBox

	local function Section(title)
		if layout and CreateSettingsListSectionHeaderInitializer then
			layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(title))
		end
	end

	local function Toggle(key, name, tooltip)
		local setting = Settings.RegisterProxySetting(cat, "HOVERWISE_" .. key:upper(), VT.Boolean or "boolean", name, DEFAULTS[key],
			function() return DB()[key] and true or false end,
			function(value) DB()[key] = value and true or false end)
		Checkbox(cat, setting, tooltip)
	end

	local function Slider(key, name, min, max, step, suffix, tooltip)
		local setting = Settings.RegisterProxySetting(cat, "HOVERWISE_" .. key:upper(), VT.Number or "number", name, DEFAULTS[key],
			function() return DB()[key] end,
			function(value) DB()[key] = value end)
		local options = Settings.CreateSliderOptions(min, max, step)
		if MinimalSliderWithSteppersMixin then
			options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(v) return tostring(v) .. (suffix or "") end)
		end
		Settings.CreateSlider(cat, setting, options, tooltip)
	end

	local function Choice(key, name, choices, tooltip)
		local Dropdown = Settings.CreateDropdown or Settings.CreateDropDown
		if not (Dropdown and Settings.CreateControlTextContainer) then return end
		local setting = Settings.RegisterProxySetting(cat, "HOVERWISE_" .. key:upper(), VT.String or "string", name, DEFAULTS[key],
			function() return DB()[key] end,
			function(value) DB()[key] = value end)
		Dropdown(cat, setting, function()
			local container = Settings.CreateControlTextContainer()
			for _, c in ipairs(choices) do container:Add(c[1], c[2]) end
			return container:GetData()
		end, tooltip)
	end

	Section("Position and look")
	Toggle("anchor", "Tooltips follow the cursor", "Tooltips appear to the right of the cursor instead of in the corner of the screen.")
	Toggle("anchorUI", "Interface tooltips too", "Skill, button and other interface tooltips follow the cursor as well, not only tooltips for things in the game world.")
	Slider("offsetX", "Cursor offset across", -60, 60, 1, nil, "How far right of the cursor tooltips appear.")
	Slider("offsetY", "Cursor offset up", -60, 60, 1, nil, "How far above the cursor tooltips appear.")
	Slider("scale", "Tooltip size", 50, 150, 5, "%", "Size of tooltips.")
	Slider("opacity", "Background opacity", 0, 100, 5, "%", "How see-through the tooltip background is. 100% is Blizzard's.")

	Section("Units")
	Toggle("classColors", "Class-coloured player names", "Player names in their class colour.")
	Toggle("border", "Coloured border", "The tooltip border takes the player's class colour, or for creatures and NPCs how friendly they are.")
	Toggle("levelColor", "Level coloured by difficulty", "The level is coloured grey, green, yellow, orange or red against your own level, and elites, rares and bosses are marked.")
	Toggle("healthText", "Health numbers", "Shows health on the tooltip's health bar, such as \"272 / 272 (100%)\". Creatures that only report a percentage show that.")
	Toggle("hideHealthBar", "Hide the health bar", "Removes the health bar under unit tooltips.")
	Toggle("target", "Show the unit's target", "Adds a \"Target:\" line, coloured by class or reaction. It updates while the tooltip is shown.")
	Toggle("targetTarget", "Show the target's target", "Adds what the target is targeting to the same line, such as \"Target: Grunt > Doc\".")
	Toggle("targetedBy", "Show who targets it (you and your group)", "Adds a \"Targeted by:\" line listing who has the unit targeted: you, and the members of your party or raid.")
	Toggle("rank", "Show guild ranks for your guild", "Adds the guild rank after the guild name on tooltips for members of your own guild.")
	Toggle("rankAll", "Show guild ranks for all guilds", "Shows the guild rank for members of every guild, not only yours. Needs the setting above.")
	Toggle("faction", "Show your faction standing", "Adds your standing after an NPC's faction, such as \"Orgrimmar - Honored\", in the standing's colour.")

	Section("Professions")
	Toggle("profession", "Show required profession level", "Ore veins, herbs and skinnable corpses show the skill they need, such as \"Mining 175\". The colour compares it with your own skill: red means you can't gather it yet, then orange, yellow, green and grey as skill-ups get rarer. Only shown for professions this character has.")
	Toggle("skinLiving", "Skinning level on living beasts", "Beasts show the skinning level they will need before you kill them. Needs the setting above.")
	Toggle("recipes", "Recipe skill and status", "Recipes, patterns and plans show the skill they need coloured against yours, and whether you already know them, can learn them, or what your skill is.")
	Toggle("lockpicking", "Lockpicking level on lockboxes", "Lockboxes and junkboxes show the lockpicking skill needed to open them.")

	Section("Spells")
	Toggle("wandCompare", "Compare damage spells with your wand", "On a damage spell, shows whether it beats your equipped wand per second of casting (cast time, at least the global cooldown; the channel for channelled spells). Damage over time counts in full. Only shown with a wand equipped.")

	Section("Items")
	Choice("vendorPrice", "Show vendor prices", VENDOR_CHOICES, "The game's own \"Sell Price\" line on item tooltips. \"Unless another addon shows them\" hides it while Auctionator or TradeSkillMaster is set to show its own vendor price, so the price isn't listed twice; at a merchant the game's line still shows, since it is the price for the whole stack. Also: /hoverwise vendor always, auto or never.")

	Settings.RegisterAddOnCategory(cat)
	category = cat
end

events:SetScript("OnEvent", function(self, event, name)
	if event == "UPDATE_FACTION" then standings = nil return end
	if name ~= ADDON then return end
	self:UnregisterEvent("ADDON_LOADED")
	DB()
	local ok, err = pcall(BuildOptions)
	if not ok then print("HoverWise: the options panel could not be built (" .. tostring(err) .. ").") end
end)

SLASH_HOVERWISE1 = "/hoverwise"
SlashCmdList.HOVERWISE = function(msg)
	if (msg or ""):lower():match("^%s*wand") then
		local dps, speed, minDamage, maxDamage, percent, bonusPos, bonusNeg = WandDPS()
		if not dps then print("HoverWise: no wand equipped (or its numbers are hidden right now).") return end
		print(("HoverWise wand: %.1f damage per second (%s to %s damage, speed %.2f, modifier %.2f). Talents such as Wand Specialization are already part of the damage range.")
			:format(dps, tostring(minDamage), tostring(maxDamage), speed, percent or 1))
		local itemSpeed = WandTooltipSpeed()
		local haste = GetRangedHaste and GetRangedHaste()
		print(("HoverWise wand: speed on the wand itself %s, ranged haste %s; bonus damage the game reports +%s / %s, left out (wand hits don't get it).")
			:format(itemSpeed and ("%.2f"):format(itemSpeed) or "?", (haste and not Secret(haste)) and ("%.1f%%"):format(haste) or "?",
				tostring(bonusPos or 0), tostring(bonusNeg or 0)))
		return
	end
	local vendor = (msg or ""):lower():match("^%s*vendor%s*(%a*)")
	if vendor then
		for _, c in ipairs(VENDOR_CHOICES) do
			if c[1] == vendor then DB().vendorPrice = vendor end
		end
		local other = OtherVendorLine()
		for _, c in ipairs(VENDOR_CHOICES) do
			if c[1] == DB().vendorPrice then
				print("HoverWise: show vendor prices: " .. c[2]:lower() .. ". " .. (other and (other .. " is showing its own vendor price.") or "No other addon is showing a vendor price.")
					.. " (/hoverwise vendor always, auto or never)")
			end
		end
		return
	end
	if not category then BuildOptions() end
	-- Opening Blizzard's options window from addon code makes the game treat the whole window as addon-driven, and
	-- Blizzard's own checks inside it then get blocked and blamed on this addon. The client's own call avoids that;
	-- without it, say where the options are instead of opening them.
	if category and C_SettingsUtil and C_SettingsUtil.OpenSettingsPanel then
		C_SettingsUtil.OpenSettingsPanel(category.GetID and category:GetID() or category)
	else
		print("HoverWise: the options are in Options > AddOns > HoverWise (or search the options for \"HoverWise\").")
	end
end
