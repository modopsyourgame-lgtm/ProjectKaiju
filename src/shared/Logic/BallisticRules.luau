--!strict
-- [순수] 탄도 규칙(D-397): 무기 군(Family) → 직선(Straight)·포물선(Arc)·규칙에 없음(Unruled), 규칙에 맞는 발사 중력, 모든 발사체의 탄도 표(열거).
-- 규칙표는 Config.Ballistics(인자 cfg), 무기의 군은 Data/VehicleWeapons.Info[무기].Family · Data/Weapons.Info[무기].Family · Config.Ballistics.Others[무기].Family.
-- 서버(VehicleWeaponService)와 클라이언트(VehicleWeaponController)가 발사 중력·조준 고각을 이 한 함수(shotGravity)로 정한다 → 같은 입력이면 같은 궤적(Logic/Projectile.positionAt 의 해석식).
-- 벡터·각도 규약은 Logic/Projectile 과 같다(길이 studs, 시간 초, 각도 도). 설정 실수는 error 가 아니라 checkGravity 의 (false, 이유)로 돌려준다(시험이 읽는다).
--
-- ■ ruleOf(cfg, info) → "Straight" | "Arc" | "Unruled" | nil: info.Family 가 cfg.Families 에 있으면 그 군의 Rule, 아니면 nil(= 군을 정하지 않은 무기 — 시험이 잡는다). info 가 표가 아니면 nil.
-- ■ shotGravity(rule, gravity) → 발사에 실제로 쓰는 중력. Straight 는 설정 값과 상관없이 0(직선 무기는 낙하가 없다 — 설정이 잘못돼도 서버·클라이언트 모두 직진한다),
--   Arc·Unruled·nil 은 설정 값 그대로. 비유한·음수 중력은 0.
-- ■ gravityFor(cfg, info, gravity) → 발사에 실제로 쓰는 중력의 단 하나의 입구 = shotGravity(ruleOf(cfg, info), gravity). 서버(VehicleWeaponService)와 클라이언트(VehicleWeaponController)가 둘 다 이 함수만 부른다
--   (무기마다 Config.VehicleWeapons[무기].Projectile.Gravity 를 gravity 로 넘긴다). 군을 모르는 무기(info 없음·군 없음)는 설정 중력 그대로 — 시험이 모든 무기가 군을 가졌는지 잡는다.
-- ■ checkGravity(cfg, rule, gravity) → (true, nil) | (false, 이유): Straight 는 정확히 0, Arc 는 cfg.MinArcGravity 이상, Unruled 는 0 이상 유한. rule 이 nil 이면 (false, ...).
-- ■ rows(env) → 모든 발사체의 표 행(열거형). 하드코딩 목록이 없다: 차량 무기(env.Vehicle.List + MountList)·휴대 총기(env.Infantry.List)·그 밖의 투사체(cfg.Others)를 데이터에서 읽는다.
--   휴대 총기 중 Config.Weapons[무기].Projectile 표가 있는 것(D-398 휴대용 로켓 발사기)은 즉시 명중(Hitscan)이 아니라 투사체(Projectile, Aim = "Camera")이고 중력은 그 표의 Gravity 를 탄도 규칙 입구(gravityFor)에 넣어 얻는다.
--   그 군에 속한 무기가 없는 군은 emptyFamilies(env) 로 따로 돌려준다(지금은 없다).

local BallisticRules = {}

export type Row = {
	Id: string,
	Source: string, -- "Vehicle" | "Infantry" | "Other"
	Family: string?,
	Rule: string?,
	Ammo: string?,
	Gravity: number, -- 설정 중력(무기 설정의 값)
	GravityField: string, -- 설정 중력이 적힌 곳(표시용 경로)
	Effective: number, -- shotGravity(rule, Gravity)
	Delivery: string, -- "Projectile" | "Drop" | "Hitscan"
	Aim: string, -- "Turret" | "FixedCone" | "Drop" | "Hitscan" | "Auto"
	PitchMin: number?,
	PitchMax: number?,
	TurnRate: number?, -- 유도(Targeting.TurnRate, 도/초). nil 이면 무유도
	Targeted: boolean, -- 좌표·락온 발사(Config.VehicleWeapons[무기].Targeting)가 있다
	HighArc: boolean?, -- Targeting.HighArc
	StraightRange: number?, -- Targeting.StraightRange(그 안의 직접 조준은 중력 0 — 자주포의 기존 설계)
	Speed: number?,
	Range: number?, -- Projectile.MaxRange(휴대 총기는 Config.Weapons.Range)
}

-- 표를 만드는 입력(rows·emptyFamilies). 전부 인자로 주입한다(require 없음): Cfg = Config.Ballistics, Config = 집계 Config(Others 의 중력 경로용),
-- Vehicle = { List, MountList?, Info }(Data/VehicleWeapons 또는 장비 레지스트리), VehicleConfig = Config.VehicleWeapons, Infantry = { List, Info }(Data/Weapons 또는 레지스트리), InfantryConfig = Config.Weapons
export type Env = {
	Cfg: any,
	Config: any,
	Vehicle: any,
	VehicleConfig: any,
	Infantry: any,
	InfantryConfig: any,
}

