--!strict
-- [순수] 괴수 근접 공격이 맞히는 기지 구조물 선택과 구조물 피해량(8단계 base-logic). 계약: docs/stages/stage-8.md §3.3, 결정 D-204.
-- 사양: "근접 공격을 하고, 지나가는 건물을 파괴한다"(기지 구조물의 HP 만 이번 단계, 조각 파괴는 9단계). 서버 BaseService 가 5a MonsterService.Attacked(공격 원점·수평 방향·사거리·각도·수직 도달)를 받아 이 모듈로 맞은 구조물을 고른다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 좌표는 { x, y, z } 순수 테이블·월드 studs. cfg = Config.Base.Melee. 설정 오류(비유한)는 error, 외부 값이 이상하면 그 상자를 건너뛴다.
--
-- ■ Box(구조물 상자) = { Id, X, Z (중심 수평), Yaw (도, 3a 규약 = CFrame.Angles(0, rad(Yaw), 0)), W (로컬 X 길이), D (로컬 Z 길이), MinY, MaxY (월드 높이 구간), Alive: boolean? (false 면 후보 아님, nil 은 true) }.
--   Yaw 규약: 로컬 X 축의 월드 방향 = (cos θ, -sin θ)(x, z), 로컬 Z 축 = (sin θ, cos θ), θ = rad(Yaw). 월드 벡터 (dx, dz) 의 로컬 좌표 = (dx·cos θ - dz·sin θ, dx·sin θ + dz·cos θ). (3a BaseLayout·Roblox 와 같다: Yaw 0 = 북(-Z) 을 본다.)
-- ■ boxOf(structure, groundY) → Box: 3a BaseLayout.Structure({ Id, Center = {x, z}, Yaw, Size = { w, d, h } })와 지면 높이로 만든다. X = Center.x, Z = Center.z, W = Size.w, D = Size.d, MinY = groundY, MaxY = groundY + Size.h(3b MapBuildPlan 의 중심 y = 자리 지면 + h/2 와 같다). groundY = 구조물이 선 **자리의 지면 월드 Y**(D-377 2단계: 기지는 고지대 평탄지라 GroundY 가 아니라 MapService.getGroundYAt(Center) 다). Alive = nil.
-- ■ Attack = { Origin: Vec3, Direction: Vec3 (수평 단위벡터 — MonsterService.Attacked 의 direction), Range: number, AngleDegrees: number (부채꼴 전체 각도), VerticalReach: number }.
-- ■ select(cfg, attack, boxes) → { Hit }, Hit = { Id, Distance }. 규칙(모두 만족해야 맞는다):
--     ① Alive ~= false 이고 상자 값이 모두 유한. ② 수직: Origin.y 가 [MinY, MaxY] 안이면 0, 밖이면 가까운 면까지의 높이 차 — 이 값이 VerticalReach 이하(경계 포함).
--     ③ 수평 거리: Origin 의 수평 위치에서 회전된 직사각형(W × D)까지 최단 거리 dist(안이면 0). dist <= Range + cfg.RangePadding(경계 포함).
--     ④ 부채꼴: 다음 중 하나면 부채꼴 안이다(느슨한 근사 — 큰 구조물(활주로 1200 길이)을 비스듬히·나란히 쳐도 앞에 있으면 맞는다):
--         (a) 원점이 직사각형 안(dist = 0), (b) 최근접점이 방향 ±AngleDegrees/2 안, (c) 방향 중심선·±AngleDegrees/2 두 경계선 광선 중 하나가 직사각형과 Range + cfg.RangePadding 안에서 만난다,
--         (d) 직사각형 모서리 중 하나가 Range + RangePadding 안이고 방향 ±AngleDegrees/2 안. (각도 비교는 경계 포함, 수평 방향이 0 벡터면 (b)(d) 는 거짓.)
--     결과 정렬: Distance(= dist) 오름차순, 같으면 Id 오름차순. 앞에서 cfg.MaxStructuresPerAttack 개만(0 이하면 빈 목록). 같은 Id 는 한 번만.
-- ■ damageFor(cfg, attackDamage) → number: 구조물 피해 = attackDamage × cfg.DamageMultiplier. attackDamage 가 유한한 양수가 아니면 0. (Debug.Base.StructureDamageMultiplier 는 BaseService.damageStructure 가 모든 호출자에게 한 번만 곱한다 — 여기서 곱하지 않는다.)

