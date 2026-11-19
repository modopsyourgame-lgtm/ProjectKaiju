--!strict
-- [순수] 괴수 스킬 이펙트 계획(D-385). Roblox 를 쓰지 않는다(Lune 시험 가능). require 없음: 설정은 인자로 받는다.
-- 스킬 하나가 발동될 때 어떤 입자·고리·충격파·가시 효과를 언제 어디에 어떤 색으로 낼지 "계획 표"를 만든다. 실제 파트·입자는 client/Controllers/KaijuSkillFxController 가 만든다.
-- 게임 효과(피해·범위·지속·쿨다운)는 바꾸지 않는다: 화면 크기·시간은 서버가 쓰는 같은 설정(Config.KaijuAbilities[스킬])에서 읽어 맞출 뿐이다. 색은 괴수 외형 색조(tint)를 따른다.
--
-- 효과 한 줄(Config.KaijuSkillFx.Skills[스킬].Effects[i])의 필드
--   Kind     "Ring"(바닥에서 퍼지는 고리) | "Pulse"(몸에서 퍼지는 구 껍질) | "Burst"(입자 한 번 터짐) | "Stream"(일정 시간 계속 나오는 입자) | "Shards"(원뿔 안으로 날아가는 가시)
--   Preset   입자 종류(Config.KaijuSkillFx.Presets 의 키): Dust Ember Spark Water Wisp Sparkle Streak
--   Mode     색 방식(Tint·Ember·Water·Electric·Wisp): 외형 색조를 얼마나 섞을지는 Config.KaijuSkillFx.Colors
--   At       위치: "Ground"(몸 아래 바닥) | "Body"(몸 중심) | "Head"(머리 쪽 앞)
--   Delay / DelayKey   시작 시각(초). DelayKey 가 있으면 그 스킬 설정 값(예: Duration)을 더한다
--   Size = { Key = "Radius", Scale = 1 } 또는 { Value = 6 }: 고리·구의 끝 반지름(스킬 설정 값 x Scale 또는 고정값)
--   Seconds / SecondsKey   길이(초). Stream 은 SecondsKey = "Duration" 처럼 스킬 지속시간을 따른다
--   Count / CountKey, Rate   Burst 개수 · Stream 초당 개수 · Shards 개수(CountKey = "Shots")
--   Repeat = { EveryKey = "Interval", StopKey = "Duration" }   반복(고리 맥박 등). 반복 횟수는 MaxRepeats 로 자른다
--   Reach    티어 2 변이체는 거리·범위·지속 값에 Config.KaijuAbilities.Tier2Reach 를 곱한다(Radius·Range·Duration·Interval 은 곱하지 않는 Interval 제외)

local KaijuSkillFx = {}

export type Color = { number }

export type Effect = {
	Kind: string,
	Preset: string?,
	Color: Color,
	At: string,
	Start: number, -- 스킬 발동 후 시작 시각(초)
	Seconds: number, -- 길이(초)
	EndRadius: number, -- Ring·Pulse
	Count: number, -- Burst·Shards
	Rate: number, -- Stream 초당 개수
	Cone: number, -- Shards 원뿔 반각이 아닌 전체 각(도)
	Range: number, -- Shards 날아가는 거리
}

export type Plan = { Skill: string, Effects: { Effect }, TotalSeconds: number }

-- RGB(0~255) 한 색을 0~1 HSV 로
local function toHsv(c: Color): (number, number, number)
	local r, g, b = c[1] / 255, c[2] / 255, c[3] / 255
	local high, low = math.max(r, g, b), math.min(r, g, b)
	local delta = high - low
	local h = 0
	if delta > 0 then
		if high == r then
			h = ((g - b) / delta) % 6
		elseif high == g then
			h = (b - r) / delta + 2
		else
			h = (r - g) / delta + 4
		end
		h /= 6
	end
	return h, if high == 0 then 0 else delta / high, high
end

local function fromHsv(h: number, s: number, v: number): Color
	local c = v * s
	local x = c * (1 - math.abs((h * 6) % 2 - 1))
	local m = v - c
	local sector = math.floor((h % 1) * 6)
	local r, g, b = 0, 0, 0
	if sector == 0 then
		r, g, b = c, x, 0
	elseif sector == 1 then
		r, g, b = x, c, 0
	elseif sector == 2 then
		r, g, b = 0, c, x
	elseif sector == 3 then
		r, g, b = 0, x, c
	elseif sector == 4 then
		r, g, b = x, 0, c
	else
		r, g, b = c, 0, x
	end
	return { math.floor((r + m) * 255 + 0.5), math.floor((g + m) * 255 + 0.5), math.floor((b + m) * 255 + 0.5) }
end

local function mix(a: Color, b: Color, t: number): Color
	return {
		math.floor(a[1] + (b[1] - a[1]) * t + 0.5),
		math.floor(a[2] + (b[2] - a[2]) * t + 0.5),
		math.floor(a[3] + (b[3] - a[3]) * t + 0.5),
	}
end

