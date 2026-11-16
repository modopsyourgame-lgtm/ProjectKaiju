--!strict
-- 클라이언트 상세 외형의 독립 부품만 회전한다. 서버 차체·피격 판정은 건드리지 않는다.
local Shared = script.Parent.Parent
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Config = require(Shared:WaitForChild("Config"))
local Data = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentRigs"))
local Logic = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentRig"))
local Visual = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentVisual"))
local Rig = {}
function Rig.definition(id: string): any
	local saved = Config.EquipmentCorrections[id]
	return if saved and saved.Rig then saved.Rig else Config.EquipmentRig.Measured[id] or Data[id]
end
function Rig.scale(id: string, length: number, yaw: number, roll: number?, pitch: number?): number
	local size = Data[id].Size
	return length / Equipment.orientedSize(size, yaw, roll, pitch)[3]
end
function Rig.attach(
	skin: Model,
	anchor: BasePart,
	id: string,
	length: number,
	yaw: number,
	definition: any?,
	roll: number?,
	pitch: number?
): any
	local config = Config.EquipmentRig
	local spec = definition or Rig.definition(id)
	if not Data[id] or not spec or not Logic.validate(spec, config) then
		return nil
	end
	local factor = Rig.scale(id, length, yaw, roll, pitch)
	local rotation = Visual.rotation(yaw, roll, pitch)
	local lift = Vector3.yAxis * (skin:GetAttribute("EquipmentVisualLift") or 0)
	local stretch = skin:GetAttribute("EquipmentVisualStretch") or Vector3.one
	local indexed = {}
	for _, part in skin:GetDescendants() do
		if part:IsA("BasePart") then
			indexed[part:GetAttribute(config.PartAttribute) or ""] = part
		end
	end
	local entries = {}
	for _, group in spec.Groups do
		local yawPoint = rotation:VectorToWorldSpace(Vector3.new(table.unpack(group.YawPivot)) * factor) * stretch
			+ lift
		local pitchPoint = rotation:VectorToWorldSpace(Vector3.new(table.unpack(group.PitchPivot)) * factor) * stretch
			+ lift
		for _, field in { "Turret", "Barrel" } do
			for _, partId in group[field] do
				local part = indexed[partId]
				if not part then
					continue
				end
				local original = anchor.CFrame:ToObjectSpace(part.CFrame)
				for _, child in part:GetChildren() do
					if child:IsA("WeldConstraint") and child.Part0 == anchor then
						child:Destroy()
					end
				end
				local motor = Instance.new("Motor6D")
				motor.Name = "EquipmentTurretMotor"
				motor.Part0, motor.Part1 = anchor, part
				motor.C0 = CFrame.new(yawPoint)
				motor.C1 = original:Inverse() * motor.C0
				motor.Parent = part
				table.insert(entries, {
					Motor = motor,
					Part = part,
					Original = original,
					Yaw = yawPoint,
					Pitch = pitchPoint,
					Barrel = field == "Barrel",
				})
			end
		end
	end
	local rig = {}
	function rig:Apply(y: number, p: number)
		if y ~= y or p ~= p or math.abs(y) == math.huge or math.abs(p) == math.huge then
			return
		end
		local yawFrame = CFrame.Angles(0, -math.rad(y), 0)
		local pitchFrame = CFrame.Angles(math.rad(p), 0, 0)
		for _, entry in entries do
			local frame = CFrame.new(entry.Yaw) * yawFrame
			if entry.Barrel then
				local offset = entry.Pitch - entry.Yaw
				frame *= CFrame.new(offset) * pitchFrame * CFrame.new(-offset)
			end
			entry.Motor.C0 = frame
		end
	end
	function rig:Destroy(restore: boolean?)
		for _, entry in entries do
			entry.Motor:Destroy()
			if restore and entry.Part.Parent then
				entry.Part.CFrame = anchor.CFrame * entry.Original
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = anchor
				weld.Part1 = entry.Part
				weld.Parent = entry.Part
			end
		end
		table.clear(entries)
	end
	return rig
end
return Rig
