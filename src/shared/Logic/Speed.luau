--!strict
-- [순수] 실제 최고 속도(km/h) ↔ 게임 속도(studs/초) 환산(D-383). Roblox 를 쓰지 않는다(require·전역 API 없음). 모든 수치는 Config.Speed(임시값).
-- 사용하는 곳: Logic/ItemDetail(상점 상세의 환산 km/h)·tools/speed/report(종류별 표). Logic/Equipment.extendConfig 는 같은 식을 안에 가지고 있고 시험(tests/unit/speed)이 둘이 같음을 확인한다.
--
-- 규칙: 게임 속도(studs/초) = max(실제 최고 속도(km/h) × Classes[종류].Ratio, 종류 하한)(D-404 하한: 비율 × 대표 km/h × FloorRatio). 하한에 걸리지 않은 기종끼리는 실제 속도의 순서와 비율이 그대로 유지되고(선형), 걸린 기종은 하한 값으로 같아진다.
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

-- 실제 km/h → 게임 studs/초(하한 적용 전의 순수 환산). 값이나 비율이 올바르지 않으면 nil.
function Speed.toGame(cfg: any, class: string?, kmh: any): number?
	local ratio = Speed.ratio(cfg, class)
	if ratio == nil or not isPositive(kmh) then
		return nil
	end
	return kmh * ratio
end

-- D-404 종류별 게임 속도 하한(studs/초) = 비율 × 대표 km/h(= 대표 게임 속도) × FloorRatio. 대표 속도·하한 비율이 올바르지 않으면 nil(하한 없음).
function Speed.floorGame(cfg: any, class: string?): number?
	local ratio = Speed.ratio(cfg, class)
	if ratio == nil or class == nil then
		return nil
	end
	local entry: any = cfg.Classes[class]
	local reference: any = entry.ReferenceKmh
	local floorRatio: any = cfg.FloorRatio
	if not isPositive(reference) or not isPositive(floorRatio) then
		return nil
	end
	return ratio * reference * floorRatio
end

-- 실제 km/h → 게임 studs/초, 하한 적용: max(km/h × 비율, 종류 하한). 값이나 비율이 올바르지 않으면 nil. 장비 확장(Logic/Equipment)이 쓰는 실제 게임 속도다.
function Speed.gameSpeed(cfg: any, class: string?, kmh: any): number?
	local game = Speed.toGame(cfg, class, kmh)
	if game == nil then
		return nil
	end
	local floor = Speed.floorGame(cfg, class)
	if floor ~= nil and floor > game then
		return floor
	end
	return game
end

-- 그 실제 속도가 종류 하한에 걸려 게임 속도가 올라가는가
function Speed.isFloored(cfg: any, class: string?, kmh: any): boolean
	local game = Speed.toGame(cfg, class, kmh)
	local floor = Speed.floorGame(cfg, class)
	return game ~= nil and floor ~= nil and floor > game
end

-- 게임 studs/초 → 환산 km/h(실제 속도가 있는 기종은 실제 속도와 같다). 값이나 비율이 올바르지 않으면 nil.
function Speed.toKmh(cfg: any, class: string?, studsPerSecond: any): number?
	local ratio = Speed.ratio(cfg, class)
	if ratio == nil or not isPositive(studsPerSecond) then
		return nil
	end
	return studsPerSecond / ratio
end

-- 상점 상세가 보이는 km/h. 실제 최고 속도(realKmh)가 있으면 그 기종의 값은 하한과 무관하게 실제 속도 기준이다: 하한에 걸린 기종은 게임 속도(최고 속도 또는 거기에 묶인 값)를
-- 실제 속도 ÷ 하한 적용 게임 속도 배로 되돌려 보인다(최고 속도 = 실제 km/h 그대로). 하한에 걸리지 않았거나 실제 속도가 없으면 toKmh 와 같다.
function Speed.displayKmh(cfg: any, class: string?, studsPerSecond: any, realKmh: any): number?
	if Speed.isFloored(cfg, class, realKmh) then
		local game = Speed.gameSpeed(cfg, class, realKmh)
		if game == nil or not isPositive(studsPerSecond) then
			return nil
		end
		return studsPerSecond * realKmh / game
	end
	return Speed.toKmh(cfg, class, studsPerSecond)
end

-- 장비 확장이 쓰는 속도 배율: 실제 속도가 있으면 하한 적용 게임 속도 ÷ 기본 기체 최고 속도, 없으면 fallback(단계 배율). 두 번째 값 = 출처("Real" | "Tier").
function Speed.multiplier(
	cfg: any,
	id: string,
	group: string?,
	kmh: any,
	baseMaxSpeed: any,
	fallback: number
): (number, string)
	local game = Speed.gameSpeed(cfg, Speed.classOf(cfg, id, group), kmh)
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
