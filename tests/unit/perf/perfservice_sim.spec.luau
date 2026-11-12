--!nonstrict
-- 13-가 PerfService 시뮬레이션 스펙(진짜 PerfService 소스 + 가짜 Stats·가짜 서비스 카운터, D-020). 계약: docs/stages/stage-12-13.md §3.5·§6·§7, 결정 D-303~D-312.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고" / 계약: "[PERF] 한 줄·Debug 로 켜짐·기본 꺼짐" ·
--   "Config.Debug.Perf.ServerLog == false 면 Init/Start 가 연결을 하나도 만들지 않고 끝난다" · "Heartbeat 연결 하나" · "서비스 카운터 pcall(없는 서비스·함수는 건너뜀)" ·
--   "경고: 예산 비율이 Levels.Warn 이상일 때만" · "파트 수: 정적(맵·건물)은 맵 준비 때 한 번, 동적(조각·차량·건설물)은 태그 목록" · "기타 = max(0, Stats.PrimitivesCount - 합)".
-- 확인하지 못하는 것: 실제 Stats 값·실제 엔진 프레임 시간 → PROGRESS.md 의 사용자 확인 목록(Studio 에서 [PERF] 로그 수집).
local PerfWorld = require("../../support/PerfWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local PERF = t.load("shared/Config/Perf")

	local INTERVAL = 2 -- 시험용 로그 간격(초). Config.Perf.Server.LogIntervalSeconds 를 이 값으로 덮어쓴다(시험 값, 게임 수치 아님)
	local PART_INTERVAL = 1 -- 시험용 파트 수 재계산 간격(초)

	local function fastConfig(extra)
		return {
			Perf = function(section)
				section.Server.LogIntervalSeconds = INTERVAL
				section.Server.PartCountIntervalSeconds = PART_INTERVAL
				if extra ~= nil then
					extra(section)
				end
			end,
		}
	end

	-- opts = PerfWorld.newServer 옵션 + { perf = Perf 섹션 고치는 함수 }
	local function newWorld(opts)
		opts = opts or {}
		opts.config = fastConfig(opts.perf)
		opts.serverLog = opts.serverLog ~= false
		local world = PerfWorld.newServer(opts)
		world.boot()
		return world
	end

	-- "[Kaiju][Info][Perf] [PERF] server t=1 ..." → 키 목록(순서)과 값 표
	local function parse(line)
		local body = string.match(line, "%[PERF%] server (.*)$") or string.match(line, "%[PERF%] client (.*)$")
		local keys, values = {}, {}
		for key, value in string.gmatch(body, "(%S+)=(%S+)") do
			table.insert(keys, key)
			values[key] = value
		end
		return keys, values
	end

	local function addTagged(world, tag, className, parent)
		local instance = world.newInstance(className or "Part", "X")
		instance.Parent = parent or world.workspace
		instance:AddTag(tag)
		return instance
	end

	t.describe("기본 꺼짐: Config.Debug.Perf.ServerLog == false", function()
		t.test("라이브 기본 설정은 꺼져 있다", function()
			local Debug = t.load("shared/Config/Debug")
			expect(Debug.Perf.ServerLog).toBe(false)
			expect(Debug.Perf.ClientLog).toBe(false)
			expect(Debug.Uptime.Enabled).toBe(false)
		end)

		t.test("UPTIME은 PERF와 독립적으로 켜고 설정한 간격에 기록한다", function()
			local world = PerfWorld.newServer({
				config = {
					Debug = function(section)
						section.Uptime.Enabled = true
						section.Uptime.IntervalSeconds = 1
					end,
				},
				stats = { PrimitivesCount = 17, InstanceCount = 23, MemoryMb = 54.5 },
			})
			world.boot()
			expect(world.heartbeatConnections()).toBe(1)
			expect(world.perf.getUptimeSample()).toEqual({ Parts = 17, Instances = 23, MemoryMb = 54.5 })
			world.advance(0.5)
			local function count()
				local lines = 0
				for _, line in world.logs do
					if string.find(line, "[UPTIME]", 1, true) then
						lines += 1
					end
				end
				return lines
			end
			expect(count()).toBe(0)
			world.advance(1)
			expect(count()).toBe(1)
		end)

		t.test(
			"Init·Start 가 Heartbeat 연결을 하나도 만들지 않고 MapService.Ready 도 구독하지 않는다",
			function()
				local connects = 0
				local world = PerfWorld.newServer({
					config = fastConfig(),
					services = { "MapService" },
					overrides = {
						MapService = {
							Ready = {
								Connect = function()
									connects += 1
									return { Disconnect = function() end }
								end,
							},
							isReady = function()
								return true
							end,
						},
					},
				})
				world.boot()
				expect(world.perf.isEnabled()).toBe(false)
				expect(world.heartbeatConnections()).toBe(0)
				expect(connects).toBe(0)
				world.advance(INTERVAL * 5)
				expect(#world.perfLines()).toBe(0)
			end
		)

		t.test("꺼져 있어도 getReport 는 부르는 즉시 집계한다(Stats 와 태그 파트 수)", function()
			local world = PerfWorld.newServer({
				config = fastConfig(),
				stats = { PrimitivesCount = 500, InstanceCount = 900, MemoryMb = 321 },
			})
			world.boot()
			addTagged(world, Names.Tag.BuildingPiece)
			local report = world.perf.getReport()
			expect(report.Enabled).toBe(false)
			expect(report.Stats.Primitives).toBe(500)
			expect(report.Stats.Instances).toBe(900)
			expect(report.Stats.MemoryMb).toBe(321)
			expect(report.Parts.Pieces).toBe(1)
			expect(report.Parts.Other).toBe(499)
			expect(report.Heartbeat.Count).toBe(0)
		end)
	end)

	t.describe("켜짐: [PERF] 한 줄", function()
		t.test("Heartbeat 연결이 정확히 하나이고, Init 을 다시 불러도 겹치지 않는다", function()
			local world = newWorld()
			expect(world.perf.isEnabled()).toBe(true)
			expect(world.heartbeatConnections()).toBe(1)
			expect(world.init()).toBeNil()
			expect(world.heartbeatConnections()).toBe(1)
		end)

		t.test("간격이 지나기 전에는 로그가 없고, 지나면 한 줄이 한 번만 나온다", function()
			local world = newWorld()
			world.advance(INTERVAL - 0.5)
			expect(#world.perfLines()).toBe(0)
			world.advance(1)
			expect(#world.perfLines()).toBe(1)
			world.advance(INTERVAL - 0.5)
			expect(#world.perfLines()).toBe(1)
			world.advance(1)
			expect(#world.perfLines()).toBe(2)
		end)

		t.test("한 줄에 개행이 없고, 필드가 Config.Perf.LogFields.Server 순서 그대로다", function()
			local world = newWorld({ stats = { PrimitivesCount = 1000, InstanceCount = 2000, MemoryMb = 400.5 } })
			world.addPlayer("A")
			world.addPlayer("B")
			world.advance(INTERVAL + 0.5)
			local line = world.perfLines()[1]
			expect(string.find(line, "\n", 1, true)).toBeNil()
			expect(string.find(line, "[PERF] server ", 1, true)).never.toBeNil()
			local keys, values = parse(line)
			for index, name in PERF.LogFields.Server do
				expect(keys[index]).toBe(name)
			end
			expect(#keys).toBe(#PERF.LogFields.Server) -- 카운터가 없으면 c.* 도 없다
			expect(values.players).toBe("2")
			expect(values.primitives).toBe("1000")
			expect(values.instances).toBe("2000")
			expect(values.memMb).toBe("400.50")
		end)

		t.test("Heartbeat 간격을 자체 dt 로 잰다(60Hz 걸음이면 평균 약 16.67 ms)", function()
			local world = newWorld()
			world.advance(INTERVAL + 0.5)
			local _, values = parse(world.perfLines()[1])
			expect(tonumber(values.hbAvgMs)).toBeNear(1000 / 60, 0.1)
			expect(tonumber(values.hbMaxMs)).toBeNear(1000 / 60, 0.1)
			expect(values.hbSlow).toBe("0")
		end)

		t.test("느린 Heartbeat(SlowHeartbeatMs 초과)를 세고 최대값에 반영한다", function()
			local world = newWorld()
			world.heartbeat(0.2) -- 200 ms 한 번
			world.advance(INTERVAL + 0.5)
			local _, values = parse(world.perfLines()[1])
			expect(values.hbSlow).toBe("1")
			expect(tonumber(values.hbMaxMs)).toBeNear(200, 0.01)
			-- 창이 지나면 표본을 비운다: 다음 줄에는 느린 프레임이 남지 않는다
			world.advance(INTERVAL + 0.5)
			local _, second = parse(world.perfLines()[2])
			expect(second.hbSlow).toBe("0")
			expect(tonumber(second.hbMaxMs)).toBeLessThan(40)
		end)

		t.test(
			"Stats 를 읽을 수 없어도(가짜 환경에 없음) 오류 없이 0 으로 한 줄을 남긴다",
			function()
				local world = newWorld({ noStats = true })
				world.advance(INTERVAL + 0.5)
				local _, values = parse(world.perfLines()[1])
				expect(values.primitives).toBe("0")
				expect(values.memMb).toBe("0")
				expect(world.taskErrors[1]).toBeNil()
			end
		)
	end)

	t.describe("서비스 카운터(Config.Perf.Sources, pcall)", function()
		local function counterWorld(opts)
			local combat = { fired = 0 }
			local services = {
				CombatService = {
					getStats = function()
						return { Fired = combat.fired, Live = 7, Nested = { Hits = combat.fired * 2 }, Text = "x" }
					end,
				},
				VehicleService = {
					getCounters = function()
						error("카운터 실패")
					end,
				},
				MonsterService = {}, -- 함수가 없다
			}
			opts = opts or {}
			opts.overrides = services
			local world = newWorld(opts)
			return world, combat
		end

		t.test(
			"초당 증가량이 c.<서비스>.<키> 로 붙고, 지금 값(GaugeKeys)은 값 그대로다",
			function()
				local world, combat = counterWorld()
				combat.fired = 0
				world.advance(INTERVAL / 2)
				combat.fired = 40 -- 남은 구간 동안 늘어난 것으로 본다
				world.advance(INTERVAL / 2 + 0.5)
				local _, values = parse(world.perfLines()[1])
				expect(values["c.CombatService.Live"]).toBe("7")
				expect(tonumber(values["c.CombatService.Fired"])).toBeGreaterThan(0)
				expect(values["c.CombatService.Nested.Hits"]).never.toBeNil()
				expect(values["c.CombatService.Text"]).toBeNil() -- 숫자가 아닌 값은 버린다
			end
		)

		t.test(
			"실패하는 서비스·함수가 없는 서비스·없는 서비스는 건너뛰고 한 줄은 나온다",
			function()
				local world = counterWorld()
				world.advance(INTERVAL + 0.5)
				expect(#world.perfLines()).toBe(1)
				expect(world.taskErrors[1]).toBeNil()
				local keys = parse(world.perfLines()[1])
				for _, key in keys do
					expect(string.find(key, "VehicleService", 1, true)).toBeNil()
				end
			end
		)

		t.test("카운터 필드는 Server.TopCounters 개까지이고 증가량이 큰 순서다", function()
			local calls = 0
			local world = newWorld({
				perf = function(section)
					section.Server.TopCounters = 2
				end,
				overrides = {
					CombatService = {
						getStats = function()
							calls += 1
							return { A = calls * 1, B = calls * 5, C = calls * 3 }
						end,
					},
				},
			})
			world.advance(INTERVAL + 0.5)
			local keys = parse(world.perfLines()[1])
			local extra = {}
			for _, key in keys do
				if string.sub(key, 1, 2) == "c." then
					table.insert(extra, key)
				end
			end
			expect(extra).toEqual({ "c.CombatService.B", "c.CombatService.C" })
		end)
	end)

	t.describe("파트 수(태그 기반, 정적은 맵 준비 때 한 번)", function()
		t.test("조각·차량·건설물은 태그 목록으로 센다(모델은 BasePart 후손 수)", function()
			local world = newWorld({ stats = { PrimitivesCount = 100 } })
			for _ = 1, 3 do
				addTagged(world, Names.Tag.BuildingPiece)
			end
			local vehicle = addTagged(world, Names.Tag.Vehicle, "Model")
			for _ = 1, 4 do
				local part = world.newInstance("Part", "P")
				part.Parent = vehicle
			end
			local decoration = world.newInstance("Model", "Group") -- 모델 안의 모델도 후손으로 센다
			decoration.Parent = vehicle
			world.newInstance("Part", "Q").Parent = decoration
			local build = addTagged(world, Names.Tag.PlayerBuild, "Model")
			world.newInstance("Part", "B").Parent = build
			world.newInstance("Attachment", "A").Parent = build -- 파트가 아니다
			world.advance(PART_INTERVAL + 0.5)
			local parts = world.perf.getReport().Parts
			expect(parts.Pieces).toBe(3)
			expect(parts.Vehicles).toBe(5)
			expect(parts.Builds).toBe(1)
			expect(parts.Other).toBe(100 - 3 - 5 - 1)
			expect(parts.Total).toBe(100)
		end)

		t.test("기타 = max(0, 전체 - 합): 합이 전체보다 크면 0", function()
			local world = newWorld({ stats = { PrimitivesCount = 2 } })
			for _ = 1, 5 do
				addTagged(world, Names.Tag.BuildingPiece)
			end
			world.advance(PART_INTERVAL + 0.5)
			expect(world.perf.getReport().Parts.Other).toBe(0)
		end)

		t.test(
			"맵·건물은 MapService.Ready 때 한 번 센다: 건물 = MapBuilding 태그, 맵 = 보고 전체 - 건물",
			function()
				local ready = {
					handlers = {},
					Connect = function(self, fn)
						table.insert(self.handlers, fn)
						return { Disconnect = function() end }
					end,
				}
				local world = newWorld({
					services = { "MapService" },
					overrides = {
						MapService = {
							Ready = ready,
							isReady = function()
								return false
							end,
							getReport = function()
								return { Phases = { Instances = { Parts = 100 } } }
							end,
						},
					},
				})
				for _ = 1, 10 do
					addTagged(world, Names.Tag.MapBuilding)
				end
				expect(world.perf.getReport().Parts.Buildings).toBe(0) -- 아직 준비 전이라 세지 않았다
				expect(#ready.handlers).toBe(1)
				ready.handlers[1](false) -- 실패한 준비는 세지 않는다
				expect(world.perf.getReport().Parts.Map).toBe(0)
				ready.handlers[1](true)
				local parts = world.perf.getReport().Parts
				expect(parts.Buildings).toBe(10)
				expect(parts.Map).toBe(90)
				for _ = 1, 5 do
					addTagged(world, Names.Tag.MapBuilding) -- 정적이라 다시 세지 않는다
				end
				world.advance(PART_INTERVAL * 3)
				expect(world.perf.getReport().Parts.Buildings).toBe(10)
			end
		)

		t.test("Start 때 이미 맵이 준비돼 있으면 즉시 센다", function()
			local world = PerfWorld.newServer({
				serverLog = true,
				config = fastConfig(),
				services = { "MapService" },
				overrides = {
					MapService = {
						Ready = {
							Connect = function()
								return { Disconnect = function() end }
							end,
						},
						isReady = function()
							return true
						end,
						getReport = function()
							return { Phases = { Instances = { Parts = 50 } } }
						end,
					},
				},
			})
			for _ = 1, 20 do
				addTagged(world, Names.Tag.MapBuilding)
			end
			world.boot()
			local parts = world.perf.getReport().Parts
			expect(parts.Buildings).toBe(20)
			expect(parts.Map).toBe(30)
		end)
	end)

	t.describe("경고와 순위: 예산 비율이 Levels.Warn 이상일 때만", function()
		t.test("예산 안이면 경고 줄이 없다", function()
			local world = newWorld({ stats = { PrimitivesCount = 100, MemoryMb = 10 } })
			world.advance(INTERVAL + 0.5)
			expect(#world.perfWarnings()).toBe(0)
		end)

		t.test("예산을 넘으면 [초과] 줄이 Log.warn 으로 한 줄씩 나온다", function()
			local world = newWorld({ stats = { PrimitivesCount = PERF.Budgets.PartsTotal * 2 } })
			world.advance(INTERVAL + 0.5)
			local text = table.concat(world.perfWarnings(), "\n")
			expect(string.find(text, "[초과]", 1, true)).never.toBeNil()
			expect(string.find(text, "파트: 전체", 1, true)).never.toBeNil()
			expect(string.find(text, "200%", 1, true)).never.toBeNil()
		end)

		t.test("Warn ≤ 비율 < Over 이면 [주의]", function()
			local world = newWorld({ stats = { MemoryMb = PERF.Budgets.MemoryMb * (PERF.Levels.Warn + 0.05) } })
			world.advance(INTERVAL + 0.5)
			local text = table.concat(world.perfWarnings(), "\n")
			expect(string.find(text, "[주의]", 1, true)).never.toBeNil()
			expect(string.find(text, "[초과]", 1, true)).toBeNil()
		end)

		t.test(
			"getReport.Ranked 는 비율이 큰 순서이고 서버 Heartbeat 평균은 정상 간격을 뺀 값이다",
			function()
				local world = newWorld({ stats = { PrimitivesCount = 1000, MemoryMb = 1200 } })
				world.advance(INTERVAL + 0.5)
				local ranked = world.perf.getReport().Ranked
				expect(ranked[1].Key).toBe("MemoryMb") -- 1200/2000 = 0.6 > Heartbeat 최대 16.7/33 > PartsTotal 1000/40000
				for index = 2, #ranked do
					expect(ranked[index - 1].Ratio >= ranked[index].Ratio).toBe(true)
				end
				for _, entry in ranked do
					if entry.Key == "ServerHeartbeatAvgMs" then
						expect(entry.Value).toBeLessThan(1) -- 정상 간격(16.7)이면 0 에 가깝다
					end
				end
			end
		)
	end)

	t.describe("리모트 호출 카운터(Net.getCallCounts)", function()
		t.test("remotePerSec = 창 동안 받은 호출 수 ÷ 초", function()
			local world = newWorld()
			local Net = world.load("Shared/Net")
			Net.onServerEvent("Perf.Test", function() end)
			local player = world.addPlayer("A")
			world.advance(1)
			local remote = world.remote("Perf.Test")
			for _ = 1, 10 do
				remote.OnServerEvent:Fire(player)
			end
			world.advance(INTERVAL)
			local _, values = parse(world.perfLines()[1])
			expect(tonumber(values.remotePerSec)).toBeGreaterThan(0)
			expect(world.perf.getReport().Remote.ByRemote["Perf.Test"].Calls).toBe(10)
		end)
	end)
end
