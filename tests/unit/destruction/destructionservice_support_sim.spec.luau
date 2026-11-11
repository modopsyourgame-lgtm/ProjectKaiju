--!nonstrict
-- DestructionService 지지 붕괴 시뮬레이션 스펙(실제 DestructionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.7(damagePieces → Support.remove)·§9.2, 결정 D-221.
-- 사양 문장: "아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다."
--   아래층 구멍 하나로는 위가 안 무너진다(좌우 받침) · 받침이 다 사라지면 위 조각이 무너진다(PiecesRemoved 의 collapsed) · 코어 연쇄 · 바닥 층 전부 제거 시 전체 붕괴(큰 건물 포함) ·
--   붕괴 조각도 파트가 삭제된다 · 연출에 포함된다 · 한 번만 센다 · 남은 조각은 항상 접지와 이어져 있다.
-- 건물: Mid(40x40, 6층 × 12, 중심 (-300, 300), Yaw 90, 조각 114 = 층마다 둘레 18 + 코어 1) · High(52x52, 20층, 540). 가짜 지면 윗면 y = 20.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Cfg = t.load("shared/Config/Destruction")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
	local Support = t.load("shared/Logic/Support")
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

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, destruction = true })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		return world
	end

	local function manifestOf(world, id)
		return BuildingManifest.generateBox(Cfg.Grid, BuildingManifest.specOfBuilding(world.buildingRecord(id)))
	end

	local function poseOf(world, id)
		local record = world.buildingRecord(id)
		return { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
	end

	-- 건물 로컬 점에 폭발
	local function blastLocal(world, id, localPoint, radius)
		local point = BuildingManifest.toWorld(poseOf(world, id), localPoint)
		world.explode({ Position = Vector3.new(point.x, point.y, point.z), Radius = radius })
	end

	-- 세계에 남은 조각 이름 → 서 있는 조각 마스크(Support.Alive)
	local function aliveFromWorld(world, id)
		local index = BuildingManifest.index(manifestOf(world, id))
		local present, alive = world.representedPieces(id, index.Manifest), {}
		for i, piece in index.Manifest.Pieces do
			alive[i] = present[piece.Name] == true
		end
		return index, alive
	end

	-- 남은 조각은 전부 접지와 이어져 있다(떠 있는 조각 없음)
	local function expectNoFloatingPieces(world, id)
		local index, alive = aliveFromWorld(world, id)
		expect(#Support.unsupported(index, alive)).toBe(0)
	end

	local function lastRemoved(world)
		local signals = world.removedSignals()
		return signals[#signals]
	end

	t.describe("아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다", function()
		-- Mid 1층(바닥 층) 북쪽 벽의 조각 하나: 번호 3(북변 서→동 3번째). 그 한가운데(월드 좌표로 변환해 폭발)
		local function floorZeroWallPiece(world, id)
			local manifest = manifestOf(world, id)
			local piece = manifest.Pieces[3]
			expect(piece.Floor).toBe(0)
			expect(string.find(piece.Name, "Core")).toBeNil()
			return manifest, piece
		end

		t.test(
			"바닥 층 벽 조각 하나만 사라지면 좌우 받침(SupportSpread) 덕에 위층은 무너지지 않는다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				local manifest, piece = floorZeroWallPiece(world, id)
				blastLocal(world, id, piece.Center, 1.5) -- 그 조각만 닿는 작은 폭발(안쪽 코어까지는 2 떨어져 있다)
				local signal = lastRemoved(world)
				expect(signal.Removed).toBe(1)
				expect(signal.Collapsed).toBe(0)
				local present = world.representedPieces(id, manifest)
				expect(present[piece.Name]).toBeNil()
				expect(present[manifest.Pieces[3 + 19].Name]).toBe(true) -- 바로 위층 같은 구간 조각은 서 있다
				expect(world.siteInfo(id).AliveCount).toBe(world.siteInfo(id).PieceCount - 1)
				expectNoFloatingPieces(world, id)
			end
		)

		t.test(
			"좌우 받침까지 모두 사라지면 그 위 조각이 무너지고(collapsed) 붕괴 조각의 파트도 삭제된다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				local manifest, piece = floorZeroWallPiece(world, id)
				-- 바닥 층 높이 1 에서 반경 9: 그 조각과 좌우 이웃(4 떨어짐)까지 닿고 위층(수직 11 떨어짐)에는 닿지 않는다
				blastLocal(world, id, { x = piece.Center.x, y = 1, z = piece.Center.z }, 9)
				local signal = lastRemoved(world)
				expect(signal.Removed).toBeGreaterThanOrEqual(3)
				expect(signal.Collapsed).toBeGreaterThan(0)
				local above = manifest.Pieces[3 + 19] -- 위층 같은 구간(받침 = 아래 세 조각이 모두 사라졌다)
				expect(above.Floor).toBe(1)
				expect(world.representedPieces(id, manifest)[above.Name]).toBeNil()
				expect(world.representedPieceCount(id, manifest)).toBe(world.siteInfo(id).AliveCount)
				expect(world.siteInfo(id).AliveCount).toBe(
					world.siteInfo(id).PieceCount - signal.Removed - signal.Collapsed
				) -- 한 번만 센다
				expectNoFloatingPieces(world, id)
			end
		)

		t.test(
			"코어(받침이 같은 칸 코어 하나뿐)는 연쇄로 위층까지 모두 무너지고 벽은 그대로다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				blastLocal(world, id, { x = 0, y = 6, z = 0 }, 2) -- 1층 코어 한가운데
				local signal = lastRemoved(world)
				expect(signal.Removed).toBe(1)
				expect(signal.Collapsed).toBe(5) -- 2~6층 코어
				expect(world.representedPieceCount(id)).toBe(114 - 6)
				local manifest = manifestOf(world, id)
				local present = world.representedPieces(id, manifest)
				for _, piece in manifest.Pieces do
					if not string.find(piece.Name, "Core") then
						expect(present[piece.Name]).toBe(true)
					end
				end
				expectNoFloatingPieces(world, id)
			end
		)

		t.test(
			"땅 밑에서 바닥 층 전체를 날리면(Removed = 1층 조각 수) 나머지 5개 층이 한 번에 무너진다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				-- 중심 밑 50 에서 반경 56: 1층 조각은 모두 반경 안, 2층 조각(수직 62)은 밖
				blastLocal(world, id, { x = 0, y = -50, z = 0 }, 56)
				local signal = lastRemoved(world)
				expect(signal.Removed).toBe(19)
				expect(signal.Collapsed).toBe(114 - 19)
				expect(world.siteInfo(id).AliveCount).toBe(0)
				expect(world.pieceCount(id)).toBe(0)
				expect(world.siteInfo(id).StandingRatio).toBe(0)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(#world.removedSignals()).toBe(1) -- 붕괴는 같은 피해의 일부(신호는 한 번)
			end
		)

		t.test("이미 분할된 건물에서도 새 붕괴가 기존 파트를 지운다", function()
			local world = newWorld()
			local id = world.buildingId("Mid")
			blastLocal(world, id, { x = 0, y = 6, z = 0 }, 2) -- 코어 연쇄로 분할
			local before = world.representedPieceCount(id)
			expect(before).toBe(114 - 6)
			blastLocal(world, id, { x = 0, y = -50, z = 0 }, 56) -- 1층 전체
			expect(world.pieceCount(id)).toBe(0)
			expect(world.siteInfo(id).AliveCount).toBe(0)
			expect(#world.removedSignals()).toBe(2)
			expect(world.removedSignals()[2].Removed + world.removedSignals()[2].Collapsed).toBe(before)
		end)

		t.test(
			"시간 분할 대상인 큰 건물(High 540)도 바닥 층이 사라지면 전부 무너지고 조각 없이 분할이 끝난다",
			function()
				local world = newWorld()
				local id = world.buildingId("High")
				blastLocal(world, id, { x = 0, y = -80, z = 0 }, 88) -- 1층(27개)만 닿는다(1층 가장 먼 조각 84.9, 2층 코어까지 수직 92)
				local signal = lastRemoved(world)
				expect(signal.Removed).toBe(27)
				expect(signal.Collapsed).toBe(540 - 27)
				world.stepDestruction(1)
				expect(world.siteInfo(id).AliveCount).toBe(0)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.pieceCount(id)).toBe(0)
				expect(world.proxy(id).Transparency).toBe(Cfg.Fracture.ProxyHiddenTransparency) -- 조각이 하나도 없어도 프록시는 숨긴다
				expect(#world.taskErrors).toBe(0)
			end
		)
	end)

	t.describe("붕괴한 조각도 잔해 연출에 포함된다", function()
		t.test(
			"근처 플레이어가 받는 연출의 Total 은 직접 제거 + 붕괴 개수이고 조각은 이벤트당 상한까지다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				local viewer = world.addPlayerAt("Viewer", Vector3.new(-300, 25, 200)) -- 건물에서 100
				blastLocal(world, id, { x = 0, y = -50, z = 0 }, 56)
				local signal = lastRemoved(world)
				world.stepDestruction(0.3)
				local sent = world.debrisSent()
				expect(#sent).toBe(1)
				expect(sent[1].Players[1]).toBe(viewer)
				local payload = sent[1].Payload
				expect(payload.Total).toBe(signal.Removed + signal.Collapsed)
				expect(#payload.Pieces / 6).toBe(Cfg.Debris.MaxPiecesPerEvent)
				expect(DebrisPlan.parsePayload(Cfg.Debris, payload)).never.toBeNil() -- 클라이언트가 받아들이는 형식
				expect(payload.GroundY).toBe(GROUND)
				expect(payload.Yaw).toBe(90)
			end
		)
	end)
end
