--!nonstrict
-- 시험 지원 CombatWorld 의 핵심 가짜들 스펙: 가짜 workspace:Raycast(축 정렬 박스·필터·CanQuery·호출 기록·주입 핸들러), 가짜 캐릭터(R15/R6)·더미,
-- 가짜 Humanoid(TakeDamage·Died 즉시/지연/수동·ForceField·체력 한도). 전투 서비스(CombatService 등)의 시험이 이 가짜를 믿을 수 있어야 해서 가짜 자체를 시험한다.
-- (계약: docs/stages/stage-4.md §9.1. 서버 가짜 서비스·지연 큐·fireEvent 는 serviceworld_combat.spec, 클라이언트는 clientworld_combat.spec.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local CombatWorld = require("../../support/CombatWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3

	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {} -- 서비스는 읽지 않는다(가짜 세계 자체를 시험한다)
		opts.combat = opts.combat or true
		return ServiceWorld.new(opts)
	end

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- 남쪽(+Z)에서 북쪽(-Z)으로 쏘는 레이: 원점 (0, y, 0), 방향 (0, 0, -length)
	local function shootNorth(world, y, length, params)
		return world.workspace:Raycast(Vector3.new(0, y, 0), Vector3.new(0, 0, -length), params)
	end

	t.describe("lookCFrame", function()
		local cases = {
			{ "북(-Z)", Vector3.new(0, 0, -1) },
			{ "서(-X)", Vector3.new(-1, 0, 0) },
			{ "동(+X)", Vector3.new(1, 0, 0) },
			{ "남(+Z)", Vector3.new(0, 0, 1) },
			{ "위", Vector3.new(0, 1, 0) },
			{ "비스듬히 아래", Vector3.new(1, -1, -1).Unit },
		}
		for _, case in cases do
			t.test("LookVector 가 요청한 방향이다: " .. case[1], function()
				local frame = CombatWorld.lookCFrame(Vector3.new(3, 4, 5), case[2])
				near(frame.LookVector, case[2].X, case[2].Y, case[2].Z)
				near(frame.Position, 3, 4, 5)
			end)
		end
	end)

	t.describe("가짜 Raycast: 박스 표적", function()
		t.test(
			"정면 박스를 맞히면 { Instance, Position, Normal, Distance, Material } 를 돌려준다",
			function()
				local world = newWorld()
				local wall = world.addPart(Vector3.new(0, 5, -20), Vector3.new(10, 10, 2), "Wall")
				local result = shootNorth(world, 5, 100)
				t.expect(result.Instance == wall).toBe(true)
				near(result.Position, 0, 5, -19)
				near(result.Normal, 0, 0, 1)
				t.expect(result.Distance).toBeNear(19)
				t.expect(result.Material == world.Enum.Material.Plastic).toBe(true)
			end
		)

		t.test("direction 의 길이가 최대 거리다(딱 닿으면 맞고, 모자라면 nil)", function()
			local world = newWorld()
			world.addPart(Vector3.new(0, 5, -20), Vector3.new(10, 10, 2), "Wall") -- 앞면 z = -19
			t.expect(shootNorth(world, 5, 19)).never.toBeNil()
			t.expect(shootNorth(world, 5, 18.9)).toBeNil()
		end)

		t.test("Distance 는 방향 벡터의 길이를 반영한 실제 거리다", function()
			local world = newWorld()
			world.addPart(Vector3.new(0, 5, -20), Vector3.new(10, 10, 2), "Wall")
			local result = world.workspace:Raycast(Vector3.new(0, 5, 0), Vector3.new(0, 0, -1000), nil)
			t.expect(result.Distance).toBeNear(19)
		end)

		t.test("가장 가까운 파트가 먼저 맞는다(등록 순서와 무관)", function()
			local world = newWorld()
			world.addPart(Vector3.new(0, 5, -40), Vector3.new(10, 10, 2), "Far")
			local near1 = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Near")
			t.expect(shootNorth(world, 5, 100).Instance == near1).toBe(true)
		end)

		t.test("시작점이 박스 안이면 그 박스는 맞지 않는다(진짜 Roblox 와 같다)", function()
			local world = newWorld()
			local outer = world.addPart(Vector3.new(0, 5, 0), Vector3.new(20, 20, 20), "Around")
			local inner = world.addPart(Vector3.new(0, 5, -30), Vector3.new(4, 4, 4), "Behind")
			t.expect(shootNorth(world, 5, 100).Instance == inner).toBe(true)
			t.expect(outer.Name).toBe("Around")
		end)

		t.test("빗나가면 nil, 축과 평행하게 박스 옆을 스치면 nil", function()
			local world = newWorld()
			world.addPart(Vector3.new(0, 5, -20), Vector3.new(10, 10, 2), "Wall")
			t.expect(shootNorth(world, 50, 100)).toBeNil() -- 위로 빗나감
			t.expect(world.workspace:Raycast(Vector3.new(20, 5, 0), Vector3.new(0, 0, -100))).toBeNil() -- 옆
		end)

		local normals = {
			{ "+X 쪽에서 -X 로", Vector3.new(20, 0, 0), Vector3.new(-100, 0, 0), 1, 0, 0 },
			{ "-X 쪽에서 +X 로", Vector3.new(-20, 0, 0), Vector3.new(100, 0, 0), -1, 0, 0 },
			{ "위에서 아래로", Vector3.new(0, 20, 0), Vector3.new(0, -100, 0), 0, 1, 0 },
			{ "아래에서 위로", Vector3.new(0, -20, 0), Vector3.new(0, 100, 0), 0, -1, 0 },
			{ "+Z 쪽에서 -Z 로", Vector3.new(0, 0, 20), Vector3.new(0, 0, -100), 0, 0, 1 },
			{ "-Z 쪽에서 +Z 로", Vector3.new(0, 0, -20), Vector3.new(0, 0, 100), 0, 0, -1 },
		}
		for _, case in normals do
			t.test("법선은 맞은 면의 바깥쪽이다: " .. case[1], function()
				local world = newWorld()
				world.addPart(Vector3.new(0, 0, 0), Vector3.new(10, 10, 10), "Box")
				local result = world.workspace:Raycast(case[2], case[3])
				near(result.Normal, case[4], case[5], case[6])
			end)
		end

		t.test("Vector3 가 아닌 인자는 오류(서비스의 호출 실수를 드러낸다)", function()
			local world = newWorld()
			t.expect(function()
				world.workspace:Raycast({ 0, 0, 0 }, Vector3.new(0, 0, -1))
			end).toThrow()
		end)

		t.test("길이 0 방향은 nil", function()
			local world = newWorld()
			world.addPart(Vector3.new(0, 0, 0), Vector3.new(4, 4, 4), "Box")
			t.expect(world.workspace:Raycast(Vector3.new(0, 0, 10), Vector3.new(0, 0, 0))).toBeNil()
		end)
	end)

	t.describe("가짜 Raycast: CanQuery·필터·workspace 소속", function()
		t.test("CanQuery = false 파트는 무시한다(뒤의 파트가 맞는다)", function()
			local world = newWorld()
			world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Ghost", { canQuery = false })
			local solid = world.addPart(Vector3.new(0, 5, -30), Vector3.new(10, 10, 2), "Solid")
			t.expect(shootNorth(world, 5, 100).Instance == solid).toBe(true)
		end)

		t.test("Exclude 필터: 목록의 파트와 그 후손은 건너뛴다", function()
			local world = newWorld()
			local model = world.addDummy(Vector3.new(0, 5, -10), 100)
			local back = world.addPart(Vector3.new(0, 5, -30), Vector3.new(10, 10, 2), "Back")
			local params = world.newRaycastParams()
			params.FilterType = world.Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { model }
			t.expect(shootNorth(world, 5, 100, params).Instance == back).toBe(true)
			params.FilterDescendantsInstances = {}
			t.expect(shootNorth(world, 5, 100, params).Instance.Parent == model).toBe(true)
		end)

		t.test(
			"Include 필터: 목록에 있는 것만 맞는다(빈 목록이면 아무것도 안 맞는다)",
			function()
				local world = newWorld()
				local front = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Front")
				local back = world.addPart(Vector3.new(0, 5, -30), Vector3.new(10, 10, 2), "Back")
				local params = world.newRaycastParams()
				params.FilterType = world.Enum.RaycastFilterType.Include
				params.FilterDescendantsInstances = { back }
				t.expect(shootNorth(world, 5, 100, params).Instance == back).toBe(true)
				params.FilterDescendantsInstances = { front, back }
				t.expect(shootNorth(world, 5, 100, params).Instance == front).toBe(true)
				params.FilterDescendantsInstances = {}
				t.expect(shootNorth(world, 5, 100, params)).toBeNil()
			end
		)

		t.test("params 를 생략하면 Exclude + 빈 목록과 같다", function()
			local world = newWorld()
			local wall = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Wall")
			t.expect(shootNorth(world, 5, 100).Instance == wall).toBe(true)
			t.expect(world.raycastCalls[1].FilterType == world.Enum.RaycastFilterType.Exclude).toBe(true)
		end)

		t.test("workspace 밖(파괴됨·부모 없음)에 있는 파트는 맞지 않는다", function()
			local world = newWorld()
			local wall = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Wall")
			wall.Parent = nil
			t.expect(shootNorth(world, 5, 100)).toBeNil()
			wall.Parent = world.workspace
			t.expect(shootNorth(world, 5, 100)).never.toBeNil()
			wall:Destroy()
			t.expect(shootNorth(world, 5, 100)).toBeNil()
		end)

		t.test(
			"addTarget 은 부모가 없는 파트를 workspace 에 붙이고, removeTarget 하면 더는 맞지 않는다",
			function()
				local world = newWorld()
				local part = world.newInstance("Part", "Loose")
				part.Size = Vector3.new(4, 4, 4)
				part.CFrame = MapWorld.CFrame.new(0, 5, -10)
				world.addTarget(part)
				t.expect(part.Parent == world.workspace).toBe(true)
				t.expect(shootNorth(world, 5, 100).Instance == part).toBe(true)
				world.removeTarget(part)
				t.expect(shootNorth(world, 5, 100)).toBeNil()
			end
		)
	end)

	t.describe("가짜 Raycast: 호출 기록과 주입 핸들러", function()
		t.test(
			"호출마다 Index·Origin·Direction·FilterType·Filter·IgnoreWater·Hit 를 기록한다",
			function()
				local world = newWorld()
				local wall = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Wall")
				local other = world.addPart(Vector3.new(40, 5, -10), Vector3.new(2, 2, 2), "Other")
				local params = world.newRaycastParams()
				params.IgnoreWater = true
				params.FilterDescendantsInstances = { other }
				shootNorth(world, 5, 100, params)
				shootNorth(world, 50, 100, params)
				t.expect(#world.raycastCalls).toBe(2)
				local first = world.raycastCalls[1]
				t.expect(first.Index).toBe(1)
				t.expect(first.Hit.Instance == wall).toBe(true)
				t.expect(first.Filter[1] == other).toBe(true)
				t.expect(first.FilterType == world.Enum.RaycastFilterType.Exclude).toBe(true)
				near(first.Origin, 0, 5, 0)
				near(first.Direction, 0, 0, -100)
				t.expect(first.IgnoreWater).toBe(true)
				t.expect(world.raycastCalls[2].Index).toBe(2)
				t.expect(world.raycastCalls[2].Hit).toBeNil()
			end
		)

		t.test(
			"Filter 는 호출 시점의 사본이다(서비스가 나중에 목록을 바꿔도 기록은 그대로)",
			function()
				local world = newWorld()
				local a = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "A")
				local b = world.addPart(Vector3.new(0, 5, -30), Vector3.new(10, 10, 2), "B")
				local params = world.newRaycastParams()
				params.FilterDescendantsInstances = { a }
				t.expect(shootNorth(world, 5, 100, params).Instance == b).toBe(true)
				params:AddToFilter(b)
				t.expect(shootNorth(world, 5, 100, params)).toBeNil()
				t.expect(#world.raycastCalls[1].Filter).toBe(1)
				t.expect(#world.raycastCalls[2].Filter).toBe(2)
				t.expect(world.raycastCalls[1].Hit.Instance == b).toBe(true)
			end
		)

		t.test(
			"FilterDescendantsInstances 는 진짜처럼 사본이다: 읽은 목록·넘긴 목록을 제자리에서 고쳐도 params 는 안 바뀐다",
			function()
				local world = newWorld()
				local a = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "A")
				local params = world.newRaycastParams()
				local list = { a }
				params.FilterDescendantsInstances = list
				table.insert(list, world.workspace) -- 넘긴 뒤에 원본을 고친다
				table.insert(params.FilterDescendantsInstances, world.workspace) -- 읽은 사본을 고친다
				t.expect(#params.FilterDescendantsInstances).toBe(1)
				t.expect(shootNorth(world, 5, 100, params)).toBeNil() -- 필터는 여전히 {A} 뿐이라 A 는 건너뛰고, 뒤에 맞을 것도 없다
				t.expect(#world.raycastCalls[1].Filter).toBe(1)
			end
		)

		t.test("clearRaycastCalls 는 같은 목록 표를 비운다(스펙이 쥔 참조가 유지된다)", function()
			local world = newWorld()
			local calls = world.raycastCalls
			shootNorth(world, 5, 100)
			t.expect(#calls).toBe(1)
			world.clearRaycastCalls()
			t.expect(#calls).toBe(0)
			shootNorth(world, 5, 100)
			t.expect(#calls).toBe(1)
		end)

		t.test(
			"핸들러가 표를 돌려주면 그 결과를 쓰고 빠진 필드(Normal·Distance·Material)를 채운다",
			function()
				local world = newWorld()
				local fake = world.newInstance("Part", "Injected")
				world.setRaycastHandler(function(_, direction, params, index)
					t.expect(index).toBe(1)
					t.expect(params ~= nil).toBe(true)
					t.expect(direction.Z).toBe(-100)
					return { Instance = fake, Position = Vector3.new(0, 0, -7) }
				end)
				local result = shootNorth(world, 0, 100)
				t.expect(result.Instance == fake).toBe(true)
				t.expect(result.Distance).toBeNear(7)
				near(result.Normal, 0, 1, 0)
				t.expect(result.Material == world.Enum.Material.Plastic).toBe(true)
				t.expect(world.raycastCalls[1].Hit == result).toBe(true)
			end
		)

		t.test("핸들러가 false 면 맞는 것이 없고, nil 이면 박스 표적으로 계속한다", function()
			local world = newWorld()
			local wall = world.addPart(Vector3.new(0, 5, -10), Vector3.new(10, 10, 2), "Wall")
			local answers = { false, nil }
			world.setRaycastHandler(function(_, _, _, index)
				return answers[index]
			end)
			t.expect(shootNorth(world, 5, 100)).toBeNil()
			t.expect(shootNorth(world, 5, 100).Instance == wall).toBe(true)
			world.setRaycastHandler(nil)
			t.expect(shootNorth(world, 5, 100).Instance == wall).toBe(true)
		end)

		t.test("RaycastParams.new() 기본값과 스크립트 환경의 전역", function()
			local world = newWorld()
			local params = world.runSource("return RaycastParams.new()")
			t.expect(params.FilterType == world.Enum.RaycastFilterType.Exclude).toBe(true)
			t.expect(#params.FilterDescendantsInstances).toBe(0)
			t.expect(params.IgnoreWater).toBe(false)
			t.expect(world.runSource("return Enum.RaycastFilterType.Include") == world.Enum.RaycastFilterType.Include)
				.toBe(true)
		end)

		t.test(
			"combat 를 켜지 않으면 RaycastParams 전역도 workspace:Raycast 도 없다(기존 세계는 그대로)",
			function()
				local plain = ServiceWorld.new({ services = {} })
				t.expect(plain.runSource("return RaycastParams")).toBeNil()
				t.expect(plain.raycastCalls).toBeNil()
				t.expect(plain.workspace.Raycast).toBeNil()
			end
		)
	end)

	t.describe("가짜 캐릭터", function()
		local rigs = {
			{
				"R15",
				{
					"HumanoidRootPart",
					"UpperTorso",
					"LowerTorso",
					"Head",
					"LeftUpperArm",
					"RightHand",
					"LeftFoot",
					"RightLowerLeg",
				},
				16,
				"RigType.R15",
			},
			{
				"R6",
				{ "HumanoidRootPart", "Torso", "Head", "Left Arm", "Right Arm", "Left Leg", "Right Leg" },
				7,
				"RigType.R6",
			},
		}
		for _, case in rigs do
			t.test(case[1] .. ": 리그별 파트 이름이 있고 PrimaryPart 는 HumanoidRootPart", function()
				local world = newWorld()
				local player = world.addPlayer("P")
				local model, humanoid = world.addCharacter(player, { rig = case[1] })
				for _, name in case[2] do
					t.expect(model:FindFirstChild(name)).never.toBeNil()
				end
				t.expect(#model:GetChildren()).toBe(case[3] + 1) -- 파트들 + Humanoid
				t.expect(model.PrimaryPart == model:FindFirstChild("HumanoidRootPart")).toBe(true)
				t.expect(humanoid.RigType == world.Enum.HumanoidRigType[case[1]]).toBe(true)
				t.expect(model.Name).toBe("P")
			end)
		end

		t.test("player.Character·GetPlayerFromCharacter·FindFirstChildOfClass(Humanoid)", function()
			local world = newWorld()
			local a, b = world.addPlayer("A"), world.addPlayer("B")
			local modelA = world.addCharacter(a, { position = Vector3.new(0, 5, 0) })
			world.addCharacter(b, { position = Vector3.new(20, 5, 0) })
			t.expect(a.Character == modelA).toBe(true)
			t.expect(world.Players:GetPlayerFromCharacter(modelA) == a).toBe(true)
			t.expect(world.Players:GetPlayerFromCharacter(world.newInstance("Model", "Stranger"))).toBeNil()
			t.expect(world.Players:GetPlayerFromCharacter(nil)).toBeNil()
			t.expect(modelA:FindFirstChildOfClass("Humanoid") == world.humanoidOf(modelA)).toBe(true)
			t.expect(modelA.Humanoid == world.humanoidOf(modelA)).toBe(true)
			t.expect(modelA.Parent == world.workspace).toBe(true)
		end)

		t.test("옵션: position·health·maxHealth, 체력 기본은 시험용 값", function()
			local world = newWorld()
			local player = world.addPlayer("P")
			local model, humanoid =
				world.addCharacter(player, { position = Vector3.new(10, 20, 30), health = 40, maxHealth = 80 })
			near(model.PrimaryPart.Position, 10, 20, 30)
			t.expect(humanoid.Health).toBe(40)
			t.expect(humanoid.MaxHealth).toBe(80)
			local _, other = world.addCharacter(world.addPlayer("Q"), {})
			t.expect(other.Health).toBe(other.MaxHealth)
		end)

		t.test(
			"레이가 머리 높이에서 Head, 가슴 높이에서 몸통(R15 UpperTorso / R6 Torso)을 맞힌다",
			function()
				for _, case in { { "R15", "UpperTorso", 0.2 }, { "R6", "Torso", 0 } } do
					local world = newWorld()
					local model =
						world.addCharacter(world.addPlayer("P"), { rig = case[1], position = Vector3.new(0, 10, -20) })
					local head = shootNorth(world, 10 + (case[1] == "R15" and 1.6 or 1.5), 100)
					t.expect(head.Instance.Name).toBe("Head")
					t.expect(head.Instance.Parent == model).toBe(true)
					local chest = shootNorth(world, 10 + case[3], 100)
					t.expect(chest.Instance.Name).toBe(case[2])
				end
			end
		)

		t.test(
			"HumanoidRootPart 는 기본으로 CanQuery = false(몸통과 겹쳐서), rootCanQuery 로 켠다",
			function()
				local world = newWorld()
				local model = world.addCharacter(world.addPlayer("P"), {})
				t.expect(model.HumanoidRootPart.CanQuery).toBe(false)
				local other = world.addCharacter(world.addPlayer("Q"), { rootCanQuery = true })
				t.expect(other.HumanoidRootPart.CanQuery).toBe(true)
				t.expect(model.UpperTorso.CanQuery).toBe(true)
			end
		)

		t.test(
			"moveCharacter 는 모든 파트를 같은 만큼 옮기고, setVelocity 는 루트 속도를 바꾼다",
			function()
				local world = newWorld()
				local model = world.addCharacter(world.addPlayer("P"), { position = Vector3.new(0, 5, 0) })
				local headBefore = model.Head.Position
				world.moveCharacter(model, Vector3.new(100, 5, -50))
				near(model.PrimaryPart.Position, 100, 5, -50)
				near(model.Head.Position, 100 + headBefore.X, headBefore.Y, -50 + headBefore.Z)
				world.setVelocity(model, Vector3.new(0, 0, -10))
				near(model.HumanoidRootPart.AssemblyLinearVelocity, 0, 0, -10)
			end
		)

		t.test(
			"removeCharacter 는 모델을 파괴하고 Character 를 비운다(파트는 더는 맞지 않는다)",
			function()
				local world = newWorld()
				local player = world.addPlayer("P")
				local model = world.addCharacter(player, { position = Vector3.new(0, 5, -10) })
				t.expect(shootNorth(world, 5, 100)).never.toBeNil()
				world.removeCharacter(player)
				t.expect(player.Character).toBeNil()
				t.expect(world.isDestroyed(model)).toBe(true)
				t.expect(shootNorth(world, 5, 100)).toBeNil()
			end
		)

		t.test("rig 이름이 잘못되면 오류", function()
			local world = newWorld()
			t.expect(function()
				world.addCharacter(world.addPlayer("P"), { rig = "R7" })
			end).toThrow()
		end)
	end)

	t.describe("가짜 더미와 파트", function()
		t.test("addDummy: Tag.CombatDummy·체력·앵커·Body+Head·HumanoidRootPart 없음", function()
			local world = newWorld()
			local model, humanoid = world.addDummy(Vector3.new(0, 5, -10), 300)
			t.expect(world.CollectionService:HasTag(model, "CombatDummy")).toBe(true)
			t.expect(humanoid.Health).toBe(300)
			t.expect(model:FindFirstChild("HumanoidRootPart")).toBeNil()
			t.expect(model.Body.Anchored).toBe(true)
			t.expect(model.Head.Anchored).toBe(true)
			t.expect(model.PrimaryPart == model.Body).toBe(true)
			t.expect(world.Players:GetPlayerFromCharacter(model)).toBeNil()
		end)

		t.test("체력을 생략하면 Config.Debug.CombatDummies.Health", function()
			local world = newWorld()
			local _, humanoid = world.addDummy(Vector3.new(0, 5, -10))
			t.expect(humanoid.Health).toBe(world.Config.Debug.CombatDummies.Health)
		end)

		t.test("더미 머리 높이의 레이는 Head, 몸통 높이의 레이는 Body 를 맞힌다", function()
			local world = newWorld()
			world.addDummy(Vector3.new(0, 5, -10), 100)
			t.expect(shootNorth(world, 5 + 2.9, 100).Instance.Name).toBe("Head")
			t.expect(shootNorth(world, 5, 100).Instance.Name).toBe("Body")
		end)

		t.test("addPart: 앵커·건물 태그와 BuildingId Attribute", function()
			local world = newWorld()
			local house = world.addPart(Vector3.new(0, 5, -10), Vector3.new(8, 8, 8), "House", { building = "B-1" })
			t.expect(house.Anchored).toBe(true)
			t.expect(world.CollectionService:HasTag(house, "MapBuilding")).toBe(true)
			t.expect(house:GetAttribute("BuildingId")).toBe("B-1")
			t.expect(shootNorth(world, 5, 100).Instance == house).toBe(true)
		end)
	end)

	t.describe("가짜 Humanoid: 체력", function()
		local function newHumanoid(health, maxHealth, opts)
			local world = newWorld(opts)
			local model, humanoid = world.addCharacter(world.addPlayer("P"), { health = health, maxHealth = maxHealth })
			return world, model, humanoid
		end

		t.test("TakeDamage 는 체력을 깎고 0 밑으로 내려가지 않는다", function()
			local _, _, humanoid = newHumanoid(100, 100)
			humanoid:TakeDamage(30)
			t.expect(humanoid.Health).toBe(70)
			humanoid:TakeDamage(1000)
			t.expect(humanoid.Health).toBe(0)
		end)

		t.test(
			"0 이하·숫자 아님·이미 죽은 뒤의 TakeDamage 는 아무 일도 없다(그래도 호출은 기록된다)",
			function()
				local world, _, humanoid = newHumanoid(50, 100)
				humanoid:TakeDamage(0)
				humanoid:TakeDamage(-10)
				humanoid:TakeDamage("x")
				t.expect(humanoid.Health).toBe(50)
				humanoid:TakeDamage(50)
				humanoid:TakeDamage(5)
				t.expect(humanoid.Health).toBe(0)
				t.expect(#world.humanoidCalls).toBe(5)
			end
		)

		t.test(
			"Health 대입은 [0, MaxHealth] 로 잘린다. MaxHealth 를 줄이면 Health 도 줄고, 늘려도 회복하지 않는다",
			function()
				local _, _, humanoid = newHumanoid(50, 100)
				humanoid.Health = 500
				t.expect(humanoid.Health).toBe(100)
				humanoid.Health = -5
				t.expect(humanoid.Health).toBe(0)
				humanoid.Health = 100
				humanoid.MaxHealth = 60
				t.expect(humanoid.Health).toBe(60)
				humanoid.MaxHealth = 200
				t.expect(humanoid.Health).toBe(60)
			end
		)

		t.test("Health 가 숫자가 아니면 오류", function()
			local _, _, humanoid = newHumanoid(50, 100)
			t.expect(function()
				humanoid.Health = "많이"
			end).toThrow()
			t.expect(function()
				humanoid.Health = 0 / 0
			end).toThrow()
		end)

		t.test(
			"HealthChanged(새 체력)·GetPropertyChangedSignal(Health) 는 값이 실제로 바뀔 때만 나간다",
			function()
				local _, _, humanoid = newHumanoid(100, 100)
				local seen, propFired = {}, 0
				humanoid.HealthChanged:Connect(function(value)
					table.insert(seen, value)
				end)
				humanoid:GetPropertyChangedSignal("Health"):Connect(function()
					propFired += 1
				end)
				humanoid:TakeDamage(25)
				humanoid.Health = 75 -- 같은 값
				humanoid.Health = 80
				t.expect(seen).toEqual({ 75, 80 })
				t.expect(propFired).toBe(2)
			end
		)

		t.test("TakeDamage 호출 기록: Model·Amount·Before·After", function()
			local world, model, humanoid = newHumanoid(100, 100)
			humanoid:TakeDamage(40)
			local call = world.humanoidCalls[1]
			t.expect(call.Model == model).toBe(true)
			t.expect(call.Amount).toBe(40)
			t.expect(call.Before).toBe(100)
			t.expect(call.After).toBe(60)
			t.expect(call.ForceField).toBe(false)
		end)
	end)

	t.describe("가짜 Humanoid: ForceField", function()
		t.test(
			"ForceField 가 있으면 TakeDamage 가 깎지 않는다(기록에는 ForceField = true), 없애면 다시 깎인다",
			function()
				local world = newWorld()
				local model, humanoid = world.addCharacter(world.addPlayer("P"), { health = 100 })
				world.setForceField(model, true)
				humanoid:TakeDamage(30)
				t.expect(humanoid.Health).toBe(100)
				t.expect(world.humanoidCalls[1].ForceField).toBe(true)
				t.expect(world.humanoidCalls[1].After).toBe(100)
				world.setForceField(model, false)
				humanoid:TakeDamage(30)
				t.expect(humanoid.Health).toBe(70)
			end
		)

		t.test(
			"서비스가 직접 Instance.new(ForceField) 를 붙여도 같다(setForceField 와 같은 표식)",
			function()
				local world = newWorld()
				local model, humanoid = world.addCharacter(world.addPlayer("P"), { health = 100 })
				local field = world.InstanceLib.new("ForceField")
				field.Parent = model
				humanoid:TakeDamage(30)
				t.expect(humanoid.Health).toBe(100)
			end
		)

		t.test("ForceField 가 있어도 Health 직접 대입은 먹는다(진짜와 같다)", function()
			local world = newWorld()
			local model, humanoid = world.addCharacter(world.addPlayer("P"), { health = 100 })
			world.setForceField(model, true)
			humanoid.Health = 10
			t.expect(humanoid.Health).toBe(10)
		end)
	end)

	t.describe("가짜 Humanoid: Died 타이밍", function()
		-- 체력 0 이 되는 순간부터 Died 핸들러가 실행되기까지를 관찰한다
		local function observe(mode, characterOpts)
			local world = newWorld({ combat = { diedMode = mode } })
			local model, humanoid = world.addCharacter(world.addPlayer("P"), characterOpts or { health = 10 })
			local log = {}
			humanoid.Died:Connect(function()
				table.insert(log, "Died")
			end)
			return world, model, humanoid, log
		end

		t.test("immediate(기본): TakeDamage 안에서 즉시 발화한다", function()
			local _, _, humanoid, log = observe("immediate")
			humanoid:TakeDamage(10)
			t.expect(log).toEqual({ "Died" })
		end)

		t.test("deferred: TakeDamage 직후에는 안 나가고 world.flush 뒤에 나간다", function()
			local world, _, humanoid, log = observe("deferred")
			humanoid:TakeDamage(10)
			t.expect(log).toEqual({})
			t.expect(world.pendingDeferred()).toBe(1)
			world.flush()
			t.expect(log).toEqual({ "Died" })
		end)

		t.test(
			"manual: fireDied 를 부를 때까지 안 나간다. 체력이 0 이 아니면 fireDied 는 오류",
			function()
				local world, model, humanoid, log = observe("manual", { health = 10 })
				t.expect(function()
					world.fireDied(model)
				end).toThrow()
				humanoid:TakeDamage(10)
				world.flush()
				t.expect(log).toEqual({})
				world.fireDied(model)
				t.expect(log).toEqual({ "Died" })
			end
		)

		t.test(
			"Died 는 한 번만 나간다(죽은 뒤 더 때리거나 Health 를 0 으로 다시 써도)",
			function()
				local _, _, humanoid, log = observe("immediate")
				humanoid:TakeDamage(10)
				humanoid:TakeDamage(10)
				humanoid.Health = 0
				t.expect(#log).toBe(1)
			end
		)

		t.test("Health = 0 대입도 Died 를 일으킨다", function()
			local _, _, humanoid, log = observe("immediate")
			humanoid.Health = 0
			t.expect(#log).toBe(1)
		end)

		t.test("캐릭터별 diedMode 가 세계 기본을 덮어쓴다", function()
			local world, _, humanoid, log = observe("immediate", { health = 10, diedMode = "deferred" })
			humanoid:TakeDamage(10)
			t.expect(log).toEqual({})
			world.flush()
			t.expect(#log).toBe(1)
		end)

		t.test("체력이 0 이 되는 순간 HealthChanged 는 Died 보다 먼저 나간다", function()
			local _, _, humanoid, log = observe("immediate")
			humanoid.HealthChanged:Connect(function(value)
				table.insert(log, "Changed:" .. tostring(value))
			end)
			humanoid:TakeDamage(10)
			t.expect(log).toEqual({ "Changed:0", "Died" })
		end)
	end)
end
