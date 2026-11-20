--!nonstrict
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local EquipmentData = require(Shared:WaitForChild("EquipmentData"))
local EquipmentVisual = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentVisual"))
local Rig = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentRig"))
local Names = require(Shared:WaitForChild("Names"))
local Roster = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentRoster"))
local AutoYaw = EquipmentData.VisualYaws
local Grip = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentGrip"))
local GripData = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentGrips"))
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local CalibrationLog = require(Shared:WaitForChild("Logic"):WaitForChild("CalibrationLog"))
local Launcher = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentLauncher"))
local TurretEditor = require(script.Parent:WaitForChild("TurretEditor"))
local TourStage = require(script.Parent:WaitForChild("TourStage"))
local settings = Config.Debug.DevTools.Calibration

local Rotation = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentRotation"))
local Calibration = {}

local function supportsTurret(id)
	local entry = EquipmentData.ById[id]
	return entry ~= nil
		and Config.EquipmentRig.Groups[entry.Group] == true
		and not table.find(Config.EquipmentRig.NoTurret, id)
end

-- D-391: 미사일 발사 차량은 포탑 대신 발사관을 지정한다(포신처럼 부품을 눌러 빨강으로 표시).
local function isLauncher(id)
	local entry = EquipmentData.ById[id]
	return entry ~= nil and entry.Group == "Launcher"
end

-- 발사관 편집기의 처음 값: 이번 플레이에서 저장한 값 → 저장된 보정 → 기존 고정 설정
local function savedLauncher(id, sessionValues)
	local saved = (sessionValues[id] or {}).Launcher or (Config.EquipmentCorrections[id] or {}).Launcher
	if saved then
		return saved
	end
	local fixed = Config.FirePreparation.Visuals[id]
	return fixed and fixed.Launcher or nil
end

