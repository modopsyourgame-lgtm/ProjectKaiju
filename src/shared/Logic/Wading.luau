--!strict
-- [순수] 육지 괴수의 물 건너기 규칙(D-379). Roblox 를 쓰지 않는다(Lune 시험 가능). require 없음: 설정(Config.Monster.Wading)과 값은 인자로 받는다.
--
-- 규칙: 육지형 괴수는 강·수로·호수(항행 물길 포함, 물 격자 클래스 2·3)를 걸어서 건널 수 있다. 물속에서는 이동 속도가 줄어든다(배율은 Config).
--   바다(클래스 1)는 해안에서 SeaShoreBand 안의 얕은 띠까지만 들어갈 수 있고(속도는 줄어든다), 그 너머 깊은 바다에는 들어가지 못한다(서버가 마지막 안전 위치로 되돌린다).
--   발이 수면보다 SurfaceMargin 이상 높으면(다리 위·점프) 물에 든 것이 아니다. 바다형·항공형 규칙과 함선 규칙은 바꾸지 않는다.
-- 상태: Dry(물 밖) / River(강·수로·호수 안) / Shallow(바다 얕은 띠) / Deep(깊은 바다: 금지).

local Wading = {}

export type Config = {
	Enabled: boolean,
	Habitats: { [string]: boolean },
	RiverSpeed: number,
	SeaShallowSpeed: number,
	SeaShoreBand: number,
	SurfaceMargin: number,
}

Wading.State = { Dry = "Dry", River = "River", Shallow = "Shallow", Deep = "Deep" }

-- 물 격자 클래스(Data/MapKinds.WaterClass 와 같은 값. 저장 형식의 일부)
local CLASS_SEA = 1
local CLASS_RIVER_NAVIGABLE = 2
local CLASS_RIVER_NARROW = 3

-- 이 서식지에 규칙이 적용되는가(육지형만)
function Wading.appliesTo(cfg: Config, habitat: string): boolean
	return cfg.Enabled and cfg.Habitats[habitat] == true
end

-- 발 높이 - 수면 높이. rootY = 루트 중심 y, hipHeight = Humanoid.HipHeight, rootHalfHeight = 루트 파트 높이 / 2, waterY = 계획 수면 높이
function Wading.footAboveWater(rootY: number, hipHeight: number, rootHalfHeight: number, waterY: number): number
	return rootY - hipHeight - rootHalfHeight - waterY
end

-- 상태 판정. waterClass = 발 아래 물 격자 클래스(nil = 모름 → Dry), shoreDistance = 바다 칸에서 해안까지 거리(바다 칸이 아니면 무시)
function Wading.classify(cfg: Config, waterClass: number?, shoreDistance: number?, footAboveWater: number): string
	if not cfg.Enabled or waterClass == nil or footAboveWater > cfg.SurfaceMargin then
		return Wading.State.Dry
	end
	if waterClass == CLASS_RIVER_NAVIGABLE or waterClass == CLASS_RIVER_NARROW then
		return Wading.State.River
	end
	if waterClass == CLASS_SEA then
		if shoreDistance ~= nil and shoreDistance <= cfg.SeaShoreBand then
			return Wading.State.Shallow
		end
		return Wading.State.Deep
	end
	return Wading.State.Dry
end

-- 상태별 걷는 속도 배율(물 밖 1)
function Wading.speedFactor(cfg: Config, state: string): number
	if state == Wading.State.River then
		return cfg.RiverSpeed
	elseif state == Wading.State.Shallow then
		return cfg.SeaShallowSpeed
	end
	return 1
end

-- 들어가면 안 되는 상태인가
function Wading.isForbidden(state: string): boolean
	return state == Wading.State.Deep
end

-- 이 칸을 걸어서 지날 수 있는가(경로 검증용: 물 밖·강·바다 얕은 띠). 높이는 보지 않는다.
function Wading.passable(cfg: Config, waterClass: number, shoreDistance: number?): boolean
	return Wading.classify(cfg, waterClass, shoreDistance, 0) ~= Wading.State.Deep
end

return Wading
