--!strict
-- [순수] 다리 상판 높이 조회(D-377 2단계 높이 지형). 이 모듈은 어떤 모듈도 require 하지 않는다(Lune 시험 가능).
-- 왜 필요한가: 높이 격자(MapHeight)는 육지 윗면만 담고 물 칸은 0 으로 저장한다. 큰 강·수로를 건너는 다리 상판은 수면 + 함선 높이 + 여유(약 GroundY + 127)에 있는데,
-- 그 아래 격자 높이는 0 이다. "지면 위 높이"를 격자로만 재면 다리 위의 정상 주행 차량이 하늘에 뜬 것으로 읽힌다(VehicleCheck 의 Height 위반 → 강제 하차).
-- 그래서 (x, z) 아래의 "받침 높이" = max(격자 지면, 다리 상판)로 잰다. 육지 도로는 지형이 도로 단면에 맞춰 깎이고 쌓이므로(MapHeight.carveRoads) 격자가 이미 도로 높이를 담는다 → 다리만 따로 본다.
--
-- 입력: roads = Plan.Roads 의 { Bridges = { { Id, Width, … } }, Profiles = { [다리 Id] = { { x, z, y(GroundY 기준) } … } } }(없으면 다리 없음),
--       groundY = Plan.GroundY(단면 y 에 더해 월드 높이로), margin = 다리 폭 절반 바깥으로 상판으로 보는 여유(studs, 0 이상).
-- 상판 = 단면 정점을 이은 꺾은선. (x, z) 에서 가장 가까운 점까지의 수평 거리가 폭 / 2 + margin 이하면 그 점의 상판 높이(정점 사이 선형 보간).
-- 여러 조각이 걸치면 가장 높은 값. 단면이 없거나 정점이 2 개 미만인 다리는 건너뛴다(단면이 없던 옛 평지 계획의 다리는 GroundY 에 있어 격자와 같다).

local BridgeDeck = {}

export type Piece = {
	Ax: number,
	Az: number,
	Ay: number, -- 월드 높이
	Bx: number,
	Bz: number,
	By: number,
	Reach: number, -- 폭 / 2 + margin
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number, -- Reach 를 더한 경계 상자(빠른 제외용)
}

export type Index = { Pieces: { Piece } }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 계획의 다리 상판 조각 색인을 만든다. 입력을 바꾸지 않는다. 설정 오류(groundY·margin)는 error.
function BridgeDeck.build(roads: any?, groundY: number, margin: number): Index
	if not isFinite(groundY) then
		error("BridgeDeck.build: groundY 는 유한한 숫자여야 한다", 2)
	end
	if not isFinite(margin) or margin < 0 then
		error("BridgeDeck.build: margin 은 0 이상의 유한한 숫자여야 한다", 2)
	end
	local pieces: { Piece } = {}
	local bridges = if type(roads) == "table" then roads.Bridges else nil
	local profiles = if type(roads) == "table" then roads.Profiles else nil
	if type(bridges) ~= "table" or type(profiles) ~= "table" then
		return { Pieces = pieces }
	end
	for _, bridge in bridges do
		local profile = profiles[bridge.Id]
		local width = bridge.Width
		if type(profile) == "table" and #profile >= 2 and isFinite(width) then
			local reach = width / 2 + margin
			for k = 2, #profile do
				local a, b = profile[k - 1], profile[k]
				if
					isFinite(a.x)
					and isFinite(a.z)
					and isFinite(a.y)
					and isFinite(b.x)
					and isFinite(b.z)
					and isFinite(b.y)
				then
					table.insert(pieces, {
						Ax = a.x,
						Az = a.z,
						Ay = groundY + a.y,
						Bx = b.x,
						Bz = b.z,
						By = groundY + b.y,
						Reach = reach,
						MinX = math.min(a.x, b.x) - reach,
						MaxX = math.max(a.x, b.x) + reach,
						MinZ = math.min(a.z, b.z) - reach,
						MaxZ = math.max(a.z, b.z) + reach,
					})
				end
			end
		end
	end
	return { Pieces = pieces }
end

-- (x, z) 의 다리 상판 월드 높이. 어느 다리 위(폭 / 2 + margin 안)도 아니면 nil.
function BridgeDeck.heightAt(index: Index, x: number, z: number): number?
	local best: number? = nil
	for _, piece in index.Pieces do
		if x >= piece.MinX and x <= piece.MaxX and z >= piece.MinZ and z <= piece.MaxZ then
			local abx, abz = piece.Bx - piece.Ax, piece.Bz - piece.Az
			local length2 = abx * abx + abz * abz
			local t = 0
			if length2 > 0 then
				t = math.clamp(((x - piece.Ax) * abx + (z - piece.Az) * abz) / length2, 0, 1)
			end
			local dx, dz = x - (piece.Ax + abx * t), z - (piece.Az + abz * t)
			if dx * dx + dz * dz <= piece.Reach * piece.Reach then
				local y = piece.Ay + (piece.By - piece.Ay) * t
				if best == nil or y > best then
					best = y
				end
			end
		end
	end
	return best
end

return BridgeDeck