function Calibration.new(player, updateTour, tourHudHeight, onTurretTourEnded)
	local directionQueue =
		Equipment.calibrationQueue(Roster, EquipmentData.Appearances, AutoYaw, Config.EquipmentCorrections, GripData)
	local queue = directionQueue
	local turretTour = false
	local sessionValues = {}
	local function launcherInitial(id)
		if not isLauncher(id) then
			return nil
		end
		return { Groups = {}, Launcher = savedLauncher(id, sessionValues) }
	end
	local index
	local active
	local function angles()
		return if active
			then string.format(
				"외형 회전 수평 %d° · 롤 %d° · 피치 %d°",
				active.Yaw,
				active.Roll,
				active.Pitch
			)
			else ""
	end
	local function showTour(message)
		if updateTour then
			local entry = not turretTour and index and queue[index] or nil
			updateTour(
				entry,
				index,
				#queue,
				entry and sessionValues[entry.Model.Id] ~= nil,
				angles() .. (if message then " · " .. message else "")
			)
		end
	end
	local editor
	local function stopEditor()
		if editor then
			if active then
				active.EditedRig = editor:Values()
			end
			editor:Destroy()
			editor = nil
		end
	end
	local render
	local function gripMarker()
		local marker = Instance.new("Part")
		marker.Name = "EquipmentCalibrationGrip"
		marker.Shape = Enum.PartType.Ball
		marker.Size = Vector3.one * Config.EquipmentGrip.MarkerSize
		marker.Color = Color3.fromRGB(table.unpack(Config.EquipmentGrip.MarkerColor))
		marker.Anchored, marker.CanCollide, marker.CanTouch, marker.CanQuery = true, false, false, false
		return marker
	end
	local function updateGrip()
		if not active or not active.GripMarker then
			return
		end
		local point =
			Grip.localPoint(active.Id, active.Length * active.Scale, active.Yaw, active.Grip, active.Roll, active.Pitch)
		active.GripMarker.CFrame = active.Preview.PrimaryPart.CFrame * CFrame.new(point)
			+ Vector3.yAxis * (active.GripLift or 0)
	end
	local function clearPreview()
		stopEditor()
		if render then
			render:Disconnect()
			render = nil
		end
		if active and active.Hidden then
			for p, previous in active.Hidden do
				if p.Parent then
					p.LocalTransparencyModifier = previous
				end
			end
		end
		if active and active.Preview then
			if active.RestoreCamera then
				active.RestoreCamera()
			end
			active.Preview:Destroy()
		elseif active then
			active.Vehicle:SetAttribute("EquipmentVisualLength", active.PreviousLength)
			active.Vehicle:SetAttribute("EquipmentVisualYaw", active.PreviousYaw)
			active.Vehicle:SetAttribute("EquipmentVisualRoll", active.PreviousRoll)
			active.Vehicle:SetAttribute("EquipmentVisualPitch", active.PreviousPitch)
			if active.Marker then
				active.Marker:Destroy()
			end
		end
		active = nil
	end
	local function stop()
		clearPreview()
		index = nil
		local endedTurretTour = turretTour
		turretTour = false
		queue = directionQueue
		showTour()
		if endedTurretTour and onTurretTourEnded then
			onTurretTourEnded()
		end
	end
	local function show()
		if active.Preview then
			return
		end
		local body = active.Vehicle.PrimaryPart
		if body == nil or active.Vehicle.Parent == nil then
			stop()
			return
		end
		if active.Marker then
			active.Marker.CFrame = body.CFrame * CFrame.new(active.Positions[active.Seats[active.Index]])
		end
	end
	local function selectVehicle(eligible)
		local character = player.Character
		local origin = character and character:GetPivot().Position
		local nearest, distance = nil, settings.SelectionDistance
		if origin then
			for _, model in CollectionService:GetTagged(Names.Tag.Vehicle) do
				if
					model:IsA("Model")
					and model.PrimaryPart
					and model:GetAttribute(Names.Attr.OwnerUserId) == player.UserId
					and type(model:GetAttribute(Names.Attr.EquipmentAppearance)) == "string"
					and (not eligible or eligible(model:GetAttribute(Names.Attr.EquipmentAppearance)))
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
	local function refreshPreview()
		if not active.Preview then
			return
		end
		local previous = active.Preview:FindFirstChild("EquipmentVisual")
		if previous then
			previous:Destroy()
		end
		local skin = EquipmentVisual.attach(
			active.Template,
			active.Preview,
			active.Preview.PrimaryPart,
			active.Length * active.Scale,
			active.Yaw,
			active.Roll,
			active.Pitch,
			if active.Floor then active.Preview.PrimaryPart.CFrame:PointToObjectSpace(active.Floor.Position).Y else nil,
			active.Preview:GetAttribute("EquipmentVisualSize")
		)
		active.GripLift = skin:GetAttribute("EquipmentVisualLift") or 0
		updateGrip()
		if active.FrameCamera then
			active.FrameCamera()
		end
	end
	local function startRifle(character)
		if not character then
			return nil
		end
		local held, source, template
		for _, child in character:GetChildren() do
			if child.Name == Names.Child.HeldWeapon and child:IsA("Model") and child.PrimaryPart then
				local candidate = child:GetAttribute(Names.Attr.EquipmentAppearance)
				local entry = candidate and EquipmentData.ById[candidate]
				local visual = entry and EquipmentVisual.template(entry.Group, candidate)
				if visual then
					held, source, template = child, candidate, visual
					break
				end
			end
		end
		if not held then
			return nil
		end
		local preview = Instance.new("Model")
		preview.Name = "CalibrationPreview"
		local root = Instance.new("Part")
		root.Anchored, root.CanCollide, root.CanTouch, root.CanQuery = true, false, false, false
		root.Transparency = 1
		root.CFrame = held.PrimaryPart.CFrame * CFrame.new(0, settings.RiflePreviewHeight, 0)
		root.Parent = preview
		preview.PrimaryPart = root
		local saved = Config.EquipmentCorrections[source]
		local scale = if saved then saved.Scale or 1 else 1
		active = {
			EditedRig = nil,
			Grip = table.clone(Grip.point(source)),
			GripMarker = gripMarker(),
			Hidden = {},
			Character = character,
			Held = held,
			Preview = preview,
			Template = template,
			Id = source,
			Length = (held:GetAttribute("EquipmentVisualLength") or held.PrimaryPart.Size.Z) / scale,
			Scale = scale,
			Yaw = held:GetAttribute("EquipmentVisualYaw") or 0,
			Roll = held:GetAttribute("EquipmentVisualRoll") or 0,
			Pitch = held:GetAttribute("EquipmentVisualPitch") or 0,
		}
		active.GripMarker.Parent = preview
		for _, p in held:GetDescendants() do
			if p:IsA("BasePart") then
				active.Hidden[p] = p.LocalTransparencyModifier
				p.LocalTransparencyModifier = 1
			end
		end
		refreshPreview()
		preview.Parent = Workspace
		render = RunService.RenderStepped:Connect(function()
			if
				active.Character ~= player.Character
				or active.Held.Parent ~= active.Character
				or not active.Held.PrimaryPart
			then
				stop()
				return
			end
			local originalPoint = Grip.localPoint(
				active.Id,
				active.Held:GetAttribute("EquipmentVisualLength"),
				active.Held:GetAttribute("EquipmentVisualYaw") or 0,
				nil,
				active.Held:GetAttribute("EquipmentVisualRoll"),
				active.Held:GetAttribute("EquipmentVisualPitch")
			)
			local point = Grip.localPoint(
				active.Id,
				active.Length * active.Scale,
				active.Yaw,
				active.Grip,
				active.Roll,
				active.Pitch
			)
			root.CFrame = active.Held.PrimaryPart.CFrame * CFrame.new(originalPoint) * CFrame.new(-point)
			updateGrip()
		end)
		return source .. " · 소총 미리보기"
	end

	local function begin(vehicle)
		vehicle = vehicle or selectVehicle()
		if not vehicle then
			local rifle = startRifle(player.Character)
			if rifle then
				return rifle
			end
		end
		if not vehicle then
			return "실제 외형 장비를 소환하거나 군 소총을 장착하세요"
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
		local saved = Config.EquipmentCorrections[id]
		local previousLength = vehicle:GetAttribute("EquipmentVisualLength")
		local previousYaw = vehicle:GetAttribute("EquipmentVisualYaw")
		local startingScale = if saved then saved.Scale or 1 else 1
		active = {
			EditedRig = nil,
			Vehicle = vehicle,
			Id = id,
			Seats = seats,
			Positions = positions,
			Index = table.find(seats, "SeatDriver") or 1,
			Changed = table.clone(if marker and saved then saved.Seats or {} else {}),
			PreviousLength = previousLength,
			PreviousYaw = previousYaw,
			PreviousRoll = vehicle:GetAttribute("EquipmentVisualRoll"),
			PreviousPitch = vehicle:GetAttribute("EquipmentVisualPitch"),
			Marker = marker,
			Length = (previousLength or body.Size.Z) / startingScale,
			Scale = startingScale,
			Yaw = previousYaw or 0,
			Roll = vehicle:GetAttribute("EquipmentVisualRoll") or 0,
			Pitch = vehicle:GetAttribute("EquipmentVisualPitch") or 0,
		}
		show()
		render = RunService.RenderStepped:Connect(show)
		return if marker then id .. " · " .. seats[active.Index] else id .. " · 회전 및 크기"
	end
	local function previewAt(target)
		local entry = queue[target]
		local character = player.Character
		if not entry or not character then
			return "캐릭터가 준비되면 다시 시도하세요"
		end
		local model = entry.Model
		local template = EquipmentVisual.template(model.Group, model.Id)
		if not template then
			showTour("외형을 불러오는 중입니다. 다시 시도하세요")
			return "외형을 불러오는 중입니다. 다시 시도하세요"
		end
		local original = Config.EquipmentCorrections[model.Id]
		local values = sessionValues[model.Id] or original or Config.EquipmentRotationPresets[model.Id]
		local yaw = values and values.Yaw or AutoYaw[model.Id] or 0
		local roll, pitch = values and values.Roll or 0, values and values.Pitch or 0
		clearPreview()
		local preview, floor, size = TourStage.create(character, model.Id, template, yaw, roll, pitch)
		local frameCamera, restoreCamera, setFreeCamera =
			TourStage.camera(preview, tourHudHeight or settings.Tour.HeaderHeight)
		index = target
		active = {
			Grip = if model.Group == "Rifle"
				then table.clone((values and values.Grip) or Grip.point(model.Id))
				else nil,
			GripLift = 0,
			GripMarker = if model.Group == "Rifle" then gripMarker() else nil,
			EditedRig = values and values.Rig,
			Preview = preview,
			Template = template,
			Id = model.Id,
			Floor = floor,
			Length = size.Z / (original and original.Scale or 1),
			Scale = values and values.Scale or 1,
			Yaw = yaw,
			Roll = roll,
			Pitch = pitch,
			FrameCamera = frameCamera,
			RestoreCamera = restoreCamera,
			SetFreeCamera = setFreeCamera,
		}
		if active.GripMarker then
			active.GripMarker.Parent = preview
		end
		refreshPreview()
		render = RunService.RenderStepped:Connect(function()
			if player.Character ~= character or character.Parent == nil then
				stop()
			end
		end)
		showTour()
		return model.Name .. " · " .. angles(), true
	end

	local api = {
		stop = stop,
		isActive = function()
			return active ~= nil
		end,
	}
	function api.setFreeCamera(enabled)
		if active and active.SetFreeCamera then
			active.SetFreeCamera(enabled)
		end
	end
	function api.startTour()
		if index then
			stop()
			return "순회 모드를 종료했습니다"
		end
		if #queue == 0 then
			return "직접 보정할 모델이 없습니다"
		end
		return previewAt(1)
	end

	function api.stepTour(direction)
		if not index then
			return nil
		end
		local target = index + direction
		if target < 1 or target > #queue then
			if turretTour then
				if target < 1 then
					return "첫 장비입니다"
				end
				stop()
				return "포탑 보정 순회를 마쳤습니다"
			end
			showTour(if target < 1 then "첫 모델입니다" else "마지막 모델입니다")
			return nil
		end
		local message, opened = previewAt(target)
		if turretTour then
			return if opened then api.turret() else message
		end
		return nil
	end
	function api.toggle()
		if active then
			stop()
			return "장비 보정 종료"
		end
		local message = begin()
		return message .. (if active then " · " .. angles() else "")
	end
	function api.rotate(keyboard, axis, delta)
		if keyboard and not active then
			return nil
		end
		if not active then
			return "장비 보정을 먼저 여세요"
		end
		stopEditor()
		axis = axis or "Yaw"
		if axis ~= "Yaw" and axis ~= "Roll" and axis ~= "Pitch" then
			return nil
		end
		active[axis] = Rotation.advance(active[axis], delta or settings.RotationStep)
		if active.Preview then
			refreshPreview()
		else
			active.Vehicle:SetAttribute("EquipmentVisual" .. axis, active[axis])
		end
		showTour()
		return angles()
	end
	function api.scale(direction, keyboard)
		if keyboard and not active then
			return nil
		end
		if not active then
			return "장비 보정을 먼저 여세요"
		end
		stopEditor()
		active.Scale = math.clamp(active.Scale + direction * settings.ScaleStep, settings.MinScale, settings.MaxScale)
		if active.Preview then
			refreshPreview()
		else
			active.Vehicle:SetAttribute("EquipmentVisualLength", active.Length * active.Scale)
		end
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
		if not active or (not active.Marker and not active.GripMarker) then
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
		if active.Grip then
			local vector = Vector3.new(table.unpack(active.Grip)) + delta * Config.EquipmentGrip.Step
			local limit = Config.EquipmentGrip.MaxOffset
			active.Grip = {
				math.clamp(vector.X, -limit, limit),
				math.clamp(vector.Y, -limit, limit),
				math.clamp(vector.Z, -limit, limit),
			}
			updateGrip()
			return true, string.format("손잡이 %.3f, %.3f, %.3f", table.unpack(active.Grip))
		end
		local name = active.Seats[active.Index]
		local position = active.Positions[name] + delta * settings.SeatStep
		active.Positions[name] = position
		active.Changed[name] = { position.X, position.Y, position.Z }
		show()
		return true, string.format("%s  %.2f, %.2f, %.2f", name, position.X, position.Y, position.Z)
	end
	function api.turret()
		if editor then
			stopEditor()
			return "포탑 지정 종료"
		end
		local function supported(id)
			return supportsTurret(id) or isLauncher(id)
		end
		if not active or not supported(active.Id) then
			local vehicle = selectVehicle(supported)
			if not vehicle then
				return "외형이 있는 전차·장갑차·자주포·함선·미사일 발사 차량을 소환하고 가까이 가세요"
			end
			stop()
			local message = begin(vehicle)
			if not active then
				return message
			end
		end
		local skin, anchor
		if active.Preview then
			skin = active.Preview:FindFirstChild("EquipmentVisual")
			anchor = active.Preview.PrimaryPart
		else
			local details = Workspace:FindFirstChild("EquipmentVehicleDetails")
			if details then
				for _, holder in details:GetChildren() do
					local source = holder:FindFirstChild("SourceVehicle")
					if source and source.Value == active.Vehicle then
						skin = holder:FindFirstChild("EquipmentVisual")
						anchor = holder:FindFirstChild("DetailOrigin")
						break
					end
				end
			end
		end
		if not skin or not anchor then
			return "가까운 거리에서 상세 외형이 표시될 때 다시 시도하세요"
		end
		local entry = EquipmentData.ById[active.Id]
		local template = EquipmentVisual.template(entry.Group, active.Id)
		if not template then
			return "장비 외형을 불러오는 중입니다. 다시 시도하세요"
		end
		editor = TurretEditor.new(
			template,
			skin,
			anchor,
			active.Id,
			active.Length * active.Scale,
			active.Yaw,
			active.EditedRig or (sessionValues[active.Id] or {}).Rig or launcherInitial(active.Id),
			active.Roll,
			active.Pitch,
			isLauncher(active.Id)
		)
		return editor:Status()
	end
	function api.isTurretTour()
		return turretTour
	end
	function api.isTurretEditing()
		return editor ~= nil
	end
	function api.turretProgress()
		if not turretTour or not index then
			return nil
		end
		local entry = queue[index]
		return string.format("%s · %d/%d · %s", entry.Model.Name, index, #queue, table.concat(entry.Uses, ", "))
	end
	function api.startTurretTour()
		stop()
		local pending = Equipment.turretCalibrationQueue(Roster, EquipmentData.Appearances, function(entry)
			local vehicle = EquipmentData.Vehicles.Info[entry.Id]
			return supportsTurret(entry.Id) and vehicle ~= nil and vehicle.TurretPart ~= nil
		end, function(modelId)
			local saved = sessionValues[modelId]
			return if saved and saved.Rig then saved.Rig else Rig.definition(modelId)
		end)
		if #pending == 0 then
			return "포신 보정이 남은 외형이 없습니다"
		end
		queue, turretTour = pending, true
		local message, opened = previewAt(1)
		if not opened then
			stop()
			return message
		end
		return api.turret()
	end
	function api.turretMode()
		return if editor then editor:NextMode() else "포탑 지정을 먼저 여세요"
	end
	function api.turretGroup()
		return if editor then editor:NextGroup() else "포탑 지정을 먼저 여세요"
	end
	function api.turretPreview()
		return if editor then editor:Preview() else "포탑 지정을 먼저 여세요"
	end
	function api.turretClick(position)
		if editor then
			editor:Click(position)
			return editor:Status()
		end
		return nil
	end
	function api.turretPick(partId, point)
		return editor and editor:Pick(partId, point)
	end
	function api.save()
		if not active then
			return CalibrationLog.refusedMessage("장비 보정을 먼저 여세요")
		end
		local values = {
			Grip = active.Grip,
			Yaw = active.Yaw,
			Roll = active.Roll,
			Pitch = active.Pitch,
			Scale = tonumber(string.format("%.3f", active.Scale)),
		}
		values.Rig = if editor
			then editor:Values()
			else active.EditedRig or (sessionValues[active.Id] or Config.EquipmentCorrections[active.Id] or {}).Rig
		if isLauncher(active.Id) then
			-- 발사관 지정: Rig 대신 Launcher(부품 ID 목록)와 전개 각도를 저장한다
			local edited = values.Rig
			values.Rig = nil
			values.Launcher = edited and edited.Launcher or savedLauncher(active.Id, sessionValues)
			if not values.Launcher or #values.Launcher == 0 then
				local reason = "발사관 부품을 눌러 빨간색으로 지정한 뒤 저장하세요"
				print(CalibrationLog.skipLine(active.Id, reason))
				return CalibrationLog.refusedMessage(reason)
			end
			values.LauncherPitch = Launcher.pitchFor(active.Id)
		end
		if turretTour and not Equipment.hasPrimaryBarrel(values.Rig) then
			-- D-390: 거부된 저장은 화면에서 곧 사라지는 문구뿐이라 '저장했는데 기록이 없다'로 보였다. Output 에도 남긴다.
			local reason =
				"첫 번째 포탑의 포신을 빨간색으로 지정한 뒤 저장하세요(포신이 없는 장비는 다음 장비로 넘어가세요)"
			print(CalibrationLog.skipLine(active.Id, reason))
			return CalibrationLog.refusedMessage(reason)
		end
		if active.Marker then
			values.Seats = active.Changed
		end
		if not turretTour then
			stopEditor()
		end
		print("[CALIB] " .. active.Id .. " " .. HttpService:JSONEncode(values))
		sessionValues[active.Id] = values
		local saved = CalibrationLog.savedMessage(active.Id, values)
		if index then
			showTour()
			return saved .. "\n" .. api.stepTour(1)
		end
		return saved
	end
	return api
end

return Calibration
