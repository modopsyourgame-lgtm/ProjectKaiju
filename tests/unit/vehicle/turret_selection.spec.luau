--!nonstrict
local fs = require("@lune/fs")
return function(t)
	if not fs.isFile("src/client/DevTools/Ui/TurretSelection.luau") then
		return
	end
	local selection = t.load("client/DevTools/Ui/TurretSelection")
	t.test("클릭 역할 순환과 다른 포탑으로 옮기기는 중복 부품을 남기지 않는다", function()
		local groups = { { Turret = {}, Barrel = {} }, { Turret = {}, Barrel = {} } }
		t.expect(selection.cycle(groups, 1, "p001")).toBe("Turret")
		t.expect(selection.cycle(groups, 1, "p001")).toBe("Barrel")
		t.expect(selection.cycle(groups, 1, "p001")).toBe("Body")
		t.expect(#groups[1].Turret + #groups[1].Barrel).toBe(0)
		selection.cycle(groups, 1, "p001")
		selection.cycle(groups, 2, "p001")
		t.expect(#groups[1].Turret + #groups[1].Barrel).toBe(0)
		t.expect(groups[2].Turret).toEqual({ "p001" })
	end)
	t.test(
		"유니온 부품은 UsePartColor 를 켠 뒤 색을 넣어 실제로 칠해진다(Tiger 포신이 안 칠해지던 원인, D-388)",
		function()
			local function fake(className)
				return {
					UsePartColor = false,
					Color = "처음",
					IsA = function(_, name)
						return name == className or name == "BasePart"
					end,
				}
			end
			local union, plain = fake("UnionOperation"), fake("Part")
			selection.paint(union, "빨강")
			selection.paint(plain, "파랑")
			t.expect(union.Color).toBe("빨강")
			t.expect(union.UsePartColor).toBe(true)
			t.expect(plain.Color).toBe("파랑")
			t.expect(plain.UsePartColor).toBe(false) -- 유니온이 아닌 부품은 건드리지 않는다
		end
	)
	t.test(
		"실제 외형 모델의 유니온 중 색이 안 먹는 것(UsePartColor 꺼짐)이 있고, 모두 paint 로 칠해진다",
		function()
			local rb = require("@lune/roblox")
			local off, total = 0, 0
			for _, group in fs.readDir("assets/equipment") do
				if fs.isDir("assets/equipment/" .. group) then
					for _, file in fs.readDir("assets/equipment/" .. group) do
						local model = rb.deserializeModel(fs.readFile("assets/equipment/" .. group .. "/" .. file))[1]
						for _, part in model:GetDescendants() do
							if part:IsA("UnionOperation") then
								total += 1
								if not part.UsePartColor then
									off += 1
									selection.paint(part, part.Color)
									t.expect(part.UsePartColor).toBe(true)
								end
							end
						end
					end
				end
			end
			t.expect(total > 0 and off > 0).toBe(true) -- 이 속성이 꺼진 유니온이 실제로 있다(이 시험이 필요한 이유)
		end
	)
end
