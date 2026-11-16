--!nonstrict
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared.Names)
local Design = require(Shared.Data.KaijuDesign)
local Rig = require(Shared.Logic.KaijuRig)
local Motion = require(Shared.Logic.KaijuMotion)
local Janitor = require(Shared.Util.Janitor)
local Controller = { Name = "KaijuRigController", Priority = 99 }
local janitor = Janitor.new()

local function restore(joints)
	for joint, data in joints do
		if joint.Parent then
			joint.Transform = data.Base
		end
		data.Current = data.Base
	end
end

function Controller.Start(ctx)
	local settings = ctx.Config.KaijuAbilities.Animation
	janitor:Cleanup()
	local tracked = {}
	local attr = Names.Attr
	local function remove(model)
		local row = tracked[model]
		if row then
			row.Added:Disconnect()
			row.Removed:Disconnect()
			restore(row.Joints)
			tracked[model] = nil
		end
	end
	janitor:Add(function()
		for model in tracked do
			remove(model)
		end
	end)
	local function add(model)
		if not model:IsA("Model") or model:GetAttribute("IsPlaceholder") ~= false or tracked[model] then
			return
		end
		local row = {
			Joints = {},
			Melee = model:GetAttribute(attr.MonsterAttackSeq) or 0,
			Special = model:GetAttribute(attr.KaijuAbilitySeq) or 0,
			ActionAt = -math.huge,
			UseSpecial = false,
			Pose = { Time = 0, Phase = 0, Speed = 0, Flight = 0, Swimming = 0, Turn = 0, Climb = 0 },
		}
		tracked[model] = row
		local function index(joint)
			local isMotor = joint:IsA("Motor6D") and joint.Name == "KaijuSegment" and joint.Parent
			if not isMotor and not joint:IsA("Bone") then
				return
			end
			local kind, i, side, depth = Rig.segment(if isMotor then joint.Parent.Name else joint.Name)
			if kind or isMotor then
				row.Joints[joint] = {
					Kind = kind or "Body",
					Index = i,
					Side = side,
					Depth = depth,
					Base = joint.Transform,
					Current = joint.Transform,
				}
			end
		end
		row.Added = model.DescendantAdded:Connect(index)
		row.Removed = model.DescendantRemoving:Connect(function(joint)
			local data = row.Joints[joint]
			if data then
				joint.Transform = data.Base
				row.Joints[joint] = nil
			end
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
		local smoothing = Motion.alpha(settings.PoseRate, dt)
		local rate = settings.BlendRate
		for model, row in tracked do
			local root = model.PrimaryPart
			local human = model:FindFirstChildOfClass("Humanoid")
			if not root or not human or human.Health <= 0 then
				if not row.Resting then
					restore(row.Joints)
					row.Resting = true
				end
				continue
			end
			row.Resting = false
			local design = Design[model:GetAttribute(attr.MonsterId)]
			local profile = settings.Profiles[if design then design.Ability else "Charge"]
			local velocity = root.AssemblyLinearVelocity
			local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			local size = model:GetAttribute(attr.MonsterBodySize) or root.Size
			local flying = model:GetAttribute(attr.MonsterFlying) == true
			local maximum = if flying
				then model:GetAttribute(attr.MonsterFlightSpeed) or human.WalkSpeed
				else human.WalkSpeed
			local airborne = flying or profile.Hover == true
			local swimming = profile.Swim and model:GetAttribute(attr.MonsterOffWater) ~= true
			local pose = row.Pose
			pose.Time = time
			pose.Speed = Motion.intensity(pose.Speed, speed, maximum, dt, settings)
			pose.Flight = Motion.blend(pose.Flight, if airborne then 1 else 0, rate, dt)
			pose.Swimming = Motion.blend(pose.Swimming, if swimming then 1 else 0, rate, dt)
			local turn = math.clamp(root.AssemblyAngularVelocity.Y / settings.TurnSpeed, -1, 1)
			pose.Turn = Motion.blend(pose.Turn, turn, rate, dt)
			pose.Climb = Motion.blend(pose.Climb, math.clamp(velocity.Y / math.max(1, maximum), -1, 1), rate, dt)
			local stride = speed / math.max(1, size.Y * settings.StrideHeightRatio) * (1 - pose.Swimming)
			local swim = settings.SwimHz * pose.Speed * pose.Swimming
			pose.Phase = (pose.Phase + (stride + swim) * profile.Gait * dt * 2 * math.pi) % (2 * math.pi)
			local melee = model:GetAttribute(attr.MonsterAttackSeq) or 0
			local special = model:GetAttribute(attr.KaijuAbilitySeq) or 0
			if special ~= row.Special or melee ~= row.Melee then
				row.UseSpecial = special ~= row.Special
				row.Melee, row.Special, row.ActionAt = melee, special, time
			end
			local action = if row.UseSpecial then profile.Action else settings.Melee
			local impact = Motion.action(settings, action, time - row.ActionAt)
			local body = Motion.body(settings, profile, pose, action, impact)
			local overall = CFrame.new(body[1] * size.X, body[2] * size.Y, body[3] * size.Z)
				* CFrame.Angles(math.rad(body[4]), math.rad(body[5]), math.rad(body[6]))
			for joint, data in row.Joints do
				local target = overall
				if data.Kind ~= "Body" then
					local a = Motion.segment(settings, pose, data.Kind, data.Index, data.Side, data.Depth, impact)
					target = CFrame.Angles(math.rad(a[1]), math.rad(a[2]), math.rad(a[3]))
				end
				data.Current = data.Current:Lerp(data.Base * target, smoothing)
				joint.Transform = data.Current
			end
		end
	end))
end

return Controller
