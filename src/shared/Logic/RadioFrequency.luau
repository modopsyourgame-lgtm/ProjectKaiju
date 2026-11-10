--!strict
-- [순수] 무전 주파수 번호 규칙(유효성·+/- 이동·입력 파싱). 계약: docs/stages/stage-11.md §3.1, 결정 D-293.
-- require·Roblox 전역 금지. 설정(Config.Radio.Frequency 섹션 = cfg)은 인자로 받는다. 외부 값(리모트·입력 칸)은 오류 없이 false/nil, 설정 오류만 error.
--
-- ■ isValid(cfg, value) → boolean: value 가 유한한 정수이고 cfg.Min <= value <= cfg.Max 이며 (value - cfg.Min) % cfg.Step == 0. 군 공용 번호도 '유효한 번호'다(맞출 수 없다는 규칙은 RadioRules.checkTune).
-- ■ isReserved(cfg, value) → boolean: value == cfg.Military.
-- ■ step(cfg, current, delta) → number: + / - 버튼 한 번. delta 는 0 이 아닌 정수(부호 = 방향, 크기 = 격자 칸 수. 아니면 error).
--     current 가 nil 이거나 유효하지 않으면 cfg.CivilianStart 를 그대로 돌려준다(처음 누르면 시작 번호부터 — delta 를 적용하지 않는다).
--     아니면 current + delta × cfg.Step. 범위를 넘으면 cfg.Wrap 이 true 면 반대쪽 끝으로 이어 붙이고(Max + Step → Min, Min - Step → Max, 격자 유지), false 면 끝에서 멈춘다.
--     결과가 군 공용 번호면 같은 방향으로 한 칸 더 간다(최대 두 번 반복해도 군 공용이면 = 범위에 그 번호밖에 없는 경우 current 를 그대로 돌려준다). 결과는 항상 isValid 이고 군 공용 번호가 아니다.
-- ■ parse(cfg, text) → number?: 입력 칸의 글자를 번호로. text 가 문자열이고 앞뒤 공백을 제거한 뒤 10진 숫자(0-9)만 1..cfg.MaxDigits 글자일 때만, 그 값이 isValid 면 번호. 아니면 nil(부호·소수점·공백 섞임·빈 글자 거부). 군 공용 번호는 파싱은 되고(번호) 거절은 서버 몫이다.

local RadioFrequency = {}

export type Config = {
	Min: number,
	Max: number,
	Step: number,
	Military: number,
	CivilianStart: number,
	Wrap: boolean,
	MaxDigits: number,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function RadioFrequency.isValid(cfg: Config, value: any): boolean
	if not isFinite(value) then
		return false
	end
	if value ~= math.floor(value) then
		return false
	end
	if value < cfg.Min or value > cfg.Max then
		return false
	end
	return (value - cfg.Min) % cfg.Step == 0
end

function RadioFrequency.isReserved(cfg: Config, value: number): boolean
	return value == cfg.Military
end

-- 격자 칸 수(Min..Max 안의 번호 개수)
local function slotCount(cfg: Config): number
	return math.floor((cfg.Max - cfg.Min) / cfg.Step) + 1
end

-- 번호를 격자 위에서 delta 칸 옮긴다(범위 밖이면 Wrap 에 따라 이어 붙이거나 끝에서 멈춘다)
local function move(cfg: Config, value: number, delta: number): number
	local index = (value - cfg.Min) / cfg.Step + delta
	local count = slotCount(cfg)
	if index < 0 or index > count - 1 then
		if cfg.Wrap then
			index = index % count
		else
			index = math.clamp(index, 0, count - 1)
		end
	end
	return cfg.Min + index * cfg.Step
end

function RadioFrequency.step(cfg: Config, current: number?, delta: number): number
	if not isFinite(delta) or delta == 0 or delta ~= math.floor(delta) then
		error("RadioFrequency.step: delta 는 0 이 아닌 정수여야 한다")
	end
	if current == nil or not RadioFrequency.isValid(cfg, current) then
		return cfg.CivilianStart
	end
	local direction = if delta > 0 then 1 else -1
	local result = move(cfg, current, delta)
	for _ = 1, 2 do
		if result ~= cfg.Military then
			return result
		end
		result = move(cfg, result, direction)
	end
	if result == cfg.Military then
		return current
	end
	return result
end

function RadioFrequency.parse(cfg: Config, text: any): number?
	if type(text) ~= "string" then
		return nil
	end
	local trimmed = string.match(text, "^%s*(.-)%s*$") :: string
	local length = #trimmed
	if length < 1 or length > cfg.MaxDigits then
		return nil
	end
	if string.find(trimmed, "^%d+$") == nil then
		return nil
	end
	local value = tonumber(trimmed)
	if value == nil or not RadioFrequency.isValid(cfg, value) then
		return nil
	end
	return value
end

return RadioFrequency
