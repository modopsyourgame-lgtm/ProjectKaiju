--!nonstrict
-- 맵 개편(D-377) 불변식 계산기. 계획(Plan) 하나를 받아 사양의 "수치로 검증할 수 있는 규칙"을 숫자로 돌려준다(통과 여부는 호출하는 스펙·도구가 정한다).
-- 스펙(tests/unit/map/map_invariants.spec)과 도구(tools/map/invariants)가 함께 쓴다. 순수 Luau(Roblox 없음). 래스터 = 물 격자(Plan.Terrain.Water, 20 studs).
local MapInvariants = {}

local SQRT2 = math.sqrt(2)
local CLASS_LAND, CLASS_SEA, CLASS_NAVIGABLE = 0, 1, 2

local function classAt(water, col, row)
	if col < 0 or col >= water.Cols or row < 0 or row >= water.Rows then
		return nil
	end
	return string.byte(water.Class, row * water.Cols + col + 1)
end

local function cellOf(water, x, z)
	return math.floor((x - water.OriginX) / water.CellSize), math.floor((z - water.OriginZ) / water.CellSize)
end

local function indexOf(water, col, row)
	return row * water.Cols + col + 1
end

local function centerOf(water, col, row)
	return water.OriginX + (col + 0.5) * water.CellSize, water.OriginZ + (row + 0.5) * water.CellSize
end

-- 물 비율(0~1): 물 칸(바다·강·호수·수로·개울) 수 / 전체 칸 수
function MapInvariants.waterFraction(plan)
	local water = plan.Terrain.Water
	local count = 0
	for i = 1, water.Cols * water.Rows do
		if string.byte(water.Class, i) ~= CLASS_LAND then
			count += 1
		end
	end
	return count / (water.Cols * water.Rows)
end

-- 열린 칸(open[i] = true)에서 "열리지 않은 칸 또는 맵 밖"까지 거리(studs, 칸 중심 기준 - 반 칸). 체임퍼 2패스.
function MapInvariants.clearance(water, open)
	local cols, rows, cell = water.Cols, water.Rows, water.CellSize
	local INF = 1e9
	local d = table.create(cols * rows, INF)
	for row = 0, rows - 1 do
		for col = 0, cols - 1 do
			local i = row * cols + col + 1
			if not open[i] then
				d[i] = 0
			elseif col == 0 or row == 0 or col == cols - 1 or row == rows - 1 then
				d[i] = 1 -- 맵 가장자리 칸은 맵 밖과 한 칸
			end
		end
	end
	for row = 0, rows - 1 do
		for col = 0, cols - 1 do
			local i = row * cols + col + 1
			local best = d[i]
			if best > 0 then
				if col > 0 then
					best = math.min(best, d[i - 1] + 1)
				end
				if row > 0 then
					best = math.min(best, d[i - cols] + 1)
					if col > 0 then
						best = math.min(best, d[i - cols - 1] + SQRT2)
					end
					if col < cols - 1 then
						best = math.min(best, d[i - cols + 1] + SQRT2)
					end
				end
				d[i] = best
			end
		end
	end
	for row = rows - 1, 0, -1 do
		for col = cols - 1, 0, -1 do
			local i = row * cols + col + 1
			local best = d[i]
			if best > 0 then
				if col < cols - 1 then
					best = math.min(best, d[i + 1] + 1)
				end
				if row < rows - 1 then
					best = math.min(best, d[i + cols] + 1)
					if col < cols - 1 then
						best = math.min(best, d[i + cols + 1] + SQRT2)
					end
					if col > 0 then
						best = math.min(best, d[i + cols - 1] + SQRT2)
					end
				end
				d[i] = best
			end
		end
	end
	for i = 1, cols * rows do
		if d[i] > 0 and d[i] < INF then
			d[i] = math.max(0, d[i] * cell - cell / 2)
		end
	end
	return d
end

