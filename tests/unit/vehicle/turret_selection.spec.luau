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
end
