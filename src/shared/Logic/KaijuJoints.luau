--!strict
-- [순수] 괴수 관절 보정 기록(D-384). Roblox 를 쓰지 않는다(Lune 시험 가능). require 없음: 이름 검사·JSON 해석은 인자로 받는다.
--
-- F8 DevTools "관절 보정"이 Output 에 남기는 한 줄:  [JOINT] <괴수 에셋 ID> { "Joints": { "<조각 이름>": [fx, fy, fz] }, "Cuts": [ { "Zone": "<구역 이름>", "T": [a, b], "H": [a, b], "S": [a, b] } ] }
--   Joints : 조각 이름(Leg_L1 처럼 Logic/KaijuRig 규칙) → 관절 위치. 조각 중심에서 조각 크기의 몇 배인가(각 성분 -0.5 ~ 0.5, 모서리가 ±0.5)라서 크기가 바뀌어도 그대로 맞는다.
--   Cuts   : Config.KaijuTemplates 의 구역(Name 이 같은 것)의 T/H/S 범위를 이 값으로 바꾼다(절단 비율). Blender 절단을 다시 돌려야 모양에 반영된다.
-- 반영은 tools/equipment/collectJoints --apply 가 Data/KaijuJoints 에 쓴다(요청 "관절 반영해").

local KaijuJoints = {}

export type Cut = { Zone: string, T: { number }?, H: { number }?, S: { number }? }
export type Record = {
	Model: string,
	Joints: { [string]: { number } },
	Cuts: { Cut },
}

local MAX_FRACTION = 0.5

local function isFraction(value: any): boolean
	return type(value) == "number" and value == value and value >= -MAX_FRACTION and value <= MAX_FRACTION
end

local function isRange(value: any): boolean
	return type(value) == "table"
		and #value == 2
		and type(value[1]) == "number"
		and type(value[2]) == "number"
		and value[1] >= 0
		and value[2] <= 1
		and value[1] < value[2]
end

-- 한 줄을 해석한다. 형식·모델·조각 이름·범위가 어긋나면 nil.
-- models = 괴수 에셋 ID 집합, validName(조각 이름) → boolean, decode(JSON 문자열) → 값
function KaijuJoints.parse(
	line: string,
	models: { [string]: boolean },
	decode: (string) -> any,
	validName: (string) -> boolean
): Record?
	local id, payload = line:match("^.*%[JOINT%] ([%w_]+) (%b{})%s*$")
	if id == nil or not models[id] then
		return nil
	end
	local ok, raw = pcall(decode, payload)
	if not ok or type(raw) ~= "table" then
		return nil
	end
	local joints: { [string]: { number } } = {}
	if raw.Joints ~= nil then
		if type(raw.Joints) ~= "table" then
			return nil
		end
		for name, point in raw.Joints do
			if
				type(name) ~= "string"
				or not validName(name)
				or type(point) ~= "table"
				or #point ~= 3
				or not isFraction(point[1])
				or not isFraction(point[2])
				or not isFraction(point[3])
			then
				return nil
			end
			joints[name] = { point[1], point[2], point[3] }
		end
	end
	local cuts: { Cut } = {}
	if raw.Cuts ~= nil then
		if type(raw.Cuts) ~= "table" then
			return nil
		end
		for _, cut in raw.Cuts do
			if type(cut) ~= "table" or type(cut.Zone) ~= "string" then
				return nil
			end
			for _, axis in { "T", "H", "S" } do
				if cut[axis] ~= nil and not isRange(cut[axis]) then
					return nil
				end
			end
			if cut.T == nil and cut.H == nil and cut.S == nil then
				return nil
			end
			table.insert(cuts, { Zone = cut.Zone, T = cut.T, H = cut.H, S = cut.S })
		end
	end
	if next(joints) == nil and #cuts == 0 then
		return nil
	end
	return { Model = id, Joints = joints, Cuts = cuts }
end

-- 조각 크기와 관절 비율 → 조각 중심 기준 지역 좌표(studs)
function KaijuJoints.localOffset(size: { number }, fraction: { number }): { number }
	return { size[1] * fraction[1], size[2] * fraction[2], size[3] * fraction[3] }
end