-- 교각 사각형(D-380)이 덮는 물 격자 칸을 막힌 칸(open = false)으로 만든다. 사각형은 반 칸 키워서 칸 중심 표본이 놓치지 않게 한다.
function MapInvariants.blockPiers(plan, open)
	local water = plan.Terrain.Water
	for _, pier in plan.Roads.Piers or {} do
		local hw, hd = pier.Width / 2, pier.Thickness / 2
		if pier.Yaw % 180 == 90 then
			hw, hd = hd, hw
		end
		hw += water.CellSize / 2
		hd += water.CellSize / 2
		local c0, r0 = cellOf(water, pier.x - hw, pier.z - hd)
		local c1, r1 = cellOf(water, pier.x + hw, pier.z + hd)
		for row = math.max(0, r0), math.min(water.Rows - 1, r1) do
			for col = math.max(0, c0), math.min(water.Cols - 1, c1) do
				local cx, cz = centerOf(water, col, row)
				if math.abs(cx - pier.x) <= hw and math.abs(cz - pier.z) <= hd then
					open[indexOf(water, col, row)] = false
				end
			end
		end
	end
end

-- 항행 가능한 칸(바다·항행 강) 표 + 함선 간격(함선 폭 / 2 만큼 양쪽이 열린 칸)
function MapInvariants.shipOpen(plan, halfWidth)
	local water = plan.Terrain.Water
	local open = table.create(water.Cols * water.Rows, false)
	for i = 1, water.Cols * water.Rows do
		local class = string.byte(water.Class, i)
		open[i] = class == CLASS_SEA or class == CLASS_NAVIGABLE
	end
	MapInvariants.blockPiers(plan, open)
	local clear = MapInvariants.clearance(water, open)
	local passable = table.create(#open, false)
	for i = 1, #open do
		passable[i] = open[i] and clear[i] >= halfWidth
	end
	return passable, clear
end

-- 너비 우선 탐색: allowed[i] 인 칸만, 시작 칸들에서 4방향. 방문 표(참/거짓)와 방문 칸 수.
function MapInvariants.flood(water, allowed, starts)
	local cols, rows = water.Cols, water.Rows
	local seen = table.create(cols * rows, false)
	local queue = {}
	local head, tail = 1, 0
	for _, i in starts do
		if allowed[i] and not seen[i] then
			seen[i] = true
			tail += 1
			queue[tail] = i
		end
	end
	while head <= tail do
		local i = queue[head]
		head += 1
		local col = (i - 1) % cols
		local row = (i - 1) // cols
		if col > 0 and allowed[i - 1] and not seen[i - 1] then
			seen[i - 1] = true
			tail += 1
			queue[tail] = i - 1
		end
		if col < cols - 1 and allowed[i + 1] and not seen[i + 1] then
			seen[i + 1] = true
			tail += 1
			queue[tail] = i + 1
		end
		if row > 0 and allowed[i - cols] and not seen[i - cols] then
			seen[i - cols] = true
			tail += 1
			queue[tail] = i - cols
		end
		if row < rows - 1 and allowed[i + cols] and not seen[i + cols] then
			seen[i + cols] = true
			tail += 1
			queue[tail] = i + cols
		end
	end
	return seen, tail
end

-- (x, z) 근처에서 allowed 인 가장 가까운 칸 번호(반경 radius studs 안, 없으면 nil)
function MapInvariants.nearestCell(water, allowed, x, z, radius)
	local col0, row0 = cellOf(water, x, z)
	local reach = math.ceil(radius / water.CellSize)
	local best, bestD = nil, math.huge
	for row = row0 - reach, row0 + reach do
		for col = col0 - reach, col0 + reach do
			if classAt(water, col, row) ~= nil then
				local i = indexOf(water, col, row)
				if allowed[i] then
					local cx, cz = centerOf(water, col, row)
					local d = (cx - x) ^ 2 + (cz - z) ^ 2
					if d < bestD then
						best, bestD = i, d
					end
				end
			end
		end
	end
	return best
end

-- 정규화 좌표 → 월드 좌표(studs)
local function worldOf(cfg, point)
	return (point.X - 0.5) * cfg.Size, (point.Z - 0.5) * cfg.Size
end

-- 항행 고리(D-405 배치: 큰 강 3개, 순환 고리 2개): Config.Map.Nav.Loops 의 고리마다 가장 큰 함선(폭 = Ships.MaxWidth, 교각은 막힌 칸)이
--   (1) 두 하구와 사이의 회항 구역(Via)을 강·호수 칸만(바깥 바다 없이) 지나 이을 수 있고 (2) 두 하구가 바다로도 이어지는가(고리가 닫힌다)를 본다.
-- 반환: { Connected = 모든 고리 통과, MouthsFound, Loops = { { Id, Inland, ViaFound, ViaReached, MouthsFound, Sea, Connected } ... } }
function MapInvariants.navLoops(plan, cfg)
	local water = plan.Terrain.Water
	local nav = cfg.Nav
	local passable = MapInvariants.shipOpen(plan, cfg.Ships.MaxWidth / 2)
	local riverOnly = table.create(#passable, false)
	for i = 1, #passable do
		riverOnly[i] = passable[i] and string.byte(water.Class, i) == CLASS_NAVIGABLE
	end
	local function cellOfPoint(allowed, point, radius)
		local x, z = worldOf(cfg, point)
		return MapInvariants.nearestCell(water, allowed, x, z, radius)
	end
	local mouths = {}
	local mouthsFound = true
	for id, point in nav.Mouths do
		mouths[id] = cellOfPoint(riverOnly, point, 300)
		mouthsFound = mouthsFound and mouths[id] ~= nil
	end
	local result = { Connected = mouthsFound, Loops = {}, MouthsFound = mouthsFound }
	for _, loop in nav.Loops do
		local a, b = mouths[loop.Mouths[1]], mouths[loop.Mouths[2]]
		local via = cellOfPoint(riverOnly, nav.Basins[loop.Via], 500)
		local entry = {
			Id = loop.Id,
			Inland = false,
			ViaFound = via ~= nil,
			ViaReached = false,
			MouthsFound = a ~= nil and b ~= nil,
			Sea = false,
		}
		if a ~= nil and b ~= nil then
			local seen = MapInvariants.flood(water, riverOnly, { a })
			entry.Inland = seen[b] == true
			entry.ViaReached = via ~= nil and seen[via] == true
			-- 바다로도 이어지는가: 강·바다 모두(함선 폭) 지날 수 있는 칸에서 A → B
			local both = MapInvariants.flood(water, passable, { a })
			entry.Sea = both[b] == true
		end
		entry.Connected = entry.Inland and entry.ViaReached and entry.Sea
		result.Connected = result.Connected and entry.Connected
		table.insert(result.Loops, entry)
	end
	return result
end

-- 섬 사이 주요 물길(Config.Map.Nav.Channels): From → To 가 가장 큰 함선 폭으로 이어지는가. 반환: { Connected, Channels = { { Id, Connected, Found } ... } }
function MapInvariants.channels(plan, cfg)
	local water = plan.Terrain.Water
	local passable = MapInvariants.shipOpen(plan, cfg.Ships.MaxWidth / 2)
	local result = { Connected = true, Channels = {} }
	for _, channel in cfg.Nav.Channels do
		local fx, fz = worldOf(cfg, channel.From)
		local tx, tz = worldOf(cfg, channel.To)
		local from = MapInvariants.nearestCell(water, passable, fx, fz, 300)
		local to = MapInvariants.nearestCell(water, passable, tx, tz, 300)
		local connected = false
		if from ~= nil and to ~= nil then
			connected = MapInvariants.flood(water, passable, { from })[to] == true
		end
		result.Connected = result.Connected and connected
		table.insert(result.Channels, { Id = channel.Id, Connected = connected, Found = from ~= nil and to ~= nil })
	end
	return result
end

-- 섬 접근: 바깥 바다(맵 동쪽 가장자리 근처의 함선이 지날 수 있는 칸)에서 함선 폭으로 닿을 수 있는 칸이 모든 섬 둘레(섬 경계 상자 + accessRadius 안)에 있는가.
-- 반환: { Connected, Unreached = { 섬 Id } }
function MapInvariants.islandAccess(plan, cfg, accessRadius)
	local water = plan.Terrain.Water
	local passable = MapInvariants.shipOpen(plan, cfg.Ships.MaxWidth / 2)
	local start = MapInvariants.nearestCell(water, passable, cfg.Size / 2 - 300, 0, 1500)
	local seen = MapInvariants.flood(water, passable, if start ~= nil then { start } else {})
	local unreached = {}
	for _, island in plan.Terrain.Coast.Islands do
		local found = false
		local cx, cz = (island.MinX + island.MaxX) / 2, (island.MinZ + island.MaxZ) / 2
		local radius = math.max(island.MaxX - island.MinX, island.MaxZ - island.MinZ) / 2 + accessRadius
		local col0, row0 = cellOf(water, cx, cz)
		local reach = math.ceil(radius / water.CellSize)
		for row = row0 - reach, row0 + reach do
			for col = col0 - reach, col0 + reach do
				if classAt(water, col, row) ~= nil and seen[indexOf(water, col, row)] then
					found = true
				end
			end
		end
		if not found then
			table.insert(unreached, island.Id)
		end
	end
	return { Connected = start ~= nil and #unreached == 0, Unreached = unreached }
end

-- 섬 사이 물길 폭: 섬마다 가장 가까운 다른 섬·본토(동쪽 해안선)까지의 거리(studs, 섬 둘레 꼭짓점 기준). 반환: { Min, Rows = { { Id, Neighbor, Gap, Mainland } ... } }
function MapInvariants.islandGaps(plan)
	local coast = plan.Terrain.Coast
	local function segDist(px, pz, a, b)
		local dx, dz = b.x - a.x, b.z - a.z
		local l2 = dx * dx + dz * dz
		local u = if l2 > 0 then math.clamp(((px - a.x) * dx + (pz - a.z) * dz) / l2, 0, 1) else 0
		local cx, cz = a.x + dx * u, a.z + dz * u
		return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
	end
	local rows, minimum = {}, math.huge
	for i, island in coast.Islands do
		local gap, neighbor = math.huge, ""
		for j, other in coast.Islands do
			if i ~= j then
				for _, p in island.Points do
					for k = 1, #other.Points do
						local d = segDist(p.x, p.z, other.Points[k], other.Points[k % #other.Points + 1])
						if d < gap then
							gap, neighbor = d, other.Id
						end
					end
				end
			end
		end
		local mainland = math.huge
		for _, p in island.Points do
			for k = 1, #coast.Points - 1 do
				mainland = math.min(mainland, segDist(p.x, p.z, coast.Points[k], coast.Points[k + 1]))
			end
		end
		minimum = math.min(minimum, gap, mainland)
		table.insert(rows, { Id = island.Id, Neighbor = neighbor, Gap = gap, Mainland = mainland })
	end
	return { Min = minimum, Rows = rows }
end

-- 회항 구역: (x, z) 에서 radius 안에서 함선 간격(clearance)이 가장 큰 곳의 값(studs)
function MapInvariants.maxClearanceNear(plan, x, z, radius)
	local water = plan.Terrain.Water
	local open = table.create(water.Cols * water.Rows, false)
	for i = 1, water.Cols * water.Rows do
		local class = string.byte(water.Class, i)
		open[i] = class == CLASS_SEA or class == CLASS_NAVIGABLE
	end
	local clear = MapInvariants.clearance(water, open)
	local col0, row0 = cellOf(water, x, z)
	local reach = math.ceil(radius / water.CellSize)
	local best = 0
	for row = row0 - reach, row0 + reach do
		for col = col0 - reach, col0 + reach do
			if classAt(water, col, row) ~= nil then
				local cx, cz = centerOf(water, col, row)
				if (cx - x) ^ 2 + (cz - z) ^ 2 <= radius * radius then
					best = math.max(best, clear[indexOf(water, col, row)])
				end
			end
		end
	end
	return best
end

-- 도시 건물 면적 중 구축함 포 사거리(range) 안에 드는 비율. 함선이 갈 수 있는 물 = 가장 큰 함선 폭으로 닿을 수 있는 칸(바깥 바다에서 이어진 곳).
function MapInvariants.cityGunCoverage(plan, cfg, range)
	local water = plan.Terrain.Water
	local passable = MapInvariants.shipOpen(plan, cfg.Ships.MaxWidth / 2)
	-- 바깥 바다 시작점: 맵 동쪽 가장자리 근처 열린 칸
	local start = MapInvariants.nearestCell(water, passable, cfg.Size / 2 - 300, 0, 1500)
	local reachable = MapInvariants.flood(water, passable, if start ~= nil then { start } else {})
	-- 도달 가능한 칸까지 거리(체임퍼): 도달 가능 칸 = 거리 0 의 "열린 칸"
	local notReachable = table.create(#reachable, false)
	for i = 1, #reachable do
		notReachable[i] = not reachable[i]
	end
	-- clearance(open = notReachable)는 "도달 가능 칸"을 blocked 로 보는 거리 변환이라 도달 가능 칸까지의 거리를 준다
	local toWater = MapInvariants.clearance(water, notReachable)
	local zoneCity = {}
	for _, zone in plan.Zones do
		zoneCity[zone.Id] = zone.City
	end
	local total, covered = 0, 0
	for _, building in plan.Buildings do
		if zoneCity[building.Zone] ~= nil then
			local area = building.Size.w * building.Size.d
			local col, row = cellOf(water, building.Center.x, building.Center.z)
			if classAt(water, col, row) ~= nil then
				total += area
				if toWater[indexOf(water, col, row)] <= range then
					covered += area
				end
			end
		end
	end
	return if total > 0 then covered / total else 0, total
end

-- 도로 연결: 허브·정문 노드가 한 덩어리인가. 반환: { Connected, Components, GateCount }
function MapInvariants.roadConnectivity(plan)
	local parent = {}
	local function find(id)
		while parent[id] ~= id do
			parent[id] = parent[parent[id]]
			id = parent[id]
		end
		return id
	end
	for _, node in plan.Roads.Nodes do
		parent[node.Id] = node.Id
	end
	for _, edge in plan.Roads.Edges do
		if parent[edge.A] ~= nil and parent[edge.B] ~= nil then
			parent[find(edge.A)] = find(edge.B)
		end
	end
	local roots, gates = {}, 0
	for _, node in plan.Roads.Nodes do
		if node.Kind == "Gate" or node.Kind == "Hub" then
			roots[find(node.Id)] = true
			if node.Kind == "Gate" then
				gates += 1
			end
		end
	end
	local components = 0
	for _ in roots do
		components += 1
	end
	return { Connected = components == 1, Components = components, GateCount = gates }
end

-- 교량 상판: 항행 가능한 물 위 다리는 단면 최저 높이 >= (수면 + 가장 큰 함선 높이 + 여유). 반환: { Total, Navigable, Violations = { 문자열 }, MinDeck }
function MapInvariants.bridgeClearance(plan, kit, cfg)
	local water = plan.Terrain.Water
	local required = -cfg.WaterDrop + cfg.Ships.MaxHeight + cfg.BridgeClearance
	local result =
		{ Total = #plan.Roads.Bridges, Navigable = 0, Violations = {}, MinDeck = math.huge, Required = required }
	for _, bridge in plan.Roads.Bridges do
		local profile = plan.Roads.Profiles[bridge.Id]
		local navigable = false
		local samples = math.max(2, math.ceil(bridge.Length / water.CellSize))
		for k = 0, samples do
			local x = bridge.A.x + (bridge.B.x - bridge.A.x) * k / samples
			local z = bridge.A.z + (bridge.B.z - bridge.A.z) * k / samples
			if kit.NavMask.classAt(water, x, z) == CLASS_NAVIGABLE then
				navigable = true
				break
			end
		end
		if profile == nil then
			table.insert(result.Violations, bridge.Id .. ": 단면이 없다")
		elseif navigable then
			result.Navigable += 1
			local low = math.huge
			for _, v in profile do
				low = math.min(low, v.y)
			end
			result.MinDeck = math.min(result.MinDeck, low)
			if low < required - 1e-6 then
				table.insert(
					result.Violations,
					string.format("%s: 상판 최저 %.1f < 필요 %.1f", bridge.Id, low, required)
				)
			end
		end
	end
	return result
end

-- 도로 단면 경사: 모든 단면 정점 쌍의 최대 경사(오름 / 수평 거리)
function MapInvariants.maxRoadSlope(plan)
	local worst = 0
	for _, profile in plan.Roads.Profiles do
		for k = 2, #profile do
			local a, b = profile[k - 1], profile[k]
			local run = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
			if run > 0 then
				worst = math.max(worst, math.abs(b.y - a.y) / run)
			end
		end
	end
	return worst
end

-- 육지 연결: 육지 칸(4방향) + 다리 양끝 칸을 이은 덩어리 중 가장 큰 것의 맵 비율, 그리고 괴수 육지 스폰 점들에서 모든 도시 허브에 닿는가.
-- 반환: { LargestFraction, LargestWithoutBridges, AllCitiesReachable, UnreachableHubs = { Id }, LandSpawns }
function MapInvariants.landConnectivity(plan)
	local water = plan.Terrain.Water
	local cols, rows = water.Cols, water.Rows
	local land = table.create(cols * rows, false)
	for i = 1, cols * rows do
		land[i] = string.byte(water.Class, i) == CLASS_LAND
	end
	-- 다리: 양 끝 칸을 서로 잇는다(간선)
	local links = {}
	for _, bridge in plan.Roads.Bridges do
		local ca, ra = cellOf(water, bridge.A.x, bridge.A.z)
		local cb, rb = cellOf(water, bridge.B.x, bridge.B.z)
		if classAt(water, ca, ra) ~= nil and classAt(water, cb, rb) ~= nil then
			local a, b = indexOf(water, ca, ra), indexOf(water, cb, rb)
			links[a] = links[a] or {}
			table.insert(links[a], b)
			links[b] = links[b] or {}
			table.insert(links[b], a)
		end
	end
	local function component(startIndex, useLinks)
		local seen = { [startIndex] = true }
		local queue, head, tail = { startIndex }, 1, 1
		while head <= tail do
			local i = queue[head]
			head += 1
			local col, row = (i - 1) % cols, (i - 1) // cols
			local function try(j)
				if j >= 1 and j <= cols * rows and land[j] and not seen[j] then
					seen[j] = true
					tail += 1
					queue[tail] = j
				end
			end
			if col > 0 then
				try(i - 1)
			end
			if col < cols - 1 then
				try(i + 1)
			end
			if row > 0 then
				try(i - cols)
			end
			if row < rows - 1 then
				try(i + cols)
			end
			if useLinks and links[i] ~= nil then
				for _, j in links[i] do
					try(j)
				end
			end
		end
		return seen, tail
	end
	local function largest(useLinks)
		local visited = {}
		local best = 0
		for i = 1, cols * rows do
			if land[i] and not visited[i] then
				local seen, size = component(i, useLinks)
				for j in seen do
					visited[j] = true
				end
				best = math.max(best, size)
			end
		end
		return best / (cols * rows)
	end
	local largestWith = largest(true)
	local largestWithout = largest(false)
	-- 괴수 육지 스폰에서 닿는 칸
	local reachable = {}
	local landSpawns = 0
	local done = {}
	for _, point in plan.Spawn.Monster do
		if point.Surface == "Land" then
			landSpawns += 1
			local col, row = cellOf(water, point.x, point.z)
			if classAt(water, col, row) ~= nil then
				local i = indexOf(water, col, row)
				if land[i] and not done[i] then
					local seen = component(i, true)
					for j in seen do
						reachable[j] = true
						done[j] = true
					end
				end
			end
		end
	end
	local unreachable = {}
	for _, node in plan.Roads.Nodes do
		if node.Kind == "Hub" then
			local col, row = cellOf(water, node.x, node.z)
			local i = indexOf(water, col, row)
			if not reachable[i] then
				table.insert(unreachable, node.Id)
			end
		end
	end
	return {
		LargestFraction = largestWith,
		LargestWithoutBridges = largestWithout,
		AllCitiesReachable = #unreachable == 0 and landSpawns > 0,
		UnreachableHubs = unreachable,
		LandSpawns = landSpawns,
	}
end

-- 육지 괴수 물 건너기(D-379): 다리를 모두 없앤 상태에서, 육지·강·수로·호수(2·3)·바다 얕은 띠(해안 거리 <= wading.SeaShoreBand)를 걸어서
-- 육지형 괴수 스폰 점들에서 모든 도시 허브까지 갈 수 있는가. 반환: { AllCitiesReachable, UnreachableHubs, LandSpawns }
function MapInvariants.wadePaths(plan, kit, wading)
	local water = plan.Terrain.Water
	local cols, rows = water.Cols, water.Rows
	local passable = table.create(cols * rows, false)
	local coast = plan.Terrain.Coast
	-- 바다 칸에서 육지·강 칸까지 거리(체임퍼)로 먼저 거르고, 가까운 칸만 해안 거리를 정확히 묻는다(느린 Coast 질의를 줄인다)
	local seaOpen = table.create(cols * rows, false)
	for i = 1, cols * rows do
		seaOpen[i] = string.byte(water.Class, i) == 1
	end
	local nearLand = MapInvariants.clearance(water, seaOpen)
	for row = 0, rows - 1 do
		for col = 0, cols - 1 do
			local i = row * cols + col + 1
			local class = string.byte(water.Class, i)
			if class == 1 then
				if nearLand[i] - water.CellSize > wading.SeaShoreBand then
					passable[i] = false
				else
					local x, z = centerOf(water, col, row)
					passable[i] = kit.Coast.distanceToShore(coast, x, z) <= wading.SeaShoreBand
				end
			else
				passable[i] = true
			end
		end
	end
	local starts, spawns = {}, 0
	for _, point in plan.Spawn.Monster do
		if point.Surface == "Land" then
			spawns += 1
			local col, row = cellOf(water, point.x, point.z)
			if classAt(water, col, row) ~= nil then
				table.insert(starts, indexOf(water, col, row))
			end
		end
	end
	local seen = MapInvariants.flood(water, passable, starts)
	local unreachable = {}
	for _, node in plan.Roads.Nodes do
		if node.Kind == "Hub" then
			local col, row = cellOf(water, node.x, node.z)
			if not seen[indexOf(water, col, row)] then
				table.insert(unreachable, node.Id)
			end
		end
	end
	return { AllCitiesReachable = #unreachable == 0 and spawns > 0, UnreachableHubs = unreachable, LandSpawns = spawns }
end

-- 평탄지 평탄도: 도시 구역·기지 영역·활주로의 높이 범위(최대 - 최소)가 tolerance 이하인가. 반환: { Worst, Violations }
function MapInvariants.flatness(plan, kit, tolerance)
	local grid = plan.Terrain.Height
	local result = { Worst = 0, Violations = {} }
	local function check(name, x0, z0, x1, z1)
		local lo, hi = kit.MapHeight.range(grid, x0, z0, x1, z1)
		result.Worst = math.max(result.Worst, hi - lo)
		if hi - lo > tolerance then
			table.insert(result.Violations, string.format("%s: 높이 범위 %.2f > %.2f", name, hi - lo, tolerance))
		end
	end
	for _, zone in plan.Zones do
		-- 평탄지는 구역 사각형 안쪽(물이 아닌 칸)이다. 물 칸은 0 이므로 사각형 안의 육지 칸만 보도록 물 칸을 건너뛴다.
		local water = plan.Terrain.Water
		local lo, hi = math.huge, -math.huge
		local c0, r0 = cellOf(water, zone.Rect.x0, zone.Rect.z0)
		local c1, r1 = cellOf(water, zone.Rect.x1, zone.Rect.z1)
		for row = math.max(0, r0), math.min(water.Rows - 1, r1) do
			for col = math.max(0, c0), math.min(water.Cols - 1, c1) do
				local i = indexOf(water, col, row)
				if string.byte(water.Class, i) == CLASS_LAND then
					local h = kit.MapHeight.cell(grid, col, row)
					lo, hi = math.min(lo, h), math.max(hi, h)
				end
			end
		end
		if hi >= lo then
			result.Worst = math.max(result.Worst, hi - lo)
			if hi - lo > tolerance then
				table.insert(
					result.Violations,
					string.format("%s: 높이 범위 %.2f > %.2f", zone.Id, hi - lo, tolerance)
				)
			end
		end
	end
	for _, base in plan.Bases do
		local half = { w = base.Footprint.w / 2, d = base.Footprint.d / 2 }
		check(base.Id, base.Center.x - half.w, base.Center.z - half.d, base.Center.x + half.w, base.Center.z + half.d)
		for _, structure in base.Structures do
			if structure.Kind == "Runway" then
				local w, d = structure.Size.w / 2, structure.Size.d / 2
				check(
					base.Id .. "/" .. structure.Id,
					structure.Center.x - w,
					structure.Center.z - d,
					structure.Center.x + w,
					structure.Center.z + d
				)
			end
		end
	end
	return result
end

return MapInvariants
