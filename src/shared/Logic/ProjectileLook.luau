--!strict
-- [순수] 탄 종류별 모양 계획(D-382). Roblox 를 쓰지 않는다(Lune 시험 가능). require 없음: 모양 수치(Config.Projectile.Look)와 무기 정보는 인자로 받는다.
--
-- 이 모듈은 "어떤 기본 파트를 어디에 어떤 크기·색으로 붙일지"만 계산한다. 파트를 만들고 풀(pool)에 두는 것은 client/Ui/ProjectileFx 몫이다.
-- 좌표 규약: 탄의 중심이 원점, 앞(날아가는 방향)이 -Z. 크기·위치는 studs, 각도는 도(degree).
-- 기본 파트만 쓴다(원통 Cylinder · 원뿔 대신 쐐기 Wedge 네 장 · 얇은 판 Block). 명세에 없는 모양은 지어내지 않는다.
--
-- 파트 한 줄(PartSpec)
--   Name      "Body" · "Nose1".."Nose4" · "Fin1".. · "Flame" · "Glow" · "Tail" · "Tracer"
--   Shape     "Cylinder"(축이 파트의 X 방향이라 Yaw 90 으로 Z 축에 맞춘다) | "Block" | "Wedge"
--   Size      파트 자신의 좌표계 크기 { x, y, z }
--   Offset    탄 중심 기준 위치 { x, y, z }
--   Rot       Roblox CFrame.Angles(rx, ry, rz) 에 넣는 각도(도)
--   Color     { r, g, b } (0~255)
--   Material  "SmoothPlastic" | "Neon"
--   Transparency 0~1
--
-- 쐐기 방향 가정: 기본 쐐기는 뒤(+Z)가 수직면이고 경사가 앞(-Z)으로 내려간다(꼭짓점 모서리가 앞쪽 아래). 쐐기 네 장(위·아래·좌·우)이 코를 이룬다.

local ProjectileLook = {}

export type PartSpec = {
	Name: string,
	Shape: string,
	Size: { number },
	Offset: { number },
	Rot: { number },
	Color: { number },
	Material: string,
	Transparency: number,
}

export type SmokeSpec = {
	Seconds: number, -- 연기 흔적이 사라지는 데 걸리는 시간
	AnchorZ: number, -- 꼬리 연기가 시작되는 z(탄 중심 기준, 불꽃 안쪽)
	Width: number, -- 연기 줄의 처음 폭(studs)
	EndWidthScale: number, -- 끝에서의 폭 배율
	Color: { number },
	StartTransparency: number,
	Particle: { Rate: number, Size: number, Lifetime: number, Transparency: number },
}

export type Plan = {
	Ammo: string,
	Kind: string,
	Diameter: number, -- 몸통 지름(studs)
	Length: number, -- 전체 길이(앞 끝 ~ 뒤 끝, 불꽃 제외)
	Parts: { PartSpec },
	Smoke: SmokeSpec?, -- 미사일·로켓의 연기 꼬리(없으면 연기 없음)
}

local ZERO_ROT = { 0, 0, 0 }
local CYLINDER_ROT = { 0, 90, 0 } -- 원통 축(X)을 탄 진행 축(Z)에 맞춘다

local function cylinder(
	name: string,
	length: number,
	diameter: number,
	z: number,
	color: { number },
	material: string,
	transparency: number
): PartSpec
	return {
		Name = name,
		Shape = "Cylinder",
		Size = { length, diameter, diameter },
		Offset = { 0, 0, z },
		Rot = CYLINDER_ROT,
		Color = color,
		Material = material,
		Transparency = transparency,
	}
end