-- 조각 지역 좌표(중심 기준 studs) → 비율(-0.5 ~ 0.5 로 잘라 돌려준다)
function KaijuJoints.fractionOf(size: { number }, offset: { number }): { number }
	local result = {}
	for axis = 1, 3 do
		local extent = math.max(size[axis], 1e-6)
		result[axis] = math.clamp(offset[axis] / extent, -MAX_FRACTION, MAX_FRACTION)
	end
	return result
end

-- 기존 데이터(모델 → { 조각 → 비율 })에 기록을 합친다. 같은 조각은 새 값이 이긴다. 원본은 바꾸지 않는다.
function KaijuJoints.merge(
	data: { [string]: { [string]: { number } } },
	record: Record
): { [string]: { [string]: { number } } }
	local result: { [string]: { [string]: { number } } } = {}
	for model, joints in data do
		result[model] = table.clone(joints)
	end
	if next(record.Joints) ~= nil then
		local target = result[record.Model] or {}
		for name, fraction in record.Joints do
			target[name] = fraction
		end
		result[record.Model] = target
	end
	return result
end

local function number(value: number): string
	local text = string.format("%.4f", value)
	text = text:gsub("0+$", ""):gsub("%.$", "")
	if text == "-0" or text == "" then
		return "0"
	end
	return text
end

-- Data/KaijuJoints.luau 파일 내용(고정 순서)
function KaijuJoints.render(data: { [string]: { [string]: { number } } }): string
	local models = {}
	for model in data do
		table.insert(models, model)
	end
	table.sort(models)
	local lines = {
		"--!strict",
		'-- [Data: KaijuJoints] 괴수 관절 위치 보정(D-384). F8 DevTools "관절 보정"의 [JOINT] 로그를 tools/equipment/collectJoints --apply 가 쓴다. 직접 고치지 않는다.',
		"-- 괴수 에셋 ID → 조각 이름 → { fx, fy, fz }: 조각 중심에서 조각 크기의 몇 배인가(-0.5 ~ 0.5). 없는 조각은 MonsterBody 가 이웃 조각 쪽 가장자리 근처에 자동으로 정한다.",
		"return {",
	}
	for _, model in models do
		table.insert(lines, "\t" .. model .. " = {")
		local names = {}
		for name in data[model] do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			local f = data[model][name]
			table.insert(
				lines,
				string.format("\t\t%s = { %s, %s, %s },", name, number(f[1]), number(f[2]), number(f[3]))
			)
		end
		table.insert(lines, "\t},")
	end
	table.insert(lines, "}")
	table.insert(lines, "")
	return table.concat(lines, "\n")
end

-- 절단 비율 변경 목록(에셋 GLB ID → { Cut })에 새 기록의 Cuts 를 합친다. 같은 구역 이름은 축(T·H·S)별로 새 값이 이긴다. 원본은 바꾸지 않는다.
function KaijuJoints.mergeCuts(existing: { [string]: { Cut } }, glbId: string, cuts: { Cut }): { [string]: { Cut } }
	local result: { [string]: { Cut } } = {}
	for id, list in existing do
		local copy: { Cut } = {}
		for _, cut in list do
			table.insert(copy, { Zone = cut.Zone, T = cut.T, H = cut.H, S = cut.S })
		end
		result[id] = copy
	end
	if #cuts == 0 then
		return result
	end
	local target = result[glbId] or {}
	for _, cut in cuts do
		local found: Cut? = nil
		for _, old in target do
			if old.Zone == cut.Zone then
				found = old
			end
		end
		if found == nil then
			table.insert(target, { Zone = cut.Zone, T = cut.T, H = cut.H, S = cut.S })
		else
			found.T = cut.T or found.T
			found.H = cut.H or found.H
			found.S = cut.S or found.S
		end
	end
	table.sort(target, function(a: Cut, b: Cut): boolean
		return a.Zone < b.Zone
	end)
	result[glbId] = target
	return result
end

-- 조각 이름이 속한 템플릿 구역(Zones 의 한 줄)을 찾는다. Leg_L1_2 → "Leg_{side}1_2", Tail_3 → "Tail_{n}". 없으면 nil(Body 처럼 구역이 아닌 조각).
function KaijuJoints.zoneForPiece(zones: { any }, piece: string): any?
	for _, zone in zones do
		local pattern = "^"
			.. zone.Name:gsub("{side}", "\1"):gsub("{n}", "\2"):gsub("\1", "[LR]"):gsub("\2", "%%d+")
			.. "$"
		if piece:match(pattern) ~= nil then
			return zone
		end
	end
	return nil
