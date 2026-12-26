-- Mapa Continuo: mapa del mundo sin saltos entre zonas para el cliente 5.4.8 (18414).
-- Idea de OpenMap (openmap.world); codigo propio. Todo el arte se carga del juego. GPLv3.
local ADDON, ns = ...

-- Idioma: el del juego hasta que el jugador elija otro
local CLIENT_ES = GetLocale():find("^es") ~= nil
local ES = CLIENT_ES
local function T(es, en) return ES and es or en end

-- El juego solo da los nombres en su idioma; para el otro se usa la tabla de Nombres.lua
local function MapName(id, fallback)
	local names = ns.mapNames[id]
	local own = GetMapNameByID(id)
	local clientHasIt = ES and CLIENT_ES or not ES and GetLocale():find("^en") ~= nil
	if names and not (clientHasIt and own) then return ES and names[2] or names[1] end
	return own or fallback
end

local WORLD_MAP_PATH = "Interface\\WorldMap\\"
local ASPECT = 668 / 1002 -- alto / ancho de cualquier mapa del juego
local MIN_WIDTH = 900     -- para que quepan los botones de arriba
local MARGIN = 200        -- pixeles que se dibujan de mas alrededor de la ventana

-- Escenas: 1 Azeroth, 2 Terrallende, 3 el mapa donde estas (mazmorras, islas sueltas...)
-- La unidad de posicion es el ancho de la escena completa.
local AZEROTH, OUTLAND, LOCAL = 1, 2, 3
local MAX_ZOOM = { 57000, 17500, 4000 } -- pixeles por unidad

local db
local frame, view
local layer -- el terreno: se coloca una vez y el zoom solo le cambia la escala
local marks -- iconos y nombres, que no cambian de tamano
local scene = AZEROTH
local cx, cy, zoom = 0.5, ASPECT / 2, 1000
local targetZoom, anchorX, anchorY
local originX, originY = 0, 0 -- punto de la escena en el centro de "marks"
local marksZoom = 1           -- zoom con el que se eligieron los iconos
local dirty = true            -- hay que volver a elegir los iconos
local fresh = true            -- ademas ha cambiado la escena: hay que volver a poner el terreno
local localMap = {}           -- mapa de la escena 3
local opening = false         -- falta centrar el mapa recien abierto

------------------------------------------------------------
-- Utilidades
------------------------------------------------------------

local function Clamp(v, lo, hi)
	if v < lo then return lo elseif v > hi then return hi end
	return v
end

