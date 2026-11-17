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
local Placeholder = require(Shared:WaitForChild("Util"):WaitForChild("Placeholder"))
local EquipmentVisual = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentVisual"))
local EquipmentMuzzle = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentMuzzle"))
local Names = require(Shared:WaitForChild("Names"))
local KaijuDesign = require(Shared:WaitForChild("Data"):WaitForChild("KaijuDesign"))

local AutoYaw = EquipmentData.VisualYaws

local ModelFactory = {}

local function removeNameplates(model: Model)
	for _, item in model:GetDescendants() do
		if item:IsA("BillboardGui") then
			item:Destroy()
		end
	end
end

local function attachEquipment(model: Model, entry: { Id: string, Group: string }, chassisOnly: boolean?)
	local modelId = EquipmentData.Appearances[entry.Id] or Config.Equipment.BaseAppearances[entry.Id]
	local stored = if modelId then EquipmentVisual.template(entry.Group, modelId) else nil
	local body = model.PrimaryPart
	if modelId == nil or stored == nil or body == nil then
		return
	end
	model:SetAttribute(Names.Attr.EquipmentAppearance, modelId)
	local correction = Config.EquipmentCorrections[modelId]
	local yaw = if correction and correction.Yaw ~= nil then correction.Yaw else AutoYaw[modelId]
	local roll, pitch = correction and correction.Roll or 0, correction and correction.Pitch or 0
	local geometry = EquipmentData.Geometry[entry.Id]
	local length = if geometry then geometry.Size[3] elseif chassisOnly then body.Size.Z else nil
	local fitSize = if geometry and geometry.FitAxes
		then Vector3.new(table.unpack(geometry.Size))
		elseif chassisOnly and not geometry then body.Size
		else nil
	model:SetAttribute("EquipmentVisualLength", length)
	model:SetAttribute("EquipmentVisualSize", fitSize)
	model:SetAttribute("EquipmentVisualYaw", yaw)
	model:SetAttribute("EquipmentVisualRoll", roll)
	model:SetAttribute("EquipmentVisualPitch", pitch)
	removeNameplates(model)
	if chassisOnly then
		if entry.Group == "Tank" or entry.Group == "Apc" or entry.Group == "Artillery" or entry.Group == "Launcher" then
			EquipmentMuzzle.apply(model, stored, modelId, entry.Group, length, yaw, roll, pitch, fitSize)
		end
		return
	end
	local hull, size = model:GetBoundingBox()
	model:SetAttribute("EquipmentHullOffset", body.CFrame:ToObjectSpace(hull))
	model:SetAttribute("EquipmentHullSize", size)
	EquipmentVisual.attach(
		stored,
		model,
		body,
		length,
		yaw,
		roll,
		pitch,
		if entry.Group == "Rifle" then nil else -body.Size.Y / 2,
		fitSize
	)
	removeNameplates(model)
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") and EquipmentVisual.isCovered(part) then
			part.Transparency = 1
		end
	end
	model:SetAttribute("IsPlaceholder", false)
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
function ModelFactory.create(id: string, chassisOnly: boolean?): Model
	local spec = Assets.get(id)

	local design = KaijuDesign[id]
	local texture = if design and design.Texture then findRealModel(design.Texture) else nil
	-- Meshy 변이체는 원형과 UV 좌표가 달라 업로드한 메시와 텍스처를 함께 쓴다.
	local variant = if texture and texture:GetAttribute("KaijuVariantGeometry") == true then texture else nil
	local real = if design then variant or findRealModel(design.Asset) else findRealModel(id)
	if not real and design and not design.Texture then
		real = findRealModel(id)
	end
	if real then
		local clone = real:Clone()
		clone.Name = id
		clone:SetAttribute("AssetId", id)
		clone:SetAttribute("IsPlaceholder", false)
		removeNameplates(clone)
		if design then
			local axis = Config.KaijuAbilities.BodySize[design.Size].Axis
			local size = clone:GetExtentsSize()
			local length = ({ size.X, size.Y, size.Z })[axis]
			if length > 0 then
				clone:ScaleTo(clone:GetScale() * spec.Size[axis] / length)
			end
			if texture and texture ~= variant then
				for _, part in clone:GetDescendants() do
					if not part:IsA("MeshPart") then
						continue
					end
					local source = texture:FindFirstChild(part.Name, true)
					if source and source:IsA("MeshPart") then
						part.TextureContent = source.TextureContent
						local old = part:FindFirstChildOfClass("SurfaceAppearance")
						if old then
							old:Destroy()
						end
						local appearance = source:FindFirstChildOfClass("SurfaceAppearance")
						if appearance then
							appearance:Clone().Parent = part
						end
					end
				end
			end
		end
		return clone
	end

	local model = Placeholder.build(id, spec, {
		Labels = Config.Debug.ShowPlaceholderLabels,
		LabelMaxDistance = Config.Debug.PlaceholderLabelMaxDistance,
	})
	local entry = EquipmentData.ById[id]
	local baseAppearance = if chassisOnly then Config.Equipment.BaseAppearances[id] else nil
	local source = if baseAppearance then EquipmentData.ById[baseAppearance] else nil
	if not entry and source then
		entry = { Id = id, Group = source.Group }
	end
	if entry ~= nil then
		attachEquipment(model, entry, chassisOnly)
	end
	return model
end

return ModelFactory
