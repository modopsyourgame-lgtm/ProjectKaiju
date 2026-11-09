--!strict
-- [순수] 시드 고정 난수 생성기(mulberry32).
-- math.random / Random.new 대신 이것을 쓰면 Roblox·Lune 어디서 실행해도 같은 시드에서 같은 결과가 나온다.
-- (맵 생성, 파밍 지점 배치 등 "다시 실행해도 같은 결과"가 필요한 곳에 사용)

local Rng = {}
Rng.__index = Rng

export type Rng = typeof(setmetatable({} :: { state: number }, Rng))

local TWO32 = 4294967296

-- 32비트 정수 곱셈(하위 32비트만). 배정밀도 실수(2^53) 안에서 정확하도록 16비트로 쪼개서 계산한다.
local function imul(a: number, b: number): number
	local aHi = bit32.rshift(a, 16)
	local aLo = bit32.band(a, 0xFFFF)
	return (aLo * b + (aHi * b % 65536) * 65536) % TWO32
end

-- 시드는 정수로 취급한다(소수는 버림, 음수 가능).
function Rng.new(seed: number): Rng
	return setmetatable({ state = math.floor(seed) % TWO32 }, Rng)
end

-- [0, 1) 범위의 실수
function Rng.float(self: Rng): number
	local a = (self.state + 0x6D2B79F5) % TWO32
	self.state = a
	local t = imul(bit32.bxor(a, bit32.rshift(a, 15)), bit32.bor(1, a))
	t = bit32.bxor((t + imul(bit32.bxor(t, bit32.rshift(t, 7)), bit32.bor(61, t))) % TWO32, t)
	return bit32.bxor(t, bit32.rshift(t, 14)) / TWO32
end

-- [min, max) 범위의 실수
function Rng.range(self: Rng, min: number, max: number): number
	return min + (max - min) * Rng.float(self)
end

-- [min, max] 범위의 정수(양 끝 포함)
function Rng.int(self: Rng, min: number, max: number): number
	return min + math.floor(Rng.float(self) * (max - min + 1))
end

-- 확률 p(0~1)로 true
function Rng.chance(self: Rng, p: number): boolean
	return Rng.float(self) < p
end

-- 배열에서 하나를 무작위로 고른다. 빈 배열이면 오류.
function Rng.pick<T>(self: Rng, list: { T }): T
	assert(#list > 0, "Rng.pick: 빈 배열")
	return list[Rng.int(self, 1, #list)]
end

-- 배열을 제자리에서 섞는다(Fisher-Yates). 같은 배열을 반환한다.
function Rng.shuffle<T>(self: Rng, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = Rng.int(self, 1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

-- 이 생성기에서 파생된 독립 생성기. 같은 salt 면 항상 같은 결과가 나온다(영역별 난수 분리용).
function Rng.fork(self: Rng, salt: number): Rng
	-- 모든 중간값이 2^53 미만이라 어떤 환경에서도 정확히 같은 정수가 나온다.
	return Rng.new(self.state * 31 + (math.floor(salt) % TWO32) * 40503 + 12345)
end

return Rng
