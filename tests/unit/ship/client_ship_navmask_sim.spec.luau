--!nonstrict
-- 7a단계 함선 항행 마스크 조회·캐시(Controllers/ShipDriveController 의 Start 흐름) 시뮬레이션 스펙. 계약: docs/stages/stage-7a.md §3.3·§3.8·§9.2, 결정 D-174·D-175.
-- 사양: "함선은 기준 미만 구간에 진입할 수 없다"(클라이언트 탐침은 서버가 압축해 보낸 항행 마스크로 막는다) · "서버 권한"(응답은 서버가 한 번 만든 캐시 값, 클라이언트는 NavPack.decode 로 형식 검사해 통과분만 채택).
-- 확인하는 것: MapReady 뒤 한 번 조회(그 전에는 안 부름)·Start 를 여러 번 불러도 한 번·성공하면 재조회 없음·nil/오류/형식 불량/너무 긴 응답은 NavFetchRetrySeconds 뒤 재시도(상한 NavFetchMaxAttempts 에서 포기)·
--   대기 금지(재시도 = task.delay 하나, Heartbeat 연결 없음)·마스크가 없으면 막지 않고 조회 중에 운전해도 멈추지 않음·마스크를 받으면 그 마스크대로 탐침이 켜짐(전부 육지/전부 바다)·Init 재호출·플레이어 퇴장 때 정리·isNavMaskReady.
-- 확인하지 못하는 것: 실제 RemoteFunction 전송 시간·크기(약 42 KB)·MapReady 보다 먼저 호출되는 경우의 서버 응답 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local ShipWorld = require("../../support/ShipWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local ShipConfig = t.load("shared/Config/Ship")
	local MapConfig = t.load("shared/Config/Map")
	local AssetVehicles = t.load("shared/Assets/Vehicles")

	local DESTROYER = "Mil_Destroyer_T1"
	local CLIENT = ShipConfig.Client
	local RETRY = CLIENT.NavFetchRetrySeconds
	local MAX_ATTEMPTS = CLIENT.NavFetchMaxAttempts
	local TICK = 0.1
	local WATER_Y = MapConfig.GroundY - MapConfig.WaterDrop
	local STAND = ShipWorld.SEA_STAND
	local SEA_MIN_X = ShipWorld.SEA_MIN_X
	local HULL_Y = WATER_Y - ShipConfig.Stats[DESTROYER].Draft + AssetVehicles[DESTROYER].Size[2] / 2
	local REACH = AssetVehicles[DESTROYER].Size[3] / 2 + ShipConfig.Nav.ProbeMargin

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "ShipDriveController" },
			ship = true,
			config = o.config,
		})
		world.player.UserId = 7
		if o.mapReadyFirst then
			world.setMapReady(true)
		end
		world.boot()
		return world
	end

	local function controller(world)
		return world.controllers.ShipDriveController
	end

	-- 해안 앞(탐침점이 해안선 바깥)에서 서쪽을 보며 앉은 함선
	local function boardAtShore(world, offset)
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
		local model, seats = world.addVehicleModel(DESTROYER, {
			position = Vector3.new(SEA_MIN_X + REACH + (offset or -5), HULL_Y, STAND.z),
			yaw = 90,
		})
		world.seatLocal(seats.SeatDriver)
		return model, seats
	end

	local function linearOf(world)
		return world.liveInstances("LinearVelocity")[1]
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("조회 시점: MapReady 뒤 한 번", function()
		t.test(
			"MapReady 전에는 부르지 않고 켜지면 한 번 부른다. 성공하면 다시 부르지 않는다",
			function()
				local world = newWorld()
				world.step(RETRY * 3)
				expect(world.navMaskCalls()).toBe(0)
				expect(controller(world).isNavMaskReady()).toBe(false)
				world.setMapReady(true)
				expect(world.navMaskCalls()).toBe(1)
				expect(controller(world).isNavMaskReady()).toBe(true)
				world.step(RETRY * 5)
				expect(world.navMaskCalls()).toBe(1)
				expect(world.pendingTimers()).toBe(0)
				expect(world.heartbeatCount()).toBe(0) -- 조회에 Heartbeat 를 쓰지 않는다
				noProblems(world)
			end
		)

		t.test(
			"MapReady 가 이미 켜져 있으면 Start 가 바로 한 번 부른다. Start 를 또 불러도 한 번뿐이다",
			function()
				local world = newWorld({ mapReadyFirst = true })
				expect(world.navMaskCalls()).toBe(1)
				controller(world).Start(world.ctx)
				controller(world).Start(world.ctx)
				expect(world.navMaskCalls()).toBe(1)
			end
		)

		t.test(
			"MapReady 가 true 가 아닌 값으로 바뀌어도(꺼짐) 부르지 않는다. 다시 true 가 되면 그때 한 번",
			function()
				local world = newWorld()
				world.setMapReady(false)
				expect(world.navMaskCalls()).toBe(0)
				world.setMapReady(true)
				expect(world.navMaskCalls()).toBe(1)
				world.setMapReady(false)
				world.setMapReady(true)
				expect(world.navMaskCalls()).toBe(1) -- 이미 받았다
			end
		)

		t.test(
			"서버를 부르는 인자는 없다(응답은 클라이언트 입력에 의존하지 않는다)",
			function()
				local world = newWorld({ mapReadyFirst = true })
				local calls = world.requestsTo("Ship.GetNavMask")
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(0)
			end
		)
	end)

	t.describe("실패하면 NavFetchRetrySeconds 뒤 다시(상한까지), 대기 금지", function()
		-- 처음 failures 번은 bad, 그다음은 정상 응답을 주는 함수
		local function flaky(world, failures, bad)
			local count = 0
			world.setNavMaskResponse(function()
				count += 1
				if count <= failures then
					if bad == "raise" then
						error("서버 오류")
					end
					return bad
				end
				return world.navMaskPacked()
			end)
		end

		for _, case in
			{
				{ "nil 응답", nil },
				{ "서버 호출 오류", "raise" },
				{ "형식 불량 표(Version 다름·Data 가 문자열 아님)", { Version = 2, Data = 5 } },
				{ "문자열(표가 아님)", "base64" },
				{ "빈 표", {} },
			}
		do
			t.test(
				case[1]
					.. ": 간격(RETRY) 전에는 다시 안 부르고 간격 뒤 다시 불러 성공하면 멈춘다",
				function()
					local world = newWorld()
					flaky(world, 2, case[2])
					world.setMapReady(true)
					expect(world.navMaskCalls()).toBe(1)
					expect(controller(world).isNavMaskReady()).toBe(false)
					expect(controller(world).getState().FetchPending).toBe(true)
					expect(world.pendingTimers()).toBe(1) -- task.delay 하나
					world.step(RETRY - TICK)
					expect(world.navMaskCalls()).toBe(1)
					world.step(TICK)
					expect(world.navMaskCalls()).toBe(2)
					expect(controller(world).isNavMaskReady()).toBe(false)
					world.step(RETRY)
					expect(world.navMaskCalls()).toBe(3)
					expect(controller(world).isNavMaskReady()).toBe(true)
					expect(controller(world).getState().FetchPending).toBe(false)
					world.step(RETRY * 3)
					expect(world.navMaskCalls()).toBe(3)
					expect(world.heartbeatCount()).toBe(0)
					noProblems(world)
				end
			)
		end

		t.test(
			"계속 실패하면 NavFetchMaxAttempts 번에서 포기한다(그 뒤 다시 부르지 않고 경고 한 번)",
			function()
				local world = newWorld()
				world.setNavMaskResponse(false)
				world.setMapReady(true)
				world.step(RETRY * (MAX_ATTEMPTS + 5))
				expect(world.navMaskCalls()).toBe(MAX_ATTEMPTS)
				expect(controller(world).getState().FetchAttempts).toBe(MAX_ATTEMPTS)
				expect(controller(world).isNavMaskReady()).toBe(false)
				expect(world.pendingTimers()).toBe(0)
				expect(world.logCount("Warn", "항행 마스크")).toBe(1)
				world.step(RETRY * 10)
				expect(world.navMaskCalls()).toBe(MAX_ATTEMPTS)
			end
		)

		t.test("NavFetchMaxAttempts 의 마지막 시도에서 성공하면 채택한다", function()
			local world = newWorld()
			flaky(world, MAX_ATTEMPTS - 1, false)
			world.setMapReady(true)
			world.step(RETRY * MAX_ATTEMPTS)
			expect(world.navMaskCalls()).toBe(MAX_ATTEMPTS)
			expect(controller(world).isNavMaskReady()).toBe(true)
		end)

		t.test("응답 길이가 MaxPayloadChars 를 넘으면 형식 불량으로 거른다", function()
			local world = newWorld({
				config = function(config)
					config.Ship.NavMaskNet.MaxPayloadChars = 10
				end,
			})
			world.setMapReady(true)
			expect(controller(world).isNavMaskReady()).toBe(false)
			expect(world.navMaskCalls()).toBe(1)
			world.step(RETRY)
			expect(world.navMaskCalls()).toBe(2) -- 거절당하고 재시도 중
		end)

		t.test("격자 크기와 비트 수가 어긋난 응답은 채택하지 않는다(조작된 응답)", function()
			local world = newWorld()
			local packed = world.navMaskPacked()
			local forged = table.clone(packed)
			forged.Cols = packed.Cols + 1
			world.setNavMaskResponse(forged)
			world.setMapReady(true)
			expect(controller(world).isNavMaskReady()).toBe(false)
		end)
	end)

	t.describe("마스크가 없으면 막지 않고, 받으면 그 마스크대로 탐침이 켜진다", function()
		t.test(
			"조회가 끝나지 않은 동안에도 운전은 멈추지 않는다. 받으면 그때부터 해안 앞에서 멈춘다",
			function()
				local world = newWorld()
				world.setNavMaskResponse(function()
					coroutine.yield(2) -- 서버 응답 2 초 대기(조회 스레드만 기다린다)
					return world.navMaskPacked()
				end)
				world.setMapReady(true)
				expect(controller(world).isNavMaskReady()).toBe(false)
				local model, seats = boardAtShore(world)
				world.setThrottle(seats.SeatDriver, 1)
				world.step(TICK)
				world.integrateShip(model, TICK)
				expect(linearOf(world).VectorVelocity.X < 0).toBe(true) -- 마스크 없이 달린다
				expect(controller(world).getShipInfo().NavReady).toBe(false)
				expect(controller(world).getShipInfo().Blocked).toBe(false)
				world.step(2)
				expect(controller(world).isNavMaskReady()).toBe(true)
				world.integrateShip(model, TICK)
				world.step(TICK)
				expect(linearOf(world).VectorVelocity.X).toBeNear(0, 1e-9) -- 이제 막힌다
				expect(controller(world).getShipInfo().Blocked).toBe(true)
				expect(controller(world).getShipInfo().NavReady).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"전부 육지인 마스크는 어디서든 전진을 막고, 전부 바다인 마스크는 해안선 너머로도 막지 않는다",
			function()
				local land = newWorld()
				land.setNavMaskResponse(land.navMaskPacked(false))
				land.setMapReady(true)
				land.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
				local landModel, landSeats = land.addVehicleModel(DESTROYER, {
					position = Vector3.new(STAND.x, HULL_Y, STAND.z), -- 한바다 한가운데
					yaw = 270,
				})
				land.seatLocal(landSeats.SeatDriver)
				land.setThrottle(landSeats.SeatDriver, 1)
				land.step(TICK)
				land.integrateShip(landModel, TICK)
				land.step(TICK)
				expect(linearOf(land).VectorVelocity.X).toBeNear(0, 1e-9)
				expect(controller(land).getShipInfo().Blocked).toBe(true)

				local sea = newWorld()
				sea.setNavMaskResponse(sea.navMaskPacked(true))
				sea.setMapReady(true)
				local seaModel, seaSeats = boardAtShore(sea, -5)
				sea.setThrottle(seaSeats.SeatDriver, 1)
				sea.step(TICK)
				sea.integrateShip(seaModel, TICK)
				sea.step(TICK)
				expect(linearOf(sea).VectorVelocity.X < 0).toBe(true)
				expect(controller(sea).getShipInfo().Blocked).toBe(false)
			end
		)

		t.test(
			"마스크 밖(격자 바깥) 좌표는 항행 불가다: 격자 서쪽 끝을 넘어가려 하면 멈춘다",
			function()
				local fresh = newWorld()
				fresh.setNavMaskResponse(fresh.navMaskPacked(true)) -- 전부 바다라도 격자 밖은 막힌다
				fresh.setMapReady(true)
				fresh.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
				local grid = ShipWorld.GRID
				local model, seats = fresh.addVehicleModel(DESTROYER, {
					position = Vector3.new(grid.OriginX + REACH - 5, HULL_Y, STAND.z),
					yaw = 90,
				})
				fresh.seatLocal(seats.SeatDriver)
				fresh.setThrottle(seats.SeatDriver, 1)
				fresh.step(TICK)
				fresh.integrateShip(model, TICK)
				fresh.step(TICK)
				expect(linearOf(fresh).VectorVelocity.X).toBeNear(0, 1e-9)
			end
		)
	end)

	t.describe("정리", function()
		t.test(
			"Init 을 다시 부르면 대기 중이던 재시도가 취소되고 이전 상태는 버려진다",
			function()
				local world = newWorld()
				world.setNavMaskResponse(false)
				world.setMapReady(true)
				expect(world.pendingTimers()).toBe(1)
				controller(world).Init(world.ctx)
				expect(world.pendingTimers()).toBe(0)
				expect(controller(world).isNavMaskReady()).toBe(false)
				expect(controller(world).getState().FetchAttempts).toBe(0)
				world.step(RETRY * 3)
				expect(world.navMaskCalls()).toBe(1) -- 새 상태는 Start 전이라 조회하지 않는다
			end
		)

		t.test("플레이어가 사라지면 재시도가 취소된다", function()
			local world = newWorld()
			world.setNavMaskResponse(false)
			world.setMapReady(true)
			world.player:Destroy()
			expect(world.pendingTimers()).toBe(0)
			world.step(RETRY * 3)
			expect(world.navMaskCalls()).toBe(1)
			expect(controller(world).isNavMaskReady()).toBe(false)
			expect(controller(world).getShipInfo()).toBeNil()
		end)

		t.test("Init 전에는 isNavMaskReady 가 false·getShipInfo 가 nil 이다", function()
			local world = ClientWorld.new({ controllers = { "ShipDriveController" }, ship = true })
			expect(controller(world).isNavMaskReady()).toBe(false)
			expect(controller(world).getShipInfo()).toBeNil()
			expect(controller(world).getState()).toBeNil()
		end)
	end)
end