-- 쐐기 네 장으로 만든 코(뾰족한 앞부분). zBase = 코 뒷면의 z, 코는 zBase 에서 앞(-Z)으로 length 만큼 뻗는다.
local function nose(length: number, diameter: number, zBase: number, color: { number }): { PartSpec }
	local half = diameter / 2
	local quarter = diameter / 4
	local zCenter = zBase - length / 2
	-- { 굴림(도), 오프셋 x, 오프셋 y }: 굴림 0 = 위쪽 절반, 180 = 아래쪽 절반, 90 = -X 쪽 절반, 270 = +X 쪽 절반
	local sides = {
		{ 0, 0, quarter },
		{ 180, 0, -quarter },
		{ 90, -quarter, 0 },
		{ 270, quarter, 0 },
	}
	local parts = {}
	for index, side in sides do
		table.insert(parts, {
			Name = "Nose" .. index,
			Shape = "Wedge",
			Size = { diameter, half, length },
			Offset = { side[2], side[3], zCenter },
			Rot = { 0, 0, side[1] },
			Color = color,
			Material = "SmoothPlastic",
			Transparency = 0,
		})
	end
	return parts
end

-- 십자 날개: 얇은 판 두 장(가로·세로)이 십자를 이루어 날개 네 장으로 보인다. span = 십자 전체 폭, chord = 앞뒤 길이.
local function fins(span: number, chord: number, thick: number, z: number, color: { number }): { PartSpec }
	return {
		{
			Name = "Fin1",
			Shape = "Block",
			Size = { span, thick, chord },
			Offset = { 0, 0, z },
			Rot = ZERO_ROT,
			Color = color,
			Material = "SmoothPlastic",
			Transparency = 0,
		},
		{
			Name = "Fin2",
			Shape = "Block",
			Size = { thick, span, chord },
			Offset = { 0, 0, z },
			Rot = ZERO_ROT,
			Color = color,
			Material = "SmoothPlastic",
			Transparency = 0,
		},
	}
end

local function append(target: { PartSpec }, extra: { PartSpec })
	for _, part in extra do
		table.insert(target, part)
	end
end

-- 몸통 지름: 구경(mm) x StudsPerMm, 화면에서 보이도록 MinDiameter 이상. 전체 길이가 MinLength 보다 짧으면 지름을 키운다.
local function diameterFor(look: any, caliberMm: number, totalRatio: number): number
	local diameter = math.max(caliberMm * look.StudsPerMm, look.MinDiameter)
	if totalRatio > 0 then
		diameter = math.max(diameter, look.MinLength / totalRatio)
	end
	return diameter
end

local builders: { [string]: (look: any, def: any, caliberMm: number) -> Plan }

