--!nonstrict
-- MonsterService 근접 공격 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.6(근접 공격 검증 순서·대상·applyDamage·Attacked), 결정 D-112·D-113.
-- 사양: "근접 공격을 하고, 지나가는 건물을 파괴한다."(건물 파괴는 9단계 — 5a 는 훅만) → 서버가 접속·진영·생존·스폰 보류·방향·쿨다운을 검증하고,
--   괴수 루트에서 조준 방향(수평 투영) 부채꼴 안의 대상(플레이어는 피아 판정 통과·플레이어가 아닌 것은 더미만)에게 applyDamage(Melee)를 부르며, 건물에는 아무것도 하지 않는다.
-- 실제 MonsterService·MonsterBody·CombatService·RelationService·FactionService 소스를 ServiceWorld 의 가짜 세계(가짜 공간 질의 GetPartBoundsInRadius)에서 돌린다(D-020).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FAKES = { "SpawnService", "ShopService", "MapService", "PointsService" }
	local MONSTER_AT = Vector3.new(0, 30, 0)
	local FORWARD = Vector3.new(0, 0, -1)

	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = { fakes = FAKES, spawnPoints = "default", diedMode = opts.diedMode },
			config = opts.config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.Combat = world.Services.CombatService
		world.spawnFake = world.fakes.SpawnService
		return world
	end

	local function spawnMonster(world, monsterId, name, position)
		local player = world.addPlayer(name or "M")
		expect(world.select(player, "Monster")).toBe(true)
		world.fakes.ShopService.setUnlocked(player, monsterId or "Bio_Land_T1")
		expect(world.Monster.setSelection(player, monsterId or "Bio_Land_T1")).toBe(true)
		local fake = world.spawnFake
		fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		model.Name = player.Name
		model:PivotTo(CFrame.new(position or MONSTER_AT))
		model.Parent = world.workspace
		player.Character = model
		model:SetAttribute("Faction", "Monster")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		humanoid.Died:Connect(function()
			fake.died(player, model, "Monster")
		end)
		fake.spawned(player, model, "Monster")
		world.flush()
		return player, model, humanoid
	end

	-- 인간 플레이어(진영 faction) 캐릭터를 (x, y, z) 에 둔다. 돌려주는 값: 플레이어, 모델, Humanoid
	local function human(world, name, faction, x, z, y)
		local player = world.addPlayer(name)
		local model, humanoid = world.spawnCharacter(player, faction, { position = Vector3.new(x, y or 30, z) })
		return player, model, humanoid
	end

	local function attack(world, player, direction, ...)
		world.fireEvent(player, "Monster.Attack", direction or FORWARD, ...)
	end

	local function rejected(world, reason)
		return world.Monster.getCounters().Rejected[reason] or 0
	end

	local function cooldownOf(world, player)
		return world.Monster.getStats(player).AttackCooldown
	end

	-- 괴수 하나와 앞에 선 군인 하나(괴수 → 군인 거리 distance)
	local function duel(opts)
		opts = opts or {}
		local world = newWorld(opts)
		local monster, model, humanoid = spawnMonster(world, opts.monsterId)
		local target, targetModel, targetHumanoid = human(world, "T", "Military", 0, -(opts.distance or 20))
		return world, monster, model, humanoid, target, targetModel, targetHumanoid
	end

	local function enemyDamage(world, victimFaction, stats)
		return stats.AttackDamage * world.Config.Combat.VersusMultiplier.Monster[victimFaction]
	end

	t.describe("검증 순서와 거절 카운터(조용히 무시)", function()
		t.test("괴수 몸이 없으면(인간·미스폰) NoBody 로 거절한다", function()
			local world = newWorld()
			local soldier = human(world, "S", "Military", 0, 0)
			attack(world, soldier)
			local waiting = world.addPlayer("W")
			world.select(waiting, "Monster")
			attack(world, waiting)
			expect(rejected(world, "NoBody")).toBe(2)
			expect(world.Monster.getCounters().Attacks).toBe(0)
			expect(#world.partBoundsCalls).toBe(0)
		end)

		t.test("체력 0(Died 전)·스폰 단계가 Alive 가 아니면 NotAlive 로 거절한다", function()
			local world = newWorld({ diedMode = "manual" })
			local player, _, humanoid = spawnMonster(world)
			world.spawnFake.setPhase(player, "Dead")
			attack(world, player)
			expect(rejected(world, "NotAlive")).toBe(1)
			world.spawnFake.setPhase(player, "Alive")
			humanoid.Health = 0 -- manual 모드: Died 를 아직 발화하지 않아 몸 상태가 남아 있다
			attack(world, player)
			expect(rejected(world, "NotAlive")).toBe(2)
			expect(world.Monster.getCounters().Attacks).toBe(0)
		end)

		t.test("스폰 보류(맵 생성 중)에는 SpawnHeld 로 거절하고, 풀리면 받아들인다", function()
			local world = newWorld()
			local player = spawnMonster(world)
			world.spawnFake.holdSpawns("Map")
			attack(world, player)
			expect(rejected(world, "SpawnHeld")).toBe(1)
			world.spawnFake.releaseSpawns("Map")
			attack(world, player)
			expect(world.Monster.getCounters().Attacks).toBe(1)
		end)

		t.test(
			"방향: 길이가 1 ± 허용 오차 밖이거나 0 이면 BadDirection. 경계(허용 오차 이내)는 받는다",
			function()
				local world = newWorld()
				local player = spawnMonster(world)
				local tolerance = world.Config.Monster.Melee.DirectionLengthTolerance
				for _, bad in
					{
						Vector3.new(0, 0, -2),
						Vector3.new(0, 0, -0.5),
						Vector3.zero,
						Vector3.new(0, 0, -(1 + tolerance * 1.2)),
					}
				do
					attack(world, player, bad)
				end
				expect(rejected(world, "BadDirection")).toBe(4)
				expect(world.Monster.getCounters().Attacks).toBe(0)
				attack(world, player, Vector3.new(0, 0, -(1 + tolerance * 0.8))) -- 허용 이내
				expect(world.Monster.getCounters().Attacks).toBe(1)
			end
		)

		t.test(
			"Vector3 가 아니거나 유한하지 않은 인자는 Net 검증에서 버려진다(카운터·공격 없음)",
			function()
				local world = newWorld()
				local player = spawnMonster(world)
				attack(world, player, "앞으로")
				world.fireEvent(player, "Monster.Attack") -- 인자 없음
				world.fireEvent(player, "Monster.Attack", Vector3.new(0 / 0, 0, -1))
				world.fireEvent(player, "Monster.Attack", Vector3.new(0, math.huge, 0))
				expect(world.Monster.getCounters().Attacks).toBe(0)
				expect(world.Monster.getCounters().Rejected).toEqual({})
			end
		)

		t.test(
			"쿨다운: 서버가 가진 현재 AttackCooldown 만 쓴다(클라이언트가 보낸 값은 무시). 허용 오차 안쪽은 받는다",
			function()
				local world = newWorld()
				local player = spawnMonster(world)
				local cooldown = cooldownOf(world, player)
				local tolerance = world.Config.Monster.Melee.CooldownTolerance
				attack(world, player, FORWARD, 0.0001, 0) -- 여분의 인자(클라이언트의 쿨다운 주장)는 무시
				attack(world, player, FORWARD, 0.0001, 0)
				expect(world.Monster.getCounters().Attacks).toBe(1)
				expect(rejected(world, "TooSoon")).toBe(1)
				world.advance(cooldown * (1 - tolerance) - 0.02) -- 허용 오차 바깥
				attack(world, player)
				expect(rejected(world, "TooSoon")).toBe(2)
				world.advance(0.04) -- 허용 오차 안쪽(쿨다운 × (1 - 허용) 이상)
				attack(world, player)
				expect(world.Monster.getCounters().Attacks).toBe(2)
			end
		)

		t.test(
			"방향 검사가 쿨다운보다 먼저다: 잘못된 방향은 쿨다운을 쓰지 않는다",
			function()
				local world = newWorld()
				local player = spawnMonster(world)
				attack(world, player, Vector3.new(0, 0, -3)) -- BadDirection (쿨다운 시작 안 함)
				attack(world, player) -- 곧바로 정상 공격이 받아들여진다
				attack(world, player, Vector3.new(0, 0, -3)) -- 쿨다운 중이지만 방향이 먼저 걸린다
				expect(world.Monster.getCounters().Attacks).toBe(1)
				expect(rejected(world, "BadDirection")).toBe(2)
				expect(rejected(world, "TooSoon")).toBe(0)
			end
		)

		t.test("거절된 공격은 공간 질의를 하지 않고 MonsterAttackSeq·Attacked 도 없다", function()
			local world = newWorld()
			local player, model = spawnMonster(world)
			local fired = 0
			world.Monster.Attacked:Connect(function()
				fired += 1
			end)
			attack(world, player)
			expect(#world.partBoundsCalls).toBe(1)
			expect(model:GetAttribute("MonsterAttackSeq")).toBe(1)
			attack(world, player) -- TooSoon
			attack(world, player, Vector3.new(0, 0, -3)) -- BadDirection
			expect(#world.partBoundsCalls).toBe(1)
			expect(model:GetAttribute("MonsterAttackSeq")).toBe(1)
			expect(fired).toBe(1)
		end)

		t.test("Net 호출 제한: 한도를 넘은 호출은 서비스까지 오지 않는다", function()
			local world = newWorld()
			local player = spawnMonster(world)
			local burst = world.Config.Net.RateLimitOverrides["Monster.Attack"].Burst
			for _ = 1, burst + 3 do
				attack(world, player)
			end
			expect(world.Monster.getCounters().Attacks).toBe(1)
			expect(rejected(world, "TooSoon")).toBe(burst - 1) -- 제한이 막은 3개는 TooSoon 으로도 세지 않는다
		end)

		t.test("Init 을 다시 불러도 한 번의 공격은 한 번만 처리된다", function()
			local world = newWorld()
			local player = spawnMonster(world)
			world.Monster.Init(world.ctx)
			attack(world, player)
			expect(world.Monster.getCounters().Attacks).toBe(1)
		end)
	end)

	t.describe("대상 선택(부채꼴·거리·높이·피아)", function()
		local function hitHealth(world, model)
			return world.humanoidOf(model).Health
		end

		t.test("사거리 + 대상 반경까지 맞고 그 밖은 안 맞는다(경계 포함)", function()
			local world, monster = duel({ distance = 20 })
			local melee = world.Config.Monster.Melee
			local range = world.Monster.getStats(monster).AttackRange
			local edge = range + melee.TargetRadius
			local _, inModel = human(world, "In", "Civilian", 0, -edge)
			local _, outModel = human(world, "Out", "Civilian", 0, -(edge + 0.5))
			attack(world, monster)
			expect(hitHealth(world, inModel)).toBeLessThan(100)
			expect(hitHealth(world, outModel)).toBe(100)
		end)

		t.test(
			"부채꼴 반각 안은 맞고 밖은 안 맞는다. 뒤쪽은 안 맞지만 겹칠 만큼 가까우면(대상 반경 이내) 맞는다",
			function()
				local world, monster = duel({ distance = 25 })
				local half = world.Config.Monster.Melee.AngleDegrees / 2
				local function at(name, degrees, distance)
					local radians = math.rad(degrees)
					local _, model =
						human(world, name, "Civilian", distance * math.sin(radians), -distance * math.cos(radians))
					return model
				end
				local inside = at("Inside", half - 2, 20)
				local outside = at("Outside", half + 2, 20)
				local behind = at("Behind", 180, 10)
				local overlap = Vector3.new(0, 30, 1) -- 뒤쪽이지만 수평 거리 1 ≤ 반경
				local _, overlapModel = human(world, "Overlap", "Civilian", overlap.X, overlap.Z)
				attack(world, monster)
				expect(hitHealth(world, inside)).toBeLessThan(100)
				expect(hitHealth(world, outside)).toBe(100)
				expect(hitHealth(world, behind)).toBe(100)
				expect(hitHealth(world, overlapModel)).toBeLessThan(100)
			end
		)

		t.test("수직 도달(VerticalReach): 안쪽은 맞고 바깥은 안 맞는다", function()
			local world, monster = duel({ distance = 20 })
			local reach = world.Config.Monster.Melee.VerticalReach
			local _, near = human(world, "Near", "Civilian", 5, -15, 30 + reach - 1)
			local _, far = human(world, "Far", "Civilian", -5, -15, 30 + reach + 1)
			attack(world, monster)
			expect(hitHealth(world, near)).toBeLessThan(100)
			expect(hitHealth(world, far)).toBe(100)
		end)

		t.test(
			"거의 수직으로 조준하면 캐릭터가 바라보는 방향으로 대신한다(수평 투영)",
			function()
				local world, monster, _, _, _, targetModel = duel({ distance = 20 })
				local flat
				world.Monster.Attacked:Connect(function(_, _, direction)
					flat = direction
				end)
				attack(world, monster, Vector3.new(0, 1, 0))
				expect(flat).never.toBeNil()
				expect(flat.X).toBeNear(0, 1e-9)
				expect(flat.Z).toBeNear(-1, 1e-9) -- 루트가 바라보는 -Z
				expect(hitHealth(world, targetModel)).toBeLessThan(100)
			end
		)

		t.test(
			"피아: 군인·민간인은 맞고 괴수·진영 없는 플레이어는 안 맞는다. 같은 클랜이어도 막지 않는다",
			function()
				local world, monster = duel({ distance = 20 })
				world.Services.RelationService.setClanResolver(function()
					return true -- 모두 같은 클랜: 괴수 → 인간은 ClanProtected 가 아니라 그래도 맞는다
				end)
				local _, civilian = human(world, "Civ", "Civilian", 5, -10)
				local _, _, otherHumanoid = spawnMonster(world, "Bio_Sea_T1", "M2", Vector3.new(-5, 30, -10))
				local neutral = world.addPlayer("Neutral") -- 진영 미선택
				local neutralModel = world.addCharacter(neutral, { position = Vector3.new(0, 30, -12) })
				attack(world, monster)
				expect(hitHealth(world, civilian)).toBeLessThan(100)
				expect(otherHumanoid.Health).toBe(otherHumanoid.MaxHealth) -- 괴수 ↔ 괴수는 불가
				expect(hitHealth(world, neutralModel)).toBe(100)
			end
		)

		t.test("더미(Tag.CombatDummy)는 맞고, 태그 없는 일반 Humanoid 모델은 건너뛴다", function()
			local world, monster = duel({ distance = 20 })
			local dummy = world.addDummy(Vector3.new(4, 30, -12), 500)
			local plain = world.addDummy(Vector3.new(-4, 30, -12), 500)
			world.CollectionService:RemoveTag(plain, "CombatDummy")
			attack(world, monster)
			expect(hitHealth(world, dummy)).toBeLessThan(500)
			expect(hitHealth(world, plain)).toBe(500)
		end)

		t.test("죽은 대상은 후보에서 뺀다(피해도 Hits 도 없다)", function()
			local world, monster, _, _, _, _, targetHumanoid = duel({ distance = 20 })
			local hits
			world.Monster.Attacked:Connect(function(_, _, _, _, info)
				hits = info.Hits
			end)
			targetHumanoid.Health = 0
			world.flush()
			attack(world, monster)
			expect(#hits).toBe(0)
			expect(#world.humanoidCalls).toBe(0)
		end)

		t.test(
			"CleaveCap: 가까운 순으로 상한까지만 맞는다(입력 순서와 무관한 결정적 순서)",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local cap = world.Config.Monster.Melee.CleaveCap
				local dummies = {}
				for index = 1, cap + 2 do
					-- 일부러 먼 것부터 만든다(생성 순서 ≠ 거리 순서)
					local distance = 4 + (cap + 2 - index) * 3
					dummies[index] = { world.addDummy(Vector3.new(0, 30, -distance), 500), distance }
				end
				local hits
				world.Monster.Attacked:Connect(function(_, _, _, _, info)
					hits = info.Hits
				end)
				attack(world, monster)
				expect(#hits).toBe(cap)
				table.sort(dummies, function(a, b)
					return a[2] < b[2]
				end)
				for index = 1, cap do
					expect(hits[index] == dummies[index][1]).toBe(true) -- 가까운 순
					expect(hitHealth(world, dummies[index][1])).toBeLessThan(500)
				end
				for index = cap + 1, cap + 2 do
					expect(hitHealth(world, dummies[index][1])).toBe(500)
				end
			end
		)

		t.test("때릴 수 없는 후보(피아 불가)는 CleaveCap 자리를 차지하지 않는다", function()
			local world = newWorld()
			local monster = spawnMonster(world)
			local cap = world.Config.Monster.Melee.CleaveCap
			for index = 1, cap do
				local neutral = world.addPlayer("N" .. index) -- 진영 없음: 맞을 수 없다
				world.addCharacter(neutral, { position = Vector3.new(0, 30, -3 - index) })
			end
			local dummy = world.addDummy(Vector3.new(0, 30, -25), 500)
			attack(world, monster)
			expect(hitHealth(world, dummy)).toBeLessThan(500)
		end)

		t.test(
			"한 대상은 파트가 여러 개 질의돼도 한 번만 맞는다. 질의는 공격당 한 번(원점 = 루트, 반경 = 질의 반경, 내 캐릭터 제외)",
			function()
				local world, monster, model = duel({ distance = 20 })
				attack(world, monster)
				expect(#world.humanoidCalls).toBe(1) -- 파트가 여러 개여도 TakeDamage 는 한 번
				expect(#world.partBoundsCalls).toBe(1)
				local call = world.partBoundsCalls[1]
				local melee = world.Config.Monster.Melee
				local range = world.Monster.getStats(monster).AttackRange
				local reach = range + melee.TargetRadius
				expect(call.Radius).toBeNear(math.sqrt(reach * reach + melee.VerticalReach * melee.VerticalReach), 1e-9)
				expect(call.Position.X).toBe(MONSTER_AT.X)
				expect(call.Position.Y).toBe(MONSTER_AT.Y)
				expect(call.FilterType.Name).toBe("Exclude")
				expect(table.find(call.Filter, model)).never.toBeNil()
			end
		)
	end)

	t.describe("applyDamage 인자·Attacked·MonsterAttackSeq·킬", function()
		t.test(
			"Amount = 서버 능력치의 AttackDamage(Kind = Melee, Source = 괴수 ID, 공격자 = 괴수 플레이어, HitPos = 대상 루트)",
			function()
				local world = newWorld()
				local monster = spawnMonster(world, "Bio_Air_T1") -- 항공형은 공격력 배율이 달라서 상수 90 이 아니다
				local _, targetModel, targetHumanoid = human(world, "T", "Military", 0, -20)
				local seen
				world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
					seen = {
						attacker = attacker,
						victim = victim,
						amount = amount,
						effective = effective,
						kind = kind,
						info = info,
					}
				end)
				local stats = world.Monster.getStats(monster)
				attack(world, monster)
				expect(seen).never.toBeNil()
				expect(seen.attacker == monster).toBe(true)
				expect(seen.kind).toBe("Melee")
				expect(seen.info.Source).toBe("Bio_Air_T1")
				expect(seen.amount).toBeNear(enemyDamage(world, "Military", stats), 1e-9)
				expect(100 - targetHumanoid.Health).toBeNear(seen.effective, 1e-9)
				expect(seen.info.HitPos.Z).toBe(targetModel.PrimaryPart.Position.Z)
				expect(stats.AttackDamage).never.toBe(world.load("Shared/Config/Monster").Family.Bio.AttackDamage) -- 항공 배율이 적용됐다
			end
		)

		t.test(
			"Attacked: 원점·수평 단위 방향·최종 사거리·정보(괴수 ID·각도·수직 도달·Hits)를 담고, 대상이 없어도 발화한다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local args
				world.Monster.Attacked:Connect(function(...)
					args = table.pack(...)
				end)
				attack(world, monster, Vector3.new(0.6, 0.5, -0.8) / Vector3.new(0.6, 0.5, -0.8).Magnitude) -- 위쪽으로 기울어진 조준
				expect(args).never.toBeNil()
				expect(args[1] == monster).toBe(true)
				expect(args[2].X).toBe(MONSTER_AT.X) -- 원점 = 서버가 아는 괴수 루트
				expect(args[2].Y).toBe(MONSTER_AT.Y)
				local direction = args[3]
				expect(direction.Y).toBe(0)
				expect(direction.Magnitude).toBeNear(1, 1e-9)
				expect(direction.X / direction.Z).toBeNear(0.6 / -0.8, 1e-9) -- 수평 성분 방향은 그대로
				expect(args[4]).toBe(world.Monster.getStats(monster).AttackRange)
				local info = args[5]
				expect(info.MonsterId).toBe("Bio_Land_T1")
				expect(info.AngleDegrees).toBe(world.Config.Monster.Melee.AngleDegrees)
				expect(info.VerticalReach).toBe(world.Config.Monster.Melee.VerticalReach)
				expect(info.Hits).toEqual({})
			end
		)

		t.test(
			"MonsterAttackSeq 는 받아들인 공격마다 1 씩 오르고 Attacks 카운터와 같이 센다",
			function()
				local world = newWorld()
				local monster, model = spawnMonster(world)
				expect(model:GetAttribute("MonsterAttackSeq")).toBe(0)
				for expected = 1, 3 do
					attack(world, monster)
					expect(model:GetAttribute("MonsterAttackSeq")).toBe(expected)
					world.advance(cooldownOf(world, monster) + 0.1)
				end
				expect(world.Monster.getCounters().Attacks).toBe(3)
				local copy = world.Monster.getCounters()
				copy.Attacks = 99
				copy.Rejected.X = 1
				expect(world.Monster.getCounters().Attacks).toBe(3) -- 복사본
				expect(world.Monster.getCounters().Rejected.X).toBeNil()
			end
		)

		t.test(
			"괴수가 인간을 죽이면 킬 크레딧·포인트(awardKill)가 4단계 경로로 간다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local victim, _, victimHumanoid = human(world, "V", "Civilian", 0, -15)
				victimHumanoid.Health = 50
				local killed = {}
				world.Combat.Killed:Connect(function(killer, who, kind)
					table.insert(killed, { killer = killer, victim = who, kind = kind })
				end)
				attack(world, monster)
				expect(victimHumanoid.Health).toBe(0)
				expect(#killed).toBe(1)
				expect(killed[1].killer == monster).toBe(true)
				expect(killed[1].victim == victim).toBe(true)
				expect(killed[1].kind).toBe("Melee")
				local kills = world.fakes.PointsService.kills
				expect(#kills).toBe(1)
				expect(kills[1].Player == monster).toBe(true)
				expect(kills[1].Victim == victim).toBe(true)
			end
		)

		t.test(
			"건물에는 아무것도 하지 않는다(5a): 부채꼴 안의 건물 파트가 그대로이고 속성도 안 바뀐다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local wall =
					world.addPart(Vector3.new(0, 30, -15), Vector3.new(20, 20, 2), "Building", { building = "B-001" })
				local attrs = #world.attrLog(wall)
				local hits
				world.Monster.Attacked:Connect(function(_, _, _, _, info)
					hits = info.Hits
				end)
				attack(world, monster)
				expect(world.isDestroyed(wall)).toBe(false)
				expect(wall.Parent == world.workspace).toBe(true)
				expect(#world.attrLog(wall)).toBe(attrs)
				expect(wall.Anchored).toBe(true)
				expect(#hits).toBe(0) -- 건물은 Humanoid 가 없는 세계 파트라 후보가 아니다
				expect(#world.humanoidCalls).toBe(0)
			end
		)
	end)
end
