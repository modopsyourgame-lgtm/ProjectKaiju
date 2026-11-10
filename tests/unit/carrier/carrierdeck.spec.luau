--!nonstrict
-- 7b단계 deck-logic: Logic/CarrierDeck 갑판 레이아웃(로컬 오프셋 → 월드 패드, 정지 판정, 식별자, 방위). 계약: docs/stages/stage-7b.md §3.1·§9.2, 결정 D-189·D-190.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다" — 갑판 패드는 항모의 '현재' 위치·방향을 따라가고, 항모가 너무 빠르면 못 쓴다.
-- 시험이 쓰는 설정·갑판은 이 파일 안의 고정값이다(Config 를 조정해도 깨지지 않게). 실제 Config/Data 와의 일치는 carrierdeck_spawn.spec 과 carrier_config.spec 이 본다.
return function(t)
	local expect = t.expect
	local Deck = t.load("shared/Logic/CarrierDeck")
	local TableUtil = t.load("shared/Util/TableUtil")

	local CFG = {
		Deck = {
			MaxSummonSpeed = 5,
			SummonRange = 90,
			MaxVerticalGap = 7,
			PadThickness = 0.4,
			TakeoffMarginRatio = 1.5,
		},
		Spawn = { HeightOffset = 5, OccupyRadius = 6, OccupyVerticalGap = 8 },
	}
	local DECK = {
		TopY = 7,
		Pads = {
			{ Id = "DeckPad1", Offset = { -10.5, 7, 5 }, Yaw = 0 },
			{ Id = "DeckPad2", Offset = { 10.5, 7, 45 }, Yaw = 30 },
		},
		Spawns = {},
	}
	local ORIGIN = { x = 100, y = 3, z = 200 }

	local function carrier(yaw, speed, position)
		return { Id = "C3", Position = position or ORIGIN, Yaw = yaw, Speed = speed or 0 }
	end

	local function nearVec(pad, x, z)
		expect(pad.x).toBeNear(x, 1e-6)
		expect(pad.z).toBeNear(z, 1e-6)
	end

	t.describe("carrierId: 'C' + 일련번호", function()
		t.test("양의 정수는 'C' 를 붙인 문자열이고 서로 다른 번호는 다른 식별자다", function()
			expect(Deck.carrierId(1)).toBe("C1")
			expect(Deck.carrierId(42)).toBe("C42")
			expect(Deck.carrierId(1000000)).toBe("C1000000")
			expect(Deck.carrierId(2)).never.toBe(Deck.carrierId(12))
		end)

		t.test("양의 정수가 아니면 설정 오류(error)", function()
			for _, bad in { 0, -1, 1.5, 0 / 0, math.huge, "3", false } do
				expect(function()
					Deck.carrierId(bad)
				end).toThrow("serial")
			end
		end)
	end)

	t.describe("yawOf: LookVector 수평 성분 → CFrame.Angles(0, yaw, 0) 방위", function()
		t.test("앞(-Z)은 0, 왼쪽(-X)은 +90도, 오른쪽(+X)은 -90도, 뒤(+Z)는 180도", function()
			expect(Deck.yawOf(0, -1)).toBeNear(0, 1e-9)
			expect(Deck.yawOf(-1, 0)).toBeNear(math.pi / 2, 1e-9)
			expect(Deck.yawOf(1, 0)).toBeNear(-math.pi / 2, 1e-9)
			expect(math.abs(Deck.yawOf(0, 1))).toBeNear(math.pi, 1e-9)
		end)

		t.test("Yaw 의 앞 벡터(-sin, -cos)에서 같은 Yaw 가 복원된다(길이는 무관)", function()
			for _, yaw in { 0, 0.3, 1.5, -2, 3, -0.7 } do
				for _, scale in { 1, 0.25, 40 } do
					expect(Deck.yawOf(-math.sin(yaw) * scale, -math.cos(yaw) * scale)).toBeNear(yaw, 1e-9)
				end
			end
		end)

		t.test("둘 다 0 이거나 유한하지 않으면 0", function()
			expect(Deck.yawOf(0, 0)).toBe(0)
			for _, bad in { 0 / 0, math.huge, -math.huge } do
				expect(Deck.yawOf(bad, -1)).toBe(0)
				expect(Deck.yawOf(1, bad)).toBe(0)
			end
		end)
	end)

	t.describe("isStill: 정지 한도(경계 포함)", function()
		t.test("속력 <= MaxSummonSpeed 이면 true, 넘으면 false(한도 바로 위도)", function()
			expect(Deck.isStill(CFG, 0)).toBe(true)
			expect(Deck.isStill(CFG, 5)).toBe(true)
			expect(Deck.isStill(CFG, 5.001)).toBe(false)
			expect(Deck.isStill(CFG, 55)).toBe(false)
		end)

		t.test("유한하지 않은 속력은 모르면 못 쓴다(false)", function()
			for _, bad in { 0 / 0, math.huge, -math.huge } do
				expect(Deck.isStill(CFG, bad)).toBe(false)
			end
		end)

		t.test("설정 키가 없거나 숫자가 아니면 error", function()
			expect(function()
				Deck.isStill({ Deck = {} }, 0)
			end).toThrow("MaxSummonSpeed")
			expect(function()
				Deck.isStill({}, 0)
			end).toThrow("MaxSummonSpeed")
			expect(function()
				Deck.isStill({ Deck = { MaxSummonSpeed = "5" } }, 0)
			end).toThrow("MaxSummonSpeed")
		end)
	end)

	t.describe("worldPads: 로컬 오프셋 → 항모의 현재 위치·방위의 월드 좌표", function()
		t.test("yaw 0 은 평행 이동만", function()
			local pads = Deck.worldPads(CFG, DECK, carrier(0))
			expect(#pads).toBe(2)
			nearVec(pads[1], 100 - 10.5, 200 + 5)
			nearVec(pads[2], 100 + 10.5, 200 + 45)
		end)

		t.test(
			"yaw 90도(왼쪽으로 돈다): 앞(-Z)이 -X 가 되므로 로컬 (x, z) → 월드 (+z, -x)",
			function()
				local pads = Deck.worldPads(CFG, DECK, carrier(math.pi / 2))
				nearVec(pads[1], 100 + 5, 200 + 10.5)
				nearVec(pads[2], 100 + 45, 200 - 10.5)
			end
		)

		t.test("yaw 180도: 로컬 (x, z) → 월드 (-x, -z)", function()
			local pads = Deck.worldPads(CFG, DECK, carrier(math.pi))
			nearVec(pads[1], 100 + 10.5, 200 - 5)
			nearVec(pads[2], 100 - 10.5, 200 - 45)
		end)

		t.test(
			"임의 yaw: 항모 중심과의 거리가 오프셋 크기와 같고(회전), 앞쪽(-Z) 오프셋은 앞 벡터 반대 방향",
			function()
				for _, yaw in { 0.4, -1.1, 2.6, -3 } do
					local pads = Deck.worldPads(CFG, DECK, carrier(yaw))
					for index, pad in pads do
						local offset = DECK.Pads[index].Offset
						local dx, dz = pad.x - ORIGIN.x, pad.z - ORIGIN.z
						expect(math.sqrt(dx * dx + dz * dz)).toBeNear(math.sqrt(offset[1] ^ 2 + offset[3] ^ 2), 1e-9)
						-- 선미 쪽(+Z) 오프셋이므로 앞 단위벡터(-sin, -cos)와의 내적이 -offset[3]
						local dot = dx * -math.sin(yaw) + dz * -math.cos(yaw)
						expect(dot).toBeNear(-offset[3], 1e-9)
					end
				end
			end
		)

		t.test("항모 위치를 옮기면 패드가 같은 만큼 평행 이동한다", function()
			local a = Deck.worldPads(CFG, DECK, carrier(0.9, 0, { x = 0, y = 0, z = 0 }))
			local b = Deck.worldPads(CFG, DECK, carrier(0.9, 0, { x = -30, y = 12, z = 77 }))
			for index = 1, #a do
				expect(b[index].x - a[index].x).toBeNear(-30, 1e-9)
				expect(b[index].z - a[index].z).toBeNear(77, 1e-9)
				expect(b[index].Y - a[index].Y).toBeNear(12, 1e-9)
			end
		end)

		t.test(
			"패드 한 칸의 모양: Id·Kind·Deck·Carrier·Range·MaxVerticalGap·Y·Yaw(도, 항모 + 패드)",
			function()
				local pads = Deck.worldPads(CFG, DECK, carrier(math.pi / 2))
				expect(pads[1].Id).toBe("C3/DeckPad1")
				expect(pads[2].Id).toBe("C3/DeckPad2")
				for index, pad in pads do
					expect(pad.Kind).toBe("Air")
					expect(pad.Deck).toBe(true)
					expect(pad.Carrier).toBe("C3")
					expect(pad.Range).toBe(CFG.Deck.SummonRange)
					expect(pad.MaxVerticalGap).toBe(CFG.Deck.MaxVerticalGap)
					expect(pad.Y).toBeNear(ORIGIN.y + DECK.TopY + CFG.Deck.PadThickness, 1e-9)
					expect(pad.Yaw).toBeNear(90 + DECK.Pads[index].Yaw, 1e-9)
				end
			end
		)

		t.test("Moving = 정지 한도를 넘었는가(경계 포함은 정지, 비유한은 움직임)", function()
			expect(Deck.worldPads(CFG, DECK, carrier(0, 0))[1].Moving).toBe(false)
			expect(Deck.worldPads(CFG, DECK, carrier(0, 5))[1].Moving).toBe(false)
			expect(Deck.worldPads(CFG, DECK, carrier(0, 5.001))[2].Moving).toBe(true)
			expect(Deck.worldPads(CFG, DECK, carrier(0, 0 / 0))[1].Moving).toBe(true)
		end)

		t.test(
			"항모의 위치·방위가 유한하지 않으면 빈 목록(NaN 패드를 만들지 않는다)",
			function()
				expect(#Deck.worldPads(CFG, DECK, carrier(0 / 0))).toBe(0)
				expect(#Deck.worldPads(CFG, DECK, carrier(math.huge))).toBe(0)
				expect(#Deck.worldPads(CFG, DECK, carrier(0, 0, { x = 0 / 0, y = 0, z = 0 }))).toBe(0)
				expect(#Deck.worldPads(CFG, DECK, carrier(0, 0, { x = 0, y = math.huge, z = 0 }))).toBe(0)
				expect(#Deck.worldPads(CFG, DECK, carrier(0, 0, { x = 0, y = 0, z = -math.huge }))).toBe(0)
			end
		)

		t.test("입력을 바꾸지 않고 결정적이다", function()
			local cfgCopy, deckCopy = TableUtil.deepCopy(CFG), TableUtil.deepCopy(DECK)
			local input = carrier(1.2, 3)
			local inputCopy = TableUtil.deepCopy(input)
			local first = Deck.worldPads(CFG, DECK, input)
			expect(Deck.worldPads(CFG, DECK, input)).toEqual(first)
			expect(CFG).toEqual(cfgCopy)
			expect(DECK).toEqual(deckCopy)
			expect(input).toEqual(inputCopy)
		end)

		t.test(
			"설정·갑판 오류(키 누락·오프셋 비유한)는 error, 패드가 없는 갑판은 빈 목록",
			function()
				expect(function()
					Deck.worldPads({ Deck = { MaxSummonSpeed = 5 } }, DECK, carrier(0))
				end).toThrow("SummonRange")
				expect(function()
					Deck.worldPads(CFG, { TopY = 7, Spawns = {} }, carrier(0))
				end).toThrow("Pads")
				expect(function()
					Deck.worldPads(
						CFG,
						{ TopY = 7, Pads = { { Id = "P", Offset = { 0, 7 }, Yaw = 0 } }, Spawns = {} },
						carrier(0)
					)
				end).toThrow("Offset")
				expect(#Deck.worldPads(CFG, { TopY = 7, Pads = {}, Spawns = {} }, carrier(0))).toBe(0)
			end
		)
	end)
end
