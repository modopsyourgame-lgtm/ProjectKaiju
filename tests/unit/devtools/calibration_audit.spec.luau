--!nonstrict
return function(t)
	local audit = t.load("shared/DevTools/CalibrationAudit")
	local rotation = t.load("shared/Logic/EquipmentRotation")
	local cfg = t.load("shared/Config/EquipmentRotationAudit")
	local points = { { -1, -2, -5 }, { 1, 2, 5 }, { -1, 2, 5 }, { 1, -2, -5 } }
	t.test("둘 이상의 하부 단서가 위로 모일 때만 롤 180도를 제안한다", function()
		local inverted = audit.inspect(points, { { -1, 1.5, 0 }, { 1, 1.5, 0 } }, rotation, cfg)
		t.expect(inverted.Roll).toBe(180)
		t.expect(inverted.Vertical).toBe("Inverted")
		t.expect(audit.inspect(points, { { -1, -1.5, 0 }, { 1, -1.5, 0 } }, rotation, cfg).Vertical).toBe("Upright")
		t.expect(audit.inspect(points, { { -1, -1.5, 0 }, { 1, 1.5, 0 } }, rotation, cfg).Roll).toBe(0)
		t.expect(audit.inspect(points, {}, rotation, cfg).Vertical).toBe("Unknown")
	end)
	t.test("대각선 축을 정수 제안으로 정렬하고 원형 분포는 유지한다", function()
		local tilted = {}
		for _, p in points do
			table.insert(tilted, rotation.point(p, 35, 0, 0))
		end
		local result = audit.inspect(tilted, {}, rotation, cfg)
		t.expect(result.Yaw).toBe(325)
		local square = { { -1, 0, -1 }, { 1, 0, -1 }, { -1, 0, 1 }, { 1, 0, 1 } }
		t.expect(audit.inspect(square, {}, rotation, cfg).Yaw).toBe(0)
	end)
	t.test("실제 사전 보정 모델의 긴 축은 1도 이내로 정렬된다", function()
		local fs = require("@lune/fs")
		local rb = require("@lune/roblox")
		local presets = t.load("shared/Config/EquipmentRotationPresets")
		local groups = {}
		for _, e in t.load("shared/Data/EquipmentRoster") do
			groups[e.Id] = e.Group
		end
		local count = 0
		for id, value in presets do
			local m = rb.deserializeModel(fs.readFile("assets/equipment/" .. groups[id] .. "/" .. id .. ".rbxm"))[1]
			local rotated = {}
			for _, part in m:GetDescendants() do
				if part:IsA("BasePart") and part.Transparency < 1 then
					for _, x in { -1, 1 } do
						for _, y in { -1, 1 } do
							for _, z in { -1, 1 } do
								local p = part.CFrame * (part.Size * rb.Vector3.new(x, y, z) / 2)
								table.insert(
									rotated,
									rotation.point({ p.X, p.Y, p.Z }, value.Yaw, value.Roll, value.Pitch)
								)
							end
						end
					end
				end
			end
			local angle = rotation.horizontalAxis(rotated)
			t.expect(math.abs(angle) < 1).toBe(true)
			t.expect(value.Yaw % 1).toBe(0)
			count += 1
		end
		t.expect(count).toBeGreaterThan(0)
	end)
end
