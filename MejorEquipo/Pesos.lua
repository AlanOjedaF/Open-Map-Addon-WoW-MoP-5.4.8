-- Mejor Equipo: cuanto vale cada estadistica para cada especializacion mientras se sube de nivel. GPLv3.
-- La estadistica principal vale 1. Son aproximaciones propias, no simulaciones.
local _, ns = ...

-- Codigos de estadistica del cliente
ns.STAT = { agi = 3, str = 4, int = 5, spi = 6, sta = 7, dodge = 13, parry = 14, hit = 31, crit = 32,
	haste = 36, exp = 37, ap = 38, rap = 39, sp = 45, mastery = 49, bonusArmor = 50 }

-- Subclases de arma: 0 hacha, 1 hacha 2m, 2 arco, 3 arma de fuego, 4 maza, 5 maza 2m, 6 arma de asta,
-- 7 espada, 8 espada 2m, 10 baston, 13 arma de puno, 15 daga, 18 ballesta, 19 varita
local PLATE2H = { [1] = 1, [5] = 1, [6] = 1, [8] = 1 }
local AXMASW = { [0] = 1, [4] = 1, [7] = 1 }

-- hands: ranged  arma a distancia         two     solo dos manos       shield  una mano y escudo
--        dual    una mano en cada mano    titan   dos de dos manos     both    dos manos o una en cada mano
--        caster  baston o arma y objeto   casterShield  lo mismo, y tambien escudo
local function Str(t) t.str = 1 t.ap = t.ap or 0.45 return t end
local function Agi(t) t.agi = 1 t.ap = t.ap or 0.45 return t end
local function Int(t) t.int = 1 t.sp = t.sp or 0.8 return t end

