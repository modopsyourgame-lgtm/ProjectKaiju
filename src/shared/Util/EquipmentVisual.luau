--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = script.Parent.Parent
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Lod = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentLod"))

local EquipmentVisual = {}
local Rotation = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentRotation"))
local originals = setmetatable({}, { __mode = "k" })
local cornerCache = setmetatable({}, { __mode = "k" })
function EquipmentVisual.rotation(yaw: number?, roll: number?, pitch: number?): CFrame
	return CFrame.Angles(0, math.rad(yaw or 0), 0) * CFrame.Angles(math.rad(pitch or 0), 0, math.rad(roll or 0))
end
local function corners(template: Model)
	local source = originals[template] or template
	if cornerCache[source] then
		return cornerCache[source]
	end
	local result = {}
	local origin = source:GetPivot()
	for _, part in source:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			local frame = origin:ToObjectSpace(part.CFrame)
			for _, x in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, z in { -1, 1 } do
						local p = frame * (part.Size * Vector3.new(x, y, z) / 2)
						table.insert(result, { p.X, p.Y, p.Z })
					end
				end
			end
		end
	end
	cornerCache[source] = result
	return result
end
local coveredParts = { Body = true, Turret = true, Wing = true, Tail = true, Rotor = true, TailBoom = true }

function EquipmentVisual.isCovered(part: Instance): boolean
	return part:IsA("BasePart") and (coveredParts[part.Name] == true or part:IsA("Seat") or part:IsA("VehicleSeat"))
end

function EquipmentVisual.coarse(template: Model, cap: number): (Model, number)
	local clone = template:Clone()
	originals[clone] = template
	clone:SetAttribute("EquipmentSourceOrigin", template:GetPivot())
	clone:SetAttribute("EquipmentSourceSize", template:GetExtentsSize())
	local candidates = {}
	for index, part in clone:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			table.insert(candidates, { Key = part, Index = index, Volume = part.Size.X * part.Size.Y * part.Size.Z })
		end
	end
	local selected = Lod.largest(candidates, cap)
	local count = 0
	for _, part in clone:GetDescendants() do
		if part:IsA("BasePart") then
			if selected[part] then
				count += 1
			else
				part:Destroy()
			end
		end
	end
	return clone, count
end

function EquipmentVisual.template(group: string, id: string): (Model?, number)
	local storage = ReplicatedStorage:FindFirstChild("EquipmentVisuals")
	local folder = if storage then storage:FindFirstChild(group) else nil
	local model = if folder then folder:FindFirstChild(id) else nil
	if not model or not model:IsA("Model") then
		return nil, 0
	end
	local expected = model:GetAttribute(Names.Attr.EquipmentPartCount)
	local caps = Config.Equipment.MaxParts
	local cap = if group == "Rifle" then caps.Rifle elseif group == "Ship" then caps.Ship else caps.Vehicle
	if type(expected) ~= "number" or expected <= 0 or expected > cap then
		return nil, 0
	end
	-- ReplicatedStorage 모델의 자식이 아직 도착하지 않은 클라이언트에서는 다음 확인 때 다시 읽는다.
	local count, visible = 0, false
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			count += 1
			visible = visible or part.Transparency < 1
		end
	end
	return if count == expected and visible then model else nil, expected
end

function EquipmentVisual.attach(
	template: Model,
	parent: Instance,
	body: BasePart,
	targetLength: number?,
	yaw: number?,
	roll: number?,
	pitch: number?,
	floorY: number?
): Model
	local skin = template:Clone()
	skin.Name = "EquipmentVisual"
	local origin = skin:GetAttribute("EquipmentSourceOrigin") or skin:GetPivot()
	local rotation = EquipmentVisual.rotation(yaw, roll, pitch)
	local size = skin:GetAttribute("EquipmentSourceSize") or skin:GetExtentsSize()
	local length = Equipment.orientedSize({ size.X, size.Y, size.Z }, yaw or 0, roll, pitch)[3]
	local factor = if targetLength and length > 0 then targetLength / length else 1
	local lift = if floorY ~= nil
		then Rotation.floorOffset(corners(template), yaw or 0, roll or 0, pitch or 0, factor, floorY)
		else 0
	skin:SetAttribute("EquipmentVisualLift", lift)
	skin:SetAttribute("EquipmentFloorY", floorY)
	for _, part in skin:GetDescendants() do
		if part:IsA("BasePart") then
			local offset = rotation * origin:ToObjectSpace(part.CFrame)
			part.CFrame = body.CFrame * CFrame.new(offset.Position * factor + Vector3.yAxis * lift) * offset.Rotation
			if factor ~= 1 then
				part.Size *= factor
				for _, mesh in part:GetChildren() do
					if mesh:IsA("SpecialMesh") then
						mesh.Offset *= factor
						if mesh.MeshType == Enum.MeshType.FileMesh then
							mesh.Scale *= factor
						end
					end
				end
			end
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = body
			weld.Part1 = part
			weld.Parent = part
		end
	end
	skin.Parent = parent
	return skin
end

-- 상세 외형은 차량 밖의 로컬 폴더에 있으므로 차량의 서버 기어 상태를 전달한다.
function EquipmentVisual.setGear(model: Model, down: boolean)
	local cfg = Config.Helicopter.Gear
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			local ancestor: Instance? = part
			while ancestor and ancestor ~= model do
				if cfg.PartNames[ancestor.Name] or ancestor:GetAttribute(cfg.PartAttribute) == true then
					part.LocalTransparencyModifier = if down then 0 else 1
					break
				end
				ancestor = ancestor.Parent
			end
		end
	end
end

return EquipmentVisual
