--!nonstrict
-- D-400 공중 표적 유도탄 클라이언트(Controllers/AirLockController + Ui/AirLockView + AircraftWarningController 의 락온 경고) 시뮬레이션 스펙.
-- 진짜 AirLockController·AircraftWarningController·AircraftController·View·순수 규칙을 ClientWorld(opts.aircraft)의 가짜 세계에서 실행한다.
--   무기 컨트롤러(VehicleWeaponController)만 가짜다: 클라이언트 가짜 세계는 장비 확장 차량(Eq_Fighter_11)의 모델·무기 표를 만들지 못한다. 진짜 슬롯 3 발사 경로는 airlock_service_sim 이 서버에서 끝까지 확인한다.
-- 확인하는 것: 3 키·휠·터치 전환 버튼이 무기 컨트롤러의 슬롯 선택을 부른다(새 키·버튼 없음)·공중 표적 유도탄을 고르면 서버로 boolean 하나만 알린다(다시 알리는 간격·해제 한 번)·
--   다른 무기·내림·승객석에서는 알리지 않는다·서버 상태(Acquiring/Locked)를 받아 안내 글자(탐색·락온 중 %·락온 완료)와 표적 위 사각 표시를 그린다·알림이 끊기면 탐색 중으로 돌아간다·
--   모양이 틀린 알림은 버린다·락온 경고(AircraftWarning.Lock) 문구와 연속음(Looped)·미사일 접근이 소리를 가져갔다 돌려주면 연속음이 다시 이어진다·만료·해제.
-- 확인하지 못하는 것: 실제 화면 모양·실제 소리·네트워크 전달 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local LockConfig = t.load("shared/Config/AirLock")
	local WarningConfig = t.load("shared/Config/AircraftWarning")

	local PLAIN, HELI = "Mil_Fighter_T1", "Mil_Heli_T1"
	local AAM, AAM_EXT, GUN = "VWpn_AirToAir_T1", "VWpn_AirToAir_T1_Fighter_4", "VWpn_AutoCannon_T1"
	local SELECT, STATE = Names.Remote.AirLockSelect, Names.Remote.AirLockState
	local LOCK_WARN, MISSILE_WARN = Names.Remote.AircraftWarningLock, Names.Remote.AircraftWarningMissile
	local GUI, LABEL, MARKER = "AirLockHud", "AirLockText", "AirLockMarker"
	local WARN_GUI, WARN_LABEL = "AircraftWarningHud", "AircraftWarningText"
	local TICK = 0.1

	-- HUD 빈자리 탐색(CoordinationLayout)은 세계마다 처음 쓸 때 약 9초가 걸려서 배치가 시험 대상이 아닌 시험은 가짜 배치를 쓴다(실제 배치는 hud_scenes 가 확인한다).
	local function stubLayout()
		return {
			["Ui/CoordinationLayout"] = {
				new = function()
					return function() end
				end,
			},
		}
	end

	-- 가짜 무기 컨트롤러: 활성 무기 ID 와 슬롯 선택 호출 기록만 가진다(AirLockController 가 읽는 getActiveWeaponId, AircraftController 가 부르는 setActiveSlot·cycleSlot)
	local function fakeWeapon(world)
		local fake = { activeId = GUN, calls = {} }
		function fake.getActiveWeaponId()
			return fake.activeId
		end
		function fake.setActiveSlot(index)
			table.insert(fake.calls, { "setActiveSlot", index })
			fake.activeId = if index == 3 then AAM_EXT else GUN
			return true
		end
		function fake.cycleSlot(step)
			table.insert(fake.calls, { "cycleSlot", step })
			return 1
		end
		world.controllers.VehicleWeaponController = fake
		return fake
	end

	-- opts.controllers = 읽어 들일 컨트롤러 목록, opts.config = function(config) 추가 패치(ClientWorld 는 섹션 표 전체를 함수로 받는다)
	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = o.controllers or { "AircraftController", "AirLockController", "AircraftWarningController" },
			aircraft = true,
			touchOnly = o.touchOnly,
			clientOverrides = stubLayout,
			config = function(config)
				-- 공중 표적 유도탄 설정이 확장 ID 에도 같이 붙어 있는 실제 게임(Config.Equipment 확장)을 흉내 낸다
				config.VehicleWeapons[AAM_EXT] = config.VehicleWeapons[AAM]
				if o.config ~= nil then
					o.config(config)
				end
			end,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 104, 0) })
		world.addGround(0)
		world.boot()
		world.weapon = fakeWeapon(world)
		return world
	end

	-- 항공기에 앉는다(운전석). 돌려주는 값: 모델, 좌석 표
	local function board(world, vehicleId, o)
		o = o or {}
		world.aimCameraAt(Vector3.new(0, 100, -300), Vector3.new(0, 105, 30))
		return world.addDrivenAircraft(vehicleId or PLAIN, { position = Vector3.new(0, 100, 0), seat = o.seat })
	end

	local function selects(world)
		return world.firedServer(SELECT)
	end

	local function lastSelect(world)
		local list = selects(world)
		return list[#list]
	end

	local function lockController(world)
		return world.controllers.AirLockController
	end

	local function label(world)
		return world.get(GUI, LABEL)
	end

	local function marker(world)
		return world.get(GUI, MARKER)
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

	local function soundNamed(world, name)
		for _, sound in sounds(world) do
			if sound.Name == name then
				return sound
			end
		end
		return nil
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 서버가 보내는 고정 상태 알림 모양
	local function sendState(world, phase, target, since)
		world.fire(STATE, {
			Phase = phase,
			Target = target,
			Since = since or world.serverTime(),
			LockSeconds = LockConfig.LockSeconds,
			ServerTime = world.serverTime(),
		})
	end

	-- 화면 가운데 앞(기수 방향)에 표적 기체를 놓는다
	local function targetAhead(world)
		local model = world.addVehicleModel(PLAIN, { position = Vector3.new(0, 105, -300) })
		return model
	end

	t.describe(
		"선택 알림: 공중 표적 유도탄(슬롯 3)을 고른 동안만 boolean 하나를 보낸다",
		function()
			t.test(
				"3 키는 기존 항공 무기 선택 경로(setActiveSlot 3)로 간다 — 새 키·버튼이 아니다",
				function()
					local world = newWorld()
					board(world)
					world.input.tap("One")
					world.input.tap("Two")
					world.input.tap("Three")
					expect(world.weapon.calls).toEqual({
						{ "setActiveSlot", 1 },
						{ "setActiveSlot", 2 },
						{ "setActiveSlot", 3 },
					})
				end
			)

			t.test("고르면 true, 같은 간격마다 다시, 다른 무기로 바꾸면 false 한 번", function()
				local world = newWorld()
				board(world)
				world.step(TICK)
				expect(#selects(world)).toBe(0) -- 기관포(슬롯 1): 아무것도 보내지 않는다
				world.input.tap("Three")
				world.step(TICK)
				expect(#selects(world)).toBe(1)
				expect(#lastSelect(world).args).toBe(1)
				expect(lastSelect(world).args[1]).toBe(true)
				-- SendInterval 안에서는 더 보내지 않고, 지나면 다시 보낸다
				world.step(LockConfig.Ui.SendInterval * 0.5, TICK)
				expect(#selects(world)).toBe(1)
				world.step(LockConfig.Ui.SendInterval, TICK)
				expect(#selects(world)).toBe(2)
				world.step(LockConfig.Ui.SendInterval * 2, TICK)
				expect(#selects(world) >= 4).toBe(true)
				-- 다른 무기로 바꾸면 false 한 번, 그 뒤로는 보내지 않는다
				world.input.tap("One")
				world.step(TICK)
				expect(lastSelect(world).args[1]).toBe(false)
				local count = #selects(world)
				world.step(LockConfig.Ui.SendInterval * 3, TICK)
				expect(#selects(world)).toBe(count)
				noProblems(world)
			end)

			t.test(
				"선택 알림은 항상 인자 하나(boolean)뿐이다(표적·위치·시간을 싣지 않는다)",
				function()
					local world = newWorld()
					board(world)
					world.input.tap("Three")
					world.step(LockConfig.Ui.SendInterval * 3, TICK)
					world.input.tap("One")
					world.step(TICK)
					expect(#selects(world) >= 2).toBe(true)
					for _, record in selects(world) do
						expect(#record.args).toBe(1)
						expect(type(record.args[1])).toBe("boolean")
					end
				end
			)

			t.test("내리면 해제를 알린다", function()
				local world = newWorld()
				board(world)
				world.input.tap("Three")
				world.step(TICK)
				expect(lastSelect(world).args[1]).toBe(true)
				world.unseatLocal()
				world.fakeWeaponLeft = true
				world.weapon.activeId = nil -- 앉아 있지 않으면 무기 컨트롤러의 활성 무기가 없다
				world.step(TICK)
				expect(lastSelect(world).args[1]).toBe(false)
			end)

			t.test(
				"터치: 무기 전환 버튼(기존)이 슬롯을 돌린다 — 공중 표적 유도탄용 새 버튼은 없다",
				function()
					local world = newWorld({ touchOnly = true })
					board(world)
					world.tapButton(world.get("AircraftHud", "SwitchButton"))
					world.tapButton(world.get("AircraftHud", "SwitchButton"))
					expect(world.weapon.calls).toEqual({ { "cycleSlot", 1 }, { "cycleSlot", 1 } })
					-- 돌려서 3번에 닿았다고 하면(무기 컨트롤러의 활성 무기가 공중 표적 유도탄) 알린다
					world.weapon.activeId = AAM_EXT
					world.step(TICK)
					expect(lastSelect(world).args[1]).toBe(true)
					expect(world.get(GUI, LABEL) ~= nil).toBe(true)
					noProblems(world)
				end
			)

			t.test(
				"기본 무기·확장 ID 모두 Config.VehicleWeapons[무기].AirLock 이 있을 때만 공중 표적 유도탄으로 본다",
				function()
					local world = newWorld()
					board(world)
					world.weapon.activeId = GUN
					world.step(LockConfig.Ui.SendInterval * 2, TICK)
					expect(#selects(world)).toBe(0)
					world.weapon.activeId = AAM -- 기본 ID
					world.step(TICK)
					expect(#selects(world)).toBe(1)
					world.weapon.activeId = "VWpn_Unknown_T1" -- 설정에 없는 ID 는 공중 표적 유도탄이 아니다
					world.step(TICK)
					expect(lastSelect(world).args[1]).toBe(false)
				end
			)

			t.test("활성 무기가 없으면(승객석·걷는 중) 알리지 않는다", function()
				local world = newWorld()
				board(world, HELI, { seat = "SeatP1" })
				world.weapon.activeId = nil
				world.step(LockConfig.Ui.SendInterval * 3, TICK)
				expect(#selects(world)).toBe(0)
				expect(label(world).Visible).toBe(false)
			end)

			t.test("Config.AirLock.Enabled = false 면 알리지 않고 화면도 없다", function()
				local world = newWorld({
					config = function(config)
						config.AirLock.Enabled = false
					end,
				})
				board(world)
				world.input.tap("Three")
				world.step(LockConfig.Ui.SendInterval * 2, TICK)
				expect(#selects(world)).toBe(0)
				expect(label(world).Visible).toBe(false)
			end)
		end
	)

	t.describe("화면: 안내 글자와 표적 위 사각 표시", function()
		t.test("고르기 전에는 숨고, 고르면 '탐색'이 보인다", function()
			local world = newWorld()
			board(world)
			world.step(TICK)
			expect(label(world).Visible).toBe(false)
			expect(marker(world).Visible).toBe(false)
			world.input.tap("Three")
			world.step(TICK)
			expect(label(world).Visible).toBe(true)
			expect(label(world).Text).toBe(Strings.AirLock.Searching)
			expect(marker(world).Visible).toBe(false) -- 표적이 없으면 사각 표시도 없다
			expect(lockController(world).getState().Kind).toBe("Searching")
		end)

		t.test("고정 중이면 진행률(%)과 흰 사각 표시, 고정되면 '락온 완료'와 빨강", function()
			local world = newWorld()
			board(world)
			world.input.tap("Three")
			local enemy = targetAhead(world)
			world.step(TICK)
			sendState(world, "Acquiring", enemy, world.serverTime() - LockConfig.LockSeconds * 0.5)
			world.step(TICK)
			-- 절반(0.75/1.5초) 지난 시점에서 한 틱 안팎: 50~60% 사이의 "락온 중 N%"
			local percent = tonumber(string.match(label(world).Text, "(%d+)%%"))
			expect(percent ~= nil and percent >= 50 and percent <= 60).toBe(true)
			expect(label(world).Text).toBe(string.format(Strings.AirLock.Acquiring, percent))
			expect(marker(world).Visible).toBe(true)
			local acquiring = LockConfig.Ui.AcquiringColor
			local stroke = marker(world):FindFirstChildOfClass("UIStroke")
			expect(stroke.Color.R).toBe(acquiring[1])
			expect(stroke.Color.G).toBe(acquiring[2])
			expect(stroke.Color.B).toBe(acquiring[3])
			sendState(world, "Locked", enemy)
			world.step(TICK)
			expect(label(world).Text).toBe(Strings.AirLock.Locked)
			expect(marker(world).Visible).toBe(true)
			local locked = LockConfig.Ui.LockedColor
			expect(stroke.Color.R).toBe(locked[1])
			expect(stroke.Color.G).toBe(locked[2])
			expect(stroke.Color.B).toBe(locked[3])
			expect(label(world).TextColor3.R).toBe(LockConfig.Ui.LockedTextColor[1])
			expect(label(world).TextColor3.G).toBe(LockConfig.Ui.LockedTextColor[2])
			expect(lockController(world).getState().Phase).toBe("Locked")
			noProblems(world)
		end)

		t.test("진행률은 99% 를 넘지 않는다(100 은 '락온 완료'가 알려진 뒤에만)", function()
			local world = newWorld()
			board(world)
			world.input.tap("Three")
			local enemy = targetAhead(world)
			world.step(TICK)
			sendState(world, "Acquiring", enemy, world.serverTime() - LockConfig.LockSeconds * 3)
			world.step(TICK)
			expect(label(world).Text).toBe(string.format(Strings.AirLock.Acquiring, 99))
		end)

		t.test(
			"서버 알림이 Ui.ExpireSeconds 넘게 오지 않으면 '탐색'으로 돌아가고 표시가 사라진다",
			function()
				local world = newWorld()
				board(world)
				world.input.tap("Three")
				local enemy = targetAhead(world)
				world.step(TICK)
				sendState(world, "Locked", enemy)
				world.step(TICK)
				expect(label(world).Text).toBe(Strings.AirLock.Locked)
				world.step(LockConfig.Ui.ExpireSeconds + 0.5, TICK)
				expect(label(world).Text).toBe(Strings.AirLock.Searching)
				expect(marker(world).Visible).toBe(false)
			end
		)

		t.test("서버가 None 을 보내면 바로 '탐색'으로 돌아간다", function()
			local world = newWorld()
			board(world)
			world.input.tap("Three")
			local enemy = targetAhead(world)
			world.step(TICK)
			sendState(world, "Locked", enemy)
			world.step(TICK)
			sendState(world, "None", nil)
			world.step(TICK)
			expect(label(world).Text).toBe(Strings.AirLock.Searching)
			expect(marker(world).Visible).toBe(false)
		end)

		t.test("다른 무기로 바꾸면 화면이 바로 사라지고, 고정 상태도 지워진다", function()
			local world = newWorld()
			board(world)
			world.input.tap("Three")
			local enemy = targetAhead(world)
			world.step(TICK)
			sendState(world, "Locked", enemy)
			world.step(TICK)
			world.input.tap("One")
			world.step(TICK)
			expect(label(world).Visible).toBe(false)
			expect(marker(world).Visible).toBe(false)
			world.input.tap("Three")
			world.step(TICK)
			expect(label(world).Text).toBe(Strings.AirLock.Searching) -- 다시 골라도 낡은 고정은 남지 않는다
		end)

		t.test("표적이 화면 밖(뒤)이면 사각 표시를 그리지 않는다", function()
			local world = newWorld()
			board(world)
			world.input.tap("Three")
			local behind = world.addVehicleModel(PLAIN, { position = Vector3.new(0, 105, 400) })
			world.step(TICK)
			sendState(world, "Locked", behind)
			world.step(TICK)
			expect(label(world).Text).toBe(Strings.AirLock.Locked)
			expect(marker(world).Visible).toBe(false)
		end)

		t.test(
			"모양이 틀린 알림(알 수 없는 단계·Model 이 아닌 표적·표가 아님)은 버린다",
			function()
				local world = newWorld()
				board(world)
				world.input.tap("Three")
				world.step(TICK)
				local before = lockController(world).getState().Received
				world.fire(STATE, "Locked")
				world.fire(STATE, { Phase = "Nope" })
				world.fire(STATE, { Phase = 5 })
				world.fire(STATE, { Phase = "Locked", Target = world.newInstance("Part") })
				world.step(TICK)
				expect(lockController(world).getState().Received).toBe(before)
				expect(label(world).Text).toBe(Strings.AirLock.Searching)
				noProblems(world)
			end
		)
	end)

	t.describe("락온 경고(AircraftWarning.Lock): 문구와 연속음", function()
		-- 소리는 SoundId 를 채운 세계가 필요하다(SoundId 가 비면 문구만 나온다).
		local function warnWorld()
			local world = newWorld({
				controllers = { "AircraftController", "AircraftWarningController" },
				config = function(config)
					for _, entry in config.AircraftWarning.Kinds do
						entry.SoundId = "100" .. tostring(entry.Order)
					end
				end,
			})
			board(world, PLAIN)
			return world
		end

		local function warnText(world)
			local gui = world.get(WARN_GUI, WARN_LABEL)
			return if gui.Visible then gui.Text else nil
		end

		t.test(
			"Count 1 이 오면 빨간 락온 문구와 연속(Looped) 소리가 켜지고, 해제하면 꺼진다",
			function()
				local world = warnWorld()
				world.step(TICK)
				expect(warnText(world)).toBeNil()
				world.fire(LOCK_WARN, { Count = 1, ServerTime = world.serverTime() })
				world.step(TICK)
				expect(warnText(world)).toBe(Strings.AircraftWarning.LockOn)
				local sound = soundNamed(world, "LockOnSound")
				expect(sound ~= nil).toBe(true)
				expect(sound.Looped).toBe(true) -- 연속음
				expect(sound.IsPlaying).toBe(true)
				world.fire(LOCK_WARN, { Count = 0, ServerTime = world.serverTime() })
				world.step(TICK)
				expect(warnText(world)).toBeNil()
				expect(sound.IsPlaying).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"알림이 Lock.ExpireSeconds 넘게 오지 않으면 스스로 꺼진다(켜진 채 남지 않는다)",
			function()
				local world = warnWorld()
				world.fire(LOCK_WARN, { Count = 1, ServerTime = world.serverTime() })
				world.step(TICK)
				expect(warnText(world)).toBe(Strings.AircraftWarning.LockOn)
				world.step(WarningConfig.Lock.ExpireSeconds + 0.5, TICK)
				expect(warnText(world)).toBeNil()
				expect(soundNamed(world, "LockOnSound").IsPlaying).toBe(false)
			end
		)

		t.test(
			"미사일 접근이 소리를 가져가면 연속음이 멈추고, 미사일이 사라지면 연속음이 다시 이어진다",
			function()
				local world = warnWorld()
				world.fire(LOCK_WARN, { Count = 1, ServerTime = world.serverTime() })
				world.step(TICK)
				expect(soundNamed(world, "LockOnSound").IsPlaying).toBe(true)
				-- 발사: 미사일 접근(Order 1)이 소리를 맡는다. 문구는 둘 다 보인다(Order 순서).
				world.fire(MISSILE_WARN, { Count = 1, Nearest = 900, ServerTime = world.serverTime() })
				world.step(TICK)
				expect(soundNamed(world, "MissileApproachSound").IsPlaying).toBe(true)
				expect(soundNamed(world, "LockOnSound").IsPlaying).toBe(false)
				expect(warnText(world)).toBe(
					table.concat(
						{ Strings.AircraftWarning.MissileApproach, Strings.AircraftWarning.LockOn },
						WarningConfig.Ui.Separator
					)
				)
				-- 미사일이 사라졌다(해제): 아직 고정이 이어지면 연속음이 다시 이어진다
				world.fire(LOCK_WARN, { Count = 1, ServerTime = world.serverTime() }) -- 만료 방지(서버가 계속 알린다)
				world.fire(MISSILE_WARN, { Count = 0, ServerTime = world.serverTime() })
				world.step(TICK)
				expect(soundNamed(world, "MissileApproachSound").IsPlaying).toBe(false)
				expect(soundNamed(world, "LockOnSound").IsPlaying).toBe(true)
				expect(warnText(world)).toBe(Strings.AircraftWarning.LockOn)
			end
		)

		t.test("승객석·걷는 중에는 락온 경고가 보이지도 들리지도 않는다", function()
			local world = warnWorld()
			world.unseatLocal()
			world.step(TICK)
			world.fire(LOCK_WARN, { Count = 1, ServerTime = world.serverTime() })
			world.step(TICK)
			expect(warnText(world)).toBeNil()
			local sound = soundNamed(world, "LockOnSound")
			expect(sound == nil or sound.IsPlaying == false).toBe(true)
		end)

		t.test("모양이 틀린 락온 알림은 버린다", function()
			local world = warnWorld()
			world.fire(LOCK_WARN, "Count")
			world.fire(LOCK_WARN, { Count = -1 })
			world.fire(LOCK_WARN, { Count = "1" })
			world.fire(LOCK_WARN, {})
			world.step(TICK)
			expect(warnText(world)).toBeNil()
			noProblems(world)
		end)
	end)
end
