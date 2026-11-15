--!nonstrict
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Design = require(ReplicatedStorage.Shared.Data.KaijuDesign)

local Segments = {}

function Segments.new(player)
	local valid = {}
	for _, row in Design do
		valid[row.Asset] = true
		if row.Texture then
			valid[row.Texture] = true
		end
	end
	local active, model
	local edits, boxes = {}, {}
	local mouse = player:GetMouse()
	local groups = {
		"Body",
		"Head",
		"Leg_L",
		"Leg_R",
		"Arm_L",
		"Arm_R",
		"Wing_L",
		"Wing_R",
		"Tail_",
		"Tendril_",
		"Ring_",
		"Cloth_",
	}
	local function stop()
		if active then
			active:Disconnect()
			active = nil
		end
		for _, box in boxes do
			box:Destroy()
		end
		table.clear(boxes)
	end
	local api = {}
	function api.toggle()
		if active then
			stop()
			return "괴수 부위 지정을 닫았습니다"
		end
		active = mouse.Button1Down:Connect(function()
			local part = mouse.Target
			local item = part and part:FindFirstAncestorOfClass("Model")
			while item and not valid[item.Name] do
				item = item:FindFirstAncestorOfClass("Model")
			end
			if not item then
				return
			end
			if item ~= model then
				for _, box in boxes do
					box:Destroy()
				end
				table.clear(boxes)
				table.clear(edits)
				model = item
			end
			local index = (edits[part.Name] or 0) % #groups + 1
			edits[part.Name] = index
			if not boxes[part] then
				local box = Instance.new("SelectionBox")
				box.Adornee = part
				box.Parent = part
				boxes[part] = box
			end
			boxes[part].Color3 = Color3.fromHSV(index / #groups, 1, 1)
			print("괴수 부위", part.Name, groups[index])
		end)
		return "괴수 부위를 클릭해 지정하세요"
	end
	function api.save()
		if not model or not next(edits) then
			return "먼저 괴수 부위를 선택하세요"
		end
		local ids = {}
		for id in edits do
			table.insert(ids, id)
		end
		table.sort(ids)
		local count, record = {}, {}
		for _, id in ids do
			local group = groups[edits[id]]
			count[group] = (count[group] or 0) + 1
			record[id] = if group == "Body" or group == "Head" then group else group .. count[group]
		end
		print("[CALIB] KAIJU " .. model.Name .. " " .. HttpService:JSONEncode(record))
		stop()
		return "괴수 부위 보정값을 Output에 저장했습니다"
	end
	return api
end

return Segments
