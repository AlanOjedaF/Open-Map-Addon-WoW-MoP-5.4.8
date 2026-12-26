-- Mejor Equipo: ventana, boton del minimapa, comando y ayuda emergente. GPLv3.
local ADDON, ns = ...
local L, me, COLOR = ns.L, ns.me, ns.COLOR
local floor, max, min = math.floor, math.max, math.min

local db, frame
local slotRows, itemRows, specButtons, checks = {}, {}, {}, {}
local ranks, queue, options = {}, {}, { kinds = nil }
local selectedSlot, selectedItem, offset = "main", nil, 0
local ROWS, WHITE = 8, "Interface\\Buttons\\WHITE8X8"
local labels = {} -- textos fijos, para cambiar de idioma sin recargar

local LEFT = {
	{ "head", 1 }, { "neck", 1 }, { "shoulder", 1 }, { "back", 1 }, { "chest", 1 }, { "wrist", 1 }, { "hands", 1 },
	{ "waist", 1 }, { "legs", 1 }, { "feet", 1 }, { "finger", 1 }, { "finger", 2 }, { "trinket", 1 }, { "trinket", 2 },
	{ "main", 1 }, { "off", 1 },
}
local FILTERS = {
	{ "quest", "Misiones", "Quests" }, { "dungeon", "Mazmorras", "Dungeons" }, { "craft", "Fabricados", "Crafted" },
	{ "vendor", "Vendedores", "Vendors" }, { "drop", "Botín del mundo", "World drops" }, { "raid", "Bandas", "Raids" },
	{ "pvp", "JcJ", "PvP" },
}

---------------------------------------------------------------- calculo
local function Level() return db.level or me.level end

-- Desde el nivel 50 el juego da un 5% extra por llevar todo de tu tipo; antes conviene mezclar
local function OwnArmor()
	if db.ownArmor ~= nil then return db.ownArmor end
	return Level() >= 50
end

local function PrepareOptions()
	options.level, options.kinds = Level(), db.kinds
	options.hideDone, options.ownArmor = db.hideDone, OwnArmor()
end

local function Titan() return ns.spec.hands == "titan" and Level() >= 38 end

-- Cuanto se gana con un objeto frente a lo que llevas: diferencia y base
local function Gain(slot, row)
	local worn = ns.Worn(slot)
	if slot == "main" or slot == "off" then
		local main, off = ns.Worn("main"), ns.Worn("off")
		if ns.spec.hands == "ranged" then return row.score - main, main end
		local wearsTwo = ns.WearsTwoHand() and not Titan()
		if row.twoHand and not Titan() then return row.score - main - off, main + off end
		if wearsTwo then
			local other = slot == "main" and ranks.off and ranks.off[1]
			if slot == "off" and ranks.main then
				for _, m in ipairs(ranks.main) do if not m.twoHand then other = m break end end
			end
			return row.score + (other and other.score or 0) - main, main
		end
	end
	return row.score - worn, worn
end

local function GainText(slot, row)
	if ns.IsWorn(row.item) then return COLOR.green .. L("Puesto", "Worn") .. "|r", 0 end
	local gain, base = Gain(slot, row)
	if base <= 0 then return COLOR.green .. L("Nuevo", "New") .. "|r", gain end
	local percent = gain / base * 100
	if percent > 999 then percent = 999 end
	return (gain > 0 and COLOR.green or COLOR.grey) .. format("%+d%%", floor(percent + 0.5)) .. "|r", gain
end

local function BestFor(slot, rank)
	local list = ranks[slot]
	if not list then return nil end
	if slot == "main" or slot == "off" then
		local main, off = ns.BestWeapons(ranks.main or {}, ranks.off or {}, Level())
		if slot == "main" then return main end
		return off, main and main.twoHand and not Titan()
	end
	return list[rank]
end