builders = {
	-- 예광탄: 가늘고 긴 줄 하나(Neon). 구경과 무관하게 정의의 길이·굵기를 쓴다(MinDiameter·MinLength 는 적용하지 않는다: 정의가 이미 보이는 크기다).
	Tracer = function(_look: any, def: any, _caliberMm: number): Plan
		local parts = {
			cylinder("Tracer", def.Length, def.Diameter, 0, def.Color, "Neon", def.Transparency or 0),
		}
		return { Ammo = "", Kind = "Tracer", Diameter = def.Diameter, Length = def.Length, Parts = parts }
	end,

	-- 포탄: 짙은 회색 원통 + 쐐기 코, 꼬리에 약한 주황 빛. 크기는 구경에 비례한다.
	Shell = function(look: any, def: any, caliberMm: number): Plan
		local ratio = def.LengthRatio + def.NoseRatio
		local d = diameterFor(look, caliberMm, ratio)
		local bodyLength = d * def.LengthRatio
		local noseLength = d * def.NoseRatio
		local total = bodyLength + noseLength
		-- 몸통은 z = +total/2 - bodyLength/2 (뒤쪽), 코는 몸통 앞
		local back = total / 2
		local bodyZ = back - bodyLength / 2
		local parts: { PartSpec } = {
			cylinder("Body", bodyLength, d, bodyZ, def.BodyColor, "SmoothPlastic", 0),
		}
		append(parts, nose(noseLength, d, back - bodyLength, def.NoseColor))
		local glowD = d * def.Glow.DiameterRatio
		table.insert(
			parts,
			cylinder(
				"Glow",
				d * def.Glow.LengthRatio,
				glowD,
				back + d * def.Glow.LengthRatio / 2,
				def.Glow.Color,
				"Neon",
				def.Glow.Transparency
			)
		)
		return { Ammo = "", Kind = "Shell", Diameter = d, Length = total, Parts = parts }
	end,

	-- 미사일·로켓: 원통 몸체 + 쐐기 코 + 십자 날개 + 꼬리 불꽃. 정의의 값만 다르다(유도 미사일은 흰색·큰 날개, 로켓은 올리브색·작은 날개).
	Missile = function(look: any, def: any, caliberMm: number): Plan
		local ratio = def.LengthRatio + def.NoseRatio
		local d = diameterFor(look, caliberMm, ratio)
		local bodyLength = d * def.LengthRatio
		local noseLength = d * def.NoseRatio
		local total = bodyLength + noseLength
		local back = total / 2
		local parts: { PartSpec } = {
			cylinder("Body", bodyLength, d, back - bodyLength / 2, def.BodyColor, "SmoothPlastic", 0),
		}
		append(parts, nose(noseLength, d, back - bodyLength, def.NoseColor))
		local chord = d * def.FinChordRatio
		append(
			parts,
			fins(d * def.FinSpanRatio, chord, math.max(d * def.FinThickRatio, 0.03), back - chord / 2, def.FinColor)
		)
		local flameLength = d * def.Flame.LengthRatio
		table.insert(
			parts,
			cylinder(
				"Flame",
				flameLength,
				d * def.Flame.DiameterRatio,
				back + flameLength / 2,
				def.Flame.Color,
				"Neon",
				def.Flame.Transparency
			)
		)
		local smoke: SmokeSpec? = nil
		local sm = def.Smoke
		if sm ~= nil then
			smoke = {
				Seconds = sm.Seconds,
				AnchorZ = back + flameLength * 0.6,
				Width = d * sm.WidthRatio,
				EndWidthScale = sm.EndWidthRatio / sm.WidthRatio,
				Color = sm.Color,
				StartTransparency = sm.StartTransparency,
				Particle = {
					Rate = sm.Particle.Rate,
					Size = d * sm.Particle.SizeRatio,
					Lifetime = sm.Particle.Lifetime,
					Transparency = sm.Particle.Transparency,
				},
			}
		end
		return { Ammo = "", Kind = "Missile", Diameter = d, Length = total, Parts = parts, Smoke = smoke }
	end,

	-- 폭탄: 올리브·짙은 녹색 통 + 짧은 쐐기 코 + 가는 꼬리통 + 십자 꼬리 날개
	Bomb = function(look: any, def: any, caliberMm: number): Plan
		local tailLength = def.TailLengthRatio
		local ratio = def.LengthRatio + def.NoseRatio + tailLength
		local d = diameterFor(look, caliberMm, ratio)
		local bodyLength = d * def.LengthRatio
		local noseLength = d * def.NoseRatio
		local tailLen = d * tailLength
		local total = bodyLength + noseLength + tailLen
		local back = total / 2
		local bodyBackZ = back - tailLen -- 몸통 뒤 끝
		local parts: { PartSpec } = {
			cylinder("Body", bodyLength, d, bodyBackZ - bodyLength / 2, def.BodyColor, "SmoothPlastic", 0),
		}
		append(parts, nose(noseLength, d, bodyBackZ - bodyLength, def.NoseColor))
		table.insert(
			parts,
			cylinder("Tail", tailLen, d * def.TailDiameterRatio, back - tailLen / 2, def.BodyColor, "SmoothPlastic", 0)
		)
		local chord = d * def.FinChordRatio
		append(
			parts,
			fins(d * def.FinSpanRatio, chord, math.max(d * def.FinThickRatio, 0.03), back - chord / 2, def.FinColor)
		)
		return { Ammo = "", Kind = "Bomb", Diameter = d, Length = total, Parts = parts }
	end,
}

