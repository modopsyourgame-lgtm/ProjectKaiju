--!strict
-- [순수] 조각 선택(9a destruct-logic): 폭발 반경·접촉 상자·근접 부채꼴 → 떼어낼 조각 집합, 기지 구조물 HP 비율 → 떼어낼 조각. 계약: docs/stages/stage-9a.md §3.4, 결정 D-221·D-224.
-- 사양: "괴수 접촉과 중화기 피격 시 조각이 떨어져 나간다." 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변, 결정적). 모든 좌표는 **건물 로컬**(BuildingManifest 좌표계). 연결부가 BuildingManifest.toLocal/toLocalDir/toLocalBox 로 바꿔 넘긴다.
-- 조각은 BuildingManifest.index 의 번호. alive 가 nil 이면 모든 조각이 서 있는 것으로 본다(분할 전 건물 점검용 — 상태 객체를 만들지 않고 훑는다). 외부 값이 비유한이면 오류 대신 빈 결과.
--
-- ■ Hit = { Index: number, Distance: number }. 모든 by* 결과 정렬: Distance 오름차순, 같으면 Index 오름차순. 서 있는 조각만. 앞에서 maxPieces 개만(maxPieces 가 1 미만·비정상이면 빈 목록).
-- ■ boxDistance(index, i, point) → number: 로컬 점에서 조각 i 의 상자까지 최단 거리(안이면 0).
-- ■ byBlast(index, alive, center, radius, maxPieces) → { Hit }: 폭발 중심(로컬)에서 boxDistance <= radius(경계 포함)인 조각. radius 가 음수·비유한이면 빈 목록. Distance = boxDistance.
-- ■ byBox(index, alive, box, padding, maxPieces) → { Hit }: 로컬 축 정렬 상자 box { Center, Size }(괴수 몸체 — BuildingManifest.toLocalBox 결과)를 padding 만큼 키운 상자와 조각 상자가 겹치거나 닿으면(경계 포함) 선택. Distance = box.Center 에서 조각 상자까지 boxDistance.
-- ■ byFan(index, alive, attack, cfg, maxPieces) → { Hit }: 괴수 근접 부채꼴. attack = { Origin: Vec3(로컬), Direction: Vec3(로컬, 수평 — y 는 무시하고 정규화, 수평 길이가 0 이면 아래 (a) 만 가능), Range, AngleDegrees(부채꼴 전체 각도), VerticalReach }, cfg = Config.Destruction.Melee.
--     StructureMelee 와 같은 규칙을 조각 상자에 적용한다(모두 만족해야 맞는다): ① 수직: Origin.y 가 [Min.y, Max.y] 안이면 0, 밖이면 가까운 면까지 높이 차 — VerticalReach 이하(경계 포함) ② 수평 거리: Origin 의 XZ 에서 조각 상자(축 정렬 직사각형)까지 최단 거리 dist <= Range + cfg.RangePadding(경계 포함)
--     ③ 부채꼴(느슨한 근사, 하나면 통과): (a) Origin 이 직사각형 안(dist = 0) (b) 최근접점이 방향 ±AngleDegrees/2 안 (c) 직사각형 네 모서리 중 Range + RangePadding 안이며 방향 ±AngleDegrees/2 안인 것이 있음 (d) 상자 중심이 같은 조건.
--     각도 비교는 경계 포함. Distance = dist(수평 최단 거리).
-- ■ forHpRatio(index, alive, hpRatio, impact, deps, maxRemove) → Selection: 기지 구조물용. 남은 조각 부피 비율이 hpRatio 에 가깝게 되도록 떼어낼 조각을 **우선순위 순서로** 고른다.
--     Selection = { Removed: { number }(직접 고른 조각, 고른 순서), Collapsed: { number }(그 결과 지지를 잃어 같이 무너진 조각, 오름차순), RemainingVolume: number(적용 뒤 서 있는 부피), More: boolean(maxRemove 에 걸려 더 떼어내야 함 — 연결부가 다음 틱에 같은 hpRatio 로 다시 부른다) }.
--     impact: Vec3?(로컬 충격 위치). deps = { remove: (index, alive, removed: {number}) -> {number} }(Support.remove 를 주입. **이 함수는 alive 의 복사본에서 시뮬레이션**하고 입력 alive 는 바꾸지 않는다 — 적용은 연결부가 Support.remove 로 한다).
--     알고리즘(시험이 고정): target = clamp(hpRatio, 0, 1) × TotalVolume. hpRatio 가 비유한이면 빈 선택. 우선순위 = impact 가 있으면 boxDistance 오름차순(같으면 Floor 내림차순 → Index 오름차순), 없으면 Floor 내림차순(위층부터) → Index 오름차순.
--     반복: remaining = 서 있는 부피. 다음 후보 p(서 있는 첫 우선순위 조각)에 대해 **remaining - Volume(p) / 2 <= target 이면 멈춘다(가장 가까운 쪽으로 반올림 — 전부 온전한 상태에서 99.9% 로는 아무것도 안 떼고, 0% 이면 전부 뗀다)**.
--     아니면 p 를 deps.remove 로 제거(연쇄 붕괴 포함)하고 remaining 을 줄이며 Removed 에 p, Collapsed 에 붕괴분을 더한다. Removed 개수가 maxRemove 에 닿았는데 아직 멈춤 조건이 아니면 More = true 로 끝낸다.
--     (폭발 피해량·거리 감쇠는 이 모듈이 아니라 연결부가 Projectile.explosionFactor 로 계산해 BaseService.damageStructure 에 넘긴다.)

