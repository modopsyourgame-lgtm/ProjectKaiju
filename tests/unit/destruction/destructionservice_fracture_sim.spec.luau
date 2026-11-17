--!nonstrict
-- DestructionService 분할·복구 시뮬레이션 스펙(실제 DestructionService·SiteBuilder·PieceFactory 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.7(상태·분할·복구 틱·수명주기)·§9.2, 결정 D-219·D-223.
-- 사양 문장: "파괴된 건물은 30분 뒤 원상 복구한다." / "모든 건물과 기지 구조물은 조각 단위로 구성된다"(평소에는 3b 단일 프록시, 처음 피해를 받을 때 조각으로 전환).
--   첫 피해 전 프록시만(조각 0) · 첫 피해 → 조각 폴더·프록시 숨김 · 큰 건물 시간 분할(양보 횟수·분할 중 추가 피해 논리 반영) · 1800초에 전체 원상(29분 59초엔 유지) · 추가 피해가 복구 시각을 늘리지 않음 ·
--   다른 건물 무영향 · 재분할 · Debug.RestoreTimeScale·Disabled · MaxFracturedBuildings/MaxLivePieces 초과 시 가장 오래된 것 즉시 복구 · 작업 큐 가득 · 맵 재생성 · 수명주기(Heartbeat 1개·Init 재호출).
-- 기본 건물(DestructionWorld.defaultBuildings): House 14조각(2층) · Low 33 · Mid 114(Yaw 90) · High 540(20층, 시간 분할 대상). 가짜 지면 윗면 y = 20.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Destruction")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
	local PieceSelect = t.load("shared/Logic/PieceSelect")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
	}
	local FRACTURE = Cfg.Fracture
	local RESTORE = Cfg.RestoreSeconds
	local TINY = 2 -- 작은 폭발 반경(건물 한가운데 코어만 뜯는다. 집은 작아서 4 면 둘레 벽까지 닿는다)

	local function newWorld(config, destruction, services)
		local world =
			ServiceWorld.new({ services = services or SERVICES, destruction = destruction or true, config = config })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(20)
		world.D = world.Services.DestructionService
		return world
	end

	-- 건물 id 의 manifest(순수 생성기와 같은 결과)
	local function manifestOf(world, id)
		return BuildingManifest.generateBox(Cfg.Grid, BuildingManifest.specOfBuilding(world.buildingRecord(id)))
	end

	local function poseOf(world, id)
		local record = world.buildingRecord(id)
		return { X = record.Center.x, Y = world.fakes.MapService.getGroundY(), Z = record.Center.z, Yaw = record.Yaw }
	end

	-- 건물 중심(밑동) 근처에 폭발 한 방
	local function blast(world, id, radius, offset)
		local center = world.buildingCenter(id) + (offset or Vector3.new(0, 0, 0))
		world.explode({ Position = center, Radius = radius or TINY })
	end

	-- 건물 로컬 점(바닥 중심 원점, y = 지면 위 높이)에 폭발 한 방
	local function blastAt(world, id, localPoint, radius)
		local point = BuildingManifest.toWorld(poseOf(world, id), localPoint)
		world.explode({ Position = Vector3.new(point.x, point.y, point.z), Radius = radius })
	end

	local function proxyIsHidden(proxy)
		return proxy.Transparency == FRACTURE.ProxyHiddenTransparency
			and not proxy.CanCollide
			and not proxy.CanQuery
			and not proxy.CanTouch
	end

	local function proxyIsVisible(proxy)
		return proxy.Transparency == 0 and proxy.CanCollide and proxy.CanQuery and proxy.CanTouch and proxy.CastShadow
	end

	local function piecesRoot(world)
		return world.workspace:FindFirstChild(Names.Folder.BuildingPieces)
	end

	t.describe("평소에는 3b 단일 프록시이고 처음 피해를 받을 때 조각으로 바뀐다", function()
		t.test("첫 피해 전에는 조각 폴더도 조각도 없고 프록시만 보인다", function()
			local world = newWorld()
			for _, id in { "TestHouse", "TestMid", "TestHigh", "TestLow" } do
				expect(world.pieceCount(id)).toBe(0)
				expect(proxyIsVisible(world.proxy(id))).toBe(true)
				local info = world.siteInfo(id)
				expect(info.State).toBe("Intact")
				expect(info.AliveCount).toBe(info.PieceCount)
				expect(info.PieceCount).toBe(#manifestOf(world, id).Pieces)
				expect(info.StandingRatio).toBe(1)
				expect(info.RestoreAt).toBeNil()
				expect(info.IsBase).toBe(false)
				expect(info.Kind).toBe(world.buildingRecord(id).Kind)
			end
			expect(piecesRoot(world)).toBeNil()
			expect(world.D.getFracturedCount()).toBe(0)
			expect(world.D.isReady()).toBe(true)
		end)

		t.test(
			"사이트는 일반 건물 4채 + 기지 구조물 16개(Id·IsBase·BaseId)이고 모르는 Id 는 nil",
			function()
				local world = newWorld()
				expect(world.D.getCounters().Sites).toBe(4 + 5 + 6 + 5)
				local hq = world.siteInfo("BaseA/Hq")
				expect(hq.IsBase).toBe(true)
				expect(hq.BaseId).toBe("BaseA")
				expect(hq.Kind).toBe("Hq")
				expect(world.siteInfo("BaseB/Runway").IsBase).toBe(true)
				expect(world.siteInfo("NoSuchSite")).toBeNil()
			end
		)

		t.test(
			"폭발 한 번 → 조각 폴더가 생기고 프록시가 숨겨진다(Transparency·CanCollide·CanQuery·CanTouch)",
			function()
				local world = newWorld()
				local id = world.buildingId("House")
				blast(world, id)
				local info = world.siteInfo(id)
				expect(info.State).toBe("Fractured")
				expect(info.AliveCount).toBeLessThan(info.PieceCount)
				expect(world.representedPieceCount(id)).toBe(info.AliveCount)
				expect(world.pieceCount(id)).toBeLessThan(info.AliveCount)
				expect(proxyIsHidden(world.proxy(id))).toBe(true)
				expect(world.proxy(id).CastShadow).toBe(false)
				local folder = piecesRoot(world):FindFirstChild(id)
				expect(folder).never.toBeNil()
				expect(folder.Parent).toBe(piecesRoot(world))
				expect(world.D.getFracturedCount()).toBe(1)
				expect(world.D.getCounters().Fractures).toBe(1)
			end
		)

		t.test(
			"조각 파트: 이름·크기·위치(Yaw 90 건물도)·앵커·충돌 설정·태그·속성·색이 계약대로다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid") -- Yaw 90
				local proxyColor = world.proxy(id).Color
				blast(world, id)
				local manifest = manifestOf(world, id)
				local pose = poseOf(world, id)
				local folder = piecesRoot(world):FindFirstChild(id)
				local checked = 0
				for _, piece in manifest.Pieces do
					local part = folder:FindFirstChild(piece.Name)
					if part ~= nil then
						checked += 1
						expect(part.Anchored).toBe(true)
						expect(part.CanCollide).toBe(FRACTURE.PieceCanCollide)
						expect(part.CanQuery).toBe(true)
						expect(part.CanTouch).toBe(false)
						expect(part.CastShadow).toBe(FRACTURE.PieceCastShadow)
						expect(world.CollectionService:HasTag(part, Names.Tag.BuildingPiece)).toBe(true)
						expect(part:GetAttribute(Names.Attr.BuildingId)).toBe(id)
						expect(part.Color).toBe(proxyColor)
						expect(part.Size.X).toBeNear(piece.Size.x, 1e-6)
						expect(part.Size.Z).toBeNear(piece.Size.z, 1e-6)
						local merged = part.Size.Y > piece.Size.y
						expect(part.Size.Y).toBeNear(piece.Size.y * (if merged then 2 else 1), 1e-6)
						local center = table.clone(piece.Center)
						if merged then
							expect(piece.Floor % 2).toBe(0)
							center.y += piece.Size.y / 2
						end
						local world3 = BuildingManifest.toWorld(pose, center)
						expect(part.CFrame.Position.X).toBeNear(world3.x, 1e-6)
						expect(part.CFrame.Position.Y).toBeNear(world3.y, 1e-6)
						expect(part.CFrame.Position.Z).toBeNear(world3.z, 1e-6)
					end
				end
				expect(checked).toBe(world.pieceCount(id))
				expect(checked).toBeLessThan(world.siteInfo(id).AliveCount)
				expect(checked).toBeGreaterThan(0)
			end
		)

		t.test(
			"합쳐진 파트의 한쪽만 부서지면 같은 파트가 남은 조각의 경계로 줄어든다",
			function()
				for _, removeLower in { true, false } do
					local world = newWorld()
					local id = world.buildingId("Mid")
					local manifest = manifestOf(world, id)
					local lower, upper = manifest.Pieces[3], manifest.Pieces[3 + 19]
					blastAt(world, id, { x = 0, y = 6, z = 0 }, TINY) -- 코어만 제거
					local folder = piecesRoot(world):FindFirstChild(id)
					local part = folder:FindFirstChild(lower.Name)
					expect(part.Size.Y).toBe(24)
					local count = world.pieceCount(id)
					local hit, survivor = if removeLower then lower else upper, if removeLower then upper else lower
					blastAt(world, id, hit.Center, 1.5)
					expect(world.pieceCount(id)).toBe(count)
					expect(folder:FindFirstChild(survivor.Name)).toBe(part)
					expect(part.Size.Y).toBe(survivor.Size.y)
					expect(part.CFrame.Position.Y).toBe(poseOf(world, id).Y + survivor.Center.y)
					expect(world.representedPieces(id, manifest)[hit.Name]).toBeNil()
					blastAt(world, id, survivor.Center, 1.5)
					expect(world.isDestroyed(part)).toBe(true)
				end
			end
		)

		t.test("복구 계획에 등록된다: RestoreAt = 첫 피해 시각 + 1800", function()
			local world = newWorld()
			local id = world.buildingId("Low")
			expect(world.siteInfo(id).RestoreAt).toBeNil()
			local at = world.serverTime
			blast(world, id)
			expect(world.siteInfo(id).RestoreAt).toBeNear(at + RESTORE, 1e-6)
			expect(RESTORE).toBe(1800)
		end)
	end)

	-- 높이 지형(D-377 2단계): 도시·마을·기지는 높이가 다른 평탄지에 서므로 조각은 건물마다 자기 중심 자리의 지면(MapService.getGroundYAt)에서 만들어진다.
	-- 가짜 지형: Mid(중심 (-300, 300)) = 지면 + 90, Low(중심 (-300, -300)) = 지면 + 150, House·High(x > 0)는 평지.
	t.describe("건물마다 자기 자리의 지면에서 조각이 만들어진다(높이 지형)", function()
		local function relief(x, z)
			if x < 0 and z > 0 then
				return 90
			elseif x < 0 and z < 0 then
				return 150
			end
			return 0
		end
		local CASES = { { "House", 0 }, { "Mid", 90 }, { "Low", 150 } }
		local function newReliefWorld()
			return newWorld(nil, { base = { relief = relief } })
		end

		t.test("프록시(3b)가 자기 자리 지면 위에 선다 — 조각 시험의 기준점", function()
			local world = newReliefWorld()
			for _, case in CASES do
				local id = world.buildingId(case[1])
				local record = world.buildingRecord(id)
				expect(world.buildingCenter(id).Y).toBeNear(20 + case[2] + record.Height / 2, 1e-6)
			end
		end)

		t.test(
			"조각은 지면에서 건물 높이까지 사이에 있고 맨 아래 조각의 밑면이 정확히 그 지면이다(땅속·공중이 아니다)",
			function()
				for _, case in CASES do
					local world = newReliefWorld()
					local id = world.buildingId(case[1])
					local record = world.buildingRecord(id)
					local ground = 20 + case[2]
					blast(world, id)
					local folder = piecesRoot(world):FindFirstChild(id)
					expect(folder).never.toBeNil()
					local lowest, highest = math.huge, -math.huge
					for _, part in folder:GetChildren() do
						lowest = math.min(lowest, part.CFrame.Position.Y - part.Size.Y / 2)
						highest = math.max(highest, part.CFrame.Position.Y + part.Size.Y / 2)
					end
					expect(lowest).toBeNear(ground, 1e-6)
					expect(highest).toBeLessThan(ground + record.Height + 1e-6)
				end
			end
		)

		t.test(
			"조각 파트 위치 = 그 건물의 자리 지면에 놓은 manifest 위치(평지 기준 위치 + 지면 높이 차)",
			function()
				local world = newReliefWorld()
				local id = world.buildingId("Mid")
				local manifest = manifestOf(world, id)
				local record = world.buildingRecord(id)
				local pose = { X = record.Center.x, Y = 20 + 90, Z = record.Center.z, Yaw = record.Yaw }
				blast(world, id)
				local folder = piecesRoot(world):FindFirstChild(id)
				local checked = 0
				for _, piece in manifest.Pieces do
					local part = folder:FindFirstChild(piece.Name)
					if part ~= nil then
						checked += 1
						local center = table.clone(piece.Center)
						if part.Size.Y > piece.Size.y then
							center.y += piece.Size.y / 2 -- 위아래 두 조각을 합친 파트
						end
						local expected = BuildingManifest.toWorld(pose, center)
						expect(part.CFrame.Position.X).toBeNear(expected.x, 1e-6)
						expect(part.CFrame.Position.Y).toBeNear(expected.y, 1e-6)
						expect(part.CFrame.Position.Z).toBeNear(expected.z, 1e-6)
					end
				end
				expect(checked).toBe(world.pieceCount(id))
				expect(checked).toBeGreaterThan(0)
			end
		)

		t.test(
			"고지대 건물은 자기 높이의 폭발에 맞고(조각이 떨어짐), 평지 높이의 폭발에는 닿지 않는다",
			function()
				-- Low 의 지면은 20 + 150 = 170. 평지 높이(건물 중심 y = 20 + 높이/2)에서 터뜨리면 150 아래라 닿지 않는다.
				local world = newReliefWorld()
				local id = world.buildingId("Low")
				local record = world.buildingRecord(id)
				world.explode({
					Position = Vector3.new(record.Center.x, 20 + record.Height / 2, record.Center.z),
					Radius = TINY,
				})
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(world.pieceCount(id)).toBe(0)
				blast(world, id) -- 프록시 중심 = 고지대 높이
				expect(world.siteInfo(id).State).toBe("Fractured")
			end
		)

		t.test(
			"복구(30분 뒤): 조각이 사라지고 고지대 건물의 프록시가 제자리(같은 높이)에서 다시 보인다",
			function()
				local world = newReliefWorld()
				local id = world.buildingId("Mid")
				local before = world.buildingCenter(id)
				blast(world, id)
				expect(proxyIsHidden(world.proxy(id))).toBe(true)
				world.fastForward(RESTORE + 1)
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(proxyIsVisible(world.proxy(id))).toBe(true)
				expect(world.buildingCenter(id).Y).toBe(before.Y)
				expect(world.pieceCount(id)).toBe(0)
			end
		)
	end)

	t.describe("큰 건물은 시간을 나눠 만든다(TimeSlicer)", function()
		local HIGH_PIECES = 540 -- 52x52 20층: 둘레 26 + 코어 1 = 27 × 20

		t.test(
			"High: 첫 호출에서는 일부만, 양보할 때마다 PiecesPerSlice 씩 더, 다 만들면 프록시가 숨겨진다",
			function()
				local world = newWorld()
				local id = world.buildingId("High")
				expect(world.siteInfo(id).PieceCount).toBe(HIGH_PIECES)
				local yields0 = world.yieldAttempts
				blast(world, id)
				local info = world.siteInfo(id)
				expect(info.State).toBe("Fracturing")
				expect(world.pieceCount(id)).toBeGreaterThan(0)
				expect(world.pieceCount(id)).toBeLessThan(info.AliveCount)
				expect(world.pieceCount(id)).toBeLessThanOrEqual(FRACTURE.PiecesPerSlice)
				expect(proxyIsVisible(world.proxy(id))).toBe(true) -- 마지막 조각을 만든 뒤에야 숨긴다
				expect(world.D.getFracturedCount()).toBe(1)
				world.stepDestruction(1)
				info = world.siteInfo(id)
				expect(info.State).toBe("Fractured")
				expect(world.representedPieceCount(id)).toBe(info.AliveCount)
				expect(proxyIsHidden(world.proxy(id))).toBe(true)
				expect(world.yieldAttempts - yields0).toBe(math.floor(HIGH_PIECES / FRACTURE.PiecesPerSlice))
				local counters = world.D.getCounters()
				expect(counters.JobsQueued).toBe(1)
				expect(counters.JobsDropped).toBe(0)
			end
		)

		t.test(
			"조각 수가 ImmediateMaxPieces 이하면 같은 호출 안에서 양보 없이 다 만든다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid") -- 114 <= 150
				local yields0 = world.yieldAttempts
				blast(world, id)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.representedPieceCount(id)).toBe(world.siteInfo(id).AliveCount)
				expect(world.yieldAttempts).toBe(yields0)
				expect(world.D.getCounters().JobsQueued).toBe(0)
				expect(114).toBeLessThanOrEqual(FRACTURE.ImmediateMaxPieces)
			end
		)

		t.test(
			"분할 중 추가 피해는 논리 상태에 즉시 반영되고 아직 안 만든 조각은 만들지 않는다",
			function()
				local world = newWorld()
				local id = world.buildingId("High")
				local manifest = manifestOf(world, id)
				local index = BuildingManifest.index(manifest)
				blast(world, id) -- 밑동: 분할 시작
				local before = world.siteInfo(id)
				expect(before.State).toBe("Fracturing")
				-- 꼭대기 층(아직 안 만든 조각)을 뜯는다
				local topLocal = { x = 0, y = manifest.Size.y - 6, z = -24 } -- 북쪽 벽의 꼭대기 층
				blastAt(world, id, topLocal, 8)
				local after = world.siteInfo(id)
				expect(after.AliveCount).toBeLessThan(before.AliveCount) -- 논리 상태는 즉시
				expect(after.State).toBe("Fracturing")
				local doomed = PieceSelect.byBlast(index, nil, topLocal, 8, 100000)
				expect(#doomed).toBeGreaterThan(0)
				for _, hit in doomed do
					expect(world.representedPieces(id, manifest)[manifest.Pieces[hit.Index].Name]).toBeNil()
				end
				world.stepDestruction(1)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.representedPieceCount(id)).toBe(world.siteInfo(id).AliveCount)
				local present = world.representedPieces(id, manifest)
				for _, hit in doomed do
					expect(present[manifest.Pieces[hit.Index].Name]).toBeNil()
				end
			end
		)

		t.test("분할 중에 복구하면 낡은 작업은 더 만들지 않는다(Epoch)", function()
			local world = newWorld()
			local id = world.buildingId("High")
			blast(world, id)
			expect(world.siteInfo(id).State).toBe("Fracturing")
			expect(world.D.restoreSite(id)).toBe(true)
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(world.pieceCount(id)).toBe(0)
			expect(proxyIsVisible(world.proxy(id))).toBe(true)
			world.stepDestruction(2)
			expect(world.pieceCount(id)).toBe(0)
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(#piecesRoot(world):GetChildren()).toBe(0)
			expect(proxyIsVisible(world.proxy(id))).toBe(true)
		end)

		t.test(
			"복구된 큰 건물의 조각은 삭제 작업(PiecesPerSlice 씩)으로 나눠 지우고 그동안 살아 있는 조각은 0 이다",
			function()
				local world = newWorld()
				local id = world.buildingId("High")
				blast(world, id)
				world.stepDestruction(1)
				local count = world.pieceCount(id)
				local folder = piecesRoot(world):FindFirstChild(id)
				local yields0 = world.yieldAttempts
				expect(world.D.restoreSite(id)).toBe(true)
				expect(folder.Parent).toBeNil()
				expect(#piecesRoot(world):GetChildren()).toBe(0)
				world.stepDestruction(1)
				expect(world.isDestroyed(folder)).toBe(true)
				expect(world.yieldAttempts - yields0).toBeGreaterThanOrEqual(
					math.floor(count / FRACTURE.PiecesPerSlice) - 1
				)
				blast(world, id) -- 다시 부수면 새 폴더로 분할된다
				expect(world.siteInfo(id).State).toBe("Fracturing")
				expect(world.pieceCount(id)).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("파괴된 건물은 30분 뒤 원상 복구한다", function()
		t.test(
			"정확히 1800초에 전체 원상(조각 삭제·프록시 복원·Alive 초기화)이고 29분 59초에는 그대로다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				blast(world, id)
				expect(world.siteInfo(id).AliveCount).toBeLessThan(world.siteInfo(id).PieceCount)
				world.fastForward(RESTORE - 1) -- 29분 59초
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(proxyIsHidden(world.proxy(id))).toBe(true)
				expect(#world.restoredSignals()).toBe(0)
				world.fastForward(1) -- 30분 정각(경계 포함)
				local info = world.siteInfo(id)
				expect(info.State).toBe("Intact")
				expect(info.AliveCount).toBe(info.PieceCount)
				expect(info.StandingRatio).toBe(1)
				expect(info.RestoreAt).toBeNil()
				expect(world.pieceCount(id)).toBe(0)
				expect(proxyIsVisible(world.proxy(id))).toBe(true)
				expect(world.proxy(id).Transparency).toBe(0)
				expect(#world.restoredSignals()).toBe(1)
				expect(world.restoredSignals()[1].SiteId).toBe(id)
				expect(world.D.getCounters().Restores).toBe(1)
				expect(world.D.getFracturedCount()).toBe(0)
			end
		)

		t.test("추가 피해는 복구 시각을 늘리지 않는다(첫 피해 + 1800 에 복구)", function()
			local world = newWorld()
			local id = world.buildingId("Mid")
			blast(world, id)
			local restoreAt = world.siteInfo(id).RestoreAt
			world.fastForward(600)
			blastAt(world, id, { x = 0, y = 6, z = -18 }, 6) -- 600 초 뒤 북쪽 벽 아래를 또 맞는다
			expect(#world.removedSignals()).toBe(2)
			expect(world.siteInfo(id).RestoreAt).toBe(restoreAt)
			world.fastForward(RESTORE - 600 - 1)
			expect(world.siteInfo(id).State).toBe("Fractured")
			world.fastForward(1)
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(world.serverTime).toBeGreaterThanOrEqual(restoreAt)
		end)

		t.test("다른 건물은 영향이 없다: 각자의 첫 피해 시각으로 따로 복구된다", function()
			local world = newWorld()
			local a, b = world.buildingId("House"), world.buildingId("Low")
			blast(world, a)
			world.fastForward(100)
			blast(world, b)
			expect(proxyIsVisible(world.proxy(world.buildingId("Mid")))).toBe(true) -- 안 맞은 건물
			expect(world.siteInfo(world.buildingId("Mid")).State).toBe("Intact")
			world.fastForward(RESTORE - 100) -- a 는 정각, b 는 1700 초째
			expect(world.siteInfo(a).State).toBe("Intact")
			expect(world.siteInfo(b).State).toBe("Fractured")
			world.fastForward(100)
			expect(world.siteInfo(b).State).toBe("Intact")
		end)

		t.test(
			"복구 뒤 다시 부수면 새로 분할되고 복구 시각도 새로 정해진다(재분할)",
			function()
				local world = newWorld()
				local id = world.buildingId("House")
				blast(world, id)
				local firstFolder = piecesRoot(world):FindFirstChild(id)
				world.fastForward(RESTORE)
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(world.isDestroyed(firstFolder)).toBe(true)
				local at = world.serverTime
				blast(world, id)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.pieceCount(id)).toBeGreaterThan(0)
				expect(piecesRoot(world):FindFirstChild(id)).never.toBe(firstFolder)
				expect(world.siteInfo(id).RestoreAt).toBeNear(at + RESTORE, 1e-6)
				expect(proxyIsHidden(world.proxy(id))).toBe(true)
				expect(world.D.getCounters().Fractures).toBe(2)
			end
		)

		t.test("Debug.Destruction.RestoreTimeScale 은 복구 시간에 곱한다(0.01 → 18초)", function()
			local world = newWorld({
				Debug = function(section)
					section.Destruction.RestoreTimeScale = 0.01
				end,
			})
			local id = world.buildingId("House")
			local at = world.serverTime
			blast(world, id)
			expect(world.siteInfo(id).RestoreAt).toBeNear(at + 18, 1e-6)
			world.fastForward(17)
			expect(world.siteInfo(id).State).toBe("Fractured")
			world.fastForward(1)
			expect(world.siteInfo(id).State).toBe("Intact")
		end)

		t.test("RestoreTimeScale 이 비정상(0·음수)이면 1 로 본다", function()
			local world = newWorld({
				Debug = function(section)
					section.Destruction.RestoreTimeScale = -5
				end,
			})
			local id = world.buildingId("House")
			local at = world.serverTime
			blast(world, id)
			expect(world.siteInfo(id).RestoreAt).toBeNear(at + RESTORE, 1e-6)
		end)

		t.test("Debug.Destruction.Disabled 면 모든 피해 입력을 무시한다", function()
			local world = newWorld({
				Debug = function(section)
					section.Destruction.Disabled = true
				end,
			})
			local id = world.buildingId("House")
			blast(world, id)
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(world.pieceCount(id)).toBe(0)
			expect(world.D.getCounters().BlastIgnored.Disabled).toBe(1)
			expect(#world.removedSignals()).toBe(0)
		end)
	end)

	t.describe("분할 상한: 넘으면 가장 오래된 것부터 즉시 복구한다", function()
		t.test(
			"MaxFracturedBuildings: 3번째를 부수면 가장 오래된 첫 건물이 즉시 원상이 된다",
			function()
				local world = newWorld({
					Destruction = function(section)
						section.Fracture.MaxFracturedBuildings = 2
					end,
				})
				local first, second, third = world.buildingId("House"), world.buildingId("Low"), world.buildingId("Mid")
				blast(world, first)
				world.advance(1)
				blast(world, second)
				world.advance(1)
				expect(world.D.getFracturedCount()).toBe(2)
				blast(world, third)
				expect(world.siteInfo(first).State).toBe("Intact")
				expect(world.pieceCount(first)).toBe(0)
				expect(proxyIsVisible(world.proxy(first))).toBe(true)
				expect(world.siteInfo(second).State).toBe("Fractured")
				expect(world.siteInfo(third).State).toBe("Fractured")
				expect(world.D.getFracturedCount()).toBe(2)
				expect(world.D.getCounters().Evictions).toBe(1)
				expect(world.restoredSignals()[1].SiteId).toBe(first)
			end
		)

		t.test(
			"MaxLivePieces: 조각 수 합계가 넘으면 방금 부순 것 빼고 오래된 순으로 복구하고, 혼자서 넘는 건물은 남긴다",
			function()
				local world = newWorld({
					Destruction = function(section)
						section.Fracture.MaxLivePieces = 120
					end,
				})
				local house, low, mid, high =
					world.buildingId("House"),
					world.buildingId("Low"),
					world.buildingId("Mid"),
					world.buildingId("High")
				blast(world, house) -- 14
				world.advance(1)
				blast(world, low) -- +33 = 47
				world.advance(1)
				blast(world, mid) -- +114 = 161 > 120: House(14) 복구해도 147 > 120 → Low 도 복구
				expect(world.siteInfo(house).State).toBe("Intact")
				expect(world.siteInfo(low).State).toBe("Intact")
				expect(world.siteInfo(mid).State).toBe("Fractured")
				expect(world.D.getCounters().Evictions).toBe(2)
				blast(world, high) -- 540 혼자서 120 을 넘어도 방금 부순 것은 남는다(Mid 만 복구)
				expect(world.siteInfo(high).State).toBe("Fracturing")
				expect(world.siteInfo(mid).State).toBe("Intact")
				expect(world.D.getFracturedCount()).toBe(1)
			end
		)

		t.test(
			"작업 큐가 가득 차면 논리 상태만 반영하고 파트는 없다가 다음 피해 때 다시 시도한다",
			function()
				local world = newWorld({
					Destruction = function(section)
						section.Fracture.ImmediateMaxPieces = 10 -- House 말고 모두 시간 분할 대상
						section.Fracture.MaxQueuedJobs = 1
					end,
				})
				local high, mid, low = world.buildingId("High"), world.buildingId("Mid"), world.buildingId("Low")
				blast(world, high) -- 작업 스레드가 가져가 실행 중
				blast(world, mid) -- 큐에 1개
				blast(world, low) -- 큐가 가득: 버려진다
				expect(world.D.getCounters().JobsDropped).toBe(1)
				local lowInfo = world.siteInfo(low)
				expect(lowInfo.State).toBe("Intact") -- 조각이 없는 채
				expect(lowInfo.AliveCount).toBeLessThan(lowInfo.PieceCount) -- 논리 상태는 반영됐다
				expect(world.pieceCount(low)).toBe(0)
				expect(proxyIsVisible(world.proxy(low))).toBe(true)
				world.stepDestruction(2)
				expect(world.siteInfo(high).State).toBe("Fractured")
				expect(world.siteInfo(mid).State).toBe("Fractured")
				blast(world, low, 16) -- 다음 피해: 이번에는 큐가 비어 있다
				expect(world.siteInfo(low).State).never.toBe("Intact")
				world.stepDestruction(1)
				expect(world.siteInfo(low).State).toBe("Fractured")
				expect(world.representedPieceCount(low)).toBe(world.siteInfo(low).AliveCount)
				expect(proxyIsHidden(world.proxy(low))).toBe(true)
			end
		)
	end)

	t.describe("맵 재생성과 수명주기", function()
		t.test(
			"Ready 재발화(맵 재생성): 이전 조각이 모두 사라지고 새 프록시가 보이며 복구 계획도 비워진다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				blast(world, id)
				local oldProxy = world.proxy(id)
				expect(world.pieceCount(id)).toBeGreaterThan(0)
				world.regenerateBuildings()
				expect(world.pieceCount(id)).toBe(0)
				expect(#piecesRoot(world):GetChildren()).toBe(0)
				local newProxy = world.proxy(id)
				expect(newProxy).never.toBe(oldProxy)
				expect(proxyIsVisible(newProxy)).toBe(true)
				local info = world.siteInfo(id)
				expect(info.State).toBe("Intact")
				expect(info.RestoreAt).toBeNil()
				expect(world.D.getFracturedCount()).toBe(0)
				blast(world, id) -- 새 사이트는 새 프록시를 숨긴다
				expect(proxyIsHidden(newProxy)).toBe(true)
				world.fastForward(RESTORE)
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(proxyIsVisible(newProxy)).toBe(true)
			end
		)

		t.test("맵 생성이 실패하면(Ready false) 사이트를 비운다", function()
			local world = newWorld()
			blast(world, world.buildingId("Mid"))
			world.fakes.MapService.Ready:Fire(false)
			expect(world.D.isReady()).toBe(false)
			expect(world.siteInfo(world.buildingId("Mid"))).toBeNil()
			expect(world.pieceCount(world.buildingId("Mid"))).toBe(0)
			world.explode({ Position = Vector3.new(-300, 30, 300), Radius = 16 }) -- 사이트가 없으니 조용히 무시
			expect(#world.removedSignals()).toBe(1) -- 위 blast 의 것만
		end)

		t.test("프록시가 없는 건물도 사이트는 만든다(숨길 프록시가 없을 뿐)", function()
			local world = newWorld()
			world.proxy(world.buildingId("House")):Destroy()
			world.D.Init(world.ctx)
			world.D.Start(world.ctx)
			local id = world.buildingId("House")
			expect(world.siteInfo(id).State).toBe("Intact")
			blast(world, id)
			expect(world.siteInfo(id).State).toBe("Fractured")
			expect(world.pieceCount(id)).toBeGreaterThan(0)
			expect(world.warned("프록시")).toBe(true)
		end)

		t.test(
			"Heartbeat 연결은 1개이고, Init 을 다시 불러도 겹치지 않으며 입력이 두 번 처리되지 않는다",
			function()
				local without = newWorld(nil, nil, {
					"FactionService",
					"RelationService",
					"CombatService",
					"VehicleService",
					"ProjectileService",
					"BaseService",
				})
				local world = newWorld()
				expect(world.RunService.Heartbeat:Count() - without.RunService.Heartbeat:Count()).toBe(1)
				local beats = world.RunService.Heartbeat:Count()
				world.D.Init(world.ctx)
				expect(world.RunService.Heartbeat:Count()).toBe(beats)
				expect(world.D.isReady()).toBe(false) -- Init 은 사이트를 비운다
				world.D.Start(world.ctx)
				expect(world.D.isReady()).toBe(true)
				blast(world, world.buildingId("House"))
				expect(#world.removedSignals()).toBe(1)
				expect(world.D.getCounters().PiecesRemoved).toBe(world.removedSignals()[1].Removed)
			end
		)

		t.test(
			"Init 을 다시 불러도 작업 스레드는 하나이고 낡은 분할 작업은 조용히 끝난다",
			function()
				local world = newWorld()
				local id = world.buildingId("High")
				blast(world, id)
				expect(world.siteInfo(id).State).toBe("Fracturing")
				world.D.Init(world.ctx) -- 사이트·큐·작업 토큰을 새로 한다
				world.D.Start(world.ctx)
				world.stepDestruction(2)
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(world.pieceCount(id)).toBe(0)
				expect(#piecesRoot(world):GetChildren()).toBe(0)
				expect(#world.taskErrors).toBe(0)
				blast(world, id) -- 새 작업 스레드가 정상 동작한다
				world.stepDestruction(2)
				expect(world.siteInfo(id).State).toBe("Fractured")
			end
		)

		t.test(
			"MonsterService·ProjectileService·BaseService 가 없으면 그 입력만 건너뛰고 나머지는 동작한다",
			function()
				local world = ServiceWorld.new({
					services = {
						"FactionService",
						"RelationService",
						"CombatService",
						"VehicleService",
						"DestructionService",
					},
					destruction = true,
					overrides = { MonsterService = false },
				})
				expect(world.Services.MonsterService).toBeNil()
				expect(world.Services.BaseService).toBeNil()
				expect(world.init()).toBeNil()
				expect(world.start()).toBeNil()
				expect(world.Services.DestructionService.isReady()).toBe(true)
				world.explode({ Position = world.buildingCenter(world.buildingId("House")), Radius = TINY }) -- 가짜 Exploded 신호
				expect(world.siteInfo(world.buildingId("House")).State).toBe("Fractured")
			end
		)
	end)
end
