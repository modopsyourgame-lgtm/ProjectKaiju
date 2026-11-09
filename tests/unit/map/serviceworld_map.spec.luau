--!nonstrict
-- 시험 지원 ServiceWorld / ClientWorld / MapWorld 의 3b 확장 스펙: 맵 생성 연결부(MapService·MapBuilder·TerrainWriter·MapLoadingController)를
-- Lune 에서 시험하려면 가짜 세계가 가짜 워크스페이스 트리·Terrain·태그·자료형·시계를 믿을 수 있게 흉내 내야 한다. 그 흉내가 맞는지 확인한다.
-- (계약: docs/stages/stage-3b.md §12 test-support. 기존 서비스 시험이 그대로 통과하는지는 기존 스펙들이 확인한다.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ClientWorld = require("../../support/ClientWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame, Region3, Enum = MapWorld.Vector3, MapWorld.CFrame, MapWorld.Region3, MapWorld.Enum

	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {} -- 서비스는 로드하지 않는다(가짜 세계 자체를 시험한다)
		return ServiceWorld.new(opts)
	end

	-- 인스턴스 목록이 기대와 같은 인스턴스를 같은 순서로 담았는가(인스턴스는 빈 테이블이라 toEqual 로 비교하면 안 된다)
	local function sameInstances(actual, expected)
		if #actual ~= #expected then
			return false
		end
		for index, instance in actual do
			if instance ~= expected[index] then
				return false
			end
		end
		return true
	end

	t.describe("자료형(MapWorld)", function()
		t.test("Vector3: 연산·Magnitude·Unit·외적/내적·값 비교·typeof", function()
			local a, b = Vector3.new(1, 2, 3), Vector3.new(4, 5, 6)
			t.expect(a + b).toEqual(Vector3.new(5, 7, 9))
			t.expect(b - a).toEqual(Vector3.new(3, 3, 3))
			t.expect(a * 2).toEqual(Vector3.new(2, 4, 6))
			t.expect(2 * a).toEqual(Vector3.new(2, 4, 6))
			t.expect(b / 2).toEqual(Vector3.new(2, 2.5, 3))
			t.expect(-a).toEqual(Vector3.new(-1, -2, -3))
			t.expect(Vector3.new(3, 4, 0).Magnitude).toBe(5)
			t.expect(Vector3.new(0, 0, 9).Unit).toEqual(Vector3.new(0, 0, 1))
			t.expect(a:Dot(b)).toBe(32)
			t.expect(Vector3.xAxis:Cross(Vector3.yAxis)).toEqual(Vector3.zAxis)
			t.expect(a == Vector3.new(1, 2, 3)).toBe(true)
			t.expect(a == b).toBe(false)
			t.expect(MapWorld.typeof(a)).toBe("Vector3")
			t.expect(MapWorld.typeof(7)).toBe("number")
		end)

		t.test(
			"CFrame.Angles(0, rad(Yaw), 0): Yaw 0 = 북(-Z), Yaw 90 = 서(-X) — 프로젝트의 Yaw 규약",
			function()
				local north = CFrame.Angles(0, math.rad(0), 0).LookVector
				t.expect(north.Z).toBeNear(-1)
				local turned = CFrame.Angles(0, math.rad(90), 0).LookVector
				t.expect(turned.X).toBeNear(-1)
				t.expect(turned.Z).toBeNear(0)
				local _, yaw = CFrame.Angles(0, math.rad(30), 0):ToOrientation()
				t.expect(yaw).toBeNear(math.rad(30))
			end
		)

		t.test("CFrame 곱·벡터 변환·역변환·위치 합성", function()
			local move = CFrame.new(10, 0, 0)
			local spin = CFrame.Angles(0, math.rad(90), 0)
			local both = move * spin
			t.expect(both.Position).toEqual(Vector3.new(10, 0, 0)) -- 위치 × 회전 = 위치는 그대로
			local rotatedFirst = spin * move -- 회전한 좌표계에서 이동
			t.expect(rotatedFirst.Position.Z).toBeNear(-10)
			local point = both * Vector3.new(0, 0, -1)
			t.expect(point.X).toBeNear(9)
			t.expect((both * both:Inverse()):FuzzyEq(CFrame.identity)).toBe(true)
			t.expect(both:ToObjectSpace(both):FuzzyEq(CFrame.identity)).toBe(true)
			t.expect(MapWorld.typeof(both)).toBe("CFrame")
			t.expect(CFrame.new(Vector3.new(1, 2, 3)).Position).toEqual(Vector3.new(1, 2, 3))
		end)

		t.test("Region3: Min/Max/Size/중심, Vector3 가 아니면 오류", function()
			local region = Region3.new(Vector3.new(-8, -4, 0), Vector3.new(8, 4, 16))
			t.expect(region.Size).toEqual(Vector3.new(16, 8, 16))
			t.expect(region.CFrame.Position).toEqual(Vector3.new(0, 0, 8))
			t.expect(MapWorld.typeof(region)).toBe("Region3")
			t.expect(function()
				return Region3.new(1, 2)
			end).toThrow("Vector3")
		end)

		t.test(
			"Enum.Material:FromName 은 같은 항목 객체를 돌려주고 모르는 이름은 거절한다(닫힌 목록)",
			function()
				t.expect(Enum.Material:FromName("Grass")).toBe(Enum.Material.Grass)
				t.expect(Enum.Material.Grass.Name).toBe("Grass")
				t.expect(Enum.Material.Grass.EnumType).toBe(Enum.Material)
				t.expect(MapWorld.typeof(Enum.Material.Sand)).toBe("EnumItem")
				t.expect(function()
					Enum.Material:FromName("Lava")
				end).toThrow("not a valid EnumItem")
				t.expect(function()
					return Enum.Material.Bogus
				end).toThrow("not a valid member")
				t.expect(Enum.PartType.Cylinder).never.toBe(Enum.PartType.Block)
				t.expect(#Enum.Material:GetEnumItems()).toBeGreaterThan(20)
			end
		)
	end)

	t.describe("가짜 Instance(ServiceWorld)", function()
		t.test(
			"Attribute 변경 시그널은 값이 바뀔 때만(제거 포함) 발화하고 기록은 모든 쓰기를 남긴다",
			function()
				local world = newWorld()
				local folder = world.newInstance("Folder", "F")
				local fired = 0
				folder:GetAttributeChangedSignal("MapProgress"):Connect(function()
					fired += 1
				end)
				folder:SetAttribute("MapProgress", 0)
				folder:SetAttribute("MapProgress", 0) -- 같은 값: 발화하지 않는다
				folder:SetAttribute("MapProgress", 0.5)
				folder:SetAttribute("Other", 1) -- 다른 이름: 발화하지 않는다
				folder:SetAttribute("MapProgress", nil) -- 제거도 변경이다
				t.expect(fired).toBe(3)
				t.expect(folder:GetAttribute("MapProgress")).toBeNil()
				t.expect(folder:GetAttributes()).toEqual({ Other = 1 })
				t.expect(#world.attrLog(folder)).toBe(5)
			end
		)

		t.test("ChildAdded / ChildRemoved 는 Parent 를 바꿀 때 발화한다", function()
			local world = newWorld()
			local parent = world.newInstance("Folder", "P")
			local added, removed = {}, {}
			parent.ChildAdded:Connect(function(child)
				table.insert(added, child.Name)
			end)
			parent.ChildRemoved:Connect(function(child)
				table.insert(removed, child.Name)
			end)
			local child = world.newInstance("Part", "A")
			child.Parent = parent
			child.Parent = parent -- 같은 부모: 아무 일도 없다
			child.Parent = nil
			t.expect(added).toEqual({ "A" })
			t.expect(removed).toEqual({ "A" })
			t.expect(#parent:GetChildren()).toBe(0)
		end)

		t.test(
			"Destroy 는 자손까지 파괴 표시하고 부모에서 떼며 Destroying 을 발화한다",
			function()
				local world = newWorld()
				local root = world.newInstance("Folder", "Root")
				local child = world.newInstance("Folder", "Child")
				local grand = world.newInstance("Part", "Grand")
				child.Parent = root
				grand.Parent = child
				local destroyed = 0
				grand.Destroying:Connect(function()
					destroyed += 1
				end)
				root:Destroy()
				t.expect(world.isDestroyed(root) and world.isDestroyed(child) and world.isDestroyed(grand)).toBe(true)
				t.expect(destroyed).toBe(1)
				t.expect(#root:GetChildren()).toBe(0)
				t.expect(grand.Parent).toBeNil()
				root:Destroy() -- 두 번 불러도 안전
			end
		)

		t.test("ClearAllChildren 은 자식만 파괴한다", function()
			local world = newWorld()
			local root = world.newInstance("Folder", "Root")
			local a, b = world.newInstance("Part", "A"), world.newInstance("Part", "B")
			a.Parent, b.Parent = root, root
			root:ClearAllChildren()
			t.expect(#root:GetChildren()).toBe(0)
			t.expect(world.isDestroyed(a) and world.isDestroyed(b)).toBe(true)
			t.expect(world.isDestroyed(root)).toBe(false)
		end)

		t.test("재귀 FindFirstChild · GetFullName · IsDescendantOf · 자식 이름으로 읽기", function()
			local world = newWorld()
			local ws = world.workspace
			local map = world.newInstance("Folder", "Map")
			local buildings = world.newInstance("Folder", "Buildings")
			local house = world.newInstance("Part", "House")
			map.Parent = ws
			buildings.Parent = map
			house.Parent = buildings
			t.expect(ws:FindFirstChild("House")).toBeNil()
			t.expect(ws:FindFirstChild("House", true)).toBe(house)
			t.expect(ws.Map).toBe(map) -- 속성이 아니면 같은 이름의 자식
			t.expect(house:GetFullName()).toBe("Workspace.Map.Buildings.House")
			t.expect(house:IsDescendantOf(ws)).toBe(true)
			t.expect(house:IsDescendantOf(world.ReplicatedStorage)).toBe(false)
			t.expect(#ws:GetDescendants()).toBe(4) -- Terrain + Map + Buildings + House
		end)

		t.test("자기 자신이나 자손을 부모로 삼는 순환은 오류다", function()
			local world = newWorld()
			local a, b = world.newInstance("Folder", "A"), world.newInstance("Folder", "B")
			b.Parent = a
			t.expect(function()
				a.Parent = b
			end).toThrow("순환")
		end)

		t.test("WaitForChild: 시간제한이 없으면 없을 때 오류, 있으면 nil", function()
			local world = newWorld()
			local folder = world.newInstance("Folder", "F")
			t.expect(function()
				folder:WaitForChild("Missing")
			end).toThrow("WaitForChild")
			t.expect(folder:WaitForChild("Missing", 1)).toBeNil()
		end)

		t.test(
			"IsA 계층: Terrain·Part 는 BasePart, Workspace 는 Model, 그 밖은 정확한 클래스만",
			function()
				local world = newWorld()
				t.expect(world.workspace.Terrain:IsA("BasePart")).toBe(true)
				t.expect(world.newInstance("Part"):IsA("BasePart")).toBe(true)
				t.expect(world.newInstance("Model"):IsA("PVInstance")).toBe(true)
				t.expect(world.workspace:IsA("Model")).toBe(true)
				t.expect(world.newInstance("Folder"):IsA("BasePart")).toBe(false)
				t.expect(world.newInstance("Folder"):IsA("Instance")).toBe(true)
			end
		)

		t.test("Clone 은 속성·Attribute·자식을 깊게 복사하고 원본과 독립이다", function()
			local world = newWorld()
			local model = world.newInstance("Model", "M")
			model:SetAttribute("AssetId", "X")
			local part = world.newInstance("Part", "P")
			part.Size = Vector3.new(1, 2, 3)
			part.Parent = model
			local copy = model:Clone()
			t.expect(copy ~= model).toBe(true)
			t.expect(copy.Parent).toBeNil()
			t.expect(copy:GetAttribute("AssetId")).toBe("X")
			local copyPart = copy:FindFirstChild("P")
			t.expect(copyPart ~= part).toBe(true)
			t.expect(copyPart.Size).toEqual(Vector3.new(1, 2, 3))
			copyPart.Size = Vector3.new(9, 9, 9)
			t.expect(part.Size).toEqual(Vector3.new(1, 2, 3))
		end)

		t.test(
			"BasePart: 기본값, Position 을 쓰면 회전은 유지, 피벗 이동은 Model 의 모든 파트를 같이 옮긴다",
			function()
				local world = newWorld()
				local part = world.InstanceLib.new("Part")
				t.expect(part.Anchored).toBe(false)
				t.expect(part.CanCollide).toBe(true)
				t.expect(part.Size).toEqual(Vector3.new(4, 1, 2))
				part.CFrame = CFrame.new(1, 2, 3) * CFrame.Angles(0, math.rad(90), 0)
				part.Position = Vector3.new(10, 20, 30)
				t.expect(part.Position).toEqual(Vector3.new(10, 20, 30))
				t.expect(part.CFrame.LookVector.X).toBeNear(-1)

				local model = world.newInstance("Model", "M")
				local a, b = world.InstanceLib.new("Part"), world.InstanceLib.new("Part")
				a.Parent, b.Parent = model, model
				a.CFrame, b.CFrame = CFrame.new(0, 0, 0), CFrame.new(5, 0, 0)
				model.PrimaryPart = a
				model:PivotTo(CFrame.new(100, 0, 0))
				t.expect(a.Position).toEqual(Vector3.new(100, 0, 0))
				t.expect(b.Position).toEqual(Vector3.new(105, 0, 0))
			end
		)

		t.test("속성 변경 시그널(GetPropertyChangedSignal)은 값이 바뀔 때만 발화한다", function()
			local world = newWorld()
			local part = world.InstanceLib.new("Part")
			local fired = 0
			part:GetPropertyChangedSignal("Anchored"):Connect(function()
				fired += 1
			end)
			part.Anchored = false -- 기본값과 같다
			part.Anchored = true
			part.Anchored = true
			t.expect(fired).toBe(1)
		end)
	end)

	t.describe("가짜 CollectionService", function()
		t.test(
			"GetTagged 는 DataModel 에 붙은 살아 있는 인스턴스만 등록 순서대로 돌려준다",
			function()
				local world = newWorld()
				local service = world.CollectionService
				local folder = world.newInstance("Folder", "Map")
				local a, b, c =
					world.newInstance("Part", "A"), world.newInstance("Part", "B"), world.newInstance("Part", "C")
				for _, part in { a, b, c } do
					service:AddTag(part, "MapBuilding") -- Parent 를 주기 전에 태그를 단다(MapBuilder 순서)
				end
				a.Parent, b.Parent, c.Parent = folder, folder, folder
				t.expect(#service:GetTagged("MapBuilding")).toBe(0) -- 폴더가 아직 DataModel 밖
				folder.Parent = world.workspace
				t.expect(sameInstances(service:GetTagged("MapBuilding"), { a, b, c })).toBe(true)
				b:Destroy()
				t.expect(sameInstances(service:GetTagged("MapBuilding"), { a, c })).toBe(true)
				t.expect(service:tagCount("MapBuilding")).toBe(3) -- 파괴된 것도 센다(시험용 관찰)
			end
		)

		t.test("HasTag / RemoveTag / GetTags 와 인스턴스 쪽 AddTag 는 같은 저장소를 쓴다", function()
			local world = newWorld()
			local part = world.newInstance("Part", "P")
			part:AddTag("BasePad")
			part:AddTag("BasePad") -- 중복은 하나
			world.CollectionService:AddTag(part, "BaseStructure")
			t.expect(part:HasTag("BaseStructure")).toBe(true)
			t.expect(world.CollectionService:GetTags(part)).toEqual({ "BasePad", "BaseStructure" })
			part:RemoveTag("BasePad")
			t.expect(world.CollectionService:HasTag(part, "BasePad")).toBe(false)
			t.expect(world.CollectionService.addCount).toBe(3)
		end)

		t.test(
			"태그가 문자열이 아니면 오류다(오타로 조용히 빈 목록이 나오는 일을 막는다)",
			function()
				local world = newWorld()
				t.expect(function()
					world.CollectionService:AddTag(world.newInstance("Part"), 5)
				end).toThrow("문자열")
				t.expect(function()
					world.CollectionService:GetTagged(nil)
				end).toThrow("문자열")
			end
		)
	end)

	t.describe("가짜 Workspace · Terrain", function()
		t.test(
			"workspace 는 Workspace Instance 이고 Terrain 자식·서버 시간을 가진다(전역 workspace 와 GetService 도 같다)",
			function()
				local world = newWorld()
				local ws = world.workspace
				local terrain = ws:FindFirstChild("Terrain")
				t.expect(ws.ClassName).toBe("Workspace")
				t.expect(terrain.ClassName).toBe("Terrain")
				t.expect(ws.Terrain).toBe(terrain)
				t.expect(ws:FindFirstChildOfClass("Terrain")).toBe(terrain)
				t.expect(MapWorld.typeof(ws)).toBe("Instance")
				t.expect(ws:GetServerTimeNow()).toBe(world.serverTime)
				local inEnv, viaService, viaGame =
					world.runSource("return workspace, game:GetService('Workspace'), game.Workspace")
				t.expect(inEnv).toBe(ws)
				t.expect(viaService).toBe(ws)
				t.expect(viaGame).toBe(ws)
			end
		)

		t.test(
			"스크립트 환경의 Terrain 호출이 world.terrain 에 기록되고 MaxExtents 는 읽을 때마다 현재 값이다",
			function()
				local world = newWorld()
				local terrainInstance = world.workspace.Terrain
				t.expect(terrainInstance.MaxExtents.Max).toEqual(MapWorld.Vector3int16.new(0, 0, 0))
				world.runSource(
					"workspace.Terrain:FillBlock(CFrame.new(0, -30, 0), Vector3.new(512, 20, 512), Enum.Material:FromName('Grass'))"
				)
				t.expect(world.terrain:Count("FillBlock")).toBe(1)
				t.expect(world.terrain.Calls[1].Material).toBe(Enum.Material.Grass)
				t.expect(terrainInstance.MaxExtents.Max).toEqual(MapWorld.Vector3int16.new(64, -5, 64))
				terrainInstance:Clear()
				t.expect(world.terrain.ClearCount).toBe(1)
				t.expect(terrainInstance.MaxExtents.Max).toEqual(MapWorld.Vector3int16.new(0, 0, 0))
			end
		)

		t.test(
			"opts.terrain 의 최대 블록 크기·실패 주입이 인스턴스 호출에 그대로 적용된다",
			function()
				local world = newWorld({ terrain = { MaxBlockSize = 16, Fail = { [2] = "주입된 실패" } } })
				local terrain = world.workspace.Terrain
				terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(16, 4, 4), Enum.Material.Grass)
				t.expect(function()
					terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(4, 4, 4), Enum.Material.Grass)
				end).toThrow("주입된 실패")
				t.expect(function()
					terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(20, 4, 4), Enum.Material.Grass)
				end).toThrow("MaxBlockSize")
				t.expect(world.terrain:Count("FillBlock")).toBe(1)
			end
		)

		t.test(
			"지연(Shift 모드)은 os.clock 을 그만큼 흘린다 — 느린 Terrain 호출 시험용",
			function()
				local world = newWorld({ terrain = { Delay = 0.5 } })
				local before = world.clock
				world.workspace.Terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(4, 4, 4), Enum.Material.Grass)
				t.expect(world.clock).toBe(before + 0.5)
				t.expect(world.runSource("return os.clock()")).toBe(before + 0.5)
			end
		)

		t.test(
			"지연(Yield 모드, scheduler)은 호출 스레드를 멈추고 시간이 흐르면 끝난다",
			function()
				local world = newWorld({ scheduler = true, terrain = { Delay = 1, DelayMode = "Yield" } })
				local done = false
				world.task.spawn(function()
					world.workspace.Terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(4, 4, 4), Enum.Material.Grass)
					done = true
				end)
				t.expect(done).toBe(false)
				t.expect(world.waiting()).toBe(1)
				world.advance(1)
				t.expect(done).toBe(true)
				t.expect(world.terrain:Count("FillBlock")).toBe(1)
			end
		)
	end)

	t.describe("서버 폴더 마운트 · 모듈 로드", function()
		t.test('서비스의 script.Parent.Parent:WaitForChild("Map") 이 서버 Map 폴더로 풀린다', function()
			local world = newWorld({ serverMapDir = "tests/support" })
			local found = world.runSource("return script.Parent.Parent:WaitForChild('Map')", world.servicesFolder)
			t.expect(found).toBe(world.serverFolder:FindFirstChild("Map"))
			t.expect(found:FindFirstChild("MapKit")).never.toBeNil()
			t.expect(world.serverFolder.Parent).toBe(world.ServerScriptService)
			t.expect(world.moduleAt("Server/Services")).toBe(world.servicesFolder)
		end)

		t.test(
			"Map 폴더가 디스크에 없으면 마운트하지 않아서 WaitForChild 가 즉시 오류로 드러난다",
			function()
				local world = newWorld({ serverMapDir = "no/such/dir" })
				t.expect(world.serverMapFolder).toBeNil()
				t.expect(function()
					world.runSource("return script.Parent.Parent:WaitForChild('Map')", world.servicesFolder)
				end).toThrow("WaitForChild")
			end
		)

		t.test(
			"world.load 는 트리의 ModuleScript 를 같은 가짜 환경에서 한 번만 require 한다",
			function()
				local world = newWorld()
				local Janitor = world.load("Shared/Util/Janitor")
				t.expect(type(Janitor.new)).toBe("function")
				t.expect(world.load("Shared/Util/Janitor")).toBe(Janitor)
				t.expect(function()
					world.load("Shared/Util/Nothing")
				end).toThrow("경로에 없다")
				t.expect(function()
					world.moduleAt("Client/X")
				end).toThrow("Shared/ 또는 Server/")
			end
		)

		t.test(
			"실제 Placeholder·ModelFactory 가 가짜 세계에서 돈다: 원기둥이 서고 이름표가 붙고 실제 모델 경로는 복제한다",
			function()
				local world = newWorld()
				local ModelFactory = world.load("Shared/ModelFactory")
				local model = ModelFactory.create("Debug_Cylinder")
				t.expect(model:GetAttribute("IsPlaceholder")).toBe(true)
				local body = model:FindFirstChild("Body")
				t.expect(body.Shape).toBe(Enum.PartType.Cylinder)
				t.expect(body:FindFirstChild("Nameplate")).never.toBeNil()
				model:PivotTo(CFrame.new(10, 5, 3))
				t.expect(body.Position:FuzzyEq(Vector3.new(10, 5, 3), 1e-9)).toBe(true)
				t.expect(body.CFrame.RightVector.Y).toBeNear(1) -- 원기둥의 길이 축(X)이 위를 향한다 = 선다

				local real = world.addRealModel("Debug_Box", 2)
				local clone = ModelFactory.create("Debug_Box")
				t.expect(clone ~= real).toBe(true)
				t.expect(clone:GetAttribute("IsPlaceholder")).toBe(false)
				t.expect(#clone:GetChildren()).toBe(2)
			end
		)
	end)

	t.describe("가짜 시계(task.delay / cancel / wait, scheduler 모드)", function()
		t.test("delay 는 시간 순서로 실행되고 cancel 한 delay 는 실행되지 않는다", function()
			local world = newWorld({ scheduler = true })
			local order = {}
			world.task.delay(5, function()
				table.insert(order, "late")
			end)
			world.task.delay(2, function()
				table.insert(order, "early")
			end)
			local cancelled = world.task.delay(3, function()
				table.insert(order, "cancelled")
			end)
			world.task.cancel(cancelled)
			world.advance(1)
			t.expect(order).toEqual({})
			world.advance(1)
			t.expect(order).toEqual({ "early" })
			world.advance(10)
			t.expect(order).toEqual({ "early", "late" })
			t.expect(world.waiting()).toBe(0)
		end)

		t.test(
			"task.wait 로 멈춘 스레드는 시간이 지나야 깨어나고, cancel 하면 영영 깨어나지 않는다",
			function()
				local world = newWorld({ scheduler = true })
				local woke = {}
				world.task.spawn(function()
					world.task.wait(1.5)
					table.insert(woke, "a")
				end)
				local victim = world.task.spawn(function()
					world.task.wait(1.5)
					table.insert(woke, "b")
				end)
				t.expect(world.waiting()).toBe(2)
				world.task.cancel(victim)
				t.expect(world.waiting()).toBe(1)
				world.advance(1)
				t.expect(woke).toEqual({})
				world.advance(1)
				t.expect(woke).toEqual({ "a" })
			end
		)

		t.test(
			"메인 스레드에서 task.wait 를 부르면(조용히 프로세스가 끝나는 대신) 오류로 드러난다",
			function()
				local world = newWorld({ scheduler = true })
				t.expect(function()
					world.task.wait(1)
				end).toThrow("기다릴 수 없는 스레드")
			end
		)
	end)

	t.describe("ClientWorld 확장", function()
		t.test(
			"workspace Attribute 를 서버가 바꾼 것처럼 설정하면 변경 시그널이 값이 바뀔 때만 발화한다",
			function()
				local world = ClientWorld.new({})
				local seen = {}
				world.workspace:GetAttributeChangedSignal("MapProgress"):Connect(function()
					table.insert(seen, world.workspace:GetAttribute("MapProgress"))
				end)
				world.setWorkspaceAttr("MapProgress", 0.25)
				world.setWorkspaceAttr("MapProgress", 0.25)
				world.setWorkspaceAttr("MapProgress", 1)
				t.expect(seen).toEqual({ 0.25, 1 })
			end
		)

		t.test(
			'전역 workspace 와 GetService("Workspace") 는 같은 인스턴스고 서버 시간은 가짜 시계를 따른다',
			function()
				local world = ClientWorld.new({})
				t.expect(world.runSource("return workspace")).toBe(world.workspace)
				t.expect(world.runSource("return game:GetService('Workspace')")).toBe(world.workspace)
				world.step(2)
				t.expect(world.runSource("return workspace:GetServerTimeNow()")).toBe(world.serverTime())
			end
		)

		t.test(
			"task.delay 는 스레드를 돌려주고 시간이 지나야 실행되며 task.cancel 하면 실행되지 않는다",
			function()
				local world = ClientWorld.new({})
				local source =
					"local function mark() workspace:SetAttribute('Fired', (workspace:GetAttribute('Fired') or 0) + 1) end "
				local thread = world.runSource(source .. "return task.delay(2, mark)")
				t.expect(type(thread)).toBe("thread")
				t.expect(world.pendingTimers()).toBe(1)
				world.step(1)
				t.expect(world.workspace:GetAttribute("Fired")).toBeNil()
				world.step(1.1)
				t.expect(world.workspace:GetAttribute("Fired")).toBe(1)
				t.expect(world.pendingTimers()).toBe(0)

				world.runSource(source .. "local th = task.delay(2, mark) task.cancel(th)")
				t.expect(world.pendingTimers()).toBe(0)
				world.step(5)
				t.expect(world.workspace:GetAttribute("Fired")).toBe(1)
			end
		)

		t.test("Vector3 와 typeof 가 클라이언트 환경에도 있다", function()
			local world = ClientWorld.new({})
			t.expect(world.runSource("return typeof(Vector3.new(1, 2, 3))")).toBe("Vector3")
			t.expect(world.runSource("return typeof(workspace)")).toBe("Instance")
		end)
	end)
end
