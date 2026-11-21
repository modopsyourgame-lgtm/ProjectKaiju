--!nonstrict
-- D-401 지상 발사차 무기 전환(Controllers/GroundWeaponSwitchController + Ui/GroundWeaponSwitchView + Logic/GroundWeaponSwitch) 클라이언트 시뮬레이션 스펙.
-- 진짜 컨트롤러·View·순수 규칙을 ClientWorld 의 가짜 세계에서 실행한다. 무기 컨트롤러(VehicleWeaponController)만 가짜다(슬롯 수·cycleSlot 호출 기록만 가진다 — 진짜 슬롯 선택은 항공·함선 시험이 확인한다).
-- 확인하는 것: 슬롯이 둘인 지상 차량 운전석에서 PC 키(Q)·터치 버튼이 cycleSlot(1)을 부른다·슬롯 하나인 차량(전차)·승객석·걷는 중·꺼진 설정에서는 아무 일도 없다·터치 버튼은 터치 + 조건이 맞을 때만 보인다·
--   서버로는 아무것도 보내지 않는다(새 리모트 없음).
-- 확인하지 못하는 것: 버튼의 실제 자리·모양(HUD 겹침 점검 hud_scenes 가 확인)·실제 입력 장치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")

	local LAUNCHER, TANK = "Mil_MissileLauncher_T1", "Mil_Tank_T1"
	local GUI, BUTTON = "GroundWeaponSwitch", "GroundSwitchButton"
	local TICK = 0.1

	-- HUD 빈자리 탐색은 세계마다 처음 쓸 때 오래 걸려서 가짜 배치를 쓴다(실제 배치는 hud_scenes 가 확인한다).
	local function stubLayout()
		return {
			["Ui/CoordinationLayout"] = {
				new = function()
					return function() end
				end,
			},
		}
	end

	-- 가짜 무기 컨트롤러: 슬롯 수와 cycleSlot 호출 기록만 가진다
	local function fakeWeapon(world, slotCount)
		local fake = { slots = slotCount, calls = {} }
		function fake.getState()
			return { SlotCount = fake.slots, Active = true }
		end
		function fake.cycleSlot(step)
			table.insert(fake.calls, step)
			return 1
		end
		world.controllers.VehicleWeaponController = fake
		return fake
	end

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "GroundWeaponSwitchController" },
			projectile = true,
			touchOnly = o.touchOnly,
			clientOverrides = stubLayout,
			config = function(config)
				if o.config ~= nil then
					o.config(config)
				end
			end,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.boot()
		world.weapon = fakeWeapon(world, o.slots or 2)
		return world
	end

	local function board(world, vehicleId, seat)
		world.aimCameraAt(Vector3.new(0, 10, 20), Vector3.new(0, 5, 0))
		return world.addDrivenVehicle(vehicleId or LAUNCHER, { position = Vector3.new(0, 4, 0), seat = seat })
	end

	local function button(world)
		return world.get(GUI, BUTTON)
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("PC 키(Q): 슬롯이 둘인 지상 발사차 운전석에서만 다음 무기로 넘긴다", function()
		t.test("발사차 운전석에서 Q 를 누르면 기존 cycleSlot(1)을 부른다", function()
			local world = newWorld()
			board(world)
			world.step(TICK)
			world.input.tap("Q")
			expect(world.weapon.calls).toEqual({ 1 })
			world.input.tap("Q")
			expect(world.weapon.calls).toEqual({ 1, 1 })
			expect(world.controllers.GroundWeaponSwitchController.getState().Switches).toBe(2)
			noProblems(world)
		end)

		t.test("서버로는 아무것도 보내지 않는다(새 리모트·인자 없음)", function()
			local world = newWorld()
			board(world)
			world.step(TICK)
			world.input.tap("Q")
			for _, remote in { "VehicleFire", "VehicleReload", "VehicleAim", "AirLockSelect" } do
				expect({ remote, #world.firedServer(Names.Remote[remote]) }).toEqual({ remote, 0 })
			end
		end)

		t.test("슬롯이 하나인 차량(전차·슬롯 1)에서는 아무 일도 없다", function()
			local world = newWorld({ slots = 1 })
			board(world, TANK)
			world.step(TICK)
			world.input.tap("Q")
			expect(#world.weapon.calls).toBe(0)
			expect(world.controllers.GroundWeaponSwitchController.getState().Available).toBe(false)
		end)

		t.test("승객석에서는 아무 일도 없다(운전석만)", function()
			local world = newWorld()
			board(world, LAUNCHER, "SeatP1")
			world.step(TICK)
			world.input.tap("Q")
			expect(#world.weapon.calls).toBe(0)
		end)

		t.test("차량에 타지 않았으면 아무 일도 없다", function()
			local world = newWorld()
			world.step(TICK)
			world.input.tap("Q")
			expect(#world.weapon.calls).toBe(0)
			expect(world.controllers.GroundWeaponSwitchController.getState().Available).toBe(false)
		end)

		t.test("다른 키는 무시한다", function()
			local world = newWorld()
			board(world)
			world.step(TICK)
			world.input.tap("E")
			world.input.tap("One")
			expect(#world.weapon.calls).toBe(0)
		end)

		t.test("설정을 끄면(Enabled = false) 동작하지 않는다", function()
			local world = newWorld({
				config = function(config)
					config.GroundWeaponSwitch.Enabled = false
				end,
			})
			board(world)
			world.step(TICK)
			world.input.tap("Q")
			expect(#world.weapon.calls).toBe(0)
		end)
	end)

	t.describe("터치 버튼: 터치 + 슬롯 둘 이상인 지상 차량 운전석에서만 보인다", function()
		t.test("PC 에서는 버튼이 보이지 않는다", function()
			local world = newWorld()
			board(world)
			world.step(TICK)
			expect(button(world).Visible).toBe(false)
		end)

		t.test("터치에서 발사차 운전석이면 보이고, 누르면 cycleSlot(1)을 부른다", function()
			local world = newWorld({ touchOnly = true })
			expect(button(world).Visible).toBe(false) -- 타기 전에는 숨김
			board(world)
			world.step(TICK)
			expect(button(world).Visible).toBe(true)
			expect(button(world).Text).toBe(world.config.Strings.GroundWeaponSwitch.Button)
			world.click(button(world))
			expect(world.weapon.calls).toEqual({ 1 })
			noProblems(world)
		end)

		t.test("슬롯이 하나인 차량이나 승객석에서는 숨는다", function()
			local single = newWorld({ touchOnly = true, slots = 1 })
			board(single, TANK)
			single.step(TICK)
			expect(button(single).Visible).toBe(false)
			local passenger = newWorld({ touchOnly = true })
			board(passenger, LAUNCHER, "SeatP1")
			passenger.step(TICK)
			expect(button(passenger).Visible).toBe(false)
		end)

		t.test("눌러도 조건이 안 맞으면(내린 뒤) 무기를 넘기지 않는다", function()
			local world = newWorld({ touchOnly = true })
			board(world)
			world.step(TICK)
			world.weapon.slots = 1
			world.click(button(world))
			expect(#world.weapon.calls).toBe(0)
		end)
	end)
end
