--!nonstrict
-- 3a단계 plan: PNG 인코더(tools/map/lib/Png). 계약: docs/stages/stage-3a.md §3.11.
-- CRC32 알려진 값·청크 구조·IHDR·필터 바이트를 시험한다(압축은 주입하므로 항등 함수로 원본을 그대로 확인한다).
local serde = require("@lune/serde")
local Png = require("../../../tools/map/lib/Png")

return function(t)
	local expect = t.expect

	local function identity(text)
		return text
	end

	-- PNG 바이트열을 청크 목록 { Kind, Data, Crc }로 쪼갠다(서명 검사 포함)
	local function parseChunks(png)
		expect(string.sub(png, 1, 8)).toBe(Png.SIGNATURE)
		local chunks = {}
		local at = 9
		while at <= #png do
			local length = string.unpack(">I4", png, at)
			local kind = string.sub(png, at + 4, at + 7)
			local data = string.sub(png, at + 8, at + 7 + length)
			local crc = string.unpack(">I4", png, at + 8 + length)
			table.insert(chunks, { Kind = kind, Data = data, Crc = crc })
			at += 12 + length
		end
		expect(at).toBe(#png + 1)
		return chunks
	end

	local function rgbBuffer(bytes)
		local buf = buffer.create(#bytes)
		for i, value in bytes do
			buffer.writeu8(buf, i - 1, value)
		end
		return buf
	end

	t.describe("CRC32(IEEE 802.3, 0xEDB88320)", function()
		t.test("알려진 값: crc32('123456789') = 0xCBF43926, crc32('') = 0", function()
			expect(Png.crc32("123456789")).toBe(0xCBF43926)
			expect(Png.crc32("")).toBe(0)
		end)

		t.test("알려진 값: 'a' = 0xE8B7BE43, 'IEND' = 0xAE426082", function()
			expect(Png.crc32("a")).toBe(0xE8B7BE43)
			expect(Png.crc32("IEND")).toBe(0xAE426082)
		end)

		t.test("긴 입력(블록 경계 8192·16384 근처)도 비트 단위 기준 구현과 같다", function()
			-- 표 없이 비트마다 계산하는 느린 기준 구현
			local function slowCrc(text)
				local crc = 0xFFFFFFFF
				for i = 1, #text do
					crc = bit32.bxor(crc, string.byte(text, i))
					for _ = 1, 8 do
						if bit32.band(crc, 1) == 1 then
							crc = bit32.bxor(bit32.rshift(crc, 1), 0xEDB88320)
						else
							crc = bit32.rshift(crc, 1)
						end
					end
				end
				return bit32.bxor(crc, 0xFFFFFFFF)
			end
			for _, length in { 8191, 8192, 8193, 16384, 17000 } do
				local text = string.rep("\0\255z", length)
				expect(Png.crc32(text)).toBe(slowCrc(text))
			end
			expect(Png.crc32(string.rep("a", 9000))).never.toBe(Png.crc32(string.rep("a", 9001)))
		end)

		t.test("문자열이 아니면 오류", function()
			expect(function()
				Png.crc32(123)
			end).toThrow("문자열")
		end)
	end)

	t.describe("청크 = 길이(4바이트 빅엔디언) + 종류 + 데이터 + CRC32(종류+데이터)", function()
		t.test("IEND 청크는 알려진 12바이트다", function()
			expect(Png.chunk("IEND", "")).toBe("\0\0\0\0IEND\174\66\96\130")
		end)

		t.test("길이·종류·데이터·CRC 가 구조대로 들어간다", function()
			local chunk = Png.chunk("tEXt", "hello")
			expect(#chunk).toBe(4 + 4 + 5 + 4)
			expect(string.unpack(">I4", chunk, 1)).toBe(5)
			expect(string.sub(chunk, 5, 8)).toBe("tEXt")
			expect(string.sub(chunk, 9, 13)).toBe("hello")
			expect(string.unpack(">I4", chunk, 14)).toBe(Png.crc32("tEXthello"))
		end)

		t.test("종류가 4글자가 아니거나 데이터가 문자열이 아니면 오류", function()
			expect(function()
				Png.chunk("ABC", "")
			end).toThrow("4글자")
			expect(function()
				Png.chunk("ABCDE", "")
			end).toThrow("4글자")
			expect(function()
				Png.chunk("IDAT", 5)
			end).toThrow("문자열")
		end)
	end)

	t.describe("encode: 8비트 RGB · 필터 0 · 인터레이스 없음", function()
		-- 3x2 이미지: 행 0 = 빨강 초록 파랑, 행 1 = 흰색 검정 회색
		local pixels = rgbBuffer({ 255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255, 0, 0, 0, 128, 128, 128 })

		t.test("서명 + IHDR + IDAT + IEND 순서이고 모든 CRC 가 맞다", function()
			local chunks = parseChunks(Png.encode(3, 2, pixels, identity))
			expect(#chunks).toBe(3)
			expect(chunks[1].Kind).toBe("IHDR")
			expect(chunks[2].Kind).toBe("IDAT")
			expect(chunks[3].Kind).toBe("IEND")
			expect(chunks[3].Data).toBe("")
			for _, chunk in chunks do
				expect(chunk.Crc).toBe(Png.crc32(chunk.Kind .. chunk.Data))
			end
		end)

		t.test(
			"IHDR: 너비·높이·비트 깊이 8·색 종류 2(RGB)·압축 0·필터 0·인터레이스 0",
			function()
				local header = parseChunks(Png.encode(3, 2, pixels, identity))[1].Data
				expect(#header).toBe(13)
				local width, height, depth, colorType, compression, filter, interlace =
					string.unpack(">I4I4BBBBB", header)
				expect({ width, height, depth, colorType, compression, filter, interlace }).toEqual({
					3,
					2,
					8,
					2,
					0,
					0,
					0,
				})
			end
		)

		t.test("IDAT(압축 전): 스캔라인마다 필터 바이트 0 + 그 행의 RGB", function()
			local raw = parseChunks(Png.encode(3, 2, pixels, identity))[2].Data
			expect(#raw).toBe(2 * (1 + 3 * 3))
			expect(string.byte(raw, 1)).toBe(0)
			expect(string.byte(raw, 11)).toBe(0)
			expect({ string.byte(raw, 2, 10) }).toEqual({ 255, 0, 0, 0, 255, 0, 0, 0, 255 })
			expect({ string.byte(raw, 12, 20) }).toEqual({ 255, 255, 255, 0, 0, 0, 128, 128, 128 })
		end)

		t.test(
			"주입한 compress 의 결과가 IDAT 데이터가 된다(진짜 zlib 은 풀면 원본이 나온다)",
			function()
				local called = 0
				local png = Png.encode(3, 2, pixels, function(raw)
					called += 1
					return "압축됨:" .. #raw
				end)
				expect(called).toBe(1)
				expect(parseChunks(png)[2].Data).toBe("압축됨:20")

				local zipped = parseChunks(Png.encode(3, 2, pixels, function(raw)
					return serde.compress("zlib", raw)
				end))[2].Data
				local raw = parseChunks(Png.encode(3, 2, pixels, identity))[2].Data
				expect(serde.decompress("zlib", zipped)).toBe(raw)
			end
		)

		t.test("1x1 이미지와 같은 입력은 같은 바이트열이다", function()
			local one = rgbBuffer({ 10, 20, 30 })
			local png = Png.encode(1, 1, one, identity)
			expect(png).toBe(Png.encode(1, 1, one, identity))
			expect(parseChunks(png)[2].Data).toBe("\0\10\20\30")
		end)

		t.test(
			"크기가 맞지 않거나 인자가 잘못되면 오류(기대·실제 길이를 알려 준다)",
			function()
				expect(function()
					Png.encode(3, 3, pixels, identity)
				end).toThrow("기대 27")
				expect(function()
					Png.encode(0, 2, pixels, identity)
				end).toThrow("1 이상")
				expect(function()
					Png.encode(1.5, 2, pixels, identity)
				end).toThrow("정수")
				expect(function()
					Png.encode(3, 2, pixels, nil)
				end).toThrow("compress")
				expect(function()
					Png.encode(3, 2, pixels, function()
						return 5
					end)
				end).toThrow("문자열")
			end
		)
	end)
end
