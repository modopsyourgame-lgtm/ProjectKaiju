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

-- 색칠(D-388). 유니온(UnionOperation)은 UsePartColor 가 꺼져 있으면 Color 를 바꿔도 화면 색이 안 변한다(원래 합쳐진 부품들의 색을 쓴다).
-- 그래서 유니온으로 된 포신·포탑은 "칠해지지 않는" 것처럼 보였다. UsePartColor 를 켠 뒤 색을 넣는다. (MeshPart·Part·WedgePart 는 Color 만으로 바뀐다.)
function Selection.paint(part: BasePart, color: Color3)
	if part:IsA("UnionOperation") then
		(part :: UnionOperation).UsePartColor = true
	end
	part.Color = color
end
return Selection
