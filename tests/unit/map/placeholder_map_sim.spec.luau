--!nonstrict
-- 플레이스홀더·맵 도우미 단독 시뮬레이션 스펙(3b, D-072, 계약 stage-3b §3.8). 실제 Placeholder·ModelFactory·MapBuilder·TerrainWriter 소스를
-- ServiceWorld 의 가짜 세계(가짜 Instance·태그·Terrain)에서 그대로 돌린다. 서비스 전체 흐름은 mapservice_sim.spec, 실패·변이는 다른 스펙이 본다.
--   · Placeholder: ShowLabel=false 면 이름표 없음, buildPart 가 단일 Part(원기둥은 길이 축 X)를 만든다
--   · ModelFactory.hasReal / MapBuilder: 에셋 ID 별로 단일 Part ↔ 실제 모델 복제, .Parent 는 마지막, 폴더·속성·태그·진행률
--   · TerrainWriter: 연산을 FillBlock/WriteVoxels 로 옮기고, 실패·느린 호출·역할 코드 오류를 알린다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Enum = MapWorld.Enum
	local expect = t.expect

	local function newWorld(opts)
		opts = opts or {}
		opts.services = {} -- 서비스는 로드하지 않는다
		opts.scheduler = true
		return ServiceWorld.new(opts)
	end

	local function box(size, showLabel)
		return { Label = "시험 상자", Shape = "Box", Size = size or { 4, 5, 6 }, ShowLabel = showLabel }
	end
	local function cylinder(showLabel)
		return { Label = "시험 원기둥", Shape = "Cylinder", Size = { 4, 20, 4 }, ShowLabel = showLabel }
	end

	----------------------------------------------------------------------
	-- Placeholder
	----------------------------------------------------------------------
	t.describe("Placeholder.build: ShowLabel", function()
		local world = newWorld()
		local Placeholder = world.load("Shared/Util/Placeholder")

		t.test(
			"ShowLabel = false 인 에셋은 Labels 가 켜져 있어도 이름표(BillboardGui)를 만들지 않는다",
			function()
				local model = Placeholder.build("A", box({ 4, 5, 6 }, false), { Labels = true })
				expect(model:FindFirstChild("Body"):FindFirstChild("Nameplate")).toBeNil()
			end
		)

		t.test(
			"ShowLabel 을 생략하거나 true 면 기존처럼 이름표가 붙는다(기존 에셋 동작 불변)",
			function()
				for _, showLabel in { "생략", true } do
					local spec = box({ 4, 5, 6 }, if showLabel == "생략" then nil else showLabel)
					local nameplate = Placeholder.build("A", spec):FindFirstChild("Body"):FindFirstChild("Nameplate")
					expect(nameplate).never.toBeNil()
					expect(nameplate.ClassName).toBe("BillboardGui")
					expect(world.CollectionService:HasTag(nameplate, "PlaceholderNameplate")).toBe(true)
					expect(nameplate.Enabled).toBe(false)
					expect(nameplate.MaxDistance).toBe(150)
					expect(nameplate:FindFirstChild("Text").TextSize).toBe(12)
					expect(nameplate:FindFirstChild("Text").Text).toBe("시험 상자")
				end
			end
		)

		t.test("Labels = false 면 ShowLabel 과 상관없이 이름표가 없다", function()
			local model = Placeholder.build("A", box(), { Labels = false })
			expect(model:FindFirstChild("Body"):FindFirstChild("Nameplate")).toBeNil()
		end)
	end)

	t.describe("Placeholder.buildPart: 단일 Part", function()
		local world = newWorld()
		local Placeholder = world.load("Shared/Util/Placeholder")

		t.test(
			"Part 하나(Model·Body 두 겹이 아니다): Name = id, 부모 없음, 앵커는 호출한 쪽 책임",
			function()
				local part = Placeholder.buildPart("MapBuilding_X", box({ 13, 15, 13 }, false))
				expect(part.ClassName).toBe("Part")
				expect(part.Name).toBe("MapBuilding_X")
				expect(part.Parent).toBeNil()
				expect(part.Anchored).toBe(false)
				expect(part.Shape).toBe(Enum.PartType.Block)
				expect(part.Size).toEqual(MapWorld.Vector3.new(13, 15, 13))
				expect(#part:GetChildren()).toBe(0)
				expect(part.Material).toBe(Enum.Material.SmoothPlastic)
			end
		)

		t.test(
			"options.Size 가 명세 크기보다 우선하고, 색은 명세 색(없으면 회색)이다",
			function()
				local gray =
					Placeholder.buildPart("A", box({ 4, 5, 6 }, false), { Size = MapWorld.Vector3.new(30, 7, 9) })
				expect(gray.Size).toEqual(MapWorld.Vector3.new(30, 7, 9))
				expect(gray.Color).toEqual(MapWorld.Color3.fromRGB(128, 128, 128))
				local spec = box({ 4, 5, 6 }, false)
				spec.Color = { 70, 70, 70 }
				expect(Placeholder.buildPart("A", spec).Color).toEqual(MapWorld.Color3.fromRGB(70, 70, 70))
			end
		)

		t.test(
			"원기둥: Size = (높이, 지름, 지름) 이고 CFrame.Angles(0, 0, rad 90) 를 곱하면 위로 선다",
			function()
				local part =
					Placeholder.buildPart("MapTree", cylinder(false), { Size = MapWorld.Vector3.new(4, 20, 4) })
				expect(part.Shape).toBe(Enum.PartType.Cylinder)
				expect(part.Size).toEqual(MapWorld.Vector3.new(20, 4, 4))
				local standing = MapWorld.CFrame.new(10, 30, 0) * MapWorld.CFrame.Angles(0, 0, math.rad(90))
				part.CFrame = standing
				expect(part.CFrame.RightVector.Y).toBeNear(1, 1e-9) -- 길이 축(X)이 위
				expect(part.Position.Y).toBeNear(30)
			end
		)

		t.test(
			"이름표는 ShowLabel ~= false 이고 Labels ~= false 일 때만, 글자는 options.Label 이 우선이다",
			function()
				local labeled =
					Placeholder.buildPart("A", box({ 4, 5, 6 }), { Label = "BaseA/Hq", LabelMaxDistance = 123 })
				local nameplate = labeled:FindFirstChild("Nameplate")
				expect(nameplate).never.toBeNil()
				expect(nameplate:FindFirstChild("Text").Text).toBe("BaseA/Hq")
				expect(nameplate.Adornee).toBe(labeled)
				expect(nameplate.MaxDistance).toBe(123)
				expect(
					Placeholder.buildPart("A", box({ 4, 5, 6 })):FindFirstChild("Nameplate"):FindFirstChild("Text").Text
				).toBe("시험 상자")
				expect(Placeholder.buildPart("A", box({ 4, 5, 6 }, false), { Label = "x" }):FindFirstChild("Nameplate")).toBeNil()
				expect(Placeholder.buildPart("A", box({ 4, 5, 6 }), { Labels = false }):FindFirstChild("Nameplate")).toBeNil()
			end
		)
	end)

	t.describe("ModelFactory.hasReal", function()
		t.test(
			"실제 모델이 없으면 false, ServerStorage/Models 또는 ReplicatedStorage/Models 에 같은 이름이 있으면 true",
			function()
				local world = newWorld()
				local ModelFactory = world.load("Shared/ModelFactory")
				expect(ModelFactory.hasReal("MapBuilding_House")).toBe(false)
				expect(ModelFactory.hasReal("등록되지 않은 ID")).toBe(false) -- create 와 달리 오류가 아니다
				world.addRealModel("MapBuilding_House", 1)
				expect(ModelFactory.hasReal("MapBuilding_House")).toBe(true)
				expect(ModelFactory.hasReal("MapTree")).toBe(false)
				local shared = world.newInstance("Folder", "Models")
				shared.Parent = world.ReplicatedStorage
				world.newInstance("Model", "MapTree").Parent = shared
				expect(ModelFactory.hasReal("MapTree")).toBe(true)
			end
		)

		t.test(
			"create 는 그대로다: 실제 모델이 없으면 플레이스홀더 Model, 있으면 복제",
			function()
				local world = newWorld()
				local ModelFactory = world.load("Shared/ModelFactory")
				expect(ModelFactory.create("MapPad_Soldier"):GetAttribute("IsPlaceholder")).toBe(true)
				world.addRealModel("MapPad_Soldier", 2)
				expect(ModelFactory.create("MapPad_Soldier"):GetAttribute("IsPlaceholder")).toBe(false)
			end
		)
	end)

	----------------------------------------------------------------------
	-- MapBuilder
	----------------------------------------------------------------------
	local function builderEnv(world, overrides)
		local env = {
			workspace = world.workspace,
			Config = world.Config,
			Names = world.load("Shared/Names"),
			Assets = world.load("Shared/Assets"),
			ModelFactory = world.load("Shared/ModelFactory"),
			Placeholder = world.load("Shared/Util/Placeholder"),
			CollectionService = world.CollectionService,
			Log = world.load("Shared/Util/Log"),
			progress = {},
			stepped = {},
		}
		env.Progress = function(done, total)
			table.insert(env.progress, { done, total })
		end
		env.Slicer = {
			step = function(_self, count)
				table.insert(env.stepped, count)
			end,
		}
		for key, value in overrides or {} do
			env[key] = value
		end
		return env
	end

	-- 손으로 만든 MapBuildPlan.Result: 건물(상자) · 나무(원기둥) · 기지 구조물(이름표) · 패드(이름표·충돌 없음)
	local function sampleResult()
		local function record(id, name, folder, asset, x, y, z, yaw, size, extra)
			local value = {
				Id = id,
				Name = name,
				Folder = folder,
				Asset = asset,
				Pos = { x = x, y = y, z = z },
				Yaw = yaw,
				Size = size,
				CanCollide = true,
				CastShadow = true,
			}
			for key, item in extra or {} do
				value[key] = item
			end
			return value
		end
		return {
			Folders = { "Buildings", "Buildings/Z1", "Trees", "Trees/G0_0", "Bases", "Bases/BaseA" },
			Records = {
				record(
					"B1",
					"B1",
					"Buildings/Z1",
					"MapBuilding_House",
					10,
					27.5,
					-20,
					90,
					{ x = 13, y = 15, z = 13 },
					{
						Attrs = { BuildingId = "B1" },
						Tags = { "MapBuilding" },
					}
				),
				record("B2", "B2", "Buildings/Z1", "MapBuilding_House", 40, 27.5, -20, 0, { x = 13, y = 15, z = 13 }, {
					Attrs = { BuildingId = "B2" },
					Tags = { "MapBuilding" },
				}),
				record(
					"T1",
					"Tree00001",
					"Trees/G0_0",
					"MapTree",
					5,
					30,
					8,
					0,
					{ x = 4, y = 20, z = 4 },
					{ CastShadow = false }
				),
				record("BaseA/Hq", "Hq", "Bases/BaseA", "MapBase_Hq", 100, 28, 100, 180, { x = 40, y = 16, z = 40 }, {
					Label = "BaseA/Hq",
					Attrs = { BaseId = "BaseA", StructureId = "BaseA/Hq" },
					Tags = { "BaseStructure" },
				}),
				record(
					"BaseA/S1",
					"S1",
					"Bases/BaseA",
					"MapPad_Soldier",
					120,
					20.5,
					90,
					0,
					{ x = 20, y = 1, z = 20 },
					{
						Label = "BaseA/S1",
						Attrs = { BaseId = "BaseA", PadId = "BaseA/S1" },
						Tags = { "BasePad" },
						CanCollide = false,
					}
				),
			},
		}
	end

	t.describe("MapBuilder: 단일 Part", function()
		local world = newWorld()
		local MapBuilder = world.load("Server/Map/MapBuilder")
		local env = builderEnv(world)
		local result = sampleResult()
		local stats = MapBuilder.build(env, result)
		local map = world.workspace:FindFirstChild("Map")

		local function part(path)
			local current = map
			for name in string.gmatch(path, "[^/]+") do
				current = current:FindFirstChild(name)
			end
			return current
		end

		t.test(
			"폴더 6개가 부모부터 만들어지고 파트가 제 폴더에 레코드 이름으로 있다",
			function()
				expect(stats.Parts).toBe(5)
				expect(stats.Folders).toBe(6)
				expect(stats.RealModels).toBe(0)
				for _, path in result.Folders do
					expect(part(path)).never.toBeNil()
					expect(part(path).ClassName).toBe("Folder")
				end
				for _, record in result.Records do
					expect(part(record.Folder .. "/" .. record.Name).ClassName).toBe("Part")
				end
			end
		)

		t.test(
			"Anchored·CanCollide·CastShadow 는 레코드 값, 위치는 Pos, 방향은 Yaw(0 = 북, 90 = 서)",
			function()
				for _, record in result.Records do
					local instance = part(record.Folder .. "/" .. record.Name)
					expect(instance.Anchored).toBe(true)
					expect(instance.CanCollide).toBe(record.CanCollide)
					expect(instance.CastShadow).toBe(record.CastShadow)
					expect(instance.Position.X).toBeNear(record.Pos.x, 1e-9)
					expect(instance.Position.Y).toBeNear(record.Pos.y, 1e-9)
					expect(instance.Position.Z).toBeNear(record.Pos.z, 1e-9)
				end
				expect(part("Buildings/Z1/B1").CFrame.LookVector.X).toBeNear(-1, 1e-9)
				expect(part("Buildings/Z1/B2").CFrame.LookVector.Z).toBeNear(-1, 1e-9)
			end
		)

		t.test("나무는 원기둥이 서 있고(Size = 높이, 지름, 지름) 이름표가 없다", function()
			local tree = part("Trees/G0_0/Tree00001")
			expect(tree.Shape).toBe(Enum.PartType.Cylinder)
			expect(tree.Size).toEqual(MapWorld.Vector3.new(20, 4, 4))
			expect(tree.CFrame.RightVector.Y).toBeNear(1, 1e-9)
			expect(tree:FindFirstChild("Nameplate")).toBeNil()
		end)

		t.test(
			"이름표는 ShowLabel 켜진 에셋(기지 구조물·패드)만, 글자는 레코드 Label",
			function()
				expect(part("Buildings/Z1/B1"):FindFirstChild("Nameplate")).toBeNil()
				expect(part("Bases/BaseA/Hq"):FindFirstChild("Nameplate"):FindFirstChild("Text").Text).toBe("BaseA/Hq")
				expect(part("Bases/BaseA/S1"):FindFirstChild("Nameplate"):FindFirstChild("Text").Text).toBe("BaseA/S1")
			end
		)

		t.test("Attribute 와 태그(CollectionService)가 레코드대로 붙는다", function()
			expect(part("Buildings/Z1/B1"):GetAttribute("BuildingId")).toBe("B1")
			expect(part("Bases/BaseA/Hq"):GetAttribute("StructureId")).toBe("BaseA/Hq")
			expect(part("Bases/BaseA/S1"):GetAttribute("PadId")).toBe("BaseA/S1")
			expect(#world.CollectionService:GetTagged("MapBuilding")).toBe(2)
			expect(#world.CollectionService:GetTagged("BaseStructure")).toBe(1)
			expect(#world.CollectionService:GetTagged("BasePad")).toBe(1)
			expect(world.CollectionService:HasTag(part("Trees/G0_0/Tree00001"), "MapBuilding")).toBe(false)
		end)

		t.test(
			"진행률은 배치마다 (완료, 전체)로 늘고 끝에서 같아지며, 시간 분할은 만든 수만큼 알린다",
			function()
				local last = 0
				for _, entry in env.progress do
					expect(entry[1] > last).toBe(true)
					expect(entry[2]).toBe(5)
					last = entry[1]
				end
				expect(last).toBe(5)
				local sum = 0
				for _, count in env.stepped do
					sum += count
				end
				expect(sum).toBe(5)
			end
		)
	end)

	t.describe("MapBuilder: 배치 단위·마지막 Parent·멱등·오류", function()
		t.test(
			"MaxPartsPerSlice 개씩 배치로 만들고 배치마다 진행률과 시간 분할을 한 번씩 알린다",
			function()
				local world = newWorld()
				local MapBuilder = world.load("Server/Map/MapBuilder")
				local config = { MapBuild = { Parts = { MaxPartsPerSlice = 2 } }, Debug = world.Config.Debug }
				local env = builderEnv(world, { Config = config })
				MapBuilder.build(env, sampleResult())
				expect(env.stepped).toEqual({ 2, 2, 1 })
				expect(env.progress).toEqual({ { 2, 5 }, { 4, 5 }, { 5, 5 } })
			end
		)

		t.test(
			".Parent 는 속성·태그·크기·앵커를 다 정한 마지막에 지정한다(복제 전에 완성된 상태)",
			function()
				local world = newWorld()
				-- Folder 를 만들 때 ChildAdded 에 연결해 "붙는 순간"의 상태를 기록한다
				local newInstance = world.InstanceLib.new
				local snapshots = {}
				local records = {}
				world.InstanceLib.new = function(className)
					local instance = newInstance(className)
					if className == "Folder" then
						instance.ChildAdded:Connect(function(child)
							if child.ClassName == "Part" then
								table.insert(snapshots, {
									name = child.Name,
									anchored = child.Anchored,
									building = child:GetAttribute("BuildingId"),
									tagged = world.CollectionService:HasTag(child, "MapBuilding"),
									nameplate = child:FindFirstChild("Nameplate") ~= nil,
									sized = child.Size.Y,
								})
							end
						end)
					end
					return instance
				end
				local MapBuilder = world.load("Server/Map/MapBuilder")
				records = sampleResult()
				MapBuilder.build(builderEnv(world), records)
				expect(#snapshots).toBe(5)
				for _, snapshot in snapshots do
					expect(snapshot.anchored).toBe(true)
					if snapshot.name == "B1" then
						expect(snapshot.building).toBe("B1")
						expect(snapshot.tagged).toBe(true)
						expect(snapshot.sized).toBe(15)
					elseif snapshot.name == "Hq" then
						expect(snapshot.nameplate).toBe(true) -- 이름표도 Parent 전에 붙어 있다
					end
				end
			end
		)

		t.test(
			"다시 build 하면 이전 Workspace.Map 을 지우고 하나만 남는다(멱등), clear 는 없어도 안전하다",
			function()
				local world = newWorld()
				local MapBuilder = world.load("Server/Map/MapBuilder")
				local env = builderEnv(world)
				MapBuilder.clear(env) -- 없을 때
				MapBuilder.build(env, sampleResult())
				local first = world.workspace:FindFirstChild("Map")
				MapBuilder.build(env, sampleResult())
				local count = 0
				for _, child in world.workspace:GetChildren() do
					if child.Name == "Map" then
						count += 1
					end
				end
				expect(count).toBe(1)
				expect(world.isDestroyed(first)).toBe(true)
				MapBuilder.clear(env)
				expect(world.workspace:FindFirstChild("Map")).toBeNil()
			end
		)

		t.test(
			"레코드의 폴더가 목록에 없거나 폴더의 부모가 먼저 오지 않으면 무엇이 틀렸는지 알려 주며 error",
			function()
				local world = newWorld()
				local MapBuilder = world.load("Server/Map/MapBuilder")
				local result = sampleResult()
				result.Records[1].Folder = "Buildings/없는 구역"
				expect(function()
					MapBuilder.build(builderEnv(world), result)
				end).toThrow("없는 구역")
				local misordered = sampleResult()
				misordered.Folders = { "Buildings/Z1", "Buildings" }
				expect(function()
					MapBuilder.build(builderEnv(world), misordered)
				end).toThrow("부모")
			end
		)
	end)

	t.describe("MapBuilder: 실제 모델 경로(ModelFactory.hasReal)", function()
		t.test(
			"실제 모델이 있는 에셋만 모델로 만들고(크기 조정 없음·BasePart 전부 Anchored), 나머지는 단일 Part 다",
			function()
				local world = newWorld()
				world.addRealModel("MapBuilding_House", 2)
				local MapBuilder = world.load("Server/Map/MapBuilder")
				local env = builderEnv(world)
				local checks = {}
				local hasReal = env.ModelFactory.hasReal
				env.ModelFactory = setmetatable({
					hasReal = function(id)
						checks[id] = (checks[id] or 0) + 1
						return hasReal(id)
					end,
				}, { __index = env.ModelFactory })
				local stats = MapBuilder.build(env, sampleResult())
				expect(stats.RealModels).toBe(2)

				local map = world.workspace:FindFirstChild("Map")
				local house = map:FindFirstChild("Buildings"):FindFirstChild("Z1"):FindFirstChild("B1")
				expect(house.ClassName).toBe("Model")
				expect(house:GetAttribute("IsPlaceholder")).toBe(false)
				for _, descendant in house:GetChildren() do
					expect(descendant.Anchored).toBe(true)
					expect(descendant.CanCollide).toBe(true)
					expect(descendant.Size).toEqual(MapWorld.Vector3.new(4, 1, 2)) -- 에셋 모델의 크기 그대로
				end
				expect(house:FindFirstChild("RealPart1").Position.X).toBeNear(10, 1e-9)
				expect(house:FindFirstChild("RealPart1").Position.Y).toBeNear(27.5, 1e-9)
				expect(house:GetAttribute("BuildingId")).toBe("B1") -- 모델에 속성·태그
				expect(world.CollectionService:HasTag(house, "MapBuilding")).toBe(true)
				expect(map:FindFirstChild("Trees"):FindFirstChild("G0_0"):FindFirstChild("Tree00001").ClassName).toBe(
					"Part"
				)
				expect(map:FindFirstChild("Bases"):FindFirstChild("BaseA"):FindFirstChild("Hq").ClassName).toBe("Part")
				expect(checks.MapBuilding_House).toBe(1) -- 에셋마다 한 번(실행 동안 캐시)
				expect(checks.MapTree).toBe(1)
			end
		)
	end)

	----------------------------------------------------------------------
	-- TerrainWriter
	----------------------------------------------------------------------
	local ROLE_MATERIALS = { [0] = "Air", [1] = "Grass", [2] = "Sand", [3] = "Water" }

	local function terrainEnv(world, overrides)
		local log = {}
		local Log = world.load("Shared/Util/Log")
		Log.setLevel("Debug")
		Log.setSink(function(level, message)
			table.insert(log, { level = level, message = message })
		end)
		local env = {
			workspace = world.workspace,
			Config = world.Config,
			Log = Log,
			log = log,
			RoleMaterials = ROLE_MATERIALS,
			progress = {},
			stepped = {},
			ChunkData = function(op)
				local count = op.Dims.nx * op.Dims.ny * op.Dims.nz
				return { Mat = string.rep("\1", count), Occ = string.rep("\255", count) }
			end,
		}
		env.Progress = function(done, total)
			table.insert(env.progress, { done, total })
		end
		env.Slicer = {
			step = function(_self, cost)
				table.insert(env.stepped, cost)
			end,
		}
		for key, value in overrides or {} do
			env[key] = value
		end
		return env
	end

	local function blockOp(role, x)
		return {
			Kind = "Block",
			Phase = "Surface",
			Role = role,
			Min = { x = x, y = 0, z = 0 },
			Max = { x = x + 8, y = 8, z = 8 },
		}
	end
	local function voxelsOp(x, nx)
		return { Kind = "Voxels", Phase = "Edge", Min = { x = x, y = 0, z = 0 }, Dims = { nx = nx, ny = 2, nz = 2 } }
	end

	t.describe("TerrainWriter", function()
		t.test(
			"Block 은 중심·크기·역할 재질로 FillBlock 하고 Clear 를 먼저 한 번 부른다",
			function()
				local world = newWorld()
				local TerrainWriter = world.load("Server/Map/TerrainWriter")
				local env = terrainEnv(world)
				local stats =
					TerrainWriter.apply(env, { Ops = { blockOp(1, 0), blockOp(2, 8), blockOp(3, 16), blockOp(0, 24) } })
				expect(world.terrain.Calls[1].Kind).toBe("Clear")
				expect(world.terrain:Count("FillBlock")).toBe(4)
				expect(world.terrain.Calls[2].Center).toEqual(MapWorld.Vector3.new(4, 4, 4))
				expect(world.terrain.Calls[2].Size).toEqual(MapWorld.Vector3.new(8, 8, 8))
				local names = {}
				for index = 2, 5 do
					table.insert(names, world.terrain.Calls[index].Material.Name)
				end
				expect(names).toEqual({ "Grass", "Sand", "Water", "Air" })
				expect(stats.Ops).toBe(4)
				expect(stats.Blocks).toBe(4)
				expect(stats.VoxelChunks).toBe(0)
			end
		)

		t.test("ClearBeforeBuild 가 false 면 Clear 하지 않는다", function()
			local world = newWorld()
			local TerrainWriter = world.load("Server/Map/TerrainWriter")
			local terrainConfig = table.clone(world.Config.MapBuild.Terrain)
			terrainConfig.ClearBeforeBuild = false
			local env = terrainEnv(world, { Config = { MapBuild = { Terrain = terrainConfig } } })
			TerrainWriter.apply(env, { Ops = { blockOp(1, 0) } })
			expect(world.terrain.ClearCount).toBe(0)
			expect(world.terrain:Count("FillBlock")).toBe(1)
		end)

		t.test(
			"비용: Block = 1, Voxels = 칸 수 / VoxelCostCells. 진행률은 누적 비용 / 전체 비용, 시간 분할에 비용을 알린다",
			function()
				local world = newWorld()
				local TerrainWriter = world.load("Server/Map/TerrainWriter")
				local cells = world.Config.MapBuild.Terrain.VoxelCostCells
				local env = terrainEnv(world)
				-- Voxels 연산의 칸 수 = nx × 2 × 2 → 비용 = 4 nx / VoxelCostCells
				TerrainWriter.apply(env, { Ops = { blockOp(1, 0), voxelsOp(8, 3), voxelsOp(20, 1) } })
				local voxelCost = (3 * 4 + 1 * 4) / cells
				expect(env.stepped[1]).toBe(1)
				expect(env.stepped[2]).toBeNear(12 / cells, 1e-12)
				expect(env.stepped[3]).toBeNear(4 / cells, 1e-12)
				expect(env.progress[3][1]).toBeNear(1 + voxelCost, 1e-12)
				expect(env.progress[3][2]).toBeNear(1 + voxelCost, 1e-12) -- 끝에서 같다
				expect(env.progress[1][1] < env.progress[2][1]).toBe(true)
			end
		)

		t.test(
			"연산이 실패하면 몇 번째 어떤 연산인지 붙여 error 하고, 뒤 연산은 적용하지 않는다",
			function()
				local world = newWorld({ terrain = { Fail = { [3] = "주입된 실패" } } }) -- 호출 3 = 두 번째 연산
				local TerrainWriter = world.load("Server/Map/TerrainWriter")
				local env = terrainEnv(world)
				local ok, err =
					pcall(TerrainWriter.apply, env, { Ops = { blockOp(1, 0), blockOp(1, 8), blockOp(1, 16) } })
				expect(ok).toBe(false)
				expect(string.find(err, "연산 2/3", 1, true) ~= nil).toBe(true)
				expect(string.find(err, "주입된 실패", 1, true) ~= nil).toBe(true)
				expect(world.terrain:Count("FillBlock")).toBe(1)
				expect(#env.stepped).toBe(1)
			end
		)

		t.test(
			"WriteVoxels 가 경고 기준(VoxelChunkTimeWarnSeconds)보다 오래 걸리면 경고하고 가장 느린 시간을 잰다",
			function()
				local world = newWorld({ terrain = { Delay = 3 } }) -- 시계가 3초 흐른다(기준 2초)
				local TerrainWriter = world.load("Server/Map/TerrainWriter")
				local env = terrainEnv(world)
				local stats = TerrainWriter.apply(env, { Ops = { voxelsOp(0, 2) } })
				expect(stats.SlowestSeconds).toBeGreaterThanOrEqual(3)
				local warned = false
				for _, line in env.log do
					if line.level == "Warn" and string.find(line.message, "오래 걸렸다", 1, true) ~= nil then
						warned = true
					end
				end
				expect(warned).toBe(true)

				local fastWorld = newWorld({ terrain = { Delay = 0.1 } })
				local fastEnv = terrainEnv(fastWorld)
				fastWorld.load("Server/Map/TerrainWriter").apply(fastEnv, { Ops = { voxelsOp(0, 2) } })
				for _, line in fastEnv.log do
					expect(line.level ~= "Warn").toBe(true)
				end
			end
		)

		t.test(
			"chunkData 길이가 칸 수와 다르거나 알 수 없는 역할 코드면 error 다(허공에 지형을 쓰지 않는다)",
			function()
				local world = newWorld()
				local TerrainWriter = world.load("Server/Map/TerrainWriter")
				local short = terrainEnv(world, {
					ChunkData = function()
						return { Mat = "\1", Occ = "\255" }
					end,
				})
				expect(function()
					TerrainWriter.apply(short, { Ops = { voxelsOp(0, 2) } })
				end).toThrow("길이")
				local unknown = terrainEnv(world, {
					ChunkData = function(op)
						local count = op.Dims.nx * op.Dims.ny * op.Dims.nz
						return { Mat = string.rep("\9", count), Occ = string.rep("\255", count) }
					end,
				})
				expect(function()
					TerrainWriter.apply(unknown, { Ops = { voxelsOp(0, 2) } })
				end).toThrow("역할 코드")
				expect(world.terrain:Count("WriteVoxels")).toBe(0)
			end
		)

		t.test("isEmpty 는 Terrain 에 내용이 있는지 보고, clear 는 비운다", function()
			local world = newWorld()
			local TerrainWriter = world.load("Server/Map/TerrainWriter")
			local env = terrainEnv(world)
			expect(TerrainWriter.isEmpty(env)).toBe(true)
			TerrainWriter.apply(env, { Ops = { blockOp(1, 0) } })
			expect(TerrainWriter.isEmpty(env)).toBe(false)
			TerrainWriter.clear(env)
			expect(TerrainWriter.isEmpty(env)).toBe(true)
		end)
	end)
end
