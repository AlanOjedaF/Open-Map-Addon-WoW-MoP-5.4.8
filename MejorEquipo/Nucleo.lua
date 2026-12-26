-- Mejor Equipo: lee los datos, puntua los objetos y explica de donde salen. GPLv3.
local ADDON, ns = ...
local band, floor, max, min = bit.band, math.floor, math.max, math.min
local ipairs, pairs, tonumber, wipe = ipairs, pairs, tonumber, wipe

-- Idioma: el del juego hasta que el jugador elija otro
local ES = GetLocale():find("^es") ~= nil
ns.L = function(es, en) return ES and es or en end
local L = ns.L
function ns.SetSpanish(value) ES = value end
function ns.IsSpanish() return ES end
local function Name(s)
	if not s then return "?" end
	local en, es = s:match("^(.-)|(.*)$")
	if not en then return s end
	return ES and es or en
end
ns.Name = Name

---------------------------------------------------------------- jugador
local CLASS_ID = { WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, DEATHKNIGHT = 6, SHAMAN = 7,
	MAGE = 8, WARLOCK = 9, MONK = 10, DRUID = 11 }
local RACE_ID = { Human = 1, Orc = 2, Dwarf = 3, NightElf = 4, Scourge = 5, Tauren = 6, Gnome = 7, Troll = 8,
	Goblin = 9, BloodElf = 10, Draenei = 11, Worgen = 22 }
local me = {}
ns.me = me

function ns.ReadPlayer()
	local _, class = UnitClass("player")
	local _, race = UnitRace("player")
	me.class, me.level = class, UnitLevel("player")
	me.classBit = 2 ^ (CLASS_ID[class] - 1)
	local faction = UnitFactionGroup("player")
	me.side = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
	local id = RACE_ID[race] or race == "Pandaren" and (me.side == "A" and 25 or me.side == "H" and 26 or 24) or 1
	me.raceBit = 2 ^ (id - 1)
	me.professions = me.professions or {}
	wipe(me.professions)
	local a, b, c, d, e = GetProfessions()
	for _, index in ipairs({ a or 0, b or 0, c or 0, d or 0, e or 0 }) do
		if index > 0 then
			local _, _, rank, _, _, _, line = GetProfessionInfo(index)
			if line then me.professions[line] = rank end
		end
	end
end

---------------------------------------------------------------- objetos
local cache, byID = {}, {}

local function ParseStats(text)
	local t = {}
	for k, v in text:gmatch("(%d+):(%-?%d+)") do t[tonumber(k)] = tonumber(v) end
	return t
end

