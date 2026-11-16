--!nonstrict
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Equipment = require(Shared:WaitForChild("EquipmentData"))
local Visual = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentVisual"))
local Roster = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentRoster"))
local DevTools = Shared:WaitForChild("DevTools")
local Review = require(DevTools:WaitForChild("QualityReview"))
local Flags = require(DevTools:WaitForChild("EquipmentQualityFlags"))
local Candidates = require(DevTools:WaitForChild("EquipmentCandidates"))
local CandidateModels = DevTools:WaitForChild("CandidateModels")
local Stage = require(script.Parent:WaitForChild("TourStage"))
local Rotation = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentRotation"))
local turnStep = Config.Debug.DevTools.Calibration.Tour.ReviewTurnDegrees
local QualityTour = {}

function QualityTour.new(player, update, hudHeight)
	local queue = Review.queue(Roster, Equipment.Appearances, Flags)
	local index = 1
	local comparison = {}
	for _, row in queue do
		if Candidates[row.Model.Id] then
			table.insert(comparison, row)
		end
	end
	local compareIndex, candidateIndex = 1, 1
	local comparing = false
	local preview, restore, watch
	local originalPivot, frame, angle
	local setFreeCamera
	local api = {}

	local function clear()
		if watch then
			watch:Disconnect()
			watch = nil
		end
		if restore then
			restore()
			restore = nil
		end
		setFreeCamera = nil
		if preview then
			preview:Destroy()
			preview = nil
		end
	end

	function api.stop(message)
		clear()
		update(nil, nil, nil, message)
	end

	local function show()
		local character = player.Character
		if not character then
			return "캐릭터가 준비되면 다시 시도하세요"
		end
		local entries = if comparing then comparison else queue
		local current = if comparing then compareIndex else index
		local entry = entries[current]
		if not entry then
			if comparing then
				compareIndex, candidateIndex = 1, 1
				return "후보 비교를 마쳤습니다"
			end
			index = 1
			return "품질 검토를 마쳤습니다"
		end
		local model = entry.Model
		local options = comparing and Candidates[model.Id]
		local candidate = options and options[candidateIndex]
		local template = if candidate
			then CandidateModels:FindFirstChild(candidate.Model)
			else Visual.template(model.Group, model.Id)
		if not template then
			return "외형을 불러오는 중입니다. 다시 시도하세요"
		end
		clear()
		local correction = candidate or Config.EquipmentCorrections[model.Id] or {}
		local yaw = correction.Yaw or Equipment.VisualYaws[model.Id] or 0
		local roll, pitch = correction.Roll or 0, correction.Pitch or 0
		local stage, _, size = Stage.create(character, model.Id, template, yaw, roll, pitch, false)
		preview = stage
		Visual.attach(
			template,
			stage,
			stage.PrimaryPart,
			size.Z,
			yaw,
			roll,
			pitch,
			-size.Y / 2,
			stage:GetAttribute("EquipmentVisualSize")
		)
		originalPivot, angle = stage:GetPivot(), 0
		frame, restore, setFreeCamera = Stage.camera(stage, hudHeight)
		frame()
		watch = RunService.RenderStepped:Connect(function()
			if player.Character ~= character or not character.Parent then
				api.stop()
			end
		end)
		update(entry, current, #entries, nil, candidate, candidateIndex, if options then #options else nil)
		return nil
	end

	function api.start(compare)
		comparing = compare == true
		return show()
	end

	function api.rotate(direction)
		if preview then
			angle = Rotation.advance(angle, direction * turnStep)
			preview:PivotTo(originalPivot * CFrame.Angles(0, math.rad(angle), 0))
			frame()
		end
	end
	function api.setFreeCamera(enabled)
		if setFreeCamera then
			setFreeCamera(enabled)
		end
	end

	function api.decide(decision)
		if not preview then
			return
		end
		if comparing then
			local id = comparison[compareIndex].Model.Id
			local options = Candidates[id]
			if decision == "Next" then
				candidateIndex = candidateIndex % #options + 1
			elseif decision == "Pick" or decision == "None" then
				local asset = if decision == "Pick" then options[candidateIndex].Asset else "-"
				print(string.format("[PICK] %s %s %s", id, decision, asset))
				compareIndex += 1
				candidateIndex = 1
			else
				return
			end
			local message = show()
			if message then
				api.stop(message)
			end
			return
		end
		local record = Review.record(queue[index].Model.Id, decision)
		if not record then
			return
		end
		print(record)
		index += 1
		local message = show()
		if message then
			api.stop(message)
		end
	end

	return api
end

return QualityTour
