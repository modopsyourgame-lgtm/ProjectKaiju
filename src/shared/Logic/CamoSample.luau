--!strict
-- [순수] 위장막 지면 샘플링 규칙(10b단계 bm-logic): 지면 Raycast 결과 → 위장막 색·재질, 색 섞기·양자화, Attribute 갱신 결정, 샘플링 대상 고르기, 클라이언트 색 보간. 계약: docs/stages/stage-10b.md §3.5, 결정 D-275.
-- 사양: "위장막(길리슈트처럼 주변과 동화되어 보이게 하는 시각 효과만 있다. 차량 아래 지형·바닥 재질을 주기적으로 샘플링해 위장막 색과 재질을 맞춘다. 다른 게임 효과는 없다.)"
-- 서버 ModService 가 Config.Mod.Camo 주기로 차량 아래 지면을 Raycast 해 이 모듈로 (색, 재질)을 정하고 차량 Model Attribute(CamoColor·CamoMaterial)로만 알린다. 클라이언트가 로컬에서 차체 파트를 칠한다(서버 파트·게임 효과 변경 없음).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 색은 { r, g, b }(0~255 정수 또는 소수 — 결과는 항상 정수), 위치는 { x, y, z }. cfg = Config.Mod.Camo. 설정 오류(비유한·재질 표 누락)는 error, 외부 값(Raycast 결과)이 이상하면 nil.
--
-- ■ Hit = { Material: string(Enum.Material 항목 이름), Color: Color?(부딪힌 파트의 BasePart.Color), IsTerrain: boolean, TerrainColor: Color?(Terrain:GetMaterialColor 결과 — 연결부가 조회해서 넘긴다) }? (nil = 지면에 안 맞음/물).
-- ■ Sample = { Color: Color, Material: string }.
-- ■ sample(cfg, hit) → Sample?: hit 이 nil 이거나 Material 이 문자열이 아니면 nil(마지막 값 유지). 재질 = hit.Material 이 cfg.Materials 의 키이면 그대로, 아니면 cfg.FallbackMaterial. 색 = IsTerrain 이면 TerrainColor(있으면) 아니면 cfg.Materials[재질]·없으면 cfg.DefaultColor,
--     IsTerrain 이 아니면 hit.Color(있으면) 아니면 cfg.Materials[재질]·cfg.DefaultColor. 색 성분은 0~255 로 잘라 반올림.
-- ■ quantize(color, step) → Color: 각 성분을 step(> 0)의 배수로 반올림(0.5 는 위로)하고 0~255 로 자른다. step 이 유한한 양수가 아니면 error(설정 오류).
-- ■ distance(a, b) → number: 두 색의 RGB 유클리드 거리.
-- ■ blend(last, target, ratio) → Color: last 가 nil 이면 target. 아니면 각 성분 last + (target - last) × ratio(ratio 는 0~1 로 자른다), 결과 정수로 반올림.
-- ■ decide(cfg, last, sample) → (write: boolean, next: Sample): last = 마지막으로 Attribute 에 쓴 Sample?. 새 색 = quantize(blend(last 색, sample 색, cfg.BlendRatio), cfg.ColorStep). last == nil 이면 항상 write = true.
--     아니면 write = (재질이 다르다) 또는 (distance(새 색, last 색) >= cfg.ChangeEpsilon). write 가 false 면 next = last(복제를 억제한다 — 같은 값을 다시 쓰지 않는다).
-- ■ due(cfg, state, now, position) → boolean: state = { LastAt: number?, LastPos: Vec3? }. LastAt == nil 이면 true. now - LastAt < cfg.SampleInterval 이면 false(시계 되감김 now < LastAt 이면 true). 아니면 true 인 경우: LastPos == nil, 또는 수평 이동 >= cfg.MinMoveDistance, 또는 now - LastAt >= cfg.ForceInterval.
-- ■ pickDue(cfg, entries, now) → { string }: entries = { { Key: string, LastAt: number?, LastPos: Vec3?, Position: Vec3 } }. due 가 true 인 것을 오래 안 본 순(LastAt nil 이 가장 먼저, 작은 LastAt 먼저, 같으면 Key 사전순)으로 최대 cfg.MaxPerTick 개의 Key. 입력 표는 바꾸지 않는다.
-- ■ lerpColor(a, b, alpha) → Color: alpha(0~1 로 자름) 만큼 a 에서 b 로 보간(클라이언트가 칠한 색을 Attribute 의 새 색으로 부드럽게 옮길 때 — 정수로 반올림하지 않고 소수 그대로 돌려준다).
-- ■ paintable(partName, partClass, skipNames) → boolean: 클라이언트가 칠할 차체 파트인가. partClass 가 문자열이고 "Part"·"MeshPart"·"WedgePart"·"TrussPart"·"UnionOperation" 중 하나이고(좌석 "Seat"·"VehicleSeat"·Attachment·GUI 등은 false) partName 이 문자열이고 skipNames[partName] ~= true 일 때만 true.
--     skipNames = 칠하지 않을 파트 이름 표(예: 거치대·이름표 파트). 이름표(BillboardGui)·거치 무기 투사체 표시는 파트가 아니므로 대상이 아니다.

