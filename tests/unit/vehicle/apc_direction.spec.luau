--!nonstrict
return function(t)
	t.test(
		"Studio에서 확인한 역방향 장갑차는 모델별로 보정하고 대체 외형도 공유한다",
		function()
			local corrections = t.load("shared/Config/EquipmentCorrections")
			local equipment = t.load("shared/Logic/Equipment")
			local roster = t.load("shared/Data/EquipmentRoster")
			local models = t.load("shared/Data/EquipmentModels")
			for _, id in { "Eq_Apc_02", "Eq_Apc_05", "Eq_Apc_07", "Eq_Apc_09", "Eq_Apc_13" } do
				t.expect(corrections[id].Yaw).toBe(180)
			end
			for _, entry in roster do
				if entry.Group == "Apc" then
					local source = equipment.appearance(roster, entry, function(candidate)
						return models[candidate.Id] == true
					end)
					t.expect(source ~= nil).toBe(true)
					if source and corrections[source.Id] then
						local geometry = equipment.scaleHull(
							{ Size = { 8, 5, 20 }, Center = { 0, 0, 0 }, Scale = { 1, 1, 1 } },
							{ 8, 5, 20 },
							30,
							corrections[source.Id],
							0
						)
						local scale = corrections[source.Id].Scale or 1
						t.expect(geometry.Size).toEqual({ 12 * scale, 7.5 * scale, 30 * scale })
					end
				end
			end
			-- BMP-2는 기존 판정을 쓰고, LAV-25는 Studio에서 저장한 보정값을 쓴다.
			t.expect(corrections.Eq_Apc_10.Yaw).toBe(0)
			t.expect(corrections.Eq_Apc_11.Yaw).toBe(180)
			t.expect(corrections.Eq_Apc_11.Scale).toBe(1.25)
		end
	)
end
