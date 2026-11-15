--!strict
local Players = game:GetService("Players")
local Run = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Controller = { Name = "WeaponPoseController", Priority = 101 }
local janitor = Janitor.new()
function Controller.Start(ctx: any)
	janitor:Cleanup()
	local cfg = ctx.Config.WeaponPose
	if not cfg.Enabled then
		return
	end
	local rows: { [Player]: any } = {}
	local function clear(p)
		local row = rows[p]
		if row then
			row.Janitor:Cleanup()
			rows[p] = nil
		end
	end
	janitor:Add(function()
		for p in rows do
			clear(p)
		end
	end)
	janitor:Add(Players.PlayerRemoving:Connect(clear))
	janitor:Add(Run.PreSimulation:Connect(function()
		for _, p in Players:GetPlayers() do
			local c = p.Character
			local h = if c then c:FindFirstChildOfClass("Humanoid") else nil
			local held = if c
					and h
					and h.Health > 0
					and not h.SeatPart
				then c:FindFirstChild(Names.Child.HeldWeapon)
				else nil
			local spec = if held then cfg.ByClass[held:GetAttribute("WeaponPoseClass")] else nil
			if rows[p] and (rows[p].Held ~= held or not spec) then
				clear(p)
			end
			if not held or not spec or not h or not c then
				continue
			end
			local row = rows[p]
			if not row then
				local torso = c:FindFirstChild("UpperTorso") or c:FindFirstChild("Torso")
				if not torso or not torso:IsA("BasePart") then
					continue
				end
				row = { Held = held, Torso = torso, Janitor = Janitor.new(), Arms = {} }
				rows[p] = row
				local grip = Vector3.new(table.unpack(spec.Grip))
				local reach = if held:GetAttribute("WeaponPoseClass") == "Pistol"
					then 0
					else math.clamp(
						(held:GetAttribute("EquipmentVisualLength") or 2) * cfg.SupportRatio,
						cfg.SupportMin,
						cfg.SupportMax
					)
				for _, side in { "Right", "Left" } do
					local target = Instance.new("Attachment")
					target.Name = "WeaponGrip" .. side
					target.Position = grip
						+ (
							if side == "Left"
								then Vector3.new(table.unpack(spec.Support)) - Vector3.zAxis * reach
								else Vector3.zero
						)
					target.Parent = torso
					row.Janitor:Add(target)
					local upper = c:FindFirstChild(side .. "UpperArm")
					local hand = c:FindFirstChild(side .. "Hand")
					if upper and hand then
						local ik = Instance.new("IKControl")
						ik.Name = "WeaponGrip" .. side
						ik.Type = Enum.IKControlType.Position
						ik.ChainRoot = upper
						ik.EndEffector = hand
						ik.Target = target
						ik.Weight = 1
						ik.Priority = cfg.Priority
						ik.SmoothTime = cfg.SmoothTime
						ik.Parent = h
						row.Janitor:Add(ik)
					else
						local joint = torso:FindFirstChild(side .. " Shoulder")
						if joint and joint:IsA("Motor6D") then
							table.insert(row.Arms, { Joint = joint, Target = target })
							row.Janitor:Add(function()
								if joint.Parent then
									joint.Transform = CFrame.identity
								end
							end)
						end
					end
				end
			end
			for _, arm in row.Arms do
				local joint = arm.Joint
				local limb = joint.Part1
				if not limb then
					continue
				end
				local shoulder = joint.C0.Position
				local delta = arm.Target.Position - shoulder
				if delta.Magnitude == 0 then
					continue
				end
				local up = -delta.Unit
				local right = up:Cross(Vector3.zAxis)
				if right.Magnitude < 0.01 then
					right = Vector3.xAxis
				else
					right = right.Unit
				end
				local center = shoulder - up * limb.Size.Y / 2
				local desired = CFrame.fromMatrix(center, right, up)
				joint.Transform = joint.C0:Inverse() * desired * joint.C1
			end
		end
	end))
end
return Controller
