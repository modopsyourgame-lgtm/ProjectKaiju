--!nonstrict
-- 시험 지원 MonsterWorld 의 핵심 가짜들 스펙: 순수 도우미(스폰 점·경계 상자·구-박스 교차·괴수 설명), 가짜 workspace:GetPartBoundsInRadius + OverlapParams,
-- CollectionService:GetInstanceAddedSignal/RemovedSignal, 체력 규칙을 가진 가짜 Humanoid(+속성 쓰기 기록), 가짜 괴수 캐릭터(world.addMonster).
-- 괴수 서버 서비스(MonsterService·MonsterBody 등)의 시뮬레이션 스펙이 이 가짜를 믿고 쓰므로 가짜 자체를 시험한다.
-- (계약: docs/stages/stage-5a.md §9.1. ServiceWorld/ClientWorld 확장은 serviceworld_monster·clientworld_monster 스펙.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MonsterWorld = require("../../support/MonsterWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3

	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {} -- 서비스는 읽지 않는다(가짜 세계 자체를 시험한다)
		opts.monster = opts.monster or true
		return ServiceWorld.new(opts)
	end

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function describeDeps(world)
		return {
			names = world.load("Shared/Names"),
			config = world.Config,
			monsters = world.load("Shared/Data/Unlocks/Monsters"),
			assets = world.load("Shared/Assets/Monsters"),
		}
	end

	t.describe("순수 도우미", function()
		t.test(
			"spawnPoint: 3a 계획 점 모양(Faction = Monster)이고 얼어 있다. Yaw·Surface 기본은 0·Land",
			function()
				local point = MonsterWorld.spawnPoint("K:1", 3, 4)
				t.expect(point.Id).toBe("K:1")
				t.expect(point.Faction).toBe("Monster")
				t.expect(point.x).toBe(3)
				t.expect(point.z).toBe(4)
				t.expect(point.Yaw).toBe(0)
				t.expect(point.Surface).toBe("Land")
				t.expect(table.isfrozen(point)).toBe(true)
				t.expect(MonsterWorld.spawnPoint("K:2", 0, 0, 90, "Sea").Surface).toBe("Sea")
			end
		)

		t.test("defaultSpawnPoints: 육지 2 + 바다 2, 전부 유한하고 Id 가 겹치지 않는다", function()
			local points = MonsterWorld.defaultSpawnPoints()
			local counts, ids = { Land = 0, Sea = 0 }, {}
			for _, point in points do
				counts[point.Surface] += 1
				t.expect(MonsterWorld.isFinite(point.x) and MonsterWorld.isFinite(point.z)).toBe(true)
				t.expect(ids[point.Id]).toBeNil()
				ids[point.Id] = true
			end
			t.expect(counts.Land).toBe(2)
			t.expect(counts.Sea).toBe(2)
		end)

		t.test("boundingBox: 축 정렬 합집합의 중심과 크기. 파트가 없으면 항등·0 벡터", function()
			local world = newWorld()
			local a = world.addPart(Vector3.new(0, 5, 0), Vector3.new(2, 2, 2), "A")
			local b = world.addPart(Vector3.new(10, 5, 4), Vector3.new(4, 6, 2), "B")
			local center, size = MonsterWorld.boundingBox({ a, b })
			near(center.Position, 5.5, 5, 2) -- X: -1..12, Y: 2..8, Z: -1..5
			near(size, 13, 6, 6)
			local emptyCenter, emptySize = MonsterWorld.boundingBox({})
			near(emptyCenter.Position, 0, 0, 0)
			near(emptySize, 0, 0, 0)
		end)

		local touchCases = {
			-- { 이름, 구 중심, 반지름, 기대 }  (박스: 중심 (0,0,0), 크기 (4,4,4) → 면 ±2)
			{ "안에 있다", Vector3.new(0, 0, 0), 0.5, true },
			{ "면에 정확히 닿는다(경계 포함)", Vector3.new(5, 0, 0), 3, true },
			{ "면에서 아주 조금 떨어졌다", Vector3.new(5, 0, 0), 2.99, false },
			{ "모서리 대각선: 거리 √3 ≈ 1.73 은 닿는다", Vector3.new(3, 3, 3), 1.75, true },
			{
				"모서리 대각선: 거리 √3 보다 작은 반지름은 닿지 않는다",
				Vector3.new(3, 3, 3),
				1.7,
				false,
			},
			{ "반지름 0 은 박스 안의 점만", Vector3.new(1, 1, 1), 0, true },
		}
		for _, case in touchCases do
			t.test("sphereTouchesBox: " .. case[1], function()
				t.expect(MonsterWorld.sphereTouchesBox(case[2], case[3], Vector3.zero, Vector3.new(4, 4, 4)))
					.toBe(case[4])
			end)
		end

		t.test(
			"describe: 데이터·에셋에서 계열·서식지·Tier·몸 크기·루트 크기·Attribute 9개를 채운다",
			function()
				local world = newWorld()
				local d = describeDeps(world)
				local info = MonsterWorld.describe(d, { monsterId = "NonBio_Sea_T1" })
				t.expect(info.Family).toBe("NonBio")
				t.expect(info.Habitat).toBe("Sea")
				t.expect(info.Tier).toBe(1)
				t.expect(info.BodySize).toEqual(d.assets.NonBio_Sea_T1.Size)
				t.expect(info.RootSize).toEqual(d.assets.NonBio_Sea_T1.Parts[1].Size)
				local attr = d.names.Attr
				local expectedKeys = {
					attr.MonsterId,
					attr.MonsterFamily,
					attr.MonsterHabitat,
					attr.MonsterTier,
					attr.DetectionRange,
					attr.MonsterAttackCooldown,
					attr.MonsterOffWater,
					attr.MonsterAttackSeq,
					attr.Faction,
				}
				for _, key in expectedKeys do
					t.expect(info.Attrs[key] ~= nil).toBe(true)
				end
				t.expect(info.Attrs[attr.MonsterId]).toBe("NonBio_Sea_T1")
				t.expect(info.Attrs[attr.MonsterOffWater]).toBe(false)
				t.expect(info.Attrs[attr.MonsterAttackSeq]).toBe(0)
				t.expect(info.Attrs[attr.Faction]).toBe("Monster")
				-- 감지 범위 = 계열 × Tier × 서식지, 공격 간격 = 계열 기본 ÷ (Tier × 서식지 공격속도)
				local monsterConfig = world.Config.Monster
				t.expect(info.Attrs[attr.DetectionRange]).toBeNear(
					monsterConfig.Family.NonBio.DetectionRange
						* monsterConfig.Tier[1].DetectionRange
						* monsterConfig.Habitat.Sea.DetectionRange
				)
			end
		)

		t.test(
			"describe: 옵션이 데이터를 이기고(attrs 포함), 데이터에 없는 ID 도 값을 주면 된다",
			function()
				local world = newWorld()
				local d = describeDeps(world)
				local attr = d.names.Attr
				local info = MonsterWorld.describe(d, {
					monsterId = "Test_Monster",
					family = "Other",
					habitat = "Land",
					tier = 9,
					bodySize = { 1, 2, 3 },
					rootSize = { 1, 1, 1 },
					detectionRange = 123,
					attackCooldown = 0.5,
					faction = "Civilian",
					attrs = { [attr.MonsterAttackSeq] = 7 },
				})
				t.expect(info.Family).toBe("Other")
				t.expect(info.BodySize).toEqual({ 1, 2, 3 })
				t.expect(info.Attrs[attr.DetectionRange]).toBe(123)
				t.expect(info.Attrs[attr.MonsterAttackCooldown]).toBe(0.5)
				t.expect(info.Attrs[attr.Faction]).toBe("Civilian")
				t.expect(info.Attrs[attr.MonsterAttackSeq]).toBe(7)
			end
		)

		t.test(
			"describe: Config 에 없는 계열이고 값도 안 주면 오류(조용히 0 으로 만들지 않는다)",
			function()
				local world = newWorld()
				t.expect(function()
					MonsterWorld.describe(describeDeps(world), { monsterId = "Test_Monster", family = "Other" })
				end).toThrow("Config.Monster")
			end
		)
	end)

	t.describe("가짜 workspace:GetPartBoundsInRadius + OverlapParams", function()
		t.test(
			"구에 닿는 CanQuery 파트만, 등록(workspace 아래) 순서대로 돌려준다. Terrain 은 건너뛴다",
			function()
				local world = newWorld()
				local near1 = world.addPart(Vector3.new(10, 0, 0), Vector3.new(2, 2, 2), "Near")
				local far = world.addPart(Vector3.new(100, 0, 0), Vector3.new(2, 2, 2), "Far")
				local hidden = world.addPart(Vector3.new(5, 0, 0), Vector3.new(2, 2, 2), "Hidden", { canQuery = false })
				local found = world.workspace:GetPartBoundsInRadius(Vector3.new(0, 0, 0), 12)
				t.expect(#found).toBe(1) -- Terrain(원점에 기본 파트로 있다)도 hidden 도 far 도 빠진다
				t.expect(found[1] == near1).toBe(true)
				t.expect(table.find(found, far)).toBeNil()
				t.expect(table.find(found, hidden)).toBeNil()
				-- 반지름을 늘리면 먼 파트도 들어온다(순서 = 만든 순서)
				local all = world.workspace:GetPartBoundsInRadius(Vector3.new(0, 0, 0), 120)
				t.expect(all[1] == near1).toBe(true)
				t.expect(all[2] == far).toBe(true)
			end
		)

		t.test("workspace 밖(부모 없음·다른 폴더)의 파트는 안 나온다", function()
			local world = newWorld()
			local loose = world.addPart(Vector3.new(1, 0, 0), Vector3.new(2, 2, 2), "Loose")
			loose.Parent = nil
			t.expect(#world.workspace:GetPartBoundsInRadius(Vector3.zero, 10)).toBe(0)
		end)

		t.test("Exclude(기본): 필터 인스턴스와 그 후손을 뺀다", function()
			local world = newWorld()
			local model = world.newInstance("Model", "Group")
			model.Parent = world.workspace
			local inside = world.addPart(Vector3.new(1, 0, 0), Vector3.new(2, 2, 2), "Inside", { parent = model })
			local outside = world.addPart(Vector3.new(0, 0, 1), Vector3.new(2, 2, 2), "Outside")
			local params = world.OverlapParams.new()
			t.expect(params.FilterType == world.Enum.RaycastFilterType.Exclude).toBe(true)
			params.FilterDescendantsInstances = { model }
			local found = world.workspace:GetPartBoundsInRadius(Vector3.zero, 5, params)
			t.expect(#found).toBe(1)
			t.expect(found[1] == outside).toBe(true)
			t.expect(table.find(found, inside)).toBeNil()
		end)

		t.test("Include: 필터에 있는 것(후손 포함)만", function()
			local world = newWorld()
			local model = world.newInstance("Model", "Group")
			model.Parent = world.workspace
			local inside = world.addPart(Vector3.new(1, 0, 0), Vector3.new(2, 2, 2), "Inside", { parent = model })
			world.addPart(Vector3.new(0, 0, 1), Vector3.new(2, 2, 2), "Outside")
			local params = world.OverlapParams.new()
			params.FilterType = world.Enum.RaycastFilterType.Include
			params.FilterDescendantsInstances = { model }
			local found = world.workspace:GetPartBoundsInRadius(Vector3.zero, 5, params)
			t.expect(#found).toBe(1)
			t.expect(found[1] == inside).toBe(true)
		end)

		t.test("MaxParts: 0 은 제한 없음, 양수면 앞에서 그만큼만", function()
			local world = newWorld()
			for index = 1, 4 do
				world.addPart(Vector3.new(index, 0, 0), Vector3.new(1, 1, 1), "P" .. index)
			end
			local params = world.OverlapParams.new()
			t.expect(params.MaxParts).toBe(0)
			t.expect(#world.workspace:GetPartBoundsInRadius(Vector3.zero, 20, params)).toBe(4)
			params.MaxParts = 2
			t.expect(#world.workspace:GetPartBoundsInRadius(Vector3.zero, 20, params)).toBe(2)
		end)

		t.test(
			"호출 기록: 위치·반지름·필터(호출 시점 사본)·결과. 읽은 필터 목록을 고쳐도 params 는 안 바뀐다",
			function()
				local world = newWorld()
				local wall = world.addPart(Vector3.new(1, 0, 0), Vector3.new(2, 2, 2), "Wall")
				local params = world.OverlapParams.new()
				params.FilterDescendantsInstances = { wall }
				local list = params.FilterDescendantsInstances
				table.insert(list, world.workspace) -- 사본을 고쳤을 뿐
				t.expect(#params.FilterDescendantsInstances).toBe(1)
				world.workspace:GetPartBoundsInRadius(Vector3.new(0, 1, 0), 9, params)
				local call = world.partBoundsCalls[1]
				t.expect(call.Index).toBe(1)
				near(call.Position, 0, 1, 0)
				t.expect(call.Radius).toBe(9)
				t.expect(#call.Filter).toBe(1)
				t.expect(#call.Result).toBe(0) -- wall 은 Exclude 였다
				world.clearPartBoundsCalls()
				t.expect(#world.partBoundsCalls).toBe(0)
			end
		)

		t.test("잘못된 인자(Vector3 아님·음수·NaN 반지름)는 오류", function()
			local world = newWorld()
			t.expect(function()
				world.workspace:GetPartBoundsInRadius({ 0, 0, 0 }, 5)
			end).toThrow("Vector3")
			t.expect(function()
				world.workspace:GetPartBoundsInRadius(Vector3.zero, -1)
			end).toThrow("radius")
			t.expect(function()
				world.workspace:GetPartBoundsInRadius(Vector3.zero, 0 / 0)
			end).toThrow("radius")
		end)

		t.test("서비스가 읽는 스크립트 환경에도 OverlapParams 전역이 있다", function()
			local world = newWorld()
			local wall = world.addPart(Vector3.new(1, 0, 0), Vector3.new(2, 2, 2), "Wall")
			local found = world.runSource([[
				local params = OverlapParams.new()
				params.FilterType = Enum.RaycastFilterType.Include
				params.FilterDescendantsInstances = { workspace }
				return workspace:GetPartBoundsInRadius(Vector3.new(0, 0, 0), 5, params)
			]])
			t.expect(found[1] == wall).toBe(true)
		end)
	end)

	t.describe("CollectionService:GetInstanceAddedSignal / GetInstanceRemovedSignal", function()
		local function watch(world, tag)
			local log = { added = {}, removed = {} }
			world.CollectionService:GetInstanceAddedSignal(tag):Connect(function(instance)
				table.insert(log.added, instance)
			end)
			world.CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance)
				table.insert(log.removed, instance)
			end)
			return log
		end

		t.test(
			"세계 안의 인스턴스에 태그를 붙이면 Added 가 한 번 나온다(같은 태그를 또 붙여도 한 번)",
			function()
				local world = newWorld()
				local log = watch(world, "Foo")
				local part = world.newInstance("Part", "P")
				part.Parent = world.workspace
				world.CollectionService:AddTag(part, "Foo")
				world.CollectionService:AddTag(part, "Foo")
				part:AddTag("Foo")
				t.expect(#log.added).toBe(1)
				t.expect(log.added[1] == part).toBe(true)
				t.expect(#world.CollectionService:GetTagged("Foo")).toBe(1)
			end
		)

		t.test(
			"세계 밖에서 태그를 붙이면 workspace 에 들어올 때 Added(진짜 MonsterBody → SpawnService 순서)",
			function()
				local world = newWorld()
				local log = watch(world, "Foo")
				local part = world.newInstance("Part", "P")
				world.CollectionService:AddTag(part, "Foo")
				t.expect(#log.added).toBe(0)
				part.Parent = world.workspace
				t.expect(#log.added).toBe(1)
			end
		)

		t.test("모델째 들어오면 태그를 가진 자손마다 Added, 나가면 Removed(한 번씩)", function()
			local world = newWorld()
			local log = watch(world, "Foo")
			local model = world.newInstance("Model", "M")
			local a, b = world.newInstance("Part", "A"), world.newInstance("Part", "B")
			a.Parent, b.Parent = model, model
			world.CollectionService:AddTag(a, "Foo")
			world.CollectionService:AddTag(b, "Foo")
			model.Parent = world.workspace
			t.expect(#log.added).toBe(2)
			model.Parent = world.ReplicatedStorage -- 세계 안에서 옮겨 다녀도 다시 알리지 않는다
			t.expect(#log.added).toBe(2)
			t.expect(#log.removed).toBe(0)
			model.Parent = nil
			t.expect(#log.removed).toBe(2)
			model.Parent = world.workspace
			t.expect(#log.added).toBe(4) -- 다시 들어오면 다시 알린다
		end)

		t.test(
			"태그를 떼면 Removed. 파괴해도 Removed. 안 붙은 태그의 시그널은 조용하다",
			function()
				local world = newWorld()
				local foo, bar = watch(world, "Foo"), watch(world, "Bar")
				local part = world.newInstance("Part", "P")
				part.Parent = world.workspace
				part:AddTag("Foo")
				part:RemoveTag("Foo")
				t.expect(#foo.removed).toBe(1)
				part:RemoveTag("Foo") -- 이미 뗐다
				t.expect(#foo.removed).toBe(1)
				part:AddTag("Foo")
				part:Destroy()
				t.expect(#foo.added).toBe(2)
				t.expect(#foo.removed).toBe(2)
				t.expect(#bar.added + #bar.removed).toBe(0)
			end
		)

		t.test(
			"태그가 문자열이 아니면 오류. 시그널은 같은 태그에 같은 것을 돌려준다",
			function()
				local world = newWorld()
				t.expect(function()
					world.CollectionService:GetInstanceAddedSignal(5)
				end).toThrow("문자열")
				t.expect(function()
					world.CollectionService:GetInstanceRemovedSignal(nil)
				end).toThrow("문자열")
				t.expect(
					world.CollectionService:GetInstanceAddedSignal("X")
						== world.CollectionService:GetInstanceAddedSignal("X")
				).toBe(true)
			end
		)
	end)

	t.describe('가짜 Humanoid (Instance.new("Humanoid"))', function()
		t.test(
			"엔진 기본: 체력 100/100, 몸 속성 기본값(WalkSpeed 16·HipHeight 0·RequiresNeck true 등)",
			function()
				local world = newWorld()
				local humanoid = world.runSource('return Instance.new("Humanoid")')
				t.expect(humanoid.ClassName).toBe("Humanoid")
				t.expect(humanoid.Health).toBe(100)
				t.expect(humanoid.MaxHealth).toBe(100)
				t.expect(humanoid.WalkSpeed).toBe(16)
				t.expect(humanoid.HipHeight).toBe(0)
				t.expect(humanoid.RequiresNeck).toBe(true)
				t.expect(humanoid.AutoRotate).toBe(true)
				t.expect(humanoid.BreakJointsOnDeath).toBe(true)
				t.expect(humanoid.UseJumpPower).toBe(true)
				near(humanoid.CameraOffset, 0, 0, 0)
				t.expect(humanoid.DisplayDistanceType == world.Enum.HumanoidDisplayDistanceType.Viewer).toBe(true)
				t.expect(#world.humanoidWrites(humanoid)).toBe(0)
			end
		)

		t.test(
			"체력 규칙: MaxHealth 를 올려야 Health 를 올릴 수 있다(범위 0~MaxHealth). 0 이 되면 Died 한 번",
			function()
				local world = newWorld()
				local humanoid = world.newFakeHumanoid()
				local died = 0
				humanoid.Died:Connect(function()
					died += 1
				end)
				humanoid.Health = 5000 -- MaxHealth 100 으로 잘린다
				t.expect(humanoid.Health).toBe(100)
				humanoid.MaxHealth = 5000
				humanoid.Health = 5000
				t.expect(humanoid.Health).toBe(5000)
				humanoid.MaxHealth = 60 -- 줄이면 체력도 따라 잘린다
				t.expect(humanoid.Health).toBe(60)
				humanoid:TakeDamage(60)
				t.expect(humanoid.Health).toBe(0)
				t.expect(died).toBe(1)
				t.expect(world.humanoidCalls[1].Amount).toBe(60)
			end
		)

		t.test("몸 속성 쓰기는 쓴 순서대로 기록된다(값·이름). 마지막 값 조회", function()
			local world = newWorld()
			local humanoid = world.newFakeHumanoid()
			humanoid.HipHeight = 14
			humanoid.WalkSpeed = 36
			humanoid.WalkSpeed = 54
			humanoid.CameraOffset = Vector3.new(0, 5, 0)
			humanoid.DisplayDistanceType = world.Enum.HumanoidDisplayDistanceType.None
			humanoid.HealthDisplayType = world.Enum.HumanoidHealthDisplayType.AlwaysOff
			local writes = world.humanoidWrites(humanoid)
			t.expect(#writes).toBe(6)
			t.expect(writes[1].Name).toBe("HipHeight")
			t.expect(writes[1].Value).toBe(14)
			t.expect(writes[3].Value).toBe(54)
			t.expect(world.lastHumanoidWrite(humanoid, "WalkSpeed")).toBe(54)
			t.expect(world.lastHumanoidWrite(humanoid, "JumpPower")).toBeNil()
			t.expect(humanoid.HipHeight).toBe(14)
			near(humanoid.CameraOffset, 0, 5, 0)
			t.expect(humanoid.DisplayDistanceType == world.Enum.HumanoidDisplayDistanceType.None).toBe(true)
			t.expect(humanoid.HealthDisplayType == world.Enum.HumanoidHealthDisplayType.AlwaysOff).toBe(true)
		end)

		t.test("Humanoid 마다 기록과 값이 따로다", function()
			local world = newWorld()
			local first, second = world.newFakeHumanoid(), world.newFakeHumanoid()
			first.WalkSpeed = 40
			t.expect(second.WalkSpeed).toBe(16)
			t.expect(#world.humanoidWrites(second)).toBe(0)
		end)

		t.test(
			"흔적이 남지 않는다: workspace 자식·CombatDummy 태그가 늘지 않고, 다른 클래스·두 번째 인자 규칙은 그대로",
			function()
				local world = newWorld()
				local before = #world.workspace:GetChildren()
				local dummyTag = world.load("Shared/Names").Tag.CombatDummy
				world.newFakeHumanoid()
				world.runSource('return Instance.new("Humanoid")')
				t.expect(#world.workspace:GetChildren()).toBe(before)
				t.expect(world.CollectionService:tagCount(dummyTag)).toBe(0)
				t.expect(#world.raycastCalls).toBe(0)
				local part = world.runSource('return Instance.new("Part")')
				t.expect(part.TakeDamage).toBeNil() -- 일반 인스턴스
				t.expect(function()
					world.runSource('return Instance.new("Humanoid", workspace)')
				end).toThrow("두 번째 인자")
			end
		)
	end)

	t.describe("world.addMonster: 가짜 괴수 캐릭터", function()
		t.test(
			"구조: Model(플레이어 이름)·HumanoidRootPart(PrimaryPart)·Body·Humanoid, workspace 아래, player.Character",
			function()
				local world = newWorld()
				local player = world.addPlayer("Kai")
				local model, humanoid =
					world.addMonster(player, { monsterId = "Bio_Land_T1", position = Vector3.new(10, 30, -5) })
				local assets = world.load("Shared/Assets/Monsters")
				t.expect(model.Name).toBe("Kai")
				t.expect(model.Parent == world.workspace).toBe(true)
				t.expect(player.Character == model).toBe(true)
				t.expect(model.PrimaryPart == model:FindFirstChild("HumanoidRootPart")).toBe(true)
				t.expect(model:FindFirstChild("Humanoid") == humanoid).toBe(true)
				local body = model:FindFirstChild("Body")
				near(body.Size, assets.Bio_Land_T1.Size[1], assets.Bio_Land_T1.Size[2], assets.Bio_Land_T1.Size[3])
				near(body.CFrame.Position, 10, 30, -5)
				near(model:GetExtentsSize(), 14, 26, 10) -- 루트(4x4x4)는 몸 안에 있다
				local _, size = model:GetBoundingBox()
				near(size, 14, 26, 10)
			end
		)

		t.test("Config.Monster.Body 의 충돌·투명 설정이 반영된다(루트 투명·몸 Massless)", function()
			local world = newWorld()
			local model = world.addMonster(world.addPlayer("Kai"), {})
			local bodyConfig = world.Config.Monster.Body
			local root, body = model:FindFirstChild("HumanoidRootPart"), model:FindFirstChild("Body")
			t.expect(root.Transparency).toBe(bodyConfig.RootTransparency)
			t.expect(root.CanCollide).toBe(bodyConfig.RootCanCollide)
			t.expect(body.CanCollide).toBe(bodyConfig.BodyCanCollide)
			t.expect(body.Massless).toBe(bodyConfig.BodyMassless)
			t.expect(root.Anchored).toBe(false)
			t.expect(root.CanQuery and body.CanQuery).toBe(true)
		end)

		t.test(
			"Attribute: 괴수 ID·계열·서식지·Tier·감지 범위·공격 간격·MonsterOffWater(false)·MonsterAttackSeq(0)·Faction",
			function()
				local world = newWorld()
				local attr = world.load("Shared/Names").Attr
				local model = world.addMonster(world.addPlayer("Kai"), { monsterId = "Bio_Sea_T1" })
				t.expect(model:GetAttribute(attr.MonsterId)).toBe("Bio_Sea_T1")
				t.expect(model:GetAttribute(attr.MonsterFamily)).toBe("Bio")
				t.expect(model:GetAttribute(attr.MonsterHabitat)).toBe("Sea")
				t.expect(model:GetAttribute(attr.MonsterTier)).toBe(1)
				t.expect(model:GetAttribute(attr.MonsterOffWater)).toBe(false)
				t.expect(model:GetAttribute(attr.MonsterAttackSeq)).toBe(0)
				t.expect(model:GetAttribute(attr.Faction)).toBe("Monster")
				t.expect(model:GetAttribute(attr.DetectionRange) > 0).toBe(true)
				t.expect(model:GetAttribute(attr.MonsterAttackCooldown) > 0).toBe(true)
			end
		)

		t.test(
			"태그: 모델에 Monster, 파트(루트·Body)마다 MonsterBody. Added 시그널이 모델째 한 번",
			function()
				local world = newWorld()
				local tag = world.load("Shared/Names").Tag
				local added = {}
				world.CollectionService:GetInstanceAddedSignal(tag.Monster):Connect(function(instance)
					table.insert(added, instance)
				end)
				local bodies = 0
				world.CollectionService:GetInstanceAddedSignal(tag.MonsterBody):Connect(function()
					bodies += 1
				end)
				local model = world.addMonster(world.addPlayer("Kai"), {})
				t.expect(#added).toBe(1)
				t.expect(added[1] == model).toBe(true)
				t.expect(bodies).toBe(2)
				t.expect(world.CollectionService:GetTagged(tag.Monster)[1] == model).toBe(true)
				t.expect(#world.CollectionService:GetTagged(tag.MonsterBody)).toBe(2)
				local bare = world.addMonster(world.addPlayer("Bare"), { noTags = true })
				t.expect(world.CollectionService:HasTag(bare, tag.Monster)).toBe(false)
			end
		)

		t.test(
			"체력: 기본 100, health 만 주면 최대도 그 값, maxHealth 도 주면 현재만 낮다",
			function()
				local world = newWorld()
				local _, defaultHumanoid = world.addMonster(world.addPlayer("A"), {})
				t.expect(defaultHumanoid.Health).toBe(100)
				local _, onlyHealth = world.addMonster(world.addPlayer("B"), { health = 500 })
				t.expect(onlyHealth.MaxHealth).toBe(500)
				t.expect(onlyHealth.Health).toBe(500)
				local _, both = world.addMonster(world.addPlayer("C"), { health = 200, maxHealth = 60000 })
				t.expect(both.MaxHealth).toBe(60000)
				t.expect(both.Health).toBe(200)
			end
		)

		t.test("diedMode manual: 체력이 0 이 되어도 world.fireDied 전에는 Died 가 안 나간다", function()
			local world = newWorld()
			local _, humanoid = world.addMonster(world.addPlayer("A"), { health = 10, diedMode = "manual" })
			local died = 0
			humanoid.Died:Connect(function()
				died += 1
			end)
			humanoid:TakeDamage(10)
			t.expect(died).toBe(0)
			world.fireDied(humanoid.Parent)
			t.expect(died).toBe(1)
		end)

		t.test(
			"공간 질의에 걸린다: 괴수 위치 근처 질의는 몸 파트를 주고, 내 캐릭터를 Exclude 하면 못 찾는다",
			function()
				local world = newWorld()
				local model = world.addMonster(world.addPlayer("Kai"), { position = Vector3.new(0, 30, 0) })
				local found = world.workspace:GetPartBoundsInRadius(Vector3.new(0, 30, 0), 3)
				t.expect(table.find(found, model:FindFirstChild("Body")) ~= nil).toBe(true)
				t.expect(table.find(found, model:FindFirstChild("HumanoidRootPart")) ~= nil).toBe(true)
				local params = world.OverlapParams.new()
				params.FilterDescendantsInstances = { model }
				t.expect(#world.workspace:GetPartBoundsInRadius(Vector3.new(0, 30, 0), 3, params)).toBe(0)
				-- 몸(14x26x10)이 커서 중심에서 떨어져도 닿는다(루트 4x4x4 는 안 닿는다)
				local wide = world.workspace:GetPartBoundsInRadius(Vector3.new(20, 30, 0), 14)
				t.expect(#wide).toBe(1)
				t.expect(wide[1] == model:FindFirstChild("Body")).toBe(true)
			end
		)

		t.test("레이캐스트 표적으로도 등록된다(몸 정면 조준이 맞는다)", function()
			local world = newWorld()
			local model = world.addMonster(world.addPlayer("Kai"), { position = Vector3.new(0, 30, 0) })
			local result = world.workspace:Raycast(Vector3.new(0, 30, 40), Vector3.new(0, 0, -80))
			t.expect(result ~= nil and result.Instance == model:FindFirstChild("Body")).toBe(true)
		end)

		t.test("몸을 없애면(Destroy) 태그 Removed 가 나가고 GetTagged 에서 빠진다", function()
			local world = newWorld()
			local tag = world.load("Shared/Names").Tag
			local player = world.addPlayer("Kai")
			local model = world.addMonster(player, {})
			local removed = 0
			world.CollectionService:GetInstanceRemovedSignal(tag.Monster):Connect(function()
				removed += 1
			end)
			world.removeCharacter(player)
			t.expect(removed).toBe(1)
			t.expect(#world.CollectionService:GetTagged(tag.Monster)).toBe(0)
			t.expect(world.isDestroyed(model)).toBe(true)
		end)
	end)
end
