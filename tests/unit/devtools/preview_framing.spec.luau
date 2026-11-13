--!nonstrict
return function(t)
	local framing = t.load("shared/DevTools/PreviewFraming")
	local cfg = t.load("shared/Config/Debug").DevTools.Calibration.Tour
	t.test("함선과 소총의 전체 외형이 가로·세로 화면의 보정 UI 아래에 들어온다", function()
		for _, radius in { 2, 240 } do
			for _, viewport in { { 800, 360 }, { 390, 844 }, { 1920, 1080 } } do
				local width, height = table.unpack(viewport)
				local hud = 220
				local points = {}
				for _, x in { -radius, radius } do
					for _, y in { -radius / 2, radius / 2 } do
						for _, z in { -radius, radius } do
							table.insert(points, { x, y, z })
						end
					end
				end
				local distance, rise = framing.fit(points, 70, width, height, hud, cfg)
				local tangent = math.tan(math.rad(35))
				for _, point in points do
					local depth = distance - point[3]
					local vertical = (point[2] - rise) / (depth * tangent)
					t.expect(vertical <= 1 - 2 * hud / height).toBe(true)
					t.expect(vertical >= -1).toBe(true)
					t.expect(math.abs(point[1]) / (depth * tangent) <= width / height).toBe(true)
				end
			end
		end
	end)
end
