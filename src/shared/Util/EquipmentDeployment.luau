--!strict
-- 분리가 확인된 외형 부품만 움직인다. 통짜 메시 차체는 절대로 회전시키지 않는다.
local Shared = script.Parent.Parent
local Config = require(Shared:WaitForChild("Config"))
local Launcher = require(script.Parent:WaitForChild("EquipmentLauncher"))
local Module = {}
function Module.attach(skin: Model, anchor: BasePart, id: string): any
	local spec = Launcher.spec(id)
	if not spec then
		return nil
	end
	local parts, low, high =
		{}, Vector3.new(math.huge, math.huge, math.huge), Vector3.new(-math.huge, -math.huge, -math.huge)
	for _, part in skin:GetDescendants() do
		if part:IsA("BasePart") and table.find(spec.Launcher, part:GetAttribute(Config.EquipmentRig.PartAttribute)) then
			local original = anchor.CFrame:ToObjectSpace(part.CFrame)
			table.insert(parts, { Part = part, Original = original })
			for _, x in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, z in { -1, 1 } do
						local point = original:PointToWorldSpace(part.Size * Vector3.new(x, y, z) / 2)
						low = Vector3.new(math.min(low.X, point.X), math.min(low.Y, point.Y), math.min(low.Z, point.Z))
						high =
							Vector3.new(math.max(high.X, point.X), math.max(high.Y, point.Y), math.max(high.Z, point.Z))
					end
				end
			end
		end
	end
	if #parts == 0 then
		return nil
	end
	local pivot = CFrame.new((low.X + high.X) / 2, low.Y, high.Z)
	for _, entry in parts do
		for _, child in entry.Part:GetChildren() do
			if child:IsA("WeldConstraint") and (child.Part0 == anchor or child.Part1 == anchor) then
				child:Destroy()
			end
		end
		local motor = Instance.new("Motor6D")
		motor.Name = "LauncherDeployment"
		motor.Part0, motor.Part1 = anchor, entry.Part
		motor.C0, motor.C1 = pivot, entry.Original:Inverse() * pivot
		motor.Parent = entry.Part
		entry.Motor = motor
	end
	local rig = {}
	function rig:Apply(progress: number)
		for _, entry in parts do
			entry.Motor.C0 = pivot * CFrame.Angles(math.rad(spec.Pitch) * math.clamp(progress, 0, 1), 0, 0)
		end
	end
	function rig:Destroy()
		for _, entry in parts do
			entry.Motor:Destroy()
		end
		table.clear(parts)
	end
	return rig
end
return Module
