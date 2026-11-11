--!nonstrict
-- 13-가 PerfController 시뮬레이션 스펙(진짜 PerfController·PerfReport 소스 + 가짜 Stats·가짜 Workspace 폴더, D-020). 계약: docs/stages/stage-12-13.md §3.5·§6·§7.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고" / 계약: "[PERF] 한 줄·Debug 로 켜짐·기본 꺼짐"(ClientLog) ·
--   "꺼짐이면 연결 0" · 한 줄 필드(t quality frameAvgMs frameMaxMs frameP95Ms slow primitives instances memMb recvKbps debrisParts) · "경고는 예산 비율이 Levels.Warn 이상일 때만" ·
--   "모바일이면 ClientFrameMobileAvgMs 로 비교". 서버와 통신하지 않는다(리모트 없음).
-- 확인하지 못하는 것: 실제 프레임 시간·Stats 값 → 사용자 확인 목록(Studio 에서 [PERF] 로그 수집).
local PerfWorld = require("../../support/PerfWorld")

return function(t)
	local expect = t.expect
	local PERF = t.load("shared/Config/Perf")

	local INTERVAL = 2 -- 시험용 로그 간격(초, 시험 값)

	local function newWorld(opts)
		opts = opts or {}
		local userPatch = opts.config
		opts.config = function(config)
			config.Perf.Client.LogIntervalSeconds = INTERVAL
			if userPatch ~= nil then
				userPatch(config)
			end
		end
		if opts.clientLog == nil then
			opts.clientLog = true
		end
		local world = PerfWorld.newClient(opts)
		world.boot()
		return world
	end

	local function parse(line)
		local body = string.match(line, "%[PERF%] client (.*)$")
		local keys, values = {}, {}
		for key, value in string.gmatch(body, "(%S+)=(%S+)") do
			table.insert(keys, key)
			values[key] = value
		end
		return keys, values
	end

	t.describe("기본 꺼짐: Config.Debug.Perf.ClientLog == false", function()
		t.test("Init·Start 가 Heartbeat 연결을 만들지 않고 로그도 없다", function()
			local world = newWorld({ clientLog = false })
			expect(world.controller.isEnabled()).toBe(false)
			expect(world.heartbeatConnections()).toBe(0)
			world.step(INTERVAL * 5)
			expect(#world.perfLines()).toBe(0)
		end)

		t.test("꺼져 있어도 getReport 는 부르는 즉시 집계한다", function()
			local world = newWorld({
				clientLog = false,
				quality = "Medium",
				stats = { PrimitivesCount = 70, InstanceCount = 80, MemoryMb = 90, DataReceiveKbps = 12 },
				debris = { DebrisFx = 3, CombatFx = 2 },
			})
			local report = world.controller.getReport()
			expect(report.Enabled).toBe(false)
			expect(report.Quality).toBe("Medium")
			expect(report.Stats.Primitives).toBe(70)
			expect(report.Stats.RecvKbps).toBe(12)
			expect(report.DebrisParts).toBe(5)
		end)
	end)

	t.describe("켜짐: [PERF] 한 줄", function()
		t.test("Heartbeat 연결이 하나이고 Init 을 다시 불러도 겹치지 않는다", function()
			local world = newWorld()
			expect(world.controller.isEnabled()).toBe(true)
			expect(world.heartbeatConnections()).toBe(1)
			world.controller.Init(world.ctx)
			expect(world.heartbeatConnections()).toBe(1)
		end)

		t.test(
			"간격마다 한 줄, 개행 없음, 필드가 계약 순서(Config.Perf.LogFields.Client)다",
			function()
				local world = newWorld({
					quality = "Low",
					stats = { PrimitivesCount = 1234, InstanceCount = 5678, MemoryMb = 250, DataReceiveKbps = 31.5 },
					debris = { DebrisFx = 4, ProjectileFx = 6 },
				})
				world.step(INTERVAL - 0.5)
				expect(#world.perfLines()).toBe(0)
				world.step(1)
				expect(#world.perfLines()).toBe(1)
				local line = world.perfLines()[1]
				expect(string.find(line, "\n", 1, true)).toBeNil()
				local keys, values = parse(line)
				expect(keys).toEqual(PERF.LogFields.Client)
				expect(values.quality).toBe("Low")
				expect(values.primitives).toBe("1234")
				expect(values.instances).toBe("5678")
				expect(values.memMb).toBe("250")
				expect(values.recvKbps).toBe("31.50")
				expect(values.debrisParts).toBe("10")
				world.step(INTERVAL)
				expect(#world.perfLines()).toBe(2)
			end
		)

		t.test("프레임 시간(ms) 평균·최대·P95·느린 프레임 수를 잰다", function()
			local world = newWorld()
			world.step(INTERVAL - 0.3, 1 / 60) -- 평균 16.67 ms 프레임
			world.step(0.1, 0.1) -- 100 ms 프레임 하나(느림: SlowFrameMs 초과)
			world.step(0.3, 1 / 60)
			local _, values = parse(world.perfLines()[1])
			expect(tonumber(values.frameAvgMs)).toBeGreaterThan(16)
			expect(tonumber(values.frameMaxMs)).toBeNear(100, 0.01)
			expect(tonumber(values.frameP95Ms)).toBeNear(1000 / 60, 0.1)
			expect(values.slow).toBe("1")
		end)

		t.test("창이 지나면 표본을 비운다: 다음 줄은 새 창의 값만 담는다", function()
			local world = newWorld()
			world.step(INTERVAL, 0.5) -- 500 ms 프레임 4개로 첫 창을 정확히 채운다(첫 줄이 나온다)
			expect(#world.perfLines()).toBe(1)
			world.step(INTERVAL + 0.5, 1 / 60)
			local second = world.perfLines()[2]
			local _, values = parse(second)
			expect(tonumber(values.frameMaxMs)).toBeLessThan(40)
		end)

		t.test("QualityController 가 없으면 None, getLevel 이 실패해도 한 줄은 나온다", function()
			local none = newWorld()
			none.step(INTERVAL + 0.5)
			expect(select(2, parse(none.perfLines()[1])).quality).toBe("None")
			local broken = newWorld({ qualityFails = true })
			broken.step(INTERVAL + 0.5)
			expect(#broken.perfLines()).toBe(1)
			expect(select(2, parse(broken.perfLines()[1])).quality).toBe("None")
		end)

		t.test("Stats 가 없어도(실패 경로) 0 으로 한 줄을 남긴다", function()
			local world = newWorld({ noStats = true })
			world.step(INTERVAL + 0.5)
			local _, values = parse(world.perfLines()[1])
			expect(values.primitives).toBe("0")
			expect(values.recvKbps).toBe("0")
		end)

		t.test("잔해 폴더가 없으면 0 이다", function()
			local world = newWorld()
			world.step(INTERVAL + 0.5)
			expect(select(2, parse(world.perfLines()[1])).debrisParts).toBe("0")
		end)
	end)

	t.describe("경고: 예산 비율이 Levels.Warn 이상일 때만", function()
		t.test("예산 안이면 경고가 없다", function()
			local world = newWorld({ stats = { MemoryMb = 10 }, debris = { DebrisFx = 1 } })
			world.step(INTERVAL + 0.5, 0.01) -- 100fps: 60fps(16.7 ms)는 PC 예산 20 ms 의 83% 라 Warn(0.7) 이상이다
			expect(#world.messages("Warn")).toBe(0)
		end)

		t.test("메모리·잔해가 예산을 넘으면 [초과] 줄이 경고로 나온다", function()
			local world = newWorld({
				stats = { MemoryMb = PERF.Budgets.ClientMemoryMb * 2 },
				debris = { DebrisFx = PERF.Budgets.ClientDebrisParts + 1 },
			})
			world.step(INTERVAL + 0.5)
			local text = table.concat(world.messages("Warn"), "\n")
			expect(string.find(text, "[초과]", 1, true)).never.toBeNil()
			expect(string.find(text, "클라이언트 메모리", 1, true)).never.toBeNil()
			expect(string.find(text, "클라이언트 잔해", 1, true)).never.toBeNil()
		end)

		t.test(
			"평균 프레임 예산: PC 는 ClientFrameAvgMs, 모바일은 ClientFrameMobileAvgMs 로 비교한다",
			function()
				-- 20 ms 프레임(= 50fps): PC 예산 20 ms 에 도달(초과), 모바일 예산 33.3 ms 의 60%
				local pc = newWorld()
				pc.step(INTERVAL + 0.5, 0.02)
				expect(#pc.messages("Warn")).toBeGreaterThan(0)
				local mobile = newWorld({ touchOnly = true })
				mobile.step(INTERVAL + 0.5, 0.02)
				local text = table.concat(mobile.messages("Warn"), "\n")
				expect(string.find(text, "평균", 1, true)).toBeNil()
			end
		)
	end)
end
