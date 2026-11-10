--!nonstrict
-- 7b단계 차량 소환 창의 갑판 상태(Controllers/VehicleController 가 스냅샷 BasePads·Deck 을 형식 검사해 통과) 시뮬레이션 스펙. 계약: docs/stages/stage-7b.md §3.6·§3.7·§9.2, 결정 D-191.
-- 사양: "Oversized는 갑판 소환을 거부한다" · "항모는 …(움직이면 갑판 소환 불가)". 진짜 컨트롤러·View·순수 규칙(VehicleUiState)을 ClientWorld(opts.carrier)에서 실행한다.
-- 확인하는 것: 스냅샷 BasePads·Deck 통과 → 줄 문구 Oversized·DeckMoving · 없거나 형식 불량이면 7a 와 똑같다 · 지상 차량은 갑판 상태 영향 없음 · 스냅샷은 필드가 불량해도 채택된다.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local Strings = t.load("shared/Config/Strings").Vehicle

	local GUI, OPEN_GUI = "VehicleSummon", "VehicleSummonOpen"
	local TANK, FIGHTER, HELI = Names.Item.Mil_Tank_T1, Names.Item.Mil_Fighter_T1, Names.Item.Mil_Heli_T1
	local POLL = VehicleConfig.Client.SnapshotPollSeconds

	-- oversized: 전투기를 대형으로 만든 세계(Data/Vehicles 는 세계마다 따로 읽으므로 다른 시험에 번지지 않는다)
	local function buildWorld(oversized)
		local world = ClientWorld.new({ controllers = { "VehicleController" }, carrier = true })
		local Signal = world.loadShared("Util/Signal")
		world.controllers.DataController = {
			getProfile = function()
				return { Unlocked = { [TANK] = true, [FIGHTER] = true, [HELI] = true } }
			end,
			ProfileChanged = Signal.new(),
		}
		if oversized then
			world.loadShared("Data/Vehicles").Info[FIGHTER].Size = "Oversized"
		end
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Military" })
		return world
	end

	local function statusOf(world, vehicleId)
		return world.get(GUI, "Row_" .. vehicleId .. ".Status").Text
	end

	-- 스냅샷을 준 뒤 창을 열어(또는 이미 열려 있으면 다음 조회로) 줄 상태를 읽는다
	local function show(world, snapshot)
		world.setSnapshot(snapshot)
		if world.get(GUI, "Backdrop").Visible ~= true then
			world.click(world.get(OPEN_GUI, "OpenButton"))
		else
			world.step(POLL)
		end
	end

	t.describe(
		"대형(Oversized) 기체: 갑판 패드만 범위 안이면 '대형 기체는 갑판 소환 불가'",
		function()
			t.test(
				"Pads(갑판 포함) Air = Ready · BasePads Air = NoPad → Oversized 문구, 소환 버튼 꺼짐",
				function()
					local world = buildWorld(true)
					show(
						world,
						world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "NoPad" }, Deck = "Ready" })
					)
					expect(statusOf(world, FIGHTER)).toBe(Strings.StatusOversized)
					expect(statusOf(world, HELI)).toBe(Strings.StatusReady) -- 보통 크기 기체는 갑판에서도 소환 가능
					expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
					-- 꺼진 버튼은 눌러도 서버로 가지 않는다
					world.click(world.get(GUI, "Row_" .. FIGHTER .. ".Summon"))
					expect(#world.requestsTo(Names.Remote.VehicleSummon)).toBe(0)
				end
			)

			t.test("기지 패드가 범위 안(BasePads Air = Ready)이면 대형도 소환 가능", function()
				local world = buildWorld(true)
				show(
					world,
					world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "Ready" }, Deck = "Ready" })
				)
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusReady)
			end)

			t.test("기지 패드가 모두 사용 중(BasePads Air = Busy)이면 사용 중", function()
				local world = buildWorld(true)
				show(world, world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "Busy" } }))
				expect(statusOf(world, FIGHTER)).toBe(string.format(Strings.StatusBusy, Strings.PadKinds.Air))
			end)

			t.test(
				"범위 안에 아무 패드도 없으면 일반 '패드 없음'(Oversized 가 아니다)",
				function()
					local world = buildWorld(true)
					show(world, world.vehicleSnapshot({ Pads = { Air = "NoPad" }, BasePads = { Air = "NoPad" } }))
					expect(statusOf(world, FIGHTER)).toBe(string.format(Strings.StatusNoPad, Strings.PadKinds.Air))
				end
			)

			t.test(
				"BasePads 가 없으면(7a 서버) 대형이어도 7a 와 똑같이 Pads 로 판정한다",
				function()
					local world = buildWorld(true)
					show(world, world.vehicleSnapshot({ Pads = { Air = "Ready" } }))
					expect(statusOf(world, FIGHTER)).toBe(Strings.StatusReady)
				end
			)
		end
	)

	t.describe(
		"항모가 움직이는 중: 갑판 패드만 가까운 항공기 줄은 '항모가 움직이는 중'",
		function()
			t.test("Deck = Moving 이고 항공 패드 NoPad → 전투기·헬기 줄 DeckMoving 문구", function()
				local world = buildWorld(false)
				show(
					world,
					world.vehicleSnapshot({ Pads = { Air = "NoPad" }, BasePads = { Air = "NoPad" }, Deck = "Moving" })
				)
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusDeckMoving)
				expect(statusOf(world, HELI)).toBe(Strings.StatusDeckMoving)
				expect(statusOf(world, TANK)).toBe(Strings.StatusReady) -- 지상 차량은 영향 없음
			end)

			t.test("Deck = Moving 이어도 기지 패드가 있으면(Ready) 그냥 소환 가능", function()
				local world = buildWorld(false)
				show(
					world,
					world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "Ready" }, Deck = "Moving" })
				)
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusReady)
			end)

			t.test("Deck = None·Ready 이고 패드가 없으면 일반 '패드 없음'", function()
				for _, deck in { "None", "Ready" } do
					local world = buildWorld(false)
					show(
						world,
						world.vehicleSnapshot({ Pads = { Air = "NoPad" }, BasePads = { Air = "NoPad" }, Deck = deck })
					)
					expect(statusOf(world, FIGHTER)).toBe(string.format(Strings.StatusNoPad, Strings.PadKinds.Air))
				end
			end)

			t.test(
				"Deck 만 있고 BasePads 가 없어도 DeckMoving 이 보인다(필드는 각각 선택)",
				function()
					local world = buildWorld(false)
					show(world, world.vehicleSnapshot({ Pads = { Air = "NoPad" }, Deck = "Moving" }))
					expect(statusOf(world, FIGHTER)).toBe(Strings.StatusDeckMoving)
				end
			)

			t.test("갑판 상태가 바뀌면 다음 조회로 줄이 바뀐다", function()
				local world = buildWorld(false)
				show(world, world.vehicleSnapshot({ Seq = 1, Pads = { Air = "NoPad" }, Deck = "Moving" }))
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusDeckMoving)
				show(
					world,
					world.vehicleSnapshot({
						Seq = 2,
						Pads = { Air = "Ready" },
						BasePads = { Air = "NoPad" },
						Deck = "Ready",
					})
				)
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusReady)
			end)
		end
	)

	t.describe("없거나 형식이 불량한 BasePads·Deck 은 버리고 7a 와 똑같이 동작한다", function()
		local BAD_BASE_PADS = {
			"x",
			5,
			true,
			{ Air = "Weird" }, -- 허용되지 않는 값
			{ Air = 5 },
			{ Air = "NoPad", Ground = false },
			{ [1] = "NoPad" }, -- 문자열 키가 아니다
		}
		t.test("BasePads 가 불량이면 대형 기체도 7a 처럼 Pads 로만 판정한다", function()
			for _, bad in BAD_BASE_PADS do
				local world = buildWorld(true)
				local snapshot = world.vehicleSnapshot({ Pads = { Air = "Ready" }, Deck = "Ready" })
				snapshot.BasePads = bad
				show(world, snapshot)
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusReady)
				expect(world.errors[1]).toBeNil()
			end
		end)

		t.test(
			"Deck 이 불량이면(알 수 없는 문자열·숫자·표) DeckMoving 이 나오지 않는다",
			function()
				for _, bad in { "Sideways", "moving", 5, {}, true } do
					local world = buildWorld(false)
					local snapshot = world.vehicleSnapshot({ Pads = { Air = "NoPad" } })
					snapshot.Deck = bad
					show(world, snapshot)
					expect(statusOf(world, FIGHTER)).toBe(string.format(Strings.StatusNoPad, Strings.PadKinds.Air))
				end
			end
		)

		t.test(
			"필드가 불량해도 스냅샷 자체는 채택된다(쿨다운·현재 차량·패드는 그대로 반영)",
			function()
				local world = buildWorld(false)
				local snapshot = world.vehicleSnapshot({
					Seq = 4,
					Pads = { Ground = "Busy" },
					CurrentVehicleId = TANK,
				})
				snapshot.BasePads = "x"
				snapshot.Deck = 5
				show(world, snapshot)
				expect(statusOf(world, TANK)).toBe(string.format(Strings.StatusBusy, Strings.PadKinds.Ground))
				expect(world.controllers.VehicleController.getState().LastSeq).toBe(4)
			end
		)

		t.test("BasePads·Deck 가 없는 7a 스냅샷은 문구가 7a 와 같다", function()
			local world = buildWorld(true)
			show(world, world.vehicleSnapshot({ Pads = { Air = "NoPad", Ground = "Ready" } }))
			expect(statusOf(world, FIGHTER)).toBe(string.format(Strings.StatusNoPad, Strings.PadKinds.Air))
			expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
		end)

		t.test("서버가 준 표를 고쳐도 컨트롤러 상태에 영향이 없다(복사본을 쓴다)", function()
			local world = buildWorld(true)
			local snapshot =
				world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "NoPad" }, Deck = "Ready" })
			show(world, snapshot)
			snapshot.BasePads.Air = "Ready"
			world.controllers.DataController.ProfileChanged:Fire() -- 화면을 다시 계산하게 한다(저장해 둔 스냅샷으로)
			world.flush()
			expect(statusOf(world, FIGHTER)).toBe(Strings.StatusOversized)
		end)
	end)
end
