--!strict
local Players = game:GetService("Players")
local Run = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Names = require(Shared.Names)
local Net = require(Shared.Net)
local Rules = require(Shared.Logic.FirePreparation)
local Janitor = require(Shared.Util.Janitor)
local Service = { Name = "VehiclePreparationService", Priority = 77 }
local janitor = Janitor.new()
local cfg = Config.FirePreparation
local vehicles: any
local held: { [Player]: any } = {}
local states: { [Model]: any } = {}
function Service.profile(model: Model): any
	return cfg.Vehicles[model:GetAttribute(Names.Attr.VehicleId)]
end
local function operator(player: Player): Model?
	local c = player.Character
	local h = if c then c:FindFirstChildOfClass("Humanoid") else nil
	local seat = if h then h.SeatPart else nil
	if not h or h.Health <= 0 or not seat or seat:GetAttribute(Names.Attr.VehicleSeatRole) ~= "Driver" then
		return nil
	end
	local model = vehicles.getVehicleOf(seat)
	local info = if model then vehicles.getVehicleInfo(model) else nil
	if not info or not info.Alive or not Service.profile(model) then
		return nil
	end
	return model
end
function Service.canFire(model: Model): boolean
	return Service.profile(model) == nil or model:GetAttribute("DeploymentState") == "Deployed"
end
function Service.input(player: Player, down: boolean)
	if down == false then
		held[player] = nil
		return
	end
	if held[player] then
		return
	end
	local model = operator(player)
	if model then
		held[player] = { Vehicle = model, At = os.clock(), Used = false }
	end
end
local function remove(model: Model)
	states[model] = nil
	for player, row in held do
		if row.Vehicle == model then
			held[player] = nil
		end
	end
end
function Service.Init(ctx: any)
	janitor:Cleanup()
	held, states = {}, {}
	vehicles = ctx.Services.VehicleService
	janitor:Add(Net.onServerEvent(Names.Remote.VehiclePrepare, Service.input, function(v)
		return type(v) == "boolean"
	end, function(v)
		return v == false
	end))
	janitor:Add(Players.PlayerRemoving:Connect(function(p)
		held[p] = nil
	end))
	janitor:Add(vehicles.Despawned:Connect(remove))
	janitor:Add(vehicles.Destroyed:Connect(remove))
	janitor:Add(Run.Heartbeat:Connect(function(dt)
		for player, row in held do
			local model = row.Vehicle
			if player.Parent ~= Players or operator(player) ~= model then
				held[player] = nil
				continue
			end
			if row.Used then
				continue
			end
			local root = model.PrimaryPart
			if not root or model:GetAttribute(Names.Attr.KaijuEmpUntil) then
				continue
			end
			local state = model:GetAttribute("DeploymentState") or "Stowed"
			local nextState, reason =
				Rules.transition(state, os.clock() - row.At, root.AssemblyLinearVelocity.Magnitude, cfg)
			if reason then
				row.Used = true
				model:SetAttribute("DeploymentNotice", reason)
			end
			if nextState then
				row.Used = true
				states[model] = states[model] or { Progress = 0, WasAnchored = root.Anchored }
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
				root.Anchored = true
				model:SetAttribute("DeploymentState", nextState)
				model:SetAttribute("DeploymentNotice", nil)
			end
		end
		for model, row in states do
			local root = model.PrimaryPart
			if not model.Parent or not root then
				remove(model)
				continue
			end
			local state = model:GetAttribute("DeploymentState") or "Stowed"
			local nextState, progress = Rules.step(state, row.Progress, dt, cfg)
			row.Progress = progress
			model:SetAttribute("DeploymentProgress", progress)
			if nextState ~= state then
				model:SetAttribute("DeploymentState", nextState)
				if nextState == "Stowed" then
					root.Anchored = row.WasAnchored
					if not root.Anchored then
						local driver = model:GetAttribute(Names.Attr.VehicleDriver)
						local player = if type(driver) == "number" then Players:GetPlayerByUserId(driver) else nil
						pcall(function()
							root:SetNetworkOwner(player)
						end)
					end
					states[model] = nil
				end
			end
		end
	end))
end
return Service
