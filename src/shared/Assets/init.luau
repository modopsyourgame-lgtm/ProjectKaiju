--!strict
-- [Assets 집계 모듈 · Roblox 전용] 에셋 ID → 모델 명세 표(모델 참조는 전부 이 표 한 곳에서 관리한다).
--
-- 같은 폴더의 섹션 파일(ModuleScript) 각각이 { [에셋ID] = Spec } 를 반환하면 자동으로 합쳐진다.
-- 섹션 파일 규칙: 순수 데이터만(require 금지). Spec 형식은 Logic/AssetSpec.luau 참고.
-- ID 가 섹션끼리 겹치면 오류. 괴수 ID 는 "Bio_Land_T1" 같은 임시 ID만 쓴다(기존 작품 이름 금지).
--
-- 사용:  local spec = Assets.get("Debug_Box")   /   모델 생성은 ModelFactory.create(id)

local Assets = {}

local modelConfig = script.Parent:WaitForChild("Config"):WaitForChild("MilitaryVehiclePlaceholders")
local models: { [string]: any } = table.clone(require(modelConfig))

for _, child in script:GetChildren() do
	if child:IsA("ModuleScript") then
		local section = require(child) :: { [string]: any }
		for id, spec in section do
			if models[id] ~= nil then
				error(string.format("Assets: 에셋 ID '%s' 가 중복되었다 (섹션 %s)", id, child.Name))
			end
			models[id] = spec
		end
	end
end

local data = script.Parent:WaitForChild("Data")
local config = require(script.Parent:WaitForChild("Config"))
local kaiju = require(script.Parent:WaitForChild("Logic"):WaitForChild("KaijuAbility"))
for id, design in require(data:WaitForChild("KaijuDesign")) do
	local spec = models[id]
	local reference = config.KaijuAbilities.BodySize[design.Size]
	local size = kaiju.studs(reference, config.EquipmentDimensions)
	local ratio = size / spec.Size[reference.Axis]
	spec.Size = { spec.Size[1] * ratio, spec.Size[2] * ratio, spec.Size[3] * ratio }
end
local equipment = require(script.Parent:WaitForChild("Logic"):WaitForChild("Equipment"))
local equipmentData = require(script.Parent:WaitForChild("EquipmentData"))
local geometry = equipmentData.Geometry
for _, entry in require(data:WaitForChild("EquipmentRoster")) do
	local spec = equipment.resizeSpec(models[entry.Base], geometry[entry.Id])
	spec.Label = entry.Name
	models[entry.Id] = spec
end
for id, hull in geometry do
	if models[id] and equipmentData.ById[id] == nil then
		models[id] = equipment.resizeSpec(models[id], hull)
	end
end

table.freeze(models)

function Assets.has(id: string): boolean
	return models[id] ~= nil
end

-- 명세를 돌려준다. 없는 ID 면 오류(오타를 빨리 발견하려고 nil 을 돌려주지 않는다).
function Assets.get(id: string): any
	local spec = models[id]
	if spec == nil then
		error(string.format("Assets: 등록되지 않은 에셋 ID '%s'", tostring(id)), 2)
	end
	return spec
end

-- 등록된 모든 ID(정렬된 배열)
function Assets.ids(): { string }
	local list = {}
	for id in models do
		table.insert(list, id)
	end
	table.sort(list)
	return list
end

return Assets
