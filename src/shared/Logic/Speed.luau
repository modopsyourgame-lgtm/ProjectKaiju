--!strict
-- [순수] 실제 최고 속도(km/h) ↔ 게임 속도(studs/초) 환산(D-383). Roblox 를 쓰지 않는다(require·전역 API 없음). 모든 수치는 Config.Speed(임시값).
-- 사용하는 곳: Logic/ItemDetail(상점 상세의 환산 km/h)·tools/speed/report(종류별 표). Logic/Equipment.extendConfig 는 같은 식을 안에 가지고 있고 시험(tests/unit/speed)이 둘이 같음을 확인한다.
--
-- 규칙: 게임 속도(studs/초) = 실제 최고 속도(km/h) × Classes[종류].Ratio. 그래서 같은 종류 안에서는 실제 속도의 순서와 비율이 그대로 유지된다(선형).
-- 종류(제트기·프로펠러기·헬기·궤도 차량·바퀴 차량·함선): classOf(cfg, id, group) = ClassOverrides[id] → BaseClass[id] → GroupClass[group]. 소총·알 수 없는 묶음은 nil(속도 없음).
-- 실제 속도가 없는 기종의 게임 속도는 그대로 두고(기본 기체 × 단계 배율), 환산 km/h = 게임 속도 ÷ Ratio 로 보인다. 괴수는 MonsterClass(궤도 차량) 비율로 되돌린다.

local Speed = {}

local function isPositive(value: any): boolean
	return type(value) == "number" and value == value and value > 0 and value ~= math.huge
end

-- 종류 이름. 알 수 없으면 nil.
function Speed.classOf(cfg: any, id: string, group: string?): string?
	if type(cfg) ~= "table" then
		return nil
	end
	local overrides: any = cfg.ClassOverrides
	local base: any = cfg.BaseClass
	local groups: any = cfg.GroupClass
	local found: any = if type(overrides) == "table" then overrides[id] else nil
	if found == nil and type(base) == "table" then
		found = base[id]
	end
	if found == nil and group ~= nil and type(groups) == "table" then
		found = groups[group]
	end
	if type(found) == "string" and type(cfg.Classes) == "table" and type(cfg.Classes[found]) == "table" then
		return found
	end
	return nil
end

-- 종류의 비율(studs/초 ÷ km/h). 종류가 없거나 비율이 0 이하면 nil.
function Speed.ratio(cfg: any, class: string?): number?
	if class == nil or type(cfg) ~= "table" or type(cfg.Classes) ~= "table" then
		return nil
	end
	local entry: any = cfg.Classes[class]
	local ratio: any = if type(entry) == "table" then entry.Ratio else nil
	return if isPositive(ratio) then ratio else nil
end

-- 실제 최고 속도 칸(SpeedKmh)이 올바른 값인가(0 보다 큰 유한한 수)
function Speed.validKmh(value: any): boolean
	return isPositive(value)
end

-- 실제 km/h → 게임 studs/초. 값이나 비율이 올바르지 않으면 nil.
function Speed.toGame(cfg: any, class: string?, kmh: any): number?
	local ratio = Speed.ratio(cfg, class)
	if ratio == nil or not isPositive(kmh) then
		return nil
	end
	return kmh * ratio
end

-- 게임 studs/초 → 환산 km/h(실제 속도가 있는 기종은 실제 속도와 같다). 값이나 비율이 올바르지 않으면 nil.
function Speed.toKmh(cfg: any, class: string?, studsPerSecond: any): number?
	local ratio = Speed.ratio(cfg, class)
	if ratio == nil or not isPositive(studsPerSecond) then
		return nil
	end
	return studsPerSecond / ratio
end

-- 장비 확장이 쓰는 속도 배율: 실제 속도가 있으면 (실제 km/h × 비율) ÷ 기본 기체 최고 속도, 없으면 fallback(단계 배율). 두 번째 값 = 출처("Real" | "Tier").
function Speed.multiplier(
	cfg: any,
	id: string,
	group: string?,
	kmh: any,
	baseMaxSpeed: any,
	fallback: number
): (number, string)
	local game = Speed.toGame(cfg, Speed.classOf(cfg, id, group), kmh)
	if game ~= nil and isPositive(baseMaxSpeed) then
		return game / baseMaxSpeed, "Real"
	end
	return fallback, "Tier"
end

-- 맵 한 변을 그 속도로 가로지르는 시간(초). 속도가 올바르지 않으면 nil.
function Speed.crossingSeconds(mapSize: any, studsPerSecond: any): number?
	if not isPositive(mapSize) or not isPositive(studsPerSecond) then
		return nil
	end
	return mapSize / studsPerSecond
end

return Speed
