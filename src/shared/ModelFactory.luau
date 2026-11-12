--!strict
-- [Roblox] 모델 생성 창구. 게임 코드는 모델이 필요할 때 항상 ModelFactory.create(에셋ID)만 호출한다.
--
-- 1순위: ServerStorage/Models (또는 ReplicatedStorage/Models) 안의 "에셋ID와 같은 이름" 실제 모델을 복제
--        → 실제 모델 교체 = 그 이름으로 모델을 넣기만 하면 된다 (repo 의 models/ 폴더는 ServerStorage/Models 로 동기화됨)
-- 2순위: Placeholder (회색 박스/원기둥 + 이름표)
--
-- 반환한 모델의 속성: AssetId(string), IsPlaceholder(boolean)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = script.Parent
local Assets = require(Shared:WaitForChild("Assets"))
local Config = require(Shared:WaitForChild("Config"))
local EquipmentData = require(Shared:WaitForChild("EquipmentData"))
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Roster = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentRoster"))
local Placeholder = require(Shared:WaitForChild("Util"):WaitForChild("Placeholder"))

local ModelFactory = {}

local coveredParts = { Body = true, Turret = true, Wing = true, Tail = true, Rotor = true, TailBoom = true }

local function equipmentVisual(entry: Equipment.Entry): Model?
	local folder = ServerStorage:FindFirstChild("EquipmentVisuals")
	local group = if folder then folder:FindFirstChild(entry.Group) else nil
	local found = if group then group:FindFirstChild(entry.Id) else nil
	return if found and found:IsA("Model") then found else nil
end

local function attachEquipment(model: Model, entry: Equipment.Entry)
	local source = Equipment.appearance(Roster, entry, function(candidate)
		return equipmentVisual(candidate) ~= nil
	end)
	local stored = if source then equipmentVisual(source) else nil
	local body = model.PrimaryPart
	if source == nil or stored == nil or body == nil then
		return
	end
	local hull, size = model:GetBoundingBox()
	model:SetAttribute("EquipmentHullOffset", body.CFrame:ToObjectSpace(hull))
	model:SetAttribute("EquipmentHullSize", size)
	local skin = stored:Clone()
	skin.Name = "EquipmentVisual"
	skin:PivotTo(body.CFrame)
	for _, descendant in skin:GetDescendants() do
		if descendant:IsA("BasePart") then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = body
			weld.Part1 = descendant
			weld.Parent = descendant
		end
	end
	skin.Parent = model
	for _, part in model:GetChildren() do
		if coveredParts[part.Name] and part:IsA("BasePart") then
			part.Transparency = 1
		end
	end
	model:SetAttribute("IsPlaceholder", false)
	model:SetAttribute("EquipmentAppearance", source.Id)
end

function ModelFactory.getBounds(model: Model): (CFrame, Vector3)
	local offset = model:GetAttribute("EquipmentHullOffset")
	local size = model:GetAttribute("EquipmentHullSize")
	local body = model.PrimaryPart
	if typeof(offset) == "CFrame" and typeof(size) == "Vector3" and body then
		return body.CFrame * offset, size
	end
	return model:GetBoundingBox()
end

local function findRealModel(id: string): Model?
	local serverModels = ServerStorage:FindFirstChild("Models")
	if serverModels then
		local found = serverModels:FindFirstChild(id)
		if found and found:IsA("Model") then
			return found
		end
	end
	local sharedModels = ReplicatedStorage:FindFirstChild("Models")
	if sharedModels then
		local found = sharedModels:FindFirstChild(id)
		if found and found:IsA("Model") then
			return found
		end
	end
	return nil
end

-- 이 ID 의 실제 모델(ServerStorage/Models 또는 ReplicatedStorage/Models)이 있는가. 없으면 false(플레이스홀더를 쓴다).
-- 맵 생성(3b MapBuilder)이 에셋 ID 별로 "단일 Part 플레이스홀더 / 실제 모델 복제"를 고르는 데 쓴다. 등록 여부는 보지 않는다(create 가 본다).
function ModelFactory.hasReal(id: string): boolean
	return findRealModel(id) ~= nil
end

-- 에셋 ID 로 새 모델을 만든다(부모는 비어 있다). 등록되지 않은 ID 면 오류.
function ModelFactory.create(id: string): Model
	local spec = Assets.get(id)

	local real = findRealModel(id)
	if real then
		local clone = real:Clone()
		clone.Name = id
		clone:SetAttribute("AssetId", id)
		clone:SetAttribute("IsPlaceholder", false)
		return clone
	end

	local model = Placeholder.build(id, spec, {
		Labels = Config.Debug.ShowPlaceholderLabels,
		LabelMaxDistance = Config.Debug.PlaceholderLabelMaxDistance,
	})
	local entry = EquipmentData.ById[id]
	if entry ~= nil then
		attachEquipment(model, entry)
	end
	return model
end

return ModelFactory