ns.specs = {
	WARRIOR = {
		{ hands = "two", one = nil, two = PLATE2H,
			w = Str { sta = 0.25, crit = 0.55, hit = 0.35, exp = 0.35, haste = 0.3, mastery = 0.45, dps = 4.5 } },
		{ hands = "titan", one = { [0] = 1, [4] = 1, [7] = 1, [13] = 1 }, two = PLATE2H,
			w = Str { sta = 0.25, crit = 0.6, hit = 0.45, exp = 0.4, haste = 0.35, mastery = 0.45, dps = 4 } },
		{ hands = "shield", one = { [0] = 1, [4] = 1, [7] = 1, [13] = 1, [15] = 1 }, tank = true,
			w = Str { sta = 0.9, crit = 0.25, hit = 0.4, exp = 0.4, haste = 0.2, mastery = 0.55, dodge = 0.5, parry = 0.55, armor = 0.06, dps = 2.5 } },
	},
	PALADIN = {
		{ hands = "casterShield", one = AXMASW, two = PLATE2H,
			w = Int { sta = 0.2, spi = 0.6, crit = 0.35, haste = 0.5, mastery = 0.4, dps = 0 } },
		{ hands = "shield", one = AXMASW, tank = true,
			w = Str { sta = 0.9, crit = 0.25, hit = 0.4, exp = 0.4, haste = 0.45, mastery = 0.55, dodge = 0.4, parry = 0.4, armor = 0.06, dps = 2.2 } },
		{ hands = "two", two = PLATE2H,
			w = Str { sta = 0.25, crit = 0.45, hit = 0.4, exp = 0.4, haste = 0.5, mastery = 0.5, dps = 3.8 } },
	},
	HUNTER = {
		{ hands = "ranged", w = Agi { sta = 0.25, rap = 0.45, crit = 0.5, hit = 0.4, exp = 0.35, haste = 0.5, mastery = 0.45, dps = 3 } },
		{ hands = "ranged", w = Agi { sta = 0.25, rap = 0.45, crit = 0.55, hit = 0.4, exp = 0.35, haste = 0.45, mastery = 0.4, dps = 3.5 } },
		{ hands = "ranged", w = Agi { sta = 0.25, rap = 0.45, crit = 0.5, hit = 0.4, exp = 0.35, haste = 0.4, mastery = 0.45, dps = 2.8 } },
	},
	ROGUE = {
		{ hands = "dual", one = { [15] = 1 },
			w = Agi { sta = 0.25, crit = 0.4, hit = 0.4, exp = 0.35, haste = 0.4, mastery = 0.5, dps = 2.8 } },
		{ hands = "dual", one = { [0] = 1, [4] = 1, [7] = 1, [13] = 1, [15] = 1 },
			w = Agi { sta = 0.25, crit = 0.4, hit = 0.4, exp = 0.4, haste = 0.5, mastery = 0.45, dps = 3.8 } },
		{ hands = "dual", one = { [15] = 1 }, off = { [0] = 1, [4] = 1, [7] = 1, [13] = 1, [15] = 1 },
			w = Agi { sta = 0.25, crit = 0.45, hit = 0.4, exp = 0.35, haste = 0.45, mastery = 0.4, dps = 3.2 } },
	},
	PRIEST = {
		{ hands = "caster", one = { [4] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.2, spi = 0.5, crit = 0.5, haste = 0.45, mastery = 0.45, dps = 0 } },
		{ hands = "caster", one = { [4] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.2, spi = 0.65, crit = 0.4, haste = 0.45, mastery = 0.45, dps = 0 } },
		{ hands = "caster", one = { [4] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.2, spi = 0.4, hit = 0.4, crit = 0.45, haste = 0.55, mastery = 0.45, dps = 0 } },
	},
	DEATHKNIGHT = {
		{ hands = "two", two = PLATE2H, tank = true,
			w = Str { sta = 0.9, crit = 0.3, hit = 0.4, exp = 0.4, haste = 0.35, mastery = 0.55, dodge = 0.4, parry = 0.45, armor = 0.05, dps = 3 } },
		{ hands = "both", one = AXMASW, two = PLATE2H,
			w = Str { sta = 0.25, crit = 0.45, hit = 0.45, exp = 0.4, haste = 0.5, mastery = 0.45, dps = 3.8 } },
		{ hands = "two", two = PLATE2H,
			w = Str { sta = 0.25, crit = 0.45, hit = 0.4, exp = 0.35, haste = 0.5, mastery = 0.45, dps = 3.5 } },
	},
	SHAMAN = {
		{ hands = "casterShield", one = { [0] = 1, [4] = 1, [13] = 1, [15] = 1 }, two = { [10] = 1 },
			w = Int { sta = 0.2, spi = 0.4, hit = 0.4, crit = 0.4, haste = 0.5, mastery = 0.5, dps = 0 } },
		{ hands = "dual", one = { [0] = 1, [4] = 1, [13] = 1, [15] = 1 },
			w = Agi { sta = 0.25, crit = 0.4, hit = 0.5, exp = 0.4, haste = 0.45, mastery = 0.5, dps = 3 } },
		{ hands = "casterShield", one = { [0] = 1, [4] = 1, [13] = 1, [15] = 1 }, two = { [10] = 1 },
			w = Int { sta = 0.2, spi = 0.6, crit = 0.45, haste = 0.5, mastery = 0.45, dps = 0 } },
	},
	MAGE = {
		{ hands = "caster", one = { [7] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.2, hit = 0.4, crit = 0.4, haste = 0.5, mastery = 0.5, dps = 0 } },
		{ hands = "caster", one = { [7] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.2, hit = 0.4, crit = 0.6, haste = 0.45, mastery = 0.4, dps = 0 } },
		{ hands = "caster", one = { [7] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.2, hit = 0.4, crit = 0.45, haste = 0.5, mastery = 0.4, dps = 0 } },
	},
	WARLOCK = {
		{ hands = "caster", one = { [7] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.25, hit = 0.4, crit = 0.4, haste = 0.5, mastery = 0.55, dps = 0 } },
		{ hands = "caster", one = { [7] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.25, hit = 0.4, crit = 0.4, haste = 0.5, mastery = 0.55, dps = 0 } },
		{ hands = "caster", one = { [7] = 1, [15] = 1 }, two = { [10] = 1 }, wand = true,
			w = Int { sta = 0.25, hit = 0.4, crit = 0.5, haste = 0.45, mastery = 0.5, dps = 0 } },
	},
	MONK = {
		{ hands = "both", one = { [0] = 1, [4] = 1, [7] = 1, [13] = 1 }, two = { [6] = 1, [10] = 1 }, tank = true,
			w = Agi { sta = 0.8, crit = 0.5, hit = 0.4, exp = 0.4, haste = 0.4, mastery = 0.45, dodge = 0.3, parry = 0.3, armor = 0.05, dps = 3.2 } },
		{ hands = "caster", one = { [0] = 1, [4] = 1, [7] = 1, [13] = 1 }, two = { [6] = 1, [10] = 1 },
			w = Int { sta = 0.2, spi = 0.6, crit = 0.5, haste = 0.45, mastery = 0.35, dps = 0 } },
		{ hands = "both", one = { [0] = 1, [4] = 1, [7] = 1, [13] = 1 }, two = { [6] = 1, [10] = 1 },
			w = Agi { sta = 0.25, crit = 0.5, hit = 0.4, exp = 0.4, haste = 0.5, mastery = 0.35, dps = 4 } },
	},
	DRUID = {
		{ hands = "caster", one = { [4] = 1, [13] = 1, [15] = 1 }, two = { [10] = 1, [5] = 1 },
			w = Int { sta = 0.2, spi = 0.4, hit = 0.4, crit = 0.45, haste = 0.5, mastery = 0.45, dps = 0 } },
		{ hands = "two", two = { [5] = 1, [6] = 1, [10] = 1 },
			w = Agi { sta = 0.25, crit = 0.5, hit = 0.35, exp = 0.35, haste = 0.35, mastery = 0.5, dps = 3 } },
		{ hands = "two", two = { [5] = 1, [6] = 1, [10] = 1 }, tank = true,
			w = Agi { sta = 0.9, crit = 0.5, hit = 0.35, exp = 0.35, haste = 0.4, mastery = 0.4, dodge = 0.45, armor = 0.06, dps = 2 } },
		{ hands = "caster", one = { [4] = 1, [13] = 1, [15] = 1 }, two = { [10] = 1, [5] = 1 },
			w = Int { sta = 0.2, spi = 0.6, crit = 0.35, haste = 0.5, mastery = 0.5, dps = 0 } },
	},
}

-- Armadura mas pesada de cada clase (1 tela, 2 cuero, 3 malla, 4 placas) y nivel en que la aprende
ns.armor = {
	WARRIOR = { 4, 40, 3 }, PALADIN = { 4, 40, 3 }, DEATHKNIGHT = { 4, 0, 4 },
	HUNTER = { 3, 40, 2 }, SHAMAN = { 3, 40, 2 },
	ROGUE = { 2, 0, 2 }, DRUID = { 2, 0, 2 }, MONK = { 2, 0, 2 },
	PRIEST = { 1, 0, 1 }, MAGE = { 1, 0, 1 }, WARLOCK = { 1, 0, 1 },
}
