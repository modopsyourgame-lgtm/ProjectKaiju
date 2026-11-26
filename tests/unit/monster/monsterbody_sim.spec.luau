--!nonstrict
-- MonsterBody 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.8, 결정 D-109·D-111.
-- 사양: "3D 디자인은 만들지 말고 회색 박스/원기둥 플레이스홀더 + 이름표(BillboardGui)" → ModelFactory 의 회색 박스 모델에 루트·Humanoid·태그·속성만 붙인다.
-- 실제 MonsterBody·ModelFactory·Placeholder 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020). 물리·실제 Humanoid 동작(HipHeight 가 만드는 높이)은 가짜가 흉내 내지 못한다(사용자 직접 확인 목록).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local MONSTERS = { "Bio_Land_T1", "Bio_Sea_T1", "Bio_Air_T1", "NonBio_Land_T1", "NonBio_Sea_T1", "NonBio_Air_T1" }
	local ATTRS = {
		"MonsterId",
		"MonsterFamily",
		"MonsterHabitat",
		"MonsterTier",
		"DetectionRange",
		"MonsterAttackCooldown",
		"MonsterOffWater",
		"MonsterAttackSeq",
	}

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = {},
			monster = { fakes = { "SpawnService" } },
			config = config,
		})
		world.Body = world.load("Server/Monster/MonsterBody")
		return world
	end

	-- 능력치(MonsterBody.create 에 넘기는 값). 몸 속성 확인용이라 순수 모듈로 계산한다
	local function statsFor(world, monsterId)
		local item = world.load("Shared/UnlockCatalog").Items[monsterId]
		local stats = world.load("Shared/Logic/MonsterStats").compute(
			{ Config = world.Config.Monster, Upgrades = world.Config.Shop.Upgrades },
			{ Family = item.Family, Habitat = item.Habitat, Tier = item.Tier }
		)
		return stats, { Family = item.Family, Habitat = item.Habitat, Tier = item.Tier }
	end

	local function create(world, monsterId)
		local stats, info = statsFor(world, monsterId)
		local model, geometry = world.Body.create(monsterId, stats, info)
		return model, geometry, stats, info
	end

	local function baseParts(model)
		local list = {}
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("BasePart") then
				table.insert(list, descendant)
			end
		end
		return list
	end

	t.test("실제 외형은 몸통에 팔다리를 붙이고 끝 관절은 바로 앞 관절을 따른다", function()
		local world = newWorld()
		local source = world.addRealModel("Bio_Land_T1", 4)
		for i, name in { "Body", "Leg_L1", "Leg_L1_2", "Unassigned_4" } do
			source:FindFirstChild("RealPart" .. i).Name = name
		end
		local model = create(world, "Bio_Land_T1")
		expect(model).never.toBeNil()
		local body, leg, calf = model.Body, model.Leg_L1, model.Leg_L1_2
		expect(body.KaijuSegment.Part0).toBe(model.PrimaryPart)
		expect(leg.KaijuSegment.Part0).toBe(body)
		expect(calf.KaijuSegment.Part0).toBe(leg)
		expect(model.Unassigned_4:FindFirstChildOfClass("WeldConstraint").Part0).toBe(body)
	end)

	t.describe("create: 몸 구조(루트·Humanoid·태그·Attribute)", function()
		for _, monsterId in MONSTERS do
			t.test(
				monsterId .. ": 부모 없는 Model, 루트가 PrimaryPart, Humanoid 하나, Attribute 8개와 태그",
				function()
					local world = newWorld()
					local model, geometry, stats, info = create(world, monsterId)
					expect(model).never.toBeNil()
					expect(model.Parent).toBeNil() -- 부모는 SpawnService 가 둔다
					expect(model.PrimaryPart).never.toBeNil()
					expect(model.PrimaryPart.Name).toBe("HumanoidRootPart")
					expect(model:FindFirstChild("HumanoidRootPart")).never.toBeNil()
					local humanoids = 0
					for _, child in model:GetChildren() do
						if child.ClassName == "Humanoid" then
							humanoids += 1
						end
					end
					expect(humanoids).toBe(1)
					local attr = world.load("Shared/Names").Attr
					expect(model:GetAttribute(attr.MonsterId)).toBe(monsterId)
					expect(model:GetAttribute(attr.MonsterFamily)).toBe(info.Family)
					expect(model:GetAttribute(attr.MonsterHabitat)).toBe(info.Habitat)
					expect(model:GetAttribute(attr.MonsterTier)).toBe(info.Tier)
					expect(model:GetAttribute(attr.DetectionRange)).toBe(stats.DetectionRange)
					expect(model:GetAttribute(attr.MonsterAttackCooldown)).toBe(stats.AttackCooldown)
					expect(model:GetAttribute(attr.MonsterOffWater)).toBe(false)
					expect(model:GetAttribute(attr.MonsterAttackSeq)).toBe(0)
					for _, name in ATTRS do
						expect(attr[name]).toBe(name) -- 이름 상수가 그대로다
					end
					expect(world.CollectionService:HasTag(model, "Monster")).toBe(true)
					expect(geometry.HipHeight).toBeGreaterThan(0)
				end
			)
		end

		t.test(
			"모든 BasePart 에 MonsterBody 태그·Anchored=false·CanQuery=true. 루트와 몸의 충돌·투명·질량 설정이 다르다",
			function()
				local world = newWorld()
				local model = create(world, "Bio_Land_T1")
				local body = world.Config.Monster.Body
				local root = model.PrimaryPart
				local parts = baseParts(model)
				expect(#parts).toBeGreaterThanOrEqual(2)
				for _, part in parts do
					expect(world.CollectionService:HasTag(part, "MonsterBody")).toBe(true)
					expect(part.Anchored).toBe(false)
					expect(part.CanQuery).toBe(true)
					if part == root then
						expect(part.CanCollide).toBe(body.RootCanCollide)
						expect(part.Transparency).toBe(body.RootTransparency)
					else
						expect(part.CanCollide).toBe(body.BodyCanCollide)
						expect(part.Massless).toBe(body.BodyMassless)
					end
				end
				expect(world.CollectionService:HasTag(model, "MonsterBody")).toBe(false) -- Model 은 Monster 태그만
			end
		)

		t.test(
			"BodyCanCollide·BodyMassless 설정은 몸 파트에만 적용된다(루트는 영향 없음)",
			function()
				local world = newWorld({
					Monster = function(section)
						section.Body.BodyCanCollide = false
						section.Body.BodyMassless = false
					end,
				})
				local model = create(world, "Bio_Sea_T1")
				for _, part in baseParts(model) do
					if part == model.PrimaryPart then
						expect(part.CanCollide).toBe(true)
					else
						expect(part.CanCollide).toBe(false)
						expect(part.Massless).toBe(false)
					end
				end
			end
		)

		t.test("이름표(BillboardGui)를 가진 회색 박스다: 몸 크기는 Assets/Monsters 한 곳", function()
			local world = newWorld()
			local model = create(world, "Bio_Sea_T1")
			local bodyPart = model:FindFirstChild("Body")
			local size = world.load("Shared/Assets/Monsters").Bio_Sea_T1.Size
			expect(bodyPart.Size.X).toBe(size[1])
			expect(bodyPart.Size.Y).toBe(size[2])
			expect(bodyPart.Size.Z).toBe(size[3])
			expect(bodyPart:FindFirstChild("Nameplate")).never.toBeNil()
			expect(model:GetAttribute("IsPlaceholder")).toBe(true)
		end)
	end)

	t.describe("create: Humanoid 설정", function()
		t.test(
			"체력·속도·점프·HipHeight·카메라 오프셋·이름표 끄기가 능력치·기하대로 들어간다",
			function()
				local world = newWorld()
				local model, geometry, stats = create(world, "Bio_Land_T1")
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				local body = world.Config.Monster.Body
				expect(humanoid.MaxHealth).toBe(stats.MaxHealth)
				expect(humanoid.Health).toBe(stats.MaxHealth)
				expect(humanoid.WalkSpeed).toBe(stats.WalkSpeed)
				expect(humanoid.JumpPower).toBe(stats.JumpPower)
				expect(humanoid.HipHeight).toBe(geometry.HipHeight)
				expect(humanoid.AutoRotate).toBe(body.AutoRotate)
				expect(humanoid.RequiresNeck).toBe(false) -- true 이면 머리·목 없는 몸이 즉사한다
				expect(humanoid.BreakJointsOnDeath).toBe(body.BreakJointsOnDeath)
				expect(humanoid.UseJumpPower).toBe(body.UseJumpPower)
				expect(humanoid.CameraOffset.Y).toBeNear(geometry.CameraOffsetY, 1e-9)
				expect(humanoid.DisplayDistanceType.Name).toBe("None")
				expect(humanoid.HealthDisplayType.Name).toBe("AlwaysOff")
			end
		)

		t.test("ShowHumanoidName = true 이면 이름·체력 막대를 끄지 않는다", function()
			local world = newWorld({
				Monster = function(section)
					section.Body.ShowHumanoidName = true
				end,
			})
			local model = create(world, "Bio_Land_T1")
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			expect(world.lastHumanoidWrite(humanoid, "DisplayDistanceType")).toBeNil()
			expect(world.lastHumanoidWrite(humanoid, "HealthDisplayType")).toBeNil()
		end)

		t.test(
			"HipHeight = 루트 아랫면이 몸 바닥보다 얼마나 위인가 + HipClearance, 스폰 높이는 거기에 루트 반높이·SpawnClearance",
			function()
				local world = newWorld()
				local _, geometry = create(world, "Bio_Land_T1")
				local body = world.Config.Monster.Body
				local assets = world.load("Shared/Assets/Monsters").Bio_Land_T1
				local bodyHeight, rootHeight = assets.Size[2], assets.Parts[1].Size[2]
				local raised = bodyHeight / 2 - rootHeight / 2 -- 루트가 몸 중심에 있다
				expect(geometry.HipHeight).toBeNear(raised + body.HipClearance, 1e-9)
				expect(geometry.SpawnLift).toBeNear(
					raised + body.HipClearance + rootHeight / 2 + body.SpawnClearance,
					1e-9
				)
				expect(geometry.CameraOffsetY).toBeNear(
					bodyHeight * world.Config.Monster.Camera.OffsetPerBodyHeight,
					1e-9
				)
			end
		)
	end)

	t.describe("실제 모델·루트 보장·오류", function()
		t.test(
			"실제 모델에 HumanoidRootPart 가 없으면 DefaultRootSize 로 몸 중심에 만들어 WeldConstraint 로 붙인다",
			function()
				local world = newWorld()
				world.addRealModel("Bio_Land_T1", 2) -- 파트 2개, 루트 없음
				local model = create(world, "Bio_Land_T1")
				expect(model).never.toBeNil()
				local root = model:FindFirstChild("HumanoidRootPart")
				expect(root).never.toBeNil()
				expect(model.PrimaryPart == root).toBe(true)
				local size = world.Config.Monster.Body.DefaultRootSize
				expect(root.Size.X).toBe(size[1])
				expect(root.Size.Y).toBe(size[2])
				expect(root.Size.Z).toBe(size[3])
				expect(root:FindFirstChildOfClass("WeldConstraint")).never.toBeNil()
				expect(model:GetAttribute("IsPlaceholder")).toBe(false) -- 실제 모델 경로
				expect(root.Parent == model).toBe(true)
			end
		)

		t.test("이미 Humanoid 가 있는 모델은 재사용한다(하나만 남는다)", function()
			local world = newWorld()
			local real = world.addRealModel("Bio_Sea_T1", 1)
			local existing = world.newInstance("Humanoid", "Humanoid")
			existing.Parent = real
			local model = create(world, "Bio_Sea_T1")
			local count = 0
			for _, child in model:GetChildren() do
				if child.ClassName == "Humanoid" then
					count += 1
				end
			end
			expect(count).toBe(1)
		end)

		t.test("에셋 오류(등록되지 않은 ID)면 (nil, nil) + 경고", function()
			local world = newWorld()
			local stats, info = statsFor(world, "Bio_Land_T1")
			local model, geometry = world.Body.create("NoSuchMonster", stats, info)
			expect(model).toBeNil()
			expect(geometry).toBeNil()
			expect(world.warned("NoSuchMonster")).toBe(true)
		end)
	end)

	t.describe("measure·geometryOf", function()
		t.test("measure: 몸 높이·루트 높이·루트 아랫면의 몸 바닥 위 높이", function()
			local world = newWorld()
			local model = create(world, "Bio_Air_T1")
			local assets = world.load("Shared/Assets/Monsters").Bio_Air_T1
			local measure = world.Body.measure(model)
			expect(measure.ModelHeight).toBeNear(assets.Size[2], 1e-9)
			expect(measure.RootHeight).toBeNear(assets.Parts[1].Size[2], 1e-9)
			expect(measure.RootBottomAboveModelBottom).toBeNear(assets.Size[2] / 2 - assets.Parts[1].Size[2] / 2, 1e-9)
		end)

		t.test("measure: 루트도 PrimaryPart 도 없으면 오류", function()
			local world = newWorld()
			local empty = world.newInstance("Model", "Empty")
			expect(function()
				world.Body.measure(empty)
			end).toThrow("HumanoidRootPart")
		end)

		t.test(
			"geometryOf: 에셋 ID 별로 한 번만 재서 캐시한다(같은 표를 돌려준다). 알 수 없는 ID 는 nil + 경고",
			function()
				local world = newWorld()
				local first = world.Body.geometryOf("Bio_Sea_T1")
				local again = world.Body.geometryOf("Bio_Sea_T1")
				expect(first).never.toBeNil()
				expect(rawequal(first, again)).toBe(true)
				local _, created = create(world, "Bio_Sea_T1")
				expect(first.HipHeight).toBe(created.HipHeight)
				expect(first.SpawnLift).toBe(created.SpawnLift)
				expect(world.Body.geometryOf("NoSuchMonster")).toBeNil()
				expect(world.warned("NoSuchMonster")).toBe(true)
			end
		)
	end)
end
