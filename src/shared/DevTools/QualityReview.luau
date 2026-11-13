--!nonstrict
local Review = {}

function Review.reasons(stats, settings)
	local reasons = {}
	if stats.Gray and not stats.Texture and not stats.Surface then
		table.insert(reasons, "무색")
	end
	if stats.Primitives / math.max(1, stats.Visible) >= settings.BlockFraction then
		table.insert(reasons, "블록 위주")
	end
	if stats.Visible < settings.LowParts and stats["Triangles"] and stats["Triangles"] < settings.LowTriangles then
		table.insert(reasons, "디테일 부족")
	end
	return reasons
end

function Review.queue(roster, appearances, flags)
	local uses = {}
	for _, equipment in roster do
		local id = appearances[equipment.Id]
		if id then
			uses[id] = uses[id] or {}
			table.insert(uses[id], equipment.Name)
		end
	end
	local queue = {}
	for _, equipment in roster do
		if uses[equipment.Id] then
			table.insert(queue, { Model = equipment, Uses = uses[equipment.Id], Reasons = flags[equipment.Id] or {} })
		end
	end
	table.sort(queue, function(a, b)
		local suspectA, suspectB = #a.Reasons > 0, #b.Reasons > 0
		if suspectA ~= suspectB then
			return suspectA
		end
		return a.Model.Id < b.Model.Id
	end)
	return queue
end

local choices = { Keep = true, Replace = true, Delete = true }
function Review.record(id, decision)
	if choices[decision] then
		return string.format("[REVIEW] %s %s", id, decision)
	end
	return nil
end

function Review.collect(contents, models, selected, file)
	local fixture = false
	for line in contents:gmatch("[^\r\n]+") do
		local time = line:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d+Z),")
		if line:match("%[FLog::CreatorOutput%]%s+%[REVIEW%-FIXTURE%] begin%s*$") then
			fixture = true
		elseif line:match("%[FLog::CreatorOutput%]%s+%[REVIEW%-FIXTURE%] end%s*$") then
			fixture = false
		end
		local id, decision = line:match("%[FLog::CreatorOutput%]%s+%[REVIEW%] (Eq_[%w_]+) (%a+)%s*$")
		if fixture or not time or not id or not models[id] or not choices[decision] then
			continue
		end
		local previous = selected[id]
		if not previous or time > previous.Time or (time == previous.Time and file >= previous.File) then
			selected[id] = { Decision = decision, Time = time, File = file }
		end
	end
end

function Review.collectPicks(contents, candidates, selected, file)
	local fixture = false
	for line in contents:gmatch("[^\r\n]+") do
		local time = line:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d+Z),")
		if line:match("%[FLog::CreatorOutput%]%s+%[PICK%-FIXTURE%] begin%s*$") then
			fixture = true
		elseif line:match("%[FLog::CreatorOutput%]%s+%[PICK%-FIXTURE%] end%s*$") then
			fixture = false
		end
		local id, decision, asset = line:match("%[FLog::CreatorOutput%]%s+%[PICK%] (Eq_[%w_]+) (%a+) (%S+)%s*$")
		if fixture or not time or not id or not candidates[id] then
			continue
		end
		local valid = decision == "None" and asset == "-"
		if decision == "Pick" then
			for _, option in candidates[id] do
				valid = valid or option.Asset == asset
			end
		end
		local previous = selected[id]
		if valid and (not previous or time > previous.Time or (time == previous.Time and file >= previous.File)) then
			selected[id] = { Decision = decision, Asset = asset, Time = time, File = file }
		end
	end
end

return Review
