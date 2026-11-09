--!strict
-- [순수] 군사기지 5곳(3a단계 layout). 계약: docs/stages/stage-3a.md §3.5, 결정 D-062.
--
-- 위치는 사양 좌표(Config.Map.Bases)이고 구조물·패드는 Config.Map.BaseKinds[Kind] 템플릿(기지 로컬 좌표)을 Yaw 로 돌려 월드에 놓는다.
-- 해군기지는 부두(Structure Kind "Pier")를 해안까지 "계산해서" 놓는다: 시작 = 기지 로컬 X = Pier.StartX, 끝 = 해안선 + Pier.Overshoot(바다 쪽).
--   길이 = (기지 중심에서 해안까지 로컬 X 방향 거리 + Overshoot) - StartX. 해안에 닿는다 = 부두 사각형이 육지와 바다를 모두 덮는다.
--   함선 소환 지점(ShipSpawns) = 부두 끝(로컬)에서 ShipSpawnOffsets 만큼 더 나간 바다 위 점들.
-- 공군기지는 활주로(긴 박스, Runway 구조물)를 가진다. 정문 점(Gate) = Footprint 의 GateSide 변 중점에서 GateOutset 만큼 바깥.
-- 기지는 자동으로 옮기지 않는다: 사양 좌표에서 기지가 육지가 아니면 스펙 실패(Config 를 고쳐야 한다). 최대 HP 합계는 Stats 로 보고.
--
-- Yaw 규칙(Roblox CFrame.Angles(0, rad(Yaw), 0) 과 같다): Yaw 0 = 북(-Z)을 본다, 90 = 서(-X), 180 = 남, 270 = 동.
--   구조물·패드·방공 자리의 Yaw = 기지 Yaw(기지 로컬 틀과 같은 방향). 정문 Yaw = 정문이 바깥을 향하는 방향(변 방향 + 기지 Yaw).
--   함선 소환 지점 Yaw = 부두가 뻗은 방향(로컬 +X, 바다 쪽) = 기지 Yaw + 270.
-- 해안 거리: 부두 방향 광선을 따라 Coast.isSea 가 처음 참이 되는 곳을 구간 탐색(물 격자 셀 크기 간격) 뒤 이분법으로 구한다(난수 없음).

local BaseLayout = {}

export type Point = { x: number, z: number }
export type Structure = {
	Id: string, -- 계획 전체에서 유일: "<BaseId>/<구조물 Id>"
	Kind: string, -- Data/MapKinds.StructureKinds 의 키
	Center: Point,
	Yaw: number,
	Size: { w: number, d: number, h: number }, -- 회전 전 로컬 크기(w=로컬 X, d=로컬 Z, h=높이)
	MaxHp: number,
}
export type Pad = { Id: string, Kind: string, Center: Point, Yaw: number, Size: { w: number, d: number } } -- Kind: Soldier | Ground | Air
export type Base = {
	Id: string,
	Kind: string, -- "Ground" | "Air" | "Naval"
	Center: Point,
	Yaw: number,
	Footprint: { w: number, d: number }, -- 기지 영역(로컬)
	Structures: { Structure },
	SpawnPads: { Pad }, -- 군인 스폰(Kind "Soldier")
	SummonPads: { Pad }, -- 차량(Ground)·항공기(Air) 소환
	ShipSpawns: { { Id: string, Center: Point, Yaw: number } }, -- 해군기지만, 아니면 {}
	AntiAirSlots: { { Id: string, Center: Point, Yaw: number } }, -- 방공 포탑 자리(8단계)
	Gate: { x: number, z: number, Yaw: number }, -- 정문 도로 연결점(도로 노드)
	TotalMaxHp: number, -- Structures 의 MaxHp 합
}

-- 정문이 있는 변 → 바깥 방향의 기지 로컬 Yaw
local GATE_YAW = { N = 0, W = 90, S = 180, E = 270 }

-- 기지 중심에서 로컬 +X 방향(월드 방향 dirX, dirZ) 광선이 해안(육지 → 바다)을 지나는 거리. 못 찾으면 오류.
local function shoreDistance(ctx: any, baseId: string, center: Point, dirX: number, dirZ: number): number
	local CoastModule = ctx.Kit.Coast
	local coast = ctx.Coast
	local function isSea(s: number): boolean
		return CoastModule.isSea(coast, center.x + dirX * s, center.z + dirZ * s)
	end
	if isSea(0) then
		error(
			"BaseLayout: 기지 "
				.. baseId
				.. " 의 중심이 바다 위다(Config.Map.Bases 좌표를 고쳐야 한다)"
		)
	end
	local step = math.max(1, ctx.Water.CellSize)
	local limit = ctx.Cfg.Size * 2
	local lo = 0
	local hi = step
	while not isSea(hi) do
		lo = hi
		hi += step
		if hi > limit then
			error(
				"BaseLayout: 기지 " .. baseId .. " 에서 부두 방향(로컬 +X)으로 해안을 찾지 못했다"
			)
		end
	end
	for _ = 1, 40 do
		local mid = (lo + hi) / 2
		if isSea(mid) then
			hi = mid
		else
			lo = mid
		end
	end
	return hi
end

