--!nonstrict
-- DestructionService 실제 모델 훅 시뮬레이션 스펙(실제 DestructionService·SiteBuilder·PieceFactory 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.7(manifest 출처)·§3.10·§9.2, 결정 D-220, docs/MANIFEST_FORMAT.md §4.
-- 사양 문장: "지금은 플레이스홀더 건물을 박스 조각 격자로 만들되, 같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다."
--   Models/Buildings/<이름> 이 있으면 Manifest(StringValue, JSON)를 읽어 그 조각 파트를 복제한다(이름·크기·자세는 manifest 기준, 건물 크기는 계획이 아니라 manifest.Size) ·
--   없거나(모델·Manifest 없음)·JSON 이 깨졌거나·검증에 실패하면 경고 후 플레이스홀더로 폴백한다(ManifestFallbacks) · 템플릿에 파트가 빠진 조각은 그 조각만 플레이스홀더 · 같은 모델은 한 번만 읽는다 · 구조물도 교체된다.
-- 실제 모델 manifest "Big": 40x40, 2층 × 10(조각 2 × (둘레 10 + 코어 1) = 22 — 플레이스홀더 Low(24x24, 3층 33조각)와 다르다). 건물 Low 는 중심 (-300, -300), Yaw 90.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local DestructionWorld = require("../../support/DestructionWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Destruction")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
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
	local BIG =
		BuildingManifest.generateBox(Cfg.Grid, { Name = "Big", Width = 40, Depth = 40, Floors = 2, FloorHeight = 10 })
	local PLACEHOLDER_LOW = BuildingManifest.pieceCount(
		Cfg.Grid,
		{ Name = "CityLow", Width = 24, Depth = 24, Floors = 3, FloorHeight = 12 }
	)

	-- prepare(world) 는 서비스가 Init 하기 전(모델·Data 교체)에 부른다
	local function newWorld(prepare, destruction)
		local world = ServiceWorld.new({ services = SERVICES, destruction = destruction or true })
		if prepare ~= nil then
			prepare(world)
		end
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		return world
	end

	local function withModel(world, manifest, o)
		world.installBuildingModel("Big", manifest or BIG, o)
		world.useBuildingModel("CityLow", "Big")
	end

	local function lowPose(world)
		local record = world.buildingRecord(world.buildingId("Low"))
		return { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
	end

	local function breakOne(world)
		local id = world.buildingId("Low")
		world.explode({ Position = world.buildingCenter(id), Radius = 2 }) -- 가운데 코어
		return id
	end

	local function twinWorld(prepare)
		local list = {
			DestructionWorld.building({
				Id = "Low1",
				Kind = "CityLow",
				X = 500,
				Z = 500,
				Yaw = 0,
				W = 24,
				D = 24,
				Floors = 3,
				FloorHeight = 12,
			}, 8),
			DestructionWorld.building({
				Id = "Low2",
				Kind = "CityLow",
				X = 700,
				Z = 500,
				Yaw = 90,
				W = 24,
				D = 24,
				Floors = 3,
				FloorHeight = 12,
			}, 8),
		}
		return newWorld(prepare, { buildings = list })
	end

	t.describe("Models/Buildings/<이름> 이 있으면 그 manifest 와 조각 파트를 쓴다", function()
		t.test(
			"조각 수·이름은 manifest 이고 조각은 템플릿 파트(MeshPart)의 복제이며 템플릿은 그대로 남는다",
			function()
				local world = newWorld(withModel)
				local id = world.buildingId("Low")
				local info = world.siteInfo(id)
				expect(info.PieceCount).toBe(#BIG.Pieces)
				expect(info.PieceCount).never.toBe(PLACEHOLDER_LOW)
				expect(world.D.getCounters().ManifestFallbacks).toBe(0)
				breakOne(world)
				local folder = world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(id)
				local template = world.ServerStorage.Models.Buildings.Big
				local checked = 0
				for _, piece in BIG.Pieces do
					local part = folder:FindFirstChild(piece.Name)
					if part ~= nil then
						checked += 1
						expect(part.ClassName).toBe("MeshPart") -- 템플릿 클래스 그대로(플레이스홀더는 Part)
						expect(part).never.toBe(template:FindFirstChild(piece.Name)) -- 복제본
						expect(part.Size.X).toBeNear(piece.Size.x, 1e-6) -- 크기는 manifest 기준
						expect(part.Size.Y).toBeNear(piece.Size.y, 1e-6)
						expect(part.Size.Z).toBeNear(piece.Size.z, 1e-6)
					end
				end
				expect(checked).toBe(world.siteInfo(id).AliveCount)
				expect(checked).toBeGreaterThan(0)
				for _, piece in BIG.Pieces do
					expect(template:FindFirstChild(piece.Name).Parent).toBe(template) -- 템플릿 파트는 건드리지 않았다
				end
			end
		)

		t.test(
			"조각 자세 = 건물 월드 자세 × 모델 안 위치(Yaw 90 건물): 공통 설정(앵커·충돌·태그·속성)도 같다",
			function()
				local world = newWorld(withModel)
				local id = breakOne(world)
				local pose = lowPose(world)
				local folder = world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(id)
				for _, piece in BIG.Pieces do
					local part = folder:FindFirstChild(piece.Name)
					if part ~= nil then
						local expected = BuildingManifest.toWorld(pose, piece.Center)
						expect(part.CFrame.Position.X).toBeNear(expected.x, 1e-6)
						expect(part.CFrame.Position.Y).toBeNear(expected.y, 1e-6)
						expect(part.CFrame.Position.Z).toBeNear(expected.z, 1e-6)
						expect(part.Anchored).toBe(true)
						expect(part.CanCollide).toBe(Cfg.Fracture.PieceCanCollide)
						expect(part.CanQuery).toBe(true)
						expect(part.CanTouch).toBe(false)
						expect(part.CastShadow).toBe(Cfg.Fracture.PieceCastShadow)
						expect(world.CollectionService:HasTag(part, Names.Tag.BuildingPiece)).toBe(true)
						expect(part:GetAttribute(Names.Attr.BuildingId)).toBe(id)
					end
				end
			end
		)

		t.test(
			"건물 크기는 계획이 아니라 manifest.Size 가 정한다: 계획 발자국 밖(manifest 안) 조각도 폭발에 맞는다",
			function()
				local world = newWorld(withModel)
				local id = world.buildingId("Low") -- 계획 24x24(반 12), manifest 40x40(반 20)
				local pose = lowPose(world)
				local wall = BIG.Pieces[3] -- 북쪽 벽 중앙쯤(로컬 z = -18, 계획 반 12 밖)
				expect(math.abs(wall.Center.z)).toBeGreaterThan(12)
				local at = BuildingManifest.toWorld(pose, { x = wall.Center.x, y = wall.Center.y, z = wall.Center.z })
				world.explode({ Position = Vector3.new(at.x, at.y, at.z), Radius = 1.5 })
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.removedSignals()[1].Removed).toBeGreaterThanOrEqual(1)
				expect(world.pieces(id)[wall.Name]).toBeNil()
			end
		)

		t.test("같은 모델을 쓰는 건물이 둘이어도 manifest 는 한 번만 읽는다", function()
			local decodes = 0
			local world = twinWorld(function(w)
				withModel(w)
				local original = w.HttpService.JSONDecode
				w.HttpService.JSONDecode = function(self, text)
					decodes += 1
					return original(self, text)
				end
			end)
			expect(decodes).toBe(1)
			expect(world.siteInfo("Low1").PieceCount).toBe(#BIG.Pieces)
			expect(world.siteInfo("Low2").PieceCount).toBe(#BIG.Pieces)
		end)

		t.test("복구하면 복제한 조각은 사라지고 템플릿·프록시는 원상이다", function()
			local world = newWorld(withModel)
			local id = breakOne(world)
			expect(world.pieceCount(id)).toBeGreaterThan(0)
			world.fastForward(Cfg.RestoreSeconds)
			expect(world.pieceCount(id)).toBe(0)
			expect(world.proxy(id).Transparency).toBe(0)
			expect(#world.ServerStorage.Models.Buildings.Big:GetChildren()).toBe(#BIG.Pieces + 1) -- 파트 + Manifest
		end)

		t.test("기지 구조물도 같은 방식으로 교체된다(Data.Structures)", function()
			local world = newWorld(function(w)
				w.installBuildingModel("Big", BIG)
				w.load("Shared/Data/BuildingModels").Structures.Hq = { Source = "Model", ModelName = "Big" }
			end)
			local hq = "BaseA/Hq"
			expect(world.siteInfo(hq).PieceCount).toBe(#BIG.Pieces)
			world.Services.BaseService.damageStructure(hq, 2000, { Kind = "Heavy" })
			local folder = world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(hq)
			expect(#folder:GetChildren()).toBe(world.siteInfo(hq).AliveCount)
			for _, part in folder:GetChildren() do
				expect(part.ClassName).toBe("MeshPart")
				expect(part:GetAttribute(Names.Attr.StructureId)).toBe(hq)
			end
		end)
	end)

	t.describe(
		"없거나 검증에 실패하면 경고하고 플레이스홀더로 폴백한다(ManifestFallbacks)",
		function()
			local function badVersion()
				local bad = table.clone(BIG)
				bad.Version = 2
				return bad
			end

			local function floating()
				local bad = BuildingManifest.generateBox(
					Cfg.Grid,
					{ Name = "Big", Width = 40, Depth = 40, Floors = 2, FloorHeight = 10 }
				)
				bad.Pieces[#bad.Pieces].SupportedBy = {} -- 위층 조각이 받침 없이 떠 있다(검증 실패)
				return bad
			end

			local cases = {
				{
					name = "모델이 없다",
					prepare = function(world)
						world.useBuildingModel("CityLow", "Missing")
					end,
				},
				{
					name = "Manifest(StringValue)가 없다",
					prepare = function(world)
						withModel(world)
						world.ServerStorage.Models.Buildings.Big:FindFirstChild("Manifest"):Destroy()
					end,
				},
				{
					name = "JSON 이 깨졌다",
					prepare = function(world)
						world.installBuildingModel("Big", "{ not json")
						world.useBuildingModel("CityLow", "Big")
					end,
				},
				{
					name = "Version 이 다르다",
					prepare = function(world)
						withModel(world, badVersion())
					end,
				},
				{
					name = "받침 없이 떠 있는 조각이 있다",
					prepare = function(world)
						withModel(world, floating())
					end,
				},
			}
			for _, case in cases do
				t.test(
					case.name .. ": 경고 후 플레이스홀더(Part)로 만들고 ManifestFallbacks 를 센다",
					function()
						local world = newWorld(case.prepare)
						local id = world.buildingId("Low")
						expect(world.D.getCounters().ManifestFallbacks).toBe(1)
						expect(world.warned("건물 모델")).toBe(true)
						expect(world.siteInfo(id).PieceCount).toBe(PLACEHOLDER_LOW) -- 계획 크기의 박스 격자
						breakOne(world)
						local folder = world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(id)
						for _, part in folder:GetChildren() do
							expect(part.ClassName).toBe("Part")
						end
						expect(world.representedPieceCount(id)).toBe(world.siteInfo(id).AliveCount)
						expect(world.D.isReady()).toBe(true)
					end
				)
			end

			t.test("폴백도 모델당 한 번만 읽고(경고 한 번) 건물마다 센다", function()
				local decodes = 0
				local world = twinWorld(function(w)
					w.installBuildingModel("Big", badVersion())
					w.useBuildingModel("CityLow", "Big")
					local original = w.HttpService.JSONDecode
					w.HttpService.JSONDecode = function(self, text)
						decodes += 1
						return original(self, text)
					end
				end)
				expect(decodes).toBe(1)
				expect(world.D.getCounters().ManifestFallbacks).toBe(2)
				local warnings = 0
				for _, text in world.warnings do
					if string.find(text, "건물 모델", 1, true) ~= nil then
						warnings += 1
					end
				end
				expect(warnings).toBe(1)
			end)

			t.test(
				"템플릿에 파트가 빠진 조각은 그 조각만 플레이스홀더로 만든다(manifest 는 유효)",
				function()
					local world = newWorld(function(w)
						withModel(w, BIG, { parts = false }) -- Manifest 만 있고 조각 파트는 없다
					end)
					local id = world.buildingId("Low")
					expect(world.D.getCounters().ManifestFallbacks).toBe(0)
					expect(world.siteInfo(id).PieceCount).toBe(#BIG.Pieces)
					breakOne(world)
					local folder = world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(id)
					local checked = 0
					for _, piece in BIG.Pieces do
						local part = folder:FindFirstChild(piece.Name)
						if part ~= nil then
							checked += 1
							expect(part.ClassName).toBe("Part")
							expect(part.Size.X).toBeNear(piece.Size.x, 1e-6) -- 크기는 manifest 조각 기준
							expect(part.Size.Z).toBeNear(piece.Size.z, 1e-6)
						end
					end
					expect(checked).toBe(world.siteInfo(id).AliveCount)
				end
			)
		end
	)
end
