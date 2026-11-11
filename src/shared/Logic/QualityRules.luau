--!strict
-- [순수] 품질 프리셋 규칙(12-다). 계약: docs/stages/stage-12-13.md §3.4. 구현: quality-client 패키지.
-- cfg = Config.Platform.Quality ({ Order, Default, Presets, MinEffectCap }). Roblox 를 모르고 require 도 없다.
-- 프리셋은 클라이언트 로컬 렌더 설정이다(서버·저장 없음). 이 모듈은 "어떤 레벨이 유효한가·기본은 무엇인가·바뀐 키는 무엇인가·상한 배율은 얼마인가"만 계산한다.

local QualityRules = {}

export type Preset = {
	ShadowsEnabled: boolean,
	TerrainDecoration: boolean,
	FogEnd: number, -- studs, 0 = 원래 값 유지
	DebrisScale: number,
	EffectCapScale: number,
}

-- 프리셋 키와 타입(검사·복사에 쓰는 고정 목록: 타입 정의와 같은 다섯 개)
local BOOLEAN_KEYS = { "ShadowsEnabled", "TerrainDecoration" }
local NON_NEGATIVE_KEYS = { "FogEnd" }
local POSITIVE_KEYS = { "DebrisScale", "EffectCapScale" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 설정 오류 검사: Order 의 모든 레벨이 Presets 에 있고 모든 프리셋이 Preset 의 다섯 키를 올바른 타입으로 갖는다(DebrisScale·EffectCapScale 은 0 초과 유한수, FogEnd 는 0 이상). 문제 문구 목록(빈 배열 = 통과).
function QualityRules.validate(cfg: any): { string }
	local problems: { string } = {}
	if type(cfg) ~= "table" then
		table.insert(problems, "품질 설정 표가 없다")
		return problems
	end
	local order: any = cfg.Order
	local presets: any = cfg.Presets
	local default: any = cfg.Default
	if type(order) ~= "table" or #order == 0 then
		table.insert(problems, "Order 는 비어 있지 않은 목록이어야 한다")
		order = {}
	end
	if type(presets) ~= "table" then
		table.insert(problems, "Presets 표가 없다")
		presets = {}
	end
	if not isFinite(cfg.MinEffectCap) or cfg.MinEffectCap < 0 then
		table.insert(problems, "MinEffectCap 은 0 이상의 유한수여야 한다")
	end
	local seen: { [string]: boolean } = {}
	for _, level in order do
		if type(level) ~= "string" then
			table.insert(problems, "Order 의 항목은 문자열이어야 한다")
		else
			if seen[level] then
				table.insert(problems, "Order 에 같은 레벨이 두 번 있다: " .. level)
			end
			seen[level] = true
			local preset: any = presets[level]
			if type(preset) ~= "table" then
				table.insert(problems, "Presets 에 레벨이 없다: " .. level)
			else
				for _, key in BOOLEAN_KEYS do
					if type(preset[key]) ~= "boolean" then
						table.insert(problems, string.format("%s.%s 는 불리언이어야 한다", level, key))
					end
				end
				for _, key in NON_NEGATIVE_KEYS do
					if not isFinite(preset[key]) or preset[key] < 0 then
						table.insert(
							problems,
							string.format("%s.%s 는 0 이상의 유한수여야 한다", level, key)
						)
					end
				end
				for _, key in POSITIVE_KEYS do
					if not isFinite(preset[key]) or preset[key] <= 0 then
						table.insert(
							problems,
							string.format("%s.%s 는 0 보다 큰 유한수여야 한다", level, key)
						)
					end
				end
			end
		end
	end
	for _, platform in { "Mobile", "Pc" } do
		local level: any = if type(default) == "table" then default[platform] else nil
		if type(level) ~= "string" or not seen[level] then
			table.insert(problems, "Default." .. platform .. " 은 Order 에 있는 레벨이어야 한다")
		end
	end
	return problems
end

-- 모바일이면 cfg.Default.Mobile, 아니면 cfg.Default.Pc.
function QualityRules.defaultLevel(cfg: any, isMobile: boolean): string
	return if isMobile then cfg.Default.Mobile else cfg.Default.Pc
end

function QualityRules.isValidLevel(cfg: any, level: any): boolean
	if type(level) ~= "string" or type(cfg) ~= "table" or type(cfg.Presets) ~= "table" then
		return false
	end
	if type(cfg.Presets[level]) ~= "table" then
		return false
	end
	for _, name in cfg.Order do
		if name == level then
			return true
		end
	end
	return false
end

-- 레벨의 프리셋 복사본. 모르는 레벨이면 nil.
function QualityRules.resolve(cfg: any, level: string): Preset?
	if not QualityRules.isValidLevel(cfg, level) then
		return nil
	end
	return table.clone(cfg.Presets[level]) :: Preset
end

-- cfg.Order 복사본.
function QualityRules.levels(cfg: any): { string }
	return table.clone(cfg.Order)
end

-- 이전 프리셋(nil = 처음 적용)과 새 프리셋에서 값이 다른 키 → 새 값. 처음이면 모든 키.
function QualityRules.changedKeys(previous: Preset?, next: Preset): { [string]: any }
	local changed: { [string]: any } = {}
	local previousAny: any = previous
	for key, value in next :: any do
		if previousAny == nil or previousAny[key] ~= value then
			changed[key] = value
		end
	end
	return changed
end

-- 이펙트 상한에 배율을 곱한다: max(cfg.MinEffectCap, floor(base × scale)). base·scale 이 유한수가 아니거나 base < 1 이면 base 그대로(음수·NaN 은 1).
function QualityRules.scaledCap(cfg: any, base: number, scale: number): number
	if type(base) ~= "number" or base ~= base or base < 0 then
		return 1 -- NaN·음수·숫자 아님
	end
	if not isFinite(base) or not isFinite(scale) or base < 1 then
		return base
	end
	return math.max(cfg.MinEffectCap, math.floor(base * scale))
end

return QualityRules
