--!nonstrict
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared.Names)
local Rig = require(Shared.Logic.KaijuRig)
local Motion = require(Shared.Logic.KaijuMotion)
local Janitor = require(Shared.Util.Janitor)
local Controller = { Name = "KaijuRigController", Priority = 99 }
local janitor = Janitor.new()

function Controller.Start(ctx)
	local settings = ctx.Config.KaijuAbilities.Animation
	janitor:Cleanup()
	local tracked = {}
	local function remove(model)
		local row = tracked[model]
		if not row then
			return
		end
		row.Added:Disconnect()
		row.Removed:Disconnect()
		for joint, data in row.Joints do
			if joint.Parent then
				joint.C0 = data.Base
			end
		end
		tracked[model] = nil
	end
	janitor:Add(function()
		for model in tracked do
			remove(model)
		end
	end)
	local function add(model)
		if model:GetAttribute("IsPlaceholder") ~= false or tracked[model] then
			return
		end
		local row = {
			Joints = {},
			Seq = (model:GetAttribute(Names.Attr.MonsterAttackSeq) or 0)
				+ (model:GetAttribute(Names.Attr.KaijuAbilitySeq) or 0),
			Phase = 0,
			Intensity = 0,
		}
		tracked[model] = row
		local function index(joint)
			if joint:IsA("Motor6D") and joint.Name == "KaijuSegment" and joint.Parent then
				local kind, i, side = Rig.segment(joint.Parent.Name)
				row.Joints[joint] = { Kind = kind or "Body", Index = i, Side = side, Base = joint.C0 }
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
	janitor:Add(CollectionService:GetInstanceAddedSignal(Names.Tag.Monster):Connect(add))
	janitor:Add(CollectionService:GetInstanceRemovedSignal(Names.Tag.Monster):Connect(remove))
	for _, model in CollectionService:GetTagged(Names.Tag.Monster) do
		add(model)
	end
	janitor:Add(RunService.PreSimulation:Connect(function(dt)
		local time = workspace:GetServerTimeNow()
		for model, row in tracked do
			local root = model.PrimaryPart
			if not root then
				continue
			end
			local speed = root.AssemblyLinearVelocity
			local horizontal = Vector3.new(speed.X, 0, speed.Z).Magnitude
			local human = model:FindFirstChildOfClass("Humanoid")
			if human and human.Health <= 0 then
				continue
			end
			local moving = if human and human.Health > 0 then horizontal else 0
			row.Intensity = Motion.intensity(row.Intensity, moving, if human then human.WalkSpeed else 1, dt, settings)
			local size = model:GetAttribute(Names.Attr.MonsterBodySize) or root.Size
			row.Phase += (moving / math.max(1, size.Y * settings.StrideHeightRatio)) * dt * 2 * math.pi
			local flying = model:GetAttribute(Names.Attr.MonsterFlying)
			local seq = (model:GetAttribute(Names.Attr.MonsterAttackSeq) or 0)
				+ (model:GetAttribute(Names.Attr.KaijuAbilitySeq) or 0)
			if seq ~= row.Seq then
				row.Seq, row.Action = seq, time
			end
			local age = time - (row.Action or -math.huge)
			local body = Motion.body(
				settings,
				model:GetAttribute(Names.Attr.MonsterId) or "",
				row.Phase,
				row.Intensity,
				flying == true,
				time,
				age
			)
			local overall = CFrame.new(body[1] * size.X, body[2] * size.Y, body[3] * size.Z)
				* CFrame.Angles(math.rad(body[4]), math.rad(body[5]), math.rad(body[6]))
			for joint, data in row.Joints do
				local angles = Motion.segment(
					settings,
					data.Kind,
					data.Index,
					data.Side,
					row.Phase,
					row.Intensity,
					flying == true,
					time,
					age
				)
				joint.C0 = overall * data.Base
				joint.Transform = CFrame.Angles(math.rad(angles[1]), math.rad(angles[2]), math.rad(angles[3]))
			end
		end
	end))
end

return Controller