-- 모든 기지(Config 순서). 패드 Id = "<BaseId>/SP<번호>"(Soldier), "<BaseId>/SM<번호>"(Summon), "<BaseId>/AA<번호>", 함선 "<BaseId>/SH<번호>" (번호 1-기반 2자리).
function BaseLayout.build(ctx: any): { Base }
	local cfg = ctx.Cfg
	local Space = ctx.Kit.MapSpace
	local round2 = Space.round2
	local bases: { Base } = {}

	for _, baseCfg in cfg.Bases do
		local kind = cfg.BaseKinds[baseCfg.Kind]
		if kind == nil then
			error(
				"BaseLayout: Config.Map.BaseKinds."
					.. tostring(baseCfg.Kind)
					.. " 가 없다(기지 "
					.. baseCfg.Id
					.. ")"
			)
		end
		local cx, cz = Space.toWorld(cfg.Size, baseCfg.X, baseCfg.Z)
		local center: Point = { x = cx, z = cz }
		local yaw = baseCfg.Yaw
		local function world(lx: number, lz: number): Point
			return Space.localToWorld(center, yaw, lx, lz)
		end

		local structures: { Structure } = {}
		local totalHp = 0
		for _, s in kind.Structures do
			table.insert(structures, {
				Id = baseCfg.Id .. "/" .. s.Id,
				Kind = s.Kind,
				Center = world(s.X, s.Z),
				Yaw = yaw,
				Size = { w = s.W, d = s.D, h = s.H },
				MaxHp = s.Hp,
			})
			totalHp += s.Hp
		end

		local padSize = { w = kind.PadSize.W, d = kind.PadSize.D }
		local spawnPads: { Pad } = {}
		for n, p in kind.SoldierPads do
			table.insert(spawnPads, {
				Id = string.format("%s/SP%02d", baseCfg.Id, n),
				Kind = "Soldier",
				Center = world(p.X, p.Z),
				Yaw = yaw,
				Size = { w = padSize.w, d = padSize.d },
			})
		end
		local summonPads: { Pad } = {}
		for n, p in kind.SummonPads do
			table.insert(summonPads, {
				Id = string.format("%s/SM%02d", baseCfg.Id, n),
				Kind = p.Kind,
				Center = world(p.X, p.Z),
				Yaw = yaw,
				Size = { w = padSize.w, d = padSize.d },
			})
		end
		local antiAir: { { Id: string, Center: Point, Yaw: number } } = {}
		for n, p in kind.AntiAirSlots do
			table.insert(
				antiAir,
				{ Id = string.format("%s/AA%02d", baseCfg.Id, n), Center = world(p.X, p.Z), Yaw = yaw }
			)
		end

		-- 해군기지: 부두를 해안까지 계산해서 놓고 그 앞바다에 함선 소환 지점
		local shipSpawns: { { Id: string, Center: Point, Yaw: number } } = {}
		if kind.Pier ~= nil then
			local pier = kind.Pier
			local dirX, dirZ = Space.rotate(yaw, 1, 0)
			local shore = shoreDistance(ctx, baseCfg.Id, center, dirX, dirZ)
			if not (pier.StartX < shore) then
				error(
					"BaseLayout: 기지 "
						.. baseCfg.Id
						.. " 의 Pier.StartX("
						.. pier.StartX
						.. ") 가 해안 거리("
						.. shore
						.. ") 이상이라 부두가 육지에서 시작하지 않는다"
				)
			end
			local endX = shore + pier.Overshoot
			local length = round2(endX - pier.StartX)
			table.insert(structures, {
				Id = baseCfg.Id .. "/Pier",
				Kind = "Pier",
				Center = world(pier.StartX + length / 2, 0),
				Yaw = yaw,
				Size = { w = length, d = pier.Width, h = pier.Height },
				MaxHp = pier.Hp,
			})
			totalHp += pier.Hp
			for n, offset in kind.ShipSpawnOffsets do
				table.insert(shipSpawns, {
					Id = string.format("%s/SH%02d", baseCfg.Id, n),
					Center = world(pier.StartX + length + offset.X, offset.Z),
					Yaw = (yaw + 270) % 360,
				})
			end
		end

		-- 정문: GateSide 변 중점에서 GateOutset 만큼 바깥
		local half = { w = kind.Footprint.W / 2, d = kind.Footprint.D / 2 }
		local gx, gz = 0, 0
		if baseCfg.GateSide == "N" then
			gz = -(half.d + kind.GateOutset)
		elseif baseCfg.GateSide == "S" then
			gz = half.d + kind.GateOutset
		elseif baseCfg.GateSide == "E" then
			gx = half.w + kind.GateOutset
		elseif baseCfg.GateSide == "W" then
			gx = -(half.w + kind.GateOutset)
		else
			error(
				"BaseLayout: 기지 "
					.. baseCfg.Id
					.. " 의 GateSide 는 N/S/E/W 여야 한다: "
					.. tostring(baseCfg.GateSide)
			)
		end
		local gate = world(gx, gz)

		table.insert(bases, {
			Id = baseCfg.Id,
			Kind = baseCfg.Kind,
			Center = center,
			Yaw = yaw,
			Footprint = { w = kind.Footprint.W, d = kind.Footprint.D },
			Structures = structures,
			SpawnPads = spawnPads,
			SummonPads = summonPads,
			ShipSpawns = shipSpawns,
			AntiAirSlots = antiAir,
			Gate = { x = gate.x, z = gate.z, Yaw = (GATE_YAW[baseCfg.GateSide] + yaw) % 360 },
			TotalMaxHp = totalHp,
		})
	end
	return bases
end

return BaseLayout
