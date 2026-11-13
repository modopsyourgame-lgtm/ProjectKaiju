--!nonstrict
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local settings = Config.Debug.DevTools.Calibration

local Calibration = {}

function Calibration.new(player)
	local active
	local render
	local function stop()
		if render then
			render:Disconnect()
			render = nil
		end
		if active then
			active.Vehicle:SetAttribute("EquipmentVisualLength", active.PreviousLength)
			active.Vehicle:SetAttribute("EquipmentVisualYaw", active.PreviousYaw)
			if active.Marker then
				active.Marker:Destroy()
			end
			active = nil
		end
	end
	local function show()
		local body = active.Vehicle.PrimaryPart
		if body == nil or active.Vehicle.Parent == nil then
			stop()
			return
		end
		if active.Marker then
			active.Marker.CFrame = body.CFrame * CFrame.new(active.Positions[active.Seats[active.Index]])
		end
	end
	local function selectVehicle()
		local character = player.Character
		local origin = character and character:GetPivot().Position
		local nearest, distance = nil, math.huge
		if origin then
			for _, model in CollectionService:GetTagged(Names.Tag.Vehicle) do
				if
					model:IsA("Model")
					and model.PrimaryPart
					and model:GetAttribute(Names.Attr.OwnerUserId) == player.UserId
					and type(model:GetAttribute(Names.Attr.EquipmentAppearance)) == "string"
				then
					local delta = (model.PrimaryPart.Position - origin).Magnitude
					if delta < distance then
						nearest, distance = model, delta
					end
				end
			end
		end
		return nearest
	end
	local function begin()
		local vehicle = selectVehicle()
		if not vehicle then
			return "가까운 곳에 실제 외형이 있는 내 장비를 소환하세요"
		end
		local body = vehicle.PrimaryPart
		local id = vehicle:GetAttribute(Names.Attr.EquipmentAppearance)
		local seats, positions = {}, {}
		local marker
		if vehicle:GetAttribute(Names.Attr.VehicleHideOccupants) ~= true then
			for _, item in vehicle:GetDescendants() do
				if item:IsA("Seat") or item:IsA("VehicleSeat") then
					table.insert(seats, item.Name)
					positions[item.Name] = body.CFrame:PointToObjectSpace(item.Position)
				end
			end
			table.sort(seats)
			if #seats == 0 then
				return "좌석이 없습니다"
			end
			marker = Instance.new("Part")
			marker.Name = "EquipmentCalibrationSeat"
			marker.Shape = Enum.PartType.Ball
			marker.Size = Vector3.one * settings.MarkerSize
			marker.Color = Color3.fromRGB(70, 197, 255)
			marker.Anchored = true
			marker.CanCollide = false
			marker.CanTouch = false
			marker.CanQuery = false
			local highlight = Instance.new("Highlight")
			highlight.FillColor = marker.Color
			highlight.OutlineColor = marker.Color
			highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			highlight.Parent = marker
			marker.Parent = workspace
		end
		local saved = Config.EquipmentDimensions.Corrections[id]
		local previousLength = vehicle:GetAttribute("EquipmentVisualLength")
		local previousYaw = vehicle:GetAttribute("EquipmentVisualYaw")
		local startingScale = if saved then saved.Scale or 1 else 1
		active = {
			Vehicle = vehicle,
			Id = id,
			Seats = seats,
			Positions = positions,
			Index = table.find(seats, "SeatDriver") or 1,
			Changed = table.clone(if marker and saved then saved.Seats or {} else {}),
			PreviousLength = previousLength,
			PreviousYaw = previousYaw,
			Marker = marker,
			Length = (previousLength or body.Size.Z) / startingScale,
			Scale = startingScale,
			Yaw = previousYaw or 0,
		}
		show()
		render = RunService.RenderStepped:Connect(show)
		return if marker then id .. " · " .. seats[active.Index] else id .. " · 회전 및 크기"
	end
	local api = { stop = stop }
	function api.toggle()
		if active then
			stop()
			return "장비 보정 종료"
		end
		return begin()
	end
	function api.rotate()
		if not active then
			return "장비 보정을 먼저 여세요"
		end
		active.Yaw = (active.Yaw + 90) % 360
		active.Vehicle:SetAttribute("EquipmentVisualYaw", active.Yaw)
		return string.format("외형 회전 %d°", active.Yaw)
	end
	function api.scale(direction)
		if not active then
			return "장비 보정을 먼저 여세요"
		end
		active.Scale = math.clamp(active.Scale + direction * settings.ScaleStep, settings.MinScale, settings.MaxScale)
		active.Vehicle:SetAttribute("EquipmentVisualLength", active.Length * active.Scale)
		return string.format("외형 배율 %.2f", active.Scale)
	end
	function api.seat()
		if not active then
			return "장비 보정을 먼저 여세요"
		end
		if not active.Marker then
			return "밀폐 장비는 좌석 보정이 필요 없습니다"
		end
		active.Index = active.Index % #active.Seats + 1
		show()
		return active.Seats[active.Index]
	end
	function api.move(key)
		if not active or not active.Marker then
			return false
		end
		local deltas = {
			Left = Vector3.new(-1, 0, 0),
			Right = Vector3.new(1, 0, 0),
			Up = Vector3.new(0, 0, -1),
			Down = Vector3.new(0, 0, 1),
			PageUp = Vector3.new(0, 1, 0),
			PageDown = Vector3.new(0, -1, 0),
		}
		local delta = deltas[key]
		if not delta then
			return false
		end
		local name = active.Seats[active.Index]
		local position = active.Positions[name] + delta * settings.SeatStep
		active.Positions[name] = position
		active.Changed[name] = { position.X, position.Y, position.Z }
		show()
		return true, string.format("%s  %.2f, %.2f, %.2f", name, position.X, position.Y, position.Z)
	end
	function api.save()
		if not active then
			return "장비 보정을 먼저 여세요"
		end
		local names = {}
		for name in active.Changed do
			table.insert(names, name)
		end
		table.sort(names)
		local lines =
			{ string.format("[%q] = { Yaw = %d, Scale = %.3f, Seats = {", active.Id, active.Yaw, active.Scale) }
		for _, name in names do
			local xyz = active.Changed[name]
			table.insert(lines, string.format("  [%q] = { %.3f, %.3f, %.3f },", name, xyz[1], xyz[2], xyz[3]))
		end
		table.insert(lines, "} },")
		print("[EQ_CALIBRATION] " .. table.concat(lines, "\n"))
		return "Output에 보정값을 출력했습니다"
	end
	return api
end

return Calibration