BallisticRules.Rule = { Straight = "Straight", Arc = "Arc", Unruled = "Unruled" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function BallisticRules.ruleOfFamily(cfg: any, family: any): string?
	if type(cfg) ~= "table" or type(cfg.Families) ~= "table" or type(family) ~= "string" then
		return nil
	end
	local entry = cfg.Families[family]
	if type(entry) ~= "table" or type(entry.Rule) ~= "string" then
		return nil
	end
	return entry.Rule
end

function BallisticRules.ruleOf(cfg: any, info: any): string?
	if type(info) ~= "table" then
		return nil
	end
	return BallisticRules.ruleOfFamily(cfg, info.Family)
end

function BallisticRules.shotGravity(rule: string?, gravity: number): number
	if rule == BallisticRules.Rule.Straight then
		return 0
	end
	if not isFinite(gravity) or gravity < 0 then
		return 0
	end
	return gravity
end

function BallisticRules.gravityFor(cfg: any, info: any, gravity: number): number
	return BallisticRules.shotGravity(BallisticRules.ruleOf(cfg, info), gravity)
end

function BallisticRules.checkGravity(cfg: any, rule: string?, gravity: any): (boolean, string?)
	if not isFinite(gravity) or gravity < 0 then
		return false, "중력이 유한한 0 이상의 수가 아니다"
	end
	if rule == BallisticRules.Rule.Straight then
		if gravity ~= 0 then
			return false, "직선 무기인데 중력이 0 이 아니다"
		end
		return true, nil
	end
	if rule == BallisticRules.Rule.Arc then
		local minimum = if type(cfg) == "table" then cfg.MinArcGravity else nil
		if not isFinite(minimum) then
			return false, "Config.Ballistics.MinArcGravity 가 없다"
		end
		if gravity < minimum then
			return false, "포물선 무기인데 중력이 MinArcGravity 미만이다"
		end
		return true, nil
	end
	if rule == BallisticRules.Rule.Unruled then
		return true, nil
	end
	return false, "탄도 규칙이 없다(군이 정해지지 않았거나 모르는 군이다)"
end

local function readPath(root: any, path: { string }): any
	local current = root
	for _, key in path do
		if type(current) ~= "table" then
			return nil
		end
		current = current[key]
	end
	return current
end

local function vehicleRow(env: Env, id: string): Row
	local info = env.Vehicle.Info[id]
	local wcfg = env.VehicleConfig[id]
	local projectile = wcfg.Projectile
	local targeting = wcfg.Targeting
	local mount = wcfg.Mount
	local rule = BallisticRules.ruleOf(env.Cfg, info)
	local delivery = if info.Release == "Drop" then "Drop" else "Projectile"
	local aim = "Turret"
	local pitchMin, pitchMax = mount.PitchMin, mount.PitchMax
	if info.Release == "Drop" then
		aim = "Drop"
		pitchMin, pitchMax = mount.ConeAxisPitch, mount.ConeAxisPitch
	elseif info.Turret ~= true then
		aim = "FixedCone"
		pitchMin, pitchMax = mount.ConeAxisPitch - mount.ConeHalfAngle, mount.ConeAxisPitch + mount.ConeHalfAngle
	end
	return {
		Id = id,
		Source = "Vehicle",
		Family = info.Family,
		Rule = rule,
		Ammo = info.Ammo,
		Gravity = projectile.Gravity,
		GravityField = "Config.VehicleWeapons." .. id .. ".Projectile.Gravity",
		Effective = BallisticRules.gravityFor(env.Cfg, info, projectile.Gravity),
		Delivery = delivery,
		Aim = aim,
		PitchMin = pitchMin,
		PitchMax = pitchMax,
		TurnRate = if targeting ~= nil then targeting.TurnRate else nil,
		Targeted = targeting ~= nil,
		HighArc = if targeting ~= nil then targeting.HighArc else nil,
		StraightRange = if targeting ~= nil then targeting.StraightRange else nil,
		Speed = projectile.Speed,
		Range = projectile.MaxRange,
	}
end

local function infantryRow(env: Env, id: string): Row
	local info = env.Infantry.Info[id]
	local wcfg = env.InfantryConfig[id]
	local rule = BallisticRules.ruleOf(env.Cfg, info)
	-- D-398: 휴대 무기 설정에 Projectile 표가 있으면(휴대용 로켓 발사기) 즉시 명중이 아니라 투사체다. 중력·속도는 그 표에서, 탄 종류는 탄 모양 표(Config.Projectile.Look.Others)에서 읽는다.
	local projectile = if type(wcfg) == "table" and type(wcfg.Projectile) == "table" then wcfg.Projectile else nil
	if projectile ~= nil then
		local gravity = if isFinite(projectile.Gravity) then projectile.Gravity else 0
		local ammo = readPath(env.Config, { "Projectile", "Look", "Others", id, "Ammo" })
		return {
			Id = id,
			Source = "Infantry",
			Family = info.Family,
			Rule = rule,
			Ammo = if type(ammo) == "string" then ammo else info.Class,
			Gravity = gravity,
			GravityField = "Config.Weapons." .. id .. ".Projectile.Gravity",
			Effective = BallisticRules.gravityFor(env.Cfg, info, gravity),
			Delivery = "Projectile",
			Aim = "Camera",
			PitchMin = nil,
			PitchMax = nil,
			TurnRate = nil,
			Targeted = false,
			HighArc = nil,
			StraightRange = nil,
			Speed = projectile.Speed,
			Range = wcfg.Range,
		}
	end
	return {
		Id = id,
		Source = "Infantry",
		Family = info.Family,
		Rule = rule,
		Ammo = info.Class,
		Gravity = 0, -- 휴대 총기는 즉시 명중(hitscan)이라 낙하가 없다(Logic/Ballistics: 서버가 조준선을 쏴 명중을 정한다)
		GravityField = "(즉시 명중 — 중력 필드 없음)",
		Effective = 0,
		Delivery = "Hitscan",
		Aim = "Hitscan",
		PitchMin = nil,
		PitchMax = nil,
		TurnRate = nil,
		Targeted = false,
		HighArc = nil,
		StraightRange = nil,
		Speed = nil,
		Range = if type(wcfg) == "table" then wcfg.Range else nil,
	}
end

local function otherRow(env: Env, id: string, entry: any): Row
	local info = { Family = entry.Family }
	local rule = BallisticRules.ruleOf(env.Cfg, info)
	local gravity = readPath(env.Config, entry.Gravity)
	local weapon = if type(entry.Gravity) == "table"
		then readPath(env.Config, { entry.Gravity[1], entry.Gravity[2] })
		else nil
	return {
		Id = id,
		Source = "Other",
		Family = entry.Family,
		Rule = rule,
		Ammo = entry.Ammo,
		Gravity = if isFinite(gravity) then gravity else 0,
		GravityField = "Config." .. table.concat(entry.Gravity, "."),
		Effective = BallisticRules.shotGravity(rule, if isFinite(gravity) then gravity else 0),
		Delivery = "Projectile",
		Aim = "Auto",
		PitchMin = nil,
		PitchMax = nil,
		TurnRate = nil,
		Targeted = false,
		HighArc = nil,
		StraightRange = nil,
		Speed = if type(weapon) == "table" then weapon.Speed else nil,
		Range = if type(weapon) == "table" then weapon.MaxRange else nil,
	}
end

-- 모든 발사체의 행. env = { Cfg = Config.Ballistics, Config = 집계 Config(Others 의 중력 경로용),
--   Vehicle = { List, MountList?, Info }, VehicleConfig = Config.VehicleWeapons, Infantry = { List, Info }, InfantryConfig = Config.Weapons }
-- 순서: 차량 무기(List → MountList) → 휴대 총기 → 그 밖의 투사체(ID 이름순). 같은 ID 는 한 번만.
function BallisticRules.rows(env: Env): { Row }
	local rows: { Row } = {}
	local seen: { [string]: boolean } = {}
	local vehicle = env.Vehicle
	for _, listName in { "List", "MountList" } do
		for _, id in vehicle[listName] or {} do
			if not seen[id] then
				seen[id] = true
				table.insert(rows, vehicleRow(env, id))
			end
		end
	end
	for _, id in env.Infantry.List do
		if not seen[id] then
			seen[id] = true
			table.insert(rows, infantryRow(env, id))
		end
	end
	local others: { string } = {}
	for id in env.Cfg.Others or {} do
		table.insert(others, id)
	end
	table.sort(others)
	for _, id in others do
		if not seen[id] then
			seen[id] = true
			table.insert(rows, otherRow(env, id, env.Cfg.Others[id]))
		end
	end
	return rows
end

-- 군(Families)이 정해졌는데 속한 무기가 하나도 없는 군 이름(이름순). 지금은 모든 군에 무기가 있다(보병 로켓은 D-398 에서 휴대용 로켓 발사기가 생겼다) — 새 군만 만들고 무기를 안 더하면 여기에 나온다.
function BallisticRules.emptyFamilies(env: Env, rows: { Row }): { string }
	local used: { [string]: boolean } = {}
	for _, row in rows do
		if row.Family ~= nil then
			used[row.Family] = true
		end
	end
	local empty: { string } = {}
	for family in env.Cfg.Families do
		if not used[family] then
			table.insert(empty, family)
		end
	end
	table.sort(empty)
	return empty
end

return BallisticRules
