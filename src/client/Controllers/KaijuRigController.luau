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
			Pose = {
				Time = 0,
				Phase = 0,
				Speed = 0,
				Flight = 0,
				Swimming = 0,
				Turn = 0,
				Climb = 0,
				Wade = 0,
				Glide = 0,
				Landing = 0,
				Takeoff = 0,
			},
			Accum = 0, -- 거리별 갱신(LOD)에서 쌓인 시간
			Health = nil,
			FlinchAt = -math.huge,
			FlinchStrength = 0,
			DeathAt = nil,
			Fx = { Flinch = 0, Death = 0 },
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
		local rate = settings.BlendRate
		for model, row in tracked do
			local root = model.PrimaryPart
			local human = model:FindFirstChildOfClass("Humanoid")
			if not root or not human then
				if not row.Resting then
					restore(row.Joints)
					row.Resting = true
				end
				continue
			end
			row.Resting = false
			-- 피격 반응·사망 감지(체력 변화는 거리별 갱신으로 건너뛰는 프레임에도 센다)
			local health = human.Health
			if row.Health == nil then
				row.Health = health
			end
			if health < row.Health and health > 0 then
				local fraction = (row.Health - health) / math.max(1, human.MaxHealth)
				if fraction >= settings.Flinch.MinFraction then
					local current = Motion.flinch(settings, time - row.FlinchAt, row.FlinchStrength)
					row.FlinchStrength = math.max(current, Motion.flinchStrength(settings, fraction))
					row.FlinchAt = time
				end
			end
			row.Health = health
			if health <= 0 then
				row.DeathAt = row.DeathAt or time
			elseif row.DeathAt ~= nil then
				row.DeathAt = nil
				row.Pose.Speed = 0
			end
			-- 거리별 갱신(LOD): 멀수록 모션을 덜 자주 계산한다. 충돌 상자·피격 판정과 무관하다.
			local camera = workspace.CurrentCamera
			local distance = if camera then (camera.CFrame.Position - root.Position).Magnitude else 0
			local interval = Motion.lodInterval(settings, distance)
			row.Accum += dt
			if interval > 0 and row.Accum < interval then
				continue
			end
			local step = row.Accum
			row.Accum = 0
			local smoothing = Motion.alpha(settings.PoseRate, step)
			local dead = row.DeathAt ~= nil
			local design = Design[model:GetAttribute(attr.MonsterId)]
			local profile = settings.Profiles[if design then design.Ability else "Charge"]
			local velocity = root.AssemblyLinearVelocity
			local speed = if dead then 0 else Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			local size = model:GetAttribute(attr.MonsterBodySize) or root.Size
			local flying = model:GetAttribute(attr.MonsterFlying) == true
			local maximum = if flying
				then model:GetAttribute(attr.MonsterFlightSpeed) or human.WalkSpeed
				else human.WalkSpeed
			local airborne = flying or profile.Hover == true
			local swimming = profile.Swim and model:GetAttribute(attr.MonsterOffWater) ~= true
			local pose = row.Pose
			pose.Time = time
			pose.Speed = Motion.intensity(pose.Speed, speed, maximum, step, settings)
			pose.Flight = Motion.blend(pose.Flight, if airborne then 1 else 0, rate, step)
			pose.Swimming = Motion.blend(pose.Swimming, if swimming then 1 else 0, rate, step)
			local turn = math.clamp(root.AssemblyAngularVelocity.Y / settings.TurnSpeed, -1, 1)
			pose.Turn = Motion.blend(pose.Turn, turn, rate, step)
			pose.Climb = Motion.blend(pose.Climb, math.clamp(velocity.Y / math.max(1, maximum), -1, 1), rate, step)
			pose.Wade =
				Motion.blend(pose.Wade, Motion.wadeTarget(settings, model:GetAttribute(attr.MonsterWade)), rate, step)
			local glide = Motion.glideTarget(settings, airborne, speed / math.max(1, maximum), pose.Climb)
			pose.Glide = Motion.blend(pose.Glide, if dead then 0 else glide, rate, step)
			pose.Landing, pose.Takeoff = Motion.flightPhases(pose.Flight, airborne)
			local stride = speed / math.max(1, size.Y * settings.StrideHeightRatio) * (1 - pose.Swimming)
			local swim = settings.SwimHz * pose.Speed * pose.Swimming
			pose.Phase = (
				pose.Phase
				+ (stride + swim) * profile.Gait * (1 - pose.Wade * settings.Wade.GaitSlow) * step * 2 * math.pi
			) % (2 * math.pi)
			local melee = model:GetAttribute(attr.MonsterAttackSeq) or 0
			local special = model:GetAttribute(attr.KaijuAbilitySeq) or 0
			if special ~= row.Special or melee ~= row.Melee then
				row.UseSpecial = special ~= row.Special
				row.Melee, row.Special, row.ActionAt = melee, special, time
			end
			local action = if row.UseSpecial then profile.Action else settings.Melee
			local impact = Motion.action(settings, action, time - row.ActionAt)
			local fx = row.Fx
			fx.Flinch = Motion.flinch(settings, time - row.FlinchAt, row.FlinchStrength)
			fx.Death = if dead then Motion.death(settings, time - row.DeathAt) else 0
			local style = if row.UseSpecial and not dead then profile.Style else nil
			local body = Motion.body(settings, profile, pose, action, impact, fx)
			local overall = CFrame.new(body[1] * size.X, body[2] * size.Y, body[3] * size.Z)
				* CFrame.Angles(math.rad(body[4]), math.rad(body[5]), math.rad(body[6]))
			for joint, data in row.Joints do
				local target = overall
				if data.Kind ~= "Body" then
					local a =
						Motion.segment(settings, pose, data.Kind, data.Index, data.Side, data.Depth, impact, fx, style)
					target = CFrame.Angles(math.rad(a[1]), math.rad(a[2]), math.rad(a[3]))
				end
				data.Current = data.Current:Lerp(data.Base * target, smoothing)
				joint.Transform = data.Current
			end
		end
	end))
end

return Controller
