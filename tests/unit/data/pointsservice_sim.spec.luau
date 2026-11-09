--!nonstrict
-- PointsService 시뮬레이션 스펙. 계약: docs/stages/stage-2a.md §3.6, §7, §9.2 (D-008, D-027, D-028, D-037)
--
-- ServiceWorld 가 실제 서비스 소스와 순수 모듈을 가짜 Roblox 환경에서 그대로 실행한다(저장소는 FakeDataStore). 규칙 자체는 points.spec 이 시험하고
-- 여기서는 연결을 본다: 적 판정·진영 전달, 로드 전 무시(D-037), 잘못된 인자 0, 소수 잔여분은 세션 메모리에만(D-027), 잔액 변경은 DataService.mutate 로만, Studio 에서만 시작 포인트.
-- 기대값은 설정 섹션 파일(Config/Points, Data, Debug)과 사양 문장에서 계산한다. 실제 엔진의 저장소·복제 타이밍은 범위 밖(PROGRESS.md 사용자 직접 확인 목록).
local ServiceWorld = require("../../support/ServiceWorld")
local FakeDataStore = require("../../support/FakeDataStore")

return function(t)
	local expect = t.expect
	local PointsConfig = t.load("shared/Config/Points")
	local DataConfig = t.load("shared/Config/Data")
	local DebugConfig = t.load("shared/Config/Debug")
	local ProfileSchema = t.load("shared/Logic/ProfileSchema")

	local START_EPOCH = 1700000000 -- 가짜 시작 시각(epoch 초)
	local SERVICES = { "FactionService", "RelationService", "DataService", "PointsService" }
	local EPS = 1e-6

	-- 설정에서 계산한 기대값
	local RATE = PointsConfig.DamageRate.Military -- 군대·민간인 같은 값(전제 시험이 확인)
	local KILL_REWARD = PointsConfig.KillReward.Monster

	-- 정확히 pointsWanted 포인트가 되는 유효 데미지
	local function damageFor(pointsWanted)
		return math.ceil(pointsWanted / RATE)
	end

	-- 서버 한 대 + 가짜 저장소. opts: isStudio, config(Config 섹션 덮어쓰기), skipInit, services. 돌려주는 값: world, backend.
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
			isStudio = opts.isStudio == true,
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

	-- 규칙 요소가 모인 기본 세계(괴수 1, 군인 1, 민간인 1)
	local function standardWorld(opts)
		local world, backend = newWorld(opts)
		return world,
			world.Services.PointsService,
			join(world, "Mon", "Monster"),
			join(world, "Sol", "Military"),
			join(world, "Civ", "Civilian"),
			backend
	end

	-- DataService.mutate 호출 기록(원래 동작은 그대로). 돌려주는 값: { { player, opts }, ... }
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

	local function profileOf(world, player)
		return world.Services.DataService.getProfileCopy(player)
	end

	local function logsContain(world, substring)
		for _, line in world.logs do
			if string.find(line, substring, 1, true) ~= nil then
				return true
			end
		end
		return false
	end

	local function connectedCount(signal)
		local count = 0
		for _, entry in signal._entries do
			if entry.connected then
				count += 1
			end
		end
		return count
	end

	local half = 0.5 / RATE -- 0.5 포인트가 되는 유효 데미지

	t.describe("PointsService 시험의 전제(설정)", function()
		t.test(
			"사양: 괴수만 처치 보상, 군/민만 데미지 배율(같은 값, 1 미만), 인간↔인간 배율 0(D-008)",
			function()
				expect({ KILL_REWARD > 0, RATE > 0, RATE < 1 }).toEqual({ true, true, true })
				expect(PointsConfig.DamageRate.Civilian).toBe(RATE)
				expect({ PointsConfig.DamageRate.Monster, PointsConfig.KillReward.Military }).toEqual({ 0, 0 })
				expect({ PointsConfig.KillReward.Civilian, PointsConfig.NonEnemyMultiplier }).toEqual({ 0, 0 })
			end
		)
	end)

	t.describe("PointsService 수명주기", function()
		t.test(
			"이름은 PointsService, Priority 는 40(DataService 10 · FactionService 20 · RelationService 25 뒤)",
			function()
				local world = newWorld({ skipInit = true })
				local service = world.Services.PointsService
				expect(service.Name).toBe("PointsService")
				expect(service.Priority).toBe(40)
				for _, name in { "DataService", "FactionService", "RelationService" } do
					expect(service.Priority).toBeGreaterThan(world.Services[name].Priority)
				end
			end
		)

		t.test("Init 이전에 지급 창구를 부르면 오류로 알린다", function()
			local service = newWorld({ skipInit = true }).Services.PointsService
			expect(function()
				service.awardKill(nil, nil)
			end).toThrow("Init")
			expect(function()
				service.awardDamage(nil, nil, 1)
			end).toThrow("Init")
			expect(function()
				service.getPoints(nil)
			end).toThrow("Init")
		end)

		t.test("Init: DataService 가 ctx 에 없으면 오류로 알린다", function()
			local world = ServiceWorld.new({ services = { "FactionService", "RelationService", "PointsService" } })
			local err = world.init()
			expect(err).toBeType("string")
			expect(string.find(err, "DataService", 1, true)).never.toBeNil()
		end)

		t.test(
			"Init 은 대기(yield) 없이 끝나고 다시 불러도 DataService 시그널 연결이 겹치지 않는다",
			function()
				local world = newWorld()
				local data = world.Services.DataService
				local service = world.Services.PointsService
				local loaded, releasing = connectedCount(data.ProfileLoaded), connectedCount(data.ProfileReleasing)
				expect(loaded).toBeGreaterThanOrEqual(1)
				expect(releasing).toBeGreaterThanOrEqual(1)
				local thread = coroutine.create(function()
					service.Init(world.ctx)
				end)
				local ok, err = coroutine.resume(thread)
				expect(ok).toBe(true)
				expect(coroutine.status(thread)).toBe("dead") -- yield 했다면 suspended
				expect(err).toBeNil()
				service.Init(world.ctx)
				expect(connectedCount(data.ProfileLoaded)).toBe(loaded)
				expect(connectedCount(data.ProfileReleasing)).toBe(releasing)
			end
		)

		t.test(
			"소스에 프로필 필드 직접 대입·저장소 직접 호출이 없다(DataService 창구로만 변경: 정적 점검)",
			function()
				local source = t.readFile("src/server/Services/PointsService.luau")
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
			end
		)
	end)

	t.describe("괴수: 인간을 처치하면 포인트를 얻는다", function()
		t.test(
			"괴수가 인간(군인·민간인)을 처치하면 호출마다 고정 포인트(KillReward[괴수]), 피해자에게는 없다",
			function()
				local world, points, monster, soldier, civilian = standardWorld()
				expect(points.getPoints(monster)).toBe(0)
				expect(points.awardKill(monster, soldier)).toBe(KILL_REWARD)
				expect(points.awardKill(monster, civilian)).toBe(KILL_REWARD)
				expect(points.awardKill(monster, soldier)).toBe(KILL_REWARD) -- 같은 피해자를 다시 처치해도 호출한 만큼
				expect(points.getPoints(monster)).toBe(KILL_REWARD * 3)
				expect(points.getPoints(soldier)).toBe(0)
				expect(points.getPoints(civilian)).toBe(0)
				expect(profileOf(world, monster).Stats.PointsEarned).toBe(KILL_REWARD * 3) -- 평생 적립 통계
			end
		)

		t.test(
			"인간이 누구를 처치해도 처치 보상은 없고, 괴수끼리도 적이 아니라 0",
			function()
				local world, points, monster, soldier, civilian = standardWorld()
				local monster2 = join(world, "Mon2", "Monster")
				expect(points.awardKill(soldier, monster)).toBe(0)
				expect(points.awardKill(civilian, monster)).toBe(0)
				expect(points.awardKill(soldier, civilian)).toBe(0)
				expect(points.awardKill(civilian, soldier)).toBe(0)
				expect(points.awardKill(monster, monster2)).toBe(0)
				for _, player in { monster, monster2, soldier, civilian } do
					expect(points.getPoints(player)).toBe(0)
				end
			end
		)

		t.test(
			"진영을 고르지 않은 피해자·공격자는 지급 대상이 아니다(알 수 없는 진영은 0)",
			function()
				local world, points, monster = standardWorld()
				local undecided = join(world, "Undecided") -- 진영 미선택
				expect(points.awardKill(monster, undecided)).toBe(0)
				expect(points.awardKill(undecided, monster)).toBe(0)
				expect(points.awardDamage(undecided, monster, 1000)).toBe(0)
				expect(points.awardDamage(monster, undecided, 1000)).toBe(0)
				expect(points.getPoints(monster)).toBe(0)
				expect(points.getPoints(undecided)).toBe(0)
			end
		)

		t.test(
			"인간↔인간은 기본 0, 배율을 켜면 지급한다(NonEnemyMultiplier, D-008). 괴수의 보상·괴수↔괴수는 배율과 무관",
			function()
				local world, points, monster, soldier, civilian = standardWorld({
					config = {
						Points = function(section)
							section.NonEnemyMultiplier = 1
							section.KillReward.Military = 7
							section.KillReward.Civilian = 9
						end,
					},
				})
				local monster2 = join(world, "Mon2", "Monster")
				local soldier2 = join(world, "Sol2", "Military")
				expect(points.awardKill(soldier, civilian)).toBe(7)
				expect(points.awardKill(civilian, soldier)).toBe(9)
				expect(points.awardKill(soldier, soldier2)).toBe(7)
				expect(points.awardKill(monster, soldier)).toBe(KILL_REWARD)
				expect(points.awardKill(monster, monster2)).toBe(0)
				expect(points.awardKill(soldier, monster)).toBe(7) -- 인간이 괴수를 처치해도 같은 규칙(적이므로 배율 1)
			end
		)
	end)

	t.describe("군대와 민간인: 적에게 준 데미지에 비례해 포인트를 얻는다", function()
		t.test(
			"군인·민간인이 괴수에게 준 유효 데미지 × 배율을 정수로 지급하고, 2배 데미지는 2배 포인트다",
			function()
				local world, points, monster, soldier, civilian = standardWorld()
				local damage = damageFor(10)
				expect(points.awardDamage(soldier, monster, damage)).toBe(10) -- 시험 전제: 정확히 10 포인트
				expect(points.awardDamage(civilian, monster, damage)).toBe(10)
				expect(points.awardDamage(soldier, monster, damage * 2)).toBe(20)
				expect(points.awardDamage(soldier, monster, damage * 3)).toBe(30)
				expect(points.getPoints(soldier)).toBe(60)
				expect(points.getPoints(civilian)).toBe(10)
				expect(points.getPoints(monster)).toBe(0) -- 맞은 괴수는 받지 않는다
				expect(profileOf(world, soldier).Stats.PointsEarned).toBe(60)
			end
		)

		t.test("괴수는 데미지로는 포인트를 받지 않는다", function()
			local _, points, monster, soldier, civilian = standardWorld()
			expect(points.awardDamage(monster, soldier, 100000)).toBe(0)
			expect(points.awardDamage(monster, civilian, 100000)).toBe(0)
			expect(points.getPoints(monster)).toBe(0)
		end)

		t.test(
			"isEnemy 인 쌍만 지급한다: 군인↔민간인·군인↔군인·괴수↔괴수는 0, 군인→괴수는 지급",
			function()
				local world, points, monster, soldier, civilian = standardWorld()
				local monster2 = join(world, "Mon2", "Monster")
				local soldier2 = join(world, "Sol2", "Military")
				local damage = damageFor(10)
				expect(points.awardDamage(soldier, civilian, damage)).toBe(0) -- 공격은 가능해도 적이 아니다
				expect(points.awardDamage(civilian, soldier, damage)).toBe(0)
				expect(points.awardDamage(soldier, soldier2, damage)).toBe(0)
				expect(points.awardDamage(monster, monster2, damage)).toBe(0)
				expect(points.getPoints(soldier)).toBe(0)
				expect(points.getPoints(civilian)).toBe(0)
				expect(points.awardDamage(soldier, monster, damage)).toBe(10)
			end
		)

		t.test(
			"지급 여부는 피아 표의 IsEnemy 가 정한다(표에서 군인→민간인을 적으로 바꾸면 지급, 반대 방향은 그대로 0)",
			function()
				local _, points, _, soldier, civilian = standardWorld({
					config = {
						Relation = function(section)
							section.Matrix.Military.Civilian.IsEnemy = true
						end,
					},
				})
				expect(points.awardDamage(soldier, civilian, damageFor(10))).toBe(10)
				expect(points.awardDamage(civilian, soldier, damageFor(10))).toBe(0)
			end
		)

		t.test(
			"인간↔인간 데미지는 배율을 켜면 지급한다(배율이 그대로 곱해지고 적에게는 전액)",
			function()
				local world, points, monster, soldier, civilian = standardWorld({
					config = {
						Points = function(section)
							section.NonEnemyMultiplier = 0.5
						end,
					},
				})
				local soldier2 = join(world, "Sol2", "Military")
				local damage = damageFor(20)
				expect(points.awardDamage(soldier, civilian, damage)).toBe(10)
				expect(points.awardDamage(soldier, soldier2, damage)).toBe(10)
				expect(points.awardDamage(soldier, monster, damage)).toBe(20)
			end
		)

		t.test(
			"한 번의 호출에 반영하는 유효 데미지는 MaxDamagePerAward 로 제한된다(무한대는 비정상 값이라 0)",
			function()
				local _, points, monster, soldier = standardWorld()
				local limit = PointsConfig.MaxDamagePerAward
				local expected = math.floor(limit * RATE + 1e-9)
				expect(expected).toBeGreaterThan(0)
				expect(points.awardDamage(soldier, monster, limit * 1000)).toBe(expected)
				expect(points.awardDamage(soldier, monster, limit)).toBe(expected)
				expect(points.awardDamage(soldier, monster, math.huge)).toBe(0)
				expect(points.getPoints(soldier)).toBe(expected * 2)
			end
		)

		t.test(
			"비정상 유효 데미지(NaN·음수·0·무한대·숫자 아님)는 0 이고 프로필·저장소를 건드리지 않는다",
			function()
				local world, points, monster, soldier, _, backend = standardWorld()
				local calls = spyOnMutate(world)
				local storeCalls = #backend.calls
				local bad = { 0 / 0, -5, 0, -math.huge, math.huge, "100", true, {}, function() end }
				for index, value in bad do
					expect({ index, points.awardDamage(soldier, monster, value) }).toEqual({ index, 0 })
				end
				expect(points.awardDamage(soldier, monster, nil)).toBe(0)
				expect(points.getPoints(soldier)).toBe(0)
				expect(#calls).toBe(0)
				expect(#backend.calls).toBe(storeCalls)
				expect(points.getCarry(soldier)).toBe(0)
			end
		)

		t.test(
			"소수 이하는 누적해 정수로 지급한다(0.5 + 0.5 = 1): 정수가 될 때만 mutate, 잔여분은 잔액·저장에 없다",
			function()
				local world, points, monster, soldier = standardWorld()
				local calls = spyOnMutate(world)
				expect(points.awardDamage(soldier, monster, half)).toBe(0)
				expect(points.getCarry(soldier)).toBeNear(0.5, EPS)
				expect(points.getPoints(soldier)).toBe(0)
				expect(profileOf(world, soldier).Points).toBe(0)
				expect(#calls).toBe(0)
				expect(points.awardDamage(soldier, monster, half)).toBe(1)
				expect(points.getCarry(soldier)).toBeNear(0, EPS)
				expect(points.getPoints(soldier)).toBe(1)
				expect(#calls).toBe(1)
				expect(profileOf(world, soldier).Stats.PointsEarned).toBe(1)
			end
		)

		t.test("0.1 을 30번 더하면 정확히 3 이다(부동소수 오차로 한 칸 늦지 않는다)", function()
			local _, points, monster, soldier = standardWorld()
			local total, firstPaidAt = 0, nil
			for index = 1, 30 do
				local paid = points.awardDamage(soldier, monster, 0.1 / RATE)
				total += paid
				if paid > 0 and firstPaidAt == nil then
					firstPaidAt = index
				end
			end
			expect(total).toBe(3)
			expect(firstPaidAt).toBe(10)
			expect(points.getPoints(soldier)).toBe(3)
			expect(points.getCarry(soldier)).toBeNear(0, EPS)
		end)

		t.test(
			"정수를 지급하고도 소수가 남으면 잔여분을 보관한다(1.5 → 1 지급·carry 0.5, 이어서 0.5 → 1 지급·carry 0)",
			function()
				local world, points, monster, soldier = standardWorld()
				local calls = spyOnMutate(world)
				expect(points.awardDamage(soldier, monster, 3 * half)).toBe(1) -- 1.5 포인트: 1 을 지급하고
				expect(points.getCarry(soldier)).toBeNear(0.5, EPS) -- 0.5 는 남는다(버리면 플레이어가 계속 덜 받는다)
				expect(points.getPoints(soldier)).toBe(1)
				expect(profileOf(world, soldier).Points).toBe(1)
				expect(points.awardDamage(soldier, monster, half)).toBe(1) -- 남은 0.5 + 0.5 = 1
				expect(points.getCarry(soldier)).toBeNear(0, EPS)
				expect(points.getPoints(soldier)).toBe(2)
				expect(#calls).toBe(2)
			end
		)

		t.test("정수 지급 뒤 남은 잔여분도 해제(ProfileReleasing)하면 사라진다", function()
			local world, points, monster, soldier = standardWorld()
			expect(points.awardDamage(soldier, monster, 3 * half)).toBe(1)
			expect(points.getCarry(soldier)).toBeNear(0.5, EPS)
			world.Services.DataService.ProfileReleasing:Fire(soldier)
			expect(points.getCarry(soldier)).toBeNear(0, EPS)
			expect(points.awardDamage(soldier, monster, half)).toBe(0) -- 0.5 부터 다시 쌓인다
			expect(points.getCarry(soldier)).toBeNear(0.5, EPS)
		end)

		t.test("소수 잔여분은 플레이어마다 따로 쌓인다", function()
			local _, points, monster, soldier, civilian = standardWorld()
			expect(points.awardDamage(soldier, monster, half)).toBe(0)
			expect(points.awardDamage(civilian, monster, half)).toBe(0) -- 다른 사람의 잔여분과 합쳐지지 않는다
			expect(points.awardDamage(soldier, monster, half)).toBe(1)
			expect(points.awardDamage(civilian, monster, half)).toBe(1)
		end)
	end)

	t.describe("지급 인자 검증", function()
		t.test("자기 자신·접속 중이 아닌 대상은 0 이다(오류 아님)", function()
			local world, points, monster, soldier = standardWorld()
			local leaver = join(world, "Leaver", "Civilian")
			world.removePlayer(leaver)
			local damage = damageFor(10)
			expect(points.awardKill(monster, monster)).toBe(0)
			expect(points.awardDamage(soldier, soldier, damage)).toBe(0)
			expect(points.awardKill(monster, leaver)).toBe(0)
			expect(points.awardKill(leaver, soldier)).toBe(0)
			expect(points.awardDamage(soldier, leaver, damage)).toBe(0)
			expect(points.awardDamage(leaver, monster, damage)).toBe(0)
			expect(points.getPoints(monster)).toBe(0)
			expect(points.getPoints(soldier)).toBe(0)
			expect(points.getPoints(leaver)).toBeNil()
			expect(#world.taskErrors).toBe(0)
			-- 이탈 이벤트가 오기 전이라도 접속 중(Parent == Players)이 아니면 지급하지 않는다(진영·프로필은 아직 남아 있다)
			local ghost = join(world, "Ghost", "Military")
			ghost.Parent = nil
			expect(points.awardKill(monster, ghost)).toBe(0)
			expect(points.awardDamage(ghost, monster, damage)).toBe(0)
		end)

		t.test(
			"Player 가 아닌 값(nil·문자열·숫자·테이블·다른 클래스의 Instance)은 0 이고 오류를 내지 않는다",
			function()
				local world, points, monster = standardWorld()
				local folder = world.newInstance("Folder", "NotAPlayer")
				folder.Parent = world.Players -- 접속 중처럼 보이지만 Player 가 아니다
				local garbage = { false, "Bob", 42, true, {}, { Parent = world.Players, Name = "Fake" }, folder }
				for index, value in garbage do
					local where = "#" .. index
					expect({ where, points.awardKill(monster, value) }).toEqual({ where, 0 })
					expect({ where, points.awardKill(value, monster) }).toEqual({ where, 0 })
					expect({ where, points.awardDamage(value, monster, 100) }).toEqual({ where, 0 })
					expect({ where, points.awardDamage(monster, value, 100) }).toEqual({ where, 0 })
					expect({ where, points.getPoints(value) }).toEqual({ where, nil })
				end
				expect(points.awardKill(monster, nil)).toBe(0)
				expect(points.awardKill(nil, monster)).toBe(0)
				expect(points.getPoints(nil)).toBeNil()
				expect(points.getPoints(monster)).toBe(0)
			end
		)

		t.test(
			"다른 변경 안에서(중첩 mutate) 부르면 지급하지 못하고 잔여분은 그대로다",
			function()
				local world, points, monster, soldier = standardWorld()
				points.awardDamage(soldier, monster, half)
				local paid
				world.Services.DataService.mutate(soldier, function()
					paid = points.awardDamage(soldier, monster, half) -- 정수가 되지만 mutate 가 Busy
					return false
				end)
				expect(paid).toBe(0)
				expect(points.getPoints(soldier)).toBe(0)
				expect(points.getCarry(soldier)).toBeNear(0.5, EPS)
			end
		)

		t.test(
			"피해자의 프로필이 아직 없어도 공격자에게는 지급한다(지급 대상은 공격자의 프로필뿐)",
			function()
				local world, points, monster, _, _, backend = standardWorld()
				local slowVictim = joinSlowly(world, backend, "SlowVictim", "Military")
				expect(points.awardKill(monster, slowVictim)).toBe(KILL_REWARD)
				expect(points.getPoints(monster)).toBe(KILL_REWARD)
			end
		)
	end)

	t.describe("프로필 로드 전 지급은 무시한다(D-037)", function()
		t.test(
			"로드 전 지급은 무시(Debug 로그만)하고 carry 도 쌓지 않으며, 로드 뒤에 되살아나지 않는다",
			function()
				local world, points, monster, _, _, backend = standardWorld()
				local Log = world.require(
					world.ReplicatedStorage:FindFirstChild("Shared"):FindFirstChild("Util"):FindFirstChild("Log")
				)
				Log.setLevel("Debug")
				local slow = joinSlowly(world, backend, "Slow", "Military")
				local calls = spyOnMutate(world)

				expect(points.getPoints(slow)).toBeNil()
				expect(points.awardDamage(slow, monster, damageFor(10))).toBe(0)
				for _ = 1, 3 do
					expect(points.awardDamage(slow, monster, half)).toBe(0)
				end
				expect(points.getCarry(slow)).toBeNear(0, EPS)
				expect(#calls).toBe(0)
				expect(logsContain(world, "[Debug][Points]")).toBe(true)
				expect(logsContain(world, "[Error]")).toBe(false)
				expect(logsContain(world, "[Warn]")).toBe(false) -- 정상적인 무시

				finishLoading(world, slow)
				expect(points.getPoints(slow)).toBe(0)
				expect(points.awardDamage(slow, monster, half)).toBe(0)
				expect(points.getCarry(slow)).toBeNear(0.5, EPS) -- 로드 후 것만
				expect(points.awardDamage(slow, monster, half)).toBe(1)
			end
		)

		t.test("이탈한 플레이어의 지급도 무시한다(해제 뒤에는 프로필이 없다)", function()
			local world, points, monster, soldier = standardWorld()
			world.removePlayer(soldier)
			world.advance(3)
			expect(points.awardDamage(soldier, monster, damageFor(10))).toBe(0)
			expect(points.getPoints(soldier)).toBeNil()
			expect(points.getCarry(soldier)).toBeNear(0, EPS)
		end)
	end)

	t.describe("소수 잔여분은 세션 메모리에만 있다(D-027)", function()
		t.test(
			"프로필 해제(ProfileReleasing) 알림에서 잔여분이 사라지고 0.5 부터 다시 쌓인다",
			function()
				local world, points, monster, soldier = standardWorld()
				expect(points.awardDamage(soldier, monster, half)).toBe(0)
				expect(points.getCarry(soldier)).toBeNear(0.5, EPS)
				world.Services.DataService.ProfileReleasing:Fire(soldier)
				expect(points.getCarry(soldier)).toBeNear(0, EPS)
				expect(points.awardDamage(soldier, monster, half)).toBe(0)
				expect(points.getCarry(soldier)).toBeNear(0.5, EPS)
			end
		)

		t.test(
			"이탈(PlayerRemoving)하면 잔여분이 사라지고, 이탈한 플레이어에게는 새로 만들어지지 않는다",
			function()
				local world, points, monster, soldier = standardWorld()
				points.awardDamage(soldier, monster, half)
				world.removePlayer(soldier)
				expect(points.getCarry(soldier)).toBeNear(0, EPS)
				world.advance(3)
				points.awardDamage(soldier, monster, half) -- 이탈한 플레이어에게는 새로 쌓이지 않는다
				expect(points.getCarry(soldier)).toBeNear(0, EPS)
			end
		)

		t.test(
			"잔여분은 저장하지 않는다: 나갔다 다시 들어오면 정수 포인트만 남고 0.5 는 사라진다",
			function()
				local world, points, monster, soldier = standardWorld()
				local userId = soldier.UserId
				expect(points.awardDamage(soldier, monster, damageFor(3))).toBe(3)
				expect(points.awardDamage(soldier, monster, half)).toBe(0)
				world.removePlayer(soldier)
				world.advance(5)
				local again = join(world, "Sol", "Military", userId)
				expect(points.getPoints(again)).toBe(3)
				expect(points.awardDamage(again, monster, half)).toBe(0)
				expect(points.getCarry(again)).toBeNear(0.5, EPS) -- 다시 0.5 부터
			end
		)
	end)

	t.describe("잔액은 DataService 창구로만 바뀐다", function()
		t.test(
			"정수가 되는 지급마다 mutate 를 한 번(Reason Points, 우선 저장 없음, 되돌리기 없음) 부르고 변경 알림이 나간다",
			function()
				local world, points, monster, soldier = standardWorld()
				local calls = spyOnMutate(world)
				local changes = {}
				world.Services.DataService.ProfileChanged:Connect(function(player, reason)
					table.insert(changes, { player = player, reason = reason })
				end)
				points.awardKill(monster, soldier)
				points.awardDamage(soldier, monster, damageFor(5))
				points.awardDamage(soldier, monster, half) -- 정수가 안 되는 지급: mutate 없음
				expect(#calls).toBe(2)
				for _, call in calls do
					expect(call.opts).toEqual({ Reason = "Points", Priority = false, Transactional = false })
				end
				expect(calls[1].player).toBe(monster)
				expect(calls[2].player).toBe(soldier)
				expect(#changes).toBe(2)
				expect(changes[1].reason).toBe("Points")
			end
		)

		t.test("잔액이 상한(MaxBalance)에 막혀 늘지 않으면 변경 알림이 없다", function()
			local world, points, monster, soldier = standardWorld({
				config = {
					Points = function(section)
						section.MaxBalance = 150
					end,
				},
			})
			local changes = 0
			world.Services.DataService.ProfileChanged:Connect(function()
				changes += 1
			end)
			expect(points.awardKill(monster, soldier)).toBe(KILL_REWARD)
			expect(points.awardKill(monster, soldier)).toBe(50) -- 상한 150 까지만
			expect(points.awardKill(monster, soldier)).toBe(0)
			expect(points.getPoints(monster)).toBe(150)
			expect(changes).toBe(2)
		end)

		t.test(
			"지급은 저장소를 부르지 않고 우선 저장도 요청하지 않는다: 주기 저장(AutoSaveInterval)에 한꺼번에 반영된다",
			function()
				local world, points, monster, soldier, _, backend = standardWorld()
				local name = DataConfig.StoreName
				local key = DataConfig.KeyPrefix .. tostring(soldier.UserId)
				local settle = DataConfig.MinWriteInterval + DataConfig.PriorityCoalesceDelay + 2
				expect(settle).toBeLessThan(DataConfig.AutoSaveInterval)
				world.advance(settle) -- 불러올 때의 쓰기와 저장 간격이 지나도록
				local writesBefore = #backend:writes(name, key)
				local storeCalls = #backend.calls

				local total = 0
				for _ = 1, 500 do
					total += points.awardDamage(soldier, monster, damageFor(1))
				end
				expect(total).toBe(500)
				expect(#backend.calls).toBe(storeCalls)
				world.advance(settle) -- 우선 저장이었다면 이 사이에 한 번 쓰였을 것이다
				expect(#backend:writes(name, key)).toBe(writesBefore)

				world.advance(DataConfig.AutoSaveInterval)
				expect(#backend:writes(name, key)).toBeGreaterThan(writesBefore)
				expect(backend:raw(name, key).Profile.Points).toBe(500)
				expect(#world.kicks).toBe(0)
			end
		)
	end)

	t.describe("포인트는 서버를 나가도 유지된다(계정 단위)", function()
		t.test(
			"지급한 포인트·통계가 나갔다 다시 접속하면 그대로고, 다른 계정과 섞이지 않는다",
			function()
				local world, points, monster, soldier = standardWorld()
				local other = join(world, "MonB", "Monster")
				local userId = monster.UserId
				points.awardKill(monster, soldier)
				points.awardKill(monster, soldier)
				world.removePlayer(monster)
				world.advance(5) -- 해제 저장
				local again = join(world, "Mon", "Monster", userId)
				expect(points.getPoints(again)).toBe(KILL_REWARD * 2)
				expect(profileOf(world, again).Stats.PointsEarned).toBe(KILL_REWARD * 2)
				expect(points.getPoints(other)).toBe(0)
			end
		)

		t.test("진영을 바꿔도 포인트는 계정에 남는다(진영별로 나누지 않는다)", function()
			local world, points, monster, soldier, civilian = standardWorld()
			expect(points.awardKill(monster, soldier)).toBe(KILL_REWARD)
			world.advance(5)
			expect((world.select(monster, "Military"))).toBe(true)
			expect(points.getPoints(monster)).toBe(KILL_REWARD)
			expect(points.awardDamage(monster, civilian, damageFor(10))).toBe(0) -- 이제 군인이라 민간인은 적이 아니다
		end)
	end)

	t.describe("Studio 에서만 시작 포인트를 채운다", function()
		local function withConfig(isStudio, startPoints, maxBalance)
			return {
				isStudio = isStudio,
				config = {
					Points = function(section)
						section.MaxBalance = maxBalance or section.MaxBalance
					end,
					Debug = function(section)
						section.StudioStartPoints = startPoints
					end,
				},
			}
		end

		t.test(
			"Studio: 불러온 직후 StudioStartPoints 까지 채운다(Reason StudioStartPoints, 우선 저장 없음, 적립 통계는 그대로)",
			function()
				local world = newWorld({ isStudio = true })
				local calls = spyOnMutate(world)
				local expected = math.min(DebugConfig.StudioStartPoints, PointsConfig.MaxBalance)
				expect(expected).toBeGreaterThan(0)
				local soldier = join(world, "Sol", "Military")
				expect(world.Services.PointsService.getPoints(soldier)).toBe(expected)
				local grants = {}
				for _, call in calls do
					if call.opts.Reason == "StudioStartPoints" then
						table.insert(grants, call)
					end
				end
				expect(#grants).toBe(1)
				expect(grants[1].opts.Priority).toBe(false)
				expect(logsContain(world, "Studio 시작 포인트")).toBe(true)
				expect(profileOf(world, soldier).Stats.PointsEarned).toBe(0)
			end
		)

		t.test(
			"라이브 서버는 StudioStartPoints 가 설정돼 있어도 지급하지 않고 mutate 도 부르지 않는다",
			function()
				local world = newWorld({ isStudio = false })
				expect(DebugConfig.StudioStartPoints).toBeGreaterThan(0)
				local calls = spyOnMutate(world)
				local soldier = join(world, "Sol", "Military")
				expect(world.Services.PointsService.getPoints(soldier)).toBe(0)
				for _, call in calls do
					expect(call.opts.Reason).never.toBe("StudioStartPoints")
				end
				expect(logsContain(world, "Studio 시작 포인트")).toBe(false)
			end
		)

		t.test(
			"StudioStartPoints 가 0 이면 Studio 에서도 지급하지 않고, MaxBalance 로 잘린다",
			function()
				local zero = newWorld(withConfig(true, 0))
				expect(zero.Services.PointsService.getPoints(join(zero, "Sol", "Military"))).toBe(0)
				local capped = newWorld(withConfig(true, 5000, 1000))
				expect(capped.Services.PointsService.getPoints(join(capped, "Sol", "Military"))).toBe(1000)
			end
		)

		t.test(
			"이미 시작 포인트보다 많이 가진 계정은 그대로다(모자란 만큼만 채우고 줄이지 않는다)",
			function()
				local world = newWorld(withConfig(true, 500))
				local points = world.Services.PointsService
				local soldier = join(world, "Sol", "Military")
				local userId = soldier.UserId
				expect(points.getPoints(soldier)).toBe(500)
				world.Services.DataService.mutate(soldier, function(profile)
					ProfileSchema.creditPoints(profile, 400, PointsConfig.MaxBalance)
					return true
				end, { Reason = "TestGrant", Priority = false })
				expect(points.getPoints(soldier)).toBe(900)
				world.removePlayer(soldier)
				world.advance(5)
				expect(points.getPoints(join(world, "Sol", "Military", userId))).toBe(900) -- 줄이지도 다시 채우지도 않는다
			end
		)
	end)
end