-- Cada lista se lee la primera vez que hace falta
local function Items(kind)
	local list = cache[kind]
	if list then return list end
	list = {}
	for line in ns.items[kind]:gmatch("[^\n]+") do
		local id, sub, ilvl, req, quality, flags, classes, races, rep, stats, armor, dps, sources, skill =
			line:match("^(%d+);(%d+);(%d+);(%d+);(%d+);(%a*);(%d*);(%d*);([%d,]*);([^;]*);(%d*);([%d.]*);([^;]*);([%d,]*)$")
		if id then
			local item = { id = tonumber(id), kind = kind, sub = tonumber(sub), ilvl = tonumber(ilvl), req = tonumber(req),
				quality = tonumber(quality), flags = flags, classes = tonumber(classes), races = tonumber(races),
				rep = rep ~= "" and rep or nil, stats = ParseStats(stats), armor = tonumber(armor) or 0,
				dps = tonumber(dps) or 0, sourceText = sources, factor = nil,
				skill = tonumber(skill:match("^%d+")), rank = tonumber(skill:match("%d+$")) }
			item.factor, item.stats[0] = item.stats[0], nil
			list[#list + 1] = item
			byID[item.id] = item
		end
	end
	ns.items[kind] = nil -- ya no hace falta el texto
	cache[kind] = list
	return list
end

function ns.ItemByID(id) return byID[id] end

---------------------------------------------------------------- procedencia
-- Tipos para los filtros: quest, dungeon, craft, vendor, drop, raid
local KIND = { q = "quest", b = "dungeon", d = "dungeon", x = "dungeon", X = "raid", r = "raid", s = "raid", c = "craft", v = "vendor", V = "raid",
	n = "drop", g = "drop", W = "drop", o = "drop", O = "drop", w = "raid" }
ns.PROFESSION = { [164] = { "Herrería", "Blacksmithing" }, [165] = { "Peletería", "Leatherworking" },
	[197] = { "Sastrería", "Tailoring" }, [202] = { "Ingeniería", "Engineering" }, [333] = { "Encantamiento", "Enchanting" },
	[755] = { "Joyería", "Jewelcrafting" }, [171] = { "Alquimia", "Alchemy" }, [773] = { "Inscripción", "Inscription" },
	[186] = { "Minería", "Mining" } }

local parsedRefs = {}
local function Ref(tableName, id)
	local key = tableName .. id
	local r = parsedRefs[key]
	if r ~= nil then return r end
	local text = ns[tableName][id]
	if not text then parsedRefs[key] = false return false end
	r = { strsplit(";", text) }
	parsedRefs[key] = r
	return r
end

local function Done(quest) return IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(quest) end

local function OtherSide(side) return side ~= "" and me.side and not side:find(me.side, 1, true) end

local function Sources(item)
	if item.sources then return item.sources end
	local list = {}
	for token in item.sourceText:gmatch("%S+") do
		local body, level = token:match("^(.-)@(%d+)$")
		body = body or token
		local s = { code = body:sub(1, 1), text = body:sub(2), level = max(item.req, tonumber(level) or 0) }
		s.kind = KIND[s.code]
		if s.code == "v" or s.code == "V" or s.code == "q" or s.code == "o" or s.code == "n" then s.id = tonumber(s.text) end
		list[#list + 1] = s
	end
	item.sources = list
	return list
end
ns.Sources = Sources

-- Puede este personaje usar esta procedencia?
local function SourceOK(s, item, options)
	if not options.kinds[s.kind] then return false end
	if s.code == "q" then
		local q = Ref("quests", s.id)
		if not q then return false end
		local races, classes = tonumber(q[4]), tonumber(q[5])
		if races and band(races, me.raceBit) == 0 then return false end
		if classes and band(classes, me.classBit) == 0 then return false end
		local giver = q[6]
		if giver:sub(1, 1) == "n" then
			local n = Ref("npcs", tonumber(giver:sub(2)))
			if n and OtherSide(n[2]) then return false end
		end
		if options.hideDone and Done(s.id) then return false end
	elseif s.code == "v" or s.code == "V" then
		local n = Ref("npcs", s.id)
		if n and OtherSide(n[2]) then return false end
	elseif s.code == "c" and item.flags:find("b", 1, true) then
		-- Ligado al recogerlo: solo si tienes la profesion
		if not me.professions[tonumber(s.text:match("^%d+"))] then return false end
	end
	return true
end

---------------------------------------------------------------- puntuacion
local STAT = ns.STAT
local weights = {}

function ns.SetSpec(index)
	local list = ns.specs[me.class]
	index = min(max(index or 1, 1), #list)
	ns.spec, ns.specIndex = list[index], index
	wipe(weights)
	for name, value in pairs(ns.spec.w) do
		if STAT[name] then weights[STAT[name]] = value end
	end
	weights[STAT.bonusArmor] = ns.spec.w.armor
end

local function Score(stats, armor, dps, hand)
	local total = armor * (ns.spec.w.armor or 0.005)
	for k, v in pairs(stats) do
		local w = weights[k]
		if w then total = total + v * w end
	end
	return total + dps * ns.spec.w.dps * (hand == "off" and 0.5 or 1)
end

-- Estadisticas al azar ("del mono", "de agilidad"...). La cantidad sale del nivel del objeto; cual toca, de la suerte
local CLASSIC = { 5, 6, 7, 8, 9, 13, 14, 15, 16, 17, 18, 19, 20 }
local LATER = { 5, 6, 7, 8, 9, 36, 37, 38, 39, 40, 41, 42, 43, 45 }

local function SuffixStats(item, suffix, factor)
	local text = ns.suffixes[suffix]
	if not text then return nil end
	local t = {}
	for k, v in pairs(item.stats) do t[k] = v end
	for k, share in text:gmatch("(%d+):(%d+)") do
		k = tonumber(k)
		t[k] = (t[k] or 0) + floor(share * factor / 10000)
	end
	return t
end

-- Estadisticas de un objeto; en los de azar, con el sufijo que mas te conviene
local function ItemStats(item)
	if not item.factor then return item.stats end
	if item.bestFor ~= ns.spec then
		local best = -1
		for _, suffix in ipairs(item.ilvl <= 66 and CLASSIC or LATER) do
			local stats = SuffixStats(item, suffix, item.factor)
			local score = stats and Score(stats, 0, 0) or -1
			if score > best then best, item.suffix, item.suffixStats = score, suffix, stats end
		end
		item.bestFor = ns.spec
	end
	return item.suffixStats
end
ns.ItemStats = ItemStats

function ns.ItemString(item)
	if not item.factor then return "item:" .. item.id end
	ItemStats(item)
	return format("item:%d:0:0:0:0:0:-%d:%d", item.id, item.suffix, item.factor)
end

local function ItemScore(item, hand) return Score(ItemStats(item), item.armor, item.dps, hand) end
ns.ItemScore = ItemScore

local function LinkSuffix(link)
	local suffix, factor = link:match("item:%-?%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d+):(%-?%d+)")
	suffix, factor = tonumber(suffix), tonumber(factor)
	if suffix and suffix < 0 then return -suffix, band(factor, 65535) end
end

local LINK_STAT = { ITEM_MOD_AGILITY_SHORT = 3, ITEM_MOD_STRENGTH_SHORT = 4, ITEM_MOD_INTELLECT_SHORT = 5,
	ITEM_MOD_SPIRIT_SHORT = 6, ITEM_MOD_STAMINA_SHORT = 7, ITEM_MOD_DODGE_RATING_SHORT = 13,
	ITEM_MOD_PARRY_RATING_SHORT = 14, ITEM_MOD_HIT_RATING_SHORT = 31, ITEM_MOD_CRIT_RATING_SHORT = 32,
	ITEM_MOD_HASTE_RATING_SHORT = 36, ITEM_MOD_EXPERTISE_RATING_SHORT = 37, ITEM_MOD_ATTACK_POWER_SHORT = 38,
	ITEM_MOD_RANGED_ATTACK_POWER_SHORT = 39, ITEM_MOD_SPELL_POWER_SHORT = 45, ITEM_MOD_MASTERY_RATING_SHORT = 49,
	ITEM_MOD_EXTRA_ARMOR_SHORT = 50 }

local linkStats = {}
-- Puntua cualquier objeto del juego, tambien los de estadisticas al azar ("del oso")
function ns.LinkScore(link, hand)
	local id = tonumber(link:match("item:(%d+)"))
	local known = id and byID[id]
	if known and not known.factor then return ItemScore(known, hand) end
	if known then
		local suffix, factor = LinkSuffix(link)
		local stats = suffix and SuffixStats(known, suffix, factor)
		if stats then return Score(stats, known.armor, known.dps, hand) end
	end
	local raw = wipe(linkStats)
	GetItemStats(link, raw)
	local stats, any = {}, false
	for k, v in pairs(raw) do
		if LINK_STAT[k] then stats[LINK_STAT[k]] = v any = true end
	end
	local dps, armor = raw.ITEM_MOD_DAMAGE_PER_SECOND_SHORT or 0, raw.RESISTANCE0_NAME or 0
	if not any and dps == 0 and armor == 0 then return 0 end
	return Score(stats, armor, dps, hand)
end

---------------------------------------------------------------- huecos
-- main y off se resuelven juntos; el resto son independientes
ns.slots = {
	{ key = "head", inv = { 1 }, es = "Cabeza", en = "Head" },
	{ key = "neck", inv = { 2 }, es = "Cuello", en = "Neck" },
	{ key = "shoulder", inv = { 3 }, es = "Hombros", en = "Shoulders" },
	{ key = "back", inv = { 15 }, es = "Espalda", en = "Back" },
	{ key = "chest", inv = { 5 }, es = "Pecho", en = "Chest" },
	{ key = "wrist", inv = { 9 }, es = "Muñecas", en = "Wrists" },
	{ key = "hands", inv = { 10 }, es = "Manos", en = "Hands" },
	{ key = "waist", inv = { 6 }, es = "Cintura", en = "Waist" },
	{ key = "legs", inv = { 7 }, es = "Piernas", en = "Legs" },
	{ key = "feet", inv = { 8 }, es = "Pies", en = "Feet" },
	{ key = "finger", inv = { 11, 12 }, es = "Anillos", en = "Rings", pair = true },
	{ key = "trinket", inv = { 13, 14 }, es = "Abalorios", en = "Trinkets", pair = true },
	{ key = "main", inv = { 16 }, es = "Arma", en = "Weapon" },
	{ key = "off", inv = { 17 }, es = "Mano izquierda", en = "Off hand" },
}
ns.slotByKey = {}
for _, slot in ipairs(ns.slots) do ns.slotByKey[slot.key] = slot end
local ARMOR = { head = 1, shoulder = 1, chest = 1, wrist = 1, hands = 1, waist = 1, legs = 1, feet = 1 }

local function MaxArmor(level)
	local a = ns.armor[me.class]
	return level >= a[2] and a[1] or a[3]
end

ns.MaxArmor = MaxArmor

local function DualWield(level) return level >= 10 end

-- Listas de objetos que caben en un hueco: { tipo, subclases permitidas }
local function Kinds(slot, level)
	local spec, hands = ns.spec, ns.spec.hands
	if slot == "main" then
		if hands == "ranged" then return { { "ranged", { [2] = 1, [3] = 1, [18] = 1 } } } end
		local list = {}
		if spec.two and (hands ~= "titan" or true) then list[#list + 1] = { "two", spec.two } end
		if spec.one and hands ~= "two" then
			list[#list + 1] = { "one", spec.one }
			list[#list + 1] = { "main", spec.one }
		end
		if spec.wand then list[#list + 1] = { "ranged", { [19] = 1 } } end
		return list
	elseif slot == "off" then
		if hands == "shield" then return { { "shield" } } end
		if hands == "caster" then return { { "held" } } end
		if hands == "casterShield" then return { { "held" }, { "shield" } } end
		if not DualWield(level) or hands == "ranged" or hands == "two" then return {} end
		local one = spec.off or spec.one
		local list = { { "one", one }, { "off", one } }
		if hands == "titan" and level >= 38 then list[#list + 1] = { "two", spec.two } end
		return list
	end
	return { { slot } }
end

local function Usable(item, level, options)
	if item.classes and band(item.classes, me.classBit) == 0 then return false end
	if item.races and band(item.races, me.raceBit) == 0 then return false end
	if item.skill and (me.professions[item.skill] or 0) < item.rank then return false end
	if item.flags:find("p", 1, true) and not options.kinds.pvp then return false end
	if ARMOR[item.kind] and item.sub >= 1 and item.sub <= 4 then
		local most = MaxArmor(level)
		if item.sub > most then return false end
		if options.ownArmor and item.sub < most then return false end
	end
	return true
end

local function Better(a, b)
	if a.score ~= b.score then return a.score > b.score end
	if a.item.ilvl ~= b.item.ilvl then return a.item.ilvl > b.item.ilvl end
	return a.item.id < b.item.id
end

-- Clasifica todo lo que puedes conseguir para un hueco. options: level, kinds, hideDone, ownArmor
function ns.Rank(slot, options)
	local level, out = options.level, {}
	for _, entry in ipairs(Kinds(slot, level)) do
		for _, item in ipairs(Items(entry[1])) do
			if item.req > level then break end -- van ordenados por nivel
			if (not entry[2] or entry[2][item.sub]) and Usable(item, level, options) then
				local good
				for _, s in ipairs(Sources(item)) do
					if s.level <= level and SourceOK(s, item, options) then
						good = good or {}
						good[#good + 1] = s
					end
				end
				if good then
					local score = ItemScore(item, slot == "off" and "off" or "main")
					if score > 0 then
						out[#out + 1] = { item = item, score = score, sources = good, twoHand = entry[1] == "two" }
					end
				end
			end
		end
	end
	table.sort(out, Better)
	return out
end

-- Mejor combinacion de armas: { principal, izquierda }
function ns.BestWeapons(mains, offs, level)
	local titan = ns.spec.hands == "titan" and level >= 38
	local bestMain, bestOff, total, two = nil, nil, 0, nil
	for _, m in ipairs(mains) do
		if m.twoHand and not titan then
			two = two or m
		elseif not bestMain then
			bestMain = m
		end
	end
	for _, o in ipairs(offs) do
		if not (bestMain and o.item == bestMain.item and o.item.flags:find("u", 1, true)) then bestOff = o break end
	end
	total = (bestMain and bestMain.score or 0) + (bestOff and bestOff.score or 0)
	if two and two.score >= total then return two, nil end
	return bestMain, bestOff
end

---------------------------------------------------------------- lo que llevas puesto
local TWO = { INVTYPE_2HWEAPON = true }

-- Devuelve la puntuacion a superar y los enlaces de lo que llevas en ese hueco
function ns.Worn(slot)
	local info, low, links = ns.slotByKey[slot], nil, {}
	for _, inv in ipairs(info.inv) do
		local link = GetInventoryItemLink("player", inv)
		local score = link and ns.LinkScore(link, slot == "off" and "off" or "main") or 0
		if link then links[#links + 1] = link end
		if not low or score < low then low = score end
	end
	return low or 0, links
end

function ns.WearsTwoHand()
	local link = GetInventoryItemLink("player", 16)
	if not link then return false end
	local equip = select(9, GetItemInfo(link))
	return TWO[equip] or false
end

function ns.IsWorn(item)
	for inv = 1, 17 do
		if GetInventoryItemID("player", inv) == item.id then
			if not item.factor then return true end
			ItemStats(item)
			if LinkSuffix(GetInventoryItemLink("player", inv)) == item.suffix then return true end
		end
	end
	return false
end

---------------------------------------------------------------- textos
local function Zone(place)
	if not place or place == "" then return nil end
	local mapID = place:match("^i(%d+)$")
	if mapID then return ns.InstanceName(tonumber(mapID)), nil end
	local map, x, y = place:match("^(%d+),([%d.]+),([%d.]+)$")
	if not map then return nil end
	local name = GetMapNameByID(tonumber(map)) or "?"
	return name, { map = tonumber(map), x = tonumber(x), y = tonumber(y) }
end

function ns.InstanceName(mapID)
	local r = Ref("instances", mapID)
	if not r then return "?" end
	local journal, area = tonumber(r[3]), tonumber(r[4])
	local name = journal > 0 and EJ_GetInstanceInfo and EJ_GetInstanceInfo(journal)
	return name or area > 0 and GetMapNameByID(area) or r[1]
end

local function EncounterName(id)
	return EJ_GetEncounterInfo and EJ_GetEncounterInfo(id) or ns.encounters[id] or "?"
end

local function Where(place)
	local zone, point = Zone(place)
	if not zone then return "", nil end
	if point then return format(" — %s (%d, %d)", zone, floor(point.x + 0.5), floor(point.y + 0.5)), point end
	return " — " .. zone, nil
end

local RED, GREEN, GOLD, GREY = "|cffff6060", "|cff40ff40", "|cffffd100", "|cffa0a0a0"

-- Una procedencia en palabras: titulo, lineas de detalle y punto del mapa
function ns.Describe(s, item)
	local code = s.code
	if code == "q" then
		local q = Ref("quests", s.id)
		local name, lines, point = Name(q[1]), {}, nil
		local giver, id = q[6]:sub(1, 1), tonumber(q[6]:sub(2))
		if giver == "i" then
			lines[1] = L("Empieza con el objeto ", "Starts from the item ") .. (GetItemInfo(id) or "#" .. id)
		else
			local r = Ref(giver == "n" and "npcs" or "objects", id)
			local where
			if r then where, point = Where(r[3]) end
			if point then point.title = name end
			lines[1] = L("La da ", "Given by ") .. (r and Name(r[1]) or "?") .. (where or "")
		end
		if q[7] ~= "" then
			local previous = tonumber(q[7])
			if not Done(previous) then
				lines[#lines + 1] = L("Antes tienes que hacer: ", "You need to do first: ") .. Name(ns.previous[previous])
			end
		end
		if q[8] ~= "" then lines[#lines + 1] = L("Se hace en ", "Done in ") .. ns.InstanceName(tonumber(q[8])) end
		if q[9] == "1" then lines[#lines + 1] = L("Solo durante su evento festivo", "Only during its holiday event") end
		if Done(s.id) then lines[#lines + 1] = GREY .. L("Ya la hiciste", "Already done") .. "|r" end
		local inLog = GetQuestLogIndexByID and GetQuestLogIndexByID(s.id) or 0
		if inLog > 0 then lines[#lines + 1] = GREEN .. L("La tienes en tu registro", "It is in your quest log") .. "|r" end
		return L("Misión: ", "Quest: ") .. name .. (tonumber(q[3]) > 0 and format(L(" (nivel %d)", " (level %d)"), q[3]) or ""), lines, point
	elseif code == "b" or code == "r" then
		local enc, map, mode = s.text:match("^(%d+):(%d+)(%a?)$")
		local r = Ref("instances", tonumber(map))
		local title = L("Jefe: ", "Boss: ") .. EncounterName(tonumber(enc)) .. " — " .. ns.InstanceName(tonumber(map))
		if mode == "h" then title = title .. L(" (heroico)", " (heroic)")
		elseif mode == "f" then title = title .. L(" (buscador de bandas)", " (raid finder)") end
		local lines, need = {}, tonumber(mode == "h" and code == "b" and r[6] or r[5]) or 0
		if need > 0 then
			lines[1] = format(code == "b" and L("Mazmorra: el buscador te deja entrar desde el nivel %d", "Dungeon: the finder lets you in from level %d")
				or L("Banda: desde el nivel %d", "Raid: from level %d"), need)
		end
		return title, lines
	elseif code == "d" or code == "s" then
		local npc, map = s.text:match("^(%d+):(%d+)$")
		local r = npc ~= "0" and Ref("npcs", tonumber(npc))
		local info = Ref("instances", tonumber(map))
		local title = (r and L("Lo suelta ", "Dropped by ") .. Name(r[1]) or L("Lo sueltan varios enemigos", "Dropped by several enemies"))
			.. " — " .. ns.InstanceName(tonumber(map))
		local need = tonumber(info and info[5]) or 0
		return title, need > 0 and { format(code == "d" and L("Mazmorra: el buscador te deja entrar desde el nivel %d", "Dungeon: the finder lets you in from level %d")
			or L("Banda: desde el nivel %d", "Raid: from level %d"), need) } or {}
	elseif code == "x" or code == "X" then
		local map, heroic = tonumber(s.text:match("%d+")), s.text:find("h", 1, true)
		local info = Ref("instances", map)
		local need = tonumber(info and info[5]) or 0
		local lines = { L("No se sabe con seguridad qué enemigo o cofre lo tiene", "It is not certain which enemy or chest has it") }
		if heroic then
			lines[2] = L("Solo en modo heroico", "Heroic mode only")
		elseif need > 0 then
			lines[2] = format(L("Se puede entrar desde el nivel %d", "You can enter from level %d"), need)
		end
		return L("Se consigue en ", "Found in ") .. ns.InstanceName(map), lines
	elseif code == "n" then
		local r = Ref("npcs", s.id)
		local where, point = Where(r[3])
		if point then point.title = Name(r[1]) end
		return L("Lo suelta ", "Dropped by ") .. Name(r[1]) .. where, {}, point
	elseif code == "o" then
		local r = Ref("objects", s.id)
		local where, point = Where(r[3])
		if point then point.title = Name(r[1]) end
		return L("Dentro de ", "Found in ") .. Name(r[1]) .. where, {}, point
	elseif code == "O" then
		return L("En cofres y otros objetos del mundo", "In chests and other world objects"), {}
	elseif code == "g" then
		return format(L("Botín al azar de enemigos de nivel %s", "Random drop from level %s enemies"), s.text),
			{ L("Se puede vender: búscalo en la casa de subastas", "It can be traded: look in the auction house") }
	elseif code == "W" then
		return format(L("Botín al azar de enemigos de nivel %s", "Random drop from level %s enemies"), s.text), {}
	elseif code == "w" then
		return L("Jefe del mundo: ", "World boss: ") .. EncounterName(tonumber(s.text)), {}
	elseif code == "v" or code == "V" then
		local r = Ref("npcs", s.id)
		local where, point = Where(r[3])
		if point then point.title = Name(r[1]) end
		local lines = {}
		if item.rep then
			local faction, rank = item.rep:match("(%d+),(%d+)")
			local fname = GetFactionInfoByID and GetFactionInfoByID(tonumber(faction)) or ns.factions[tonumber(faction)]
			lines[1] = L("Necesitas reputación: ", "Reputation needed: ") .. (fname or "?") .. " — "
				.. (_G["FACTION_STANDING_LABEL" .. (tonumber(rank) + 1)] or rank)
		end
		if code == "V" then
			lines[#lines + 1] = L("Pieza de conjunto: suele pedir una ficha que sueltan los jefes de banda", "Set piece: it usually needs a token dropped by raid bosses")
		elseif item.quality >= 3 then
			lines[#lines + 1] = L("Puede pedir puntos u otra moneda en vez de oro", "It may ask for points or another currency instead of gold")
		end
		return L("Lo vende ", "Sold by ") .. Name(r[1]) .. where, lines, point
	elseif code == "c" then
		local line, skill, reagents = s.text:match("^(%d+):(%d+):([^:]*)")
		local p = ns.PROFESSION[tonumber(line)]
		local lines, list = {}, {}
		for id, count in reagents:gmatch("(%d+)x(%d+)") do
			list[#list + 1] = count .. " " .. (GetItemInfo(tonumber(id)) or "#" .. id)
		end
		if #list > 0 then lines[1] = L("Materiales: ", "Materials: ") .. table.concat(list, ", ") end
		lines[#lines + 1] = item.flags:find("b", 1, true) and L("Solo lo puedes fabricar tú", "Only you can craft it for yourself")
			or L("Te lo puede fabricar otro jugador, o búscalo en la subasta", "Another player can craft it, or look in the auction house")
		return format(L("Fabricado con %s", "Crafted with %s"), ES and p[1] or p[2])
			.. (tonumber(skill) > 1 and format(L(" (habilidad %s)", " (skill %s)"), skill) or ""), lines
	end
	return "?", {}
end
ns.COLOR = { red = RED, green = GREEN, gold = GOLD, grey = GREY }
