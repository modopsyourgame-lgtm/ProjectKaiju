--!strict
-- [순수] 항행 물길 위 다리의 교각 배치(D-380). Roblox 를 쓰지 않는다(Lune 시험 가능). require 없음: 물 격자 질의는 인자로 받는다.
--
-- 규칙: 항행 가능한 물(물 격자 클래스 2)을 건너는 다리마다, 다리 직선이 항행 가능한 물 위를 지나는 구간 [s0, s1](다리 A 끝에서 잰 거리)의 한가운데에
--   폭 ChannelWidth = Ships.MaxWidth + Piers.ChannelMargin 의 항행 통로를 비워 두고, 통로 바깥(양쪽 강가 쪽)에만 교각을 Spacing 간격으로 세운다
--   (물가에서 EdgeInset 떨어진 곳부터). 교각은 단순한 사각 콘크리트 기둥(다리 폭 방향 Width × 다리 방향 Thickness)이고 바닥은 물 바닥, 윗면은 상판 밑면이다.
--   항행 불가 개울 다리는 교각이 없다(상판이 수면 위 6 studs 뿐).
-- 항행 고리 경로 탐색은 교각을 장애물로 보고도 통과해야 한다(tests/support/MapInvariants.navLoop).

local BridgePiers = {}

export type Pier = {
	Id: string, -- "<다리Id>-P<2자리>"
	BridgeId: string,
	x: number,
	z: number,
	Yaw: number, -- 다리와 같은 방향(도)
	Width: number, -- 다리 폭 방향 크기
	Thickness: number, -- 다리 방향 크기
	Bottom: number, -- 물 바닥 높이(GroundY 기준, 음수)
	Top: number, -- 이 자리 상판 중심선 높이(GroundY 기준). 파트 윗면은 여기서 상판 두께만큼 내린다(MapBuildPlan)
}

local CLASS_NAVIGABLE = 2
local SAMPLE_STEP = 5 -- 다리 직선을 훑는 간격(studs, 알고리즘 상수)

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

-- 단면(정점 목록 { x, z, y })에서 점 (x, z) 에 가장 가까운 선분 위 보간 높이
local function profileHeightAt(profile: { { x: number, z: number, y: number } }, x: number, z: number): number
	local best, bestY = math.huge, 0
	for k = 2, #profile do
		local a, b = profile[k - 1], profile[k]
		local dx, dz = b.x - a.x, b.z - a.z
		local len2 = dx * dx + dz * dz
		local t = 0
		if len2 > 0 then
			t = math.clamp(((x - a.x) * dx + (z - a.z) * dz) / len2, 0, 1)
		end
		local qx, qz = a.x + dx * t, a.z + dz * t
		local d = (x - qx) * (x - qx) + (z - qz) * (z - qz)
		if d < best then
			best, bestY = d, a.y + (b.y - a.y) * t
		end
	end
	return bestY
end

-- 방향(dx, dz) → Yaw(도). MapBuildPlan.headingYaw 와 같은 식(진행 방향 atan2(-dx, -dz), 0 ~ 360 미만).
local function headingYaw(dx: number, dz: number): number
	if dx == 0 and dz == 0 then
		return 0
	end
	return round2(math.deg(math.atan2(-dx, -dz)) % 360) % 360
end

-- 항행 통로 폭(studs) = 가장 큰 함선 폭 + 통로 여유
function BridgePiers.channelWidth(cfg: any): number
	return cfg.Ships.MaxWidth + cfg.Piers.ChannelMargin
end

-- bridges = Plan.Roads.Bridges, profiles = Plan.Roads.Profiles, water = WaterGrid, classAt(water, x, z) → 클래스, bedDepthAt(water, x, z) → 물 바닥 깊이(studs, 양수).
-- 반환: 교각 목록(Id 순)
function BridgePiers.build(
	cfg: any,
	bridges: { any },
	profiles: { [string]: any },
	water: any,
	classAt: (any, number, number) -> number,
	bedDepthAt: (any, number, number) -> number
): { Pier }
	local pc = cfg.Piers
	local piers: { Pier } = {}
	local channel = BridgePiers.channelWidth(cfg)
	local half = pc.Thickness / 2
	for _, bridge in bridges do
		local profile = profiles[bridge.Id]
		local dx, dz = bridge.B.x - bridge.A.x, bridge.B.z - bridge.A.z
		local length = math.sqrt(dx * dx + dz * dz)
		if profile ~= nil and length > 0 then
			local ux, uz = dx / length, dz / length
			-- 항행 가능한 물 위를 지나는 구간
			local s0, s1 = math.huge, -math.huge
			local steps = math.ceil(length / SAMPLE_STEP)
			for k = 0, steps do
				local s = math.min(length, k * SAMPLE_STEP)
				if classAt(water, bridge.A.x + ux * s, bridge.A.z + uz * s) == CLASS_NAVIGABLE then
					s0, s1 = math.min(s0, s), math.max(s1, s)
				end
			end
			if s1 > s0 then
				local center = (s0 + s1) / 2
				local channelStart, channelEnd = center - channel / 2, center + channel / 2
				local positions: { number } = {}
				local p = s0 + pc.EdgeInset
				while p + half <= channelStart do
					table.insert(positions, p)
					p += pc.Spacing
				end
				p = s1 - pc.EdgeInset
				while p - half >= channelEnd do
					table.insert(positions, p)
					p -= pc.Spacing
				end
				table.sort(positions)
				local yaw = headingYaw(dx, dz)
				for index, s in positions do
					local x, z = round2(bridge.A.x + ux * s), round2(bridge.A.z + uz * s)
					table.insert(piers, {
						Id = string.format("%s-P%02d", bridge.Id, index),
						BridgeId = bridge.Id,
						x = x,
						z = z,
						Yaw = yaw,
						Width = pc.Width,
						Thickness = pc.Thickness,
						Bottom = round2(-bedDepthAt(water, x, z)),
						Top = round2(profileHeightAt(profile, x, z)),
					})
				end
			end
		end
	end
	table.sort(piers, function(a: Pier, b: Pier): boolean
		return a.Id < b.Id
	end)
	return piers
end

return BridgePiers
