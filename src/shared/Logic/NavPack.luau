--!strict
-- [순수] 항행 마스크 압축·복원(7a단계 ship-logic). 계약: docs/stages/stage-7a.md §3.3, 결정 D-174·D-175. 서버 VehicleService 가 plan.Terrain.Water(3a NavMask.WaterGrid)를 한 번 압축해 캐시하고,
--       클라이언트 ShipDriveController 가 Net.invokeServer(Names.Remote.ShipGetNavMask)로 한 번 받아 복원해 진행 방향 탐침(ShipDrive 4))에 쓴다.
-- 사양: "항행 가능 구간을 데이터 마스크로 미리 계산한다"(3a) · "함선은 기준 미만 구간에 진입할 수 없다". 서버 판정(NavMask.isNavigable)과 모든 셀에서 같은 결과여야 한다.
-- 이 모듈은 Roblox 를 모른다. 서버 격자(WaterGrid)에서 셀당 1바이트 Class 문자열을 1비트/셀(항행 가능 = 1)로 줄이고(약 250000 셀 → 31250 바이트) 인쇄 가능 문자열(표준 base64)로 바꾼다.
--
-- 형식(Packed — RemoteFunction 으로 그대로 보낼 수 있는 원시 값 표):
--   { Version = NavPack.VERSION(1), OriginX, OriginZ, CellSize, Cols, Rows, Data = base64(비트맵) }
--   비트맵: 셀 번호 n = row × Cols + col(0 기반, 행은 북→남·열은 서→동, MapSpace 머리말과 같다) → 바이트 floor(n / 8), 비트 n % 8(최하위 비트가 먼저). 비트 1 = 항행 가능.
--   바이트 수 = ceil(Cols × Rows / 8), 마지막 바이트의 남는 비트는 0. base64 = 표준 알파벳(A–Z a–z 0–9 + /)과 '=' 패딩(RFC 4648).
-- 좌표 → 셀(MapSpace.cellIndex 와 같은 규칙): col = floor((x - OriginX) / CellSize), row = floor((z - OriginZ) / CellSize). 격자 밖·비유한(NaN·±inf)이면 항행 불가(false).
--
-- API
--   encode(grid, navigableClasses) → Packed
--     grid = { OriginX, OriginZ, CellSize, Cols, Rows, Class: string }(3a NavMask.WaterGrid 의 부분 집합. Bed 는 필요 없다). navigableClasses = Class 바이트 값 목록(호출자가 Data/MapKinds.WaterClass 의 Sea·RiverNavigable 를 넘긴다) — 이 값이면 비트 1.
--     Class 길이가 Cols × Rows 가 아니거나 격자 값이 유효하지 않으면 error(설정·호출 버그, 서버 안에서만 부른다).
--   decode(packed, maxChars?) → Mask?
--     클라이언트가 받은 외부 값이라 오류 대신 nil. 형식 검사: 표·Version == 1·OriginX/OriginZ 유한·CellSize 유한한 양수·Cols/Rows 1 이상의 정수(Cols × Rows <= MAX_CELLS)·Data 문자열(maxChars 가 있으면 길이 <= maxChars)·
--     base64 문자만·복원 길이 == ceil(Cols × Rows / 8). 하나라도 어긋나면 nil. Mask = { OriginX, OriginZ, CellSize, Cols, Rows, Bits: string(복원한 바이너리) }(Bits 는 질의용 불변 값).
--   isNavigable(mask, x, z) → boolean   O(1). 입력이 이상하면(비유한·밖) false.
--   byteCount(cols, rows) → number      ceil(cols × rows / 8)(정수 아니면 0).
-- 시험이 고정하는 것: encode → decode 왕복에서 모든 셀 질의가 같음 / 서버 NavMask.isNavigableIn 과 실제 3a 계획의 모든 셀 중심·셀 경계(±ε)·맵 밖·NaN 에서 일치 / 클래스 선택(항행 클래스만 1) /
--   조작된 입력(Version 다름·길이 불일치·base64 아님·maxChars 초과·음수·비정수·너무 큰 격자) → nil / 마지막 바이트 남는 비트 0 / 결정적(같은 입력 같은 문자열) / 입력 불변.

local NavPack = {}

