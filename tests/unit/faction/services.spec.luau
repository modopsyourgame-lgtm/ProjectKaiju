--!nonstrict
-- 서버 서비스(FactionService, RelationService) 시험. 계약: docs/stages/stage-1.md §3.7, §3.8, §6
--
-- 서비스는 Roblox 연결부라서 순수 모듈처럼 불러올 수 없다. tests/support/ServiceWorld 가 실제 서비스 소스를 가짜 Roblox
-- 환경(game, Players, RunService, task, Instance …)에서 그대로 실행해 준다. 여기서 확인하는 것:
--   - 선택/전환/이탈이 yield 없는 한 번의 동기 구간에서 확정되고, FactionChanged 는 모든 갱신 뒤에 발화된다
--   - 마지막 한 자리 경쟁, 상한, 잘못된 입력, 레이트 리밋(Net)
--   - Seq 와 방송 합치기, 복사본 반환, 나간 플레이어의 자리 반납
--   - 피아 판정 창구(표 · 자기 자신 · 진영 미선택 · 클랜 판정 훅의 오류 처리)
-- Roblox 엔진 자체의 동작(실제 복제, 실제 스케줄러)은 이 시험의 범위 밖이다(Studio 에서 확인).
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local FactionRules = t.load("shared/Logic/FactionRules")
	local Factions = t.load("shared/Data/Factions")
	local FactionConfig = t.load("shared/Config/Faction")
	local GameConfig = t.load("shared/Config/Game")
	local Names = t.load("shared/Names")

	local REMOTE_SELECT = Names.Remote.FactionSelect
	local REMOTE_GET_STATE = Names.Remote.FactionGetState
	local REMOTE_COUNTS = Names.Remote.FactionCountsChanged

	----------------------------------------------------------------------
	-- 단언 도구: 실패 위치가 호출한 줄로 나오도록 error 레벨 2 를 쓴다
	----------------------------------------------------------------------
	local function pretty(value, depth)
		depth = depth or 0
		if type(value) == "string" then
			return string.format("%q", value)
		elseif type(value) == "table" then
			if depth >= 4 then
				return "{…}"
			end
			local keys = {}
			for key in value do
				table.insert(keys, key)
			end
			table.sort(keys, function(a, b)
				return tostring(a) < tostring(b)
			end)
			local parts = {}
			for _, key in keys do
				local rendered = pretty(value[key], depth + 1)
				if type(key) == "number" then
					table.insert(parts, rendered)
				else
					table.insert(parts, tostring(key) .. "=" .. rendered)
				end
			end
			return "{" .. table.concat(parts, ", ") .. "}"
		end
		return tostring(value)
	end

	local function deepEqual(a, b)
		if a == b then
			return true
		end
		if type(a) ~= "table" or type(b) ~= "table" then
			return false
		end
		for key, value in a do
			if not deepEqual(value, b[key]) then
				return false
			end
		end
		for key in b do
			if a[key] == nil then
				return false
			end
		end
		return true
	end

	local function eq(actual, expected, label)
		if not deepEqual(actual, expected) then
			error(string.format("%s: 기대 %s / 실제 %s", label or "eq", pretty(expected), pretty(actual)), 2)
		end
	end

	local function isTrue(value, label)
		if value ~= true then
			error(string.format("%s: true 여야 하는데 %s", label or "isTrue", pretty(value)), 2)
		end
	end

	local function isFalse(value, label)
		if value ~= false then
			error(string.format("%s: false 여야 하는데 %s", label or "isFalse", pretty(value)), 2)
		end
	end

	local function isNil(value, label)
		if value ~= nil then
			error(string.format("%s: nil 이어야 하는데 %s", label or "isNil", pretty(value)), 2)
		end
	end

	local function throws(fn, substring, label)
		local ok, err = pcall(fn)
		if ok then
			error((label or "throws") .. ": 오류가 나야 하는데 정상 종료", 2)
		end
		if substring ~= nil and string.find(tostring(err), substring, 1, true) == nil then
			error(
				string.format(
					"%s: 오류 메시지에 %q 가 있어야 하는데: %s",
					label or "throws",
					substring,
					tostring(err)
				),
				2
			)
		end
	end

	----------------------------------------------------------------------
	-- 세계 만들기
	----------------------------------------------------------------------
	local function readyWorld(opts)
		local world = ServiceWorld.new(opts)
		local err = world.init()
		if err ~= nil then
			error("Init 실패:\n" .. err, 2)
		end
		return world
	end

	-- 작은 세계: 최대 4명, 괴수 상한 1 → 괴수 1 / 군대 1 / 민간인 1.
	-- 자리가 하나뿐이라 "마지막 한 자리" 경쟁을 결정적으로 시험할 수 있다.
	local function smallConfig()
		return {
			Game = function(section)
				section.MaxPlayers = 4
			end,
			Faction = function(section)
				section.MonsterCap = 1
			end,
		}
	end

	-- 설정값에서 독립적으로 계산한 기대 상한(설정을 조정해도 시험이 깨지지 않는다)
	local function expectedCaps()
		return FactionRules.caps({
			Registry = Factions,
			Config = FactionConfig,
			MaxPlayers = GameConfig.MaxPlayers,
		})
	end

	local function zeroCounts()
		return FactionRules.emptyCounts(Factions)
	end

	local function countsWith(overrides)
		local counts = zeroCounts()
		for faction, value in overrides do
			counts[faction] = value
		end
		return counts
	end

	-- 진영별로 플레이어를 만들어 선택시킨다(Net 레이트 리밋이 가리지 않게 선택마다 시간을 흘린다)
	local function setupMixed(world)
		local players = {
			mil1 = world.addPlayer("Mil1"),
			mil2 = world.addPlayer("Mil2"),
			civ1 = world.addPlayer("Civ1"),
			civ2 = world.addPlayer("Civ2"),
			mon1 = world.addPlayer("Mon1"),
			mon2 = world.addPlayer("Mon2"),
			none = world.addPlayer("None"),
		}
		for _, entry in
			{
				{ players.mil1, "Military" },
				{ players.mil2, "Military" },
				{ players.civ1, "Civilian" },
				{ players.civ2, "Civilian" },
				{ players.mon1, "Monster" },
				{ players.mon2, "Monster" },
			}
		do
			world.advance(2)
			isTrue((world.select(entry[1], entry[2])), "setupMixed")
		end
		return players
	end

	----------------------------------------------------------------------
	-- FactionService
	----------------------------------------------------------------------
	t.describe("FactionService", function()
		t.test(
			"이름과 Priority 가 계약대로이고, 모듈 로드 직후(Init 전)에 FactionChanged 가 이미 있다",
			function()
				local world = ServiceWorld.new()
				eq(world.Faction.Name, "FactionService")
				eq(world.Faction.Priority, 20)
				isTrue(world.Faction.FactionChanged ~= nil, "FactionChanged")
				isTrue(type(world.Faction.FactionChanged.Connect) == "function", "Connect")
				-- Init 전에 연결해도 된다(SpawnService 가 자기 Init 에서 연결한다)
				world.Faction.FactionChanged:Connect(function() end)
			end
		)

		t.test(
			"Init 후 리모트 3개가 이미 만들어져 있다(RemoteEvent 포함: 클라이언트가 WaitForChild 로 기다린다)",
			function()
				local world = readyWorld()
				local select = world.remote(REMOTE_SELECT)
				local getState = world.remote(REMOTE_GET_STATE)
				local counts = world.remote(REMOTE_COUNTS)
				isTrue(select ~= nil and select.ClassName == "RemoteFunction", REMOTE_SELECT)
				isTrue(getState ~= nil and getState.ClassName == "RemoteFunction", REMOTE_GET_STATE)
				isTrue(counts ~= nil and counts.ClassName == "RemoteEvent", REMOTE_COUNTS)
			end
		)

		t.test("초기 상태: 상한은 Logic 계산값, 인원 0, Seq 0, 모든 진영 키 포함", function()
			local world = readyWorld()
			eq(world.Faction.getCaps(), expectedCaps())
			eq(world.Faction.getCounts(), zeroCounts())
			eq(world.Faction.getSnapshot(), { Seq = 0, Counts = zeroCounts(), Caps = expectedCaps() })
			for _, faction in Factions.List do
				isTrue(world.Faction.getCaps()[faction] ~= nil, "상한 키 " .. faction)
				isTrue(world.Faction.getCounts()[faction] ~= nil, "인원 키 " .. faction)
			end
		end)

		t.test(
			"최초 선택: (true,'Ok'), 진영·Attribute·집계·Seq 갱신, FactionChanged(player,new,nil,'Initial') 1회",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				isNil(world.Faction.getFaction(player), "선택 전 getFaction")
				isNil(player:GetAttribute("Faction"), "선택 전 Attribute")
				eq(#world.attrLog(player), 0, "진영 미선택 플레이어에게는 Attribute 를 쓰지 않는다")

				local events = {}
				world.Faction.FactionChanged:Connect(function(who, newFaction, oldFaction, reason)
					-- 발화 시점의 상태: 이미 모두 갱신되어 있어야 한다
					table.insert(events, {
						player = who,
						newFaction = newFaction,
						oldFaction = oldFaction,
						reason = reason,
						getFaction = world.Faction.getFaction(who),
						attr = who:GetAttribute("Faction"),
						counts = world.Faction.getCounts(),
						seq = world.Faction.getSnapshot().Seq,
					})
				end)

				local ok, code = world.select(player, "Military")
				isTrue(ok, "ok")
				eq(code, "Ok")
				eq(world.Faction.getFaction(player), "Military")
				eq(player:GetAttribute("Faction"), "Military")
				eq(world.Faction.getCounts(), countsWith({ Military = 1 }))
				eq(world.Faction.getSnapshot().Seq, 1)
				eq(#events, 1, "이벤트 수")
				isTrue(events[1].player == player, "player")
				eq(events[1].newFaction, "Military")
				isNil(events[1].oldFaction, "oldFaction")
				eq(events[1].reason, "Initial")
				eq(events[1].getFaction, "Military", "발화 시점 getFaction")
				eq(events[1].attr, "Military", "발화 시점 Attribute")
				eq(events[1].counts, countsWith({ Military = 1 }), "발화 시점 집계")
				eq(events[1].seq, 1, "발화 시점 Seq")
			end
		)

		t.test(
			"Attribute 는 FactionChanged 발화보다 먼저 쓰인다(자리·집계·Attribute 확정 후 마지막에 발화)",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				local attrWritesAtFire = nil
				world.Faction.FactionChanged:Connect(function(who)
					attrWritesAtFire = #world.attrLog(who)
				end)
				world.select(player, "Civilian")
				eq(attrWritesAtFire, 1, "발화 시점에 Attribute 기록이 이미 1건")
			end
		)

		t.test(
			"전환: (true,'Ok'), FactionChanged(player,new,old,'Switch'), 집계 이동, 요청 한 번에 Seq 는 1 만 오른다",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				world.select(player, "Military")
				local events = {}
				world.Faction.FactionChanged:Connect(function(_, newFaction, oldFaction, reason)
					table.insert(events, { newFaction, oldFaction, reason })
				end)
				local seqBefore = world.Faction.getSnapshot().Seq
				world.advance(2)
				local ok, code = world.select(player, "Civilian")
				isTrue(ok, "ok")
				eq(code, "Ok")
				eq(world.Faction.getFaction(player), "Civilian")
				eq(player:GetAttribute("Faction"), "Civilian")
				eq(world.Faction.getCounts(), countsWith({ Civilian = 1 }))
				eq(world.Faction.getSnapshot().Seq, seqBefore + 1)
				eq(events, { { "Civilian", "Military", "Switch" } })
			end
		)

		t.test(
			"같은 진영 재선택: (false,'Same'), 상태·Seq·이벤트·Attribute 쓰기 모두 변화 없음",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				world.select(player, "Monster")
				local fired = 0
				world.Faction.FactionChanged:Connect(function()
					fired += 1
				end)
				local seqBefore = world.Faction.getSnapshot().Seq
				local attrWrites = #world.attrLog(player)
				world.advance(2)
				local ok, code = world.select(player, "Monster")
				isFalse(ok, "ok")
				eq(code, "Same")
				eq(world.Faction.getSnapshot().Seq, seqBefore)
				eq(fired, 0)
				eq(#world.attrLog(player), attrWrites)
			end
		)

		t.test("자기 진영이 가득 차 있어도 같은 진영 재선택은 Full 이 아니라 Same", function()
			local world = readyWorld({ config = smallConfig() })
			local player = world.addPlayer("A")
			world.select(player, "Monster") -- 괴수 상한 1 → 가득
			isTrue(world.Faction.isFull("Monster"), "괴수 가득")
			world.advance(2)
			local ok, code = world.select(player, "Monster")
			isFalse(ok)
			eq(code, "Same")
		end)

		t.test(
			"마지막 한 자리 경쟁: 먼저 요청한 한 명만 성공하고 나머지는 Full, 상한을 넘지 않는다",
			function()
				local world = readyWorld({ config = smallConfig() })
				eq(world.Faction.getCaps(), { Monster = 1, Military = 1, Civilian = 1 })
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				local okA, codeA = world.select(a, "Military")
				local okB, codeB = world.select(b, "Military")
				isTrue(okA, "먼저 온 요청")
				eq(codeA, "Ok")
				isFalse(okB, "나중 요청")
				eq(codeB, "Full")
				eq(world.Faction.getCounts().Military, 1)
				isNil(world.Faction.getFaction(b), "탈락자는 진영 없음")
				isNil(b:GetAttribute("Faction"), "탈락자 Attribute 없음")
				isTrue(world.Faction.isFull("Military"))
				isFalse(world.Faction.isFull("Civilian"))
			end
		)

		t.test(
			"서버 내부 진영 지정은 상한을 건너뛰고 일반 요청은 계속 상한을 확인한다",
			function()
				local world = readyWorld({ config = smallConfig() })
				local a, b, c = world.addPlayer("A"), world.addPlayer("B"), world.addPlayer("C")
				isTrue(world.select(a, "Military"))
				isTrue(world.Faction.assign(b, "Military"))
				eq(world.Faction.getCounts().Military, 2)
				eq(b:GetAttribute("Faction"), "Military")
				local ok, code = world.select(c, "Military")
				isFalse(ok)
				eq(code, "Full")
			end
		)

		t.test("꽉 찬 진영으로 전환을 요청하면 Full 이고 원래 자리를 유지한다", function()
			local world = readyWorld({ config = smallConfig() })
			local a = world.addPlayer("A")
			local b = world.addPlayer("B")
			world.select(a, "Military")
			world.select(b, "Civilian")
			world.advance(2)
			local ok, code = world.select(b, "Military")
			isFalse(ok)
			eq(code, "Full")
			eq(world.Faction.getFaction(b), "Civilian", "원래 진영 유지")
			eq(world.Faction.getCounts(), countsWith({ Military = 1, Civilian = 1 }))
		end)

		t.test(
			"전환하면 이전 진영 자리가 즉시 반납되어 다른 사람이 들어갈 수 있다(D-011)",
			function()
				local world = readyWorld({ config = smallConfig() })
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				world.select(a, "Military")
				local okB, codeB = world.select(b, "Military")
				isFalse(okB)
				eq(codeB, "Full")
				world.advance(2)
				world.select(a, "Civilian") -- A 가 군대를 떠난다
				local okB2, codeB2 = world.select(b, "Military")
				isTrue(okB2)
				eq(codeB2, "Ok")
			end
		)

		t.test(
			"마지막 한 자리 경계: 상한-1 명은 성공, 상한 명째까지 성공, 그다음은 Full",
			function()
				local world = readyWorld()
				local cap = world.Faction.getCaps().Military
				for i = 1, cap - 1 do
					isTrue((world.select(world.addPlayer("M" .. i), "Military")), "M" .. i)
				end
				eq(world.Faction.getCounts().Military, cap - 1)
				isFalse(world.Faction.isFull("Military"), "상한-1 은 가득 아님")
				isTrue((world.select(world.addPlayer("Last"), "Military")), "상한 명째")
				isTrue(world.Faction.isFull("Military"), "상한 도달")
				local ok, code = world.select(world.addPlayer("Over"), "Military")
				isFalse(ok)
				eq(code, "Full")
				eq(world.Faction.getCounts().Military, cap)
			end
		)

		t.test("알 수 없는 값은 (false,'Invalid') 이고 상태가 변하지 않는다", function()
			local world = readyWorld()
			local player = world.addPlayer("A")
			local fired = 0
			world.Faction.FactionChanged:Connect(function()
				fired += 1
			end)
			local cases = {
				{ "nil", nil },
				{ "숫자", 5 },
				{ "불리언", true },
				{ "테이블", { "Monster" } },
				{ "함수", function() end },
				{ "소문자", "monster" },
				{ "빈 문자열", "" },
				{ "공백 포함", "Monster " },
				{ "없는 진영", "Alien" },
				{ "아주 긴 문자열", string.rep("x", 100000) },
				{ "잘못된 UTF-8", "\xff\xfe" },
				{ "널 문자 포함", "Mon\0ster" },
			}
			for _, case in cases do
				world.advance(2) -- Net 레이트 리밋이 검증 시험을 가리지 않게 시간을 흘린다
				local ok, code = world.select(player, case[2])
				isFalse(ok, case[1] .. " ok")
				eq(code, "Invalid", case[1] .. " code")
			end
			world.advance(2)
			local okNoArg, codeNoArg = world.invoke(player, REMOTE_SELECT) -- 인자 없이 호출
			isFalse(okNoArg)
			eq(codeNoArg, "Invalid")
			eq(fired, 0)
			eq(world.Faction.getSnapshot().Seq, 0)
			isNil(world.Faction.getFaction(player))

			-- 여분 인자는 무시하고 첫 인자만 본다
			world.advance(2)
			local okExtra, codeExtra = world.invoke(player, REMOTE_SELECT, "Military", "Civilian", 99)
			isTrue(okExtra)
			eq(codeExtra, "Ok")
			eq(world.Faction.getFaction(player), "Military")
		end)

		t.test(
			"레이트 리밋(Net): 버스트를 넘으면 응답이 없고(nil), 시간이 지나면 다시 처리된다",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				local limits = world.Config.Net.RateLimitOverrides[REMOTE_SELECT]
				local answered = 0
				local silent = 0
				for _ = 1, limits.Burst + 3 do
					local ok = world.select(player, "Alien")
					if ok == nil then
						silent += 1
					else
						answered += 1
					end
				end
				eq(answered, limits.Burst, "버스트만큼만 응답")
				eq(silent, 3, "나머지는 응답 없음")
				world.advance(10 / limits.PerSecond)
				local ok, code = world.select(player, "Monster")
				isTrue(ok, "시간이 지나면 다시 허용")
				eq(code, "Ok")
			end
		)

		t.test(
			"이탈: 자리 반납·집계·Seq, FactionChanged(player,nil,old,'Left'), 발화 시점에 이미 갱신되어 있다",
			function()
				local world = readyWorld()
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				world.select(a, "Civilian")
				world.select(b, "Civilian")
				local seen = nil
				world.Faction.FactionChanged:Connect(function(who, newFaction, oldFaction, reason)
					seen = {
						newFaction = newFaction,
						oldFaction = oldFaction,
						reason = reason,
						getFaction = world.Faction.getFaction(who),
						attr = who:GetAttribute("Faction"),
						counts = world.Faction.getCounts(),
						seq = world.Faction.getSnapshot().Seq,
					}
				end)
				local seqBefore = world.Faction.getSnapshot().Seq
				world.removePlayer(a)
				isTrue(seen ~= nil, "이벤트 발화")
				isNil(seen.newFaction, "newFaction")
				eq(seen.oldFaction, "Civilian")
				eq(seen.reason, "Left")
				isNil(seen.getFaction, "발화 시점 getFaction")
				isNil(seen.attr, "발화 시점 Attribute")
				eq(seen.counts, countsWith({ Civilian = 1 }))
				eq(seen.seq, seqBefore + 1)
				eq(world.Faction.getCounts().Civilian, 1)
				isNil(world.Faction.getFaction(a), "이탈자 진영 없음")
			end
		)

		t.test(
			"이탈 처리는 한 번의 동기 구간에서 끝난다(핸들러의 첫 yield 전에 자리 반납이 반영)",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				world.select(player, "Civilian")
				world.Players.PlayerRemoving:Fire(player)
				isNil(world.Faction.getFaction(player), "발화 직후 getFaction")
				eq(world.Faction.getCounts().Civilian, 0, "발화 직후 집계")
				eq(world.yieldAttempts, 0)
				eq(#world.taskErrors, 0)
			end
		)

		t.test(
			"진영을 고르지 않고 나간 플레이어는 이벤트도 Seq 변화도 Attribute 쓰기도 없다",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				local fired = 0
				world.Faction.FactionChanged:Connect(function()
					fired += 1
				end)
				world.removePlayer(player)
				eq(fired, 0)
				eq(world.Faction.getSnapshot().Seq, 0)
				eq(#world.attrLog(player), 0)
			end
		)

		t.test("이탈로 반납된 자리를 다른 사람이 쓸 수 있다", function()
			local world = readyWorld({ config = smallConfig() })
			local a = world.addPlayer("A")
			local b = world.addPlayer("B")
			world.select(a, "Monster")
			local ok, code = world.select(b, "Monster")
			isFalse(ok)
			eq(code, "Full")
			world.removePlayer(a)
			world.advance(2)
			local ok2, code2 = world.select(b, "Monster")
			isTrue(ok2)
			eq(code2, "Ok")
			eq(world.Faction.getCounts(), countsWith({ Monster = 1 }))
		end)

		t.test(
			"이미 나가는 중(Parent == nil)인 플레이어의 요청은 받지 않아서 유령 자리가 생기지 않는다",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				world.removePlayer(player)
				local ok, code = world.select(player, "Military")
				isFalse(ok)
				eq(code, "Invalid")
				eq(world.Faction.getCounts(), zeroCounts())
				eq(world.Faction.getSnapshot().Seq, 0)
				isNil(world.Faction.getFaction(player))
			end
		)

		t.test(
			"방송: 같은 프레임의 여러 변경은 Heartbeat 에서 한 번만, 최신 스냅샷(Seq/Counts/Caps)으로 나간다",
			function()
				local world = readyWorld()
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				local c = world.addPlayer("C")
				world.select(a, "Military")
				world.select(b, "Military")
				world.select(c, "Civilian")
				eq(#world.broadcasts(), 0, "Heartbeat 전에는 방송 없음")
				world.heartbeat()
				local sent = world.broadcasts()
				eq(#sent, 1, "방송 횟수")
				isTrue(sent[1].all, "FireAllClients")
				eq(sent[1].args.n, 1)
				eq(
					sent[1].args[1],
					{ Seq = 3, Counts = countsWith({ Military = 2, Civilian = 1 }), Caps = expectedCaps() }
				)
				-- 변경이 없으면 시간이 지나도 다시 보내지 않는다
				world.advance(10)
				world.heartbeat()
				eq(#world.broadcasts(), 1)
			end
		)

		t.test(
			"방송 간격: 직전 방송 후 CountsBroadcastInterval 안의 변경은 모았다가 간격이 지나면 보낸다",
			function()
				local world = readyWorld()
				local interval = world.Config.Faction.CountsBroadcastInterval
				isTrue(interval > 0, "이 시험은 간격이 0 보다 큰 설정을 전제한다")
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				world.select(a, "Civilian")
				world.heartbeat() -- 첫 방송은 기다리지 않는다
				eq(#world.broadcasts(), 1)
				world.advance(interval * 0.25)
				world.select(b, "Monster")
				world.heartbeat() -- 간격 전 → 보류
				eq(#world.broadcasts(), 1, "간격 안에서는 보류")
				world.advance(interval * 0.5)
				world.heartbeat() -- 누적 0.75 간격 → 아직 보류
				eq(#world.broadcasts(), 1, "간격이 지나기 전에는 보류")
				world.advance(interval * 0.5)
				world.heartbeat() -- 누적 1.25 간격 → 전송
				local sent = world.broadcasts()
				eq(#sent, 2, "간격이 지나면 전송")
				eq(sent[2].args[1].Seq, 2)
				eq(sent[2].args[1].Counts, countsWith({ Monster = 1, Civilian = 1 }))
			end
		)

		t.test("이탈도 방송된다", function()
			local world = readyWorld()
			local player = world.addPlayer("A")
			world.select(player, "Monster")
			world.heartbeat()
			world.advance(10)
			world.removePlayer(player)
			world.heartbeat()
			local sent = world.broadcasts()
			eq(#sent, 2)
			eq(sent[2].args[1].Counts, zeroCounts())
			eq(sent[2].args[1].Seq, 2)
		end)

		t.test("Same/Full/Invalid 는 Seq 를 올리지도 방송을 예약하지도 않는다", function()
			local world = readyWorld({ config = smallConfig() })
			local a = world.addPlayer("A")
			local b = world.addPlayer("B")
			world.select(a, "Monster")
			world.heartbeat()
			eq(#world.broadcasts(), 1)
			world.advance(10)
			world.select(a, "Monster") -- Same
			world.select(b, "Monster") -- Full
			world.select(b, "Nope") -- Invalid
			world.heartbeat()
			eq(#world.broadcasts(), 1, "새 방송 없음")
			eq(world.Faction.getSnapshot().Seq, 1)
		end)

		t.test(
			"getSnapshot / getCounts / getCaps 는 복사본이다(바꿔도 서비스 상태에 영향 없음)",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				world.select(player, "Monster")
				local cap = world.Faction.getCaps().Monster
				local counts = world.Faction.getCounts()
				counts.Monster = 99
				local caps = world.Faction.getCaps()
				caps.Monster = 99
				local snapshot = world.Faction.getSnapshot()
				snapshot.Counts.Monster = 99
				snapshot.Caps.Monster = 99
				snapshot.Seq = 99
				eq(world.Faction.getCounts().Monster, 1)
				eq(world.Faction.getCaps().Monster, cap)
				eq(world.Faction.getSnapshot().Seq, 1)
				eq(world.Faction.getSnapshot().Counts.Monster, 1)
				eq(world.Faction.getSnapshot().Caps.Monster, cap)
			end
		)

		t.test("방송 페이로드도 서비스 상태와 분리된 복사본이다", function()
			local world = readyWorld()
			local player = world.addPlayer("A")
			world.select(player, "Monster")
			world.heartbeat()
			local payload = world.broadcasts()[1].args[1]
			payload.Counts.Monster = 77
			eq(world.Faction.getCounts().Monster, 1)
		end)

		t.test("Faction.GetState 는 getSnapshot() 과 같은 값을 돌려주고 인자를 무시한다", function()
			local world = readyWorld()
			local player = world.addPlayer("A")
			world.select(player, "Civilian")
			local snapshot = world.invoke(player, REMOTE_GET_STATE, "무시되는 인자", 123)
			eq(snapshot, world.Faction.getSnapshot())
			eq(snapshot.Seq, 1)
		end)

		t.test(
			"getPlayersIn: 접속 순서대로 해당 진영만, 나간 사람 제외, 알 수 없는 진영은 빈 배열",
			function()
				local world = readyWorld()
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				local c = world.addPlayer("C")
				local d = world.addPlayer("D") -- 진영을 고르지 않는다
				world.select(c, "Military")
				world.select(a, "Military")
				world.select(b, "Civilian")
				eq(world.Faction.getPlayersIn("Military"), { a, c }, "군대(접속 순서 a, c)")
				eq(world.Faction.getPlayersIn("Civilian"), { b })
				eq(world.Faction.getPlayersIn("Monster"), {})
				eq(world.Faction.getPlayersIn("Alien"), {})
				eq(
					world.Faction.getPlayersIn(nil),
					{},
					"nil 진영(오타 등)이 미선택자 전부를 돌려주면 안 된다"
				)
				world.removePlayer(a)
				eq(world.Faction.getPlayersIn("Military"), { c })
				isNil(world.Faction.getFaction(d), "미선택자")
			end
		)

		t.test("isFull: 가득 차면 true, 알 수 없는 진영도 true(들어갈 수 없으므로)", function()
			local world = readyWorld({ config = smallConfig() })
			isFalse(world.Faction.isFull("Monster"))
			world.select(world.addPlayer("A"), "Monster")
			isTrue(world.Faction.isFull("Monster"))
			isTrue(world.Faction.isFull("Alien"))
		end)

		t.test(
			"괴수 상한이 최대 인원보다 크면 최대 인원으로 제한되고 인간 상한은 0 (서비스가 Config 를 올바르게 넘긴다)",
			function()
				local world = readyWorld({
					config = {
						Game = function(section)
							section.MaxPlayers = 3
						end,
						Faction = function(section)
							section.MonsterCap = 50
						end,
					},
				})
				eq(world.Faction.getCaps(), { Monster = 3, Military = 0, Civilian = 0 })
				local ok, code = world.select(world.addPlayer("A"), "Military")
				isFalse(ok)
				eq(code, "Full")
			end
		)

		t.test("나누어떨어지지 않으면 내림한다(최대 91명, 괴수 10 → 40/40, D-010)", function()
			local world = readyWorld({
				config = {
					Game = function(section)
						section.MaxPlayers = 91
					end,
					Faction = function(section)
						section.MonsterCap = 10
					end,
				},
			})
			eq(world.Faction.getCaps(), { Monster = 10, Military = 40, Civilian = 40 })
		end)

		t.test(
			"FactionChanged 핸들러의 오류가 선택 처리를 막지 않는다(핸들러는 격리되어 실행)",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				local reached = false
				world.Faction.FactionChanged:Connect(function()
					error("핸들러 오류(의도)")
				end)
				world.Faction.FactionChanged:Connect(function()
					reached = true
				end)
				local ok, code = world.select(player, "Monster")
				isTrue(ok)
				eq(code, "Ok")
				isTrue(reached, "다른 핸들러는 실행")
				eq(#world.taskErrors, 1, "오류는 격리되어 보고만 된다")
				eq(world.Faction.getFaction(player), "Monster")
			end
		)

		t.test(
			"FactionChanged 핸들러가 yield 해도 요청 처리는 막히지 않는다(world.invoke 가 서버 콜백의 yield 를 오류로 잡는다)",
			function()
				local world = readyWorld()
				local player = world.addPlayer("A")
				local resumedAfterYield = false
				world.Faction.FactionChanged:Connect(function()
					world.task.wait(1) -- 이 핸들러 스레드만 멈춘다
					resumedAfterYield = true
				end)
				local ok, code = world.select(player, "Monster")
				isTrue(ok)
				eq(code, "Ok")
				isFalse(resumedAfterYield)
				eq(world.yieldAttempts, 1)
			end
		)

		t.test("Init 을 다시 불러도 연결이 겹치지 않는다(Left 도 방송도 한 번만)", function()
			local world = readyWorld()
			isNil(world.init(), "재 Init")
			local player = world.addPlayer("A")
			world.select(player, "Monster")
			local lefts = 0
			world.Faction.FactionChanged:Connect(function(_, newFaction)
				if newFaction == nil then
					lefts += 1
				end
			end)
			world.removePlayer(player)
			eq(lefts, 1, "Left 는 한 번만")
			world.heartbeat()
			eq(#world.broadcasts(), 1, "방송도 한 번만")
		end)

		t.test(
			"무작위로 선택·전환·이탈해도 집계가 실제 할당과 일치하고 상한을 넘지 않으며 Seq 는 줄지 않는다",
			function()
				local world = readyWorld()
				local factions = Factions.List
				local players = {}
				for i = 1, GameConfig.MaxPlayers do
					table.insert(players, world.addPlayer("P" .. i))
				end
				-- Park–Miller 난수(Lune 에는 Roblox 의 Random 이 없다). 값은 정수 범위 안에서 정확하다.
				local seed = 12345
				local function nextInteger(low, high)
					seed = (seed * 48271) % 2147483647
					return low + (seed % (high - low + 1))
				end
				local expected = {}
				local caps = world.Faction.getCaps()
				local lastSeq = 0
				for step = 1, 3000 do
					world.advance(5) -- 레이트 리밋이 시험을 방해하지 않게 매 단계 시간을 흘린다
					local player = players[nextInteger(1, #players)]
					if player.Parent ~= nil and nextInteger(1, 20) == 1 then
						world.removePlayer(player)
						expected[player] = nil
					elseif player.Parent ~= nil then
						local target = factions[nextInteger(1, #factions)]
						local ok = world.select(player, target)
						if ok then
							expected[player] = target
						end
					end
					local counts = zeroCounts()
					for _, faction in expected do
						counts[faction] += 1
					end
					eq(world.Faction.getCounts(), counts, "step " .. step .. " 집계")
					for faction, cap in caps do
						isTrue(counts[faction] <= cap, "step " .. step .. " 상한 초과 " .. faction)
					end
					local seq = world.Faction.getSnapshot().Seq
					isTrue(seq >= lastSeq, "Seq 단조 증가")
					lastSeq = seq
					if step % 250 == 0 then
						for _, who in players do
							eq(world.Faction.getFaction(who), expected[who], "getFaction " .. who.Name)
							if who.Parent ~= nil then
								eq(who:GetAttribute("Faction"), expected[who], "Attribute " .. who.Name)
							end
						end
					end
				end
				eq(#world.taskErrors, 0, "격리된 핸들러 오류 없음")
			end
		)

		t.test("사양: 괴수 상한이 차면 다음 괴수 요청은 Full, 군대로 가면 성공", function()
			local world = readyWorld()
			local monsterCap = world.Faction.getCaps().Monster
			for i = 1, monsterCap do
				isTrue((world.select(world.addPlayer("Mon" .. i), "Monster")), "괴수 " .. i)
			end
			local extra = world.addPlayer("Extra")
			local ok, code = world.select(extra, "Monster")
			isFalse(ok)
			eq(code, "Full")
			world.advance(2)
			local ok2, code2 = world.select(extra, "Military")
			isTrue(ok2)
			eq(code2, "Ok")
			eq(world.Faction.getCounts(), countsWith({ Monster = monsterCap, Military = 1 }))
		end)
	end)

	----------------------------------------------------------------------
	-- RelationService
	----------------------------------------------------------------------
	t.describe("RelationService", function()
		t.test("이름과 Priority 가 계약대로다", function()
			local world = ServiceWorld.new()
			eq(world.Relation.Name, "RelationService")
			eq(world.Relation.Priority, 25)
		end)

		t.test(
			"괴수↔인간: 데미지 가능(같은 클랜이어도), 괴수↔괴수: 항상 데미지 없음, 인간↔인간: 가능 · 같은 클랜이면 없음",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				-- 클랜 판정 없음(기본: 같은 클랜 아님)
				isFalse(world.Relation.canDamage(p.mon1, p.mon2), "괴수→괴수")
				isTrue(world.Relation.canDamage(p.mon1, p.mil1), "괴수→군인")
				isTrue(world.Relation.canDamage(p.mil1, p.mon1), "군인→괴수")
				isTrue(world.Relation.canDamage(p.mon1, p.civ1), "괴수→민간인")
				isTrue(world.Relation.canDamage(p.civ1, p.mon1), "민간인→괴수")
				isTrue(world.Relation.canDamage(p.mil1, p.mil2), "군인→군인")
				isTrue(world.Relation.canDamage(p.civ1, p.civ2), "민간인→민간인")
				isTrue(world.Relation.canDamage(p.mil1, p.civ1), "군인→민간인")
				isTrue(world.Relation.canDamage(p.civ1, p.mil1), "민간인→군인")

				-- 모두 같은 클랜이라고 답하는 판정 함수
				world.Relation.setClanResolver(function()
					return true
				end)
				isFalse(world.Relation.canDamage(p.mon1, p.mon2), "괴수→괴수(같은 클랜)")
				isTrue(world.Relation.canDamage(p.mon1, p.mil1), "괴수→군인(같은 클랜이어도 데미지)")
				isTrue(world.Relation.canDamage(p.mil1, p.mon1), "군인→괴수(같은 클랜이어도 데미지)")
				isTrue(world.Relation.canDamage(p.civ1, p.mon1), "민간인→괴수(같은 클랜이어도 데미지)")
				isFalse(world.Relation.canDamage(p.mil1, p.mil2), "군인→군인(같은 클랜)")
				isFalse(world.Relation.canDamage(p.civ1, p.civ2), "민간인→민간인(같은 클랜)")
				isFalse(world.Relation.canDamage(p.mil1, p.civ1), "군인→민간인(같은 클랜)")
				isFalse(world.Relation.canDamage(p.civ1, p.mil1), "민간인→군인(같은 클랜)")
			end
		)

		t.test(
			"canDamage: 자기 자신은 항상 false, 진영 미선택은 어느 쪽이든 false, nil 인자도 false",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				isFalse(world.Relation.canDamage(p.mil1, p.mil1), "자기 자신(군인)")
				isFalse(world.Relation.canDamage(p.mon1, p.mon1), "자기 자신(괴수)")
				isFalse(world.Relation.canDamage(p.none, p.none), "미선택 자기 자신")
				isFalse(world.Relation.canDamage(p.none, p.mon1), "미선택 → 괴수")
				isFalse(world.Relation.canDamage(p.mon1, p.none), "괴수 → 미선택")
				isFalse(world.Relation.canDamage(p.none, p.civ1), "미선택 → 민간인")
				isFalse(world.Relation.canDamage(nil, p.civ1), "nil 공격자")
				isFalse(world.Relation.canDamage(p.civ1, nil), "nil 피해자")
				isFalse(world.Relation.canDamage(nil, nil), "둘 다 nil")
			end
		)

		t.test(
			"자기 자신이 false 인 것은 표와 무관하다(표에서 인간끼리 클랜 보호를 꺼도 자기 자신은 false)",
			function()
				local world = readyWorld({
					config = {
						Relation = function(section)
							for _, row in section.Matrix do
								for _, cell in row do
									cell.ClanProtected = false
								end
							end
						end,
					},
				})
				local p = setupMixed(world)
				world.Relation.setClanResolver(function()
					return true
				end)
				isFalse(world.Relation.canDamage(p.mil1, p.mil1), "자기 자신")
				isTrue(
					world.Relation.canDamage(p.mil1, p.mil2),
					"표에서 보호를 껐으므로 같은 클랜이어도 가능"
				)
			end
		)

		t.test("진영 전환·이탈이 판정에 즉시 반영된다", function()
			local world = readyWorld()
			local p = setupMixed(world)
			isFalse(world.Relation.isEnemy(p.civ1, p.civ2))
			isTrue(world.Relation.canDamage(p.civ1, p.civ2))
			world.advance(5)
			world.select(p.civ2, "Monster") -- 민간인 → 괴수
			isTrue(world.Relation.isEnemy(p.civ1, p.civ2), "이제 적")
			isTrue(world.Relation.canDamage(p.civ1, p.civ2))
			isTrue(world.Relation.canDamage(p.civ2, p.civ1))
			isFalse(world.Relation.canDamage(p.civ2, p.mon1), "괴수끼리")
			world.removePlayer(p.mon1)
			isFalse(world.Relation.canDamage(p.civ1, p.mon1), "이탈자")
		end)

		t.test(
			"isEnemy: 괴수↔인간은 양방향 적, 인간끼리·괴수끼리는 적이 아님(D-014), 자기 자신·미선택·nil 은 false",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				isTrue(world.Relation.isEnemy(p.mon1, p.mil1))
				isTrue(world.Relation.isEnemy(p.mil1, p.mon1))
				isTrue(world.Relation.isEnemy(p.mon1, p.civ1))
				isTrue(world.Relation.isEnemy(p.civ1, p.mon1))
				isFalse(world.Relation.isEnemy(p.mon1, p.mon2))
				isFalse(world.Relation.isEnemy(p.mil1, p.mil2))
				isFalse(world.Relation.isEnemy(p.civ1, p.civ2))
				isFalse(
					world.Relation.isEnemy(p.mil1, p.civ1),
					"군인↔민간인은 공격 가능하지만 적은 아니다"
				)
				isFalse(world.Relation.isEnemy(p.civ1, p.mil1))
				isFalse(world.Relation.isEnemy(p.mon1, p.mon1), "자기 자신")
				isFalse(world.Relation.isEnemy(p.none, p.mon1))
				isFalse(world.Relation.isEnemy(p.mon1, p.none))
				isFalse(world.Relation.isEnemy(nil, p.mon1))
				-- 클랜과 무관
				world.Relation.setClanResolver(function()
					return true
				end)
				isTrue(world.Relation.isEnemy(p.mon1, p.mil1), "같은 클랜이라고 답해도 적")
			end
		)

		t.test(
			"isEnemy: 자기 자신은 표와 무관하게 false(표에서 군대끼리 IsEnemy 를 켜도 본인은 본인의 적이 아니다)",
			function()
				local world = readyWorld({
					config = {
						Relation = function(section)
							section.Matrix.Military.Military.IsEnemy = true
						end,
					},
				})
				local p = setupMixed(world)
				isTrue(world.Relation.isEnemy(p.mil1, p.mil2), "표에서 켰으므로 다른 군인은 적")
				isFalse(world.Relation.isEnemy(p.mil1, p.mil1), "자기 자신")
			end
		)

		t.test(
			"canDamageFaction / isEnemyFaction: 표 그대로, nil·알 수 없는 진영은 false, sameClan 이 불리언이 아니면 같은 클랜 아님",
			function()
				local world = readyWorld()
				local relation = world.Relation
				isFalse(relation.canDamageFaction("Monster", "Monster", false))
				isFalse(relation.canDamageFaction("Monster", "Monster", true))
				isTrue(relation.canDamageFaction("Monster", "Military", true))
				isTrue(relation.canDamageFaction("Military", "Civilian", false))
				isFalse(relation.canDamageFaction("Military", "Civilian", true))
				isFalse(relation.canDamageFaction("Civilian", "Civilian", true))
				isTrue(relation.canDamageFaction("Civilian", "Civilian", false))
				isFalse(relation.canDamageFaction(nil, "Monster", false))
				isFalse(relation.canDamageFaction("Monster", nil, false))
				isFalse(relation.canDamageFaction("Alien", "Monster", false))
				isFalse(relation.canDamageFaction("Monster", "Alien", false))
				isFalse(relation.canDamageFaction("monster", "Military", false), "대소문자 구분")
				-- 불리언이 아닌 sameClan 은 "같은 클랜 아님"으로 본다(truthy 문자열도 같은 클랜으로 치지 않는다)
				isTrue(relation.canDamageFaction("Military", "Military", nil))
				isTrue(relation.canDamageFaction("Military", "Military", "yes"))
				isTrue(relation.isEnemyFaction("Monster", "Civilian"))
				isTrue(relation.isEnemyFaction("Civilian", "Monster"))
				isFalse(relation.isEnemyFaction("Military", "Civilian"))
				isFalse(relation.isEnemyFaction("Monster", "Monster"))
				isFalse(relation.isEnemyFaction(nil, nil))
				isFalse(relation.isEnemyFaction("Alien", "Monster"))
			end
		)

		t.test(
			"진영 쌍 전체 × sameClan 이 사양 문장과 일치한다(표와 독립적으로 계산)",
			function()
				local world = readyWorld()
				for _, attacker in Factions.List do
					for _, victim in Factions.List do
						for _, sameClan in { false, true } do
							local expectedDamage
							if attacker == "Monster" and victim == "Monster" then
								expectedDamage = false -- 괴수↔괴수: 항상 데미지 없음
							elseif attacker == "Monster" or victim == "Monster" then
								expectedDamage = true -- 괴수↔인간: 적
							else
								expectedDamage = not sameClan -- 인간↔인간: 공격 가능, 같은 클랜이면 없음
							end
							eq(
								world.Relation.canDamageFaction(attacker, victim, sameClan),
								expectedDamage,
								string.format("%s→%s sameClan=%s", attacker, victim, tostring(sameClan))
							)
						end
						local expectedEnemy = (attacker == "Monster") ~= (victim == "Monster")
						eq(
							world.Relation.isEnemyFaction(attacker, victim),
							expectedEnemy,
							string.format("적 %s→%s", attacker, victim)
						)
					end
				end
			end
		)

		t.test(
			"areSameClan: 같은 플레이어면 true(판정 함수 없이도 · 판정 함수를 부르지 않고), 판정 함수가 없으면 false",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				isTrue(world.Relation.areSameClan(p.mil1, p.mil1))
				isFalse(world.Relation.areSameClan(p.mil1, p.mil2))
				isFalse(world.Relation.areSameClan(nil, nil), "nil 은 같은 플레이어로 치지 않는다")
				isFalse(world.Relation.areSameClan(p.mil1, nil))
				local calls = 0
				world.Relation.setClanResolver(function()
					calls += 1
					return true
				end)
				isTrue(world.Relation.areSameClan(p.mil1, p.mil1))
				eq(calls, 0, "같은 플레이어면 판정 함수를 부르지 않는다")
			end
		)

		t.test("areSameClan: 판정 함수의 답을 그대로 쓰고 (a, b) 순서로 호출한다", function()
			local world = readyWorld()
			local p = setupMixed(world)
			local seenArgs = nil
			world.Relation.setClanResolver(function(a, b)
				seenArgs = { a, b }
				return a == p.mil1 and b == p.civ1
			end)
			isTrue(world.Relation.areSameClan(p.mil1, p.civ1))
			isTrue(seenArgs[1] == p.mil1 and seenArgs[2] == p.civ1, "인자 순서")
			isFalse(world.Relation.areSameClan(p.civ1, p.mil1))
		end)

		t.test(
			"판정 함수의 오류는 false + 경고(D-017), 같은 문제는 연속해서 한 번만 경고하고 데미지 판정은 계속된다",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				world.Relation.setClanResolver(function()
					error("클랜 조회 실패(의도)", 0)
				end)
				isFalse(world.Relation.areSameClan(p.mil1, p.mil2))
				isTrue(world.warned("클랜 조회 실패(의도)"), "경고 로그에 원인이 남는다")
				local warnCount = #world.warnings
				for _ = 1, 50 do
					isFalse(world.Relation.areSameClan(p.mil1, p.mil2))
				end
				eq(#world.warnings, warnCount, "같은 오류는 반복해서 찍지 않는다")
				-- 피해를 막지 않는 쪽: 같은 클랜 아님으로 처리 → 인간끼리 데미지 가능
				isTrue(world.Relation.canDamage(p.mil1, p.mil2))
				-- 다른 종류의 문제는 다시 경고한다
				world.Relation.setClanResolver(function()
					return "yes"
				end)
				isFalse(world.Relation.areSameClan(p.mil1, p.mil2))
				eq(#world.warnings, warnCount + 1, "다른 문제는 새로 경고")
			end
		)

		t.test(
			"판정 함수의 비불리언 결과(nil·숫자·문자열·테이블)는 모두 false + 경고",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				for _, bad in { "nil", 1, "참", {} } do
					world.Relation.setClanResolver(function()
						if bad == "nil" then
							return nil
						end
						return bad
					end)
					local before = #world.warnings
					isFalse(world.Relation.areSameClan(p.mil1, p.mil2), "결과 " .. pretty(bad))
					eq(#world.warnings, before + 1, "경고 1건: " .. pretty(bad))
				end
			end
		)

		t.test(
			"setClanResolver: 마지막 등록이 이기고, nil 이면 기본(항상 false)으로 되돌린다",
			function()
				local world = readyWorld()
				local p = setupMixed(world)
				world.Relation.setClanResolver(function()
					return true
				end)
				isTrue(world.Relation.areSameClan(p.mil1, p.mil2))
				world.Relation.setClanResolver(function()
					return false
				end)
				isFalse(world.Relation.areSameClan(p.mil1, p.mil2), "마지막 등록이 이긴다")
				world.Relation.setClanResolver(function()
					return true
				end)
				isTrue(world.Relation.areSameClan(p.mil1, p.mil2))
				world.Relation.setClanResolver(nil)
				isFalse(world.Relation.areSameClan(p.mil1, p.mil2), "nil 이면 기본(항상 false)")
				isTrue(world.Relation.canDamage(p.mil1, p.mil2), "기본이면 인간끼리 데미지 가능")
			end
		)

		t.test(
			"setClanResolver: 함수도 nil 도 아니면 즉시 오류(잘못된 호출을 빨리 드러낸다)",
			function()
				local world = readyWorld()
				throws(function()
					world.Relation.setClanResolver("not a function")
				end, "함수 또는 nil")
				throws(function()
					world.Relation.setClanResolver(42)
				end, "함수 또는 nil")
			end
		)

		t.test(
			"Init 이전에 등록한 판정 함수가 Init 으로 지워지지 않는다(2단계가 먼저 등록해도 안전)",
			function()
				local world = ServiceWorld.new()
				world.Relation.setClanResolver(function()
					return true
				end)
				isNil(world.init(), "Init")
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				world.select(a, "Military")
				world.select(b, "Military")
				isTrue(world.Relation.areSameClan(a, b), "Init 후에도 등록 유지")
				isFalse(world.Relation.canDamage(a, b))
			end
		)

		t.test(
			"Init 전에 플레이어 판정을 부르면 오류, 진영 인자를 직접 받는 함수는 FactionService 없이도 동작",
			function()
				local world = ServiceWorld.new()
				local a = world.addPlayer("A")
				local b = world.addPlayer("B")
				throws(function()
					world.Relation.canDamage(a, b)
				end, "Init")
				throws(function()
					world.Relation.isEnemy(a, b)
				end, "Init")
				isTrue(world.Relation.canDamageFaction("Monster", "Civilian", false))
				isTrue(world.Relation.isEnemyFaction("Monster", "Civilian"))
			end
		)

		t.test("Init: FactionService 가 ctx.Services 에 없으면 오류로 알린다", function()
			local world = ServiceWorld.new({ omitFactionServiceInCtx = true })
			local err = world.init()
			isTrue(err ~= nil and string.find(err, "FactionService", 1, true) ~= nil, "오류: " .. tostring(err))
		end)

		t.test("Init: 피아 표가 올바르지 않으면 시작할 때 오류로 알린다", function()
			local world = ServiceWorld.new({
				config = {
					Relation = function(section)
						section.Matrix.Military.Military.IsEnemy = "no" -- boolean 이 아니다
					end,
				},
			})
			local err = world.init()
			isTrue(err ~= nil and string.find(err, "Matrix", 1, true) ~= nil, "오류: " .. tostring(err))
		end)

		t.test("Init: 올바른 기본 표는 통과한다", function()
			isNil(ServiceWorld.new().init())
		end)
	end)
end
