--!nonstrict
-- DestructionService 잔해 연출 전송 시뮬레이션 스펙(실제 DestructionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.6·§3.7(연출 틱)·§6, 결정 D-222.
-- 사양 문장: "잔해는 일정 시간 뒤 제거한다." 서버는 물리 잔해를 만들지 않는다 — 제거한 조각은 즉시 삭제하고 근처 클라이언트에 위치·크기만 알린다(클라이언트가 Debris.Seconds 뒤 지운다).
--   조각 중심 RecipientRadius 안 플레이어에게만(가까운 순·MaxRecipientsPerEvent) · 이벤트당 조각 상한(고르게 솎기·Total 은 원래 수) · FlushInterval 묶음(같은 건물은 합침) · MaxEventsPerFlush ·
--   대기열 상한 MaxPendingPieces(넘치면 연출만 버린다 — 상태 영향 없음) · 페이로드 형식(Seq·Yaw·GroundY·Color·Dir·Total·Pieces) · 서버는 잔해 파트를 만들지 않는다.
-- 건물: Mid(40x40, 6층 × 12, 중심 (-300, 300), Yaw 90, 색 (120, 140, 110) — 가짜 프록시 색) · House(중심 (300, 300)). 가짜 지면 윗면 y = 20.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Destruction")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
	local DebrisPlan = t.load("shared/Logic/DebrisPlan")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
	}
	local GROUND = 20
	local DEBRIS = Cfg.Debris
	local MID_COLOR = { 120, 140, 110 } -- DestructionWorld 의 CityMid 프록시 색

	local function newWorld(destructionConfig)
		local config = nil
		if destructionConfig ~= nil then
			config = { Destruction = destructionConfig }
		end
		local world = ServiceWorld.new({ services = SERVICES, destruction = true, config = config })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		return world
	end

	-- 건물 로컬 점에 폭발
	local function blastLocal(world, id, localPoint, radius)
		local record = world.buildingRecord(id)
		local pose = { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
		local point = BuildingManifest.toWorld(pose, localPoint)
		world.explode({ Position = Vector3.new(point.x, point.y, point.z), Radius = radius })
		return Vector3.new(point.x, point.y, point.z)
	end

	-- Mid 바닥 층 전체(19)를 땅 밑에서 날려 114 조각이 한꺼번에 떨어지게 한다
	local function collapseMid(world)
		blastLocal(world, world.buildingId("Mid"), { x = 0, y = -50, z = 0 }, 56)
	end

	-- 연출 전송 한 번(FlushInterval 0.1 초) 흘린다
	local function flush(world)
		world.stepDestruction(DEBRIS.FlushInterval)
	end

	t.describe("근처 플레이어에게만 보낸다", function()
		t.test("조각 중심 RecipientRadius 안 플레이어만, 가까운 순으로 받는다", function()
			local world = newWorld()
			local near = world.addPlayerAt("Near", Vector3.new(-300, 25, 250)) -- 건물 중심에서 약 50
			local mid = world.addPlayerAt("Mid", Vector3.new(-300 + 500, 25, 300)) -- 약 500
			local far = world.addPlayerAt("Far", Vector3.new(-300 + 900, 25, 300)) -- 약 900 > 700
			expect(DEBRIS.RecipientRadius).toBe(700)
			collapseMid(world)
			expect(#world.debrisSent()).toBe(0) -- 묶음 간격 전에는 안 나간다
			flush(world)
			local sent = world.debrisSent()
			expect(#sent).toBe(1)
			expect(#sent[1].Players).toBe(2)
			expect(sent[1].Players[1]).toBe(near) -- 가까운 순
			expect(sent[1].Players[2]).toBe(mid)
			expect(table.find(sent[1].Players, far)).toBeNil()
			expect(world.D.getCounters().DebrisEvents).toBe(1)
		end)

		t.test("MaxRecipientsPerEvent 를 넘으면 가까운 순으로 자른다", function()
			local world = newWorld(function(section)
				section.Debris.MaxRecipientsPerEvent = 2
			end)
			local players = {}
			for k = 1, 4 do
				players[k] = world.addPlayerAt("P" .. k, Vector3.new(-300, 25, 300 + k * 40))
			end
			collapseMid(world)
			flush(world)
			local sent = world.debrisSent()
			expect(#sent[1].Players).toBe(2)
			expect(sent[1].Players[1]).toBe(players[1])
			expect(sent[1].Players[2]).toBe(players[2])
		end)

		t.test(
			"받을 사람이 없으면(접속자 없음·캐릭터 없음) 보내지 않고 센 것도 없다",
			function()
				local world = newWorld()
				collapseMid(world)
				flush(world)
				expect(#world.debrisSent()).toBe(0)
				local ghost = world.addPlayer("NoBody") -- 캐릭터가 없다
				expect(ghost.Character).toBeNil()
				collapseMid(world) -- 이미 무너진 건물: 새 피해 없음
				flush(world)
				expect(#world.debrisSent()).toBe(0)
				expect(world.D.getCounters().DebrisEvents).toBe(0)
				expect(world.siteInfo(world.buildingId("Mid")).AliveCount).toBe(0) -- 상태는 연출과 무관하다
			end
		)
	end)

	t.describe("이벤트 크기·묶음·상한", function()
		t.test(
			"이벤트당 조각은 MaxPiecesPerEvent 개까지(고르게 솎는다)이고 Total 은 원래 제거 수다",
			function()
				local world = newWorld()
				world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
				collapseMid(world)
				flush(world)
				local payload = world.debrisSent()[1].Payload
				expect(payload.Total).toBe(114)
				expect(#payload.Pieces).toBe(DEBRIS.MaxPiecesPerEvent * 6)
				expect(DEBRIS.MaxPiecesPerEvent).toBe(24)
			end
		)

		t.test("같은 건물에서 같은 틱 안에 일어난 피해는 한 이벤트로 합쳐진다", function()
			local world = newWorld()
			world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
			local id = world.buildingId("Mid")
			blastLocal(world, id, { x = 0, y = 6, z = 0 }, 2) -- 코어 연쇄 6
			blastLocal(world, id, { x = 0, y = 6, z = -18 }, 1.5) -- 북쪽 벽 한 조각
			local total = 0
			for _, record in world.removedSignals() do
				total += record.Removed + record.Collapsed
			end
			expect(#world.removedSignals()).toBe(2)
			flush(world)
			local sent = world.debrisSent()
			expect(#sent).toBe(1)
			expect(sent[1].Payload.Total).toBe(total)
		end)

		t.test(
			"MaxEventsPerFlush: 한 번에 보내는 이벤트 수에 상한이 있고 조각이 많은 건물부터 보낸다",
			function()
				local world = newWorld(function(section)
					section.Debris.MaxEventsPerFlush = 1
				end)
				world.addPlayerAt("Viewer", Vector3.new(0, 25, 300)) -- 두 건물 사이(각각 300 안팎)
				collapseMid(world)
				blastLocal(world, world.buildingId("House"), { x = 0, y = 5, z = 0 }, 2) -- 조각 몇 개
				flush(world)
				local first = world.debrisSent()
				expect(#first).toBe(1)
				expect(first[1].Payload.Total).toBe(114) -- 더 많은 건물이 먼저
				flush(world)
				local both = world.debrisSent()
				expect(#both).toBe(2)
				expect(both[2].Payload.Total).toBeLessThan(114)
				expect(both[2].Payload.Seq).toBe(both[1].Payload.Seq + 1)
			end
		)

		t.test(
			"대기열 상한 MaxPendingPieces 를 넘는 연출은 버리고(DebrisDropped) 건물 상태에는 영향이 없다",
			function()
				local world = newWorld(function(section)
					section.Debris.MaxPendingPieces = 30
				end)
				world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
				collapseMid(world)
				expect(world.D.getCounters().DebrisDropped).toBe(114 - 30)
				expect(world.siteInfo(world.buildingId("Mid")).AliveCount).toBe(0) -- 파괴는 그대로 일어났다
				flush(world)
				expect(world.debrisSent()[1].Payload.Total).toBe(30)
			end
		)

		t.test("묶음 간격: 틱 사이에는 보내지 않고, 보낸 뒤 대기열은 비워진다", function()
			local world = newWorld()
			world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
			collapseMid(world)
			world.stepDestruction(DEBRIS.FlushInterval / 2)
			expect(#world.debrisSent()).toBe(0)
			world.stepDestruction(DEBRIS.FlushInterval)
			expect(#world.debrisSent()).toBe(1)
			world.stepDestruction(1) -- 새 피해가 없으니 더 안 나간다
			expect(#world.debrisSent()).toBe(1)
		end)
	end)

	t.describe("페이로드 형식과 내용", function()
		t.test(
			"클라이언트 검증(DebrisPlan.parsePayload)을 통과하고 Yaw·지면·색·Seq 가 맞다",
			function()
				local world = newWorld()
				world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
				collapseMid(world)
				flush(world)
				local payload = world.debrisSent()[1].Payload
				local parsed = DebrisPlan.parsePayload(DEBRIS, payload)
				expect(parsed).never.toBeNil()
				expect(payload.Yaw).toBe(90) -- 건물 Yaw
				expect(payload.GroundY).toBe(GROUND)
				expect(payload.Color[1]).toBe(MID_COLOR[1]) -- 프록시 색(0~255)
				expect(payload.Color[2]).toBe(MID_COLOR[2])
				expect(payload.Color[3]).toBe(MID_COLOR[3])
				expect(payload.Seq).toBe(1)
				expect(parsed.Total).toBe(114)
				expect(#parsed.Pieces).toBe(DEBRIS.MaxPiecesPerEvent)
			end
		)

		t.test("조각 위치는 월드 좌표의 조각 중심이고 크기는 조각 로컬 크기다", function()
			local world = newWorld()
			world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
			local id = world.buildingId("Mid")
			blastLocal(world, id, { x = 0, y = 6, z = -18 }, 1.5) -- 북쪽 벽 한 조각(번호 3: 중심 (0, 6, -18), 크기 8x12x4)
			flush(world)
			local payload = world.debrisSent()[1].Payload
			expect(payload.Total).toBe(1)
			expect(#payload.Pieces).toBe(6)
			local record = world.buildingRecord(id)
			local pose = { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
			local expected = BuildingManifest.toWorld(pose, { x = 0, y = 6, z = -18 })
			expect(payload.Pieces[1]).toBeNear(expected.x, 1e-6)
			expect(payload.Pieces[2]).toBeNear(expected.y, 1e-6)
			expect(payload.Pieces[3]).toBeNear(expected.z, 1e-6)
			expect(payload.Pieces[4]).toBeNear(8, 1e-6)
			expect(payload.Pieces[5]).toBeNear(12, 1e-6)
			expect(payload.Pieces[6]).toBeNear(4, 1e-6)
		end)

		t.test(
			"충격 방향 Dir 은 폭발 위치에서 조각 쪽으로 향하는 수평 단위 벡터다",
			function()
				local world = newWorld()
				world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
				local id = world.buildingId("Mid")
				-- 북쪽 벽 바깥(로컬 z = -24)에서 터뜨려 벽 조각이 안쪽(+z)으로 날아가게 한다
				local at = blastLocal(world, id, { x = 0, y = 6, z = -22 }, 4)
				flush(world)
				local payload = world.debrisSent()[1].Payload
				local sumX, sumZ, pieces = 0, 0, #payload.Pieces / 6
				for k = 0, pieces - 1 do
					sumX += payload.Pieces[k * 6 + 1]
					sumZ += payload.Pieces[k * 6 + 3]
				end
				local dx, dz = sumX / pieces - at.X, sumZ / pieces - at.Z
				expect(payload.Dir.y).toBe(0)
				expect(math.sqrt(payload.Dir.x ^ 2 + payload.Dir.z ^ 2)).toBeNear(1, 1e-9)
				expect(payload.Dir.x * dx + payload.Dir.z * dz).toBeGreaterThan(0) -- 폭발에서 멀어지는 쪽
			end
		)

		t.test("기지 구조물을 HP 로 뗀 조각도 연출된다(근처 플레이어에게)", function()
			local world = newWorld()
			world.addPlayerAt("Viewer", Vector3.new(1000, 25, 950))
			world.Services.BaseService.damageStructure("BaseA/Hq", 2000, { Kind = "Heavy" })
			flush(world)
			local sent = world.debrisSent()
			expect(#sent).toBe(1)
			expect(DebrisPlan.parsePayload(DEBRIS, sent[1].Payload)).never.toBeNil()
			expect(sent[1].Payload.Total).toBeGreaterThan(0)
		end)
	end)

	t.describe("서버는 물리 잔해를 만들지 않는다", function()
		t.test(
			"제거된 조각 파트는 즉시 삭제되고 서버 Workspace 에는 잔해 폴더·여분의 파트가 없다",
			function()
				local world = newWorld()
				world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200))
				local id = world.buildingId("Mid")
				blastLocal(world, id, { x = 0, y = 6, z = 0 }, 2)
				local parts =
					world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(id):GetChildren()
				local firstBefore = parts[1]
				blastLocal(world, id, { x = 0, y = 6, z = -18 }, 1.5)
				expect(world.pieceCount(id)).toBe(world.siteInfo(id).AliveCount) -- 남은 파트 수 = 서 있는 조각 수
				flush(world)
				expect(world.workspace:FindFirstChild(Names.Folder.DebrisFx)).toBeNil() -- 잔해 폴더는 클라이언트 로컬이다
				expect(world.isDestroyed(firstBefore)).toBe(false)
				local root = world.workspace:FindFirstChild(Names.Folder.BuildingPieces)
				expect(#root:GetChildren()).toBe(1) -- 조각 폴더 하나뿐
			end
		)
	end)
end