---------------------------------------------------------------- pintar
local function ItemName(item)
	local name, link, quality = GetItemInfo(ns.ItemString(item))
	if not name then return L("Cargando objeto ", "Loading item ") .. item.id, nil end
	local color = ITEM_QUALITY_COLORS[quality]
	return (color and color.hex or "|cffffffff") .. name .. "|r", link
end

local function SetIcon(texture, id)
	texture:SetTexture(id and (GetItemIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark") or "Interface\\PaperDoll\\UI-Backpack-EmptySlot")
end

local STAT_NAME = { [3] = { "agilidad", "agility" }, [4] = { "fuerza", "strength" }, [5] = { "intelecto", "intellect" },
	[6] = { "espíritu", "spirit" }, [7] = { "aguante", "stamina" }, [13] = { "esquivar", "dodge" }, [14] = { "parada", "parry" },
	[31] = { "golpe", "hit" }, [32] = { "crítico", "crit" }, [36] = { "celeridad", "haste" }, [37] = { "pericia", "expertise" },
	[38] = { "poder de ataque", "attack power" }, [39] = { "poder de ataque a distancia", "ranged attack power" },
	[45] = { "poder con hechizos", "spell power" }, [49] = { "maestría", "mastery" }, [50] = { "armadura extra", "bonus armor" } }
local ARMOR_NAME = { { "tela", "cloth" }, { "cuero", "leather" }, { "malla", "mail" }, { "placas", "plate" } }
local ARMOR_SLOT = { head = 1, shoulder = 1, chest = 1, wrist = 1, hands = 1, waist = 1, legs = 1, feet = 1 }
local function ArmorType(item)
	local t = ARMOR_SLOT[item.kind] and ARMOR_NAME[item.sub]
	return t and L(t[1], t[2])
end

local STAT_ORDER = { 3, 4, 5, 7, 6, 32, 36, 49, 31, 37, 13, 14, 38, 39, 45, 50 }

local function StatText(item)
	local t = {}
	if item.dps > 0 then t[1] = format("%.1f dps", item.dps) end
	local stats = ns.ItemStats(item)
	if ArmorType(item) then t[1] = ArmorType(item) end
	if item.armor > 0 then t[#t + 1] = item.armor .. L(" armadura", " armor") end
	for _, k in ipairs(STAT_ORDER) do
		if stats[k] and stats[k] > 0 then t[#t + 1] = "+" .. stats[k] .. " " .. L(STAT_NAME[k][1], STAT_NAME[k][2]) end
	end
	return table.concat(t, ", ")
end

local function PaintDetail()
	local d = frame.detail
	local row = selectedItem
	d.point = nil
	if not row then
		d.icon:Hide() d.name:SetText("") d.stats:SetText("")
		d.text:SetText(L("Elige un objeto de la lista para ver cómo conseguirlo.", "Pick an item from the list to see how to get it."))
		d.map:Hide()
		return
	end
	d.icon:Show()
	SetIcon(d.icon, row.item.id)
	d.name:SetText((ItemName(row.item)))
	d.stats:SetText(StatText(row.item) .. (row.item.flags:find("e", 1, true)
		and "  " .. COLOR.gold .. L("Tiene un efecto especial que no se cuenta", "Has a special effect that is not counted") .. "|r" or ""))
	local out, shown = {}, 0
	if row.item.factor then
		out[1] = L("Estadísticas al azar: puede salir con otras. Aquí se muestra la que más te conviene.", "Random stats: it can drop with others. This is the best one for you.")
	end
	for _, s in ipairs(row.sources) do
		if shown == 3 then
			out[#out + 1] = COLOR.grey .. format(L("y %d formas más", "and %d more ways"), #row.sources - shown) .. "|r"
			break
		end
		shown = shown + 1
		local title, lines, point = ns.Describe(s, row.item)
		out[#out + 1] = COLOR.gold .. title .. "|r"
		for _, line in ipairs(lines) do out[#out + 1] = "   " .. line end
		if point and not d.point then d.point = point end
	end
	d.text:SetText(table.concat(out, "\n"))
	if d.point then d.map:Show() else d.map:Hide() end
end

local function VisibleList()
	local list = ranks[selectedSlot] or {}
	if not db.onlyUpgrades then return list end
	local out = {}
	for _, row in ipairs(list) do
		if not ns.IsWorn(row.item) and Gain(selectedSlot, row) > 0 then out[#out + 1] = row end
	end
	return out
end

local function PaintList()
	local list = VisibleList()
	local info = ns.slotByKey[selectedSlot]
	frame.listTitle:SetText(L(info.es, info.en) .. COLOR.grey .. format(L("  —  %d objetos a tu alcance", "  —  %d items within reach"), #list) .. "|r")
	offset = max(0, min(offset, #list - ROWS))
	local top = list[1] and list[1].score or 1
	for i = 1, ROWS do
		local r, row = itemRows[i], list[offset + i]
		r.row = row
		if row then
			local id = row.item.id
			SetIcon(r.icon, id)
			r.rank:SetText(offset + i)
			r.name:SetText((ItemName(row.item)))
			r.gain:SetText((GainText(selectedSlot, row)))
			local title = ns.Describe(row.sources[1], row.item)
			local kind = ArmorType(row.item)
			r.source:SetText((kind and "|cffc0c0c0[" .. kind .. "]|r " or "") .. title)
			local have = not ns.IsWorn(row.item) and GetItemCount(id, true) > 0
			r.best:SetText(have and COLOR.green .. L("Lo tienes", "You own it") .. "|r"
				or format("%d%%", floor(row.score / top * 100 + 0.5)))
			if selectedItem and selectedItem.item == row.item then r.selected:Show() else r.selected:Hide() end
			r:Show()
		else
			r:Hide()
		end
	end
	if #list == 0 then
		frame.empty:SetText(ranks[selectedSlot] and L("No hay nada con estos filtros.", "Nothing matches these filters.") or L("Calculando...", "Working..."))
		frame.empty:Show()
	else
		frame.empty:Hide()
	end
	if offset > 0 then frame.up:Enable() else frame.up:Disable() end
	if offset + ROWS < #list then frame.down:Enable() else frame.down:Disable() end
end

local function PaintSlots()
	local gains = {}
	for i, r in ipairs(slotRows) do
		local slot, rank = LEFT[i][1], LEFT[i][2]
		local info = ns.slotByKey[slot]
		local row, blocked = BestFor(slot, rank)
		r.slotName:SetText(L(info.es, info.en))
		r.star:Hide()
		r.best = row
		if row then
			SetIcon(r.icon, row.item.id)
			r.name:SetText((ItemName(row.item)))
			local text, gain = GainText(slot, row)
			r.gain:SetText(text)
			if gain > 0 and not ns.IsWorn(row.item) then gains[#gains + 1] = { r = r, gain = gain } end
		else
			SetIcon(r.icon, nil)
			r.gain:SetText("")
			r.name:SetText(COLOR.grey .. (not ranks[slot] and "..." or blocked and L("Arma de dos manos", "Two-handed weapon")
				or slot == "off" and (ns.spec.hands == "ranged" or ns.spec.hands == "two") and L("No la usas", "Not used")
				or L("Nada todavía", "Nothing yet")) .. "|r")
		end
		if slot == selectedSlot then r.selected:Show() else r.selected:Hide() end
	end
	if #queue == 0 then
		table.sort(gains, function(a, b) return a.gain > b.gain end)
		for i = 1, min(3, #gains) do gains[i].r.star:Show() end
	end
end

local function PaintHeader()
	local count = #ns.specs[me.class]
	for i, b in ipairs(specButtons) do
		if i <= count then
			local _, name, _, icon = GetSpecializationInfo(i)
			b.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
			b.icon:SetDesaturated(i ~= ns.specIndex)
			b.tip = name
			if i == ns.specIndex then b.border:Show() frame.specName:SetText(name or "") else b.border:Hide() end
			b:Show()
		else
			b:Hide()
		end
	end
	frame.level:SetText(format(L("Nivel %d", "Level %d"), Level()))
	if db.level then frame.mine:Enable() else frame.mine:Disable() end
	for key, c in pairs(checks) do
		if db.kinds[key] ~= nil then c:SetChecked(db.kinds[key]) else c:SetChecked(db[key]) end
	end
	checks.ownArmor:SetChecked(OwnArmor())
	local t = ARMOR_NAME[ns.MaxArmor(Level())]
	checks.ownArmor.label:SetText(format(L("Solo %s", "Only %s"), L(t[1], t[2])))
end

local function PaintLabels()
	for fs, t in pairs(labels) do fs:SetText(L(t[1], t[2])) end
	frame.language:SetText(ns.IsSpanish() and "Español" or "English")
end

local function Paint() PaintHeader() PaintSlots() PaintList() PaintDetail() end

-- Recalcula todo, un hueco por fotograma para que el juego no se pare
local function Refresh()
	if not frame or not frame:IsShown() then return end
	ns.ReadPlayer()
	PrepareOptions()
	wipe(queue)
	wipe(ranks)
	local order = { selectedSlot }
	if selectedSlot == "main" then order[2] = "off" elseif selectedSlot == "off" then order[2] = "main" end
	for _, key in ipairs(order) do queue[#queue + 1] = key end
	for _, slot in ipairs(ns.slots) do
		if not tContains(order, slot.key) then queue[#queue + 1] = slot.key end
	end
	selectedItem = nil
	Paint()
end
ns.Refresh = Refresh

local dirty
local function OnUpdate()
	local key = table.remove(queue, 1)
	if key then
		ranks[key] = ns.Rank(key, options)
		if key == selectedSlot then
			selectedItem = VisibleList()[1]
			PaintDetail()
		end
		if key == selectedSlot or #queue == 0 or key == "off" or key == "main" then PaintList() end
		PaintSlots()
	elseif dirty then
		dirty = nil
		PaintSlots() PaintList() PaintDetail()
	end
end

local function SelectSlot(key, row)
	selectedSlot, offset = key, 0
	selectedItem = row or VisibleList()[1]
	Paint()
end

---------------------------------------------------------------- piezas
local function Text(parent, template, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function Label(fs, es, en) labels[fs] = { es, en } return fs end

local function Panel(parent, alpha)
	local p = CreateFrame("Frame", nil, parent)
	p:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	p:SetBackdropColor(0, 0, 0, alpha or 0.35)
	p:SetBackdropBorderColor(0.3, 0.3, 0.3, 1)
	return p
end

local function Row(parent, height, iconSize)
	local r = CreateFrame("Button", nil, parent)
	r:SetHeight(height)
	r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	r.selected = r:CreateTexture(nil, "BACKGROUND")
	r.selected:SetAllPoints()
	r.selected:SetTexture(1, 0.82, 0, 0.15)
	r.selected:Hide()
	local light = r:CreateTexture(nil, "HIGHLIGHT")
	light:SetAllPoints()
	light:SetTexture(1, 1, 1, 0.08)
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetSize(iconSize, iconSize)
	r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	return r
end

local function ItemTooltip(owner, row)
	if not row then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetHyperlink(ns.ItemString(row.item))
	GameTooltip:Show()
end
local function HideTooltip() GameTooltip:Hide() end

local function ModifiedClick(row)
	if not row or not IsModifiedClick() then return false end
	local _, link = ItemName(row.item)
	return link and HandleModifiedItemClick(link)
end

local function Button(parent, width, es, en, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	if es then Label(b, es, en) end
	b:SetScript("OnClick", onClick)
	return b
end

local function Check(parent, key, es, en, get, set)
	local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	c:SetSize(22, 22)
	local fs = Label(Text(parent), es, en)
	fs:SetPoint("LEFT", c, "RIGHT", 0, 1)
	c.label = fs
	c:SetScript("OnClick", function(self)
		set(self:GetChecked() and true or false)
		Refresh()
	end)
	checks[key] = c
	return c
end

local function MarkOnMap(point)
	if not point then return end
	if TomTom and TomTom.AddMFWaypoint then
		TomTom:AddMFWaypoint(point.map, nil, point.x / 100, point.y / 100, { title = point.title })
		print("|cff33ff99Mejor Equipo:|r " .. format(L("%s marcado en TomTom.", "%s marked in TomTom."), point.title or ""))
	else
		if not WorldMapFrame:IsShown() then ToggleFrame(WorldMapFrame) end
		SetMapByID(point.map)
		print("|cff33ff99Mejor Equipo:|r " .. format(L("%s está en %d, %d.", "%s is at %d, %d."), point.title or "", point.x, point.y))
	end
end

---------------------------------------------------------------- ventana
local function CreateWindow()
	frame = CreateFrame("Frame", "MejorEquipoFrame", UIParent)
	frame:SetSize(900, 600)
	frame:SetPoint("CENTER")
	frame:SetFrameStrata("HIGH")
	frame:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
		insets = { left = 3, right = 3, top = 3, bottom = 3 } })
	frame:SetBackdropColor(0.06, 0.06, 0.08, 0.96)
	frame:SetBackdropBorderColor(0.5, 0.45, 0.3, 1)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "MejorEquipoFrame")

	local title = Label(Text(frame, "GameFontNormalLarge"), "Mejor Equipo", "Best Gear")
	title:SetPoint("TOPLEFT", 14, -14)
	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -2, -2)
	frame.language = Button(frame, 74, nil, nil, function()
		ns.SetSpanish(not ns.IsSpanish())
		db.language = ns.IsSpanish() and "es" or "en"
		PaintLabels()
		Paint()
	end)
	frame.language:SetPoint("RIGHT", close, "LEFT", -4, 0)

	-- Especializacion
	for i = 1, 4 do
		local b = CreateFrame("Button", nil, frame)
		b:SetSize(28, 28)
		b:SetPoint("TOPLEFT", 160 + (i - 1) * 34, -8)
		b.border = b:CreateTexture(nil, "BACKGROUND")
		b.border:SetPoint("TOPLEFT", -2, 2)
		b.border:SetPoint("BOTTOMRIGHT", 2, -2)
		b.border:SetTexture(1, 0.82, 0, 1)
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetAllPoints()
		b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		b:SetScript("OnClick", function()
			db.spec = i ~= GetSpecialization() and i or nil
			ns.SetSpec(i)
			offset = 0
			Refresh()
		end)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:SetText(self.tip or "?")
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", HideTooltip)
		specButtons[i] = b
	end
	frame.specName = Text(frame, "GameFontHighlight")
	frame.specName:SetPoint("TOPLEFT", 160 + #ns.specs[me.class] * 34 + 6, -16)
	frame.specName:SetWidth(130)

	-- Nivel
	local function Step(amount)
		return function()
			if IsShiftKeyDown() then amount = amount > 0 and 5 or -5 else amount = amount > 0 and 1 or -1 end
			local level = max(1, min(90, Level() + amount))
			db.level = level ~= me.level and level or nil
			offset = 0
			Refresh()
		end
	end
	local less = Button(frame, 24, "-", "-", Step(-1))
	less:SetPoint("TOPLEFT", 470, -11)
	frame.level = Text(frame, "GameFontNormal", "CENTER")
	frame.level:SetPoint("LEFT", less, "RIGHT", 2, 0)
	frame.level:SetWidth(70)
	local more = Button(frame, 24, "+", "+", Step(1))
	more:SetPoint("LEFT", frame.level, "RIGHT", 2, 0)
	frame.mine = Button(frame, 80, "Mi nivel", "My level", function() db.level = nil offset = 0 Refresh() end)
	frame.mine:SetPoint("LEFT", more, "RIGHT", 4, 0)

	-- Filtros
	local x = 14
	for _, f in ipairs(FILTERS) do
		local key = f[1]
		local c = Check(frame, key, f[2], f[3], nil, function(v) db.kinds[key] = v end)
		c:SetPoint("TOPLEFT", x, -44)
		c.label:SetWidth(96)
		x = x + 124
	end
	local extra = {
		{ "onlyUpgrades", "Solo lo que mejora mi equipo", "Only what improves my gear" },
		{ "hideDone", "Ocultar misiones ya hechas", "Hide quests already done" },
		{ "ownArmor", "Solo mi armadura más pesada", "Only my heaviest armor" },
	}
	x = 14
	for _, f in ipairs(extra) do
		local key = f[1]
		local c = Check(frame, key, f[2], f[3], nil, function(v) db[key] = v end)
		c:SetPoint("TOPLEFT", x, -66)
		c.label:SetWidth(240)
		x = x + 290
	end

	-- Huecos
	local left = Panel(frame)
	left:SetPoint("TOPLEFT", 12, -94)
	left:SetPoint("BOTTOMLEFT", 12, 30)
	left:SetWidth(330)
	for i = 1, #LEFT do
		local r = Row(left, 29, 24)
		r:SetPoint("TOPLEFT", 2, -3 - (i - 1) * 29)
		r:SetPoint("RIGHT", -2, 0)
		r.icon:SetPoint("LEFT", 3, 0)
		r.slotName = Text(r, "GameFontDisableSmall")
		r.slotName:SetPoint("TOPLEFT", 32, -2)
		r.name = Text(r)
		r.name:SetPoint("BOTTOMLEFT", 32, 3)
		r.name:SetWidth(232)
		r.gain = Text(r, "GameFontHighlightSmall", "RIGHT")
		r.gain:SetPoint("RIGHT", -6, 0)
		r.gain:SetWidth(52)
		r.star = r:CreateTexture(nil, "OVERLAY")
		r.star:SetSize(14, 14)
		r.star:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMLEFT", -3, -3)
		r.star:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
		r.star:Hide()
		r:SetScript("OnClick", function(self)
			if not ModifiedClick(self.best) then SelectSlot(LEFT[i][1], self.best) end
		end)
		r:SetScript("OnEnter", function(self) ItemTooltip(self, self.best) end)
		r:SetScript("OnLeave", HideTooltip)
		slotRows[i] = r
	end

	-- Lista del hueco
	local right = Panel(frame)
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
	right:SetPoint("RIGHT", -12, 0)
	right:SetHeight(296)
	frame.listTitle = Text(right, "GameFontNormal")
	frame.listTitle:SetPoint("TOPLEFT", 8, -7)
	frame.empty = Text(right, "GameFontDisable", "CENTER")
	frame.empty:SetPoint("CENTER")
	for i = 1, ROWS do
		local r = Row(right, 33, 27)
		r:SetPoint("TOPLEFT", 2, -26 - (i - 1) * 33)
		r:SetPoint("RIGHT", -2, 0)
		r.rank = Text(r, "GameFontDisableSmall", "RIGHT")
		r.rank:SetPoint("LEFT", 0, 0)
		r.rank:SetWidth(22)
		r.icon:SetPoint("LEFT", 27, 0)
		r.name = Text(r)
		r.name:SetPoint("TOPLEFT", 60, -4)
		r.name:SetWidth(330)
		r.source = Text(r, "GameFontDisableSmall")
		r.source:SetPoint("BOTTOMLEFT", 60, 4)
		r.source:SetWidth(380)
		r.gain = Text(r, "GameFontHighlightSmall", "RIGHT")
		r.gain:SetPoint("TOPRIGHT", -8, -4)
		r.gain:SetWidth(70)
		r.best = Text(r, "GameFontDisableSmall", "RIGHT")
		r.best:SetPoint("BOTTOMRIGHT", -8, 4)
		r.best:SetWidth(70)
		r:SetScript("OnClick", function(self)
			if ModifiedClick(self.row) then return end
			selectedItem = self.row
			PaintList()
			PaintDetail()
		end)
		r:SetScript("OnEnter", function(self) ItemTooltip(self, self.row) end)
		r:SetScript("OnLeave", HideTooltip)
		itemRows[i] = r
	end
	local function Scroll(delta) return function() offset = offset + delta PaintList() end end
	frame.down = Button(right, 24, nil, nil, Scroll(ROWS))
	frame.down:SetText(">")
	frame.down:SetPoint("TOPRIGHT", -4, -3)
	frame.up = Button(right, 24, nil, nil, Scroll(-ROWS))
	frame.up:SetText("<")
	frame.up:SetPoint("RIGHT", frame.down, "LEFT", -2, 0)
	right:EnableMouseWheel(true)
	right:SetScript("OnMouseWheel", function(_, delta) offset = offset - delta * 3 PaintList() end)

	-- Como conseguirlo
	local d = Panel(frame)
	d:SetPoint("TOPLEFT", right, "BOTTOMLEFT", 0, -8)
	d:SetPoint("BOTTOMRIGHT", -12, 30)
	d.icon = d:CreateTexture(nil, "ARTWORK")
	d.icon:SetSize(34, 34)
	d.icon:SetPoint("TOPLEFT", 8, -8)
	d.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	d.name = Text(d, "GameFontNormal")
	d.name:SetPoint("TOPLEFT", 50, -8)
	d.name:SetWidth(330)
	d.stats = Text(d)
	d.stats:SetWordWrap(true)
	d.stats:SetPoint("TOPLEFT", 50, -24)
	d.stats:SetWidth(470)
	d.stats:SetHeight(26)
	d.stats:SetJustifyV("TOP")
	d.text = Text(d)
	d.text:SetWordWrap(true)
	d.text:SetSpacing(2)
	d.text:SetJustifyV("TOP")
	d.text:SetPoint("TOPLEFT", 10, -54)
	d.text:SetPoint("BOTTOMRIGHT", -10, 6)
	d.map = Button(d, 130, "Marcar en el mapa", "Mark on the map", function() MarkOnMap(d.point) end)
	d.map:SetPoint("TOPRIGHT", -6, -5)
	frame.detail = d

	local foot = Label(Text(frame, "GameFontDisableSmall"),
		"La estrella marca tus 3 mayores mejoras. Mayús+clic: enlazar. Los pesos de estadísticas son aproximados.",
		"The star marks your 3 biggest upgrades. Shift-click: link. Stat weights are approximate.")
	foot:SetPoint("BOTTOMLEFT", 14, 12)

	frame:SetScript("OnUpdate", OnUpdate)
	frame:SetScript("OnShow", function() PaintLabels() Refresh() end)
end

local function Toggle()
	if frame:IsShown() then frame:Hide() else frame:Show() end
end
MejorEquipo_Toggle = Toggle

---------------------------------------------------------------- minimapa
local function CreateMinimapButton()
	local b = CreateFrame("Button", "MejorEquipoMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local icon = b:CreateTexture(nil, "BACKGROUND")
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", 7, -5)
	icon:SetTexture("Interface\\Icons\\INV_Chest_Plate16")
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local ring = b:CreateTexture(nil, "OVERLAY")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	local function Place()
		local angle = math.rad(db.angle)
		b:ClearAllPoints()
		b:SetPoint("CENTER", Minimap, "CENTER", 80 * math.cos(angle), 80 * math.sin(angle))
	end
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local x, y = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			local cx, cy = Minimap:GetCenter()
			db.angle = math.deg(math.atan2(y / scale - cy, x / scale - cx))
			Place()
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnClick", Toggle)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(L("Mejor Equipo", "Best Gear"))
		GameTooltip:AddLine(L("Clic: abrir o cerrar", "Click: open or close"), 1, 1, 1)
		GameTooltip:AddLine(L("Arrastrar: mover el botón", "Drag: move the button"), 1, 1, 1)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", HideTooltip)
	Place()
	ns.minimapButton = b
	if db.hideButton then b:Hide() end
end

---------------------------------------------------------------- ayuda emergente
local EQUIP = { INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
	INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_WAIST = "waist",
	INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_FINGER = "finger", INVTYPE_TRINKET = "trinket" }

local function TooltipLine(tooltip)
	if not db or not db.tooltip or not ns.spec then return end
	local _, link = tooltip:GetItem()
	if not link or not IsEquippableItem(link) then return end
	local slot = EQUIP[select(9, GetItemInfo(link)) or ""]
	if not slot or IsEquippedItem(link) then return end
	local score, worn = ns.LinkScore(link), ns.Worn(slot)
	if score <= 0 then return end
	if worn <= 0 then
		tooltip:AddLine("|cff33ff99Mejor Equipo:|r " .. L("no llevas nada en ese hueco", "you wear nothing in that slot"))
	else
		local percent = floor((score - worn) / worn * 100 + 0.5)
		tooltip:AddLine("|cff33ff99Mejor Equipo:|r " .. (percent > 0 and COLOR.green or COLOR.grey)
			.. format(L("%+d%% frente a lo que llevas", "%+d%% against what you wear"), percent) .. "|r")
	end
	tooltip:Show()
end

---------------------------------------------------------------- arranque
local function UseCurrentSpec()
	ns.SetSpec(db.spec or GetSpecialization() or 1)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event, arg)
	if event == "PLAYER_LOGIN" then
		MejorEquipoDB = MejorEquipoDB or {}
		db = MejorEquipoDB
		db.kinds = db.kinds or {}
		for _, f in ipairs(FILTERS) do
			if db.kinds[f[1]] == nil then db.kinds[f[1]] = f[1] ~= "raid" and f[1] ~= "pvp" end
		end
		if db.hideDone == nil then db.hideDone = true end
		if (db.version or 1) < 2 then db.ownArmor, db.version = nil, 2 end
		if db.onlyUpgrades == nil then db.onlyUpgrades = false end
		if db.tooltip == nil then db.tooltip = true end
		db.angle = db.angle or 200
		db.level = nil -- cada vez que entras se empieza por tu nivel
		if db.language then ns.SetSpanish(db.language == "es") end
		ns.ReadPlayer()
		UseCurrentSpec()
		CreateWindow()
		CreateMinimapButton()
		GameTooltip:HookScript("OnTooltipSetItem", TooltipLine)
		ItemRefTooltip:HookScript("OnTooltipSetItem", TooltipLine)
		self:RegisterEvent("PLAYER_LEVEL_UP")
		self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
		self:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		self:RegisterEvent("GET_ITEM_INFO_RECEIVED")
		self:RegisterEvent("QUEST_FINISHED")
		return
	end
	if event == "PLAYER_LEVEL_UP" then
		ns.ReadPlayer()
		me.level = arg or me.level
		if frame:IsShown() then Refresh() end
	elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
		if arg and arg ~= "player" then return end
		UseCurrentSpec()
		Refresh()
	else
		dirty = true
	end
end)

SLASH_MEJOREQUIPO1 = "/bis"
SLASH_MEJOREQUIPO2 = "/mejorequipo"
SlashCmdList.MEJOREQUIPO = function(msg)
	msg = msg:lower()
	local function Say(es, en) print("|cff33ff99Mejor Equipo:|r " .. L(es, en)) end
	if msg:find("boton") or msg:find("botón") or msg:find("button") then
		db.hideButton = not db.hideButton
		if db.hideButton then ns.minimapButton:Hide() Say("botón del minimapa oculto.", "minimap button hidden.")
		else ns.minimapButton:Show() Say("botón del minimapa visible.", "minimap button shown.") end
	elseif msg:find("ayuda") or msg:find("tooltip") then
		db.tooltip = not db.tooltip
		if db.tooltip then Say("se muestra la mejora al pasar el ratón por un objeto.", "showing the gain in item tooltips.")
		else Say("ya no se muestra la mejora al pasar el ratón por un objeto.", "no longer showing the gain in item tooltips.") end
	else
		Toggle()
	end
end
