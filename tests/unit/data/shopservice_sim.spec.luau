--!nonstrict
-- ShopService 시뮬레이션 스펙. 계약: docs/stages/stage-2a.md §3.7, §6, §7, §9.2 (D-029, D-036, D-037)
--
-- ShopService 는 Roblox 연결부라서 tests/support/ServiceWorld 가 실제 서비스 소스(ShopService·DataService·FactionService·RelationService)와
-- 실제 순수 모듈(Logic/Shop, Logic/ProfileSchema, UnlockCatalog …)을 가짜 Roblox 환경에서 그대로 실행한다. DataService 의 저장소는 FakeDataStore.
-- 규칙 자체(검사 순서·비용·코드)는 shop.spec 이 시험하고, 여기서는 규칙이 리모트·서비스와 제대로 맞물리는지를 본다:
--   - "서버 권한": 구매는 서버에서만 확정한다 — 클라이언트가 보낸 가격·진영은 쓰지 않고(인자는 ID 문자열뿐), 이상한 인자는 Invalid, 로드 전은 NotLoaded
--   - 같은 틱 중복·동시 요청에서도 이중 차감·이중 해금이 없다(검사 → 차감 → 해금이 mutate 의 한 동기 구간)
--   - 레이트 리밋에 걸리면 응답 없음(nil), 성공 직후 시그널·로그·우선 저장, 재접속 뒤에도 유지
-- 기대값은 서비스 코드가 아니라 설정 섹션 파일(Config/Shop, Config/Net)과 사양 문장에서 계산한다.
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")

