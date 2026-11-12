--!strict
-- [순수] 스폰 위치 계산. 난수는 호출자가 주입한다(u, v ∈ [0, 1)). 계약: docs/stages/stage-1.md §3.5
-- 위치는 Roblox Vector3 가 아니라 { x, y, z } 테이블로 다룬다(연결부에서 변환).
-- 주의: Config.Spawn.Pads 의 좌표는 배열 { x, y, z } 이므로 호출하는 쪽이 { x = p[1], y = p[2], z = p[3] } 로 바꿔서 넘긴다.

local SpawnPlacement = {}

export type Vec3 = { x: number, y: number, z: number }

-- NaN 과 ±무한대를 제외한 숫자인가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- [0, 1] 로 제한한다. NaN 은 0 으로 본다(음수 sqrt 가 NaN 좌표를 만들어 캐릭터를 엉뚱한 곳에 보내는 것을 막는다).
local function unitInterval(value: number): number
	if not (value >= 0) then
		return 0
	end
	if value > 1 then
		return 1
	end
	return value
end

-- 반지름 radius 인 원판 안에서 균일하게 분포하는 오프셋(dx, dz). r = radius * sqrt(u), 각도 = 2π * v.
-- radius <= 0 이면 (0, 0).
-- r 에 sqrt 를 쓰는 이유: 반경을 u 에 비례시키면 중심에 몰린다. 원판 넓이는 r² 에 비례하므로 r² 이 u 에 비례해야 균일하다.
-- 안전한 기본값: radius 가 숫자가 아니거나 유한하지 않으면 중심, u 는 [0, 1] 로 제한(NaN → 중심), v 가 NaN/무한대면 0 으로 본다.
function SpawnPlacement.scatter(radius: number, u: number, v: number): (number, number)
	if not isFinite(radius) or radius <= 0 then
		return 0, 0
	end
	local distance = radius * math.sqrt(unitInterval(u))
	local angle = if isFinite(v) then 2 * math.pi * v else 0
	return distance * math.cos(angle), distance * math.sin(angle)
end

-- 숫자 인자 검사. 틀린 값은 호출하는 쪽(서비스/Config)의 버그이므로 어디가 틀렸는지 알려 주며 오류를 낸다.
local function requireFinite(value: any, label: string)
	if not isFinite(value) then
		error(
			string.format(
				"SpawnPlacement.padSpawnPosition: %s 는 유한한 숫자여야 한다(받은 값: %s)",
				label,
				tostring(value)
			),
			3
		)
	end
end

-- 패드 위 스폰 위치. y = padCenter.y + padHeight / 2 + heightOffset, x/z = 패드 중심 + scatter(radius, u, v)
function SpawnPlacement.padSpawnPosition(
	padCenter: Vec3,
	padHeight: number,
	heightOffset: number,
	radius: number,
	u: number,
	v: number
): Vec3
	if type(padCenter) ~= "table" then
		error(
			"SpawnPlacement.padSpawnPosition: padCenter 는 { x, y, z } 테이블이어야 한다(Config.Spawn.Pads 배열은 변환 필요)",
			2
		)
	end
	requireFinite(padCenter.x, "padCenter.x")
	requireFinite(padCenter.y, "padCenter.y")
	requireFinite(padCenter.z, "padCenter.z")
	requireFinite(padHeight, "padHeight")
	requireFinite(heightOffset, "heightOffset")

	local offsetX, offsetZ = SpawnPlacement.scatter(radius, u, v)
	return {
		x = padCenter.x + offsetX,
		-- 패드 윗면(중심 + 높이/2)에서 heightOffset 만큼 위: 바닥에 끼지 않게 약간 위에서 떨어뜨린다.
		y = padCenter.y + padHeight / 2 + heightOffset,
		z = padCenter.z + offsetZ,
	}
end

-- 슬롯은 가운데부터 좌우로 번갈아 채우고, 한 줄이 차면 활주로 바깥쪽에 다음 줄을 놓는다.
function SpawnPlacement.testSpawnPosition(center: Vec3, slot: number, spacing: number, columns: number): Vec3
	local column = (slot - 1) % columns
	local row = math.floor((slot - 1) / columns)
	local side = if column % 2 == 0 then -1 else 1
	return {
		x = center.x + math.ceil(column / 2) * side * spacing,
		y = center.y,
		z = center.z + row * spacing,
	}
end

return SpawnPlacement
