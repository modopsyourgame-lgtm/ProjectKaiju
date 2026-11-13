--!strict
-- 모델의 실제 파트 경계만 분석한다. 원본 메시 내부를 임의로 쪼개지 않는다.
local Rig = {}
local function center(p: any): { number }
	return { (p.Lo[1] + p.Hi[1]) / 2, (p.Lo[2] + p.Hi[2]) / 2, (p.Lo[3] + p.Hi[3]) / 2 }
end
local function dimensions(p: any): { number }
	return { p.Hi[1] - p.Lo[1], p.Hi[2] - p.Lo[2], p.Hi[3] - p.Lo[3] }
end
function Rig.infer(parts: { any }, bounds: any, cfg: any): (any?, string)
	if #parts < 2 then
		return nil, "단일 메시: 원본 포탑·포신 분리 필요"
	end
	local size = dimensions(bounds)
	local axis = if size[1] > size[3] then 1 else 3
	local cross = if axis == 1 then 3 else 1
	local length, width = size[axis], size[cross]
	local groups, used = {}, {}
	for _, barrel in parts do
		local name = string.lower(barrel.Name)
		local bsize, bcenter = dimensions(barrel), center(barrel)
		local thin = bsize[axis] >= math.max(bsize[cross], bsize[2]) * cfg.BarrelRatio
		local named = name:find("barrel", 1, true) or name:find("cannon", 1, true) or name:find("gun", 1, true)
		if
			not thin
			or bsize[axis] < length * cfg.BarrelMinLength
			or bsize[axis] > length * cfg.BarrelMaxLength
			or bsize[cross] > width * cfg.BarrelMaxWidth
			or bcenter[2] < bounds.Lo[2] + size[2] * cfg.AboveHull
		then
			continue
		end
		if math.abs(bcenter[cross] - (bounds.Lo[cross] + bounds.Hi[cross]) / 2) > width * cfg.CenterLane then
			continue
		end
		local root = table.clone(bcenter)
		local middle = (bounds.Lo[axis] + bounds.Hi[axis]) / 2
		root[axis] = if bcenter[axis] < middle then barrel.Hi[axis] else barrel.Lo[axis]
		local candidates = {}
		for _, turret in parts do
			if turret == barrel or used[turret.Id] then
				continue
			end
			local tsize, tcenter = dimensions(turret), center(turret)
			local namedTurret = string.lower(turret.Name):find("turret", 1, true) ~= nil
			local round = math.max(tsize[1], tsize[3]) <= math.min(tsize[1], tsize[3]) * cfg.RingAspect
			if
				(namedTurret or round)
				and tsize[cross] >= width * cfg.TurretMinWidth
				and tsize[cross] <= width * cfg.TurretMaxWidth
				and tcenter[2] >= bounds.Lo[2] + size[2] * cfg.AboveHull
			then
				local distance =
					math.sqrt((root[1] - tcenter[1]) ^ 2 + (root[2] - tcenter[2]) ^ 2 + (root[3] - tcenter[3]) ^ 2)
				if distance <= length * cfg.NearRoot then
					table.insert(candidates, { Part = turret, Distance = distance, Named = namedTurret })
				end
			end
		end
		table.sort(candidates, function(a, b)
			if a.Named ~= b.Named then
				return a.Named
			end
			return a.Distance < b.Distance
		end)
		local candidate = candidates[1]
		if not candidate then
			continue
		end
		if
			candidates[2]
			and candidates[2].Named == candidate.Named
			and candidates[2].Distance < candidate.Distance * cfg.AmbiguityRatio
		then
			return nil, "포신 주변의 포탑 후보가 여럿: 회전 중심 직접 지정"
		end
		-- 이름 또는 분리된 링+포신 두 단서가 일치하는 경우만 채택한다.
		local turret = candidate.Part
		if not named and not candidate.Named and #parts > cfg.MaxParts then
			continue
		end
		used[turret.Id], used[barrel.Id] = true, true
		local group = { Turret = { turret.Id }, Barrel = { barrel.Id }, YawPivot = center(turret), PitchPivot = root }
		local margin = length * cfg.AttachmentMargin
		for _, part in parts do
			if used[part.Id] then
				continue
			end
			local c, s = center(part), dimensions(part)
			local upper = c[2] >= turret.Lo[2] and s[cross] <= dimensions(turret)[cross]
			local inTurret = upper
			local inBarrel = upper
			for a = 1, 3 do
				inTurret = inTurret and c[a] >= turret.Lo[a] - margin and c[a] <= turret.Hi[a] + margin
				inBarrel = inBarrel and c[a] >= barrel.Lo[a] - margin and c[a] <= barrel.Hi[a] + margin
			end
			if inBarrel or inTurret then
				table.insert(if inBarrel then group.Barrel else group.Turret, part.Id)
				used[part.Id] = true
			end
		end
		table.insert(groups, group)
		if #groups > cfg.MaxGroups then
			return nil, "회전 그룹 한도 초과: 직접 지정"
		end
	end
	if #groups == 0 then
		return nil, "분리된 포탑 링과 포신을 확실히 구분하지 못함"
	end
	return { Groups = groups }, "독립 파트의 포탑 링·포신 경계 일치"
end
function Rig.validate(value: any, cfg: any): boolean
	if type(value) ~= "table" or type(value.Groups) ~= "table" or #value.Groups > cfg.MaxGroups then
		return false
	end
	local used = {}
	for _, group in value.Groups do
		if type(group) ~= "table" then
			return false
		end
		for _, field in { "YawPivot", "PitchPivot" } do
			local point = group[field]
			if type(point) ~= "table" or #point ~= 3 then
				return false
			end
			for _, v in point do
				if type(v) ~= "number" or v ~= v or math.abs(v) > cfg.MaxPivotOffset then
					return false
				end
			end
		end
		local total = 0
		for _, field in { "Turret", "Barrel" } do
			local ids = group[field]
			if type(ids) ~= "table" or #ids > cfg.MaxParts then
				return false
			end
			for _, id in ids do
				if type(id) ~= "string" or not id:match("^p%d+$") or used[id] then
					return false
				end
				used[id] = true
				total += 1
			end
		end
		if total == 0 then
			return false
		end
	end
	return true
end
return Rig
