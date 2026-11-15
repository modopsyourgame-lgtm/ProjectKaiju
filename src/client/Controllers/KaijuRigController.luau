--!nonstrict
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared.Names)
local Rig = require(Shared.Logic.KaijuRig)
local Controller = { Name = "KaijuRigController", Priority = 99 }

function Controller.Start(ctx)
	local settings = ctx.Config.KaijuAbilities.Animation
	local tracked = {}
	local function add(model)
		if model:GetAttribute("IsPlaceholder") ~= false or tracked[model] then
			return
		end
		local row = { Joints = {}, Seq = 0 }
		tracked[model] = row
		local function index(joint)
			if joint:IsA("Motor6D") and joint.Name == "KaijuSegment" and joint.Parent then
				local kind, i, side = Rig.segment(joint.Parent.Name)
				if kind then
					row.Joints[joint] = { kind, i, side }
				end
			end
		end
		row.Added = model.DescendantAdded:Connect(index)
		row.Removed = model.DescendantRemoving:Connect(function(joint)
			row.Joints[joint] = nil
		end)
		for _, joint in model:GetDescendants() do
			index(joint)
		end
	end
	CollectionService:GetInstanceAddedSignal(Names.Tag.Monster):Connect(add)
	CollectionService:GetInstanceRemovedSignal(Names.Tag.Monster):Connect(function(model)
		local row = tracked[model]
		if row then
			row.Added:Disconnect()
			row.Removed:Disconnect()
			tracked[model] = nil
		end
	end)
	for _, model in CollectionService:GetTagged(Names.Tag.Monster) do
		add(model)
	end
	RunService.PreSimulation:Connect(function()
		local time = workspace:GetServerTimeNow()
		for model, row in tracked do
			local root = model.PrimaryPart
			if not root then
				continue
			end
			local speed = root.AssemblyLinearVelocity
			local walking = Vector3.new(speed.X, 0, speed.Z).Magnitude > settings.WalkThreshold
			local flying = model:GetAttribute(Names.Attr.MonsterFlying)
			local seq = (model:GetAttribute(Names.Attr.MonsterAttackSeq) or 0)
				+ (model:GetAttribute(Names.Attr.KaijuAbilitySeq) or 0)
			if seq ~= row.Seq then
				row.Seq, row.Action = seq, time
			end
			local t = time * settings.GaitHz * 2 * math.pi
			local strength = math.rad(settings.Swing)
			for joint, data in row.Joints do
				local kind, i, side = table.unpack(data)
				local wave = math.sin(t - i * math.pi / 2) * strength
				if kind == "Leg" or kind == "Arm" then
					joint.Transform = CFrame.Angles(if walking then wave * side else 0, 0, 0)
				elseif kind == "Wing" then
					joint.Transform = CFrame.Angles(0, 0, if flying then wave * side else 0)
				elseif kind == "Ring" then
					joint.Transform = CFrame.Angles(0, time * math.rad(settings.RingVelocity) * (-1) ^ i, 0)
				elseif kind == "Head" then
					local age = time - (row.Action or -math.huge)
					local swing = if age < settings.ActionDuration
						then math.sin(math.pi * age / settings.ActionDuration)
						else 0
					joint.Transform = CFrame.Angles(-strength * swing, 0, 0)
				else
					joint.Transform = CFrame.Angles(0, wave, 0)
				end
			end
		end
	end)
end

return Controller