local CamoSample = {}

export type Color = { r: number, g: number, b: number }
export type Vec3 = { x: number, y: number, z: number }
export type Hit = { Material: string, Color: Color?, IsTerrain: boolean, TerrainColor: Color? }
export type Sample = { Color: Color, Material: string }
export type DueState = { LastAt: number?, LastPos: Vec3? }
export type DueEntry = { Key: string, LastAt: number?, LastPos: Vec3?, Position: Vec3 }

-- 칠할 수 있는 차체 파트 클래스(좌석·Attachment·GUI 등은 아니다)
local PAINTABLE_CLASSES: { [string]: boolean } = {
	Part = true,
	MeshPart = true,
	WedgePart = true,
	TrussPart = true,
	UnionOperation = true,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function round(value: number): number
	return math.floor(value + 0.5)
end

local function clampChannel(value: number): number
	return math.clamp(value, 0, 255)
end

-- { r, g, b } 또는 Config 식 { R, G, B 순서 배열 } 을 새 Color 로(유한하지 않으면 nil). 값은 자르지 않는다
local function colorFrom(value: any): Color?
	if type(value) ~= "table" then
		return nil
	end
	local r, g, b = value.r, value.g, value.b
	if r == nil and g == nil and b == nil then
		r, g, b = value[1], value[2], value[3]
	end
	if not isFinite(r) or not isFinite(g) or not isFinite(b) then
		return nil
	end
	return { r = r, g = g, b = b }
end

local function clampedRounded(color: Color): Color
	return { r = round(clampChannel(color.r)), g = round(clampChannel(color.g)), b = round(clampChannel(color.b)) }
end

local function ratioOf(value: number): number
	if not isFinite(value) then
		return 1
	end
	return math.clamp(value, 0, 1)
end

local function horizontal(a: Vec3, b: Vec3): number
	local dx, dz = a.x - b.x, a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

local function numberOf(cfg: any, key: string): number
	local value = if type(cfg) == "table" then cfg[key] else nil
	if not isFinite(value) then
		error("CamoSample: cfg." .. key .. " 는 유한한 수여야 한다", 3)
	end
	return value
end

function CamoSample.sample(cfg: any, hit: Hit?): Sample?
	if type(hit) ~= "table" or type(hit.Material) ~= "string" then
		return nil
	end
	local materials = if type(cfg) == "table" then cfg.Materials else nil
	if type(materials) ~= "table" or type(cfg.FallbackMaterial) ~= "string" then
		error("CamoSample: cfg.Materials·FallbackMaterial 이 없다(설정 오류)", 2)
	end
	local defaultColor = colorFrom(cfg.DefaultColor)
	if defaultColor == nil then
		error("CamoSample: cfg.DefaultColor 가 올바르지 않다(설정 오류)", 2)
	end
	local material = if materials[hit.Material] ~= nil then hit.Material else cfg.FallbackMaterial
	local color: Color? = if hit.IsTerrain == true then colorFrom(hit.TerrainColor) else colorFrom(hit.Color)
	if color == nil then
		color = colorFrom(materials[material]) or defaultColor
	end
	return { Color = clampedRounded(color :: Color), Material = material }
end

function CamoSample.quantize(color: Color, step: number): Color
	if not isFinite(step) or step <= 0 then
		error("CamoSample: step 은 유한한 양수여야 한다", 2)
	end
	local function snap(channel: number): number
		return clampChannel(round(channel / step) * step)
	end
	return { r = snap(color.r), g = snap(color.g), b = snap(color.b) }
end

function CamoSample.distance(a: Color, b: Color): number
	local dr, dg, db = a.r - b.r, a.g - b.g, a.b - b.b
	return math.sqrt(dr * dr + dg * dg + db * db)
end

function CamoSample.blend(last: Color?, target: Color, ratio: number): Color
	if last == nil then
		return { r = target.r, g = target.g, b = target.b }
	end
	local weight = ratioOf(ratio)
	return {
		r = round(last.r + (target.r - last.r) * weight),
		g = round(last.g + (target.g - last.g) * weight),
		b = round(last.b + (target.b - last.b) * weight),
	}
end

function CamoSample.decide(cfg: any, last: Sample?, sample: Sample): (boolean, Sample)
	local blendRatio = numberOf(cfg, "BlendRatio")
	local step = numberOf(cfg, "ColorStep")
	local epsilon = numberOf(cfg, "ChangeEpsilon")
	local color =
		CamoSample.quantize(CamoSample.blend(if last ~= nil then last.Color else nil, sample.Color, blendRatio), step)
	if last == nil then
		return true, { Color = color, Material = sample.Material }
	end
	if last.Material ~= sample.Material or CamoSample.distance(color, last.Color) >= epsilon then
		return true, { Color = color, Material = sample.Material }
	end
	return false, last
end

function CamoSample.due(cfg: any, state: DueState, now: number, position: Vec3): boolean
	local lastAt = state.LastAt
	if lastAt == nil or now < lastAt then
		return true
	end
	local elapsed = now - lastAt
	if elapsed < numberOf(cfg, "SampleInterval") then
		return false
	end
	if state.LastPos == nil then
		return true
	end
	return horizontal(position, state.LastPos) >= numberOf(cfg, "MinMoveDistance")
		or elapsed >= numberOf(cfg, "ForceInterval")
end

function CamoSample.pickDue(cfg: any, entries: { DueEntry }, now: number): { string }
	local limit = math.max(0, math.floor(numberOf(cfg, "MaxPerTick")))
	local dueEntries: { DueEntry } = {}
	for _, entry in entries do
		if CamoSample.due(cfg, { LastAt = entry.LastAt, LastPos = entry.LastPos }, now, entry.Position) then
			table.insert(dueEntries, entry)
		end
	end
	table.sort(dueEntries, function(a, b)
		if a.LastAt ~= b.LastAt then
			if a.LastAt == nil then
				return true
			elseif b.LastAt == nil then
				return false
			end
			return a.LastAt < b.LastAt
		end
		return a.Key < b.Key
	end)
	local keys: { string } = {}
	for index = 1, math.min(limit, #dueEntries) do
		table.insert(keys, dueEntries[index].Key)
	end
	return keys
end

function CamoSample.lerpColor(a: Color, b: Color, alpha: number): Color
	local weight = ratioOf(alpha)
	return {
		r = a.r + (b.r - a.r) * weight,
		g = a.g + (b.g - a.g) * weight,
		b = a.b + (b.b - a.b) * weight,
	}
end

function CamoSample.paintable(partName: any, partClass: any, skipNames: { [string]: boolean }): boolean
	if type(partClass) ~= "string" or PAINTABLE_CLASSES[partClass] ~= true then
		return false
	end
	if type(partName) ~= "string" then
		return false
	end
	return type(skipNames) ~= "table" or skipNames[partName] ~= true
end

return CamoSample
