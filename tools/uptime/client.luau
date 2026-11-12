if not game:GetService("RunService"):IsStudio() then
	return
end
local R = game:GetService("ReplicatedStorage")
local Net = require(R.Shared.Net)
local Tags = game:GetService("CollectionService")
local bus = R:WaitForChild("UptimeSoak")
local function prompt(tag, key, seat)
	local deadline = os.clock() + 5
	repeat
		for _, obj in Tags:GetTagged(tag) do
			if obj:GetAttribute(key) then
				local holder = seat and obj:FindFirstChild("SeatDriver") or obj
				local item = holder and holder:FindFirstChildWhichIsA("ProximityPrompt")
				if item then
					item:InputHoldBegin()
					task.wait(item.HoldDuration + 0.12)
					item:InputHoldEnd()
					return true
				end
			end
		end
		task.wait(0.08)
	until os.clock() > deadline
	error("missing prompt " .. key)
end
local actions = {
	faction = function(name)
		local ok, code = Net.invokeServer("Faction.Select", name)
		assert(ok, tostring(code))
		return code
	end,
	seat = function(key)
		return prompt("Vehicle", key, true)
	end,
	farm = function()
		return prompt("FarmSite", "SoakFarm", false)
	end,
	lock = function(id)
		Net.fireServer("Radar.Lock", id)
		return true
	end,
}
bus.OnClientEvent:Connect(function(ticket, action, ...)
	if action == "leave" then
		game:GetService("StudioTestService"):LeaveTest()
		return
	end
	local ok, value = pcall(actions[action], ...)
	bus:FireServer(ticket, ok, value)
end)
