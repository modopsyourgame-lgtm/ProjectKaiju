--!nonstrict
-- MonsterService 선택 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.6(선택·선택 창 게이트)·§6(리모트), 결정 D-107·D-108.
-- 사양: "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매한다." → 선택은 괴수 진영·알려진 ID·해금(서버 ShopService.isUnlocked)을 서버가 검증하고,
--   살아 있는 몸은 건드리지 않고 다음 스폰부터 적용하며, 괴수 진영에 들어오면 선택 창(PickSeconds) 동안 스폰을 붙잡는다.
-- 실제 MonsterService·FactionService·RelationService·CombatService 소스를 ServiceWorld 의 가짜 세계(가짜 SpawnService·ShopService·MapService·PointsService)에서 돌린다(D-020).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FAKES = { "SpawnService", "ShopService", "MapService", "PointsService" }
	local STATE_REMOTE = "Monster.State"

	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = { fakes = FAKES, spawnPoints = "default", diedMode = opts.diedMode },
			config = opts.config,
		})
		if opts.beforeInit ~= nil then
			opts.beforeInit(world)
		end
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.spawnFake = world.fakes.SpawnService
		return world
	end

	local function newMonsterPlayer(world, name)
		local player = world.addPlayer(name)
		expect(world.select(player, "Monster")).toBe(true)
		return player
	end

	local function chooseMonster(world, player, monsterId)
		return world.invoke(player, "Monster.Select", monsterId)
	end

	-- 진짜 공급자(스폰 위치 → 캐릭터)로 괴수 몸을 만들어 가짜 SpawnService 에 스폰됐다고 알린다
	local function spawnReal(world, player)
		local fake = world.spawnFake
		local cframe = fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		expect(model).never.toBeNil()
		model.Name = player.Name
		model:PivotTo(cframe)
		model.Parent = world.workspace
		player.Character = model
		model:SetAttribute("Faction", "Monster")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		humanoid.Died:Connect(function()
			fake.died(player, model, "Monster")
		end)
		fake.spawned(player, model, "Monster")
		world.flush()
		return model, humanoid
	end

	local function states(world, player)
		local list = {}
		for _, record in world.firedTo(player, STATE_REMOTE) do
			table.insert(list, record.args[1])
		end
		return list
	end

	local function step(world, seconds)
		world.advance(seconds)
		world.heartbeat(seconds)
	end

	local function pickSeconds(world)
		return world.Config.Monster.Select.PickSeconds
	end

	t.describe("기본 선택과 조회", function()
		t.test("접속하면 기본 선택은 카탈로그의 첫 기본 해금 괴수다(서버 메모리)", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			local expected = world
				.load("Shared/Logic/MonsterSelectState")
				.defaultMonster(world.load("Shared/UnlockCatalog"), "Monster")
			expect(expected).never.toBeNil()
			expect(world.Monster.getSelection(player)).toBe(expected)
		end)

		t.test(
			"접속 중이 아닌 플레이어의 선택은 nil. 재접속하면 기본으로 돌아간다(저장하지 않는다)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				expect(chooseMonster(world, player, "Bio_Sea_T1")).toBe(true)
				expect(world.Monster.getSelection(player)).toBe("Bio_Sea_T1")
				world.removePlayer(player)
				expect(world.Monster.getSelection(player)).toBeNil()
				local again = world.addPlayer("A", player.UserId)
				expect(world.Monster.getSelection(again)).toBe("Bio_Land_T1")
			end
		)

		t.test(
			"선택은 괴수 진영이 아니어도 서버가 기억한다(선택 바꾸기는 괴수 진영일 때만)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				chooseMonster(world, player, "Bio_Air_T1")
				expect(world.select(player, "Military")).toBe(true)
				expect(world.Monster.getSelection(player)).toBe("Bio_Air_T1")
				expect(chooseMonster(world, player, "Bio_Sea_T1")).toBe(false) -- 괴수 진영이 아니다
				expect(world.Monster.getSelection(player)).toBe("Bio_Air_T1")
			end
		)
	end)

	t.describe("Monster.Select 검증(진영·ID·해금·Same)", function()
		-- { 이름, 진영(nil = 진영 미선택), 인자, 기대 ok, 기대 코드 }
		local CASES = {
			{ "문자열이 아니면 Invalid", "Monster", 5, false, "Invalid" },
			{ "nil 이면 Invalid", "Monster", nil, false, "Invalid" },
			{ "빈 문자열이면 Invalid", "Monster", "", false, "Invalid" },
			{ "ID 최대 길이(40)를 넘으면 Invalid", "Monster", string.rep("x", 41), false, "Invalid" },
			{ "Invalid 가 진영 검사보다 먼저다", "Military", 5, false, "Invalid" },
			{ "군대 진영이면 WrongFaction", "Military", "Bio_Land_T1", false, "WrongFaction" },
			{ "민간인 진영이면 WrongFaction", "Civilian", "Bio_Sea_T1", false, "WrongFaction" },
			{ "진영 미선택이면 WrongFaction", nil, "Bio_Land_T1", false, "WrongFaction" },
			{ "WrongFaction 이 NotFound 보다 먼저다", "Military", "NoSuchMonster", false, "WrongFaction" },
			{ "카탈로그에 없으면 NotFound", "Monster", "NoSuchMonster", false, "NotFound" },
			{ "괴수가 아닌 상품(무기)이면 NotFound", "Monster", "Wpn_Rifle_T1", false, "NotFound" },
			{
				"해금하지 않은 비생물형 육지는 NotUnlocked",
				"Monster",
				"NonBio_Land_T1",
				false,
				"NotUnlocked",
			},
			{
				"해금하지 않은 비생물형 바다는 NotUnlocked",
				"Monster",
				"NonBio_Sea_T1",
				false,
				"NotUnlocked",
			},
			{ "이미 선택한 괴수는 Same(성공)", "Monster", "Bio_Land_T1", true, "Same" },
			{ "기본 해금 생물형 바다는 Ok", "Monster", "Bio_Sea_T1", true, "Ok" },
			{ "기본 해금 생물형 항공은 Ok", "Monster", "Bio_Air_T1", true, "Ok" },
		}
		for _, case in CASES do
			t.test(case[1], function()
				local world = newWorld()
				local player = world.addPlayer("A")
				if case[2] ~= nil then
					expect(world.select(player, case[2])).toBe(true)
				end
				local ok, code = chooseMonster(world, player, case[3])
				expect(ok).toBe(case[4])
				expect(code).toBe(case[5])
				-- 성공한 Ok 만 선택이 바뀐다
				local expected = if case[5] == "Ok" then case[3] else "Bio_Land_T1"
				expect(world.Monster.getSelection(player)).toBe(expected)
			end)
		end

		t.test(
			"구매(해금)한 비생물형은 선택할 수 있다. 해금 여부는 서버 ShopService 가 정한다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				expect(chooseMonster(world, player, "NonBio_Land_T1")).toBe(false)
				world.fakes.ShopService.setUnlocked(player, "NonBio_Land_T1")
				local ok, code = chooseMonster(world, player, "NonBio_Land_T1")
				expect(ok).toBe(true)
				expect(code).toBe("Ok")
				expect(world.Monster.getSelection(player)).toBe("NonBio_Land_T1")
			end
		)

		t.test("Selected 시그널은 Ok 일 때만 한 번(Same·실패는 발화하지 않는다)", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			local seen = {}
			world.Monster.Selected:Connect(function(who, id)
				table.insert(seen, { who, id })
			end)
			chooseMonster(world, player, "Bio_Land_T1") -- Same
			chooseMonster(world, player, "NonBio_Land_T1") -- NotUnlocked
			chooseMonster(world, player, 7) -- Invalid
			expect(#seen).toBe(0)
			chooseMonster(world, player, "Bio_Sea_T1")
			expect(#seen).toBe(1)
			expect(seen[1][1] == player).toBe(true)
			expect(seen[1][2]).toBe("Bio_Sea_T1")
		end)

		t.test("setSelection(서버 코드용)도 같은 판정을 쓴다", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			local ok, code = world.Monster.setSelection(player, "Bio_Sea_T1")
			expect(ok).toBe(false)
			expect(code).toBe("WrongFaction")
			world.select(player, "Monster")
			ok, code = world.Monster.setSelection(player, "Bio_Sea_T1")
			expect(ok).toBe(true)
			expect(code).toBe("Ok")
			expect(chooseMonster(world, player, "Bio_Sea_T1")).toBe(true) -- 리모트 쪽에서도 Same
			ok, code = world.Monster.setSelection(player, 3)
			expect(code).toBe("Invalid")
			ok, code = world.Monster.setSelection(world.newInstance("Player", "Ghost"), "Bio_Sea_T1")
			expect(ok).toBe(false) -- 접속하지 않은 플레이어
			expect(code).toBe("Invalid")
		end)

		t.test("Monster.Select 는 호출 제한(Config.Net)을 받는다: 한도를 넘으면 nil", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			local burst = world.Config.Net.RateLimitOverrides["Monster.Select"].Burst
			for _ = 1, burst do
				expect(chooseMonster(world, player, "Bio_Land_T1")).toBe(true)
			end
			expect(chooseMonster(world, player, "Bio_Land_T1")).toBeNil()
		end)
	end)

	t.describe("다음 스폰부터 적용(D-107)", function()
		t.test("살아 있는 몸은 건드리지 않고 다음 스폰의 몸이 새 선택이다", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			local model, humanoid = spawnReal(world, player)
			expect(world.Monster.getMonsterId(player)).toBe("Bio_Land_T1")
			local maxHealth = humanoid.MaxHealth
			expect(chooseMonster(world, player, "Bio_Sea_T1")).toBe(true)
			expect(world.Monster.getMonsterId(player)).toBe("Bio_Land_T1")
			expect(humanoid.MaxHealth).toBe(maxHealth)
			expect(model:GetAttribute("MonsterId")).toBe("Bio_Land_T1")
			local nextBody = world.spawnFake.provider("Character", "Monster")(player)
			expect(nextBody:GetAttribute("MonsterId")).toBe("Bio_Sea_T1")
		end)

		t.test(
			"사망 후 부활 대기 중에도 선택을 바꿀 수 있고 다음 스폰이 그것을 쓴다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				local _, humanoid = spawnReal(world, player)
				humanoid.Health = 0
				world.flush()
				expect(world.spawnFake.getPhase(player)).toBe("Dead")
				expect(world.Monster.getMonsterId(player)).toBeNil()
				local ok, code = chooseMonster(world, player, "Bio_Air_T1")
				expect(ok).toBe(true)
				expect(code).toBe("Ok")
				local model = spawnReal(world, player)
				expect(model:GetAttribute("MonsterId")).toBe("Bio_Air_T1")
				expect(world.Monster.getMonsterId(player)).toBe("Bio_Air_T1")
			end
		)
	end)

	t.describe("선택 창 게이트(스폰 보류)", function()
		t.test(
			"괴수 진영에 들어오면 선택 창 동안 괴수 스폰을 붙잡는다. 게이트 키는 MonsterPick",
			function()
				local world = newWorld()
				expect(world.spawnFake.gates.MonsterPick).toBeType("function")
				local player = newMonsterPlayer(world, "A")
				expect(world.spawnFake.gatesHold(player, "Monster")).toBe(true)
				step(world, pickSeconds(world) - 1)
				expect(world.spawnFake.gatesHold(player, "Monster")).toBe(true)
			end
		)

		t.test(
			"괴수가 아닌 진영과 진영 미선택은 영향이 없다(군대·민간인은 곧바로 스폰한다)",
			function()
				local world = newWorld()
				local soldier = world.addPlayer("S")
				world.select(soldier, "Military")
				expect(world.spawnFake.gatesHold(soldier, "Military")).toBe(false)
				expect(world.spawnFake.gatesHold(soldier, "Civilian")).toBe(false)
				expect(world.spawnFake.recheckCalls).toBe(0)
			end
		)

		t.test(
			"확인(Ok)하면 곧바로 풀리고 스폰 대기자를 다시 검사하게 한다(recheckSpawns)",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				local before = world.spawnFake.recheckCalls
				expect(chooseMonster(world, player, "Bio_Sea_T1")).toBe(true)
				expect(world.spawnFake.gatesHold(player, "Monster")).toBe(false)
				expect(world.spawnFake.recheckCalls).toBe(before + 1)
			end
		)

		t.test("Same 도 확정으로 친다(이 괴수로 출격 = 서버 호출 하나)", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			local ok, code = chooseMonster(world, player, "Bio_Land_T1")
			expect(ok).toBe(true)
			expect(code).toBe("Same")
			expect(world.spawnFake.gatesHold(player, "Monster")).toBe(false)
			expect(world.spawnFake.recheckCalls).toBeGreaterThan(0)
		end)

		t.test("실패한 선택(NotUnlocked 등)은 창을 확정하지 않는다", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			chooseMonster(world, player, "NonBio_Land_T1")
			chooseMonster(world, player, 9)
			expect(world.spawnFake.gatesHold(player, "Monster")).toBe(true)
		end)

		t.test(
			"시간이 끝나면 풀린다: 직전까지는 붙잡고, 만료 틱에 풀리며 스폰 재검사를 요청한다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				local seconds = pickSeconds(world)
				step(world, seconds - 0.5)
				expect(world.spawnFake.gatesHold(player, "Monster")).toBe(true)
				expect(world.spawnFake.recheckCalls).toBe(0)
				step(world, 0.5)
				expect(world.spawnFake.gatesHold(player, "Monster")).toBe(false)
				expect(world.spawnFake.recheckCalls).toBe(1)
				step(world, 5) -- 한 번만 알린다
				expect(world.spawnFake.recheckCalls).toBe(1)
			end
		)

		t.test("만료·확정 뒤의 재스폰(사망 후 부활)은 다시 붙잡지 않는다", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			chooseMonster(world, player, "Bio_Land_T1")
			local _, humanoid = spawnReal(world, player)
			humanoid.Health = 0
			world.flush()
			expect(world.spawnFake.gatesHold(player, "Monster")).toBe(false)
		end)

		t.test("진영을 바꿨다가 괴수로 돌아오면 선택 창이 새로 시작된다", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			chooseMonster(world, player, "Bio_Land_T1") -- 확정
			expect(world.spawnFake.gatesHold(player, "Monster")).toBe(false)
			expect(world.select(player, "Military")).toBe(true)
			expect(world.spawnFake.gatesHold(player, "Military")).toBe(false)
			expect(world.select(player, "Monster")).toBe(true)
			expect(world.spawnFake.gatesHold(player, "Monster")).toBe(true)
		end)

		t.test("Debug.Monster.SkipPickWindow 가 켜져 있으면 붙잡지 않는다", function()
			local world = newWorld({
				config = {
					Debug = function(section)
						section.Monster.SkipPickWindow = true
					end,
				},
			})
			local player = newMonsterPlayer(world, "A")
			expect(world.spawnFake.gatesHold(player, "Monster")).toBe(false)
		end)

		t.test(
			"SpawnService 가 먼저 tryBegin 해도(FactionChanged 순서) 게이트가 스스로 창을 시작한다(D-108)",
			function()
				local heldDuringFactionChange = {}
				local world = newWorld({
					beforeInit = function(w)
						-- MonsterService 보다 먼저 연결해서, 진짜 SpawnService(30)가 MonsterService(70)보다 먼저 처리하는 순서를 흉내 낸다
						w.Services.FactionService.FactionChanged:Connect(function(player, newFaction)
							if newFaction == "Monster" then
								table.insert(heldDuringFactionChange, w.spawnFake.gatesHold(player, newFaction))
							end
						end)
					end,
				})
				local player = newMonsterPlayer(world, "A")
				expect(heldDuringFactionChange).toEqual({ true })
				-- 창은 한 번만 시작됐다: 푸시된 종료 시각이 그 시점 + PickSeconds
				local first = states(world, player)[1]
				expect(first.PickEndsAt).toBeNear(first.ServerTime + pickSeconds(world), 1e-6)
			end
		)
	end)

	t.describe("상태 푸시(Monster.State)와 GetState", function()
		t.test(
			"진영 진입·선택 변경·확정·만료·진영 이탈마다 푸시하고 Seq 는 단조 증가한다",
			function()
				local world = newWorld()
				local player = newMonsterPlayer(world, "A")
				local list = states(world, player)
				expect(#list).toBe(1) -- 진영 진입(창 시작)
				expect(list[1].Selected).toBe("Bio_Land_T1")
				expect(list[1].PickEndsAt).toBeGreaterThan(list[1].ServerTime)
				chooseMonster(world, player, "Bio_Sea_T1")
				list = states(world, player)
				expect(#list).toBe(2)
				expect(list[2].Selected).toBe("Bio_Sea_T1")
				expect(list[2].PickEndsAt).toBe(0) -- 확정되어 창이 없다
				world.select(player, "Military")
				list = states(world, player)
				expect(#list).toBe(3) -- 진영 이탈
				expect(list[3].PickEndsAt).toBe(0)
				for index = 2, #list do
					expect(list[index].Seq).toBeGreaterThan(list[index - 1].Seq)
				end
			end
		)

		t.test("선택 창이 만료되면 PickEndsAt 0 으로 푸시한다", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			step(world, pickSeconds(world) + 1)
			local list = states(world, player)
			expect(#list).toBe(2)
			expect(list[2].PickEndsAt).toBe(0)
		end)

		t.test("괴수가 아닌 진영의 플레이어에게는 푸시하지 않는다", function()
			local world = newWorld()
			local soldier = world.addPlayer("S")
			world.select(soldier, "Military")
			expect(#states(world, soldier)).toBe(0)
		end)

		t.test("Monster.GetState 는 현재 스냅샷(Seq 가 더 큼)을 준다. record 가 없으면 nil", function()
			local world = newWorld()
			local player = newMonsterPlayer(world, "A")
			local pushed = states(world, player)
			local snapshot = world.invoke(player, "Monster.GetState")
			expect(snapshot.Selected).toBe("Bio_Land_T1")
			expect(snapshot.PickEndsAt).toBe(pushed[#pushed].PickEndsAt)
			expect(snapshot.Seq).toBeGreaterThan(pushed[#pushed].Seq)
			expect(snapshot.Seq).toBeGreaterThanOrEqual(1)
			local ghost = world.newInstance("Player", "Ghost") -- PlayerAdded 를 거치지 않은 플레이어
			expect(world.invoke(ghost, "Monster.GetState")).toBeNil()
			local ok, code = chooseMonster(world, ghost, "Bio_Land_T1")
			expect(ok).toBe(false)
			expect(code).toBe("Invalid")
		end)
	end)
end
