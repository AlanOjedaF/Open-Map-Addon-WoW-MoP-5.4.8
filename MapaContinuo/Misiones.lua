-- Mapa Continuo: que misiones hay activas o disponibles y donde se hacen.
-- Aqui no se dibuja nada: MapaContinuo.lua pide los puntos y los coloca.
local _, ns = ...

-- Misiones activas, en el orden del registro:
-- { id, title, level, complete, steps = { { kind, icon, ref, text, have, need, done, points } }, ends }
ns.activeQuests = {}

------------------------------------------------------------
-- Datos
------------------------------------------------------------

-- "mapa[.piso],x,y mapa[.piso],x,y"
local function ParsePoints(text, extra)
	local points = {}
	for map, x, y in text:gmatch("([%d%.]+),(%d+),(%d+)") do
		local id, level = map:match("^(%d+)%.(%d+)$")
		points[#points + 1] = { map = tonumber(id or map), level = tonumber(level or 0),
			x = x / 10000, y = y / 10000, ref = extra }
	end
	return points
end

-- "n123@puntos;o45@puntos"
local function ParsePeople(text)
	local all = {}
	for ref, points in text:gmatch("(%w+)@([^;]+)") do
		for _, p in ipairs(ParsePoints(points, ref)) do all[#all + 1] = p end
	end
	return all
end

local ICONS = { ["3"] = "use", ["4"] = "use", ["5"] = "talk", ["17"] = "use", ["19"] = "use" }
local DEFAULT_ICONS = { m = "kill", i = "loot", o = "use", e = "use", x = "use" }

local parsed = {}
local function GetData(id)
	if parsed[id] == nil then
		local text = ns.quests[id]
		local data = false
		if text then
			local levels, kind, needs, starts, ends, steps = text:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
			local level, minLevel = levels:match("^(%-?%d+),(%d+)$")
			data = { level = tonumber(level), minLevel = tonumber(minLevel), kind = kind, needs = needs,
				starts = ParsePeople(starts), ends = ParsePeople(ends), steps = {} }
			for group, code, ref, points in steps:gmatch("(%a)(%d*):(%w*):([^;]*)") do
				data.steps[#data.steps + 1] = { group = group, icon = ICONS[code] or DEFAULT_ICONS[group],
					ref = ref, points = ParsePoints(points) }
			end
		end
		parsed[id] = data
	end
	return parsed[id]
end

local function PickName(text, es)
	if not text then return nil end
	local en, spanish = text:match("^([^|]*)|(.*)$")
	if not en then return text end
	return es and spanish or en
end

function ns.QuestTitle(id, es) return PickName(ns.questNames[id], es) end
function ns.RefName(ref, es) return ref and PickName(ns.questRefs[ref], es) end

------------------------------------------------------------
-- Registro de misiones
------------------------------------------------------------

-- El registro no dice a que dato corresponde cada linea: se emparejan por tipo y nombre y,
-- si el nombre no coincide, por orden
local GROUP_OF = { monster = "m", item = "i", object = "o", event = "e" }

local function SameName(text, ref)
	for i = 1, 2 do
		local name = ns.RefName(ref, i == 1)
		if name and name ~= "" and text:lower():find(name:lower(), 1, true) then return true end
	end
	return false
end

local function MatchGroup(group, lines, steps)
	local mine, theirs = {}, {}
	for _, line in ipairs(lines) do
		if line.group == group then mine[#mine + 1] = line end
	end
	for _, step in ipairs(steps) do
		if step.group == group then theirs[#theirs + 1] = step end
	end
	for _, line in ipairs(mine) do
		for _, step in ipairs(theirs) do
			if not line.step and not step.line and SameName(line.text, step.ref) then
				line.step, step.line = step, line
			end
		end
	end
	if #mine ~= #theirs then return end
	for _, line in ipairs(mine) do
		for _, step in ipairs(theirs) do
			if not line.step and not step.line then line.step, step.line = step, line end
		end
	end
end

local function ReadQuest(index, id, title, level, isComplete)
	local quest = { id = id, title = title, level = level, steps = {} }
	local count = GetNumQuestLeaderBoards(index) or 0
	local lines, allDone = {}, true
	for i = 1, count do
		local text, kind, done = GetQuestLogLeaderBoard(i, index)
		if text then
			local have, need = text:match("(%d+)%s*/%s*(%d+)")
			lines[#lines + 1] = { text = text, group = GROUP_OF[kind], done = done and true or false,
				have = tonumber(have), need = tonumber(need) }
			if not done then allDone = false end
		end
	end
	quest.failed = isComplete and isComplete ~= true and isComplete < 0 or false
	-- Las misiones de "habla con..." no tienen objetivos: ya se pueden entregar
	quest.complete = not quest.failed and (isComplete and true or allDone)

	local data = GetData(id)
	quest.ends = data and data.ends or {}
	if quest.complete or not data then
		if not quest.complete then
			for _, line in ipairs(lines) do
				if not line.done then
					quest.steps[#quest.steps + 1] = { text = line.text, icon = DEFAULT_ICONS[line.group] or "use", points = {} }
				end
			end
		end
		return quest
	end

	local steps, extra = {}, {}
	for _, s in ipairs(data.steps) do
		local step = { group = s.group, icon = s.icon, ref = s.ref, points = s.points }
		if s.group == "x" then extra[#extra + 1] = step else steps[#steps + 1] = step end
	end
	for _, group in ipairs({ "m", "i", "o", "e" }) do MatchGroup(group, lines, steps) end
	local found = false
	for _, step in ipairs(steps) do
		local line = step.line
		if not (line and line.done) then
			if line then step.text, step.have, step.need = line.text, line.have, line.need end
			quest.steps[#quest.steps + 1] = step
			if #step.points > 0 then found = true end
		end
		step.line = nil
	end
	for _, line in ipairs(lines) do
		if not line.step and not line.done then
			quest.steps[#quest.steps + 1] = { text = line.text, icon = DEFAULT_ICONS[line.group] or "use", points = {} }
		end
	end
	-- Los lugares auxiliares solo se usan si no se sabe donde estan los objetivos
	if not found then
		for _, step in ipairs(extra) do quest.steps[#quest.steps + 1] = step end
	end
	return quest
end

local known = {} -- id -> ultima lectura; las categorias plegadas esconden sus misiones
local reading = false
local wantFull = true

local function ReadVisible(seen)
	local order = {}
	for i = 1, (GetNumQuestLogEntries()) do
		local title, level, _, _, isHeader, _, isComplete, _, id = GetQuestLogTitle(i)
		if not isHeader and id and id > 0 then
			seen[id] = true
			known[id] = ReadQuest(i, id, title, level, isComplete)
			order[#order + 1] = id
		end
	end
	return order
end

local function CollapsedHeaders()
	local list = {}
	for i = 1, (GetNumQuestLogEntries()) do
		local title, _, _, _, isHeader, isCollapsed = GetQuestLogTitle(i)
		if isHeader and isCollapsed then list[title] = true end
	end
	return list
end

-- Abre un instante las categorias plegadas para leerlas y las deja como estaban
local function ReadCollapsed(collapsed, seen)
	local selected = GetQuestLogSelection()
	local _, _, _, _, _, _, _, _, selectedID = GetQuestLogTitle(selected or 0)
	reading = true
	ExpandQuestHeader(0)
	local order = ReadVisible(seen)
	for i = (GetNumQuestLogEntries()), 1, -1 do
		local title, _, _, _, isHeader, isCollapsed = GetQuestLogTitle(i)
		if isHeader and not isCollapsed and collapsed[title] then CollapseQuestHeader(i) end
	end
	if selectedID and selectedID > 0 then
		local index = GetQuestLogIndexByID(selectedID)
		if index and index > 0 then SelectQuestLogEntry(index) end
	end
	reading = false
	return order
end

local available = {} -- mapa -> puntos de misiones disponibles
local status = {}    -- id -> disponible o no
local activeByID = {}

function ns.IsReadingLog() return reading end

-- "full": tambien las categorias plegadas
function ns.ReadQuestLog(full)
	wantFull = wantFull or full
	local collapsed = CollapsedHeaders()
	local anyCollapsed = next(collapsed) ~= nil
	local seen, order = {}, nil
	local complete = not anyCollapsed
	if anyCollapsed and wantFull and not (QuestLogFrame and QuestLogFrame:IsShown()) then
		order = ReadCollapsed(collapsed, seen)
		complete = true
	else
		order = ReadVisible(seen)
	end
	if complete then
		wantFull = false
		for id in pairs(known) do
			if not seen[id] then known[id] = nil end
		end
	else
		for id in pairs(known) do
			if not seen[id] then order[#order + 1] = id end
		end
	end
	local list = {}
	activeByID = {}
	for _, id in ipairs(order) do
		list[#list + 1] = known[id]
		activeByID[id] = known[id]
	end
	ns.activeQuests = list
	available, status = {}, {}
end

function ns.ActiveQuest(id) return activeByID[id] end

------------------------------------------------------------
-- Misiones disponibles
------------------------------------------------------------

local RACES = { Human = 1, Orc = 2, Dwarf = 4, NightElf = 8, Scourge = 16, Tauren = 32, Gnome = 64, Troll = 128,
	Goblin = 256, BloodElf = 512, Draenei = 1024, Worgen = 2097152 }
local CLASSES = { WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, DEATHKNIGHT = 32, SHAMAN = 64,
	MAGE = 128, WARLOCK = 256, MONK = 512, DRUID = 1024 }

local function HasBit(mask, bit) return bit and math.floor(mask / bit) % 2 == 1 end

local function PlayerRace()
	local _, race = UnitRace("player")
	if race ~= "Pandaren" then return RACES[race] end
	local faction = UnitFactionGroup("player")
	return faction == "Alliance" and 16777216 or faction == "Horde" and 33554432 or 8388608
end

local function Done(id) return IsQuestFlaggedCompleted(id) and true or false end

local function Skill(wanted)
	for _, index in pairs({ GetProfessions() }) do
		local _, _, rank, _, _, _, line = GetProfessionInfo(index)
		if line == wanted then return rank end
	end
	return 0
end

-- Cada requisito es una letra y sus valores; devuelve false si no se cumple
local CHECKS = {
	r = function(v) return HasBit(v[1], PlayerRace()) end,
	c = function(v)
		local _, class = UnitClass("player")
		return HasBit(v[1], CLASSES[class])
	end,
	p = function(v) -- basta una de las anteriores
		for _, id in ipairs(v) do if Done(id) then return true end end
		return false
	end,
	g = function(v) -- hacen falta todas
		for _, id in ipairs(v) do if not Done(id) then return false end end
		return true
	end,
	x = function(v) -- incompatibles entre si
		for _, id in ipairs(v) do if Done(id) or activeByID[id] then return false end end
		return true
	end,
	n = function(v) return not Done(v[1]) and not activeByID[v[1]] end,
	b = function(v) return not Done(v[1]) and not activeByID[v[1]] end,
	a = function(v) return activeByID[v[1]] ~= nil end,
	k = function(v) return Skill(v[1]) >= math.max(1, v[2] or 1) end,
	m = function(v)
		local _, _, _, _, _, value = GetFactionInfoByID(v[1])
		return (value or 0) >= (v[2] or 0)
	end,
	M = function(v)
		local _, _, _, _, _, value = GetFactionInfoByID(v[1])
		return (value or 0) < (v[2] or 0)
	end,
	l = function(v) return UnitLevel("player") <= v[1] end,
	u = function(v) return not Done(v[1]) end,
	s = function(v) return Done(v[1]) or activeByID[v[1]] ~= nil end,
	z = function(v) return activeByID[v[1]] == nil end,
}

local function IsAvailable(id)
	if activeByID[id] or Done(id) then return false end
	local data = GetData(id)
	local level = UnitLevel("player")
	if data.minLevel > level then return false end
	-- Las que ya no dan experiencia solo estorban; las diarias se dejan
	if data.kind == "" and data.level > 0 and data.level < level - GetQuestGreenRange() then return false end
	for letter, values in data.needs:gmatch("(%a)([%-%d,]+);") do
		local v = {}
		for n in values:gmatch("%-?%d+") do v[#v + 1] = tonumber(n) end
		if not CHECKS[letter](v) then return false end
	end
	return true
end

function ns.QuestAvailable(id)
	if not ns.quests[id] then return false end
	if status[id] == nil then status[id] = IsAvailable(id) end
	return status[id]
end

-- Puntos donde empieza alguna mision que el personaje puede coger en ese mapa
function ns.AvailableIn(mapID, level)
	local key = level > 0 and mapID .. "." .. level or tostring(mapID)
	if not available[key] then
		local list = {}
		for id in (ns.questsByMap[key] or ""):gmatch("%d+") do
			id = tonumber(id)
			if ns.QuestAvailable(id) then
				local data = GetData(id)
				for _, p in ipairs(data.starts) do
					if p.map == mapID and p.level == level then
						list[#list + 1] = { quest = id, point = p, daily = data.kind == "d" or data.kind == "w" }
					end
				end
			end
		end
		available[key] = list
	end
	return available[key]
end

function ns.QuestStarts(id) return GetData(id).starts end
function ns.QuestLevel(id) return GetData(id).level end