-- Paso suave: 0 al llegar a "from", 1 al llegar a "to"
local function Fade(v, from, to)
	local t = Clamp((v - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

-- Tamano real (potencia de 2, minimo 32) del archivo que guarda una pieza de "size" pixeles
local function FileSize(size)
	local file = 32
	while file < size do file = file * 2 end
	return file
end

------------------------------------------------------------
-- Piezas
------------------------------------------------------------

-- Cada mapa son 4x3 texturas de 256; solo se ven 1002x668 pixeles
local function BuildTiles(prefix)
	local list = {}
	for row = 0, 2 do
		for col = 0, 3 do
			local w = col == 3 and 1002 - 768 or 256
			local h = row == 2 and 668 - 512 or 256
			list[#list + 1] = { prefix .. (row * 4 + col + 1), col * 256, row * 256, w, h, w / 256, h / 256 }
		end
	end
	return list
end

local function AddPiece(list, folder, name, x, y, w, h)
	local path = WORLD_MAP_PATH .. folder .. "\\" .. name
	local cols, rows = math.ceil(w / 256), math.ceil(h / 256)
	for row = 0, rows - 1 do
		local ph = row < rows - 1 and 256 or h - row * 256
		for col = 0, cols - 1 do
			local pw = col < cols - 1 and 256 or w - col * 256
			local n = row * cols + col + 1
			local real = ns.fileSizes[(folder .. "\\" .. name .. n):lower()]
			list[#list + 1] = { path .. n, x + col * 256, y + row * 256, pw, ph,
				pw / (real and real[1] or FileSize(pw)), ph / (real and real[2] or FileSize(ph)) }
		end
	end
end

local function BuildPieces(file)
	local data = ns.pieces[file:lower()]
	if not data then return nil end
	local list = {}
	for name, x, y, w, h in data:gmatch("([^,;]+),(%d+),(%d+),(%d+),(%d+)") do
		AddPiece(list, file, name, tonumber(x), tonumber(y), tonumber(w), tonumber(h))
	end
	return list
end

------------------------------------------------------------
-- Bordes difuminados
------------------------------------------------------------

-- El cliente 5.4.8 no tiene mascaras: cada textura que toca el borde se parte en trozos con un
-- degradado de transparencia. Ciudades y continentes usan una curva suave de tres tramos; las
-- zonas, que tienen muchas mas piezas, uno solo para no multiplicar las texturas.
local SMOOTH = { { 0, 0 }, { 0.33, 0.25 }, { 0.67, 0.75 }, { 1, 1 } }
local LINEAR = { { 0, 0 }, { 1, 1 } }
local Feather
do

local CORNER_ROWS = 3 -- filas por tramo en las esquinas, donde cambian las dos direcciones

-- Tramos { desde, hasta, opacidad inicial, opacidad final } de un eje
local function BuildBands(from, to, feather, ramp)
	local bands = {}
	for i = 1, #ramp - 1 do
		bands[i] = { from + ramp[i][1] * feather, from + ramp[i + 1][1] * feather, ramp[i][2], ramp[i + 1][2] }
	end
	bands[#ramp] = { from + feather, to - feather, 1, 1 }
	for i = #ramp - 1, 1, -1 do
		bands[#bands + 1] = { to - ramp[i + 1][1] * feather, to - ramp[i][1] * feather, ramp[i + 1][2], ramp[i][2] }
	end
	return bands
end

-- Parte de un tramo que cae entre a y b, con su opacidad en cada extremo
local function CutBand(band, a, b)
	local from, to = math.max(a, band[1]), math.min(b, band[2])
	if to - from < 0.01 then return nil end
	local slope = (band[4] - band[3]) / (band[2] - band[1])
	return from, to, band[3] + (from - band[1]) * slope, band[3] + (to - band[1]) * slope
end

-- Trozo de la textura t con su propio recorte. a1 es la opacidad a la izquierda (o arriba)
-- y a2 a la derecha (o abajo)
local function AddCell(list, t, x1, y1, x2, y2, orient, a1, a2)
	local u, v = t[6] / t[4], t[7] / t[5]
	list[#list + 1] = { t[1], x1, y1, x2 - x1, y2 - y1, (x2 - t[2]) * u, (y2 - t[3]) * v,
		(x1 - t[2]) * u, (y1 - t[3]) * v, orient, a1, a2 }
end

function Feather(tiles, crop, ramp)
	local list = {}
	local across, down = BuildBands(crop[1], crop[3], crop[5], ramp), BuildBands(crop[2], crop[4], crop[6], ramp)
	for i = 1, #tiles do
		local t = tiles[i]
		for r = 1, #down do
			local y1, y2, top, bottom = CutBand(down[r], t[3], t[3] + t[5])
			if y1 then
				for c = 1, #across do
					local x1, x2, left, right = CutBand(across[c], t[2], t[2] + t[4])
					if x1 then
						if left == right then
							AddCell(list, t, x1, y1, x2, y2, "VERTICAL", top * left, bottom * left)
						elseif top == bottom then
							AddCell(list, t, x1, y1, x2, y2, "HORIZONTAL", left * top, right * top)
						else
							for n = 1, CORNER_ROWS do
								local step = (y2 - y1) / CORNER_ROWS
								local mid = top + (bottom - top) * (n - 0.5) / CORNER_ROWS
								AddCell(list, t, x1, y1 + step * (n - 1), x2, y1 + step * n, "HORIZONTAL", left * mid, right * mid)
							end
						end
					end
				end
			end
		end
	end
	return list
end

end

-- Las zonas no tienen marco: solo se suaviza el corte de la hoja
local SHEET = { 0, 0, 1002, 668, 60, 60 }

local LOCAL_RECT = { x = 0, y = 0, w = 1, h = ASPECT }
local worldTiles = BuildTiles(WORLD_MAP_PATH .. "World\\World")
local continents, zones, zoneByID = {}, {}, {}

local function LoadData()
	for id, c in pairs(ns.continents) do
		continents[id] = { id = id, scene = AZEROTH, x = c[2], y = c[3], w = c[4], h = c[5],
			tiles = Feather(BuildTiles(WORLD_MAP_PATH .. c[1] .. "\\" .. c[1]), ns.crops[c[1]:lower()], SMOOTH), file = c[1] }
	end
	continents[466] = { id = 466, scene = OUTLAND, x = 0, y = 0, w = 1, h = ASPECT,
		tiles = BuildTiles(WORLD_MAP_PATH .. "Expansion01\\Expansion01"), file = "Outland" }
	for id, z in pairs(ns.zones) do
		local zone = { id = id, file = z[1], scene = z[2], cont = z[3], kind = z[4],
			x = z[5], y = z[6], w = z[7], h = z[8] }
		zone.level = zone.file == "Dalaran" and 1 or 0
		zoneByID[id] = zone
		if zone.kind > 0 then zones[#zones + 1] = zone end
	end
	-- Orden fijo para que las texturas no cambien de sitio al redibujar; ciudades al final
	table.sort(zones, function(a, b)
		if a.kind ~= b.kind then return a.kind < b.kind end
		return a.id < b.id
	end)
	-- Donde dos zonas se enciman, siempre queda arriba la misma
	for i = 1, #zones do
		local a = zones[i]
		a.sub = a.kind == 2 and 7 or -8
		for j = 1, a.kind == 2 and 0 or i - 1 do
			local b = zones[j]
			if a.scene == b.scene and a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h then
				a.sub = math.min(6, math.max(a.sub, b.sub + 1))
			end
		end
	end
end

-- Las piezas se preparan la primera vez que se ve la zona
local function ZoneTiles(zone)
	if not zone.tiles then
		if zone.kind == 2 then
			local suffix = zone.level > 0 and zone.level .. "_" or ""
			zone.tiles = Feather(BuildTiles(WORLD_MAP_PATH .. zone.file .. "\\" .. zone.file .. suffix),
				ns.crops[zone.file:lower()] or SHEET, SMOOTH)
		else
			zone.tiles = Feather(BuildPieces(zone.file) or {}, SHEET, LINEAR)
		end
	end
	return zone.tiles
end

------------------------------------------------------------
-- Dibujo
------------------------------------------------------------

local labels, labelCount = {}, 0
local pins, pinCount = {}, 0
local halfW, halfH = 1, 1

local function OnScreen(x1, y1, x2, y2)
	return x2 > -halfW and x1 < halfW and y2 > -halfH and y1 < halfH
end

------------------------------------------------------------
-- Terreno
------------------------------------------------------------

-- Cada pieza se coloca una sola vez, con el tamano que tendria a este zoom; despues, acercar o
-- mover el mapa es escalar o mover la capa entera
local BASE = { 10000, 5000, 1500 }
local FRAME_TIME = 4  -- milisegundos por fotograma para poner piezas nuevas mientras se usa el mapa
local FRESH_TIME = 30 -- lo mismo, al abrir el mapa o saltar a otro sitio

local NeedsTerrain, StartTerrain, RunTerrain, UpdateAlphas, ClampCenter -- lo que usa el resto
local jobCount = 0 -- mapas que faltan por recorrer

do

local LAYERS = { world = "BACKGROUND", cont = "BACKGROUND", zone = "BORDER", city = "BORDER" }
local pools = {}
for name in pairs(LAYERS) do
	-- shown: texturas a la vista. free[first..last]: cola de las que se pueden reutilizar
	pools[name] = { shown = {}, free = {}, first = 1, last = 0, alpha = 1, draw = LAYERS[name] }
end

-- Siempre con degradado, aunque sea plano: SetAlpha y el degradado se pisan entre si.
-- En vertical el primer color es el de abajo
local function Shade(tex, alpha)
	local t = tex.tile
	local a1, a2 = (t[11] or 1) * alpha, (t[12] or 1) * alpha
	if t[10] == "HORIZONTAL" then
		tex:SetGradientAlpha("HORIZONTAL", 1, 1, 1, a1, 1, 1, 1, a2)
	else
		tex:SetGradientAlpha("VERTICAL", 1, 1, 1, a2, 1, 1, 1, a1)
	end
	tex.alpha = alpha
end

-- Una textura libre; se empieza por la que lleva mas tiempo sin usarse
local function GetTexture(pool)
	while pool.first <= pool.last do
		local tex = pool.free[pool.first]
		pool.free[pool.first] = nil
		pool.first = pool.first + 1
		tex.queued = nil
		if not tex.visible then
			tex.tile.tex = nil
			return tex
		end
	end
	return layer:CreateTexture(nil, pool.draw)
end

-- Una pieza que ya estuvo a la vista conserva su textura y solo hay que mostrarla
local function ShowTile(pool, map, t, sub)
	local tex = t.tex
	if not tex then
		tex = GetTexture(pool)
		tex.tile, t.tex = t, tex
		if tex.path ~= t[1] then
			tex:SetTexture(t[1])
			tex.path = t[1]
		end
		if tex.sub ~= sub then
			tex:SetDrawLayer(pool.draw, sub)
			tex.sub = sub
		end
		local base = BASE[scene]
		local sx, sy = map.w * base / 1002, map.h * base / 668
		tex:SetTexCoord(t[8] or 0, t[6], t[9] or 0, t[7])
		local left, top, width, height = map.x * base + t[2] * sx, map.y * base + t[3] * sy, t[4] * sx, t[5] * sy
		tex:SetWidth(width)
		tex:SetHeight(height)
		tex:SetPoint("TOPLEFT", layer, "TOPLEFT", left, -top)
		tex.left, tex.top, tex.right, tex.bottom = left, top, left + width, top + height
		tex.alpha = nil
	end
	if tex.alpha ~= pool.alpha then Shade(tex, pool.alpha) end
	tex.visible = true
	tex:Show()
	pool.shown[#pool.shown + 1] = tex
	return tex
end

-- Opacidad de continentes, zonas y ciudades a un zoom
local function Alphas(z)
	if scene == LOCAL then return 0, 1, 0 end
	-- Terrallende es un solo continente; su zoom equivale a otro mas alto en Azeroth
	if scene == OUTLAND then z = z * 3.27 end
	return scene == OUTLAND and 1 or Fade(z, 1200, 2400), Fade(z, 2600, 5500), Fade(z, 8500, 15000)
end

local function SetPoolAlpha(name, alpha)
	local pool = pools[name]
	-- Los cambios que no se notan se dejan pasar
	if alpha == pool.alpha or math.abs(alpha - pool.alpha) < 0.06 and alpha > 0 and alpha < 1 then return end
	pool.alpha = alpha
	for i = 1, #pool.shown do Shade(pool.shown[i], alpha) end
end

function UpdateAlphas()
	local cont, zone, city = Alphas(zoom)
	SetPoolAlpha("cont", cont)
	SetPoolAlpha("zone", zone)
	SetPoolAlpha("city", city)
end

-- Centro mas cercano a x, y que no se sale de la escena con el zoom z
function ClampCenter(x, y, z)
	local limitX = math.min(0.5, view:GetWidth() / 2 / z)
	local limitY = math.min(ASPECT / 2, view:GetHeight() / 2 / z)
	return Clamp(x, limitX, 1 - limitX), Clamp(y, limitY, ASPECT - limitY)
end

-- Parte de la escena que se ve ahora y la que se vera al terminar el acercamiento. Con "detail",
-- al acercar solo cuenta la segunda: las zonas de alrededor van a salir de la ventana
local function VisibleArea(detail)
	local w, h = view:GetWidth() / 2, view:GetHeight() / 2
	local x1, y1, x2, y2 = cx - w / zoom, cy - h / zoom, cx + w / zoom, cy + h / zoom
	if targetZoom then
		local x, y = ClampCenter(cx + anchorX / zoom - anchorX / targetZoom, cy + anchorY / zoom - anchorY / targetZoom, targetZoom)
		if detail and targetZoom > zoom then x1, y1, x2, y2 = 1, 1, 0, 0 end
		x1, x2 = math.min(x1, x - w / targetZoom), math.max(x2, x + w / targetZoom)
		y1, y2 = math.min(y1, y - h / targetZoom), math.max(y2, y + h / targetZoom)
	end
	return math.max(x1, 0), math.max(y1, 0), math.min(x2, 1), math.min(y2, ASPECT)
end

-- Partes de la escena con el terreno puesto o poniendose: el fondo y las zonas y ciudades
local wide, detail = {}, {}
local jobs = {}               -- { area, pool, mapa, piezas }
local job, jobTile, pass = 1, 1, 0
local leftovers = false       -- quedan piezas de sobra por quitar

local function AddJob(area, poolName, map, tiles)
	if map.x > area.x2 or map.x + map.w < area.x1 or map.y > area.y2 or map.y + map.h < area.y1 then return end
	jobCount = jobCount + 1
	local j = jobs[jobCount]
	if not j then
		j = {}
		jobs[jobCount] = j
	end
	j.area, j.pool, j.map, j.tiles = area, pools[poolName], map, tiles
end

local function SetArea(area)
	local x1, y1, x2, y2 = VisibleArea(area == detail)
	local extra = area == detail and 0.15 or 0.3 -- las zonas llevan muchas mas piezas que el fondo
	local mx, my = (x2 - x1) * extra, (y2 - y1) * extra
	area.x1, area.y1 = math.max(0, x1 - mx), math.max(0, y1 - my)
	area.x2, area.y2 = math.min(1, x2 + mx), math.min(ASPECT, y2 + my)
end

-- Si falta terreno a la vista o, con el mapa quieto, sobra mucho fuera de ella
local function BadArea(area)
	local x1, y1, x2, y2 = VisibleArea(area == detail)
	local most = area == detail and 1.7 or 2.5
	return x1 < area.x1 or y1 < area.y1 or x2 > area.x2 or y2 > area.y2
		or not targetZoom and (area.x2 - area.x1 > most * (x2 - x1) or area.y2 - area.y1 > most * (y2 - y1))
end

function NeedsTerrain()
	if fresh or leftovers and not targetZoom then return true end
	local cont, zone, city = Alphas(targetZoom or zoom)
	if (cont > 0) ~= wide.cont or (zone > 0) ~= detail.zone or (city > 0) ~= detail.city then return true end
	return BadArea(wide) or zone > 0 and BadArea(detail)
end

-- Quita las piezas que no se han usado en la ultima pasada. A medio acercar se quedan las que
-- todavia estan a la vista
local function Sweep(moving)
	local base = BASE[scene]
	local w, h = view:GetWidth() / 2 / zoom, view:GetHeight() / 2 / zoom
	local x1, y1, x2, y2 = (cx - w) * base, (cy - h) * base, (cx + w) * base, (cy + h) * base
	leftovers = false
	for _, pool in pairs(pools) do
		local shown, kept = pool.shown, 0
		for i = 1, #shown do
			local tex = shown[i]
			shown[i] = nil
			local keep = tex.pass == pass
			if not keep and moving and tex.left < x2 and tex.right > x1 and tex.top < y2 and tex.bottom > y1 then
				keep, leftovers = true, true
			end
			if keep then
				kept = kept + 1
				shown[kept] = tex
			else
				tex:Hide()
				tex.visible = nil
				if not tex.queued then
					tex.queued = true
					pool.last = pool.last + 1
					pool.free[pool.last] = tex
				end
			end
		end
	end
end

-- Prepara la lista de mapas; las piezas las va poniendo RunTerrain
function StartTerrain()
	SetArea(wide)
	SetArea(detail)
	local cont, zone, city = Alphas(targetZoom or zoom)
	wide.cont, detail.zone, detail.city = cont > 0, zone > 0, city > 0
	jobCount, job, jobTile, pass = 0, 1, 1, pass + 1
	if wide.scene ~= scene or wide.map ~= localMap then Sweep() end -- nada de lo anterior sirve
	wide.scene, wide.map = scene, localMap
	if scene == LOCAL then
		AddJob(wide, "world", LOCAL_RECT, localMap.tiles)
		if localMap.pieces then AddJob(detail, "zone", LOCAL_RECT, localMap.pieces) end
		return
	end
	if scene == AZEROTH then AddJob(wide, "world", LOCAL_RECT, worldTiles) end
	if wide.cont then
		for _, c in pairs(continents) do
			if c.scene == scene then AddJob(wide, "cont", c, c.tiles) end
		end
	end
	for i = 1, #zones do
		local z = zones[i]
		if z.scene == scene and (z.kind == 2 and detail.city or z.kind ~= 2 and detail.zone) then
			AddJob(detail, z.kind == 2 and "city" or "zone", z)
		end
	end
end

-- Pone las piezas que faltan durante "limit" milisegundos como mucho; el resto queda para el
-- siguiente fotograma. Al terminar quita las que sobran
function RunTerrain(limit)
	local start = debugprofilestop()
	while job <= jobCount do
		local j = jobs[job]
		local area, map, tiles = j.area, j.map, j.tiles or ZoneTiles(j.map)
		local left, right = (area.x1 - map.x) / map.w * 1002, (area.x2 - map.x) / map.w * 1002
		local top, bottom = (area.y1 - map.y) / map.h * 668, (area.y2 - map.y) / map.h * 668
		for i = jobTile, #tiles do
			local t = tiles[i]
			if t[2] < right and t[2] + t[4] > left and t[3] < bottom and t[3] + t[5] > top then
				local tex = t.tex
				if tex and tex.visible then
					tex.pass = pass
				else
					ShowTile(j.pool, map, t, map.sub or j.pool == pools.cont and 1 or 0).pass = pass
					if debugprofilestop() - start > limit then
						jobTile = i + 1
						return
					end
				end
			end
		end
		job, jobTile = job + 1, 1
		if debugprofilestop() - start > limit then return end
	end
	jobCount = 0
	Sweep(targetZoom)
end

end

-- Lleva las dos capas a la posicion y el zoom actuales
local function MoveLayers()
	local base = BASE[scene]
	layer:SetScale(zoom / base)
	layer:SetPoint("TOPLEFT", view, "CENTER", -cx * base, cy * base) -- en unidades de la propia capa
	marks:SetPoint("CENTER", view, "CENTER", (originX - cx) * zoom, (cy - originY) * zoom)
end

------------------------------------------------------------
-- Iconos y nombres
------------------------------------------------------------

-- Coloca un icono a x, y pixeles del centro y recuerda que punto de la escena es
local function Place(mark, x, y)
	mark.sx, mark.sy = originX + x / zoom, originY + y / zoom
	mark:SetPoint("CENTER", marks, "CENTER", x, -y)
end

local function Replace(list, count)
	for i = 1, count do
		local mark = list[i]
		mark:SetPoint("CENTER", marks, "CENTER", (mark.sx - originX) * zoom, (originY - mark.sy) * zoom)
	end
end

local function SetLevel(pin, level)
	if pin:GetFrameLevel() ~= level then pin:SetFrameLevel(level) end
end

local function DrawLabel(text, x, y, size, r, g, b)
	local px, py = (x - originX) * zoom, (y - originY) * zoom
	if not OnScreen(px - 50, py - 10, px + 50, py + 10) then return end
	labelCount = labelCount + 1
	local label = labels[labelCount]
	if not label then
		label = marks:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		labels[labelCount] = label
	end
	if label.size ~= size then
		label:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
		label.size = size
	end
	label:SetTextColor(r, g, b)
	if label.text ~= text then
		label:SetText(text)
		label.text = text
	end
	Place(label, px, py)
	label:Show()
end

-- Distancia al centro de un mapa, medida en "tamanos de mapa"
local function CenterDistance(map, x, y)
	local dx = (x - map.x - map.w / 2) / map.w
	local dy = (y - map.y - map.h / 2) / map.h
	return dx * dx + dy * dy
end

-- Los rectangulos de las zonas se enciman: gana la ciudad visible y, si no, la zona cuyo
-- terreno esta en el punto y tiene el centro mas cerca
local function ZoneAt(x, y, needTerrain)
	local best, bestScore
	for i = 1, #zones do
		local z = zones[i]
		if z.scene == scene and x >= z.x and x <= z.x + z.w and y >= z.y and y <= z.y + z.h then
			local score = CenterDistance(z, x, y)
			local ok = true
			if z.kind == 2 then
				ok = zoom > 11000 or z.scene == OUTLAND and zoom > 3500
				score = score - 10
			elseif needTerrain then
				ok = false
				local px, py = (x - z.x) / z.w * 1002, (y - z.y) / z.h * 668
				local tiles = ZoneTiles(z)
				for j = 1, #tiles do
					local t = tiles[j]
					if px >= t[2] and px <= t[2] + t[4] and py >= t[3] and py <= t[3] + t[5] then
						ok = true
						break
					end
				end
			end
			if ok and (not best or score < bestScore) then best, bestScore = z, score end
		end
	end
	return best
end

------------------------------------------------------------
-- NPC (addon NPC Mapa)
------------------------------------------------------------

local spawnCache = {}

local function Spawns(mapID, level)
	local api = NPCMapa
	local map = api and api.maps[mapID]
	local list = map and map[level]
	if not list then return nil end
	if not spawnCache[list] then
		local parsed = {}
		for id, x, y in list:gmatch("(%d+),(%d+),(%d+)") do
			parsed[#parsed + 1] = { tonumber(id), x / 10000, y / 10000 }
		end
		spawnCache[list] = parsed
	end
	return spawnCache[list]
end

local StartDrag, StopDrag, ClickMap, SetScene -- definidas mas abajo

local function Pin_OnEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local lines = 0
	for i = 1, pinCount do
		local pin = pins[i]
		if (pin == self or pin:IsMouseOver()) and lines < 8 then
			local _, _, name, title = NPCMapa.GetNPC(pin.npc, ES)
			if lines > 0 then GameTooltip:AddLine(" ") end
			GameTooltip:AddLine(name, 1, 0.82, 0)
			if title ~= "" then GameTooltip:AddLine(title, 1, 1, 1) end
			GameTooltip:AddLine(pin.label, 0.6, 0.8, 1)
			lines = lines + 1
		end
	end
	GameTooltip:Show()
end

local function GetPin()
	pinCount = pinCount + 1
	local pin = pins[pinCount]
	if not pin then
		pin = CreateFrame("Button", nil, marks)
		pin:SetWidth(16)
		pin:SetHeight(16)
		pin.texture = pin:CreateTexture(nil, "ARTWORK")
		pin.texture:SetAllPoints(pin)
		pin:SetScript("OnEnter", Pin_OnEnter)
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		-- El icono no debe estorbar: arrastrar y hacer clic funcionan igual que en el mapa
		pin:SetScript("OnMouseDown", function(_, button) StartDrag(button) end)
		pin:SetScript("OnMouseUp", function(_, button) StopDrag(button) end)
		pins[pinCount] = pin
	end
	return pin
end

local function DrawSpawns(map, mapID, level)
	local list = Spawns(mapID, level)
	if not list then return end
	local lvl = view:GetFrameLevel() + 5
	for i = 1, #list do
		local s = list[i]
		local x, y = (map.x + s[2] * map.w - originX) * zoom, (map.y + s[3] * map.h - originY) * zoom
		if OnScreen(x, y, x, y) then
			local cat, faction = NPCMapa.GetNPC(s[1])
			if NPCMapa.IsVisible(cat, faction) then
				local pin = GetPin()
				if pin.npc ~= s[1] or pin.es ~= ES then
					pin.npc, pin.es = s[1], ES
					NPCMapa.SetPinLook(pin, cat, ES)
				end
				SetLevel(pin, lvl)
				Place(pin, x, y)
				pin:Show()
			end
		end
	end
end

------------------------------------------------------------
-- Barcos y zepelines
------------------------------------------------------------

local ART = "Interface\\AddOns\\MapaContinuo\\Arte\\"
local ROUTE_KINDS = {
	b = { "barco", "Barco a %s", "Ship to %s" },
	z = { "zepelin", "Zepelín a %s", "Zeppelin to %s" },
	t = { "tortuga", "Tortuga a %s", "Turtle ferry to %s" },
}
local ROUTE_COLORS = { A = { 0.45, 0.75, 1 }, H = { 1, 0.4, 0.33 }, N = { 1, 0.86, 0.35 } }
local STOP_SIZE = 24
local DOT_GAP = 13 -- pixeles entre los puntos de una ruta

local routes = {}
local stops, stopCount = {}, 0
local dots, dotCount = {}, 0
local hovered -- icono de puerto bajo el raton

local function LoadRoutes()
	for i, r in ipairs(ns.routes) do
		local points, length = {}, 0
		for x, y in r[7]:gmatch("([%d%.]+) ([%d%.]+)") do
			x, y = tonumber(x), tonumber(y)
			local last = points[#points]
			if last then length = length + math.sqrt((x - last[1]) ^ 2 + (y - last[2]) ^ 2) end
			points[#points + 1] = { x, y, length } -- length: distancia recorrida hasta el punto
		end
		local route = { kind = r[1], faction = r[2], points = points }
		local first, last = points[1], points[#points]
		local function Port(mapID, names, point)
			return { route = route, x = point[1], y = point[2], mapID = mapID, names = names }
		end
		route.from, route.to = Port(r[3], r[5], first), Port(r[4], r[6], last)
		route.from.dest, route.to.dest = route.to, route.from
		routes[i] = route
	end
end

-- Solo se muestran los transportes que puede usar el personaje, salvo que se pidan todos
local function RouteVisible(route)
	if db.allRoutes or route.faction == "N" then return true end
	local faction = UnitFactionGroup("player")
	return faction ~= "Alliance" and faction ~= "Horde" or faction:sub(1, 1) == route.faction
end

-- Resalta las rutas del puerto senalado y apaga las demas
local function ColorDot(dot)
	local c = ROUTE_COLORS[dot.route.faction]
	local alpha = 0.75
	if hovered then
		alpha = 0.2
		for i = 1, #hovered.ports do
			if hovered.ports[i].route == dot.route then alpha = 1 end
		end
	end
	dot:SetVertexColor(c[1], c[2], c[3], alpha)
end

local function ColorDots()
	for i = 1, #dots do ColorDot(dots[i]) end -- tambien los ocultos, que se reutilizan
end

local function DrawDot(route, x, y)
	dotCount = dotCount + 1
	local dot = dots[dotCount]
	if not dot then
		dot = marks:CreateTexture(nil, "ARTWORK")
		dot:SetTexture(ART .. "punto")
		dot:SetWidth(8)
		dot:SetHeight(8)
		dots[dotCount] = dot
	end
	if dot.route ~= route or hovered then
		dot.route = route
		ColorDot(dot)
	end
	Place(dot, x, y)
	dot:Show()
end

-- Recorta el intervalo t1..t2 de un segmento a la franja visible -half..half de un eje
local function ClipAxis(from, delta, half, t1, t2)
	if delta == 0 then
		if from < -half or from > half then return 1, 0 end
		return t1, t2
	end
	local a, b = (-half - from) / delta, (half - from) / delta
	if a > b then a, b = b, a end
	return math.max(t1, a), math.min(t2, b)
end

-- Los puntos van a distancias fijas del puerto de salida; solo se recorre lo que se ve
local function DrawRoute(route)
	local points = route.points
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local x, y = (a[1] - originX) * zoom, (a[2] - originY) * zoom
		local dx, dy = (b[1] - a[1]) * zoom, (b[2] - a[2]) * zoom
		local t1, t2 = ClipAxis(x, dx, halfW, 0, 1)
		t1, t2 = ClipAxis(y, dy, halfH, t1, t2)
		local start, length = a[3] * zoom, (b[3] - a[3]) * zoom
		if t1 < t2 and length > 0 then
			for n = math.ceil((start + t1 * length) / DOT_GAP), math.ceil((start + t2 * length) / DOT_GAP) - 1 do
				local t = (n * DOT_GAP - start) / length
				DrawDot(route, x + dx * t, y + dy * t)
			end
		end
	end
end

local function Stop_OnEnter(self)
	hovered = self
	ColorDots()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local last
	for i = 1, #self.ports do
		local port = self.ports[i]
		if port.name ~= last then
			GameTooltip:AddLine(port.name, 1, 0.82, 0)
			last = port.name
		end
		local dest = port.dest
		local kind = ROUTE_KINDS[port.route.kind]
		local text = T(kind[2], kind[3]):format(dest.name)
		if dest.zone ~= dest.name and dest.zone ~= "" then text = text .. " (" .. dest.zone .. ")" end
		local c = ROUTE_COLORS[port.route.faction]
		GameTooltip:AddLine(text, c[1], c[2], c[3])
	end
	GameTooltip:AddLine(#self.ports == 1 and T("Clic: ver el destino", "Click: go to the other end")
		or T("Clic: acercar", "Click: zoom in"), 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function Stop_OnLeave()
	hovered = nil
	ColorDots()
	GameTooltip:Hide()
end

local function Stop_OnMouseUp(self, button)
	if not StopDrag(button) or IsControlKeyDown() then return end
	local port = self.ports[1]
	if #self.ports == 1 then
		SetScene(AZEROTH, port.dest.x, port.dest.y, math.max(zoom, 9000))
	else
		SetScene(AZEROTH, port.x, port.y, zoom * 3)
	end
	Stop_OnLeave()
end

-- Los puertos que quedarian encimados comparten un solo icono
local function DrawStop(port)
	local x, y = (port.x - originX) * zoom, (port.y - originY) * zoom
	if not OnScreen(x, y, x, y) then return end
	for i = 1, stopCount do
		local other = stops[i]
		if math.abs(other.px - x) < STOP_SIZE * 0.7 and math.abs(other.py - y) < STOP_SIZE * 0.7 then
			other.ports[#other.ports + 1] = port
			return
		end
	end
	stopCount = stopCount + 1
	local stop = stops[stopCount]
	if not stop then
		stop = CreateFrame("Button", nil, marks)
		stop:SetWidth(STOP_SIZE)
		stop:SetHeight(STOP_SIZE)
		stop.texture = stop:CreateTexture(nil, "ARTWORK")
		stop.texture:SetAllPoints(stop)
		stop:SetScript("OnEnter", Stop_OnEnter)
		stop:SetScript("OnLeave", Stop_OnLeave)
		stop:SetScript("OnMouseDown", function(_, button) StartDrag(button) end)
		stop:SetScript("OnMouseUp", Stop_OnMouseUp)
		stops[stopCount] = stop
	end
	stop.px, stop.py, stop.ports = x, y, { port }
	local kind, faction = port.route.kind, port.route.faction
	local look = ROUTE_KINDS[kind][1] .. "_" .. faction:lower()
	if stop.look ~= look then
		stop.texture:SetTexture(ART .. look)
		stop.look = look
	end
	SetLevel(stop, view:GetFrameLevel() + 7) -- encima de los NPC, debajo del jugador
	Place(stop, x, y)
	stop:Show()
end

local function DrawRoutes()
	for i = 1, #routes do
		local route = routes[i]
		if RouteVisible(route) then
			DrawRoute(route)
			DrawStop(route.from)
			DrawStop(route.to)
		end
	end
end

------------------------------------------------------------
-- Jefes (los datos estan en Jefes.lua)
------------------------------------------------------------

local BOSS_SIZE = 32
local bossPins, bossPinCount = {}, 0

local function BossPin_OnEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(ns.BossName(self.boss, ES, CLIENT_ES), 1, 0.82, 0)
	if self.boss.dead then
		GameTooltip:AddLine(T("Derrotado", "Defeated"), 0.6, 0.6, 0.6)
	else
		GameTooltip:AddLine(T("Jefe", "Boss"), 1, 1, 1)
	end
	GameTooltip:Show()
end

local function CreateBossPin()
	local pin = CreateFrame("Button", nil, marks)
	pin:SetWidth(BOSS_SIZE)
	pin:SetHeight(BOSS_SIZE)
	pin.portrait = pin:CreateTexture(nil, "ARTWORK")
	pin.portrait:SetPoint("CENTER", 0, 0)
	pin.portrait:SetWidth(BOSS_SIZE - 6)
	pin.portrait:SetHeight(BOSS_SIZE - 6)
	-- El anillo ocupa solo la esquina superior izquierda de su textura
	pin.ring = pin:CreateTexture(nil, "OVERLAY")
	pin.ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	pin.ring:SetTexCoord(0, 0.75, 0, 0.75)
	pin.ring:SetWidth(BOSS_SIZE * 1.7 * 0.75)
	pin.ring:SetHeight(BOSS_SIZE * 1.7 * 0.75)
	pin.ring:SetPoint("TOPLEFT", 0, 0)
	pin:SetScript("OnEnter", BossPin_OnEnter)
	pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
	pin:SetScript("OnMouseDown", function(_, button) StartDrag(button) end)
	pin:SetScript("OnMouseUp", function(_, button) StopDrag(button) end)
	return pin
end

local function SetPortrait(pin)
	local boss = pin.boss
	if boss.display > 0 then
		SetPortraitTexture(pin.portrait, boss.display)
	else
		pin.portrait:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_8")
	end
	-- Los que ya murieron, en gris
	local shade = boss.dead and 0.55 or 1
	pin.portrait:SetDesaturated(boss.dead)
	pin.portrait:SetVertexColor(shade, shade, shade, 1)
	pin.ring:SetDesaturated(boss.dead)
	pin.ring:SetVertexColor(shade, shade, shade, 1)
end

local function DrawBosses()
	local old = bossPinCount
	bossPinCount = 0
	if db.bossIcons and scene == LOCAL then
		for _, boss in ipairs(ns.BossesIn(localMap.id, localMap.level)) do
			local x, y = (boss.x - originX) * zoom, (boss.y * ASPECT - originY) * zoom
			-- Varios jefes en el mismo sitio se ponen uno al lado del otro
			for i = 1, bossPinCount do
				local other = bossPins[i]
				if math.abs(other.px - x) < BOSS_SIZE * 0.6 and math.abs(other.py - y) < BOSS_SIZE * 0.6 then
					x = other.px + BOSS_SIZE * 0.8
				end
			end
			bossPinCount = bossPinCount + 1
			local pin = bossPins[bossPinCount] or CreateBossPin()
			bossPins[bossPinCount] = pin
			-- Pedir el retrato es caro: solo cuando cambia
			if pin.boss ~= boss or pin.dead ~= boss.dead then
				pin.boss, pin.dead = boss, boss.dead
				SetPortrait(pin)
			end
			pin.px, pin.py = x, y
			SetLevel(pin, view:GetFrameLevel() + 6)
			Place(pin, x, y)
			pin:Show()
		end
	end
	for i = bossPinCount + 1, old do bossPins[i]:Hide() end
end

-- El juego avisa cuando termina de cargar un retrato
local function RefreshPortraits()
	for i = 1, bossPinCount do SetPortrait(bossPins[i]) end
end

------------------------------------------------------------
-- Misiones (los datos estan en Misiones.lua)
------------------------------------------------------------

local CURSOR = "Interface\\Cursor\\"
local QUEST_ICONS = {
	available = "Interface\\GossipFrame\\AvailableQuestIcon",
	daily = "Interface\\GossipFrame\\DailyQuestIcon",
	turnin = "Interface\\GossipFrame\\ActiveQuestIcon",
	kill = CURSOR .. "Attack",
	loot = CURSOR .. "Pickup",
	use = CURSOR .. "Interact",
	talk = CURSOR .. "Speak",
}
-- Yardas que mide de ancho cada escena, segun el continente
local YARDS = { [14] = 57115, [13] = 58984, [485] = 56338, [862] = 53103, [466] = 17464 }

local questPins, questPinCount = {}, 0
local guideDots, guideCount = {}, 0
local questPoints = {} -- objetivos de las misiones activas, ya en coordenadas de escena
local goal             -- el punto al que lleva la linea; es uno de questPoints
local pinned           -- mision elegida a mano
local goalBar

-- Piso del mapa actual. Los mapas con exterior (Tierras de Fuego, Alma de Dragon...) lo cuentan como un piso mas
local function CurrentFloor()
	local level = GetCurrentMapDungeonLevel() or 0
	if level > 0 and DungeonUsesTerrainMap() then level = level - 1 end
	return level
end

-- Escena y posicion de un punto { map, level, x, y }; nil si no cae en ningun mapa conocido
local function ToScene(p)
	if scene == LOCAL and p.map == localMap.id and p.level == localMap.level then
		return LOCAL, p.x, p.y * ASPECT
	end
	local z = zoneByID[p.map]
	if not z or z.level ~= p.level then return nil end
	return z.scene, z.x + p.x * z.w, z.y + p.y * z.h, z.cont, z
end

local function AddQuestPoint(quest, icon, step, p)
	local s, x, y, cont, zone = ToScene(p)
	if not s then return end
	questPoints[#questPoints + 1] = { quest = quest.id, title = quest.title, level = quest.level, icon = icon,
		step = step, ref = p.ref, scene = s, x = x, y = y, cont = cont, zone = zone }
end

local function BuildQuestPoints()
	questPoints = {}
	for _, quest in ipairs(ns.activeQuests) do
		if quest.complete then
			for _, p in ipairs(quest.ends) do AddQuestPoint(quest, "turnin", nil, p) end
		else
			for _, step in ipairs(quest.steps) do
				for _, p in ipairs(step.points) do AddQuestPoint(quest, step.icon, step, p) end
			end
		end
	end
	-- Una mision elegida que aun no se ha aceptado: el destino es quien la da
	if pinned and not ns.ActiveQuest(pinned) then
		if ns.QuestAvailable(pinned) then
			local quest = { id = pinned, level = ns.QuestLevel(pinned) }
			for _, p in ipairs(ns.QuestStarts(pinned)) do AddQuestPoint(quest, "available", nil, p) end
		else
			pinned = nil
		end
	end
end

-- Donde esta el jugador, aunque se este mirando otra parte del mapa
local function PlayerPoint()
	local x, y = GetPlayerMapPosition("player")
	if not x or (x == 0 and y == 0) then return nil end
	return ToScene({ map = GetCurrentMapAreaID(), level = CurrentFloor(), x = x, y = y })
end

-- Cuanto cuesta ir a un punto: la distancia, con recargo si es muy dificil o esta en otro continente
local function GoalCost(p, s, x, y, cont)
	if p.scene ~= s then return 1000 end
	local cost = math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2)
	if p.cont ~= cont then cost = cost + 10 end
	if p.level and p.level > UnitLevel("player") + 4 then cost = cost + 5 end
	return cost
end

-- El siguiente objetivo es el mas cercano: el de la mision elegida o, si no hay, el de cualquiera
local function ChooseGoal()
	local s, x, y, cont = PlayerPoint()
	local only
	for _, p in ipairs(questPoints) do
		if p.quest == pinned then only = pinned end
	end
	local best, bestCost, current
	for _, p in ipairs(questPoints) do
		if not only or p.quest == only then
			local cost = s and GoalCost(p, s, x, y, cont) or 0
			-- Para no saltar entre dos puntos parecidos, el actual tiene preferencia
			if goal and p.quest == goal.quest and p.x == goal.x and p.y == goal.y and p.icon == goal.icon then
				cost = cost * 0.7
			end
			if not best or cost < bestCost then best, bestCost = p, cost end
		end
	end
	goal = best
	return s, x, y, cont
end

local function StepText(step)
	local name = ns.RefName(step.ref, ES)
	-- El registro del juego esta en el idioma del cliente
	if step.text and (ES == CLIENT_ES or not name) then return step.text end
	if not name then return T("Ve al lugar indicado", "Go to the marked place") end
	if step.need then return ("%s: %d/%d"):format(name, step.have, step.need) end
	return name
end

local function PointText(p)
	if p.step then return StepText(p.step) end
	local name = ns.RefName(p.ref, ES) or "?"
	if p.icon == "turnin" then return T("Entregar: ", "Turn in: ") .. name end
	return T("La da: ", "Quest giver: ") .. name
end

local function PointTitle(p)
	if p.title and ES == CLIENT_ES then return p.title end
	return ns.QuestTitle(p.quest, ES) or p.title or "?"
end

local function QuestPin_OnEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local lines, seen = 0, {}
	for i = 1, questPinCount do
		local pin = questPins[i]
		if pin == self or pin:IsMouseOver() then
			for _, p in ipairs(pin.points) do
				local text = PointText(p)
				local key = p.quest .. text
				if not seen[key] and lines < 8 then
					seen[key] = true
					if lines > 0 then GameTooltip:AddLine(" ") end
					local title = PointTitle(p)
					if p.level and p.level > 0 then title = "[" .. p.level .. "] " .. title end
					GameTooltip:AddLine(title, 1, 0.82, 0)
					GameTooltip:AddLine(text, 1, 1, 1)
					lines = lines + 1
				end
			end
		end
	end
	GameTooltip:AddLine(pinned == self.points[1].quest and T("Clic: dejar de guiarme aquí", "Click: stop guiding me here")
		or T("Clic: guiarme aquí", "Click: guide me here"), 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function QuestPin_OnMouseUp(self, button)
	if not StopDrag(button) or IsControlKeyDown() then return end
	local quest = self.points[1].quest
	if pinned == quest then pinned = nil else pinned = quest end
	goal = nil
	BuildQuestPoints()
	GameTooltip:Hide()
end

-- Los iconos iguales que quedarian encimados se juntan en uno
local function DrawQuestPin(p, icon)
	local x, y = (p.x - originX) * zoom, (p.y - originY) * zoom
	if not OnScreen(x, y, x, y) then return end
	-- Sobre un jefe, en su esquina para que se le vea la cara
	for i = 1, bossPinCount do
		local boss = bossPins[i]
		if math.abs(boss.px - x) < BOSS_SIZE * 0.8 and math.abs(boss.py - y) < BOSS_SIZE * 0.8 then
			x, y = boss.px + BOSS_SIZE / 2, boss.py - BOSS_SIZE / 2
			break
		end
	end
	for i = 1, questPinCount do
		local other = questPins[i]
		if other.icon == icon and math.abs(other.px - x) < 12 and math.abs(other.py - y) < 12 then
			other.points[#other.points + 1] = p
			return
		end
	end
	questPinCount = questPinCount + 1
	local pin = questPins[questPinCount]
	if not pin then
		pin = CreateFrame("Button", nil, marks)
		pin.texture = pin:CreateTexture(nil, "ARTWORK")
		pin.texture:SetAllPoints(pin)
		pin:SetScript("OnEnter", QuestPin_OnEnter)
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		pin:SetScript("OnMouseDown", function(_, button) StartDrag(button) end)
		pin:SetScript("OnMouseUp", QuestPin_OnMouseUp)
		questPins[questPinCount] = pin
	end
	if pin.icon ~= icon then pin.texture:SetTexture(QUEST_ICONS[icon]) end
	pin.px, pin.py, pin.icon, pin.points = x, y, icon, { p }
	pin:SetWidth(20)
	pin:SetHeight(20)
	SetLevel(pin, view:GetFrameLevel() + 8)
	Place(pin, x, y)
	pin:Show()
end

local function DrawAvailable(rect, mapID, level)
	for _, a in ipairs(ns.AvailableIn(mapID, level)) do
		a.x, a.y = rect.x + a.point.x * rect.w, rect.y + a.point.y * rect.h
		a.ref, a.level = a.point.ref, ns.QuestLevel(a.quest)
		DrawQuestPin(a, a.daily and "daily" or "available")
	end
end

local function DrawQuests()
	local old = questPinCount
	questPinCount = 0
	if db.quests then
		-- Primero las activas: si algo se encima, manda lo que ya tienes
		for _, p in ipairs(questPoints) do
			if p.scene == scene and (scene ~= AZEROTH or zoom > 2400) then DrawQuestPin(p, p.icon) end
		end
		if db.available then
			if scene == LOCAL then
				DrawAvailable(LOCAL_RECT, localMap.id, localMap.level)
			elseif (scene == OUTLAND and zoom * 3.27 or zoom) > 4000 then
				for id, z in pairs(zoneByID) do
					local left, top = (z.x - originX) * zoom, (z.y - originY) * zoom
					if z.scene == scene and OnScreen(left, top, left + z.w * zoom, top + z.h * zoom) then
						DrawAvailable(z, id, z.level)
					end
				end
			end
		end
	end
	for i = questPinCount + 1, old do questPins[i]:Hide() end
end

-- Linea de puntos del jugador al objetivo. Se cuentan desde el objetivo para que
-- no se muevan mientras el jugador se acerca
local function DrawGuide(fromX, fromY)
	local old = guideCount
	guideCount = 0
	if fromX then
		local x, y = (goal.x - originX) * zoom, (goal.y - originY) * zoom
		local dx, dy = (fromX - originX) * zoom - x, (fromY - originY) * zoom - y
		local length = math.sqrt(dx * dx + dy * dy)
		local t1, t2 = ClipAxis(x, dx, halfW, 0, 1)
		t1, t2 = ClipAxis(y, dy, halfH, t1, t2)
		if t1 < t2 and length > 0 then
			for n = math.max(1, math.ceil(t1 * length / DOT_GAP)), math.ceil(t2 * length / DOT_GAP) - 1 do
				local t = n * DOT_GAP / length
				guideCount = guideCount + 1
				local dot = guideDots[guideCount]
				if not dot then
					dot = marks:CreateTexture(nil, "OVERLAY")
					dot:SetTexture(ART .. "punto")
					dot:SetVertexColor(0.35, 1, 0.45, 1)
					dot:SetWidth(10)
					dot:SetHeight(10)
					guideDots[guideCount] = dot
				end
				Place(dot, x + dx * t, y + dy * t)
				dot:Show()
			end
		end
	end
	for i = guideCount + 1, old do guideDots[i]:Hide() end
end

-- Elige el siguiente objetivo y pone al dia la linea y el letrero
local function UpdateGuide()
	local s, x, y, cont
	if db.quests and db.guide then s, x, y, cont = ChooseGoal() else goal = nil end
	-- El icono del objetivo se ve mas grande
	for i = 1, questPinCount do
		local pin, size = questPins[i], 20
		for _, p in ipairs(pin.points) do
			if p == goal then size = 30 end
		end
		pin:SetWidth(size)
		pin:SetHeight(size)
	end
	if not goal then
		DrawGuide()
		goalBar:Hide()
		return
	end
	if s == goal.scene and s == scene then DrawGuide(x, y) else DrawGuide() end
	local text = T("Siguiente: ", "Next: ") .. PointTitle(goal) .. " - " .. PointText(goal)
	if goal.zone and (s ~= goal.scene or cont ~= goal.cont) then
		text = text .. " (" .. goal.zone.name .. ")"
	elseif s and YARDS[cont] then
		text = ("%s (%d yd)"):format(text, math.floor(math.sqrt((goal.x - x) ^ 2 + (goal.y - y) ^ 2) * YARDS[cont]))
	end
	goalBar.text:SetText(text)
	goalBar:SetWidth(math.min(goalBar.text:GetStringWidth() + 24, view:GetWidth() - 20))
	goalBar:Show()
end

------------------------------------------------------------
-- Jugador y grupo
------------------------------------------------------------

local arrow
local party = {}

-- Rectangulo del mapa actual del juego dentro de la escena abierta
local function CurrentRect(mapID, level)
	if scene == LOCAL then
		if mapID == localMap.id and level == localMap.level then return LOCAL_RECT end
		return nil
	end
	local z = zoneByID[mapID]
	if z and z.scene == scene and level == z.level then return z end
end

local function PlaceMarker(marker, rect, x, y)
	if not rect or not x or (x == 0 and y == 0) then
		marker:Hide()
		return
	end
	Place(marker, (rect.x + x * rect.w - originX) * zoom, (rect.y + y * rect.h - originY) * zoom)
	marker:Show()
end

local function UpdateMarkers()
	local mapID, level = GetCurrentMapAreaID(), CurrentFloor()
	local rect = CurrentRect(mapID, level)
	local x, y = GetPlayerMapPosition("player")
	PlaceMarker(arrow, rect, x, y)
	arrow.texture:SetRotation(GetPlayerFacing() or 0)
	local top = view:GetFrameLevel() + 10
	SetLevel(arrow, top)
	for i = 1, 4 do
		local unit = "party" .. i
		if UnitExists(unit) and not IsInRaid() then
			local px, py = GetPlayerMapPosition(unit)
			SetLevel(party[i], top)
			PlaceMarker(party[i], rect, px, py)
		else
			party[i]:Hide()
		end
	end
	UpdateGuide()
end

------------------------------------------------------------
-- Redibujar
------------------------------------------------------------

local function FitZoom()
	return math.min(view:GetWidth(), view:GetHeight() / ASPECT)
end

-- Elige los iconos y nombres que tocan a este zoom y los coloca
local function DrawMarks()
	originX, originY, marksZoom = cx, cy, zoom
	halfW, halfH = view:GetWidth() / 2 + MARGIN, view:GetHeight() / 2 + MARGIN
	local oldLabels, oldPins, oldStops, oldDots = labelCount, pinCount, stopCount, dotCount
	labelCount, pinCount, stopCount, dotCount = 0, 0, 0, 0

	if scene == LOCAL then
		if db.npc then DrawSpawns(LOCAL_RECT, localMap.id, localMap.level) end
	else
		for i = 1, #zones do
			local zone = zones[i]
			if zone.scene == scene then
				local px = zone.w * zoom
				if zone.kind == 1 and px > 110 and px < 2200 then
					DrawLabel(zone.name, zone.x + zone.w / 2, zone.y + zone.h / 2, px > 400 and 18 or 12, 1, 0.82, 0)
				elseif zone.kind == 2 and px > 60 and px < 500 then
					DrawLabel(zone.name, zone.x + zone.w / 2, zone.y + zone.h / 2, 12, 1, 1, 1)
				end
				-- Los NPC de una ciudad necesitan mas espacio que los de una zona
				if db.npc and NPCMapa and px > (zone.kind == 2 and 550 or 450) then
					local left, top = (zone.x - originX) * zoom, (zone.y - originY) * zoom
					if OnScreen(left, top, left + px, top + zone.h * zoom) then DrawSpawns(zone, zone.id, zone.level) end
				end
			end
		end
		if scene == AZEROTH and db.routes then DrawRoutes() end
		if scene == AZEROTH and zoom < 1500 then
			for _, c in pairs(continents) do
				if c.scene == scene then DrawLabel(c.name, c.x + c.w / 2, c.y + c.h / 2, 22, 1, 0.82, 0) end
			end
		end
	end

	DrawBosses()
	DrawQuests()
	for i = labelCount + 1, oldLabels do labels[i]:Hide() end
	for i = pinCount + 1, oldPins do pins[i]:Hide() end
	for i = stopCount + 1, oldStops do stops[i]:Hide() end
	for i = dotCount + 1, oldDots do dots[i]:Hide() end
	UpdateMarkers()
	dirty = false
end

-- Mientras dura el acercamiento, los iconos que ya hay solo siguen al terreno
local function MoveMarks()
	originX, originY = cx, cy
	Replace(labels, labelCount)
	Replace(pins, pinCount)
	Replace(stops, stopCount)
	Replace(dots, dotCount)
	Replace(bossPins, bossPinCount)
	Replace(questPins, questPinCount)
	Replace(guideDots, guideCount)
	if arrow:IsShown() then
		arrow:SetPoint("CENTER", marks, "CENTER", (arrow.sx - originX) * zoom, (originY - arrow.sy) * zoom)
	end
	for i = 1, 4 do
		local m = party[i]
		if m:IsShown() then m:SetPoint("CENTER", marks, "CENTER", (m.sx - originX) * zoom, (originY - m.sy) * zoom) end
	end
end

-- Pone el mapa al dia despues de moverlo, de acercarlo o de cambiar lo que muestra
local function Layout(zoomed)
	local fit = FitZoom()
	zoom = Clamp(zoom, fit, math.max(fit, MAX_ZOOM[scene]))
	cx, cy = ClampCenter(cx, cy, zoom)
	UpdateAlphas()
	if fresh then
		layer:SetWidth(BASE[scene])
		layer:SetHeight(BASE[scene] * ASPECT)
	end
	local limit = fresh and FRESH_TIME or FRAME_TIME
	if NeedsTerrain() then StartTerrain() end
	fresh = false
	local change = zoom / marksZoom
	if dirty or zoomed and (not targetZoom or change > 1.7 or change < 0.6)
		or not zoomed and (math.abs(originX - cx) * zoom > MARGIN * 0.8 or math.abs(originY - cy) * zoom > MARGIN * 0.8) then
		DrawMarks()
	elseif zoomed then
		MoveMarks()
	end
	MoveLayers()
	if jobCount > 0 then RunTerrain(limit) end
end

------------------------------------------------------------
-- Escenas
------------------------------------------------------------

-- Lee del juego el mapa donde esta el jugador
local function ReadLocalMap()
	local file, _, _, isMicro, microFile = GetMapInfo()
	if not file then return false end
	local id, level = GetCurrentMapAreaID(), CurrentFloor()
	local folder, name = file, file
	if isMicro and microFile then folder, name = "MicroDungeon\\" .. file .. "\\" .. microFile, microFile end
	local prefix = WORLD_MAP_PATH .. folder .. "\\" .. name
	if level > 0 then prefix = prefix .. level .. "_" end
	localMap = { id = id, level = level, tiles = BuildTiles(prefix),
		pieces = level == 0 and not isMicro and BuildPieces(file) or nil,
		file = file, name = MapName(id, file) }
	return true
end

-- El juego solo da la posicion del jugador en el mapa que tenga elegido
local function SyncMap()
	if not WorldMapFrame:IsShown() then SetMapToCurrentZone() end
end

function SetScene(newScene, x, y, z)
	scene = newScene
	cx, cy = x or 0.5, y or ASPECT / 2
	zoom = z or FitZoom()
	targetZoom = nil
	dirty, fresh = true, true
	BuildQuestPoints() -- en una mazmorra los puntos se situan en su propio mapa
end

local function ShowZone(zone)
	local size = math.min(view:GetWidth() / zone.w, view:GetHeight() / zone.h)
	SetScene(zone.scene, zone.x + zone.w / 2, zone.y + zone.h / 2, size)
end

local function FindMe()
	SyncMap()
	local mapID, level = GetCurrentMapAreaID(), CurrentFloor()
	local zone = zoneByID[mapID]
	local x, y = GetPlayerMapPosition("player")
	if zone and level == zone.level then
		if x and (x ~= 0 or y ~= 0) then
			local size = math.min(view:GetWidth() / zone.w, view:GetHeight() / zone.h)
			SetScene(zone.scene, zone.x + x * zone.w, zone.y + y * zone.h, size)
		else
			ShowZone(zone)
		end
	elseif ReadLocalMap() then
		SetScene(LOCAL)
	else
		SetScene(AZEROTH)
	end
end

-- Encuadra al jugador y su siguiente objetivo
local function ShowGoal()
	if not goal then return end
	local s, x, y = PlayerPoint()
	if s ~= goal.scene then x, y = goal.x, goal.y end
	local w, h = math.max(math.abs(goal.x - x), 0.004), math.max(math.abs(goal.y - y), 0.004)
	SetScene(goal.scene, (goal.x + x) / 2, (goal.y + y) / 2,
		math.min(view:GetWidth() / w, view:GetHeight() / h, 35000 / 0.7) * 0.7)
end

local searchText, searchIndex
local function Search(text)
	text = text:lower()
	if text == "" then return end
	if text ~= searchText then searchText, searchIndex = text, 0 end
	-- Cada Intro pasa al siguiente resultado
	for i = 1, #zones do
		local n = (searchIndex + i - 1) % #zones + 1
		if zones[n].name:lower():find(text, 1, true) then
			searchIndex = n
			ShowZone(zones[n])
			return
		end
	end
	print("|cff33ff99Mapa Continuo:|r " .. T("no hay ninguna zona que se llame así.", "no zone with that name."))
end

------------------------------------------------------------
-- Raton
------------------------------------------------------------

local dragging, dragX, dragY, moved

-- Raton respecto al centro de la ventana, en pixeles (y hacia abajo)
local function Cursor()
	local x, y = GetCursorPosition()
	local scale = view:GetEffectiveScale()
	local mx, my = view:GetCenter()
	return x / scale - mx, my - y / scale
end

local function CursorPoint()
	local x, y = Cursor()
	return cx + x / zoom, cy + y / zoom
end

function StartDrag(button)
	if button ~= "LeftButton" then return end
	dragging, moved = true, false
	targetZoom = nil
	dragX, dragY = Cursor()
end

-- Devuelve true si fue un clic y no un arrastre
function StopDrag(button)
	if button == "RightButton" then
		targetZoom = FitZoom()
		anchorX, anchorY = 0, 0
		return
	end
	if button == "LeftButton" and dragging then
		dragging = false
		dirty = true
		if not moved then
			ClickMap()
			return true
		end
	end
end

function ClickMap()
	if not IsControlKeyDown() or not TomTom or not TomTom.AddMFWaypoint or scene == LOCAL then return end
	local x, y = CursorPoint()
	local zone = ZoneAt(x, y)
	if zone then
		TomTom:AddMFWaypoint(zone.id, zone.level, (x - zone.x) / zone.w, (y - zone.y) / zone.h, { title = zone.name })
	end
end

local function OnWheel(_, delta)
	local fit = FitZoom()
	targetZoom = Clamp((targetZoom or zoom) * (delta > 0 and 1.4 or 1 / 1.4), fit, math.max(fit, MAX_ZOOM[scene]))
	anchorX, anchorY = Cursor()
end

------------------------------------------------------------
-- Actualizacion
------------------------------------------------------------

local infoTimer, syncTimer, questTimer = 0, 0, 0
local questsChanged, readAll = true, true -- hay que volver a leer el registro de misiones

local function UpdateInfo()
	local text = ""
	if view:IsMouseOver() then
		local x, y = CursorPoint()
		if scene == LOCAL then
			if y >= 0 and y <= ASPECT and x >= 0 and x <= 1 then
				text = ("%s  %.1f, %.1f"):format(localMap.name, x * 100, y / ASPECT * 100)
			end
		else
			local zone = ZoneAt(x, y, true)
			if zone then
				text = ("%s  %.1f, %.1f"):format(zone.name, (x - zone.x) / zone.w * 100, (y - zone.y) / zone.h * 100)
			end
		end
	end
	frame.info:SetText(text)
end

local function OnUpdate(_, elapsed)
	-- Al abrirse, la ventana puede no tener medidas hasta el siguiente fotograma
	if view:GetWidth() < 1 or view:GetHeight() < 1 then return end
	if opening then
		opening = false
		FindMe()
	end
	local zoomed, moving = false, false
	if targetZoom then
		-- Acercamiento suave hacia el cursor
		local new = zoom + (targetZoom - zoom) * math.min(1, elapsed * 12)
		if math.abs(new - targetZoom) < targetZoom * 0.005 then new = targetZoom end
		cx = cx + anchorX / zoom - anchorX / new
		cy = cy + anchorY / zoom - anchorY / new
		zoom = new
		if new == targetZoom then targetZoom = nil end
		zoomed = true
	elseif dragging then
		local x, y = Cursor()
		if x ~= dragX or y ~= dragY then
			if math.abs(x - dragX) + math.abs(y - dragY) > 2 then moved = true end
			cx, cy = cx - (x - dragX) / zoom, cy - (y - dragY) / zoom
			dragX, dragY = x, y
			moving = true
		end
	end
	questTimer = questTimer + elapsed
	if questsChanged and questTimer > 0.3 then
		questTimer, questsChanged = 0, false
		ns.ReadQuestLog(readAll)
		readAll = false
		BuildQuestPoints()
		dirty = true
	end
	if dirty or zoomed or moving then
		Layout(zoomed)
	elseif jobCount > 0 then
		RunTerrain(FRAME_TIME)
	end

	infoTimer, syncTimer = infoTimer + elapsed, syncTimer + elapsed
	if infoTimer > 0.1 then
		infoTimer = 0
		UpdateInfo()
		UpdateMarkers()
	end
	if syncTimer > 2 then
		syncTimer = 0
		-- Otro addon pudo dejar elegido un mapa donde el jugador no esta
		local x, y = GetPlayerMapPosition("player")
		if not x or (x == 0 and y == 0) then SyncMap() end
	end
end

------------------------------------------------------------
-- Ventana
------------------------------------------------------------

-- Textos fijos de la ventana, para poder cambiarlos de idioma: { objeto, funcion que da el texto }
local texts = {}
local function SetLocalText(object, getText)
	texts[#texts + 1] = { object, getText }
end

-- Pone en el idioma elegido los nombres del mapa y los textos de la ventana
local function UpdateLanguage()
	if db.language then ES = db.language == "es" else ES = CLIENT_ES end
	for id, c in pairs(continents) do c.name = MapName(id, c.file) end
	for id, z in pairs(zoneByID) do z.name = MapName(id, z.file) end
	if localMap.id then localMap.name = MapName(localMap.id, localMap.file) end
	for _, route in ipairs(routes) do
		for _, port in ipairs({ route.from, route.to }) do
			port.zone = MapName(port.mapID, "")
			port.name = (ES and port.names[1] or port.names[2]) or port.zone
		end
	end
	for _, t in ipairs(texts) do t[1]:SetText(t[2]()) end
	BINDING_NAME_MAPACONTINUO_TOGGLE = T("Abrir o cerrar el mapa continuo", "Toggle the seamless map")
	searchText = nil
	dirty = true
end

local function SetLanguage(language)
	db.language = language or (ES and "en" or "es")
	UpdateLanguage()
end

local function MakeButton(getText, width, onClick)
	local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	b:SetWidth(width)
	b:SetHeight(22)
	SetLocalText(b, getText)
	b:SetScript("OnClick", onClick)
	return b
end

-- Casilla que enciende o apaga una capa del mapa
local function MakeCheck(option, getText, anchor, gap)
	local box = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	box:SetWidth(24)
	box:SetHeight(24)
	box:SetPoint("LEFT", anchor, "RIGHT", gap, 0)
	box:SetChecked(db[option])
	box:SetScript("OnClick", function(self)
		db[option] = self:GetChecked() and true or false
		dirty = true
	end)
	local label = box:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	label:SetPoint("LEFT", box, "RIGHT", 0, 0)
	SetLocalText(label, getText)
	return box
end

local function MakeMarker(size, texture)
	local m = CreateFrame("Frame", nil, marks)
	m:SetWidth(size)
	m:SetHeight(size)
	m.texture = m:CreateTexture(nil, "OVERLAY")
	m.texture:SetAllPoints(m)
	m.texture:SetTexture(texture)
	m:Hide()
	return m
end

local function SaveWindow()
	db.width, db.height = frame:GetWidth(), frame:GetHeight()
	local point, _, relative, x, y = frame:GetPoint(1)
	db.point, db.relative, db.x, db.y = point, relative, x, y
end

local function CreateWindow()
	frame = CreateFrame("Frame", "MapaContinuoFrame", UIParent)
	frame:Hide()
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetWidth(math.max(MIN_WIDTH, db.width or UIParent:GetWidth() * 0.75))
	frame:SetHeight(db.height or UIParent:GetHeight() * 0.8)
	frame:SetPoint(db.point or "CENTER", UIParent, db.relative or "CENTER", db.x or 0, db.y or 0)
	frame:SetBackdrop({
		bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 16,
		insets = { left = 4, right = 4, top = 4, bottom = 4 },
	})
	frame:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:SetResizable(true)
	frame:SetMinResize(MIN_WIDTH, 420)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function() frame:StartMoving() end)
	frame:SetScript("OnDragStop", function() frame:StopMovingOrSizing() SaveWindow() end)
	tinsert(UISpecialFrames, "MapaContinuoFrame") -- Esc la cierra

	-- Un ScrollFrame recorta todo lo que se salga de la ventana
	view = CreateFrame("ScrollFrame", nil, frame)
	view:SetPoint("TOPLEFT", 8, -34)
	view:SetPoint("BOTTOMRIGHT", -8, 28)
	view:EnableMouse(true)
	view:EnableMouseWheel(true)
	local child = CreateFrame("Frame", nil, view)
	child:SetWidth(1)
	child:SetHeight(1)
	view:SetScrollChild(child)
	layer = CreateFrame("Frame", nil, child)
	marks = CreateFrame("Frame", nil, child)
	marks:SetWidth(1)
	marks:SetHeight(1)
	marks:SetFrameLevel(layer:GetFrameLevel() + 1)
	debugprofilestart() -- pone en marcha el reloj que mide el tiempo de RunTerrain
	view:SetScript("OnMouseDown", function(_, button) StartDrag(button) end)
	view:SetScript("OnMouseUp", function(_, button) StopDrag(button) end)
	view:SetScript("OnMouseWheel", OnWheel)
	view:SetScript("OnSizeChanged", function() dirty = true end)

	arrow = MakeMarker(32, "Interface\\Minimap\\MinimapArrow")
	for i = 1, 4 do party[i] = MakeMarker(16, "Interface\\WorldMap\\WorldMapPartyIcon") end

	local azeroth = MakeButton(function() return "Azeroth" end, 80, function() SetScene(AZEROTH) end)
	azeroth:SetPoint("TOPLEFT", 8, -8)
	local outland = MakeButton(function() return continents[466].name end, 90, function() SetScene(OUTLAND) end)
	outland:SetPoint("LEFT", azeroth, "RIGHT", 4, 0)
	local me = MakeButton(function() return T("Encuéntrame", "Find me") end, 100, FindMe)
	me:SetPoint("LEFT", outland, "RIGHT", 4, 0)
	local normal = MakeButton(function() return T("Mapa normal", "Default map") end, 100, function()
		if InCombatLockdown() then return end
		frame:Hide()
		ToggleFrame(WorldMapFrame)
	end)
	normal:SetPoint("LEFT", me, "RIGHT", 4, 0)

	local search = CreateFrame("EditBox", "MapaContinuoSearch", frame, "InputBoxTemplate")
	search:SetWidth(130)
	search:SetHeight(20)
	search:SetPoint("LEFT", normal, "RIGHT", 14, 0)
	search:SetAutoFocus(false)
	search:SetScript("OnEnterPressed", function(self) Search(self:GetText()) end)
	search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	search:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(T("Escribe una zona o ciudad y pulsa Intro", "Type a zone or city and press Enter"))
	end)
	search:SetScript("OnLeave", function() GameTooltip:Hide() end)

	local routesBox = MakeCheck("routes", function() return T("Barcos", "Boats") end, search, 8)
	local questsBox = MakeCheck("quests", function() return T("Misiones", "Quests") end, routesBox, 44)
	local bossBox = MakeCheck("bossIcons", function() return T("Jefes", "Bosses") end, questsBox, 54)
	if NPCMapa then MakeCheck("npc", function() return "NPC" end, bossBox, 46) end

	-- Letrero con el siguiente objetivo
	goalBar = CreateFrame("Button", nil, frame)
	goalBar:SetHeight(24)
	goalBar:SetPoint("TOP", view, "TOP", 0, -6)
	goalBar:SetBackdrop({ bgFile = "Interface\\ChatFrame\\ChatFrameBackground" })
	goalBar:SetBackdropColor(0, 0, 0, 0.7)
	goalBar:SetFrameLevel(view:GetFrameLevel() + 20)
	goalBar.text = goalBar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	goalBar.text:SetPoint("CENTER", 0, 0)
	goalBar:SetScript("OnClick", ShowGoal)
	goalBar:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(T("Clic: ver el camino completo", "Click: show the whole way"))
	end)
	goalBar:SetScript("OnLeave", function() GameTooltip:Hide() end)
	goalBar:Hide()

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 0, 0)
	close:SetScript("OnClick", function() frame:Hide() end)

	frame.info = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.info:SetPoint("BOTTOMLEFT", 12, 9)

	local language = MakeButton(function() return T("Idioma: Español", "Language: English") end, 130, function(self)
		SetLanguage()
		self:GetScript("OnEnter")(self)
	end)
	language:SetHeight(20)
	language:SetPoint("BOTTOMRIGHT", -26, 5)
	language:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(T("Clic: cambiar a inglés", "Click: switch to Spanish"))
	end)
	language:SetScript("OnLeave", function() GameTooltip:Hide() end)

	local grip = CreateFrame("Button", nil, frame)
	grip:SetWidth(16)
	grip:SetHeight(16)
	grip:SetPoint("BOTTOMRIGHT", -6, 6)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
	grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() SaveWindow() end)

	frame:SetScript("OnUpdate", OnUpdate)
	frame:SetScript("OnShow", function() opening, questsChanged, readAll = true, true, true end)
	frame:SetScript("OnHide", function() dragging = false end)
end

function MapaContinuo_Toggle()
	if not frame then return end
	if frame:IsShown() then frame:Hide() else frame:Show() end
end

------------------------------------------------------------
-- Arranque
------------------------------------------------------------

BINDING_HEADER_MAPACONTINUO = "Mapa Continuo"
local loader = CreateFrame("Frame")

-- Usa la tecla del mapa normal sin modificar la configuracion de teclas del jugador
local function UpdateKeys()
	if InCombatLockdown() then
		loader:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	loader:UnregisterEvent("PLAYER_REGEN_ENABLED")
	ClearOverrideBindings(loader)
	if not db.useMapKey then return end
	for _, key in ipairs({ GetBindingKey("TOGGLEWORLDMAP") }) do
		SetOverrideBinding(loader, true, key, "MAPACONTINUO_TOGGLE")
	end
end

loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self, event)
	if event == "PLAYER_LOGIN" then
		MapaContinuoDB = MapaContinuoDB or {}
		db = MapaContinuoDB
		if db.npc == nil then db.npc = true end
		if db.routes == nil then db.routes = true end
		if db.quests == nil then db.quests = true end
		if db.bossIcons == nil then db.bossIcons = true end
		if db.available == nil then db.available = true end
		if db.guide == nil then db.guide = true end
		if db.useMapKey == nil then db.useMapKey = true end
		LoadData()
		LoadRoutes()
		CreateWindow()
		UpdateLanguage()
		UpdateKeys()
		ns.OnBossesChanged = function() dirty = true end
		self:RegisterEvent("UNIT_PORTRAIT_UPDATE")
		self:RegisterEvent("UPDATE_BINDINGS")
		self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		self:RegisterEvent("QUEST_LOG_UPDATE")
		self:RegisterEvent("QUEST_WATCH_UPDATE")
		self:RegisterEvent("QUEST_ACCEPTED")
		self:RegisterEvent("PLAYER_LEVEL_UP")
		self:RegisterEvent("ZONE_CHANGED")
		self:RegisterEvent("ZONE_CHANGED_INDOORS")
	elseif event == "UPDATE_BINDINGS" or event == "PLAYER_REGEN_ENABLED" then
		UpdateKeys()
	elseif event == "UNIT_PORTRAIT_UPDATE" then
		if frame:IsShown() then RefreshPortraits() end
	elseif event == "QUEST_LOG_UPDATE" then
		-- Abrir y cerrar categorias tambien lanza este aviso
		if not ns.IsReadingLog() then questsChanged = true end
	elseif event == "QUEST_WATCH_UPDATE" or event == "QUEST_ACCEPTED" or event == "PLAYER_LEVEL_UP" then
		questsChanged, readAll = true, true
	elseif frame:IsShown() then
		SyncMap()
		-- Dentro de una mazmorra se sigue al jugador de un piso a otro
		if scene == LOCAL and (GetCurrentMapAreaID() ~= localMap.id
			or CurrentFloor() ~= localMap.level) then
			FindMe()
		end
	end
end)

SLASH_MAPACONTINUO1 = "/mapa"
SLASH_MAPACONTINUO2 = "/mapacontinuo"
SlashCmdList.MAPACONTINUO = function(msg)
	if msg:lower():find("tecla") or msg:lower():find("key") then
		db.useMapKey = not db.useMapKey
		UpdateKeys()
		print("|cff33ff99Mapa Continuo:|r " .. (db.useMapKey
			and T("la tecla del mapa abre el mapa continuo.", "the map key opens the seamless map.")
			or T("la tecla del mapa abre el mapa normal.", "the map key opens the default map.")))
	elseif msg:lower():find("rutas") or msg:lower():find("routes") then
		db.allRoutes = not db.allRoutes
		dirty = true
		print("|cff33ff99Mapa Continuo:|r " .. (db.allRoutes
			and T("se muestran los barcos y zepelines de las dos facciones.", "showing both factions' ships and zeppelins.")
			or T("se muestran solo los barcos y zepelines que puedes usar.", "showing only the ships and zeppelins you can use.")))
	elseif msg:lower():find("linea") or msg:lower():find("línea") or msg:lower():find("line") then
		db.guide = not db.guide
		dirty = true
		print("|cff33ff99Mapa Continuo:|r " .. (db.guide
			and T("se muestra la línea al siguiente objetivo.", "showing the line to the next objective.")
			or T("se oculta la línea al siguiente objetivo.", "hiding the line to the next objective.")))
	elseif msg:lower():find("disponibles") or msg:lower():find("available") then
		db.available = not db.available
		dirty = true
		print("|cff33ff99Mapa Continuo:|r " .. (db.available
			and T("se muestran las misiones que puedes aceptar.", "showing the quests you can pick up.")
			or T("se muestran solo las misiones que ya tienes.", "showing only the quests you already have.")))
	elseif msg:lower():find("idioma") or msg:lower():find("lang") then
		SetLanguage()
		print("|cff33ff99Mapa Continuo:|r " .. T("idioma cambiado a español.", "language set to English."))
	else
		MapaContinuo_Toggle()
	end
end
