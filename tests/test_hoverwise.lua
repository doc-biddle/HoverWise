-- HoverWise in a fake game: unit, item, node and spell tooltips, secret values, and error forwarding.

-- A fake game with units, a tooltip that holds lines, and HoverWise loaded. `units` describes what the game
-- reports for each unit token; `opts.secret` lists answers the game keeps secret.
local function World(units, opts)
	opts = opts or {}
	local game, h = FakeWoW.New()
	local post, pre = {}, {}

	-- The tooltip: lines are font strings named GameTooltipTextLeftN, as in the game.
	local tip = game.CreateFrame("GameTooltip", "GameTooltip")
	tip.lines = {}
	function tip:NumLines() return #self.lines end
	function tip:AddLine(text)
		local fs = game.CreateFrame("FontString", "GameTooltipTextLeft" .. (#self.lines + 1))
		function fs:SetText(t) self.text = t end
		function fs:GetText() return self.text end
		function fs:SetTextColor() end
		fs.text = text
		table.insert(self.lines, fs)
	end
	function tip:GetOwner() return self.owner end
	function tip:GetUnit() if self.unit then return "name", self.unit end end
	function tip:GetItem() if self.item then return self.item, "link:" .. self.item end end
	function tip:GetSpell() if self.spell then return self.spell.name, self.spell.id end end
	function tip:Text()
		local out = {}
		for _, fs in ipairs(self.lines) do out[#out + 1] = tostring(fs.text) end
		return table.concat(out, " | ")
	end
	function tip:Reset()
		for i = 1, #self.lines do h.Env()["GameTooltipTextLeft" .. i] = nil end
		self.lines, self.unit, self.item, self.spell, self.owner = {}, nil, nil, nil, nil
		FakeWoW.RunScript(self, "OnTooltipCleared")
	end
	game.GameTooltipStatusBar = game.CreateFrame("StatusBar", "GameTooltipStatusBar")
	game.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) post[kind] = fn end,
		AddLinePreCall = function(kind, fn) pre[kind] = fn end }
	game.Enum = { TooltipDataType = { Item = 0, Spell = 1, Unit = 2, Object = 33 }, ItemClass = { Recipe = 9 },
		TooltipDataLineType = { SellPrice = 11 } }
	if opts.game then for k, v in pairs(opts.game) do game[k] = v end end

	-- Units.
	local function U(u) return units[u] or {} end
	local function Ask(u, field, value)
		if opts.secret and opts.secret[field] then return FakeWoW.Secret(field) end
		return value
	end
	game.UnitExists = function(u) assert(not FakeWoW.IsSecret(u), "UnitExists got a secret unit"); return units[u] ~= nil end
	game.UnitName = function(u) return Ask(u, "name", U(u).name) end
	game.UnitIsPlayer = function(u) assert(not FakeWoW.IsSecret(u), "UnitIsPlayer got a secret unit"); return U(u).player or false end
	game.UnitIsUnit = function(a, b) return a == b end
	game.UnitGUID = function(u) return units[u] and (U(u).guid or ("guid-" .. (U(u).name or u))) end
	game.UnitCreatureID = function(u) return Ask(u, "creatureID", U(u).id) end
	game.CanLootUnit = function(guid) for _, x in pairs(units) do if (x.guid or ("guid-" .. (x.name or ""))) == guid then return x.loot or false, x.loot or false end end return false, false end
	game.UnitIsTapDenied = function(u) return U(u).tapped or false end
	game.UnitClass = function(u) return U(u).class and "Warrior", U(u).class end
	game.UnitReaction = function(u) return U(u).reaction end
	game.UnitIsDead = function(u) return U(u).dead or false end
	game.UnitLevel = function(u) return Ask(u, "level", U(u).level or 1) end
	game.UnitClassification = function(u) return Ask(u, "classification", U(u).cls or "normal") end
	game.UnitCreatureType = function(u) return Ask(u, "creatureType", U(u).ctype) end
	game.UnitCanAttack = function(_, u) return not U(u).friendly end
	game.UnitPlayerControlled = function(u) return U(u).pet or false end
	game.UnitHealth = function(u) return Ask(u, "health", 272) end
	game.UnitHealthMax = function(u) return Ask(u, "health", 300) end
	game.GetGuildInfo = function(u) return U(u).guild, U(u).rank end
	game.IsInGroup, game.IsInRaid = function() return false end, function() return false end
	game.GetNumSubgroupMembers, game.GetNumGroupMembers = function() return 0 end, function() return 0 end
	game.GetCreatureDifficultyColor = function() return { r = 1, g = 1, b = 0 } end
	game.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
	game.FACTION_BAR_COLORS = { [2] = { r = 1, g = 0, b = 0 }, [4] = { r = 1, g = 1, b = 0 }, [5] = { r = 0, g = 0.6, b = 0.1 } }
	game.LEVEL, game.ELITE, game.BOSS, game.TARGET = "Level", "Elite", "Boss", "Target"
	game.ITEM_MIN_SKILL, game.ITEM_SPELL_KNOWN = "Requires %s (%d)", "Already known"

	-- Skills: Mining 180, Tailoring 120, Skinning 300.
	-- As the real client returns them (see /dump C_SkillInfo.GetSkillLineInfo(2)): one table per line, talent
	-- specs and headers mixed in.
	local skills = {
		{ name = "Professions", isHeader = true, rank = 0, maxRank = 0 },
		{ name = "Affliction", isHeader = false, rank = 1, maxRank = 1, skillID = 355 },
		{ name = "Mining", isHeader = false, rank = 180, maxRank = 225 },
		{ name = "Tailoring", isHeader = false, rank = 120, maxRank = 150, skillID = 197 },
		{ name = "Skinning", isHeader = false, rank = 300, maxRank = 300 },
	}
	skills = opts.skills or skills
	game.C_SkillInfo = {
		GetNumSkillLines = function() return #skills end,
		GetSkillLineInfo = function(i) return skills[i] end,
	}

	-- Items: anything named "Pattern: ..." is a recipe.
	game.C_Item = { GetItemInfoInstant = function(link)
		if tostring(link):find("Pattern", 1, true) then return 1, "Recipe", "", "", "", 9, 2 end
		return 1, "Miscellaneous", "", "", "", 15, 0
	end }

	h.Load("HoverWise.lua", "HoverWise")
	h.Fire("ADDON_LOADED", "HoverWise")
	return game, h, tip, post, pre
end

local function ShowUnit(tip, post, unit, lines)
	tip:Reset()
	tip.unit, tip.owner = unit, tip.owner
	for _, l in ipairs(lines) do tip:AddLine(l) end
	post[2](tip)
	return tip:Text()
end

local function ShowItem(tip, post, name, lines)
	tip:Reset()
	tip.item = name
	for _, l in ipairs(lines) do tip:AddLine(l) end
	post[0](tip)
	return tip:Text()
end

local cases = {}

function cases.player_in_own_guild_shows_rank_and_target()
	local units = {
		mouseover = { name = "Grunt", player = true, class = "WARRIOR", guild = "Doc Crew", rank = "Officer" },
		mouseovertarget = { name = "Plainstrider", reaction = 2 },
		player = { name = "Doc", guild = "Doc Crew", rank = "GM" },
	}
	local _, h, tip, post = World(units)
	local text = ShowUnit(tip, post, "mouseover", { "Grunt", "<Doc Crew>", "Level 20 Orc Warrior" })
	T.has(text, "Officer", "guild rank")
	T.has(text, "Plainstrider", "target line")
	T.clean(h)
end

function cases.skinning_line_on_hostile_beast_but_not_on_friendly_one()
	local units = {
		beast = { name = "Plainstrider", level = 24, ctype = "Beast" },
		spirit = { name = "Great Cat Spirit", level = 60, ctype = "Beast", friendly = true },
	}
	local _, h, tip, post = World(units)
	T.has(ShowUnit(tip, post, "beast", { "Plainstrider", "Level 24 Beast" }), "Skinning", "hostile beast")
	T.lacks(ShowUnit(tip, post, "spirit", { "Great Cat Spirit", "Level 60" }), "Skinning", "friendly beast")
	T.clean(h)
end

-- Not every beast can be skinned, and the game only says so on the corpse: what corpses show is remembered.
function cases.unskinnable_beasts_are_learned_from_their_corpses()
	local units = {
		hopper = { name = "Skyhopper", level = 8, ctype = "Beast", id = 2001 },
		looting = { name = "Skyhopper", level = 8, ctype = "Beast", id = 2001, dead = true, guid = "c1", loot = true },
		others = { name = "Skyhopper", level = 8, ctype = "Beast", id = 2001, dead = true, guid = "c2", tapped = true },
		bare = { name = "Skyhopper", level = 8, ctype = "Beast", id = 2001, dead = true, guid = "c3" },
		byguid = { name = "Mudskipper", level = 9, ctype = "Beast", guid = "Creature-0-4444-0-12-2002-00001A2B3C" },
		byguidDead = { name = "Mudskipper", level = 9, ctype = "Beast", dead = true, guid = "Creature-0-4444-0-12-2002-00001A2B3D" },
	}
	local game, h, tip, post = World(units)
	T.has(ShowUnit(tip, post, "hopper", { "Skyhopper", "Level 8 Beast" }), "Skinning 1 ?", "not known yet: shown with a question mark")
	ShowUnit(tip, post, "looting", { "Skyhopper", "Level 8 Beast" })
	ShowUnit(tip, post, "others", { "Skyhopper", "Level 8 Beast" })
	T.eq(game.HoverWiseDB.skinnable[2001], nil, "a corpse with loot left, or someone else's, says nothing")
	ShowUnit(tip, post, "bare", { "Skyhopper", "Level 8 Beast" })
	T.eq(game.HoverWiseDB.skinnable[2001], false, "looted bare with no Skinnable line")
	T.lacks(ShowUnit(tip, post, "hopper", { "Skyhopper", "Level 8 Beast" }), "Skinning", "no line on the living ones after that")
	-- Where the creature's ID has to come from its GUID.
	game.UnitCreatureID = nil
	ShowUnit(tip, post, "byguidDead", { "Mudskipper", "Level 9 Beast" })
	T.eq(game.HoverWiseDB.skinnable[2002], false, "ID read from the GUID")
	T.lacks(ShowUnit(tip, post, "byguid", { "Mudskipper", "Level 9 Beast" }), "Skinning", "the same kind, another one")
	T.clean(h)
end

function cases.skinnable_beasts_stay_skinnable_after_being_skinned()
	local units = {
		wolf = { name = "Prairie Wolf", level = 6, ctype = "Beast", id = 3001 },
		corpse = { name = "Prairie Wolf", level = 6, ctype = "Beast", id = 3001, dead = true },
		raptor = { name = "Raptor", level = 12, ctype = "Beast", id = 3002 },
		raptorCorpse = { name = "Raptor", level = 12, ctype = "Beast", id = 3002, dead = true },
	}
	local game, h, tip, post = World(units)
	T.has(ShowUnit(tip, post, "corpse", { "Prairie Wolf", "Level 6 Beast", "Skinnable" }), "Skinning 1", "the corpse line")
	T.eq(game.HoverWiseDB.skinnable[3001], true, "remembered as skinnable")
	ShowUnit(tip, post, "corpse", { "Prairie Wolf", "Level 6 Beast" })   -- skinned: bare, no line
	T.eq(game.HoverWiseDB.skinnable[3001], true, "a skinned corpse doesn't undo it")
	local living = ShowUnit(tip, post, "wolf", { "Prairie Wolf", "Level 6 Beast" })
	T.has(living, "Skinning 1", "still shown on the living")
	T.lacks(living, "?", "and no question mark once a corpse has confirmed it")
	-- Wrongly learned as unskinnable (first seen already skinned), then put right by a corpse that shows the line.
	ShowUnit(tip, post, "raptorCorpse", { "Raptor", "Level 12 Beast" })
	T.eq(game.HoverWiseDB.skinnable[3002], false, "first seen bare")
	ShowUnit(tip, post, "raptorCorpse", { "Raptor", "Level 12 Beast", "Skinnable" })
	T.eq(game.HoverWiseDB.skinnable[3002], true, "corrected by the Skinnable line")
	T.clean(h)
end

function cases.no_skinning_line_on_pets()
	local _, h, tip, post = World({ pet = { name = "Wolf", level = 20, ctype = "Beast", pet = true } })
	T.lacks(ShowUnit(tip, post, "pet", { "Wolf", "Level 20 Beast" }), "Skinning", "hunter pet")
	T.clean(h)
end

function cases.secret_unit_under_the_cursor_uses_mouseover_without_errors()
	-- In dungeons the tooltip's unit, and answers about it, can be secret.
	local units = { mouseover = { name = "Deviate Ravager", level = 19, ctype = "Beast" } }
	local _, h, tip, post = World(units, { secret = { level = true, creatureType = true, classification = true } })
	tip:Reset()
	tip.unit, tip.owner = FakeWoW.Secret("unit"), h.Env().UIParent
	tip:AddLine("Deviate Ravager"); tip:AddLine("Level 19 Beast")
	post[2](tip)
	T.has(tip:Text(), "Level 19", "the game's own level line is left alone")
	T.clean(h)
end

function cases.recipe_shows_skill_needed()
	local _, h, tip, post = World({})
	T.has(ShowItem(tip, post, "Pattern: Red Linen Robe", { "Pattern: Red Linen Robe", "Requires Tailoring (40)" }), "learnable", "low recipe")
	T.has(ShowItem(tip, post, "Pattern: Big", { "Pattern: Big", "Requires Tailoring (150)" }), "you have 120", "high recipe")
	T.clean(h)
end

function cases.plain_items_are_left_alone()
	local _, h, tip, post = World({})
	T.eq(ShowItem(tip, post, "Linen Cloth", { "Linen Cloth" }), "Linen Cloth", "tooltip")
	T.clean(h)
end

function cases.errors_are_printed_once_and_passed_to_the_error_handler()
	-- A unit tooltip that fails inside HoverWise must not break the tooltip, and the error must reach the game's
	-- error handler, where BugSack and Biddle Utilities collect it.
	local game, h, tip, post = World({ mouseover = { name = "Grunt" } })
	game.UnitLevel = function() error("game failure") end
	ShowUnit(tip, post, "mouseover", { "Grunt" })
	ShowUnit(tip, post, "mouseover", { "Grunt" })
	local printed = 0
	for _, line in ipairs(h.Printed()) do if line:find("error (shown once)", 1, true) then printed = printed + 1 end end
	T.eq(printed, 1, "error printed")
	T.eq(#h.Errors(), 1, "errors passed to the handler")
end

-- A tailor with no gathering skills, no skinning and no lockpicking.
local TAILOR = { { name = "Professions", isHeader = true, rank = 0, maxRank = 0 }, { name = "Tailoring", isHeader = false, rank = 120, maxRank = 150 } }

local function ShowNode(h, tip, name, lines)
	tip:Reset()
	tip.owner = h.Env().UIParent
	for _, l in ipairs(lines) do tip:AddLine(l) end
	FakeWoW.RunScript(tip, "OnShow")
	return tip:Text()
end

function cases.node_shows_the_level_for_a_miner()
	local _, h, tip = World({})
	T.has(ShowNode(h, tip, "Tin Vein", { "Tin Vein", "Requires Mining" }), "Mining 65", "tin vein for a miner")
	T.has(ShowNode(h, tip, "Heavy Thorium Vein", { "Heavy Thorium Vein", "Requires Mining" }), "Mining 300", "Forever's Heavy Thorium vein")
	T.clean(h)
end

function cases.no_profession_lines_without_the_profession()
	local units = { beast = { name = "Plainstrider", level = 24, ctype = "Beast" }, corpse = { name = "Plainstrider", level = 24, ctype = "Beast", dead = true } }
	local _, h, tip, post = World(units, { skills = TAILOR })
	T.lacks(ShowUnit(tip, post, "beast", { "Plainstrider", "Level 24 Beast" }), "Skinning", "living beast")
	T.has(ShowUnit(tip, post, "corpse", { "Plainstrider", "Level 24 Beast", "Skinnable" }), "| Skinnable", "the game's own corpse line is left alone")
	T.eq(ShowNode(h, tip, "Tin Vein", { "Tin Vein", "Requires Mining" }), "Tin Vein | Requires Mining", "ore vein")
	T.lacks(ShowItem(tip, post, "Iron Lockbox", { "Iron Lockbox" }), "Lockpicking", "lockbox")
	T.has(ShowItem(tip, post, "Pattern: Big", { "Pattern: Big", "Requires Tailoring (150)" }), "you have 120", "recipes still show")
	T.clean(h)
end

-- The game's "Sell Price" line: the pre-call returns true when the line is to be skipped.
local function SellPriceHidden(mode, extra)
	local tsm = extra and extra.TradeSkillMasterDB
	if tsm then extra.TradeSkillMasterDB = nil end
	local game, h, _, _, pre = World({}, { game = extra })
	if tsm then rawset(h.Env(), "TradeSkillMasterDB", tsm) end   -- another addon's saved settings, not a client name
	game.HoverWiseDB.vendorPrice = mode
	local hidden = pre[11]()
	T.clean(h)
	return hidden
end

local function FakeAuctionator(on)
	return { Config = { Options = { VENDOR_TOOLTIPS = "vendor_tooltips" }, Get = function(name) assert(name == "vendor_tooltips"); return on end } }
end

function cases.sell_price_line_always_and_never()
	T.eq(SellPriceHidden(nil, { Auctionator = FakeAuctionator(true) }), false, "default leaves the game's line")
	T.eq(SellPriceHidden("always", { Auctionator = FakeAuctionator(true) }), false, "always")
	T.eq(SellPriceHidden("never"), true, "never")
end

function cases.sell_price_line_hidden_only_when_another_addon_shows_it()
	local tsm = { ["g@ @tooltipOptions@vendorSellTooltip"] = true, ["g@ @tooltipOptions@enabled"] = true }
	local loaded = { IsAddOnLoaded = function(name) return name == "TradeSkillMaster" end }
	T.eq(SellPriceHidden("auto"), false, "no other addon")
	T.eq(SellPriceHidden("auto", { Auctionator = FakeAuctionator(true) }), true, "Auctionator's vendor line on")
	T.eq(SellPriceHidden("auto", { Auctionator = FakeAuctionator(false) }), false, "Auctionator's vendor line off")
	T.eq(SellPriceHidden("auto", { Auctionator = { Config = { Options = { VENDOR_TOOLTIPS = "v" }, Get = function() error("not ready") end } } }), false, "Auctionator not ready")
	T.eq(SellPriceHidden("auto", { TradeSkillMasterDB = tsm, C_AddOns = loaded }), true, "TSM's vendor line on")
	T.eq(SellPriceHidden("auto", { TradeSkillMasterDB = { ["g@ @tooltipOptions@vendorSellTooltip"] = false }, C_AddOns = loaded }), false, "TSM's vendor line off")
	T.eq(SellPriceHidden("auto", { TradeSkillMasterDB = { ["g@ @tooltipOptions@vendorSellTooltip"] = true, ["g@ @tooltipOptions@enabled"] = false }, C_AddOns = loaded }), false, "TSM tooltips off")
	T.eq(SellPriceHidden("auto", { TradeSkillMasterDB = tsm, C_AddOns = { IsAddOnLoaded = function() return false end } }), false, "TSM's settings left behind, addon not loaded")
	T.eq(SellPriceHidden("auto", { Auctionator = FakeAuctionator(true), MerchantFrame = { IsShown = function() return true end } }), false, "at a merchant the game's line stays")
end

-- Drain's Greater Magic Wand on 2 Dec 2026: 22-41 damage, speed 1.80 on the wand, 1.57 as the game reports it, and
-- a +39 bonus the character sheet adds but real wand hits (23-38) never get.
local function WandWorld()
	local game, h = World({})
	game.GetInventoryItemID = function(_, slot) if slot == 18 then return 11288 end end
	game.C_Item.GetItemInfoInstant = function() return 11288, "Weapon", "Wands", "INVTYPE_RANGEDRIGHT", "", 2, 19 end
	game.UnitRangedDamage = function() return 1.57, 22, 41, 39, 0, 1.00 end
	game.GetRangedHaste = function() return 14.6 end
	game.C_TooltipInfo = { GetInventoryItem = function() return { lines = {
		{ leftText = "Greater Magic Wand" }, { leftText = "22 - 41 Arcane Damage", rightText = "Speed 1.80" },
		{ leftText = "(17.5 damage per second)" } } } end }
	return game, h
end

function cases.wand_damage_leaves_out_the_bonus_wand_hits_never_get()
	local _, h = WandWorld()
	h.Slash("HOVERWISE", "wand")
	local out = table.concat(h.Printed(), "\n")
	T.has(out, "20.1 damage per second", "average hit 31.5 over the game's 1.57 speed")
	T.lacks(out, "45.0", "not with the +39 bonus added")
	T.has(out, "speed on the wand itself 1.80", "the wand's own speed, to compare")
	T.has(out, "ranged haste 14.6%", "the haste behind the difference")
	T.has(out, "+39", "the bonus that was left out")
	T.clean(h)
end

return cases
