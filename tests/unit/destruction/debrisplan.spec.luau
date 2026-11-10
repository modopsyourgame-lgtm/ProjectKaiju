--!nonstrict
-- 9a destruct-logic: Logic/DebrisPlan — 잔해 연출 이벤트 묶음·수신자·페이로드·클라이언트 검증·예산·낙하·페이드. 계약: docs/stages/stage-9a.md §3.6·§6·§9.2, 결정 D-222.
-- 사양 문장: "잔해는 일정 시간 뒤 제거한다." 시험이 쓰는 설정은 이 파일 안의 고정값이다(Config 를 조정해도 깨지지 않게).
return function(t)
	local expect = t.expect
	local D = t.load("shared/Logic/DebrisPlan")

	local CFG = {
		Seconds = 10,
		FlushInterval = 0.5,
		MaxPiecesPerEvent = 4,
		MaxEventsPerFlush = 2,
		MaxPendingPieces = 10,
		RecipientRadius = 100,
		MaxRecipientsPerEvent = 2,
		Client = {
			MaxLiveParts = 20,
			MaxPieceSize = 50,
			Gravity = 100,
			ImpulseSpeed = 20,
			SpeedScaleMin = 0.5,
			SpeedScaleMax = 1.5,
			UpSpeed = 10,
			SpreadSpeed = 6,
			SpinDegPerSecond = 200,
			FadeSeconds = 2,
			WaitForChildTimeout = 10,
		},
	}

	local function near(a, b)
		return math.abs(a - b) < 1e-6
	end

	local function pieces(n, firstX)
		local list = {}
		for k = 1, n do
			table.insert(list, { Pos = { x = (firstX or 1) + k - 1, y = 0, z = 0 }, Size = { x = 1, y = 2, z = 3 } })
		end
		return list
	end

	local function item(site, n, dir, firstX)
		return {
			SiteId = site,
			Yaw = 90,
			Color = { 10, 20, 30 },
			Dir = dir or { x = 1, y = 0, z = 0 },
			Pieces = pieces(n, firstX),
		}
	end

	local function xs(list)
		local out = {}
		for _, piece in list do
			table.insert(out, piece.Pos.x)
		end
		return out
	end

	t.describe("서버: push·flush(이벤트 묶음)", function()
		t.test(
			"push 는 MaxPendingPieces 까지만 받는다(남는 자리 0 이면 0, 상태는 영향 없음)",
			function()
				local q = D.newQueue()
				expect(D.push(q, CFG, item("a", 6))).toBe(6)
				expect(D.push(q, CFG, item("b", 6))).toBe(4) -- 자리 4 만
				expect(q.PendingPieces).toBe(10)
				expect(D.push(q, CFG, item("c", 3))).toBe(0)
				expect(#q.Pending).toBe(2)
			end
		)

		t.test(
			"같은 SiteId 는 한 항목으로 합치고 Dir 은 처음 길이가 0 이 아닌 값을 유지",
			function()
				local q = D.newQueue()
				D.push(q, CFG, item("a", 2, { x = 0, y = 0, z = 0 }))
				D.push(q, CFG, item("a", 2, { x = 0, y = 0, z = 5 }, 10))
				D.push(q, CFG, item("a", 1, { x = 7, y = 0, z = 0 }, 20))
				expect(#q.Pending).toBe(1)
				expect(#q.Pending[1].Pieces).toBe(5)
				expect(q.Pending[1].Dir).toEqual({ x = 0, y = 0, z = 5 })
				expect(q.PendingPieces).toBe(5)
			end
		)

		t.test("push 는 item 을 바꾸지 않고 복사해 담는다", function()
			local q = D.newQueue()
			local original = item("a", 2)
			D.push(q, CFG, original)
			original.Pieces[1].Pos.x = 999
			original.Dir.x = 999
			expect(q.Pending[1].Pieces[1].Pos.x).toBe(1)
			expect(q.Pending[1].Dir.x).toBe(1)
			expect(#original.Pieces).toBe(2)
		end)

		t.test("flush: 간격 미만이면 빈 목록, 경계(정확히 FlushInterval)에서는 보낸다", function()
			local q = D.newQueue()
			D.push(q, CFG, item("a", 2))
			expect(#D.flush(q, CFG, 1)).toBe(1) -- 첫 flush 는 간격 검사 없음
			D.push(q, CFG, item("b", 2))
			expect(D.flush(q, CFG, 1.49)).toEqual({})
			expect(q.PendingPieces).toBe(2)
			expect(#D.flush(q, CFG, 1.5)).toBe(1)
			expect(q.PendingPieces).toBe(0)
		end)

		t.test("flush: 조각이 많은 것부터 MaxEventsPerFlush 개, 나머지는 대기 유지", function()
			local q = D.newQueue()
			D.push(q, CFG, item("s3", 3))
			D.push(q, CFG, item("s5", 5))
			D.push(q, CFG, item("s2", 2))
			local events = D.flush(q, CFG, 0)
			expect({ #events, events[1].SiteId, events[2].SiteId }).toEqual({ 2, "s5", "s3" })
			expect({ #q.Pending, q.Pending[1].SiteId, q.PendingPieces }).toEqual({ 1, "s2", 2 })
			expect(q.LastFlushAt).toBe(0)
			local rest = D.flush(q, CFG, 0.5)
			expect({ #rest, rest[1].SiteId }).toEqual({ 1, "s2" })
		end)

		t.test("flush: 같은 조각 수는 SiteId 순", function()
			local q = D.newQueue()
			D.push(q, CFG, item("b", 2))
			D.push(q, CFG, item("a", 2))
			expect(D.flush(q, CFG, 0)[1].SiteId).toBe("a")
		end)

		t.test(
			"flush: 이벤트당 MaxPiecesPerEvent 개로 고르게 솎고 Total·Center 는 원래 조각 기준",
			function()
				local q = D.newQueue()
				D.push(q, CFG, item("a", 10))
				-- 대기열 상한이 10 이라 10 개가 다 들어간다. 번호 floor((k-1)×10/4)+1 = 1, 3, 6, 8
				local event = D.flush(q, CFG, 0)[1]
				expect(xs(event.Pieces)).toEqual({ 1, 3, 6, 8 })
				expect(event.Total).toBe(10)
				expect(event.Center).toEqual({ x = 5.5, y = 0, z = 0 })
				expect(event.Yaw).toBe(90)
				expect(event.Color).toEqual({ 10, 20, 30 })
			end
		)

		t.test("flush: 상한 이하면 솎지 않고 순서 그대로", function()
			local q = D.newQueue()
			D.push(q, CFG, item("a", 4))
			expect(xs(D.flush(q, CFG, 0)[1].Pieces)).toEqual({ 1, 2, 3, 4 })
		end)

		t.test("flush: 보낼 것이 없거나 now 가 비유한이면 빈 목록(LastFlushAt 그대로)", function()
			local q = D.newQueue()
			expect(D.flush(q, CFG, 5)).toEqual({})
			expect(q.LastFlushAt).toBeNil()
			D.push(q, CFG, item("a", 1))
			expect(D.flush(q, CFG, 0 / 0)).toEqual({})
			expect(D.flush(q, CFG, math.huge)).toEqual({})
			expect(q.PendingPieces).toBe(1)
		end)

		t.test("잘못된 설정은 error", function()
			expect(function()
				D.push(D.newQueue(), { MaxPendingPieces = 0 / 0 }, item("a", 1))
			end).toThrow("MaxPendingPieces")
			expect(function()
				D.flush(D.newQueue(), { FlushInterval = -1 }, 0)
			end).toThrow("FlushInterval")
		end)
	end)

	t.describe("서버: recipients·payload", function()
		local event = {
			SiteId = "a",
			Yaw = 0,
			Color = { 1, 2, 3 },
			Dir = { x = 0, y = 0, z = 0 },
			Total = 1,
			Pieces = pieces(1),
			Center = { x = 0, y = 0, z = 0 },
		}

		local function player(key, x, y)
			return { Key = key, Position = { x = x, y = y or 0, z = 0 } }
		end

		t.test("RecipientRadius 경계 포함, 가까운 순, 같으면 입력 순, 최대 인원", function()
			local keys = D.recipients(
				CFG,
				event,
				{ player("far", 100.001), player("edge", 100), player("near", 3), player("tie", -3) }
			)
			expect(keys).toEqual({ "near", "tie" }) -- 최대 2 명(가까운 순, 같은 거리는 입력 순)
			local all = D.recipients(CFG, event, { player("edge", 100), player("out", 100.5) })
			expect(all).toEqual({ "edge" })
			expect(D.recipients(CFG, event, {})).toEqual({})
		end)

		t.test("거리는 3 차원(높이도 센다)이고 비정상 위치는 건너뛴다", function()
			local keys =
				D.recipients(CFG, event, { player("high", 0, 101), player("nan", 0 / 0), player("ok", 60, 80) })
			expect(keys).toEqual({ "ok" })
		end)

		t.test("payload: 조각 6개 값씩 평평한 배열, 숫자·표만", function()
			local multi = {
				SiteId = "a",
				Yaw = 45,
				Color = { 10, 20, 30 },
				Dir = { x = 1, y = 0, z = -1 },
				Total = 7,
				Pieces = {
					{ Pos = { x = 1, y = 2, z = 3 }, Size = { x = 4, y = 5, z = 6 } },
					{ Pos = { x = 7, y = 8, z = 9 }, Size = { x = 10, y = 11, z = 12 } },
				},
				Center = { x = 0, y = 0, z = 0 },
			}
			local payload = D.payload(multi, 3.5, 9)
			expect(payload).toEqual({
				Seq = 9,
				Yaw = 45,
				GroundY = 3.5,
				Color = { 10, 20, 30 },
				Dir = { x = 1, y = 0, z = -1 },
				Total = 7,
				Pieces = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 },
			})
			for key, value in payload do
				expect({ key, type(value) == "number" or type(value) == "table" }).toEqual({ key, true })
			end
		end)
	end)

	t.describe("클라이언트: parsePayload(형식 검증)", function()
		local function valid()
			local q = D.newQueue()
			D.push(q, CFG, item("a", 3))
			return D.payload(D.flush(q, CFG, 0)[1], 5, 1)
		end

		local function copy(value)
			if type(value) ~= "table" then
				return value
			end
			local out = {}
			for k, v in value do
				out[k] = copy(v)
			end
			return out
		end

		t.test("올바른 페이로드는 Parsed(조각 Pos·Size 로 풀린다)", function()
			local parsed = D.parsePayload(CFG, valid())
			expect(parsed.Seq).toBe(1)
			expect({ parsed.Yaw, parsed.GroundY, parsed.Total }).toEqual({ 90, 5, 3 })
			expect(parsed.Color).toEqual({ 10, 20, 30 })
			expect(#parsed.Pieces).toBe(3)
			expect(parsed.Pieces[2]).toEqual({ Pos = { x = 2, y = 0, z = 0 }, Size = { x = 1, y = 2, z = 3 } })
		end)

		local bad = {
			{
				"표가 아니다",
				function()
					return 5
				end,
			},
			{
				"nil",
				function()
					return nil
				end,
			},
			{
				"Seq 음수",
				function(p)
					p.Seq = -1
				end,
			},
			{
				"Seq 소수",
				function(p)
					p.Seq = 1.5
				end,
			},
			{
				"Seq NaN",
				function(p)
					p.Seq = 0 / 0
				end,
			},
			{
				"Seq 문자열",
				function(p)
					p.Seq = "1"
				end,
			},
			{
				"Yaw 무한",
				function(p)
					p.Yaw = math.huge
				end,
			},
			{
				"GroundY NaN",
				function(p)
					p.GroundY = 0 / 0
				end,
			},
			{
				"Color 없음",
				function(p)
					p.Color = nil
				end,
			},
			{
				"Color 256",
				function(p)
					p.Color[1] = 256
				end,
			},
			{
				"Color 음수",
				function(p)
					p.Color[3] = -1
				end,
			},
			{
				"Color 두 개",
				function(p)
					p.Color[3] = nil
				end,
			},
			{
				"Dir 없음",
				function(p)
					p.Dir = nil
				end,
			},
			{
				"Dir NaN",
				function(p)
					p.Dir.z = 0 / 0
				end,
			},
			{
				"Total 이 조각 수보다 작다",
				function(p)
					p.Total = 2
				end,
			},
			{
				"Total 소수",
				function(p)
					p.Total = 3.5
				end,
			},
			{
				"Pieces 가 표가 아니다",
				function(p)
					p.Pieces = "x"
				end,
			},
			{
				"Pieces 길이가 6 의 배수가 아니다",
				function(p)
					table.remove(p.Pieces)
				end,
			},
			{
				"Pieces 가 비었다",
				function(p)
					p.Pieces = {}
				end,
			},
			{
				"조각 수 초과(5개 > 4)",
				function(p)
					p.Pieces = table.create(30, 1)
					p.Total = 5
				end,
			},
			{
				"값 NaN",
				function(p)
					p.Pieces[2] = 0 / 0
				end,
			},
			{
				"값 무한",
				function(p)
					p.Pieces[1] = math.huge
				end,
			},
			{
				"크기 0",
				function(p)
					p.Pieces[5] = 0
				end,
			},
			{
				"크기 음수",
				function(p)
					p.Pieces[6] = -1
				end,
			},
			{
				"크기 상한 초과(50 초과)",
				function(p)
					p.Pieces[4] = 50.01
				end,
			},
			{
				"배열 아닌 키가 섞임",
				function(p)
					p.Pieces.extra = 1
				end,
			},
		}
		t.test("형식 오류는 전부 nil(이벤트 전체 무시)", function()
			for _, case in bad do
				local payload = copy(valid())
				local changed = case[2](payload)
				if case[1] == "표가 아니다" or case[1] == "nil" then
					payload = changed
				end
				expect({ case[1], D.parsePayload(CFG, payload) }).toEqual({ case[1], nil })
			end
		end)

		t.test(
			"경계값은 통과: 크기 정확히 MaxPieceSize, Color 0·255, Seq 0, 조각 수 정확히 상한",
			function()
				local p = copy(valid())
				p.Pieces[4] = 50
				p.Color = { 0, 255, 0 }
				p.Seq = 0
				expect(D.parsePayload(CFG, p) ~= nil).toBe(true)
				local full = copy(valid())
				full.Pieces = table.create(24, 1)
				full.Total = 4
				expect(#D.parsePayload(CFG, full).Pieces).toBe(4)
				expect(
					D.parsePayload(
						CFG,
						{ Seq = 0, Yaw = 0, GroundY = 0, Color = { 1, 1, 1 }, Dir = { x = 0, y = 0, z = 0 }, Total = 1 }
					)
				).toBeNil()
			end
		)
	end)

	t.describe("클라이언트: budget(개수 예산)", function()
		t.test("PC(배율 1): 요청 수, 동시 상한(MaxLiveParts 20)에서 남는 자리까지만", function()
			expect(D.budget(CFG, 1, 0, 4)).toBe(4)
			expect(D.budget(CFG, 1, 18, 4)).toBe(2)
			expect(D.budget(CFG, 1, 20, 4)).toBe(0)
			expect(D.budget(CFG, 1, 25, 4)).toBe(0)
		end)

		t.test("모바일(배율 0.5): 요청의 올림 절반, 동시 상한도 절반(10)", function()
			expect(D.budget(CFG, 0.5, 0, 4)).toBe(2)
			expect(D.budget(CFG, 0.5, 0, 5)).toBe(3)
			expect(D.budget(CFG, 0.5, 0, 1)).toBe(1)
			expect(D.budget(CFG, 0.5, 9, 4)).toBe(1)
			expect(D.budget(CFG, 0.5, 10, 4)).toBe(0)
		end)

		t.test("비정상 입력(0·음수·NaN)은 0", function()
			expect(D.budget(CFG, 0, 0, 4)).toBe(0)
			expect(D.budget(CFG, -1, 0, 4)).toBe(0)
			expect(D.budget(CFG, 1, 0, 0)).toBe(0)
			expect(D.budget(CFG, 1, 0, -3)).toBe(0)
			expect(D.budget(CFG, 1, 0 / 0, 4)).toBe(0)
			expect(D.budget(CFG, 0 / 0, 0, 4)).toBe(0)
		end)
	end)

	t.describe("클라이언트: launch(난수 5번 고정 순서)", function()
		local function fixed(values)
			local calls = 0
			return function()
				calls += 1
				return values[calls] or error("난수를 5번보다 많이 불렀다")
			end, function()
				return calls
			end
		end

		t.test(
			"난수 정확히 5번: ① 속도 ② 흩어짐 각 ③ 흩어짐 크기 ④ 회전 크기 ⑤ 회전 방향",
			function()
				local rand, calls = fixed({ 0.5, 0.25, 0.5, 1, 0.1 })
				local launch = D.launch(CFG, { x = 1, y = 0, z = 0 }, rand)
				expect(calls()).toBe(5)
				-- 배율 1.0, 각 90 도, 크기 3: V = (20 + 0, 10, 0 + 3)
				expect(near(launch.V.x, 20) and near(launch.V.y, 10) and near(launch.V.z, 3)).toBe(true)
				expect(launch.SpinRate).toBe(-200) -- r5 = 0.1 < 0.5 → 음수
				local axis = launch.SpinAxis
				expect(near(axis.x * axis.x + axis.z * axis.z, 1) and axis.y == 0).toBe(true)
				expect(near(axis.x * launch.V.x + axis.z * launch.V.z, 0)).toBe(true) -- 수평 속도에 수직
			end
		)

		t.test("방향은 수평 단위로 정규화(0.6, 0.8), 난수 0 이면 속도 0.5 배·흩어짐 0", function()
			local rand = fixed({ 0, 0, 0, 0, 0.5 })
			local launch = D.launch(CFG, { x = 3, y = 9, z = 4 }, rand)
			expect(near(launch.V.x, 6) and near(launch.V.z, 8) and near(launch.V.y, 10)).toBe(true)
			expect(launch.SpinRate).toBe(0) -- 회전 크기 r4 = 0
		end)

		t.test("회전 방향 경계: r5 = 0.5 는 양수, 0.49 는 음수", function()
			expect(D.launch(CFG, { x = 1, y = 0, z = 0 }, (fixed({ 0.5, 0, 0, 1, 0.5 }))).SpinRate).toBe(200)
			expect(D.launch(CFG, { x = 1, y = 0, z = 0 }, (fixed({ 0.5, 0, 0, 1, 0.49 }))).SpinRate).toBe(-200)
		end)

		t.test("방향 0 이고 흩어짐도 0 이면 수평 속도 0, 회전 축은 (1, 0, 0)", function()
			local launch = D.launch(CFG, { x = 0, y = 0, z = 0 }, (fixed({ 0.7, 0, 0, 0.5, 0.9 })))
			expect(launch.V).toEqual({ x = 0, y = 10, z = 0 })
			expect(launch.SpinAxis).toEqual({ x = 1, y = 0, z = 0 })
			expect(launch.SpinRate).toBe(100)
		end)

		t.test("속도 배율은 cfg.Client.SpeedScaleMin~SpeedScaleMax 를 따른다(코드 상수 아님)", function()
			local cfg = table.clone(CFG)
			local client = table.clone(CFG.Client)
			client.SpeedScaleMin = 2
			client.SpeedScaleMax = 4
			cfg.Client = client
			-- r1 = 0 → 배율 2, r1 = 0.5 → 3 (흩어짐 크기 0)
			expect(near(D.launch(cfg, { x = 1, y = 0, z = 0 }, (fixed({ 0, 0, 0, 0, 0.5 }))).V.x, 40)).toBe(true)
			expect(near(D.launch(cfg, { x = 1, y = 0, z = 0 }, (fixed({ 0.5, 0, 0, 0, 0.5 }))).V.x, 60)).toBe(true)
			client.SpeedScaleMax = 1
			expect(function()
				D.launch(cfg, { x = 1, y = 0, z = 0 }, (fixed({ 0, 0, 0, 0, 0.5 })))
			end).toThrow()
		end)

		t.test("같은 난수 열이면 같은 결과(결정적)", function()
			local a = D.launch(CFG, { x = 1, y = 0, z = 2 }, (fixed({ 0.1, 0.2, 0.3, 0.4, 0.6 })))
			local b = D.launch(CFG, { x = 1, y = 0, z = 2 }, (fixed({ 0.1, 0.2, 0.3, 0.4, 0.6 })))
			expect(a).toEqual(b)
		end)
	end)

	t.describe("클라이언트: state(해석적 낙하·착지 정지)", function()
		local launch = { V = { x = 10, y = 20, z = 0 }, SpinAxis = { x = 0, y = 0, z = 1 }, SpinRate = 90 }
		local size = { x = 2, y = 2, z = 2 }
		local pos0 = { x = 0, y = 10, z = 0 }
		-- floorY = 0 + 1 = 1: 10 + 20 t - 50 t² = 1 → tLand = (20 + sqrt(400 + 1800)) / 100
		local tLand = (20 + math.sqrt(2200)) / 100

		t.test("공중: 위치는 포물선·등속, 각도 = 회전 속도 × 시간, 아직 착지 아님", function()
			local s0 = D.state(CFG, launch, pos0, size, 0, 0)
			expect(s0.Pos).toEqual({ x = 0, y = 10, z = 0 })
			expect({ s0.AngleDegrees, s0.Landed }).toEqual({ 0, false })
			local s = D.state(CFG, launch, pos0, size, 0, 0.1)
			expect(near(s.Pos.x, 1) and near(s.Pos.y, 11.5) and near(s.Pos.z, 0)).toBe(true)
			expect(near(s.AngleDegrees, 9)).toBe(true)
			expect(s.Landed).toBe(false)
		end)

		t.test("착지: floorY(지면 + 높이/2)에 멈추고 이후 위치·각도 불변", function()
			local landed = D.state(CFG, launch, pos0, size, 0, tLand)
			expect(landed.Landed).toBe(true)
			expect(near(landed.Pos.y, 1) and near(landed.Pos.x, 10 * tLand)).toBe(true)
			expect(near(landed.AngleDegrees, 90 * tLand)).toBe(true)
			local later = D.state(CFG, launch, pos0, size, 0, 100)
			expect(later).toEqual(D.state(CFG, launch, pos0, size, 0, tLand + 5))
			expect(near(later.Pos.x, landed.Pos.x) and near(later.AngleDegrees, landed.AngleDegrees)).toBe(true)
			expect(D.state(CFG, launch, pos0, size, 0, tLand - 0.001).Landed).toBe(false)
		end)

		t.test("처음부터 floorY 이하면 바로 착지(각도 0), 음수 나이는 0 으로", function()
			local low = D.state(CFG, launch, { x = 4, y = 0.5, z = 2 }, size, 0, 3)
			expect(low).toEqual({ Pos = { x = 4, y = 1, z = 2 }, AngleDegrees = 0, Landed = true })
			local exact = D.state(CFG, launch, { x = 4, y = 1, z = 2 }, size, 0, 0)
			expect(exact.Landed).toBe(true)
			expect(D.state(CFG, launch, pos0, size, 0, -5).Pos).toEqual({ x = 0, y = 10, z = 0 })
		end)

		t.test("지면 높이·조각 높이를 따른다(groundY 20 이면 착지 y = 20 + 1)", function()
			local high = { x = 0, y = 30, z = 0 }
			local s = D.state(CFG, launch, high, size, 20, 1000)
			expect(s.Pos.y).toBe(21)
		end)

		t.test("비정상 입력은 pos0 그대로 착지", function()
			local s = D.state(CFG, launch, pos0, size, 0, 0 / 0)
			expect(s).toEqual({ Pos = { x = 0, y = 10, z = 0 }, AngleDegrees = 0, Landed = true })
		end)
	end)

	t.describe("클라이언트: transparency(Seconds 에 제거)", function()
		t.test(
			"FadeSeconds 전까지 0, 이후 선형으로 1 에 가까워지다 Seconds 에서 nil(제거)",
			function()
				expect(D.transparency(CFG, 0)).toBe(0)
				expect(D.transparency(CFG, 7.99)).toBe(0)
				expect(D.transparency(CFG, 8)).toBe(0)
				expect(D.transparency(CFG, 9)).toBe(0.5)
				expect(near(D.transparency(CFG, 9.99), 0.995)).toBe(true)
				expect(D.transparency(CFG, 10)).toBeNil()
				expect(D.transparency(CFG, 11)).toBeNil()
			end
		)

		t.test("음수 나이는 0, 비유한은 제거", function()
			expect(D.transparency(CFG, -5)).toBe(0)
			expect(D.transparency(CFG, 0 / 0)).toBeNil()
		end)
	end)
end