-- 쓸 수 있는 모양 종류(Config.Projectile.Look.Ammo[이름].Kind 값)
function ProjectileLook.kinds(): { string }
	local list = {}
	for kind in builders do
		table.insert(list, kind)
	end
	table.sort(list)
	return list
end

-- 탄 종류 이름 → 모양 계획. 모르는 종류거나 정의가 없으면 nil.
function ProjectileLook.plan(look: any, ammo: string, caliberMm: number?): Plan?
	local def = look.Ammo[ammo]
	if def == nil then
		return nil
	end
	local builder = builders[def.Kind]
	if builder == nil then
		return nil
	end
	local plan = builder(look, def, caliberMm or 0)
	plan.Ammo = ammo
	return plan
end

-- 무기 하나의 탄 종류: 장비 데이터(Data/VehicleWeapons.Info[무기]) 의 Ammo. 없으면 nil.
function ProjectileLook.ammoOf(info: any): string?
	if type(info) ~= "table" then
		return nil
	end
	local ammo = info.Ammo
	if type(ammo) == "string" then
		return ammo
	end
	return nil
end

-- 무기 → 모양 계획(Info 의 Ammo + Config.VehicleWeapons[무기].Caliber). 연결이 없으면 nil.
function ProjectileLook.forWeapon(look: any, info: any, weaponCfg: any): Plan?
	local ammo = ProjectileLook.ammoOf(info)
	if ammo == nil then
		return nil
	end
	local caliber: number? = nil
	if type(weaponCfg) == "table" and type(weaponCfg.Caliber) == "number" then
		caliber = weaponCfg.Caliber
	end
	return ProjectileLook.plan(look, ammo, caliber)
end

-- 무기 ID 하나 → 모양 계획. 차량 무기는 Data/VehicleWeapons.Info(infoTable)+Config.VehicleWeapons(weaponTable)에서,
-- 차량 무기가 아닌 투사체(방공포탄 등)는 look.Others[ID] = { Ammo, Caliber } 에서 찾는다. 어느 쪽에도 없으면 nil.
-- 장비별로 확장된 무기 ID(<기본 ID>_<그룹>_<단계>, 예: VWpn_TankCannon_T1_Tank_1)에서 기본 ID(VWpn_TankCannon_T1)를 돌려준다. 확장이 아니면 그대로.
function ProjectileLook.baseWeaponId(weaponId: string): string
	local base = weaponId:match("^(.-)_%a+_%d+$")
	if base ~= nil and base:match("^VWpn_") ~= nil then
		return base
	end
	return weaponId
end

function ProjectileLook.forId(look: any, weaponId: string, infoTable: any, weaponTable: any): Plan?
	local info = if type(infoTable) == "table" then infoTable[weaponId] else nil
	local weaponCfg = if type(weaponTable) == "table" then weaponTable[weaponId] else nil
	if info == nil and type(infoTable) == "table" then
		-- 확장 표에 없으면 기본 ID 의 정보·구경을 쓴다(D-387: 확장 ID 가 회색 상자로 되돌아가던 원인의 안전망)
		local base = ProjectileLook.baseWeaponId(weaponId)
		if base ~= weaponId then
			info = infoTable[base]
			if weaponCfg == nil and type(weaponTable) == "table" then
				weaponCfg = weaponTable[base]
			end
		end
	end
	if info ~= nil then
		return ProjectileLook.forWeapon(look, info, weaponCfg)
	end
	local others = look.Others
	local other = if type(others) == "table" then others[weaponId] else nil
	if type(other) == "table" and type(other.Ammo) == "string" then
		return ProjectileLook.plan(look, other.Ammo, other.Caliber)
	end
	return nil
end

return ProjectileLook