local StructureMelee = {}

export type Vec3 = { x: number, y: number, z: number }
export type Box = {
	Id: string,
	X: number,
	Z: number,
	Yaw: number,
	W: number,
	D: number,
	MinY: number,
	MaxY: number,
	Alive: boolean?,
}
export type Attack = { Origin: Vec3, Direction: Vec3, Range: number, AngleDegrees: number, VerticalReach: number }
export type Hit = { Id: string, Distance: number }
export type StructureInput = {
	Id: string,
	Center: { x: number, z: number },
	Yaw: number,
	Size: { w: number, d: number, h: number },
}

-- 부동소수 비교 여유(경계가 계산 오차로 한 끗 차이로 뒤집히지 않게 하는 수치 안정용 상수, 게임플레이 수치 아님)
local EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("StructureMelee: cfg." .. key .. " 는 유한한 수여야 한다")
	end
	return value
end

function StructureMelee.boxOf(structure: StructureInput, groundY: number): Box
	return {
		Id = structure.Id,
		X = structure.Center.x,
		Z = structure.Center.z,
		Yaw = structure.Yaw,
		W = structure.Size.w,
		D = structure.Size.d,
		MinY = groundY,
		MaxY = groundY + structure.Size.h,
		Alive = nil,
	}
end

local function boxUsable(box: any): boolean
	return type(box) == "table"
		and type(box.Id) == "string"
		and box.Alive ~= false
		and isFinite(box.X)
		and isFinite(box.Z)
		and isFinite(box.Yaw)
		and isFinite(box.W)
		and isFinite(box.D)
		and box.W >= 0
		and box.D >= 0
		and isFinite(box.MinY)
		and isFinite(box.MaxY)
		and box.MinY <= box.MaxY
end

-- 각도 비교(경계 포함): v 와 방향 d(단위) 사이 각이 half(라디안) 이하인가
local function withinAngle(vx: number, vz: number, dx: number, dz: number, cosHalf: number): boolean
	local length = math.sqrt(vx * vx + vz * vz)
	if length < EPSILON then
		return false
	end
	return (vx * dx + vz * dz) / length >= cosHalf - EPSILON
end

-- 선분(o → o + dir × length)이 축 정렬 직사각형 [-hw, hw] × [-hd, hd] 와 만나는가(경계 포함, slab 방식)
local function segmentHitsRect(
	ox: number,
	oz: number,
	dx: number,
	dz: number,
	length: number,
	hw: number,
	hd: number
): boolean
	local tMin, tMax = 0, length
	local axes = { { ox, dx, hw }, { oz, dz, hd } }
	for _, axis in axes do
		local origin, dir, half = axis[1], axis[2], axis[3]
		if math.abs(dir) < EPSILON then
			if math.abs(origin) > half + EPSILON then
				return false
			end
		else
			local t1 = (-half - origin) / dir
			local t2 = (half - origin) / dir
			if t1 > t2 then
				t1, t2 = t2, t1
			end
			tMin = math.max(tMin, t1)
			tMax = math.min(tMax, t2)
			if tMin > tMax + EPSILON then
				return false
			end
		end
	end
	return tMin <= tMax + EPSILON
end

