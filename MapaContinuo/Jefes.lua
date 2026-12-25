-- Mapa Continuo: donde esta cada jefe de una mazmorra o banda y cuales han muerto ya.
-- Aqui no se dibuja nada: MapaContinuo.lua pide la lista y la coloca.
local _, ns = ...

local FORGET_AFTER = 45 * 60 -- una mazmorra sin guardar se reinicia al rato de salir de ella

local saved            -- "mapa:dificultad" -> { name, time, dead = { [jefe] = true } }
local instance         -- donde esta el jugador: { map, difficulty, key, name, bosses }; nil si no hay jefes
local partial = {}     -- jefes de varias criaturas: { [jefe] = { [criatura] = true } }

------------------------------------------------------------
-- Datos
------------------------------------------------------------

local byMap = {}      -- "mapa[.piso]" -> lista de jefes
local byInstance = {} -- instancia -> lista de jefes

-- Compara nombres sin que importen mayusculas, espacios ni signos
local function Clean(name)
	return (name:lower():gsub("[%s%p]+", ""))
end

local function ParseCreatures(text)
	local list = {}
	for ids, names in text:gmatch("([%d,]*):([^;]+)") do
		local en, es = names:match("^([^|]*)|(.*)$")
		local creature = { ids = {}, names = { [Clean(en or names)] = true, [Clean(es or names)] = true } }
		for id in ids:gmatch("%d+") do creature.ids[tonumber(id)] = true end
		list[#list + 1] = creature
	end
	return list
end

for key, list in pairs(ns.bosses) do
	byMap[key] = {}
	for _, b in ipairs(list) do
		local boss = { instance = b[1], journal = b[2], x = b[3] / 10000, y = b[4] / 10000, display = b[5],
			en = b[6], es = b[7], encounters = {}, creatures = ParseCreatures(b[9]), mask = b[10], faction = b[11] }
		for id in b[8]:gmatch("%d+") do boss.encounters[tonumber(id)] = true end
		byMap[key][#byMap[key] + 1] = boss
		byInstance[boss.instance] = byInstance[boss.instance] or {}
		tinsert(byInstance[boss.instance], boss)
	end
end
ns.bosses = nil

-- El juego da el nombre oficial en su idioma; para el otro se usa el de los datos
function ns.BossName(boss, es, clientEs)
	if es and clientEs and boss.journal > 0 and EJ_GetEncounterInfo then
		local name = EJ_GetEncounterInfo(boss.journal)
		if name and name ~= "" then return name end
	end
	return es and boss.es or boss.en
end

------------------------------------------------------------
-- Que jefes hay
------------------------------------------------------------

-- Bit de la mascara del diario que corresponde a cada dificultad
local DIFFICULTY_BIT = { [1] = 1, [2] = 2, [3] = 1, [4] = 2, [5] = 4, [6] = 8 }

local function Appears(boss)
	if boss.faction ~= "" then
		local faction = UnitFactionGroup("player")
		if boss.faction == "A" and faction == "Horde" or boss.faction == "H" and faction == "Alliance" then return false end
	end
	local bit = instance and instance.map == boss.instance and DIFFICULTY_BIT[instance.difficulty]
	if bit and boss.mask > 0 and math.floor(boss.mask / bit) % 2 == 0 then return false end
	return true
end

-- Jefes de un piso; "dead" dice si ya murieron en la mazmorra donde esta el jugador
function ns.BossesIn(mapID, floor)
	local list, names = {}, {}
	for _, boss in ipairs(byMap[floor > 0 and mapID .. "." .. floor or tostring(mapID)] or {}) do
		if not names[boss.en] and Appears(boss) then
			names[boss.en] = true
			local entry = instance and instance.map == boss.instance and saved[instance.key]
			boss.dead = entry and entry.dead[boss.en] or false
			list[#list + 1] = boss
		end
	end
	return list
end

------------------------------------------------------------
-- Cuales han muerto
------------------------------------------------------------

local function Changed()
	if ns.OnBossesChanged then ns.OnBossesChanged() end
end

local function MarkDead(boss)
	local entry = saved[instance.key]
	if not entry then
		entry = { name = instance.name, dead = {} }
		saved[instance.key] = entry
	end
	entry.time = time()
	partial[boss] = nil
	if not entry.dead[boss.en] then
		entry.dead[boss.en] = true
		Changed()
	end
end

-- Los nombres de las listas de jefes guardados y los del diario no siempre son identicos
local function MarkByName(name)
	name = name and Clean(name) or ""
	if name == "" then return end
	local found
	for _, boss in ipairs(instance.bosses) do
		local official = Clean(ns.BossName(boss, true, true))
		if name == Clean(boss.en) or name == Clean(boss.es) or name == official then
			MarkDead(boss)
			return
		end
		for _, creature in ipairs(boss.creatures) do
			if creature.names[name] then found = found or boss end
		end
	end
	if found then MarkDead(found) end
end

local function GuidNPC(guid)
	-- En este cliente: 0xF13 + 0 + numero de NPC en cinco cifras + contador
	return guid and tonumber(guid:sub(6, 10), 16)
end

local function FindCreature(guid, name)
	local id = GuidNPC(guid)
	name = name and Clean(name) or ""
	for _, boss in ipairs(instance.bosses) do
		for i, creature in ipairs(boss.creatures) do
			if id and creature.ids[id] or creature.names[name] then return boss, i end
		end
	end
end

local function CreatureDied(guid, name)
	-- Los jugadores y sus mascotas no cuentan aunque se llamen igual
	local kind = guid and guid:sub(5, 5)
	if kind ~= "3" and kind ~= "5" then return end
	local boss, index = FindCreature(guid, name)
	if not boss then return end
	partial[boss] = partial[boss] or {}
	partial[boss][index] = true
	for i = 1, #boss.creatures do
		if not partial[boss][i] then return end
	end
	MarkDead(boss)
end

-- Si termina el combate con el jugador vivo y cayo una parte del grupo de jefes, el resto se rindio o desaparecio
local function CombatEnded()
	if UnitIsDeadOrGhost("player") then
		partial = {}
		return
	end
	local done = {}
	for boss in pairs(partial) do done[#done + 1] = boss end
	for _, boss in ipairs(done) do MarkDead(boss) end
end

-- Un jefe marcado que sigue vivo: la mazmorra se reinicio
local function CheckAlive(unit)
	local entry = saved[instance.key]
	if not entry or not UnitExists(unit) or UnitIsPlayer(unit) or UnitIsDead(unit) then return end
	if not UnitCanAttack("player", unit) then return end
	local boss = FindCreature(UnitGUID(unit), UnitName(unit))
	if boss and #boss.creatures == 1 and entry.dead[boss.en] then
		entry.dead[boss.en] = nil
		Changed()
	end
end

-- Los jefes que el propio juego tiene guardados para esta mazmorra
local function ReadLocks()
	if not instance then return end
	local remaining, _, total = GetInstanceLockTimeRemaining()
	if remaining and remaining > 0 then
		for i = 1, total or 0 do
			local name, _, killed = GetInstanceLockTimeRemainingEncounter(i)
			if killed then MarkByName(name) end
		end
	end
	for i = 1, GetNumSavedInstances() or 0 do
		local name, _, _, difficulty, locked, _, _, _, _, _, encounters = GetSavedInstanceInfo(i)
		if locked and name == instance.name and difficulty == instance.difficulty then
			for n = 1, encounters or 0 do
				local boss, _, killed = GetSavedInstanceEncounterInfo(i, n)
				if killed then MarkByName(boss) end
			end
		end
	end
end

------------------------------------------------------------
-- Entrar, salir y reiniciar
------------------------------------------------------------

local watcher = CreateFrame("Frame")
local INSIDE = { "COMBAT_LOG_EVENT_UNFILTERED", "ENCOUNTER_END", "PLAYER_REGEN_ENABLED", "PLAYER_TARGET_CHANGED",
	"UPDATE_MOUSEOVER_UNIT", "UPDATE_INSTANCE_INFO", "INSTANCE_LOCK_START" }

local function UpdateInstance()
	local old = instance and instance.key
	-- Mientras se estuvo dentro la mazmorra seguia viva
	if old and saved[old] then saved[old].time = time() end
	instance = nil
	local name, kind, difficulty, _, _, _, _, map = GetInstanceInfo()
	if kind and kind ~= "none" and byInstance[map] then
		instance = { map = map, difficulty = difficulty, key = map .. ":" .. difficulty, name = name, bosses = byInstance[map] }
	end
	local key = instance and instance.key
	if key ~= old then
		partial = {}
		local entry = saved[key]
		if entry and time() - entry.time > FORGET_AFTER then saved[key] = nil end
	end
	for _, event in ipairs(INSIDE) do
		if instance then watcher:RegisterEvent(event) else watcher:UnregisterEvent(event) end
	end
	if instance then
		RequestRaidInfo() -- responde con UPDATE_INSTANCE_INFO
		ReadLocks()
	end
	Changed()
end

-- "%s ha sido reiniciada." -> patron que devuelve el nombre
local resetPattern
local function InstanceReset(message)
	if not resetPattern then
		resetPattern = "^" .. INSTANCE_RESET_SUCCESS:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%d?%%?%$?s", "(.+)") .. "$"
	end
	local name = message:match(resetPattern)
	if not name then return end
	for key, entry in pairs(saved) do
		if entry.name == name then saved[key] = nil end
	end
	Changed()
end

watcher:RegisterEvent("PLAYER_LOGIN")
watcher:SetScript("OnEvent", function(self, event, ...)
	if event == "COMBAT_LOG_EVENT_UNFILTERED" then
		local _, what, _, _, _, _, _, guid, name = ...
		if what == "UNIT_DIED" and instance then CreatureDied(guid, name) end
	elseif event == "PLAYER_LOGIN" then
		MapaContinuoDB = MapaContinuoDB or {}
		local all = MapaContinuoDB.bosses or {}
		MapaContinuoDB.bosses = all
		local who = UnitName("player") .. "-" .. GetRealmName()
		all[who] = all[who] or {}
		saved = all[who]
		self:RegisterEvent("PLAYER_ENTERING_WORLD")
		self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		self:RegisterEvent("PLAYER_DIFFICULTY_CHANGED")
		self:RegisterEvent("PLAYER_LOGOUT")
		self:RegisterEvent("CHAT_MSG_SYSTEM")
		self:RegisterEvent("LFG_PROPOSAL_SUCCEEDED")
		UpdateInstance()
	elseif event == "CHAT_MSG_SYSTEM" then
		InstanceReset((...))
	elseif event == "LFG_PROPOSAL_SUCCEEDED" then
		-- El buscador siempre lleva a una mazmorra nueva
		if not instance then wipe(saved) end
	elseif event == "PLAYER_LOGOUT" then
		if instance and saved[instance.key] then saved[instance.key].time = time() end
	elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_DIFFICULTY_CHANGED" then
		UpdateInstance()
	elseif instance then
		if event == "ENCOUNTER_END" then
			local id, name, _, _, success = ...
			if success == 1 then
				for _, boss in ipairs(instance.bosses) do
					if boss.encounters[id] and Appears(boss) then
						MarkDead(boss)
						return
					end
				end
				MarkByName(name)
			end
		elseif event == "PLAYER_REGEN_ENABLED" then
			CombatEnded()
		elseif event == "PLAYER_TARGET_CHANGED" then
			CheckAlive("target")
		elseif event == "UPDATE_MOUSEOVER_UNIT" then
			CheckAlive("mouseover")
		else
			ReadLocks()
		end
	end
end)