return function(t)
	local expect = t.expect
	local ShopConfig = t.load("shared/Config/Shop")
	local PointsConfig = t.load("shared/Config/Points")
	local DataConfig = t.load("shared/Config/Data")
	local NetConfig = t.load("shared/Config/Net")
	local Names = t.load("shared/Names")
	local ProfileSchema = t.load("shared/Logic/ProfileSchema")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local SERVICES = { "FactionService", "RelationService", "DataService", "ShopService" }

	local Item = Names.Item
	local Upgrade = Names.Upgrade
	local Price = ShopConfig.Prices

	-- 업그레이드 곡선에서 계산한 기대 비용(현재 레벨 → 다음 레벨 비용)
	local function costOf(upgradeId, level)
		local def = ShopConfig.Upgrades[upgradeId]
		return math.max(1, math.floor(def.BaseCost * def.CostGrowth ^ level + 0.5))
	end

	-- 서버 한 대 + 가짜 저장소. opts: config(Config 섹션 덮어쓰기), skipInit, services. 돌려주는 값: world, backend.
	local function newWorld(opts)
		opts = opts or {}
		local holder = {}
		local backend = FakeDataStore.newBackend({
			now = function()
				return holder.world.epoch
			end,
			sleep = function(seconds)
				holder.world.task.wait(seconds)
			end,
		})
		local world = ServiceWorld.new({
			services = opts.services or SERVICES,
			dataBackend = backend,
			scheduler = true,
			epoch = START_EPOCH,
			config = opts.config,
		})
		holder.world = world
		if not opts.skipInit then
			local err = world.init()
			assert(err == nil, "Init 실패:\n" .. tostring(err))
			assert(world.start() == nil, "Start 실패")
			world.advance(1) -- DataService.Start(저장소 준비)가 끝나도록
		end
		return world, backend
	end

	local function finishLoading(world, player)
		for _ = 1, 400 do
			if world.Services.DataService.isLoaded(player) then
				return
			end
			world.advance(0.25)
		end
		error(
			"프로필 불러오기가 끝나지 않았다: "
				.. player.Name
				.. " "
				.. world.Services.DataService.getState(player),
			3
		)
	end

	-- 접속 → 프로필 로드까지 시간을 흘림 → (선택) 진영 선택. userId 를 주면 그 UserId 로 접속한다(재접속).
	local function join(world, name, faction, userId)
		local savedNext = world.nextUserId
		if userId ~= nil then
			world.nextUserId = userId - 1
		end
		local player = world.addPlayer(name)
		if userId ~= nil then
			world.nextUserId = math.max(savedNext, userId)
		end
		finishLoading(world, player)
		if faction ~= nil then
			local ok, code = world.select(player, faction)
			assert(ok == true, "진영 선택 실패: " .. name .. " -> " .. faction .. " (" .. tostring(code) .. ")")
		end
		return player
	end

	-- 프로필 로드 전 시험용: 저장소 응답이 느려서 접속은 했지만 프로필은 아직 없는 플레이어
	local function joinSlowly(world, backend, name, faction)
		backend:setLatency(30)
		local player = world.addPlayer(name)
		backend:setLatency(0)
		world.advance(1)
		expect(world.Services.DataService.isLoaded(player)).toBe(false)
		if faction ~= nil then
			expect((world.select(player, faction))).toBe(true)
		end
		return player
	end

	-- 괴수 한 명과 서비스를 돌려준다
	local function monsterWorld(opts)
		local world, backend = newWorld(opts)
		return world, world.Services.ShopService, join(world, "Mon", "Monster"), backend
	end

	-- 시험이 직접 포인트를 넣는다(DataService 창구로만 바꾼다)
	local function grant(world, player, amount)
		local ok = world.Services.DataService.mutate(player, function(profile)
			ProfileSchema.creditPoints(profile, amount, PointsConfig.MaxBalance)
			return true
		end, { Reason = "TestGrant", Priority = false })
		expect(ok).toBe(true)
	end

	local function profileOf(world, player)
		return world.Services.DataService.getProfileCopy(player)
	end

	local function pointsOf(world, player)
		return profileOf(world, player).Points
	end

	t.test(
		"군인은 낮은 단계 해금 없이 마지막 단계 전투기를 구매하고 민간인은 구매할 수 없다",
		function()
			local world = newWorld()
			local soldier = join(world, "Soldier", "Military")
			local civilian = join(world, "Civilian", "Civilian")
			local id = "Eq_Fighter_17"
			grant(world, soldier, 15000)
			grant(world, civilian, 15000)
			local shop = world.Services.ShopService
			expect({ shop.purchase(civilian, id) }).toEqual({ false, "WrongFaction" })
			expect({ shop.purchase(soldier, id) }).toEqual({ true, "Ok" })
			expect(pointsOf(world, soldier)).toBe(0)
			expect(pointsOf(world, civilian)).toBe(15000)
			expect(shop.isUnlocked(soldier, id)).toBe(true)
			expect(shop.isUnlocked(soldier, "Eq_Fighter_01")).toBe(false)
		end
	)

	-- 시그널 발화 기록
	local function record(signal)
		local fired = {}
		signal:Connect(function(...)
			table.insert(fired, table.pack(...))
		end)
		return fired
	end

	local function logsContain(world, substring)
		for _, line in world.logs do
			if string.find(line, substring, 1, true) ~= nil then
				return true
			end
		end
		return false
	end

	local function spyOnMutate(world)
		local data = world.Services.DataService
		local calls = {}
		local original = data.mutate
		data.mutate = function(player, fn, opts)
			table.insert(calls, { player = player, opts = opts })
			return original(player, fn, opts)
		end
		return calls
	end

	----------------------------------------------------------------------
	t.describe("ShopService 수명주기", function()
		t.test(
			"이름은 ShopService, Priority 는 45(DataService 10 · FactionService 20 뒤), 시그널은 모듈 로드 시 이미 있다",
			function()
				local world = newWorld({ skipInit = true })
				local service = world.Services.ShopService
				expect(service.Name).toBe("ShopService")
				expect(service.Priority).toBe(45)
				expect(service.Priority).toBeGreaterThan(world.Services.DataService.Priority)
				expect(service.Priority).toBeGreaterThan(world.Services.FactionService.Priority)
				expect(service.UnlockChanged).never.toBeNil()
				expect(service.UpgradeChanged).never.toBeNil()
			end
		)

		t.test("Init 이전에 구매·조회를 부르면 오류로 알린다", function()
			local service = newWorld({ skipInit = true }).Services.ShopService
			expect(function()
				service.purchase(nil, Item.NonBio_Land_T1)
			end).toThrow("Init")
			expect(function()
				service.upgrade(nil, Item.Bio_Land_T1, Upgrade.MaxHealth)
			end).toThrow("Init")
			expect(function()
				service.isUnlocked(nil, Item.Bio_Land_T1)
			end).toThrow("Init")
			expect(function()
				service.getUpgradeLevel(nil, Item.Bio_Land_T1, Upgrade.MaxHealth)
			end).toThrow("Init")
		end)

		t.test("Init: DataService 가 ctx 에 없으면 오류로 알린다", function()
			local world = ServiceWorld.new({ services = { "FactionService", "RelationService", "ShopService" } })
			local err = world.init()
			expect(err).toBeType("string")
			expect(string.find(err, "DataService", 1, true)).never.toBeNil()
		end)

		t.test(
			"Init 은 대기(yield) 없이 끝나고 리모트 2개를 연결하며 다시 불러도 같은 핸들러 하나뿐이다",
			function()
				local world = newWorld()
				local service = world.Services.ShopService
				for _, name in { Names.Remote.ShopPurchase, Names.Remote.ShopUpgrade } do
					expect(world.remote(name)).never.toBeNil()
					expect(world.remote(name).OnServerInvoke).toBeType("function")
				end
				local thread = coroutine.create(function()
					service.Init(world.ctx)
				end)
				local ok, err = coroutine.resume(thread)
				expect(ok).toBe(true)
				expect(err).toBeNil()
				expect(coroutine.status(thread)).toBe("dead") -- yield 했다면 suspended
				local player = join(world, "Mon", "Monster")
				expect({ world.shopPurchase(player, Item.Bio_Land_T1) }).toEqual({ false, "AlreadyOwned" })
			end
		)

		t.test(
			"소스 점검: 프로필 필드 직접 대입·저장소 직접 호출이 없고 구매·업그레이드 구간에 대기 호출이 없다(정적)",
			function()
				local source = t.readFile("src/server/Services/ShopService.luau")
				local lineNo = 0
				for line in string.gmatch(source .. "\n", "(.-)\r?\n") do
					lineNo += 1
					local code = string.gsub(line, "%-%-.*$", "") -- 주석 제외
					local where = "줄 " .. lineNo .. ": " .. code
					expect({ where, string.find(code, "DataStoreService", 1, true) }).toEqual({ where, nil })
					expect({ where, string.find(code, "profile%.[%w_%.]+%s*=[^=]") }).toEqual({ where, nil })
					expect({ where, string.find(code, "profile%[[^%]]+%]%s*=[^=]") }).toEqual({ where, nil })
					expect({ where, string.find(code, "table%.%a+%s*%(%s*profile") }).toEqual({ where, nil })
				end
				-- 동기 구간: purchase ~ isUnlocked 사이(purchase·upgrade 본문)에는 yield 가능한 호출이 없다
				local first = string.find(source, "function ShopService.purchase", 1, true)
				local last = string.find(source, "function ShopService.isUnlocked", 1, true)
				expect(first).never.toBeNil()
				expect(last).never.toBeNil()
				local body = string.gsub(string.sub(source, first, last - 1), "%-%-[^\n]*", "")
				for _, pattern in
					{ "task%.wait", "task%.delay", "WaitForChild", ":Wait%s*%(", "wait%s*%(", "Async%s*%(" }
				do
					expect({ pattern, string.find(body, pattern) }).toEqual({ pattern, nil })
				end
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("구매: 포인트를 쓰고 해금한다", function()
		t.test("구매하면 해금되고 포인트가 차감된다(기본은 구매 전 해금 아님)", function()
			local world, shop, monster = monsterWorld()
			local price = Price[Item.NonBio_Land_T1]
			grant(world, monster, price + 7)
			expect(shop.isUnlocked(monster, Item.NonBio_Land_T1)).toBe(false)
			expect({ shop.purchase(monster, Item.NonBio_Land_T1) }).toEqual({ true, "Ok" })
			expect(shop.isUnlocked(monster, Item.NonBio_Land_T1)).toBe(true)
			local profile = profileOf(world, monster)
			expect(profile.Points).toBe(7)
			expect(profile.Unlocked[Item.NonBio_Land_T1]).toBe(true)
			expect(profile.Stats.PointsSpent).toBe(price)
			expect(shop.isUnlocked(monster, Item.NonBio_Sea_T1)).toBe(false) -- 다른 상품은 그대로
		end)

		t.test(
			"구매·업그레이드는 DataService.mutate 하나로(Reason, 우선 저장, 되돌리기 가능) 확정한다",
			function()
				local world, shop, monster = monsterWorld()
				grant(world, monster, 100000)
				local calls = spyOnMutate(world)
				shop.purchase(monster, Item.NonBio_Land_T1)
				shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)
				expect(#calls).toBe(2)
				expect(calls[1].opts).toEqual({ Reason = "Purchase", Priority = true, Transactional = true })
				expect(calls[2].opts).toEqual({ Reason = "Upgrade", Priority = true, Transactional = true })
			end
		)

		t.test(
			"UnlockChanged 는 프로필 갱신 뒤에 (player, itemId) 로 한 번 발화하고 구매 로그가 남는다. 실패는 발화하지 않는다",
			function()
				local world, shop, monster = monsterWorld()
				local price = Price[Item.NonBio_Air_T1]
				grant(world, monster, price)
				local stateSeenByHandler = {}
				shop.UnlockChanged:Connect(function(player, itemId)
					stateSeenByHandler = { shop.isUnlocked(player, itemId), pointsOf(world, player) }
				end)
				local fired = record(shop.UnlockChanged)
				expect({ shop.purchase(monster, Item.Mil_Tank_T1) }).toEqual({ false, "WrongFaction" })
				expect(#fired).toBe(0)
				expect({ shop.purchase(monster, Item.NonBio_Air_T1) }).toEqual({ true, "Ok" })
				expect(#fired).toBe(1)
				expect(fired[1][1]).toBe(monster)
				expect(fired[1][2]).toBe(Item.NonBio_Air_T1)
				expect(stateSeenByHandler).toEqual({ true, 0 }) -- 핸들러가 읽는 상태는 이미 최신
				expect(logsContain(world, string.format("구매 %s (%d P)", Item.NonBio_Air_T1, price))).toBe(true)
			end
		)

		t.test(
			"구매는 바로 저장된다(우선 저장): 해제를 기다리지 않고 저장소에 반영",
			function()
				local world, shop, monster, backend = monsterWorld()
				grant(world, monster, 100000)
				world.advance(DataConfig.MinWriteInterval + DataConfig.PriorityCoalesceDelay + 2)
				shop.purchase(monster, Item.NonBio_Land_T1)
				shop.purchase(monster, Item.NonBio_Sea_T1)
				world.advance(DataConfig.MinWriteInterval + DataConfig.PriorityCoalesceDelay + 2)
				expect(DataConfig.AutoSaveInterval).toBeGreaterThan(
					DataConfig.MinWriteInterval + DataConfig.PriorityCoalesceDelay + 2
				)
				local saved = backend:raw(DataConfig.StoreName, DataConfig.KeyPrefix .. tostring(monster.UserId))
				expect(saved.Profile.Unlocked[Item.NonBio_Land_T1]).toBe(true)
				expect(saved.Profile.Unlocked[Item.NonBio_Sea_T1]).toBe(true)
			end
		)

		t.test("구매한 상품·포인트·업그레이드는 나갔다 다시 접속하면 그대로다", function()
			local world, shop, monster = monsterWorld()
			local userId = monster.UserId
			grant(world, monster, 100000)
			shop.purchase(monster, Item.NonBio_Land_T1)
			shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.Regen)
			local expectedPoints = 100000 - Price[Item.NonBio_Land_T1] - costOf(Upgrade.Regen, 0)
			world.removePlayer(monster)
			world.advance(5)
			local again = join(world, "Mon", "Monster", userId)
			expect(shop.isUnlocked(again, Item.NonBio_Land_T1)).toBe(true)
			expect(shop.getUpgradeLevel(again, Item.Bio_Land_T1, Upgrade.Regen)).toBe(1)
			expect(pointsOf(world, again)).toBe(expectedPoints)
			expect(#world.kicks).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("구매 결과 코드(서버가 판정)", function()
		t.test(
			"기본 해금(생물형 3종)은 로드 전에도 해금이고, 카탈로그에 없거나 문자열이 아닌 값은 해금이 아니다",
			function()
				local world, backend = newWorld()
				local shop = world.Services.ShopService
				local slow = joinSlowly(world, backend, "Slow", "Monster")
				for _, id in { Item.Bio_Land_T1, Item.Bio_Sea_T1, Item.Bio_Air_T1 } do
					expect({ id, shop.isUnlocked(slow, id) }).toEqual({ id, true })
				end
				for _, id in { Item.NonBio_Land_T1, Item.Mil_Tank_T1, "Nope", "", 42, true, false } do
					expect({ tostring(id), shop.isUnlocked(slow, id) }).toEqual({ tostring(id), false })
				end
				expect(shop.isUnlocked(slow, nil)).toBe(false)
				expect(shop.getUpgradeLevel(slow, Item.Bio_Land_T1, Upgrade.MaxHealth)).toBe(0)
			end
		)

		t.test(
			"프로필 로드 전 구매·업그레이드는 NotLoaded 이고 로드 뒤에는 정상이다",
			function()
				local world, backend = newWorld()
				local slow = joinSlowly(world, backend, "Slow", "Monster")
				expect({ world.shopPurchase(slow, Item.NonBio_Land_T1) }).toEqual({ false, "NotLoaded" })
				expect({ world.shopUpgrade(slow, Item.Bio_Land_T1, Upgrade.MaxHealth) }).toEqual({ false, "NotLoaded" })
				finishLoading(world, slow)
				expect({ world.shopPurchase(slow, Item.NonBio_Land_T1) }).toEqual({ false, "NotEnough" })
			end
		)

		t.test(
			"실패 코드: NotFound / WrongFaction / AlreadyOwned / NotEnough — 프로필을 전혀 바꾸지 않고 UnlockChanged 도 없다",
			function()
				local world = newWorld()
				local shop = world.Services.ShopService
				local monster = join(world, "Mon", "Monster")
				local soldier = join(world, "Sol", "Military")
				local undecided = join(world, "Undecided")
				grant(world, monster, 100)
				grant(world, soldier, 100000)
				grant(world, undecided, 100000)
				local fired = record(shop.UnlockChanged)
				local cases = {
					{ monster, "NoSuchItem", "NotFound" },
					{ monster, Item.Mil_Tank_T1, "WrongFaction" }, -- 군 상품을 괴수가
					{ soldier, Item.NonBio_Land_T1, "WrongFaction" }, -- 괴수 상품을 군인이
					{ undecided, Item.Mil_Tank_T1, "WrongFaction" }, -- 진영을 고르지 않았다
					{ monster, Item.Bio_Land_T1, "AlreadyOwned" }, -- 기본 해금
					{ monster, Item.NonBio_Land_T1, "NotEnough" }, -- 100 P 로는 모자란다
				}
				for index, case in cases do
					local before = profileOf(world, case[1])
					expect({ index, { shop.purchase(case[1], case[2]) } }).toEqual({ index, { false, case[3] } })
					expect(profileOf(world, case[1])).toEqual(before)
				end
				expect(#fired).toBe(0)
			end
		)

		t.test(
			"검사 순서: 진영이 틀린 상품은 포인트가 모자라도 WrongFaction, 이미 가진 상품은 AlreadyOwned",
			function()
				local world, shop, monster = monsterWorld()
				expect(pointsOf(world, monster)).toBe(0)
				expect({ shop.purchase(monster, Item.Mil_Battleship_T1) }).toEqual({ false, "WrongFaction" })
				grant(world, monster, 100000)
				shop.purchase(monster, Item.NonBio_Land_T1)
				expect({ shop.purchase(monster, Item.NonBio_Land_T1) }).toEqual({ false, "AlreadyOwned" })
			end
		)

		t.test("진영 구매 토글(AllowCrossFactionPurchase)을 켜면 타 진영 상품도 산다", function()
			local world, shop, monster = monsterWorld({
				config = {
					Shop = function(section)
						section.AllowCrossFactionPurchase = true
					end,
				},
			})
			grant(world, monster, Price[Item.Mil_Tank_T1])
			expect({ shop.purchase(monster, Item.Mil_Tank_T1) }).toEqual({ true, "Ok" })
			expect(shop.isUnlocked(monster, Item.Mil_Tank_T1)).toBe(true)
		end)

		t.test("군대의 7종과 민간인의 상품도 같은 경로로 산다(사양: 포인트 해금)", function()
			local world = newWorld()
			local shop = world.Services.ShopService
			local soldier = join(world, "Sol", "Military")
			local civilian = join(world, "Civ", "Civilian")
			grant(world, soldier, 100000)
			grant(world, civilian, 100000)
			local milItems = {
				Item.Mil_Tank_T1,
				Item.Mil_Fighter_T1,
				Item.Mil_Heli_T1,
				Item.Mil_MissileLauncher_T1,
				Item.Mil_Destroyer_T1,
				Item.Mil_Battleship_T1,
				Item.Mil_Carrier_T1,
			}
			local spent = 0
			for _, id in milItems do
				expect({ id, { shop.purchase(soldier, id) } }).toEqual({ id, { true, "Ok" } })
				spent += Price[id]
			end
			expect(pointsOf(world, soldier)).toBe(100000 - spent)
			expect({ shop.purchase(civilian, Item.Civ_Vehicle_1) }).toEqual({ true, "Ok" })
			expect({ shop.purchase(civilian, Item.Mod_Camo) }).toEqual({ true, "Ok" })
			expect({ shop.purchase(civilian, Item.Mil_Tank_T1) }).toEqual({ false, "WrongFaction" })
		end)
	end)

	----------------------------------------------------------------------
	t.describe("서버 권한: 인자 검증·클라이언트 값 불신·동시성", function()
		t.test(
			"문자열이 아닌 인자·빈 문자열·너무 긴 문자열은 Invalid 이고 프로필을 바꾸지 않는다",
			function()
				local world, shop, monster = monsterWorld()
				grant(world, monster, 100000)
				local before = profileOf(world, monster)
				local tooLong = string.rep("x", 1000)
				local bad = { 42, true, {}, function() end, "", tooLong, 0 / 0, math.huge }
				for index, value in bad do
					expect({ index, { shop.purchase(monster, value) } }).toEqual({ index, { false, "Invalid" } })
					expect({ index, { shop.upgrade(monster, value, Upgrade.MaxHealth) } }).toEqual({
						index,
						{ false, "Invalid" },
					})
					expect({ index, { shop.upgrade(monster, Item.Bio_Land_T1, value) } }).toEqual({
						index,
						{ false, "Invalid" },
					})
				end
				expect({ shop.purchase(monster, nil) }).toEqual({ false, "Invalid" })
				expect(profileOf(world, monster)).toEqual(before)
				-- 리모트로 와도 같다(world.invoke 는 서버 콜백이 중간에 멈추면 오류를 던진다)
				expect({ world.shopPurchase(monster, { Item.NonBio_Land_T1 }) }).toEqual({ false, "Invalid" })
				expect({ world.shopUpgrade(monster, Item.Bio_Land_T1) }).toEqual({ false, "Invalid" })
				expect(profileOf(world, monster)).toEqual(before)
			end
		)

		t.test(
			"클라이언트가 보낸 가격·진영·레벨은 쓰지 않는다(여분의 인자는 무시, 서버가 Config 에서 읽는다)",
			function()
				local world, _, monster = monsterWorld()
				grant(world, monster, 100000)
				-- 가격 1 · 진영 Military 라고 우겨도 서버 가격·서버가 아는 진영으로 판정
				expect({ world.invoke(monster, Names.Remote.ShopPurchase, Item.Mil_Tank_T1, 1, "Military") }).toEqual({
					false,
					"WrongFaction",
				})
				expect({ world.invoke(monster, Names.Remote.ShopPurchase, Item.NonBio_Land_T1, 1, "Monster") }).toEqual({
					true,
					"Ok",
				})
				expect(pointsOf(world, monster)).toBe(100000 - Price[Item.NonBio_Land_T1])
				expect({ world.invoke(monster, Names.Remote.ShopUpgrade, Item.Bio_Land_T1, Upgrade.MaxHealth, 99) }).toEqual({
					true,
					"Ok",
				})
				expect(pointsOf(world, monster)).toBe(
					100000 - Price[Item.NonBio_Land_T1] - costOf(Upgrade.MaxHealth, 0)
				)
				expect(world.Services.ShopService.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)).toBe(1)
			end
		)

		t.test(
			"같은 틱에 같은 상품을 두 번 요청해도 한 번만 성공한다(이중 차감·이중 해금 없음)",
			function()
				local world, shop, monster = monsterWorld()
				local price = Price[Item.NonBio_Land_T1]
				grant(world, monster, price * 5)
				local fired = record(shop.UnlockChanged)
				local first = { world.shopPurchase(monster, Item.NonBio_Land_T1) }
				local second = { world.shopPurchase(monster, Item.NonBio_Land_T1) }
				expect(first).toEqual({ true, "Ok" })
				expect(second).toEqual({ false, "AlreadyOwned" })
				expect(pointsOf(world, monster)).toBe(price * 4)
				expect(#fired).toBe(1)
			end
		)

		t.test(
			"포인트가 한 상품 분만 있을 때 서로 다른 두 상품을 동시에 요청하면 하나만 성공한다",
			function()
				local world, shop, monster = monsterWorld()
				local price = Price[Item.NonBio_Land_T1]
				expect(Price[Item.NonBio_Sea_T1]).toBe(price) -- 시험 전제: 같은 가격
				grant(world, monster, price)
				local results = {
					{ world.shopPurchase(monster, Item.NonBio_Land_T1) },
					{ world.shopPurchase(monster, Item.NonBio_Sea_T1) },
				}
				expect(results).toEqual({ { true, "Ok" }, { false, "NotEnough" } })
				expect(pointsOf(world, monster)).toBe(0)
				expect(shop.isUnlocked(monster, Item.NonBio_Land_T1)).toBe(true)
				expect(shop.isUnlocked(monster, Item.NonBio_Sea_T1)).toBe(false)
			end
		)

		t.test(
			"마지막 한 레벨 분만 있을 때 업그레이드 두 번 요청 → 한 번만 성공(이중 차감 없음)",
			function()
				local world, shop, monster = monsterWorld()
				grant(world, monster, costOf(Upgrade.Regen, 0))
				expect({ shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.Regen) }).toEqual({ true, "Ok" })
				expect({ shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.Regen) }).toEqual({ false, "NotEnough" })
				expect(pointsOf(world, monster)).toBe(0)
				expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.Regen)).toBe(1)
			end
		)

		t.test(
			"다른 변경 안에서 구매를 부르면(중첩) Busy 이고 아무것도 바뀌지 않는다",
			function()
				local world, shop, monster = monsterWorld()
				grant(world, monster, 100000)
				local nested
				local ok = world.Services.DataService.mutate(monster, function()
					nested = { shop.purchase(monster, Item.NonBio_Land_T1) }
					return false
				end)
				expect(ok).toBe(true)
				expect(nested).toEqual({ false, "Busy" })
				expect(shop.isUnlocked(monster, Item.NonBio_Land_T1)).toBe(false)
				expect(pointsOf(world, monster)).toBe(100000)
			end
		)

		t.test(
			"레이트 리밋: 한 번에 Burst 번까지만 응답하고 그 뒤는 응답 없음(nil), 시간이 지나면 다시 응답한다",
			function()
				local world, _, monster = monsterWorld()
				local limit = NetConfig.RateLimitOverrides["Shop.Purchase"]
				world.advance(10) -- 토큰을 가득 채운다
				for index = 1, limit.Burst do
					expect({ index, { world.shopPurchase(monster, Item.NonBio_Land_T1) } }).toEqual({
						index,
						{ false, "NotEnough" },
					})
				end
				expect({ world.shopPurchase(monster, Item.NonBio_Land_T1) }).toEqual({}) -- 응답 없음
				expect(pointsOf(world, monster)).toBe(0)
				world.advance(2 / limit.PerSecond)
				expect({ world.shopPurchase(monster, Item.NonBio_Land_T1) }).toEqual({ false, "NotEnough" })
				-- 업그레이드는 따로 센다
				expect({ world.shopUpgrade(monster, Item.Bio_Land_T1, Upgrade.MaxHealth) }).toEqual({
					false,
					"NotEnough",
				})
			end
		)

		t.test("플레이어가 나간 뒤의 구매는 NotLoaded 다(프로필이 없다)", function()
			local world, shop, monster = monsterWorld()
			grant(world, monster, 100000)
			world.removePlayer(monster)
			world.advance(3)
			expect({ shop.purchase(monster, Item.NonBio_Land_T1) }).toEqual({ false, "NotLoaded" })
			expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("괴수 업그레이드: 괴수마다 따로 사고 따로 저장한다", function()
		t.test(
			"업그레이드를 사면 레벨이 오르고 비용은 곡선대로 오른다, UpgradeChanged 는 새 레벨과 함께 한 번",
			function()
				local world, shop, monster = monsterWorld()
				grant(world, monster, 100000)
				local fired = record(shop.UpgradeChanged)
				local expectedPoints = 100000
				for level = 0, 2 do
					expect({ shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.MaxHealth) }).toEqual({ true, "Ok" })
					expectedPoints -= costOf(Upgrade.MaxHealth, level)
					expect(pointsOf(world, monster)).toBe(expectedPoints)
					expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)).toBe(level + 1)
				end
				expect(costOf(Upgrade.MaxHealth, 1)).toBeGreaterThan(costOf(Upgrade.MaxHealth, 0))
				expect(#fired).toBe(3)
				expect(fired[1][1]).toBe(monster)
				expect(fired[1][2]).toBe(Item.Bio_Land_T1)
				expect(fired[1][3]).toBe(Upgrade.MaxHealth)
				expect(fired[3][4]).toBe(3)
				expect(logsContain(world, "업그레이드 " .. Item.Bio_Land_T1 .. " " .. Upgrade.MaxHealth)).toBe(
					true
				)
			end
		)

		t.test(
			"한 괴수의 업그레이드는 다른 괴수·다른 종류에 영향이 없다(승계되지 않는다)",
			function()
				local world, shop, monster = monsterWorld()
				grant(world, monster, 100000)
				shop.purchase(monster, Item.NonBio_Land_T1)
				shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)
				shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)
				expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)).toBe(2)
				for _, id in { Item.Bio_Sea_T1, Item.Bio_Air_T1, Item.NonBio_Land_T1 } do
					expect({ id, shop.getUpgradeLevel(monster, id, Upgrade.MaxHealth) }).toEqual({ id, 0 })
				end
				expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.Regen)).toBe(0)
				expect(profileOf(world, monster).MonsterUpgrades[Item.Bio_Land_T1]).toEqual({ [Upgrade.MaxHealth] = 2 })
				-- 다른 괴수는 자기 레벨 0 의 비용부터 산다
				local before = pointsOf(world, monster)
				expect({ shop.upgrade(monster, Item.Bio_Sea_T1, Upgrade.MaxHealth) }).toEqual({ true, "Ok" })
				expect(pointsOf(world, monster)).toBe(before - costOf(Upgrade.MaxHealth, 0))
			end
		)

		t.test("최대 레벨이 되면 MaxLevel 이고 프로필은 그대로다", function()
			local world, shop, monster = monsterWorld()
			grant(world, monster, PointsConfig.MaxBalance)
			local maxLevel = ShopConfig.Upgrades[Upgrade.DetectionRange].MaxLevel
			for _ = 1, maxLevel do
				expect({ shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.DetectionRange) }).toEqual({ true, "Ok" })
			end
			local before = profileOf(world, monster)
			expect({ shop.upgrade(monster, Item.Bio_Land_T1, Upgrade.DetectionRange) }).toEqual({ false, "MaxLevel" })
			expect(profileOf(world, monster)).toEqual(before)
			expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.DetectionRange)).toBe(maxLevel)
		end)

		t.test(
			"실패 코드: 미해금 괴수 NotUnlocked / 없는 업그레이드·괴수 아님 NotFound / 타 진영 WrongFaction / 모자라면 NotEnough",
			function()
				local world = newWorld()
				local shop = world.Services.ShopService
				local monster = join(world, "Mon", "Monster")
				local soldier = join(world, "Sol", "Military")
				grant(world, soldier, 100000)
				local cases = {
					{ monster, Item.NonBio_Land_T1, Upgrade.MaxHealth, "NotUnlocked" }, -- 아직 사지 않은 괴수
					{ monster, Item.Bio_Land_T1, "NoSuchUpgrade", "NotFound" },
					{ monster, Item.Mil_Tank_T1, Upgrade.MaxHealth, "NotFound" }, -- 괴수가 아닌 상품
					{ monster, "NoSuchMonster", Upgrade.MaxHealth, "NotFound" },
					{ soldier, Item.Bio_Land_T1, Upgrade.MaxHealth, "WrongFaction" },
					{ monster, Item.Bio_Land_T1, Upgrade.MaxHealth, "NotEnough" }, -- 0 P
				}
				local fired = record(shop.UpgradeChanged)
				for index, case in cases do
					local before = profileOf(world, case[1])
					expect({ index, { shop.upgrade(case[1], case[2], case[3]) } }).toEqual({ index, { false, case[4] } })
					expect(profileOf(world, case[1])).toEqual(before)
				end
				expect(#fired).toBe(0)
			end
		)

		t.test(
			"getUpgradeLevel: 모르는 괴수·업그레이드·문자열 아님은 0, 저장된 값이 최대 레벨을 넘으면 최대 레벨로 잘라 돌려준다",
			function()
				local world, shop, monster = monsterWorld()
				local maxLevel = ShopConfig.Upgrades[Upgrade.Regen].MaxLevel
				world.Services.DataService.mutate(monster, function(profile)
					profile.MonsterUpgrades =
						{ [Item.Bio_Land_T1] = { [Upgrade.Regen] = maxLevel + 50, [Upgrade.MaxHealth] = -3 } }
					return true
				end, { Reason = "TestSetup", Priority = false })
				expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.Regen)).toBe(maxLevel)
				expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, Upgrade.MaxHealth)).toBe(0)
				for _, bad in { "Nope", 42, true, {}, "" } do
					expect(shop.getUpgradeLevel(monster, bad, Upgrade.Regen)).toBe(0)
					expect(shop.getUpgradeLevel(monster, Item.Bio_Land_T1, bad)).toBe(0)
				end
				expect(shop.getUpgradeLevel(monster, nil, nil)).toBe(0)
			end
		)
	end)
end
