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
local GEAR_PART = Config.Helicopter.Gear.PartAttribute
local ROTOR_GROUP = "AircraftRotorGroup"

local function identifyMovingParts(model: Model, id: string)
	local gear = Config.Helicopter.Gear.Models[id]
	local rotors = Config.Helicopter.Rotors.Models[id]
	if not gear and not rotors then
		return
	end
	local descendants = model:GetDescendants()
	local function matches(index: number, name: string): boolean
		local part = descendants[index]
		return part ~= nil and part:IsA("BasePart") and part.Name == name
	end
	if gear then
		for index, name in gear do
			if not matches(index, name) then
				return
			end
		end
		for index in gear do
			descendants[index]:SetAttribute(GEAR_PART, true)
		end
	end
	if rotors then
		local indexed = {}
		for _, part in descendants do
			if part:IsA("BasePart") then
				local partId = part:GetAttribute(Config.EquipmentRig.PartAttribute)
				if type(partId) == "string" then
					indexed[partId] = part
				end
			end
		end
		for group, rotor in rotors do
			for _, partId in rotor.Parts do
				local part = indexed[partId]
				if part then
					part:SetAttribute(ROTOR_GROUP, group)
				end
			end
		end
	end
end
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
	if count == expected and visible then
		identifyMovingParts(model, id)
		return model, expected
	end
	return nil, expected
end

local function localPartScale(frame: CFrame, fit: Vector3): Vector3
	-- Roblox 부품은 전단을 표현할 수 없어 회전한 부품의 각 로컬 축에 투영한다.
	local x, y, z = frame.RightVector, frame.UpVector, frame.LookVector
	return Vector3.new((x * x):Dot(fit), (y * y):Dot(fit), (z * z):Dot(fit))
end

local function fittedBottom(template: Model, origin: CFrame, rotation: CFrame, fit: Vector3): number
	local bottom = math.huge
	for _, part in (originals[template] or template):GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			local frame = rotation * origin:ToObjectSpace(part.CFrame)
			local size = part.Size * localPartScale(frame, fit)
			local halfHeight = (
				math.abs(frame.RightVector.Y) * size.X
				+ math.abs(frame.UpVector.Y) * size.Y
				+ math.abs(frame.LookVector.Y) * size.Z
			) / 2
			bottom = math.min(bottom, frame.Position.Y * fit.Y - halfHeight)
		end
	end
	return bottom
end

function EquipmentVisual.pose(
	template: Model,
	targetLength: number?,
	yaw: number?,
	roll: number?,
	pitch: number?,
	floorY: number?,
	targetSize: Vector3?
)
	local origin = template:GetAttribute("EquipmentSourceOrigin") or template:GetPivot()
	local rotation = EquipmentVisual.rotation(yaw, roll, pitch)
	local size = template:GetAttribute("EquipmentSourceSize") or template:GetExtentsSize()
	local oriented = Equipment.orientedSize({ size.X, size.Y, size.Z }, yaw or 0, roll, pitch)
	local length = oriented[3]
	local factor = if targetLength and length > 0 then targetLength / length else 1
	local fit = if targetSize
			and targetLength
			and oriented[1] > 0
			and oriented[2] > 0
		then Vector3.new(targetSize.X / oriented[1], targetSize.Y / oriented[2], factor) * Vector3.new(
			targetLength / targetSize.Z,
			targetLength / targetSize.Z,
			1
		)
		else Vector3.one * factor
	local lift = 0
	if floorY ~= nil then
		lift = if targetSize
			then floorY - fittedBottom(template, origin, rotation, fit)
			else Rotation.floorOffset(corners(template), yaw or 0, roll or 0, pitch or 0, fit.Y, floorY)
	end
	local liftOffset = Vector3.yAxis * lift
	local pose = { Lift = lift, Stretch = fit / factor }
	function pose.point(point: Vector3): Vector3
		return rotation:VectorToWorldSpace(point) * fit + liftOffset
	end
	function pose.part(part: BasePart): (CFrame, Vector3)
		local offset = rotation * origin:ToObjectSpace(part.CFrame)
		local localFit = if targetSize then localPartScale(offset, fit) else fit
		return CFrame.new(offset.Position * fit + liftOffset) * offset.Rotation, localFit
	end
	return pose
end

function EquipmentVisual.attach(
	template: Model,
	parent: Instance,
	body: BasePart,
	targetLength: number?,
	yaw: number?,
	roll: number?,
	pitch: number?,
	floorY: number?,
	targetSize: Vector3?
): Model
	local skin = template:Clone()
	skin.Name = "EquipmentVisual"
	local pose = EquipmentVisual.pose(template, targetLength, yaw, roll, pitch, floorY, targetSize)

	skin:SetAttribute("EquipmentVisualLift", pose.Lift)
	skin:SetAttribute("EquipmentVisualSize", targetSize)
	skin:SetAttribute("EquipmentVisualStretch", pose.Stretch)
	skin:SetAttribute("EquipmentFloorY", floorY)
	for _, part in skin:GetDescendants() do
		if part:IsA("BasePart") then
			local offset, localFit = pose.part(part)
			part.CFrame = body.CFrame * offset
			if localFit ~= Vector3.one then
				part.Size *= localFit
				for _, mesh in part:GetChildren() do
					if mesh:IsA("SpecialMesh") then
						mesh.Offset *= localFit
						if mesh.MeshType == Enum.MeshType.FileMesh then
							mesh.Scale *= localFit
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

-- 원래 부품을 회전축에 연결한다. 축은 로컬 차체 좌표에 고정된다.
function EquipmentVisual.attachRotors(skin: Model, anchor: BasePart, id: string): { { Motor: Motor6D, Axis: Vector3 } }
	local motors = {}
	local rotors = Config.Helicopter.Rotors.Models[id]
	if not rotors then
		return motors
	end
	local descendants = skin:GetDescendants()
	for group, rotor in rotors do
		local parts: { BasePart } = {}
		local center = Vector3.zero
		for _, part in descendants do
			if part:IsA("BasePart") and part:GetAttribute(ROTOR_GROUP) == group then
				table.insert(parts, part)
				center += part.Position
			end
		end
		if #parts ~= #rotor.Parts then
			continue
		end
		center /= #parts
		local offset = rotor.PivotOffsetZ
		if offset then
			local part = parts[1]
			center -= part.CFrame.LookVector * (part.Size.Z * offset)
		end
		local pivot = CFrame.new(anchor.CFrame:PointToObjectSpace(center))
		local axis = if rotor.Axis == "X" then Vector3.xAxis else Vector3.yAxis
		if rotor.Reverse then
			axis = -axis
		end
		for _, part in parts do
			local weld = part:FindFirstChildOfClass("WeldConstraint")
			if weld and weld.Part0 == anchor then
				weld:Destroy()
				local motor = Instance.new("Motor6D")
				motor.Name = Config.Helicopter.Rotors.MotorName
				motor.Part0, motor.Part1 = anchor, part
				motor.C0, motor.C1 = pivot, part.CFrame:ToObjectSpace(anchor.CFrame * pivot)
				motor.Parent = part
				table.insert(motors, { Motor = motor, Axis = axis })
			end
		end
	end
	return motors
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