export type Packed = {
	Version: number,
	OriginX: number,
	OriginZ: number,
	CellSize: number,
	Cols: number,
	Rows: number,
	Data: string,
}
export type Mask = {
	OriginX: number,
	OriginZ: number,
	CellSize: number,
	Cols: number,
	Rows: number,
	Bits: string,
}
export type Grid = { OriginX: number, OriginZ: number, CellSize: number, Cols: number, Rows: number, Class: string }

NavPack.VERSION = 1
NavPack.MAX_CELLS = 16777216 -- 형식 검사 상한(4096 × 4096 셀 — 비정상 응답이 메모리를 폭주시키지 않게. 게임플레이 수치 아님)

-- 표준 base64 알파벳(RFC 4648). 인덱스 0~63.
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local PAD = 61 -- string.byte("=")
local CHUNK = 3000 -- string.char / string.byte 한 번에 다루는 최대 개수(스택 한계 안쪽, 3 의 배수)

local ENCODE: { number } = {} -- 인덱스(0~63) → 글자 바이트
local DECODE: { [number]: number } = {} -- 글자 바이트 → 인덱스
for index = 0, 63 do
	local byte = string.byte(ALPHABET, index + 1)
	ENCODE[index] = byte
	DECODE[byte] = index
end

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInteger(value: any): boolean
	return isFinite(value) and math.floor(value) == value
end

function NavPack.byteCount(cols: number, rows: number): number
	if not isInteger(cols) or not isInteger(rows) or cols <= 0 or rows <= 0 then
		return 0
	end
	return math.ceil((cols * rows) / 8)
end

-- 바이트 배열 → base64 문자열
local function base64Encode(bytes: { number }, count: number): string
	local parts: { string } = {}
	local chars: { number } = {}
	local used = 0
	local function flush()
		if used > 0 then
			table.insert(parts, string.char(table.unpack(chars, 1, used)))
			used = 0
		end
	end
	local function push(value: number)
		used += 1
		chars[used] = value
		if used >= CHUNK then
			flush()
		end
	end
	local index = 1
	while index <= count do
		local b1, b2, b3 = bytes[index], bytes[index + 1], bytes[index + 2]
		local remaining = count - index + 1
		local packed = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
		push(ENCODE[bit32.rshift(packed, 18)])
		push(ENCODE[bit32.band(bit32.rshift(packed, 12), 63)])
		push(if remaining >= 2 then ENCODE[bit32.band(bit32.rshift(packed, 6), 63)] else PAD)
		push(if remaining >= 3 then ENCODE[bit32.band(packed, 63)] else PAD)
		index += 3
	end
	flush()
	return table.concat(parts)
end

function NavPack.encode(grid: Grid, navigableClasses: { number }): Packed
	if type(grid) ~= "table" then
		error("NavPack.encode: grid 표가 아니다", 2)
	end
	if not isFinite(grid.OriginX) or not isFinite(grid.OriginZ) then
		error("NavPack.encode: grid 원점은 유한한 숫자여야 한다", 2)
	end
	if not isFinite(grid.CellSize) or grid.CellSize <= 0 then
		error("NavPack.encode: grid.CellSize 는 유한한 양수여야 한다", 2)
	end
	if not isInteger(grid.Cols) or not isInteger(grid.Rows) or grid.Cols < 1 or grid.Rows < 1 then
		error("NavPack.encode: grid.Cols/Rows 는 1 이상의 정수여야 한다", 2)
	end
	local cells = grid.Cols * grid.Rows
	if cells > NavPack.MAX_CELLS then
		error("NavPack.encode: 격자가 너무 크다: " .. cells, 2)
	end
	if type(grid.Class) ~= "string" or #grid.Class ~= cells then
		error("NavPack.encode: grid.Class 길이가 Cols × Rows 와 다르다", 2)
	end
	if type(navigableClasses) ~= "table" then
		error("NavPack.encode: navigableClasses 표가 아니다", 2)
	end
	local navigable: { [number]: boolean } = {}
	for _, class in navigableClasses do
		if not isFinite(class) then
			error("NavPack.encode: navigableClasses 는 숫자 목록이어야 한다", 2)
		end
		navigable[class] = true
	end

	-- 셀 → 비트(최하위 비트 먼저)
	local byteTotal = NavPack.byteCount(grid.Cols, grid.Rows)
	local bytes: { number } = table.create(byteTotal, 0)
	local classString = grid.Class
	local cell = 0
	while cell < cells do
		local last = math.min(cells, cell + CHUNK)
		local classes = { string.byte(classString, cell + 1, last) }
		for offset, class in classes do
			if navigable[class] then
				local n = cell + offset - 1
				local byteIndex = bit32.rshift(n, 3) + 1
				bytes[byteIndex] = bit32.bor(bytes[byteIndex], bit32.lshift(1, bit32.band(n, 7)))
			end
		end
		cell = last
	end

	return {
		Version = NavPack.VERSION,
		OriginX = grid.OriginX,
		OriginZ = grid.OriginZ,
		CellSize = grid.CellSize,
		Cols = grid.Cols,
		Rows = grid.Rows,
		Data = base64Encode(bytes, byteTotal),
	}