local PieceSelect = {}

export type Vec3 = { x: number, y: number, z: number }
export type Hit = { Index: number, Distance: number }
export type Attack = { Origin: Vec3, Direction: Vec3, Range: number, AngleDegrees: number, VerticalReach: number }
export type Box = { Center: Vec3, Size: Vec3 }
export type Deps = { remove: (index: any, alive: { [number]: boolean }, removed: { number }) -> { number } }
export type Selection = { Removed: { number }, Collapsed: { number }, RemainingVolume: number, More: boolean }

-- 부동소수 비교 여유(각도 경계가 계산 오차로 한 끗 차이로 뒤집히지 않게 하는 수치 안정용 상수, 게임플레이 수치 아님)
local EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isVec3(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function standing(alive: { [number]: boolean }?, i: number): boolean
	return alive == nil or alive[i] == true
end

-- maxPieces 정규화: 1 미만·비수치면 nil(빈 결과)
local function capOf(maxPieces: any): number?
	if type(maxPieces) ~= "number" or maxPieces ~= maxPieces or maxPieces < 1 then
		return nil
	end
	return math.floor(maxPieces)
end

local function sortHits(hits: { Hit }, cap: number): { Hit }
	table.sort(hits, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Index < b.Index
	end)
	if #hits > cap then
		local trimmed: { Hit } = {}
		for k = 1, cap do
			trimmed[k] = hits[k]
		end
		return trimmed
	end
	return hits
end

local function distanceSquared(index: any, i: number, p: Vec3): number
	local lo, hi = index.Min[i], index.Max[i]
	local dx = math.max(lo.x - p.x, 0, p.x - hi.x)
	local dy = math.max(lo.y - p.y, 0, p.y - hi.y)
	local dz = math.max(lo.z - p.z, 0, p.z - hi.z)
	return dx * dx + dy * dy + dz * dz
end

function PieceSelect.boxDistance(index: any, i: number, point: Vec3): number
	if index.Min[i] == nil or not isVec3(point) then
		return math.huge
	end
	return math.sqrt(distanceSquared(index, i, point))
end

function PieceSelect.byBlast(
	index: any,
	alive: { [number]: boolean }?,
	center: Vec3,
	radius: number,
	maxPieces: number
): { Hit }
	local cap = capOf(maxPieces)
	if cap == nil or not isVec3(center) or not isFinite(radius) or radius < 0 then
		return {}
	end
	local hits: { Hit } = {}
	for i = 1, index.Count do
		if standing(alive, i) then
			local distSq = distanceSquared(index, i, center)
			if distSq <= radius * radius then
				table.insert(hits, { Index = i, Distance = math.sqrt(distSq) })
			end
		end
	end
	return sortHits(hits, cap)
end

function PieceSelect.byBox(
	index: any,
	alive: { [number]: boolean }?,
	box: Box,
	padding: number,
	maxPieces: number
): { Hit }
	local cap = capOf(maxPieces)
	if
		cap == nil
		or type(box) ~= "table"
		or not isVec3(box.Center)
		or not isVec3(box.Size)
		or not isFinite(padding)
	then
		return {}
	end
	local c, s = box.Center, box.Size
	local loX, hiX = c.x - s.x / 2 - padding, c.x + s.x / 2 + padding
	local loY, hiY = c.y - s.y / 2 - padding, c.y + s.y / 2 + padding
	local loZ, hiZ = c.z - s.z / 2 - padding, c.z + s.z / 2 + padding
	local hits: { Hit } = {}
	for i = 1, index.Count do
		if standing(alive, i) then
			local lo, hi = index.Min[i], index.Max[i]
			if lo.x <= hiX and hi.x >= loX and lo.y <= hiY and hi.y >= loY and lo.z <= hiZ and hi.z >= loZ then
				table.insert(hits, { Index = i, Distance = math.sqrt(distanceSquared(index, i, c)) })
			end
		end
	end
	return sortHits(hits, cap)
end

-- 벡터 (vx, vz) 가 방향 (dx, dz)(단위) 에서 half 각(cosHalf = cos(half)) 안인가(경계 포함, 길이 0 이면 거짓)
local function withinAngle(vx: number, vz: number, dx: number, dz: number, cosHalf: number): boolean
	local length = math.sqrt(vx * vx + vz * vz)
	if length < EPSILON then
		return false
	end
	return (vx * dx + vz * dz) / length >= cosHalf - EPSILON
end

function PieceSelect.byFan(
	index: any,
	alive: { [number]: boolean }?,
	attack: Attack,
	cfg: any,
	maxPieces: number
): { Hit }
	local padding = if type(cfg) == "table" then cfg.RangePadding else nil
	if not isFinite(padding) then
		error("Config.Destruction.Melee.RangePadding 는 유한한 수여야 한다")
	end
	local cap = capOf(maxPieces)
	if
		cap == nil
		or type(attack) ~= "table"
		or not isVec3(attack.Origin)
		or not isVec3(attack.Direction)
		or not isFinite(attack.Range)
		or not isFinite(attack.AngleDegrees)
		or not isFinite(attack.VerticalReach)
	then
		return {}
	end
	local origin = attack.Origin
	local reach = attack.Range + padding
	local cosHalf = math.cos(math.rad(math.clamp(attack.AngleDegrees, 0, 360) / 2))
	local dirLength = math.sqrt(attack.Direction.x * attack.Direction.x + attack.Direction.z * attack.Direction.z)
	local hasDir = dirLength >= EPSILON
	local dirX = if hasDir then attack.Direction.x / dirLength else 0
	local dirZ = if hasDir then attack.Direction.z / dirLength else 0

	local hits: { Hit } = {}
	for i = 1, index.Count do
		if not standing(alive, i) then
			continue
		end
		local lo, hi = index.Min[i], index.Max[i]
		-- ① 수직
		local verticalGap = math.max(lo.y - origin.y, 0, origin.y - hi.y)
		if verticalGap > attack.VerticalReach then
			continue
		end
		-- ② 수평 거리
		local gapX = math.max(lo.x - origin.x, 0, origin.x - hi.x)
		local gapZ = math.max(lo.z - origin.z, 0, origin.z - hi.z)
		local dist = math.sqrt(gapX * gapX + gapZ * gapZ)
		if dist > reach then
			continue
		end
		-- ③ 부채꼴 (a)~(d)
		local inside = dist == 0
		if not inside and hasDir then
			-- (b) 최근접점
			local nearX = math.clamp(origin.x, lo.x, hi.x)
			local nearZ = math.clamp(origin.z, lo.z, hi.z)
			inside = withinAngle(nearX - origin.x, nearZ - origin.z, dirX, dirZ, cosHalf)
			-- (c) 모서리 (d) 중심
			if not inside then
				local spots = {
					{ lo.x, lo.z },
					{ lo.x, hi.z },
					{ hi.x, lo.z },
					{ hi.x, hi.z },
					{ (lo.x + hi.x) / 2, (lo.z + hi.z) / 2 },
				}
				for _, spot in spots do
					local vx, vz = spot[1] - origin.x, spot[2] - origin.z
					if vx * vx + vz * vz <= reach * reach + EPSILON and withinAngle(vx, vz, dirX, dirZ, cosHalf) then
						inside = true
						break
					end
				end
			end
		end
		if inside then
			table.insert(hits, { Index = i, Distance = dist })
		end
	end
	return sortHits(hits, cap)
end

function PieceSelect.forHpRatio(
	index: any,
	alive: { [number]: boolean },
	hpRatio: number,
	impact: Vec3?,
	deps: Deps,
	maxRemove: number
): Selection
	local count = index.Count
	local sim: { [number]: boolean } = {}
	local remaining = 0
	for i = 1, count do
		if alive[i] == true then
			sim[i] = true
			remaining += index.Volumes[i]
		else
			sim[i] = false
		end
	end
	local removed: { number } = {}
	local collapsed: { number } = {}
	local more = false
	local limit = if type(maxRemove) == "number" and maxRemove == maxRemove then maxRemove else 0
	if isFinite(hpRatio) then
		local target = math.clamp(hpRatio, 0, 1) * index.TotalVolume
		-- 우선순위: 충격에 가까운 순(없으면 위층부터)
		local order: { number } = {}
		for i = 1, count do
			table.insert(order, i)
		end
		local floors = index.Floors
		local hasImpact = isVec3(impact)
		local distances: { number } = {}
		if hasImpact then
			for i = 1, count do
				distances[i] = distanceSquared(index, i, impact :: Vec3)
			end
		end
		table.sort(order, function(a, b)
			if hasImpact and distances[a] ~= distances[b] then
				return distances[a] < distances[b]
			end
			if floors[a] ~= floors[b] then
				return floors[a] > floors[b]
			end
			return a < b
		end)
		for _, p in order do
			if not sim[p] then
				continue
			end
			if remaining - index.Volumes[p] / 2 <= target then
				break
			end
			if #removed >= limit then
				more = true
				break
			end
			local fell = deps.remove(index, sim, { p })
			table.insert(removed, p)
			remaining -= index.Volumes[p]
			for _, q in fell do
				table.insert(collapsed, q)
				remaining -= index.Volumes[q]
			end
		end
	end
	table.sort(collapsed)
	local total = 0
	for i = 1, count do
		if sim[i] == true then
			total += index.Volumes[i]
		end
	end
	return { Removed = removed, Collapsed = collapsed, RemainingVolume = total, More = more }
end

return PieceSelect
