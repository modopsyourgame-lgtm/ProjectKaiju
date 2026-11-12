--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = script.Parent.Parent
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))

local EquipmentVisual = {}
local coveredParts = { Body = true, Turret = true, Wing = true, Tail = true, Rotor = true, TailBoom = true }

function EquipmentVisual.isCovered(part: Instance): boolean
	return coveredParts[part.Name] == true and part:IsA("BasePart")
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
	yaw: number?
): Model
	local skin = template:Clone()
	skin.Name = "EquipmentVisual"
	local origin = skin:GetPivot()
	local rotation = CFrame.Angles(0, math.rad(yaw or 0), 0)
	local size = skin:GetExtentsSize()
	local length = if (yaw or 0) % 180 == 0 then size.Z else size.X
	local factor = if targetLength and length > 0 then targetLength / length else 1
	for _, part in skin:GetDescendants() do
		if part:IsA("BasePart") then
			local offset = rotation * origin:ToObjectSpace(part.CFrame)
			part.CFrame = body.CFrame * CFrame.new(offset.Position * factor) * offset.Rotation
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

return EquipmentVisual
