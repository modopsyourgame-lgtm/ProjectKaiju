--!nonstrict
return function(t)
	local World = require("../../support/ClientWorld")
	t.test(
		"상세 외형 기어 이름·태그를 숨기고 복구하며 차체와 원래 투명도는 유지한다",
		function()
			local world = World.new({
				controllers = {},
				overrides = function(w)
					return { Config = w.config }
				end,
			})
			local visual = world.loadShared("Util/EquipmentVisual")
			local model, gear, wheel, body = world.runSource([[
			local m=Instance.new("Model")
			local gear=Instance.new("Part");gear.Name="GearFront";gear.Transparency=.4;gear.Parent=m
			local group=Instance.new("Model");group:SetAttribute("LandingGear",true);group.Parent=m
			local wheel=Instance.new("Part");wheel.Parent=group
			local body=Instance.new("Part");body.Name="Body";body.Parent=m
			return m,gear,wheel,body
		]])
			visual.setGear(model, false)
			t.expect(gear.LocalTransparencyModifier).toBe(1)
			t.expect(wheel.LocalTransparencyModifier).toBe(1)
			t.expect(body.LocalTransparencyModifier == 1).toBe(false)
			t.expect(gear.Transparency).toBe(0.4)
			visual.setGear(model, true)
			t.expect(gear.LocalTransparencyModifier).toBe(0)
			t.expect(wheel.LocalTransparencyModifier).toBe(0)
			t.expect(gear.Transparency).toBe(0.4)
		end
	)
	t.test("터치 기기가 키보드·마우스도 보고해도 항공 조작 버튼을 표시한다", function()
		local world = World.new({
			controllers = { "AircraftDriveController", "AircraftController", "VehicleController" },
			aircraft = true,
			touchOnly = true,
		})
		world.uis.KeyboardEnabled, world.uis.MouseEnabled = true, true
		world.boot()
		local math3d = require("../../support/MapWorld")
		world.addLocalHuman({ faction = "Military", position = math3d.Vector3.new(0, 100, 0) })
		local _, seats = world.addVehicleModel("Mil_Fighter_T1", { position = math3d.Vector3.new(0, 100, 0) })
		world.seatLocal(seats.SeatDriver)
		world.step(0.1)
		t.expect(world.gui("AircraftHud").ScreenInsets).toBe("ScreenInsets.DeviceSafeInsets")
		t.expect(world.get("AircraftHud", "UpButton").Visible).toBe(true)
		t.expect(world.get("AircraftHud", "Hint").Visible).toBe(false)
		t.expect(world.errors[1]).toBeNil()
	end)
end