end

local MIN_WIDTH = 0.02

-- 범위 { 시작, 끝 } 의 끝(End)이나 시작(Start)을 delta 만큼 옮긴다. 0 이상 1 이하·최소 폭을 지키고, 못 옮기면 nil.
function KaijuJoints.adjustRange(range: { number }, edge: string, delta: number): { number }?
	local low, high = range[1], range[2]
	if edge == "Start" then
		low += delta
	else
		high += delta
	end
	low = math.floor(low * 1000 + 0.5) / 1000
	high = math.floor(high * 1000 + 0.5) / 1000
	if low < 0 or high > 1 or high - low < MIN_WIDTH then
		return nil
	end
	return { low, high }
end

-- 조각의 구역 경계를 옮긴 절단 변경 한 줄. 구역의 T 범위(없으면 H, 그것도 없으면 S)의 끝을 delta 만큼 옮긴다. 옮길 수 없으면 nil.
function KaijuJoints.cutFor(zones: { any }, piece: string, delta: number, current: Cut?): Cut?
	local zone = KaijuJoints.zoneForPiece(zones, piece)
	if zone == nil then
		return nil
	end
	local axis = if zone.T ~= nil then "T" elseif zone.H ~= nil then "H" elseif zone.S ~= nil then "S" else nil
	if axis == nil then
		return nil
	end
	local base = if current ~= nil and (current :: any)[axis] ~= nil then (current :: any)[axis] else zone[axis]
	local moved = KaijuJoints.adjustRange(base, "End", delta)
	if moved == nil then
		return nil
	end
	local cut: Cut = { Zone = zone.Name }
	if current ~= nil then
		cut.T, cut.H, cut.S = current.T, current.H, current.S
	end
	(cut :: any)[axis] = moved
	return cut
end

-- F8 도구가 로그에 쓸 표: 조각 → 비율, 구역 → 절단 변경 → { Joints, Cuts }(구역 이름 순)
function KaijuJoints.buildPayload(
	joints: { [string]: { number } },
	cuts: { [string]: Cut }
): { Joints: { [string]: { number } }, Cuts: { Cut } }
	local list: { Cut } = {}
	for _, cut in cuts do
		table.insert(list, cut)
	end
	table.sort(list, function(a: Cut, b: Cut): boolean
		return a.Zone < b.Zone
	end)
	return { Joints = joints, Cuts = list }
end

local function rangeText(range: { number }): string
	return string.format("{ %s, %s }", number(range[1]), number(range[2]))
end

-- Data/KaijuCutOverrides.luau 파일 내용(고정 순서)
function KaijuJoints.renderCuts(data: { [string]: { Cut } }): string
	local ids = {}
	for id in data do
		table.insert(ids, id)
	end
	table.sort(ids)
	local lines = {
		"--!strict",
		'-- [Data: KaijuCutOverrides] 괴수 절단 비율 변경(D-384). F8 DevTools "관절 보정"의 [JOINT] 로그를 tools/equipment/collectJoints --apply 가 쓴다. 직접 고치지 않는다.',
		"-- 괴수 GLB ID(에셋 또는 텍스처 변형 ID) → 구역 이름 → T/H/S 범위. tools/equipment/prepare_kaiju.py 가 Config.KaijuTemplates 의 같은 이름 구역 범위를 이 값으로 바꿔 자른다(Blender 를 다시 돌려야 반영된다).",
		"return {",
	}
	for _, id in ids do
		table.insert(lines, "\t" .. id .. " = {")
		for _, cut in data[id] do
			local parts = { string.format("Zone = %q", cut.Zone) }
			for _, axis in { "T", "H", "S" } do
				local range = (cut :: any)[axis]
				if range ~= nil then
					table.insert(parts, axis .. " = " .. rangeText(range))
				end
			end
			table.insert(lines, "\t\t{ " .. table.concat(parts, ", ") .. " },")
		end
		table.insert(lines, "\t},")
	end
	table.insert(lines, "}")
	table.insert(lines, "")
	return table.concat(lines, "\n")
end

return KaijuJoints
