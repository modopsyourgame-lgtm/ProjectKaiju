--!nonstrict
-- 시험 지원 ClientWorld 의 7단계(7b) 확장 스펙: opts.carrier(함선·항공 부품 자동 켜기·기본 동작 불변)·가짜 Net.invokeServer("Spawn.GetChoices"·"Spawn.SetChoice") 응답과 호출 기록·
-- Spawn.ChoiceChanged 수신 흉내·Vehicle.GetState 스냅샷의 BasePads·Deck 필드.
-- 스폰 선택·소환 창 클라이언트 시뮬레이션 스펙(client_spawnchoice_*·client_vehicle_summon_deck_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-7b.md §9.1. 서버는 serviceworld_carrier, 세계와 무관한 부분은 carrierworld 스펙.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local CarrierWorld = require("../../support/CarrierWorld")
	local expect = t.expect

	local GET, SET, CHANGED = "Spawn.GetChoices", "Spawn.SetChoice", "Spawn.ChoiceChanged"
	local VehicleData = t.load("shared/Data/Vehicles")
	local HELPERS = {
		"choiceEntry",
		"choicesSnapshot",
		"setChoicesResponse",
		"setSetChoiceResponse",
		"getChoicesCalls",
		"setChoiceCalls",
		"clearChoiceCalls",
		"fireChoiceChanged",
		"carrierOpts",
	}

	local function newWorld(extra)
		local opts = { carrier = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	t.describe("opts.carrier 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("7b 도우미가 없고 Spawn 리모트는 서버 핸들러가 없다는 오류다", function()
			for _, opts in
				{
					{},
					{ vehicle = true },
					{ projectile = true },
					{ aircraft = true },
					{ ship = true },
					{ carrier = false },
				}
			do
				local world = ClientWorld.new(opts)
				for _, key in HELPERS do
					expect(world[key]).toBeNil()
				end
			end
			local world = ClientWorld.new({ ship = true })
			for _, remote in { GET, SET } do
				expect(function()
					world.net.invokeServer(remote)
				end).toThrow("서버 핸들러가 없다")
			end
		end)

		t.test("vehicleSnapshot 은 BasePads·Deck 을 담지 않는다(7a 와 같은 표)", function()
			local world = ClientWorld.new({ vehicle = true })
			local snapshot = world.vehicleSnapshot({ BasePads = { Air = "Busy" }, Deck = "Ready" })
			expect(snapshot.BasePads).toBeNil()
			expect(snapshot.Deck).toBeNil()
		end)
	end)

	t.describe("opts.carrier 옵션 해석", function()
		t.test("함선(7a)·항공(6c)·6b·6a·5b·5a 부품을 같이 켠다", function()
			local world = newWorld()
			expect(world.addDrivenShip).toBeType("function") -- 7a
			expect(world.addDrivenAircraft).toBeType("function") -- 6c
			expect(world.pressButton).toBeType("function") -- 6b
			expect(world.addVehicleModel).toBeType("function") -- 6a
			expect(world.keyDown).toBeType("function") -- 5b
			for _, key in HELPERS do
				expect(world[key]).never.toBeNil()
			end
			expect(world.runSource('return game:GetService("ContextActionService")')).toBe(world.actionService)
		end)

		t.test("opts.ship·opts.aircraft·opts.projectile = false 와는 함께 못 쓴다", function()
			for _, opts in { { ship = false }, { aircraft = false }, { projectile = false } } do
				opts.carrier = true
				expect(function()
					ClientWorld.new(opts)
				end).toThrow("opts.carrier")
			end
		end)
	end)

	t.describe("Net.invokeServer(Spawn.GetChoices) 가짜 응답", function()
		t.test(
			"기본 응답은 번호가 늘어나는 빈 스냅샷이고 호출 횟수·요청 기록이 남는다",
			function()
				local world = newWorld()
				expect(world.getChoicesCalls()).toBe(0)
				local first = world.net.invokeServer(GET, "무시되는 인자")
				local second = world.net.invokeServer(GET)
				expect(first).toEqual({ Seq = 1, Carriers = {} })
				expect(first.Current).toBeNil()
				expect(second.Seq).toBe(2)
				expect(world.getChoicesCalls()).toBe(2)
				expect(#world.requestsTo(GET)).toBe(2)
				expect(world.requestsTo(GET)[1].args[1]).toBe("무시되는 인자")
			end
		)

		t.test(
			"choicesSnapshot: Seq 를 주면 그대로, 안 주면 지난 번호 + 1, 항목 표는 복사한다",
			function()
				local world = newWorld()
				local entry = world.choiceEntry({ Id = "C3", OwnerName = "Kim", IsMine = true })
				local carriers = { entry }
				local snapshot = world.choicesSnapshot({ Seq = 7, Current = "C3", Carriers = carriers })
				expect(snapshot.Seq).toBe(7)
				expect(snapshot.Current).toBe("C3")
				expect(snapshot.Carriers).toEqual({ { Id = "C3", OwnerName = "Kim", IsMine = true, DeckUsable = true } })
				expect(snapshot.Carriers).never.toBe(carriers)
				expect(world.choicesSnapshot().Seq).toBe(8)
				expect(world.choicesSnapshot({ Seq = 2 }).Seq).toBe(2) -- 번호를 되감아도 그대로 준다(옛 응답 시험용)
				expect(world.choicesSnapshot().Seq).toBe(9) -- 다음 자동 번호는 가장 큰 값 + 1
			end
		)

		t.test(
			"표는 그대로(같은 표)·함수는 부를 때마다·false 는 nil 응답·RAISE 는 오류·nil 은 기본으로 돌아간다",
			function()
				local world = newWorld()
				local given = world.choicesSnapshot({ Current = "C1" })
				world.setChoicesResponse(given)
				expect(world.net.invokeServer(GET)).toBe(given)
				local calls = 0
				world.setChoicesResponse(function()
					calls += 1
					return world.choicesSnapshot({ Seq = 100 + calls })
				end)
				expect(world.net.invokeServer(GET).Seq).toBe(101)
				expect(world.net.invokeServer(GET).Seq).toBe(102)
				world.setChoicesResponse(false)
				expect(world.net.invokeServer(GET)).toBeNil()
				world.setChoicesResponse(CarrierWorld.RAISE)
				expect(function()
					world.net.invokeServer(GET)
				end).toThrow("Spawn.GetChoices")
				world.setChoicesResponse(function()
					error("서버 오류")
				end)
				expect(function()
					world.net.invokeServer(GET)
				end).toThrow("서버 오류")
				world.setChoicesResponse(nil)
				expect(world.net.invokeServer(GET).Carriers).toEqual({})
				expect(world.getChoicesCalls()).toBe(7) -- 오류도 센다
			end
		)

		t.test("응답을 미룰 수 있다(PENDING 으로 멈췄다가 world.respond 로 응답)", function()
			local world = newWorld()
			world.setChoicesResponse(function()
				return coroutine.yield(ClientWorld.PENDING)
			end)
			local received = nil
			world.runSource("return task").spawn(function()
				received = world.net.invokeServer(GET)
			end)
			expect(received).toBeNil() -- 아직 응답이 없다
			expect(world.getChoicesCalls()).toBe(1)
			local answer = world.choicesSnapshot({ Seq = 9 })
			world.respond(answer)
			expect(received).toBe(answer)
			expect(world.errors).toEqual({})
		end)

		t.test("world.server 에 직접 넣은 함수가 기본 응답보다 우선한다(기존 규약)", function()
			local world = newWorld()
			world.server[GET] = function()
				return "직접"
			end
			expect(world.net.invokeServer(GET)).toBe("직접")
			expect(world.getChoicesCalls()).toBe(0) -- 기본 응답을 거치지 않았다
		end)
	end)

	t.describe("Net.invokeServer(Spawn.SetChoice) 가짜 응답", function()
		t.test("기본 응답은 (true, Ok, 받은 선택)이고 호출 기록에 인자가 남는다", function()
			local world = newWorld()
			local ok, code, current = world.net.invokeServer(SET, "C2")
			expect(ok).toBe(true)
			expect(code).toBe("Ok")
			expect(current).toBe("C2")
			local okBase, codeBase, currentBase = world.net.invokeServer(SET, nil) -- 기지(자동)
			expect(okBase).toBe(true)
			expect(codeBase).toBe("Ok")
			expect(currentBase).toBeNil()
			local calls = world.setChoiceCalls()
			expect(#calls).toBe(2)
			expect(calls[1].Choice).toBe("C2")
			expect(calls[1].Index).toBe(1)
			expect(calls[1].Args.n).toBe(1)
			expect(calls[2].Choice).toBeNil()
			expect(calls[2].Args.n).toBe(1) -- nil 도 인자 하나로 센다
		end)

		t.test("호출 기록 시각은 가짜 시계다", function()
			local world = newWorld()
			world.net.invokeServer(SET, "C1")
			world.step(1)
			world.net.invokeServer(SET, "C1")
			local calls = world.setChoiceCalls()
			expect(calls[2].Time - calls[1].Time).toBeGreaterThan(0)
			expect(calls[2].Time).toBe(world.now)
		end)

		t.test(
			"함수는 인자를 받아 그 반환값, 표는 { ok, code, current } 그대로, false 는 nil 응답, RAISE 는 오류",
			function()
				local world = newWorld()
				world.setSetChoiceResponse(function(choice)
					if choice == nil then
						return true, "Ok", "C9"
					end
					return false, "NotFound", nil
				end)
				local ok, code, current = world.net.invokeServer(SET, "C1")
				expect(ok).toBe(false)
				expect(code).toBe("NotFound")
				expect(current).toBeNil()
				expect(select(3, world.net.invokeServer(SET, nil))).toBe("C9")
				world.setSetChoiceResponse({ false, "WrongFaction", "C4" })
				local tableOk, tableCode, tableCurrent = world.net.invokeServer(SET, "C1")
				expect(tableOk).toBe(false)
				expect(tableCode).toBe("WrongFaction")
				expect(tableCurrent).toBe("C4")
				world.setSetChoiceResponse(false)
				expect(world.net.invokeServer(SET, "C1")).toBeNil()
				world.setSetChoiceResponse(CarrierWorld.RAISE)
				expect(function()
					world.net.invokeServer(SET, "C1")
				end).toThrow("Spawn.SetChoice")
				world.setSetChoiceResponse(nil)
				expect(select(2, world.net.invokeServer(SET, "C1"))).toBe("Ok")
				expect(#world.setChoiceCalls()).toBe(6) -- 오류·nil 응답도 센다
			end
		)

		t.test("clearChoiceCalls 는 두 호출 기록을 비운다(응답 설정은 그대로)", function()
			local world = newWorld()
			world.setSetChoiceResponse({ true, "Ok", "C5" })
			world.net.invokeServer(GET)
			world.net.invokeServer(SET, "C5")
			world.clearChoiceCalls()
			expect(world.getChoicesCalls()).toBe(0)
			expect(#world.setChoiceCalls()).toBe(0)
			expect(select(3, world.net.invokeServer(SET, "x"))).toBe("C5")
		end)

		t.test("setChoiceCalls 가 돌려준 목록을 고쳐도 기록은 그대로다", function()
			local world = newWorld()
			world.net.invokeServer(SET, "C1")
			table.clear(world.setChoiceCalls())
			expect(#world.setChoiceCalls()).toBe(1)
		end)
	end)

	t.describe("Spawn.ChoiceChanged 수신", function()
		t.test("구독한 핸들러가 페이로드를 그대로 받는다", function()
			local world = newWorld()
			local received = {}
			world.net.onClientEvent(CHANGED, function(payload)
				table.insert(received, payload)
			end)
			local payload = { Seq = 4, Reason = "CarrierGone" }
			world.fireChoiceChanged(payload)
			expect(#received).toBe(1)
			expect(received[1]).toBe(payload)
		end)

		t.test(
			"아직 구독하지 않았다면 시험 오류다(컨트롤러 Init 전에 쏘는 실수를 잡는다)",
			function()
				local world = newWorld()
				expect(function()
					world.fireChoiceChanged({ Seq = 1 })
				end).toThrow("구독하지 않은")
			end
		)
	end)

	t.describe("Vehicle.GetState 스냅샷의 BasePads·Deck", function()
		local function padKinds()
			return VehicleData.PadKinds
		end

		t.test("o 를 안 주거나 두 필드를 안 주면 7a 와 같은 표다", function()
			local world = newWorld()
			local plain = world.net.invokeServer("Vehicle.GetState")
			expect(plain.BasePads).toBeNil()
			expect(plain.Deck).toBeNil()
			local snapshot = world.vehicleSnapshot({ Pads = { Air = "Busy" } })
			expect(snapshot.BasePads).toBeNil()
			expect(snapshot.Deck).toBeNil()
			expect(snapshot.Pads.Air).toBe("Busy")
		end)

		t.test(
			"BasePads 는 모든 종류를 채운다(안 준 종류는 Pads 와 같은 기본값: Ground·Air Ready, 나머지 NoPad)",
			function()
				local world = newWorld()
				local snapshot = world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "NoPad" } })
				expect(snapshot.Pads.Air).toBe("Ready")
				expect(snapshot.BasePads.Air).toBe("NoPad")
				for _, kind in padKinds() do
					expect(snapshot.BasePads[kind]).never.toBeNil()
				end
				expect(snapshot.BasePads.Ground).toBe("Ready")
				expect(snapshot.BasePads.Ship).toBe("NoPad")
			end
		)

		t.test("BasePads = true 는 Pads 를 복사한다(같은 표는 아니다)", function()
			local world = newWorld()
			local snapshot = world.vehicleSnapshot({ Pads = { Ground = "Busy" }, BasePads = true })
			expect(snapshot.BasePads).toEqual(snapshot.Pads)
			expect(snapshot.BasePads).never.toBe(snapshot.Pads)
		end)

		t.test("Deck 은 그대로 담긴다", function()
			local world = newWorld()
			for _, state in { "None", "Moving", "Ready" } do
				expect(world.vehicleSnapshot({ Deck = state }).Deck).toBe(state)
			end
		end)

		t.test(
			"setSnapshot 에 넣은 표·함수가 Vehicle.GetState 응답이 되고 번호는 이어진다",
			function()
				local world = newWorld()
				world.setSnapshot(world.vehicleSnapshot({ Seq = 5, BasePads = { Air = "NoPad" }, Deck = "Moving" }))
				local response = world.net.invokeServer("Vehicle.GetState")
				expect(response.Seq).toBe(5)
				expect(response.Deck).toBe("Moving")
				expect(response.BasePads.Air).toBe("NoPad")
				world.setSnapshot(function()
					return world.vehicleSnapshot({ Deck = "Ready" })
				end)
				expect(world.net.invokeServer("Vehicle.GetState").Seq).toBe(6)
			end
		)
	end)
end
