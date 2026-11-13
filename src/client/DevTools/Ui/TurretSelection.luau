--!strict
-- 클릭은 차체 → 포탑 → 포신 → 차체. 한 파트는 한 회전 그룹에만 속한다.
local Selection = {}
function Selection.cycle(groups: { any }, index: number, id: string): string
	local current = groups[index]
	local previous = nil
	for _, group in groups do
		for _, field in { "Turret", "Barrel" } do
			local found = table.find(group[field], id)
			if found then
				table.remove(group[field], found)
				if group == current then
					previous = field
				end
			end
		end
	end
	local nextRole = if previous == "Turret" then "Barrel" elseif previous == "Barrel" then "Body" else "Turret"
	if nextRole ~= "Body" then
		table.insert(current[nextRole], id)
	end
	return nextRole
end
return Selection
