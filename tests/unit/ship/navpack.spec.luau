--!nonstrict
-- 7a단계 ship-logic: Logic/NavPack(항행 비트맵 압축·복원·질의). 계약: docs/stages/stage-7a.md §3.3·§9.2, 결정 D-175.
-- 사양: "항행 가능 구간을 데이터 마스크로 미리 계산한다"(3a) · "함선은 기준 미만 구간에 진입할 수 없다": 서버가 1비트/셀 base64 로 압축해 보내고 클라이언트가 복원해 탐침에 쓴다.
-- 실제 3a 마스크와의 전 셀 일치는 navpack_plan.spec.
return function(t)
	local expect = t.expect
	local NavPack = t.load("shared/Logic/NavPack")
	local MapKinds = t.load("shared/Data/MapKinds")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Ship = t.load("shared/Config/Ship")

	local LAND, SEA, NAVIGABLE, NARROW =
		MapKinds.WaterClass.Land,
		MapKinds.WaterClass.Sea,
		MapKinds.WaterClass.RiverNavigable,
		MapKinds.WaterClass.RiverNarrow
	local NAV_CLASSES = { SEA, NAVIGABLE }

	-- 클래스 숫자 배열(셀 번호 순) → 격자
	local function gridOf(cols, rows, classes, extra)
		local chars = {}
		for index = 1, cols * rows do
			chars[index] = string.char(classes[index])
		end
		local grid =
			{ OriginX = -50, OriginZ = -30, CellSize = 10, Cols = cols, Rows = rows, Class = table.concat(chars) }
		for key, value in extra or {} do
			grid[key] = value
		end
		return grid
	end

	-- 결정적인 가짜 격자(모든 클래스가 섞이게)
	local function mixedGrid(cols, rows)
		local classes = {}
		for index = 1, cols * rows do
			classes[index] = (index * 7 + math.floor(index / 5)) % 4
		end
		return gridOf(cols, rows, classes), classes
	end

	local function isNav(class)
		return class == SEA or class == NAVIGABLE
	end

	local function validPacked()
		return NavPack.encode(gridOf(8, 1, { 1, 0, 1, 1, 0, 0, 0, 1 }), NAV_CLASSES)
	end

	local function with(packed, key, value)
		local copy = table.clone(packed)
		copy[key] = value
		return copy
	end

	t.describe("encode: 형식(비트 순서·base64·패딩)", function()
		t.test(
			"셀 n 은 바이트 floor(n / 8) 의 비트 n % 8(최하위 먼저), 1 = 항행 가능 → 표준 base64",
			function()
				-- 비트 0·2·3·7 = 1 + 4 + 8 + 128 = 141 = 0x8D → base64 "jQ=="
				local packed = NavPack.encode(gridOf(8, 1, { 1, 0, 1, 1, 0, 0, 0, 1 }), NAV_CLASSES)
				expect(packed.Data).toBe("jQ==")
				expect(packed.Version).toBe(NavPack.VERSION)
				expect(NavPack.VERSION).toBe(1)
				expect(packed.OriginX).toBe(-50)
				expect(packed.OriginZ).toBe(-30)
				expect(packed.CellSize).toBe(10)
				expect(packed.Cols).toBe(8)
				expect(packed.Rows).toBe(1)
			end
		)

		t.test(
			'마지막 바이트의 남는 비트는 0: 9셀이 모두 항행 가능이면 { 255, 1 } = "/wE="',
			function()
				local packed = NavPack.encode(gridOf(3, 3, { 1, 1, 1, 1, 1, 1, 1, 1, 1 }), NAV_CLASSES)
				expect(packed.Data).toBe("/wE=")
			end
		)

		t.test("행은 북→남(Z), 열은 서→동(X) 순서: 셀 번호 = row × Cols + col", function()
			-- 3열 2행: (col 2, row 1) = 번호 5 만 항행 가능 → 바이트 0 의 비트 5 = 32 → "IA=="
			local packed = NavPack.encode(gridOf(3, 2, { 0, 0, 0, 0, 0, 1 }), NAV_CLASSES)
			expect(packed.Data).toBe("IA==")
			local mask = NavPack.decode(packed)
			-- 격자 원점 (-50, -30), 셀 10: col 2 = x 중심 -25, row 1 = z 중심 -15
			expect(NavPack.isNavigable(mask, -25, -15)).toBe(true)
			expect(NavPack.isNavigable(mask, -15, -15)).toBe(false)
			expect(NavPack.isNavigable(mask, -25, -25)).toBe(false)
		end)

		t.test(
			"base64 길이는 4 × ceil(바이트 / 3), 패딩 0~2 개, 알파벳은 표준(A-Z a-z 0-9 + /)",
			function()
				for _, size in { { 8, 1 }, { 16, 1 }, { 24, 1 }, { 13, 7 }, { 5, 5 }, { 1, 1 } } do
					local grid = mixedGrid(size[1], size[2])
					local packed = NavPack.encode(grid, NAV_CLASSES)
					local bytes = math.ceil(size[1] * size[2] / 8)
					expect(NavPack.byteCount(size[1], size[2])).toBe(bytes)
					expect(#packed.Data).toBe(math.ceil(bytes / 3) * 4)
					expect(string.match(packed.Data, "^[A-Za-z0-9+/]*=?=?$")).toBe(packed.Data)
				end
			end
		)

		t.test("클래스 선택: navigableClasses 에 든 값만 1(Sea 만 / Sea+River / 모두 / 없음)", function()
			local classes = { LAND, SEA, NAVIGABLE, NARROW }
			local grid = gridOf(4, 1, classes)
			local function bitsFor(list)
				local mask = NavPack.decode(NavPack.encode(grid, list))
				local result = {}
				for col = 0, 3 do
					table.insert(result, NavPack.isNavigable(mask, -50 + col * 10 + 5, -25))
				end
				return result
			end
			expect(bitsFor({ SEA })).toEqual({ false, true, false, false })
			expect(bitsFor({ SEA, NAVIGABLE })).toEqual({ false, true, true, false })
			expect(bitsFor({ NAVIGABLE, NARROW })).toEqual({ false, false, true, true })
			expect(bitsFor({ LAND, SEA, NAVIGABLE, NARROW })).toEqual({ true, true, true, true })
			expect(bitsFor({})).toEqual({ false, false, false, false })
		end)

		t.test(
			"결정적(같은 입력 = 같은 문자열)이고 입력(grid·클래스 목록)을 바꾸지 않는다",
			function()
				local grid = mixedGrid(13, 7)
				local list = { SEA, NAVIGABLE }
				local before = TableUtil.deepCopy({ grid, list })
				local first = NavPack.encode(grid, list)
				local second = NavPack.encode(grid, list)
				expect(first).toEqual(second)
				expect(TableUtil.deepCopy({ grid, list })).toEqual(before)
			end
		)

		t.test(
			"Packed 는 RemoteFunction 으로 그대로 보낼 수 있는 원시 값 표(숫자·문자열뿐)다",
			function()
				local packed = validPacked()
				local keys = 0
				for key, value in packed do
					keys += 1
					expect(type(key)).toBe("string")
					expect(type(value) == "number" or type(value) == "string").toBe(true)
				end
				expect(keys).toBe(7)
			end
		)

		t.test(
			"설정·호출 버그는 error: Class 길이 불일치·Cols/Rows 비정수·CellSize <= 0·원점 비유한·너무 큰 격자·잘못된 클래스 목록",
			function()
				local base = gridOf(2, 2, { 1, 1, 1, 1 })
				local function encode(grid, list)
					return function()
						NavPack.encode(grid, list or NAV_CLASSES)
					end
				end
				expect(encode(with(base, "Class", "\1\1\1"))).toThrow("Class")
				expect(encode(with(base, "Cols", 2.5))).toThrow("Cols")
				expect(encode(with(base, "Rows", 0))).toThrow("Rows")
				expect(encode(with(base, "CellSize", 0))).toThrow("CellSize")
				expect(encode(with(base, "CellSize", 0 / 0))).toThrow("CellSize")
				expect(encode(with(base, "OriginX", math.huge))).toThrow("원점")
				expect(encode(with(base, "Cols", NavPack.MAX_CELLS + 1))).toThrow("너무 크다")
				expect(encode(base, { "x" })).toThrow("navigableClasses")
				expect(encode(base, "x")).toThrow("navigableClasses")
				expect(encode(nil)).toThrow("grid")
			end
		)

		t.test(
			"실제 크기(500 × 500 셀)는 약 31 KB 비트맵 → base64 41668 자, 전송 상한(MaxPayloadChars) 안",
			function()
				local count = 500 * 500
				local chars = table.create(count, "\1")
				for index = 1, count, 3 do
					chars[index] = "\0"
				end
				local packed = NavPack.encode({
					OriginX = -5000,
					OriginZ = -5000,
					CellSize = 20,
					Cols = 500,
					Rows = 500,
					Class = table.concat(chars),
				}, NAV_CLASSES)
				expect(#packed.Data).toBe(41668)
				expect(#packed.Data).toBeLessThan(Ship.NavMaskNet.MaxPayloadChars)
				local mask = NavPack.decode(packed, Ship.NavMaskNet.MaxPayloadChars)
				expect(mask).never.toBeNil()
				expect(NavPack.isNavigable(mask, -5000 + 10, -5000 + 10)).toBe(false) -- 번호 0
				expect(NavPack.isNavigable(mask, -5000 + 30, -5000 + 10)).toBe(true) -- 번호 1
			end
		)
	end)

	t.describe("decode: 왕복 일치와 조작된 입력 → nil", function()
		t.test(
			"encode → decode 왕복에서 모든 셀 질의가 원래 클래스(항행 가능 여부)와 같다(여러 크기)",
			function()
				for _, size in { { 1, 1 }, { 7, 1 }, { 8, 1 }, { 9, 1 }, { 13, 7 }, { 16, 16 }, { 31, 5 }, { 64, 3 } } do
					local grid, classes = mixedGrid(size[1], size[2])
					local mask = NavPack.decode(NavPack.encode(grid, NAV_CLASSES))
					expect(mask).never.toBeNil()
					expect(mask.Cols).toBe(size[1])
					expect(mask.Rows).toBe(size[2])
					expect(#mask.Bits).toBe(NavPack.byteCount(size[1], size[2]))
					for row = 0, size[2] - 1 do
						for col = 0, size[1] - 1 do
							local x = grid.OriginX + (col + 0.5) * grid.CellSize
							local z = grid.OriginZ + (row + 0.5) * grid.CellSize
							expect(NavPack.isNavigable(mask, x, z)).toBe(isNav(classes[row * size[1] + col + 1]))
						end
					end
				end
			end
		)

		t.test(
			"복원한 Mask 는 원점·셀 크기·격자 크기를 그대로 담고 packed 와 표를 공유하지 않는다",
			function()
				local packed = validPacked()
				local mask = NavPack.decode(packed)
				expect(mask.OriginX).toBe(packed.OriginX)
				expect(mask.OriginZ).toBe(packed.OriginZ)
				expect(mask.CellSize).toBe(packed.CellSize)
				expect(type(mask.Bits)).toBe("string")
				local snapshot = TableUtil.deepCopy(packed)
				NavPack.decode(packed)
				expect(packed).toEqual(snapshot)
			end
		)

		t.test(
			"조작된 입력은 오류 없이 nil: 표가 아님·Version 다름·필드 없음·자료형 다름",
			function()
				local packed = validPacked()
				for _, bad in
					{
						"x",
						5,
						true,
						{},
						with(packed, "Version", 2),
						with(packed, "Version", nil),
						with(packed, "Data", nil),
						with(packed, "Data", 5),
					}
				do
					expect(NavPack.decode(bad)).toBeNil()
				end
				expect(NavPack.decode(nil)).toBeNil()
				for _, key in { "OriginX", "OriginZ", "CellSize", "Cols", "Rows" } do
					expect(NavPack.decode(with(packed, key, nil))).toBeNil()
					expect(NavPack.decode(with(packed, key, "1"))).toBeNil()
					expect(NavPack.decode(with(packed, key, 0 / 0))).toBeNil()
				end
				expect(NavPack.decode(with(packed, "OriginX", math.huge))).toBeNil()
				expect(NavPack.decode(with(packed, "OriginZ", -math.huge))).toBeNil()
			end
		)

		t.test(
			"격자 크기 검사: CellSize <= 0·Cols/Rows 0·음수·비정수·너무 큰 격자(MAX_CELLS 초과) → nil",
			function()
				local packed = validPacked()
				expect(NavPack.decode(with(packed, "CellSize", 0))).toBeNil()
				expect(NavPack.decode(with(packed, "CellSize", -10))).toBeNil()
				expect(NavPack.decode(with(packed, "Cols", 0))).toBeNil()
				expect(NavPack.decode(with(packed, "Rows", 0))).toBeNil()
				expect(NavPack.decode(with(packed, "Cols", -8))).toBeNil()
				expect(NavPack.decode(with(packed, "Rows", -1))).toBeNil()
				expect(NavPack.decode(with(packed, "Cols", 2.5))).toBeNil()
				expect(NavPack.decode(with(packed, "Cols", math.huge))).toBeNil()
				local huge = table.clone(packed)
				huge.Cols, huge.Rows = 5000, 5000
				expect(NavPack.decode(huge)).toBeNil()
				expect(NavPack.byteCount(4096, 4096)).toBe(NavPack.MAX_CELLS / 8)
				local limit = table.clone(packed)
				limit.Cols, limit.Rows = 4096, 4096
				limit.Data = string.rep("A", math.ceil(NavPack.MAX_CELLS / 8 / 3) * 4 - 1) .. "=" -- 2097152 바이트 = 3 의 배수 + 2 → 패딩 1개
				expect(NavPack.decode(limit)).never.toBeNil() -- 정확히 상한은 허용
			end
		)

		t.test("Data 길이가 격자와 맞지 않으면(짧음·김·빈 문자열) nil", function()
			local packed = validPacked() -- "jQ=="
			expect(NavPack.decode(with(packed, "Data", "jQ="))).toBeNil()
			expect(NavPack.decode(with(packed, "Data", "jQ==AAAA"))).toBeNil()
			expect(NavPack.decode(with(packed, "Data", ""))).toBeNil()
			expect(NavPack.decode(with(packed, "Cols", 16))).toBeNil() -- 격자는 2바이트인데 Data 는 1바이트
			expect(NavPack.decode(with(packed, "Rows", 2))).toBeNil()
		end)

		t.test("base64 가 아닌 문자·URL-safe 알파벳·잘못된 '=' 위치·공백 → nil", function()
			local packed = validPacked()
			for _, bad in { "jQ!=", "jQ-=", "j_==", "jQ=A", "j=Q=", "=jQ=", "jQ ==", "jQ\n=", "jQ=\0" } do
				expect(NavPack.decode(with(packed, "Data", bad))).toBeNil()
			end
			expect(NavPack.decode(with(packed, "Data", "jQ="))).toBeNil() -- 패딩 개수 불일치
			expect(NavPack.decode(with(packed, "Data", "jQ=="))).never.toBeNil()
			local wide = NavPack.encode(gridOf(24, 1, table.create(24, 1)), NAV_CLASSES) -- 3바이트: 패딩 없음
			expect(string.sub(wide.Data, -1)).never.toBe("=")
			expect(NavPack.decode(with(wide, "Data", string.sub(wide.Data, 1, 3) .. "="))).toBeNil()
		end)

		t.test(
			"maxChars: Data 길이가 상한 이하면 통과(경계 포함), 초과면 nil, 없으면 검사 안 함",
			function()
				local packed = validPacked()
				expect(NavPack.decode(packed, #packed.Data)).never.toBeNil()
				expect(NavPack.decode(packed, #packed.Data - 1)).toBeNil()
				expect(NavPack.decode(packed, 0)).toBeNil()
				expect(NavPack.decode(packed, nil)).never.toBeNil()
				expect(NavPack.decode(packed, Ship.NavMaskNet.MaxPayloadChars)).never.toBeNil()
			end
		)
	end)

	t.describe("isNavigable: 좌표 → 셀 → 비트(MapSpace.cellIndex 와 같은 규칙)", function()
		-- 4열 3행, 원점 (-50, -30), 셀 10: 모든 셀 항행 가능
		local function allOpen()
			return NavPack.decode(NavPack.encode(gridOf(4, 3, table.create(12, 1)), NAV_CLASSES))
		end

		t.test("셀 경계: 원점(포함)·원점 + Cols × CellSize(밖)·바로 안쪽/바깥(±ε)", function()
			local mask = allOpen()
			local eps = 1e-6
			expect(NavPack.isNavigable(mask, -50, -30)).toBe(true) -- 왼쪽 위 모서리는 셀 (0, 0)
			expect(NavPack.isNavigable(mask, -50 - eps, -30)).toBe(false)
			expect(NavPack.isNavigable(mask, -50, -30 - eps)).toBe(false)
			expect(NavPack.isNavigable(mask, -10 - eps, -1 - eps)).toBe(true) -- 마지막 셀 안쪽 모서리
			expect(NavPack.isNavigable(mask, -50 + 40, -15)).toBe(false) -- x 가 정확히 끝 경계(= 밖)
			expect(NavPack.isNavigable(mask, -15, -30 + 30)).toBe(false) -- z 가 정확히 끝 경계(= 밖)
			expect(NavPack.isNavigable(mask, -15, -30 + 30 - eps)).toBe(true)
		end)

		t.test("셀이 바뀌는 경계: 경계 값은 다음 셀에 속한다(floor)", function()
			local classes = { 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0 } -- 4열: 열이 짝수(0·2)면 항행 가능
			local mask = NavPack.decode(NavPack.encode(gridOf(4, 3, classes), NAV_CLASSES))
			expect(NavPack.isNavigable(mask, -40 - 1e-6, -25)).toBe(true) -- 열 0 끝
			expect(NavPack.isNavigable(mask, -40, -25)).toBe(false) -- 열 1 시작
			expect(NavPack.isNavigable(mask, -30, -25)).toBe(true) -- 열 2 시작
		end)

		t.test("격자 밖·NaN·±inf 는 항행 불가(false)", function()
			local mask = allOpen()
			for _, point in
				{
					{ 1e9, 0 },
					{ -1e9, 0 },
					{ 0, 1e9 },
					{ 0, -1e9 },
					{ 0 / 0, 0 },
					{ 0, 0 / 0 },
					{ math.huge, 0 },
					{ 0, -math.huge },
				}
			do
				expect(NavPack.isNavigable(mask, point[1], point[2])).toBe(false)
			end
		end)

		t.test("byteCount: ceil(Cols × Rows / 8), 정수가 아니거나 0 이하이면 0", function()
			expect(NavPack.byteCount(500, 500)).toBe(31250)
			expect(NavPack.byteCount(1, 1)).toBe(1)
			expect(NavPack.byteCount(8, 1)).toBe(1)
			expect(NavPack.byteCount(9, 1)).toBe(2)
			expect(NavPack.byteCount(0, 5)).toBe(0)
			expect(NavPack.byteCount(-3, 5)).toBe(0)
			expect(NavPack.byteCount(2.5, 4)).toBe(0)
			expect(NavPack.byteCount(0 / 0, 4)).toBe(0)
			expect(NavPack.byteCount(4, math.huge)).toBe(0)
		end)
	end)
end
