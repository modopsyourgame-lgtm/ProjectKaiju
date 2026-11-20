--!nonstrict
-- D-395 항공기 경고 클라이언트(Controllers/AircraftWarningController + Ui/AircraftWarningView + Logic/AircraftWarning) 시뮬레이션 스펙.
-- 사용자 요청(2026-11-21, 4단계): 경고마다 빨간 문구를 화면에 띄우고, 겹치면 Config 우선순위로 하나만 소리를 내고, 조종석 본인에게만 보이고 들린다. SoundId 가 비면 문구만 나오고 오류가 없다.
--   지형 풀업은 하드코딩 고도 없이 실제 지면 높이(레이캐스트)를 읽는다. 경고는 이미 있는 상태의 표시일 뿐이라 이 컨트롤러는 서버로 아무것도 보내지 않는다.
-- 진짜 컨트롤러·View·순수 규칙을 ClientWorld(opts.aircraft)의 가짜 세계에서 실행한다. 문구가 처음 보일 때 HUD 배치(CoordinationLayout)를 읽느라 세계 하나당 약 9초가 걸려서,
--   시험마다 세계를 새로 만들지 않고 한 시험 안에서 단계별로 확인한다(단계마다 무엇을 보는지 주석으로 적었다).
-- 확인하지 못하는 것: 실제 화면 모양·글자 크기·실제 소리·네트워크 전달 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local CONFIG = t.load("shared/Config/AircraftWarning")
	local AircraftConfig = t.load("shared/Config/Aircraft")
	local MapConfig = t.load("shared/Config/Map")
	local FlareConfig = t.load("shared/Config/Flare")
	local Logic = t.load("shared/Logic/AircraftWarning")

	local GUI, LABEL = "AircraftWarningHud", "AircraftWarningText"
	local FIGHTER, HELI, TANK, BOMBER = "Mil_Fighter_T1", "Mil_Heli_T1", "Mil_Tank_T1", "Mil_Bomber_T1"
	local REMOTE = Names.Remote.AircraftWarningMissile
	local COUNT = Names.Attr.FlareCount
	local HEALTH, MAX_HEALTH = Names.Attr.VehicleHealth, Names.Attr.VehicleMaxHealth
	local TICK = 0.1
	local TEXT = Strings.AircraftWarning
	local SEPARATOR = CONFIG.Ui.Separator
	local GROUND = MapConfig.GroundY

	-- HUD 빈자리 탐색(CoordinationLayout)은 세계마다 처음 쓸 때 약 9초가 걸려서, 배치가 시험 대상이 아닌 시험은 아무것도 놓지 않는 가짜 배치를 쓴다.
	-- 실제 배치(5개 화면 위치·크기)는 마지막 화면 시험(realLayout = true)과 HUD 점검(hud_scenes)이 확인한다.
	local function stubLayout()
		return {
			["Ui/CoordinationLayout"] = {
				new = function()
					return function() end
				end,
			},
		}
	end

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "AircraftWarningController" },
			aircraft = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = o.config,
			clientOverrides = if o.realLayout then nil else stubLayout,
		})
		world.player.UserId = 7
		world.lookCamera(Vector3.new(0, 300, 20), Vector3.new(0, 300, -50))
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Military", position = Vector3.new(0, 300, 0) })
		return world
	end

	local nextX = 0

	-- 항공기를 새로 놓고 앉는다(이전에 앉았던 기체는 내려 두어야 한다). o = { vehicleId, seat, health, attrs, position }. 돌려주는 값: 모델, 좌석 표
	local function board(world, o)
		o = o or {}
		nextX += 80
		local model, seats = world.addVehicleModel(o.vehicleId or FIGHTER, {
			position = o.position or Vector3.new(nextX % 800, 300, 0),
			health = o.health,
			attrs = o.attrs,
		})
		world.seatLocal(seats[o.seat or "SeatDriver"])
		world.step(TICK)
		return model, seats
	end

	local function leave(world)
		world.unseatLocal()
		world.step(TICK)
	end

	local function label(world)
		return world.get(GUI, LABEL)
	end

	local function shown(world)
		return label(world).Visible == true
	end

	local function textOf(world)
		return if shown(world) then label(world).Text else nil
	end

	local function controller(world)
		return world.controllers.AircraftWarningController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	local function joined(...)
		return table.concat({ ... }, SEPARATOR)
	end

	local function sounds(world)
		local list = {}
		for _, descendant in world.playerGui:GetDescendants() do
			if descendant.ClassName == "Sound" then
				table.insert(list, descendant)
			end
		end
		return list
	end

	local function playingCount(world)
		local count = 0
		for _, sound in sounds(world) do
			if sound.IsPlaying then
				count += 1
			end
		end
		return count
	end

	local function missile(world, count, nearest)
		world.fire(REMOTE, { Count = count, Nearest = nearest or 900, ServerTime = world.serverTime() })
	end

	-- 지형: 높이 함수 ground(x, z) → 그 자리 윗면 높이(nil = 맞는 것 없음). 아래로 쏜 레이만 이 함수로 읽는다.
	local function setTerrain(world, ground)
		world.setRaycastHandler(function(origin)
			local height = ground(origin.X, origin.Z)
			if height == nil then
				return false
			end
			if origin.Y < height then
				return false -- 시작점이 지형 속이면 못 맞는다(진짜 엔진도 그렇다)
			end
			return { Position = Vector3.new(origin.X, height, origin.Z) }
		end)
	end

	local function flat()
		return GROUND
	end

	-- z < -300 에 높이 height 의 능선(비행 방향 -Z)
	local function ridge(height)
		return function(_, z)
			return if z < -300 then height else GROUND
		end
	end

	-- 비행 중인 고정익: 속도를 -Z 로 준다
	local function fly(world, model, speed)
		world.setAssemblyVelocity(model, Vector3.new(0, 0, -speed))
		world.step(TICK)
	end

	local function withSounds(config)
		for _, entry in config.AircraftWarning.Kinds do
			entry.SoundId = tostring(1000 + entry.Order)
			entry.Volume = 0.4
		end
	end

	t.describe("조종석 본인에게만 보인다", function()
		t.test(
			"기종·좌석·진영·생사·파괴별로 보임/숨김이 바뀌고 클라이언트는 서버로 아무것도 보내지 않는다(기체 손상 경고로 확인)",
			function()
				local world = buildWorld()
				local low = CONFIG.Hull.HealthFraction * 0.5
				-- (1) 앉기 전: 숨김. 경고가 없는 정상 기체 운전석도 숨김
				world.step(TICK)
				expect(shown(world)).toBe(false)
				board(world)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().Seated).toBe(true)
				-- (2) 전투기 운전석: 내구도가 낮으면 보이고 문구는 Strings 의 기체 손상, 빨간 글자
				leave(world)
				expect(controller(world).getState().Seated).toBe(false)
				local model = board(world)
				world.setVehicleAttr(model, MAX_HEALTH, 1000)
				world.setVehicleAttr(model, HEALTH, 1000 * low)
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.HullDamage)
				expect(label(world).TextColor3.R).toBe(CONFIG.Ui.TextColor[1])
				expect(label(world).TextColor3.G).toBe(CONFIG.Ui.TextColor[2])
				-- (3) 내리면 사라진다
				leave(world)
				expect(shown(world)).toBe(false)
				-- (4) 승객석(헬기 SeatP1)에서는 안 보인다. 같은 기체의 운전석에서는 보인다(헬기도 기체 손상 대상)
				local heli, seats = board(world, { vehicleId = HELI, seat = "SeatP1" })
				world.setVehicleAttr(heli, HEALTH, 1)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().Seated).toBe(false)
				world.unseatLocal()
				world.seatLocal(seats.SeatDriver)
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.HullDamage)
				-- (5) 지상 차량(전차) 운전석에서는 안 보인다
				leave(world)
				local tank = board(world, { vehicleId = TANK, position = Vector3.new(0, 22, 0) })
				world.setVehicleAttr(tank, HEALTH, 1)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				-- (6) 민간 진영 조종사도 조종 중이므로 보인다. 괴수 진영이면 안 보인다
				leave(world)
				local doomed = board(world, { vehicleId = FIGHTER, health = 1 })
				expect(textOf(world)).toBe(TEXT.HullDamage)
				world.setFaction("Civilian")
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.HullDamage)
				world.setFaction("Monster")
				world.step(TICK)
				expect(shown(world)).toBe(false)
				world.setFaction("Military")
				world.step(TICK)
				expect(shown(world)).toBe(true)
				-- (7) 죽으면 숨김
				world.setAlive(false)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				world.setAlive(true)
				world.step(TICK)
				expect(shown(world)).toBe(true)
				-- (8) 파괴된 기체(내구도 0)에서는 보이지 않는다
				world.setVehicleAttr(doomed, HEALTH, 0)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				-- (9) 클라이언트는 서버로 아무것도 보내지 않는다(경고 켜짐을 알리는 리모트가 없다)
				missile(world, 2)
				world.step(1)
				expect(#world.requests).toBe(0) -- Net.invokeServer 호출 없음
				expect(#world.firedServerCalls).toBe(0) -- Net.fireServer 호출 없음(어떤 리모트로도)
				noProblems(world)
			end
		)
	end)

	t.describe("문구: 켜진 경고는 Order 순서로 한 줄에 모두 보인다", function()
		t.test(
			"미사일·손상·플레어 소진이 겹치면 우선순위 순서로 문구가 모두 나오고, 플레어 소진(Once)은 소진 순간부터 OnceSeconds 동안만 보인다",
			function()
				local world = buildWorld()
				local model = board(world)
				world.setVehicleAttr(model, COUNT, 3)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				-- 손상 → 문구 하나
				world.setVehicleAttr(model, HEALTH, 10)
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.HullDamage)
				-- 미사일이 더해지면 우선순위가 높은 미사일이 앞(왼쪽)
				missile(world, 1)
				world.step(TICK)
				expect(textOf(world)).toBe(joined(TEXT.MissileApproach, TEXT.HullDamage))
				-- 플레어 소진(3 → 0 순간)까지 더해지면 가장 뒤
				world.setVehicleAttr(model, COUNT, 0)
				world.step(TICK)
				expect(textOf(world)).toBe(joined(TEXT.MissileApproach, TEXT.HullDamage, TEXT.FlareEmpty))
				-- 미사일 해제(Count 0)는 바로 사라진다
				missile(world, 0)
				world.step(TICK)
				expect(textOf(world)).toBe(joined(TEXT.HullDamage, TEXT.FlareEmpty))
				-- 플레어 소진 문구는 OnceSeconds 뒤에 사라지고(상태가 이어져도) 손상만 남는다
				world.step(CONFIG.FlareEmpty.OnceSeconds + 0.2)
				expect(textOf(world)).toBe(TEXT.HullDamage)
				leave(world)

				-- 플레어 소진(Once): 정상 기체에서 개수 → 0
				local fresh = board(world)
				world.setVehicleAttr(fresh, COUNT, FlareConfig.Counts[FIGHTER])
				world.step(TICK)
				expect(shown(world)).toBe(false)
				world.setVehicleAttr(fresh, COUNT, 0)
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.FlareEmpty)
				world.step(CONFIG.FlareEmpty.OnceSeconds - 0.5)
				expect(textOf(world)).toBe(TEXT.FlareEmpty)
				world.step(1)
				expect(shown(world)).toBe(false) -- 소진 상태가 이어져도 문구는 사라진다(알약 [C] 플레어 없음 이 상태를 보인다)
				world.step(5)
				expect(shown(world)).toBe(false)
				-- 이미 0 개인 기체에 앉기: 띄우지 않는다
				leave(world)
				board(world, { attrs = { [COUNT] = 0 } })
				expect(shown(world)).toBe(false)
				-- 헬기: 플레어 기종이 아니라 0 이 되어도 안 띄운다
				leave(world)
				local heli = board(world, { vehicleId = HELI })
				world.setVehicleAttr(heli, COUNT, 2)
				world.step(TICK)
				world.setVehicleAttr(heli, COUNT, 0)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				-- 민간 진영 조종사: 플레어 알약이 없으므로 소진 경고도 없다
				leave(world)
				local civil = board(world)
				world.setFaction("Civilian")
				world.setVehicleAttr(civil, COUNT, 2)
				world.step(TICK)
				world.setVehicleAttr(civil, COUNT, 0)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				noProblems(world)
			end
		)

		t.test("플레어 소진(Sustained 설정): 0 개인 동안 계속 보인다", function()
			local world = buildWorld({
				config = function(config)
					config.AircraftWarning.FlareEmpty.Mode = "Sustained"
				end,
			})
			local model = board(world, { attrs = { [COUNT] = 0 } })
			expect(textOf(world)).toBe(TEXT.FlareEmpty)
			world.step(30)
			expect(textOf(world)).toBe(TEXT.FlareEmpty)
			world.setVehicleAttr(model, COUNT, 5)
			world.step(TICK)
			expect(shown(world)).toBe(false)
			noProblems(world)
		end)

		t.test(
			"Enabled = false 로 전체를 끄면 아무 경고도 나오지 않는다(화면 배치도 읽지 않는다)",
			function()
				local world = buildWorld({
					config = function(config)
						config.AircraftWarning.Enabled = false
					end,
				})
				board(world, { health = 1 })
				missile(world, 1)
				world.step(2)
				expect(shown(world)).toBe(false)
				noProblems(world)
			end
		)
	end)

	t.describe("미사일 접근(서버 알림)", function()
		t.test(
			"알림을 받으면 켜지고 새 알림이 없으면 ExpireSeconds 뒤에 꺼지며 Count 0 이면 바로 꺼진다. 이상한 알림은 버리고 걷는 중·승객석에서 받은 알림은 보이지 않는다",
			function()
				local world = buildWorld()
				-- (1) 걷는 중 받은 알림은 버려진다(이후 조종석에 앉아도 보이지 않는다)
				world.step(TICK)
				missile(world, 3)
				world.step(TICK)
				expect(controller(world).getState().MissileCount).toBeNil() -- 다음 갱신에서 지워졌다
				board(world)
				expect(shown(world)).toBe(false)
				-- (2) 운전석: 알림 → 켜짐, 만료 직전까지 유지, 서버가 다시 알리면 이어지고 끊기면 만료
				missile(world, 2, 700)
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.MissileApproach)
				expect(controller(world).getState().MissileCount).toBe(2)
				world.step(CONFIG.Missile.ExpireSeconds - 0.4)
				expect(textOf(world)).toBe(TEXT.MissileApproach)
				missile(world, 2, 600)
				world.step(CONFIG.Missile.ExpireSeconds - 0.4)
				expect(textOf(world)).toBe(TEXT.MissileApproach)
				world.step(1)
				expect(shown(world)).toBe(false)
				-- (3) 해제(Count 0)는 바로 꺼진다
				missile(world, 1)
				world.step(TICK)
				expect(shown(world)).toBe(true)
				missile(world, 0)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().MissileCount).toBeNil()
				-- (4) 모양이 이상한 알림은 오류 없이 버린다. 개수는 MaxCount 로 자른다
				local before = controller(world).getState().Received
				for _, bad in
					{ "x", 5, true, {}, { Count = "3" }, { Count = -1 }, { Count = 0 / 0 }, { Count = math.huge } }
				do
					world.fire(REMOTE, bad)
				end
				world.fire(REMOTE)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().Received).toBe(before)
				world.fire(REMOTE, { Count = 1e9 })
				expect(controller(world).getState().MissileCount).toBe(CONFIG.Missile.MaxCount)
				-- (5) 승객석(헬기 SeatP1)에서 받은 알림은 안 보이고, 운전석으로 옮겨도 낡은 알림은 없다. 헬기 조종사는 새 알림을 받는다
				leave(world)
				local _, seats = board(world, { vehicleId = HELI, seat = "SeatP1" })
				missile(world, 3)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				world.unseatLocal()
				world.seatLocal(seats.SeatDriver)
				world.step(TICK)
				expect(shown(world)).toBe(false)
				missile(world, 1)
				world.step(TICK)
				expect(textOf(world)).toBe(TEXT.MissileApproach)
				noProblems(world)
			end
		)
	end)

	t.describe("지형 접근 풀업: 앞쪽 실제 지면 높이를 레이캐스트로 읽는다", function()
		t.test(
			"평지는 경고가 없고 능선이 앞에 있으면 경고한다. 레이는 비행 한계 위에서 아래로 쏘고 내 기체·캐릭터는 뺀다. 지형 높이가 바뀌면 같은 경로라도 판단이 바뀐다",
			function()
				local world = buildWorld()
				local model = board(world, { position = Vector3.new(0, GROUND + 250, 0) })
				setTerrain(world, flat)
				fly(world, model, 150)
				world.step(0.5)
				expect(shown(world)).toBe(false)
				local state = controller(world).getState()
				expect(state.TerrainScans > 0).toBe(true)
				expect(state.Rays > 0).toBe(true)
				-- 레이: 시작 높이 = 기준면 + 비행 최고 고도 + 여유(하드코딩 고도가 아니다), 길이 = 시작 - 비행 최저 + 여유, 수직 아래, 내 기체·캐릭터는 뺀다
				local extent = Logic.rayExtent(CONFIG, AircraftConfig.Altitude, GROUND)
				local call = world.raycastCalls[#world.raycastCalls]
				expect(call.Origin.Y).toBe(extent.TopY)
				expect(call.Direction.Y).toBe(-extent.Length)
				expect(call.Direction.X).toBe(0)
				expect(call.Direction.Z).toBe(0)
				expect(call.IgnoreWater).toBe(true)
				local excluded = {}
				for _, instance in call.Filter do
					excluded[instance] = true
				end
				expect(excluded[model]).toBe(true)
				expect(excluded[world.player.Character]).toBe(true)
				-- 앞쪽 먼 지점까지 읽는다
				local farthest = 0
				for _, c in world.raycastCalls do
					farthest = math.max(farthest, math.abs(c.Origin.Z - model.PrimaryPart.Position.Z))
				end
				expect(farthest > 100).toBe(true)
				-- 같은 기체·같은 고도·같은 속도인데 지형 높이만 바뀐다: 낮은 구릉은 안전, 높은 산은 경고, 다시 낮아지면(유지 시간 뒤) 꺼진다
				for _, case in
					{
						{ height = GROUND + 20, warn = false },
						{ height = GROUND + 120, warn = false },
						{ height = GROUND + 420, warn = true },
						{ height = GROUND + 40, warn = false },
						{ height = GROUND + 600, warn = true },
					}
				do
					setTerrain(world, ridge(case.height))
					world.step(CONFIG.Terrain.HoldSeconds + 0.5)
					expect(shown(world)).toBe(case.warn)
				end
				expect(textOf(world)).toBe(TEXT.TerrainPullUp)
				-- 레이가 아무것도 못 맞추면(스트리밍 밖·바다) 비행 최저 높이를 지면으로 보고, 고도가 충분하면 경고하지 않는다
				world.setRaycastHandler(function()
					return false
				end)
				world.step(CONFIG.Terrain.HoldSeconds + 0.5)
				expect(shown(world)).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"검사하지 않는 경우: 헬기·느림·착륙장치를 직접 내린 착륙 접근·지면 바로 위·내림에서는 경고도 레이도 없다. 폭격기(고정익)는 받는다",
			function()
				local world = buildWorld()
				-- (1) 헬기는 지형 경고 대상이 아니다: 레이를 쏘지 않는다
				local heli = board(world, { vehicleId = HELI })
				setTerrain(world, ridge(GROUND + 400))
				fly(world, heli, 60)
				world.step(1)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().Rays).toBe(0)
				expect(#world.raycastCalls).toBe(0)
				leave(world)
				-- (2) 느림(주기)·MinSpeed 미만
				local model = board(world, { position = Vector3.new(0, GROUND + 250, 0) })
				world.setAssemblyVelocity(model, Vector3.zero)
				world.step(1)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().Rays).toBe(0)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -(CONFIG.Terrain.MinSpeed - 1)))
				world.step(1)
				expect(controller(world).getState().Rays).toBe(0)
				-- (3) 착륙장치를 G 로 직접 내렸다(Attribute LandingGearDown = true): 경고하지 않는다. 올리면(false) 다시 경고한다
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.setVehicleAttr(model, "LandingGearDown", true)
				world.step(1)
				expect(shown(world)).toBe(false)
				expect(controller(world).getState().Rays).toBe(0)
				world.setVehicleAttr(model, "LandingGearDown", false)
				world.step(1)
				expect(textOf(world)).toBe(TEXT.TerrainPullUp)
				-- (4) 내리면 레이를 더 쏘지 않는다
				leave(world)
				local rays = #world.raycastCalls
				world.step(2)
				expect(#world.raycastCalls).toBe(rays)
				-- (5) 지면 바로 위(GroundedClearance 이하)에서는 경고하지 않는다(몸체 중심이 지면 위 낮게)
				local low = board(world, { position = Vector3.new(0, GROUND + 6, 0) })
				fly(world, low, 150)
				world.step(1)
				expect(shown(world)).toBe(false)
				leave(world)
				-- (6) 폭격기도 고정익이라 지형 경고를 받는다
				local bomber = board(world, { vehicleId = BOMBER, position = Vector3.new(0, GROUND + 250, 0) })
				setTerrain(world, ridge(GROUND + 500))
				fly(world, bomber, 120)
				world.step(1)
				expect(textOf(world)).toBe(TEXT.TerrainPullUp)
				noProblems(world)
			end
		)
	end)

	t.describe("소리: 하나만, 조종석 본인에게만, 빈 칸이면 문구만", function()
		t.test(
			"SoundId 가 모두 비어 있으면 Sound 를 만들지 않고 문구만 나오며 오류·경고가 없다",
			function()
				local world = buildWorld()
				expect(#sounds(world)).toBe(0)
				local model = board(world, { health = 1, position = Vector3.new(0, GROUND + 250, 0) })
				world.setVehicleAttr(model, COUNT, 3)
				world.step(TICK)
				missile(world, 2)
				fly(world, model, 150)
				setTerrain(world, ridge(GROUND + 500))
				world.setVehicleAttr(model, COUNT, 0)
				world.step(1)
				-- 네 경고가 모두 켜졌고 문구는 전부 나온다
				expect(textOf(world)).toBe(
					joined(TEXT.MissileApproach, TEXT.TerrainPullUp, TEXT.HullDamage, TEXT.FlareEmpty)
				)
				expect(#sounds(world)).toBe(0)
				expect(#world.soundLog()).toBe(0)
				expect(controller(world).getState().Owner).toBeNil()
				for _, has in controller(world).getState().HasSound do
					expect(has).toBe(false)
				end
				-- 내리고 정리해도 오류가 없다
				leave(world)
				world.step(1)
				world.player.Destroying:Fire()
				noProblems(world)
			end
		)

		t.test(
			"이상한 SoundId 는 오류 없이 소리 없음으로 보고, 올바른 ID 만 Sound 를 만들며 주소·볼륨이 설정된다",
			function()
				local world = buildWorld({
					config = function(config)
						config.AircraftWarning.Kinds.MissileApproach.SoundId = "123456"
						config.AircraftWarning.Kinds.MissileApproach.Volume = 0.77
						config.AircraftWarning.Kinds.FlareEmpty.SoundId = "rbxassetid://999"
						config.AircraftWarning.Kinds.HullDamage.SoundId = "http://example.com/a.wav"
						config.AircraftWarning.Kinds.TerrainPullUp.SoundId = "abc"
					end,
				})
				local list = sounds(world)
				expect(#list).toBe(2) -- 올바른 ID 둘뿐
				local byName = {}
				for _, sound in list do
					byName[sound.Name] = sound
				end
				expect(byName.MissileApproachSound.SoundId).toBe("rbxassetid://123456")
				expect(byName.MissileApproachSound.Volume).toBe(0.77)
				expect(byName.MissileApproachSound.Looped).toBe(false)
				expect(byName.FlareEmptySound.SoundId).toBe("rbxassetid://999")
				expect(byName.HullDamageSound).toBeNil()
				expect(byName.TerrainPullUpSound).toBeNil()
				local has = controller(world).getState().HasSound
				expect(has.MissileApproach).toBe(true)
				expect(has.HullDamage).toBe(false)
				-- 이상한 ID 인 손상 경고는 문구만 나온다(오류 없음)
				board(world, { health = 1 })
				expect(textOf(world)).toBe(TEXT.HullDamage)
				expect(#world.soundLog("Play")).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"경고가 겹쳐도 소리는 한 번에 하나(우선순위 가장 높은 경고만, 넘어갈 때 앞 소리 멈춤), 한 번만 내는 경고는 한 번, 조종석 본인에게만 들리고 정리하면 사라진다",
			function()
				local world = buildWorld({ config = withSounds })
				local model = board(world, { health = 1 })
				-- (1) 손상만: 손상 소리
				world.step(TICK)
				local log = world.soundLog("Play")
				expect(#log).toBe(1)
				expect(log[1].Sound.Name).toBe("HullDamageSound")
				expect(log[1].SoundId).toBe("rbxassetid://" .. (1000 + CONFIG.Kinds.HullDamage.Order))
				expect(controller(world).getState().Owner).toBe("HullDamage")
				-- (2) 미사일이 더해지면 미사일이 소유하고 손상 소리는 멈춘다
				missile(world, 1)
				world.step(TICK)
				expect(controller(world).getState().Owner).toBe("MissileApproach")
				expect(playingCount(world)).toBe(1)
				local plays = world.soundLog("Play")
				expect(plays[#plays].Sound.Name).toBe("MissileApproachSound")
				local stops = world.soundLog("Stop")
				expect(stops[#stops].Sound.Name).toBe("HullDamageSound")
				-- (3) 겹친 동안 어떤 순간에도 재생 중인 소리는 하나뿐이다. 미사일 소리는 RepeatSeconds 마다 반복된다
				for _ = 1, 30 do
					missile(world, 1) -- 서버가 다시 알린다
					world.step(TICK)
					expect(playingCount(world) <= 1).toBe(true)
				end
				local missilePlays = 0
				for _, event in world.soundLog("Play") do
					if event.Sound.Name == "MissileApproachSound" then
						missilePlays += 1
					end
				end
				expect(missilePlays >= 3).toBe(true) -- 3초 동안 0.7초 간격
				expect(missilePlays <= 6).toBe(true)
				-- (4) 미사일 해제: 미사일 소리를 멈추고 손상이 이어받는다. 수리하면 모두 멈춘다
				missile(world, 0)
				world.step(TICK)
				expect(controller(world).getState().Owner).toBe("HullDamage")
				expect(playingCount(world)).toBe(1)
				world.setVehicleAttr(model, HEALTH, 1000)
				world.step(TICK)
				expect(playingCount(world)).toBe(0)
				expect(controller(world).getState().Owner).toBeNil()
				-- (5) 한 번만 내는 경고(플레어 소진)는 켜질 때 한 번만 낸다
				leave(world)
				local flareModel = board(world, { attrs = { [COUNT] = 3 } })
				world.step(TICK)
				local before = #world.soundLog("Play")
				world.setVehicleAttr(flareModel, COUNT, 0)
				world.step(TICK)
				expect(#world.soundLog("Play")).toBe(before + 1)
				local last = world.soundLog("Play")
				expect(last[#last].Sound.Name).toBe("FlareEmptySound")
				world.step(CONFIG.FlareEmpty.OnceSeconds - 1)
				expect(#world.soundLog("Play")).toBe(before + 1) -- 반복 없음
				world.step(2) -- 문구가 사라지면 소리도 멈춘 상태
				expect(shown(world)).toBe(false)
				expect(playingCount(world)).toBe(0)
				-- (6) 조종석 본인에게만 들린다: 내리면 멈추고, 걷는 중·승객석·지상 차량에서는 소리가 나지 않는다
				leave(world)
				local _, seats = board(world, { vehicleId = HELI, health = 1 })
				missile(world, 1)
				world.step(TICK)
				expect(playingCount(world)).toBe(1)
				leave(world)
				expect(playingCount(world)).toBe(0)
				local count = #world.soundLog("Play")
				missile(world, 1) -- 걷는 중에 받은 알림
				world.step(2)
				expect(#world.soundLog("Play")).toBe(count)
				world.seatLocal(seats.SeatP1) -- 승객석
				world.step(2)
				expect(#world.soundLog("Play")).toBe(count)
				expect(playingCount(world)).toBe(0)
				world.unseatLocal()
				world.seatLocal(seats.SeatDriver) -- 운전석으로 옮기면 들린다
				world.step(TICK)
				expect(playingCount(world)).toBe(1)
				leave(world)
				local tank = board(world, { vehicleId = TANK, position = Vector3.new(0, 22, 0) })
				world.setVehicleAttr(tank, HEALTH, 1)
				count = #world.soundLog("Play")
				world.step(2)
				expect(#world.soundLog("Play")).toBe(count)
				expect(playingCount(world)).toBe(0)
				-- (7) 정리: 플레이어가 나가면 화면·소리가 사라진다
				leave(world)
				board(world, { health = 1 })
				expect(playingCount(world)).toBe(1)
				world.player.Destroying:Fire()
				expect(world.gui(GUI)).toBeNil()
				expect(playingCount(world)).toBe(0)
				noProblems(world)
			end
		)
	end)

	t.describe(
		"화면: 5개 화면에서 빨간 한 줄이 화면 안에 놓인다(겹침 0 은 HUD 점검이 지킨다)",
		function()
			t.test(
				"화면 크기마다 위치·크기가 설정대로이고 화면 밖으로 나가지 않는다(PC·터치)",
				function()
					for _, case in
						{
							{ touch = false, sizes = { { 1280, 720 } } },
							{ touch = true, sizes = { { 360, 640 }, { 667, 375 }, { 640, 300 }, { 844, 390 } } },
						}
					do
						local world = buildWorld({ screen = case.sizes[1], touchOnly = case.touch, realLayout = true })
						board(world, { health = 1 })
						missile(world, 1)
						world.step(TICK)
						for _, size in case.sizes do
							world.setViewport(size[1], size[2])
							missile(world, 1)
							world.step(TICK)
							local box = label(world)
							expect(box.Visible).toBe(true)
							expect(box.Size.XOffset).toBe(CONFIG.Ui.Width)
							expect(box.Size.YOffset).toBe(CONFIG.Ui.Height)
							expect(box.Position.XOffset >= 0 and box.Position.YOffset >= 0).toBe(true)
							expect(box.Position.XOffset + box.Size.XOffset <= size[1]).toBe(true)
							expect(box.Position.YOffset + box.Size.YOffset <= size[2]).toBe(true)
							expect(box.Active).toBe(false) -- 입력을 받지 않는다(마우스·터치가 아래로 간다)
						end
						noProblems(world)
					end
				end
			)
		end
	)
end
