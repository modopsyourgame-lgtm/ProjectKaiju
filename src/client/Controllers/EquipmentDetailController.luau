--!strict
-- 상세 외형은 별도 로컬 조립체로 차체를 따라간다. 차량 물리·레이캐스트에는 들어가지 않는다.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Lod = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentLod"))
local EquipmentData = require(Shared:WaitForChild("EquipmentData"))
local EquipmentVisual = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentVisual"))
local EquipmentRig = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentRig"))
local Deployment = require(Shared.Util.EquipmentDeployment)
local VehicleWeapon = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeapon"))
local VehicleDynamics = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDynamics"))
local Names = require(Shared:WaitForChild("Names"))

type Visual = { Template: Model, Parts: number, Coarse: Model, CoarseParts: number }
type Detail = {
	Holder: Model,
	Mode: string,
	Anchor: Part,
	Body: BasePart,
	Hidden: { [BasePart]: number },
	Length: any,
	Yaw: any,
	Roll: any,
	Pitch: any,
	Gear: boolean?,
	Rig: any?,
	Deployment: any?,
	Rotors: { { Motor: Motor6D, Axis: Vector3 } },
	TurretYaw: number?,
	TurretPitch: number?,
}

local Controller = { Name = "EquipmentDetailController" }

function Controller.Start(ctx: { Config: any })
	local config = ctx.Config.Equipment.Detail
	local folder = Instance.new("Folder")
	folder.Name = "EquipmentVehicleDetails"
	folder.Parent = workspace
	local active: { [Model]: Detail } = {}
	local templates: { [string]: Visual } = {}
	local rotorConfig = ctx.Config.Helicopter.Rotors
	local spinning: { [Model]: { Motor: Motor6D?, Speed: number, Angle: number } } = {}

	local function remove(vehicle: Model)
		local detail = active[vehicle]
		if detail == nil then
			return
		end
		active[vehicle] = nil
		for part, transparency in detail.Hidden do
			part.LocalTransparencyModifier = transparency
		end
		if detail.Rig then
			detail.Rig:Destroy()
		end
		if detail.Deployment then
			detail.Deployment:Destroy()
		end
		detail.Holder:Destroy()
	end

	local function add(vehicle: Model, body: BasePart, visual: Visual, mode: string)
		local holder = Instance.new("Model")
		holder.Name = vehicle.Name
		holder:SetAttribute("EquipmentLod", mode)
		local anchor = Instance.new("Part")
		anchor.Name = "DetailOrigin"
		anchor.Transparency = 1
		anchor.CanCollide = false
		anchor.CanTouch = false
		anchor.CanQuery = false
		anchor.Anchored = true
		anchor.CFrame = body.CFrame
		anchor.Parent = holder
		local length = vehicle:GetAttribute("EquipmentVisualLength")
		local yaw = vehicle:GetAttribute("EquipmentVisualYaw")
		local roll, pitch = vehicle:GetAttribute("EquipmentVisualRoll"), vehicle:GetAttribute("EquipmentVisualPitch")
		local skin = EquipmentVisual.attach(
			if mode == "Detail" then visual.Template else visual.Coarse,
			holder,
			anchor,
			if type(length) == "number" then length else nil,
			if type(yaw) == "number" then yaw else nil,
			roll,
			pitch,
			-body.Size.Y / 2,
			vehicle:GetAttribute("EquipmentVisualSize")
		)
		local source = Instance.new("ObjectValue")
		source.Name = "SourceVehicle"
		source.Value = vehicle
		source.Parent = holder
		local id = vehicle:GetAttribute(Names.Attr.EquipmentAppearance)
		local rig = if mode == "Detail"
				and type(id) == "string"
				and type(length) == "number"
			then EquipmentRig.attach(skin, anchor, id, length, yaw or 0, nil, roll, pitch)
			else nil
		local hidden: { [BasePart]: number } = {}
		for _, part in vehicle:GetChildren() do
			if part:IsA("BasePart") and EquipmentVisual.isCovered(part) then
				hidden[part] = part.LocalTransparencyModifier
				part.LocalTransparencyModifier = 1
			end
		end
		active[vehicle] = {
			Holder = holder,
			Mode = mode,
			Anchor = anchor,
			Body = body,
			Hidden = hidden,
			Length = length,
			Yaw = yaw,
			Roll = roll,
			Pitch = pitch,
			Rig = rig,
			Rotors = if mode == "Detail" and type(id) == "string"
				then EquipmentVisual.attachRotors(skin, anchor, id)
				else {},
			Deployment = if type(id) == "string" then Deployment.attach(skin, anchor, id) else nil,
		}
		holder.Parent = folder
	end

	local function refresh()
		local camera = workspace.CurrentCamera
		local candidates = {}
		local visuals: { [Model]: Visual } = {}
		if camera then
			local localPlayer = Players.LocalPlayer
			local character = if localPlayer then localPlayer.Character else nil
			local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
			local seat = if humanoid then humanoid.SeatPart else nil
			for _, vehicle in CollectionService:GetTagged(Names.Tag.Vehicle) do
				if not vehicle:IsA("Model") or not vehicle:IsDescendantOf(workspace) then
					continue
				end
				local rotor = vehicle:FindFirstChild("Rotor")
				local motor = rotor and rotor:FindFirstChild(rotorConfig.MotorName)
				if motor and motor:IsA("Motor6D") then
					local current = spinning[vehicle]
					if not current then
						spinning[vehicle] = { Motor = motor, Speed = 0, Angle = 0 }
					else
						current.Motor = motor
					end
				end
				local body = vehicle.PrimaryPart
				local id = vehicle:GetAttribute(Names.Attr.EquipmentAppearance)
				local entry = if type(id) == "string" then EquipmentData.ById[id] else nil
				if not body or not entry then
					continue
				end
				local point = body.CFrame:PointToObjectSpace(camera.CFrame.Position)
				local distance = if seat and seat:IsDescendantOf(vehicle)
					then 0
					else Lod.surfaceDistance(
						{ point.X, point.Y, point.Z },
						{ body.Size.X, body.Size.Y, body.Size.Z }
					)
				local visual = templates[entry.Id]
				if visual == nil then
					local template, parts = EquipmentVisual.template(entry.Group, entry.Id)
					if template == nil then
						continue
					end
					local coarse, coarseParts = EquipmentVisual.coarse(template, config.CoarseMaxParts)
					visual = { Template = template, Parts = parts + 1, Coarse = coarse, CoarseParts = coarseParts + 1 } -- 투명 고정점도 예산에 센다.
					templates[entry.Id] = visual
				end
				visuals[vehicle] = visual
				table.insert(candidates, {
					Key = vehicle,
					Index = #candidates + 1,
					Distance = distance,
					Parts = visual.Parts,
					CoarseParts = visual.CoarseParts,
					Active = if active[vehicle] then active[vehicle].Mode else nil,
				})
			end
		end
		local selected = Lod.select(candidates, config)
		for vehicle, detail in active do
			if
				not selected[vehicle]
				or selected[vehicle] ~= detail.Mode
				or vehicle:GetAttribute("EquipmentVisualLength") ~= detail.Length
				or vehicle:GetAttribute("EquipmentVisualYaw") ~= detail.Yaw
				or vehicle:GetAttribute("EquipmentVisualRoll") ~= detail.Roll
				or vehicle:GetAttribute("EquipmentVisualPitch") ~= detail.Pitch
			then
				remove(vehicle)
			end
		end
		for vehicle, visual in visuals do
			local body = vehicle.PrimaryPart
			if selected[vehicle] and body and not active[vehicle] then
				add(vehicle, body, visual, selected[vehicle])
				if #active[vehicle].Rotors > 0 and not spinning[vehicle] then
					spinning[vehicle] = { Speed = 0, Angle = 0 }
				end
			end
		end
	end

	local elapsed = config.RefreshSeconds
	local anchors: { BasePart } = {}
	local frames: { CFrame } = {}
	CollectionService:GetInstanceRemovedSignal(Names.Tag.Vehicle):Connect(function(vehicle)
		if vehicle:IsA("Model") then
			remove(vehicle)
			spinning[vehicle] = nil
		end
	end)
	RunService.RenderStepped:Connect(function(dt)
		elapsed += dt
		if elapsed >= config.RefreshSeconds then
			elapsed = 0
			refresh()
		end
		for vehicle, rotor in spinning do
			local detail = active[vehicle]
			local hasVisual = detail and #detail.Rotors > 0
			local motor = rotor.Motor
			if not vehicle:IsDescendantOf(workspace) or (not hasVisual and (not motor or not motor.Parent)) then
				spinning[vehicle] = nil
				continue
			end
			local target = if vehicle:GetAttribute(Names.Attr.VehicleDriver) ~= nil then 1 else 0
			local change = dt / rotorConfig.SpinUpSeconds
			rotor.Speed += math.clamp(target - rotor.Speed, -change, change)
			rotor.Angle = (rotor.Angle + dt * rotor.Speed * rotorConfig.RevolutionsPerSecond * 2 * math.pi)
				% (2 * math.pi)
			if hasVisual and detail then
				for _, joint in detail.Rotors do
					joint.Motor.Transform = CFrame.fromAxisAngle(joint.Axis, rotor.Angle)
				end
			elseif motor then
				motor.Transform = CFrame.Angles(0, rotor.Angle, 0)
			end
		end
		table.clear(anchors)
		table.clear(frames)
		for vehicle, detail in active do
			if detail.Body.Parent == nil or vehicle.PrimaryPart ~= detail.Body then
				remove(vehicle)
			else
				if detail.Deployment then
					detail.Deployment:Apply(vehicle:GetAttribute("DeploymentProgress") or 0)
				end
				if detail.Rig then
					local targetYaw = vehicle:GetAttribute(Names.Attr.TurretYaw) or 0
					local targetPitch = vehicle:GetAttribute(Names.Attr.TurretPitch) or 0
					local rate = VehicleDynamics.turretRate(
						ctx.Config.VehicleDynamics,
						vehicle:GetAttribute(Names.Attr.VehicleId)
					) or ctx.Config.Projectile.Client.TurretTurnRate
					detail.TurretYaw = VehicleWeapon.approachAngle(detail.TurretYaw or targetYaw, targetYaw, rate * dt)
					local previous = detail.TurretPitch or targetPitch
					detail.TurretPitch = previous + math.clamp(targetPitch - previous, -rate * dt, rate * dt)
					detail.Rig:Apply(detail.TurretYaw, detail.TurretPitch)
				end
				local gear = vehicle:GetAttribute(ctx.Config.Helicopter.Gear.Attribute) ~= false
				if detail.Gear ~= gear then
					detail.Gear = gear
					EquipmentVisual.setGear(detail.Holder, gear)
				end
				table.insert(anchors, detail.Anchor)
				table.insert(frames, detail.Body.CFrame)
			end
		end
		if #anchors > 0 then
			workspace:BulkMoveTo(anchors, frames, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end)
end

return Controller
