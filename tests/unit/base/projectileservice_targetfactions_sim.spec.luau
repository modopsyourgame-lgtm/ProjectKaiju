--!nonstrict
-- ProjectileService.TargetFactions 시뮬레이션 스펙(실제 ProjectileService·CombatService·VehicleService·FactionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.7, 결정 D-211.
-- 8단계가 spawn 요청에 더한 선택 필드(아군 오사 필터): 요청 검증(형식·길이·개수 → Invalid)·폭발 후보 필터(blastTargetOf)·선분 충돌 통과(classifyHit)·
-- 피해자 진영 해석(플레이어 = FactionService, 그 밖의 Humanoid = Attr.Faction, 차량 = 피해 맥락)·nil 이면 6b 와 같음(카운터 모양·기존 폭발·충돌 핵심 케이스 재확인).
-- 폭발 시험 기본 배치: 폭발 중심 (0, 5, 0), 군인 (3, 5, 0)·민간인 (-3, 5, 0)·군 전차 (0, 5, -12)·민간 차량 (0, 5, 12), 모두 반경(16) 안.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
	local CENTER = Vector3.new(0, 5, 0)
	local BLAST = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25, Damage = 1000 }
	local MAX_FACTIONS = 3 -- Names.Faction 의 진영 수
	local MAX_NAME = 32

	local function newWorld(services)
		local world = ServiceWorld.new({ services = services or SERVICES, projectile = true })
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.exploded = {}
		world.Projectile.Exploded:Connect(function(_, position, _, _, _, hit)
			table.insert(world.exploded, { position = position, hit = hit })
		end)
		return world
	end

	local function request(overrides)
		local req = {
			AttackerFaction = "Monster",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = CENTER + Vector3.new(0, 0, 0.02),
			Velocity = Vector3.new(0, 0, -1),
			Gravity = 0,
			Lifetime = 0.02,
			MaxRange = 900,
			Explosion = table.clone(BLAST),
		}
		for key, value in overrides or {} do
			req[key] = if value == "REMOVE" then nil else value
		end
		return req
	end

	local function person(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return {
			Model = model,
			Humanoid = humanoid,
			lost = function()
				return humanoid.MaxHealth - humanoid.Health
			end,
		}
	end

	-- 폭발 중심 둘레의 대상들. 피해를 받았는지는 lost() > 0
	local function populate(world)
		return {
			Soldier = person(world, "Soldier", "Military", Vector3.new(3, 5, 0)),
			Civilian = person(world, "Civilian", "Civilian", Vector3.new(-3, 5, 0)),
			MilTank = world.addTarget({
				Kind = "Vehicle",
				VehicleId = "Mil_Tank_T1",
				Position = Vector3.new(0, 5, -12),
			}),
			CivCar = world.addTarget({
				Kind = "Vehicle",
				VehicleId = "Civ_Vehicle_1",
				Position = Vector3.new(0, 5, 12),
			}),
		}
	end

	local function damaged(targets)
		local names = {}
		for name, target in targets do
			if target.lost() > 0 then
				table.insert(names, name)
			end
		end
		table.sort(names)
		return names
	end

	t.describe(
		"요청 검증: TargetFactions 는 nil 이거나 문자열 배열(원소 1~32자, 개수 <= 진영 수)",
		function()
			t.test("올바른 값은 받는다(nil·한 진영·빈 배열·진영 수만큼·32자)", function()
				local world = newWorld()
				for _, value in
					{
						"REMOVE",
						{ "Monster" },
						{},
						{ "Monster", "Military", "Civilian" },
						{ string.rep("가", MAX_NAME) }, -- 글자 수(UTF-8) 기준 32자
						{ string.rep("a", MAX_NAME) },
					}
				do
					local id, code = world.Projectile.spawn(request({ TargetFactions = value }))
					expect(code).toBe("Ok")
					expect(id).never.toBeNil()
				end
				expect(world.Projectile.getCounters().SpawnRejected.Invalid).toBeNil()
			end)

			t.test(
				"이상한 값은 Invalid 로 거절하고 카운터만 센다(문자열·숫자·불리언·비문자열 원소·빈 이름·긴 이름·진영 수 초과·사전·듬성듬성한 배열·중첩)",
				function()
					local world = newWorld()
					local tooMany = {}
					for index = 1, MAX_FACTIONS + 1 do
						table.insert(tooMany, "F" .. index)
					end
					local bad = {
						"Monster",
						5,
						false,
						true,
						{ 1 },
						{ true },
						{ { "Monster" } },
						{ "" },
						{ string.rep("a", MAX_NAME + 1) },
						{ string.rep("가", MAX_NAME + 1) },
						tooMany,
						{ Monster = "Monster" },
						{ [1] = "Monster", [3] = "Military" },
					}
					for _, value in bad do
						local id, code = world.Projectile.spawn(request({ TargetFactions = value }))
						expect(id).toBeNil()
						expect(code).toBe("Invalid")
					end
					local counters = world.Projectile.getCounters()
					expect(counters.SpawnRejected.Invalid).toBe(#bad)
					expect(counters.Spawned).toBe(0)
					expect(counters.Live).toBe(0)
				end
			)

			t.test(
				"넘긴 배열은 복사해 저장한다: 호출자가 나중에 고쳐도 필터가 바뀌지 않는다",
				function()
					local world = newWorld()
					local targets = populate(world)
					local list = { "Military" }
					expect(world.Projectile.spawn(request({ TargetFactions = list }))).never.toBeNil()
					list[1] = "Civilian"
					table.insert(list, "Monster")
					world.stepFrames(1, 0.05)
					expect(damaged(targets)).toEqual({ "MilTank", "Soldier" }) -- 처음 목록(Military)대로
				end
			)
		end
	)

	t.describe(
		"폭발 후보 필터: 목록에 있는 진영의 대상만 피해(CombatService.applyDamage 는 그 대상에게만)",
		function()
			-- 괴수 진영 투사체라 인간·차량은 4단계 규칙상 모두 맞을 수 있는 상황에서, 필터가 가르는 것만 본다.
			for _, case in
				{
					{
						Name = "nil(필터 없음, 6b)",
						Factions = "REMOVE",
						Hit = { "CivCar", "Civilian", "MilTank", "Soldier" },
					},
					{ Name = "{ Military }", Factions = { "Military" }, Hit = { "MilTank", "Soldier" } },
					{ Name = "{ Civilian }", Factions = { "Civilian" }, Hit = { "CivCar", "Civilian" } },
					{
						Name = "{ Military, Civilian }",
						Factions = { "Military", "Civilian" },
						Hit = { "CivCar", "Civilian", "MilTank", "Soldier" },
					},
					{ Name = "{ Monster }", Factions = { "Monster" }, Hit = {} },
					{ Name = "{} (빈 배열: 아무도 허용하지 않는다)", Factions = {}, Hit = {} },
				}
			do
				t.test(case.Name, function()
					local world = newWorld()
					local targets = populate(world)
					world.Projectile.spawn(request({ TargetFactions = case.Factions }))
					world.stepFrames(1, 0.05)
					expect(#world.exploded).toBe(1)
					expect(damaged(targets)).toEqual(case.Hit)
					expect(world.Projectile.getCounters().Targets).toBe(#case.Hit) -- 거른 대상은 후보도 아니다
				end)
			end

			t.test(
				"군대 진영 포탑 포탄({ Monster }): 괴수만 맞고 인간·차량은 후보에서 빠진다",
				function()
					local world = newWorld()
					local targets = populate(world)
					local monster = world.addTarget({
						Kind = "Monster",
						Position = Vector3.new(6, 5, 6),
						Health = 100000,
						BodySize = { 4, 4, 4 },
					})
					targets.Monster = monster
					world.Projectile.spawn(
						request({ AttackerFaction = "Military", Kind = "Explosion", TargetFactions = { "Monster" } })
					)
					world.stepFrames(1, 0.05)
					expect(damaged(targets)).toEqual({ "Monster" })
					-- 같은 군대 폭발을 필터 없이 보내면 군인·민간인·차량이 맞는다(괴수도) — 대조
					local control = newWorld()
					local others = populate(control)
					others.Monster = control.addTarget({
						Kind = "Monster",
						Position = Vector3.new(6, 5, 6),
						Health = 100000,
						BodySize = { 4, 4, 4 },
					})
					control.Projectile.spawn(request({ AttackerFaction = "Military", Kind = "Explosion" }))
					control.stepFrames(1, 0.05)
					local hit = damaged(others)
					expect(table.find(hit, "Monster")).never.toBeNil()
					expect(table.find(hit, "Soldier")).never.toBeNil()
					expect(table.find(hit, "Civilian")).never.toBeNil()
				end
			)
		end
	)

	t.describe(
		"피해자 진영 해석: 플레이어 = FactionService, 그 밖의 Humanoid = Attr.Faction, 차량 = 피해 맥락",
		function()
			local function npc(world, factionValue, position)
				local model = world.newInstance("Model", "Npc")
				local part = world.newInstance("Part", "Torso")
				part.Size = Vector3.new(2, 4, 1)
				part.CFrame = MapWorld.CFrame.new(position)
				part.Anchored = true
				part.Parent = model
				model.PrimaryPart = part
				local humanoid = world.newFakeHumanoid(500)
				humanoid.Name = "Humanoid"
				humanoid.Parent = model
				if factionValue ~= nil then
					model:SetAttribute("Faction", factionValue)
				end
				model.Parent = world.workspace
				return {
					Model = model,
					lost = function()
						return 500 - humanoid.Health
					end,
				}
			end

			t.test(
				"플레이어가 아닌 Humanoid 는 Faction Attribute(문자열)로 판정한다: Monster 면 맞고 없음·비문자열이면 안 맞는다",
				function()
					local world = newWorld()
					local targets = {
						Monster = npc(world, "Monster", Vector3.new(3, 5, 0)),
						Civilian = npc(world, "Civilian", Vector3.new(-3, 5, 0)),
						NoAttr = npc(world, nil, Vector3.new(0, 5, 3)),
						NumberAttr = npc(world, 7, Vector3.new(0, 5, -3)),
					}
					world.Projectile.spawn(
						request({ AttackerFaction = "Military", Kind = "Explosion", TargetFactions = { "Monster" } })
					)
					world.stepFrames(1, 0.05)
					expect(damaged(targets)).toEqual({ "Monster" })
				end
			)

			t.test(
				"선분 충돌에서도 같다: 진영 밖·모르는 NPC 는 통과하고 허용된 NPC 에서 터진다",
				function()
					for _, case in
						{
							{ Faction = "Monster", Explodes = true },
							{ Faction = "Civilian", Explodes = false },
							{ Faction = "REMOVE", Explodes = false },
						}
					do
						local world = newWorld()
						local front =
							npc(world, if case.Faction == "REMOVE" then nil else case.Faction, Vector3.new(40, 5, 0))
						local back = npc(world, "Monster", Vector3.new(80, 5, 0))
						world.Projectile.spawn(request({
							AttackerFaction = "Military",
							Kind = "Explosion",
							Origin = Vector3.new(10, 5, 0),
							Velocity = Vector3.new(200, 0, 0),
							Lifetime = 3,
							TargetFactions = { "Monster" },
						}))
						world.stepFrames(40, 0.05)
						expect(#world.exploded).toBe(1)
						local hitModel = world.exploded[1].hit.Parent
						expect(hitModel).toBe(if case.Explodes then front.Model else back.Model)
						expect(world.Projectile.getCounters().PassThrough).toBe(if case.Explodes then 0 else 1)
					end
				end
			)
		end
	)

	t.describe("선분 충돌: 필터 밖 대상은 데미지 불가로 보고 통과", function()
		local function shotAlongX(world, factions)
			return world.Projectile.spawn(request({
				AttackerFaction = "Military",
				Kind = "Explosion",
				Origin = Vector3.new(10, 5, 0),
				Velocity = Vector3.new(200, 0, 0),
				Lifetime = 3,
				TargetFactions = factions,
			}))
		end

		t.test(
			"허용된 진영({ Civilian })의 첫 대상에서 터지고, 허용되지 않은({ Monster }) 대상은 통과한다",
			function()
				for _, case in { { { "Civilian" }, true }, { { "Monster" }, false } } do
					local world = newWorld()
					local civilian = person(world, "Civilian", "Civilian", Vector3.new(40, 5, 0))
					local monster = world.addTarget({
						Kind = "Monster",
						Position = Vector3.new(90, 5, 0),
						Health = 100000,
						BodySize = { 4, 4, 4 },
					})
					shotAlongX(world, case[1])
					world.stepFrames(60, 0.05)
					expect(#world.exploded).toBe(1)
					local ownerModel = if case[2] then civilian.Model else monster.Model
					expect(world.exploded[1].hit:IsDescendantOf(ownerModel)).toBe(true)
					expect(world.Projectile.getCounters().PassThrough).toBe(if case[2] then 0 else 1)
				end
			end
		)

		t.test("차량(피해 맥락의 Faction)도 같은 규칙: 필터 밖 차량은 통과", function()
			local world = newWorld()
			local tank =
				world.addTarget({ Kind = "Vehicle", VehicleId = "Mil_Tank_T1", Position = Vector3.new(40, 5, 0) })
			local monster = world.addTarget({
				Kind = "Monster",
				Position = Vector3.new(120, 5, 0),
				Health = 100000,
				BodySize = { 4, 4, 4 },
			})
			shotAlongX(world, { "Monster" })
			world.stepFrames(60, 0.05)
			expect(world.exploded[1].hit:IsDescendantOf(monster.Model)).toBe(true)
			expect(tank.lost()).toBe(0)
			expect(world.Projectile.getCounters().PassThrough).toBe(1)
		end)
	end)

	t.describe("TargetFactions 가 없으면 6b 와 똑같다", function()
		t.test("getCounters 모양 불변(8개 키), 폭발·충돌 핵심 케이스 그대로", function()
			local world = newWorld()
			local keys = {}
			for key in world.Projectile.getCounters() do
				table.insert(keys, key)
			end
			table.sort(keys)
			expect(keys).toEqual({
				"Dropped",
				"Exploded",
				"ExplodedBy",
				"Live",
				"PassThrough",
				"SpawnRejected",
				"Spawned",
				"Targets",
			})
			-- 폭발 감쇠: 거리 3(전량)·거리 12(선형 감쇠)·반경 밖 없음
			local near = world.addTarget({ Kind = "Dummy", Position = Vector3.new(4, 5, 0), Health = 100000 })
			local middle = world.addTarget({ Kind = "Dummy", Position = Vector3.new(13, 5, 0), Health = 100000 })
			world.Projectile.spawn(request({ AttackerFaction = "Military" }))
			world.stepFrames(1, 0.05)
			expect(near.lost()).toBeNear(1000, 1e-6)
			expect(middle.lost()).toBeNear(1000 * (1 + (0.25 - 1) * (12 - 5) / (16 - 5)), 1e-6)
			expect(world.Projectile.getCounters().Targets).toBe(2)
			-- 충돌: 같은 진영 인간은 맞는다(사양: 인간끼리 공격 가능) — 첫 인간에서 터진다
			local human = person(world, "Human", "Military", Vector3.new(60, 5, 0))
			world.exploded = {}
			world.Projectile.spawn(request({
				AttackerFaction = "Military",
				Origin = Vector3.new(30, 5, 0),
				Velocity = Vector3.new(200, 0, 0),
				Lifetime = 3,
			}))
			world.stepFrames(40, 0.05)
			expect(world.exploded[1].hit:IsDescendantOf(human.Model)).toBe(true)
		end)
	end)

	t.describe("CombatService 가 없는 시험 세계: 필터는 그 조기 반환보다 먼저 본다", function()
		local NO_COMBAT = { "FactionService", "RelationService", "ProjectileService" }

		t.test(
			"필터 밖 사람은 둘 다 통과하고(수명이 다해 터진다), 필터가 없으면 첫 사람에서 터진다",
			function()
				for _, case in { { { "Monster" }, false }, { "REMOVE", true } } do
					local world = newWorld(NO_COMBAT)
					local front = person(world, "Front", "Civilian", Vector3.new(40, 5, 0))
					person(world, "Back", "Military", Vector3.new(80, 5, 0))
					world.Projectile.spawn(request({
						AttackerFaction = "Military",
						Kind = "Explosion",
						Origin = Vector3.new(10, 5, 0),
						Velocity = Vector3.new(200, 0, 0),
						Lifetime = 3,
						TargetFactions = case[1],
					}))
					world.stepFrames(80, 0.05)
					expect(#world.exploded).toBe(1)
					if case[2] then
						expect(world.exploded[1].hit:IsDescendantOf(front.Model)).toBe(true)
						expect(world.Projectile.getCounters().PassThrough).toBe(0)
					else
						expect(world.exploded[1].hit).toBeNil() -- 둘 다 통과해 수명이 다해 터진다
						expect(world.Projectile.getCounters().PassThrough).toBe(2)
					end
				end
			end
		)
	end)
end