function StructureMelee.select(cfg: any, attack: Attack, boxes: { Box }): { Hit }
	local padding = numberOf(cfg, "RangePadding")
	local cap = numberOf(cfg, "MaxStructuresPerAttack")
	if cap < 1 then
		return {}
	end
	local origin, direction = attack.Origin, attack.Direction
	if
		type(origin) ~= "table"
		or type(direction) ~= "table"
		or not isFinite(origin.x)
		or not isFinite(origin.y)
		or not isFinite(origin.z)
		or not isFinite(direction.x)
		or not isFinite(direction.z)
		or not isFinite(attack.Range)
		or not isFinite(attack.AngleDegrees)
		or not isFinite(attack.VerticalReach)
	then
		return {}
	end
	local reach = attack.Range + padding
	local half = math.rad(math.clamp(attack.AngleDegrees, 0, 360) / 2)
	local cosHalf = math.cos(half)
	-- 수평 방향 단위벡터(0 벡터면 hasDir = false)
	local dirLength = math.sqrt(direction.x * direction.x + direction.z * direction.z)
	local hasDir = dirLength >= EPSILON
	local dirX = if hasDir then direction.x / dirLength else 0
	local dirZ = if hasDir then direction.z / dirLength else 0

	local hits: { Hit } = {}
	for _, box in boxes do
		if not boxUsable(box) then
			continue
		end
		-- ② 수직
		local verticalGap = 0
		if origin.y < box.MinY then
			verticalGap = box.MinY - origin.y
		elseif origin.y > box.MaxY then
			verticalGap = origin.y - box.MaxY
		end
		if verticalGap > attack.VerticalReach then
			continue
		end
		-- 상자 로컬 좌표(회전은 거리·각도를 보존한다)
		local theta = math.rad(box.Yaw)
		local cosT, sinT = math.cos(theta), math.sin(theta)
		local relX, relZ = origin.x - box.X, origin.z - box.Z
		local ox = relX * cosT - relZ * sinT
		local oz = relX * sinT + relZ * cosT
		local ldx = dirX * cosT - dirZ * sinT
		local ldz = dirX * sinT + dirZ * cosT
		local hw, hd = box.W / 2, box.D / 2
		-- ③ 수평 거리
		local gapX = math.max(math.abs(ox) - hw, 0)
		local gapZ = math.max(math.abs(oz) - hd, 0)
		local dist = math.sqrt(gapX * gapX + gapZ * gapZ)
		if dist > reach then
			continue
		end
		-- ④ 부채꼴 (a)~(d)
		local inside = dist == 0
		if not inside and hasDir then
			-- (b) 최근접점이 부채꼴 안
			local nearX = math.clamp(ox, -hw, hw)
			local nearZ = math.clamp(oz, -hd, hd)
			inside = withinAngle(nearX - ox, nearZ - oz, ldx, ldz, cosHalf)
			-- (c) 중심선·두 경계선 광선이 사거리 안에서 직사각형과 만난다
			if not inside then
				local angles = { 0, half, -half }
				for _, angle in angles do
					local cosA, sinA = math.cos(angle), math.sin(angle)
					local rx = ldx * cosA - ldz * sinA
					local rz = ldx * sinA + ldz * cosA
					if segmentHitsRect(ox, oz, rx, rz, reach, hw, hd) then
						inside = true
						break
					end
				end
			end
			-- (d) 모서리가 사거리 안이고 부채꼴 안
			if not inside then
				for _, sx in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local cx, cz = sx * hw - ox, sz * hd - oz
						if cx * cx + cz * cz <= reach * reach + EPSILON and withinAngle(cx, cz, ldx, ldz, cosHalf) then
							inside = true
						end
					end
				end
			end
		end
		if inside then
			table.insert(hits, { Id = box.Id, Distance = dist })
		end
	end

	table.sort(hits, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Id < b.Id
	end)
	local result: { Hit } = {}
	local seen: { [string]: boolean } = {}
	for _, hit in hits do
		if seen[hit.Id] then
			continue
		end
		seen[hit.Id] = true
		table.insert(result, hit)
		if #result >= cap then
			break
		end
	end
	return result
end

function StructureMelee.damageFor(cfg: any, attackDamage: number): number
	local multiplier = numberOf(cfg, "DamageMultiplier")
	if not isFinite(attackDamage) or attackDamage <= 0 then
		return 0
	end
	return attackDamage * multiplier
end

return StructureMelee
