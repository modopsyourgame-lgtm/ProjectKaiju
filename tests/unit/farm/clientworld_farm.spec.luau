--!nonstrict
-- 시험 지원 ClientWorld 의 10a단계 확장 스펙: opts.farm(6a 차량 부품 자동 켜기·기본 동작 불변)·Farm.Result·Farm.State 수신 흉내(fireFarmResult·fireFarmState)·
-- 스냅샷·결과 페이로드 도우미·Net.invokeServer 가짜 응답(Farm.GetState·Vehicle.Summon)·가짜 DataController(setFarmUnlocked)·가짜 시계(stepClient).
-- 파밍 클라이언트 시뮬레이션 스펙(client_farm_*·farm_client_mutation)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-10a.md §3.8·§6·§9. 세계와 무관한 부분은 farmworld.spec, 서버는 serviceworld_farm.spec.)
-- 이 스펙은 FarmController·FarmToastView·FarmGarageView 구현에 기대지 않는다: 컨트롤러는 손으로 만든 구독자로 대신한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local expect = t.expect

	local REMOTE_GET_STATE = "Farm.GetState"
	local REMOTE_STATE = "Farm.State"
	local REMOTE_RESULT = "Farm.Result"
	local HELPERS = {
		"farmOpts",
		"farmSnapshot",
		"farmResultPayload",
		"setFarmSnapshot",
		"fireFarmResult",
		"fireFarmState",
		"setFarmUnlocked",
		"farmProfile",
		"farmProfileChanged",
	}

	local function newWorld(extra)
		local opts = { farm = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러 대신 이벤트를 받는 구독자(world.fire 는 구독이 있어야 한다)
	local function subscribe(world, remote)
		local received = {}
		world.net.onClientEvent(remote, function(payload)
			table.insert(received, payload)
		end)
		return received
	end

	t.describe("opts.farm 을 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test(
			"10a 도우미·가짜 DataController 가 없고 6a 차량 부품도 강제로 켜지지 않는다",
			function()
				for _, opts in { {}, { farm = false }, { destruction = true } } do
					local world = ClientWorld.new(opts)
					for _, name in HELPERS do
						expect(world[name]).toBeNil()
					end
					expect(world.controllers.DataController).toBeNil()
					expect(world.vehicleSnapshot).toBeNil()
				end
			end
		)

		t.test("Farm.GetState 는 응답 함수가 없다(기본 서버 응답은 farm 일 때만)", function()
			local world = ClientWorld.new({ vehicle = true })
			expect(world.server[REMOTE_GET_STATE]).toBeNil()
		end)
	end)

	t.describe("opts.farm = true: 6a 차량 부품을 같이 켠다", function()
		t.test("vehicle 옵션이 자동으로 켜진다(차량 스냅샷 도우미·5b 진영 도우미)", function()
			local world = newWorld()
			expect(world.vehicleSnapshot).toBeType("function")
			expect(world.addLocalHuman).toBeType("function")
			expect(world.setFaction).toBeType("function")
			expect(world.farmOpts).toBeType("table")
		end)

		t.test("opts.vehicle = false 와는 함께 쓸 수 없다", function()
			expect(function()
				ClientWorld.new({ farm = true, vehicle = false })
			end).toThrow("opts.vehicle")
		end)

		t.test("farm 옵션 표는 그대로 world.farmOpts 로 남는다", function()
			local farm = { dataController = false }
			expect(ClientWorld.new({ farm = farm }).farmOpts).toBe(farm)
		end)
	end)

	t.describe("스냅샷·결과 도우미", function()
		t.test(
			"farmSnapshot: Seq 를 생략하면 지금까지 번호 + 1, 번호는 줄어들지 않고 낡은 번호도 만들 수 있다",
			function()
				local world = newWorld()
				expect(world.farmSnapshot().Seq).toBe(1)
				expect(world.farmSnapshot().Seq).toBe(2)
				local snapshot = world.farmSnapshot({
					Seq = 10,
					Vehicles = { Civ_Vehicle_1 = 1 },
					Mods = { Mod_Health = 2 },
					CooldownEndsAt = 5050,
					CurrentVehicleId = "Civ_Vehicle_1",
				})
				expect(snapshot.Seq).toBe(10)
				expect(snapshot.Vehicles).toEqual({ Civ_Vehicle_1 = 1 })
				expect(snapshot.Mods).toEqual({ Mod_Health = 2 })
				expect(snapshot.CooldownEndsAt).toBe(5050)
				expect(snapshot.CurrentVehicleId).toBe("Civ_Vehicle_1")
				expect(world.farmSnapshot().Seq).toBe(11)
				expect(world.farmSnapshot({ Seq = 3 }).Seq).toBe(3)
				expect(world.farmSnapshot().Seq).toBe(12)
			end
		)

		t.test(
			"farmSnapshot: 비정상 번호(NaN)도 그대로 만들고 번호 기록은 오염시키지 않는다(낡은·잘못된 응답 시험용)",
			function()
				local world = newWorld()
				local nan = world.farmSnapshot({ Seq = 0 / 0 }).Seq
				expect(nan ~= nan).toBe(true)
				expect(world.farmSnapshot().Seq).toBe(1)
			end
		)

		t.test("farmResultPayload: { Kind, ItemId?, Code } 기본 Weapon·Ok", function()
			local world = newWorld()
			expect(world.farmResultPayload()).toEqual({ Kind = "Weapon", Code = "Ok" })
			expect(world.farmResultPayload({ Kind = "Rejected", Code = "TooFar" }).Code).toBe("TooFar")
		end)
	end)

	t.describe("수신 흉내(Farm.Result·Farm.State)", function()
		t.test("fireFarmResult·fireFarmState: 구독자가 같은 페이로드를 받는다", function()
			local world = newWorld()
			local results = subscribe(world, REMOTE_RESULT)
			local states = subscribe(world, REMOTE_STATE)
			local result = world.farmResultPayload({ Kind = "Vehicle", ItemId = "Civ_Vehicle_2" })
			local snapshot = world.farmSnapshot({ Vehicles = { Civ_Vehicle_2 = 1 } })
			world.fireFarmResult(result)
			world.fireFarmState(snapshot)
			expect(#results).toBe(1)
			expect(results[1]).toBe(result)
			expect(#states).toBe(1)
			expect(states[1]).toBe(snapshot)
			expect(#subscribe(world, REMOTE_RESULT)).toBe(0) -- 새 구독자는 지난 것을 받지 않는다
		end)

		t.test(
			"아직 구독하지 않았으면 시험 오류(컨트롤러가 Start 에서 연결하기 전에 쏘는 실수를 잡는다)",
			function()
				local world = newWorld()
				expect(function()
					world.fireFarmResult(world.farmResultPayload())
				end).toThrow("아직 구독하지 않은 이벤트")
				expect(function()
					world.fireFarmState(world.farmSnapshot())
				end).toThrow("아직 구독하지 않은 이벤트")
			end
		)
	end)

	t.describe("Net.invokeServer 가짜 응답", function()
		t.test(
			"Farm.GetState 기본 응답은 호출마다 번호가 늘어나는 빈 스냅샷이고 요청 기록에 남는다",
			function()
				local world = newWorld()
				local first = world.net.invokeServer(REMOTE_GET_STATE)
				local second = world.net.invokeServer(REMOTE_GET_STATE)
				expect(first.Seq).toBe(1)
				expect(second.Seq).toBe(2)
				expect(first.Vehicles).toEqual({})
				expect(first.Mods).toEqual({})
				expect(first.CooldownEndsAt).toBe(0)
				expect(first.CurrentVehicleId).toBeNil()
				expect(#world.requestsTo(REMOTE_GET_STATE)).toBe(2)
			end
		)

		t.test(
			"setFarmSnapshot: 표는 그대로, 함수는 부를 때마다, false 는 nil 응답, nil 은 자동 스냅샷으로 되돌린다",
			function()
				local world = newWorld()
				local fixed = world.farmSnapshot({ Seq = 5 })
				world.setFarmSnapshot(fixed)
				expect(world.net.invokeServer(REMOTE_GET_STATE)).toBe(fixed)
				expect(world.net.invokeServer(REMOTE_GET_STATE)).toBe(fixed)
				local count = 0
				world.setFarmSnapshot(function()
					count += 1
					return { Seq = 100 + count }
				end)
				expect(world.net.invokeServer(REMOTE_GET_STATE).Seq).toBe(101)
				expect(world.net.invokeServer(REMOTE_GET_STATE).Seq).toBe(102)
				world.setFarmSnapshot(false)
				expect(world.net.invokeServer(REMOTE_GET_STATE)).toBeNil()
				world.setFarmSnapshot(nil)
				expect(world.net.invokeServer(REMOTE_GET_STATE)).never.toBeNil()
			end
		)

		t.test("world.server 에 직접 넣은 함수가 기본 응답보다 우선한다(기존 규약)", function()
			local world = newWorld()
			world.server[REMOTE_GET_STATE] = function()
				return { Seq = 77 }
			end
			expect(world.net.invokeServer(REMOTE_GET_STATE).Seq).toBe(77)
		end)

		t.test(
			"Vehicle.Summon 기본 응답 (true, Ok)·setSummonResult 는 6a 부품 것이 그대로 남는다(Farm 응답이 가리지 않는다)",
			function()
				local world = newWorld()
				local ok, code = world.net.invokeServer("Vehicle.Summon", "Civ_Vehicle_1")
				expect(ok).toBe(true)
				expect(code).toBe("Ok")
				world.setSummonResult(false, "NotUnlocked")
				ok, code = world.net.invokeServer("Vehicle.Summon", "Civ_Vehicle_1")
				expect(ok).toBe(false)
				expect(code).toBe("NotUnlocked")
				local requests = world.requestsTo("Vehicle.Summon")
				expect(#requests).toBe(2)
				expect(requests[1].args[1]).toBe("Civ_Vehicle_1")
				expect(world.net.invokeServer("Vehicle.GetState")).never.toBeNil() -- 6a 의 다른 기본 응답도 그대로
			end
		)
	end)

	t.describe("가짜 DataController(해금 표)", function()
		t.test(
			"비어 있을 때만 들어가고 getProfile() = { Unlocked = {} }·ProfileChanged 시그널이 있다",
			function()
				local world = newWorld()
				local controller = world.controllers.DataController
				expect(controller.getProfile()).toBe(world.farmProfile)
				expect(world.farmProfile.Unlocked).toEqual({})
				expect(controller.ProfileChanged).toBe(world.farmProfileChanged)
			end
		)

		t.test(
			"setFarmUnlocked: 해금 표를 복사해 바꾸고 ProfileChanged 를 한 번 쏜다(nil 이면 빈 표)",
			function()
				local world = newWorld()
				local changes = 0
				world.farmProfileChanged:Connect(function()
					changes += 1
				end)
				local unlocked = { Civ_Vehicle_1 = true }
				world.setFarmUnlocked(unlocked)
				unlocked.Civ_Vehicle_2 = true
				expect(world.controllers.DataController.getProfile().Unlocked).toEqual({ Civ_Vehicle_1 = true })
				expect(changes).toBe(1)
				world.setFarmUnlocked(nil)
				expect(world.farmProfile.Unlocked).toEqual({})
				expect(changes).toBe(2)
			end
		)

		t.test("noProfile = true 면 getProfile() 이 nil(프로필을 아직 못 받은 때)", function()
			local world = newWorld({ farm = { noProfile = true } })
			expect(world.controllers.DataController.getProfile()).toBeNil()
		end)

		t.test("dataController = false 면 가짜를 넣지 않고 setFarmUnlocked 는 오류", function()
			local world = newWorld({ farm = { dataController = false } })
			expect(world.controllers.DataController).toBeNil()
			expect(function()
				world.setFarmUnlocked({})
			end).toThrow("DataController")
		end)

		t.test(
			"진짜 DataController 를 컨트롤러 목록에 두면 가짜가 아니라 그것이 쓰인다(가짜 도우미는 오류)",
			function()
				local world = newWorld({ controllers = { "DataController" } })
				expect(world.controllers.DataController.getProfile).toBeType("function")
				expect(world.controllers.DataController).never.toBe(nil)
				expect(world.farmProfile).toBeNil() -- 가짜 프로필은 만들어지지 않았다 — 진짜가 이 이름을 가졌다
			end
		)
	end)

	t.describe("시계(stepClient)", function()
		t.test("가짜 시계를 흘리고 Heartbeat 를 걸음마다 쏜다", function()
			local world = newWorld()
			local beats = 0
			world.heartbeat:Connect(function()
				beats += 1
			end)
			local before = world.now
			world.stepClient(1, 0.25)
			expect(world.now - before).toBeNear(1, 1e-6)
			expect(beats).toBe(4)
		end)

		t.test(
			"플레이어 속성 도우미는 5b 것을 그대로 쓴다(진영·단계를 서버가 바꾼 것처럼)",
			function()
				local world = newWorld()
				world.addLocalHuman({ faction = "Civilian" })
				expect(world.player:GetAttribute("Faction")).toBe("Civilian")
				world.setFaction("Military")
				expect(world.player:GetAttribute("Faction")).toBe("Military")
				world.setPhase("Dead")
				expect(world.player:GetAttribute("SpawnPhase")).toBe("Dead")
			end
		)
	end)
end
