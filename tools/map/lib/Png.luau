--!strict
-- [도구 라이브러리 · 순수] PNG 인코더(3a단계 plan). 계약: docs/stages/stage-3a.md §3.11.
-- 청크(IHDR/IDAT/IEND, CRC32)를 직접 쓰고, 압축은 호출자가 주입한다(Lune: function(s) return serde.compress("zlib", s) end).
-- 이 파일은 파일 시스템·프로세스에 접근하지 않는다 → 순수 부분(CRC32 알려진 값, 청크 구조, 필터 바이트)을 Lune 스펙이 시험한다.
-- 형식: 8비트 RGB(색 종류 2), 인터레이스 없음, 스캔라인마다 필터 종류 0(None) 한 바이트를 앞에 붙인다.

local Png = {}

Png.SIGNATURE = "\137PNG\r\n\26\n" -- 고정값: PNG 파일 서명 8바이트

local CRC_POLY = 0xEDB88320 -- 고정값: IEEE 802.3 다항식(비트 반전 형태)
local BIT_DEPTH = 8 -- 고정값: 채널당 8비트
local COLOR_TYPE_RGB = 2 -- 고정값: PNG 색 종류 2 = 트루컬러(RGB)
local FILTER_NONE = 0 -- 고정값: 스캔라인 필터 0 = None
local READ_CHUNK = 8192 -- buffer 를 문자열로 바꿔 CRC 를 계산할 때 한 번에 처리하는 바이트 수

-- CRC 표(256 항목)는 처음 쓸 때 한 번 만든다
local crcTable: { number }? = nil

local function getCrcTable(): { number }
	if crcTable ~= nil then
		return crcTable
	end
	local built: { number } = {}
	for n = 0, 255 do
		local c = n
		for _ = 1, 8 do
			if bit32.band(c, 1) == 1 then
				c = bit32.bxor(CRC_POLY, bit32.rshift(c, 1))
			else
				c = bit32.rshift(c, 1)
			end
		end
		built[n + 1] = c
	end
	crcTable = built
	return built
end

-- 이어 붙여 계산하기 위한 내부 갱신(초기값 0xFFFFFFFF, 마지막에 반전은 호출자가)
local function crcUpdate(crc: number, data: string): number
	local tbl = getCrcTable()
	local length = #data
	local first = 1
	while first <= length do
		local last = math.min(length, first + READ_CHUNK - 1)
		local bytes = { string.byte(data, first, last) }
		for i = 1, #bytes do
			crc = bit32.bxor(bit32.rshift(crc, 8), tbl[bit32.band(bit32.bxor(crc, bytes[i]), 0xFF) + 1])
		end
		first = last + 1
	end
	return crc
end

-- CRC-32(IEEE 802.3, 다항식 0xEDB88320). 알려진 값: crc32("123456789") = 0xCBF43926, crc32("") = 0
function Png.crc32(data: string): number
	if type(data) ~= "string" then
		error("Png.crc32: data 는 문자열이어야 한다: " .. type(data))
	end
	return bit32.bxor(crcUpdate(0xFFFFFFFF, data), 0xFFFFFFFF)
end

-- 청크 하나: 길이(4바이트 빅엔디언) + 종류(4글자) + 데이터 + CRC32(종류 + 데이터)
function Png.chunk(kind: string, data: string): string
	if type(kind) ~= "string" or #kind ~= 4 then
		error("Png.chunk: 종류는 4글자 문자열이어야 한다: " .. tostring(kind))
	end
	if type(data) ~= "string" then
		error("Png.chunk: data 는 문자열이어야 한다: " .. type(data))
	end
	local crc = bit32.bxor(crcUpdate(crcUpdate(0xFFFFFFFF, kind), data), 0xFFFFFFFF)
	return string.pack(">I4", #data) .. kind .. data .. string.pack(">I4", crc)
end

-- rgb: 픽셀당 3바이트, 행 우선(북→남, 서→동), 길이 = width * height * 3 의 buffer.
-- compress: zlib 압축 함수(주입). 반환: PNG 파일 전체 바이트 문자열. 크기가 맞지 않으면 오류.
function Png.encode(width: number, height: number, rgb: buffer, compress: (string) -> string): string
	if type(width) ~= "number" or type(height) ~= "number" or width < 1 or height < 1 then
		error("Png.encode: 너비·높이는 1 이상이어야 한다: " .. tostring(width) .. "x" .. tostring(height))
	end
	if width ~= math.floor(width) or height ~= math.floor(height) then
		error("Png.encode: 너비·높이는 정수여야 한다: " .. tostring(width) .. "x" .. tostring(height))
	end
	if type(compress) ~= "function" then
		error("Png.encode: compress 함수가 필요하다")
	end
	local rowBytes = width * 3
	local expected = rowBytes * height
	if buffer.len(rgb) ~= expected then
		error(
			"Png.encode: rgb 길이가 맞지 않는다: 기대 "
				.. expected
				.. "(= "
				.. width
				.. " * "
				.. height
				.. " * 3), 실제 "
				.. buffer.len(rgb)
		)
	end

	-- 스캔라인마다 필터 바이트 하나(0)를 앞에 붙인 원본 데이터
	local raw = buffer.create(height * (rowBytes + 1))
	for row = 0, height - 1 do
		local dest = row * (rowBytes + 1)
		buffer.writeu8(raw, dest, FILTER_NONE)
		buffer.copy(raw, dest + 1, rgb, row * rowBytes, rowBytes)
	end

	local compressed = compress(buffer.tostring(raw))
	if type(compressed) ~= "string" then
		error("Png.encode: compress 는 문자열을 돌려줘야 한다: " .. type(compressed))
	end
	local header = string.pack(">I4I4BBBBB", width, height, BIT_DEPTH, COLOR_TYPE_RGB, 0, 0, 0)
	return Png.SIGNATURE .. Png.chunk("IHDR", header) .. Png.chunk("IDAT", compressed) .. Png.chunk("IEND", "")
end

return Png