-- 외형 색들(가중치 = 면적 등) → 이펙트용 색조: 가중 평균을 내고 채도·밝기를 최소값 이상으로 올려 어두운 괴수도 이펙트가 보이게 한다.
-- samples = { { r, g, b, weight? } … }. 비어 있으면 중립 회색 대신 fallback.
function KaijuSkillFx.tint(samples: { { number } }, cfg: any): Color
	local r, g, b, total = 0, 0, 0, 0
	for _, sample in samples do
		local weight = sample[4] or 1
		if weight > 0 then
			r += sample[1] * weight
			g += sample[2] * weight
			b += sample[3] * weight
			total += weight
		end
	end
	if total <= 0 then
		return table.clone(cfg.Tint.Fallback)
	end
	local h, s, v = toHsv({ r / total, g / total, b / total })
	return fromHsv(h, math.max(s, cfg.Tint.MinSaturation), math.max(v, cfg.Tint.MinValue))
end

-- 색 방식 → RGB. Tint 는 색조 그대로, 나머지는 고정 색(Config.KaijuSkillFx.Colors[방식].Color)에 색조를 Mix 비율만큼 섞는다.
function KaijuSkillFx.colorFor(mode: string, tint: Color, cfg: any): Color
	local spec = cfg.Colors[mode]
	if mode == "Tint" or spec == nil then
		return table.clone(tint)
	end
	return mix(spec.Color, tint, spec.Mix)
end

local function resolve(_effect: any, key: string?, value: number?, abilityCfg: any, reach: number): number?
	if key ~= nil then
		local base = abilityCfg[key]
		if type(base) ~= "number" then
			return nil
		end
		-- Interval(맥박 간격)·Shots·ConeDegrees 는 티어 배율을 받지 않는다
		if key == "Radius" or key == "Range" or key == "Duration" then
			return base * reach
		end
		return base
	end
	return value
end

-- 스킬 하나의 계획 표. skill = 스킬 이름(Config.KaijuSkillFx.Skills 의 키, 예: Charge · Submerge),
-- abilityCfg = 그 스킬의 서버 설정(Config.KaijuAbilities[이름], 없으면 { }), reach = 티어 배율(1 또는 Tier2Reach), tint = 외형 색조.
-- 알 수 없는 스킬이면 nil.
function KaijuSkillFx.plan(cfg: any, skill: string, abilityCfg: any, reach: number, tint: Color): Plan?
	local definition = cfg.Skills[skill]
	if definition == nil then
		return nil
	end
	local effects: { Effect } = {}
	local total = 0
	for _, source in definition.Effects do
		local delayBase = source.Delay or 0
		if source.DelayKey ~= nil then
			delayBase += resolve(source, source.DelayKey, nil, abilityCfg, reach) or 0
		end
		local seconds = resolve(source, source.SecondsKey, source.Seconds or 0.5, abilityCfg, reach) or 0.5
		local radius = 0
		if source.Size ~= nil then
			local value = resolve(source, source.Size.Key, source.Size.Value, abilityCfg, reach)
			radius = (value or 0) * (source.Size.Scale or 1)
		end
		local count = resolve(source, source.CountKey, source.Count or 0, abilityCfg, reach) or 0
		local cone = resolve(source, source.ConeKey, source.Cone or 0, abilityCfg, reach) or 0
		local range = resolve(source, source.RangeKey, source.Range or 0, abilityCfg, reach) or 0
		local color = KaijuSkillFx.colorFor(source.Mode or "Tint", tint, cfg)
		local starts = { delayBase }
		if source.Repeat ~= nil then
			local every = resolve(source, source.Repeat.EveryKey, source.Repeat.Every, abilityCfg, reach) or 0
			local untilTime = resolve(source, source.Repeat.StopKey, source.Repeat.Stop, abilityCfg, reach) or 0
			if every > 0 then
				local at = delayBase + every
				while at < delayBase + untilTime and #starts < cfg.MaxRepeats do
					table.insert(starts, at)
					at += every
				end
			end
		end
		for _, start in starts do
			table.insert(effects, {
				Kind = source.Kind,
				Preset = source.Preset,
				Color = color,
				At = source.At or "Body",
				Start = start,
				Seconds = seconds,
				EndRadius = radius,
				Count = count,
				Rate = source.Rate or 0,
				Cone = cone,
				Range = range,
			})
			total = math.max(total, start + seconds)
		end
	end
	table.sort(effects, function(a: Effect, b: Effect): boolean
		if a.Start ~= b.Start then
			return a.Start < b.Start
		end
		return a.Kind < b.Kind
	end)
	return { Skill = skill, Effects = effects, TotalSeconds = total }
end

-- 동시에 살아 있는 스킬 이펙트 묶음 수(active)가 상한(cap, 품질 배율 적용 후)을 넘으면 새로 만들지 않는다.
function KaijuSkillFx.canSpawn(active: number, cap: number, distance: number, maxDistance: number): boolean
	return active < math.max(1, cap) and distance <= maxDistance
end

return KaijuSkillFx