end

-- base64 문자열 → 바이너리 문자열. 형식이 어긋나면 nil(길이 expectedBytes 기준 엄격 검사).
local function base64Decode(data: string, expectedBytes: number): string?
	local padCount = (3 - expectedBytes % 3) % 3
	local expectedLength = math.ceil(expectedBytes / 3) * 4
	if #data ~= expectedLength then
		return nil
	end
	local parts: { string } = {}
	local out: { number } = {}
	local used = 0
	local index = 1
	while index <= expectedLength do
		local c1, c2, c3, c4 = string.byte(data, index, index + 3)
		local last = index + 3 == expectedLength
		local v1, v2 = DECODE[c1], DECODE[c2]
		local v3, v4 = DECODE[c3], DECODE[c4]
		if last and padCount > 0 then
			if padCount == 2 then
				if v1 == nil or v2 == nil or c3 ~= PAD or c4 ~= PAD then
					return nil
				end
				v3, v4 = 0, 0
			else
				if v1 == nil or v2 == nil or v3 == nil or c4 ~= PAD then
					return nil
				end
				v4 = 0
			end
		elseif v1 == nil or v2 == nil or v3 == nil or v4 == nil then
			return nil
		end
		local packed = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
		local keep = if last then 3 - padCount else 3
		out[used + 1] = bit32.rshift(packed, 16)
		if keep >= 2 then
			out[used + 2] = bit32.band(bit32.rshift(packed, 8), 255)
		end
		if keep >= 3 then
			out[used + 3] = bit32.band(packed, 255)
		end
		used += keep
		if used >= CHUNK then
			table.insert(parts, string.char(table.unpack(out, 1, used)))
			used = 0
		end
		index += 4
	end
	if used > 0 then
		table.insert(parts, string.char(table.unpack(out, 1, used)))
	end
	return table.concat(parts)
end

function NavPack.decode(packed: any, maxChars: number?): Mask?
	if type(packed) ~= "table" or packed.Version ~= NavPack.VERSION then
		return nil
	end
	local originX, originZ, cellSize = packed.OriginX, packed.OriginZ, packed.CellSize
	local cols, rows, data = packed.Cols, packed.Rows, packed.Data
	if not isFinite(originX) or not isFinite(originZ) then
		return nil
	end
	if not isFinite(cellSize) or cellSize <= 0 then
		return nil
	end
	if not isInteger(cols) or not isInteger(rows) or cols < 1 or rows < 1 or cols * rows > NavPack.MAX_CELLS then
		return nil
	end
	if type(data) ~= "string" then
		return nil
	end
	if isFinite(maxChars) and #data > (maxChars :: number) then
		return nil
	end
	local bits = base64Decode(data, NavPack.byteCount(cols, rows))
	if bits == nil then
		return nil
	end
	return {
		OriginX = originX,
		OriginZ = originZ,
		CellSize = cellSize,
		Cols = cols,
		Rows = rows,
		Bits = bits,
	}
end

-- 좌표 → 셀(MapSpace.cellIndex 와 같은 규칙) → 비트. 격자 밖·비유한이면 false.
function NavPack.isNavigable(mask: Mask, x: number, z: number): boolean
	if not isFinite(x) or not isFinite(z) then
		return false
	end
	local col = math.floor((x - mask.OriginX) / mask.CellSize)
	local row = math.floor((z - mask.OriginZ) / mask.CellSize)
	-- NaN 도 걸러지도록 "안쪽이면" 형태로 비교한다
	if not (col >= 0 and col < mask.Cols and row >= 0 and row < mask.Rows) then
		return false
	end
	local n = row * mask.Cols + col
	local byte = string.byte(mask.Bits, bit32.rshift(n, 3) + 1)
	if byte == nil then
		return false
	end
	return bit32.band(bit32.rshift(byte, bit32.band(n, 7)), 1) == 1
end

return NavPack
