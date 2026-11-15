--!nonstrict
return function(t)
	local definitions = t.load("shared/Data/Unlocks/Monsters")
	local designs = t.load("shared/Data/KaijuDesign")
	local config = t.load("shared/Config/KaijuAbilities")
	local dimensions = t.load("shared/Config/EquipmentDimensions")
	local Rules = t.load("shared/Logic/KaijuAbility")
	local Rig = t.load("shared/Logic/KaijuRig")

	t.test("괴수의 표시 크기는 캐릭터 1.75m와 같은 단위로 환산한다", function()
		for key, meters in { Land = 50, Sea = 120, Air = 80, Veil = 80 } do
			local size = config.BodySize[key]
			t.expect(size.Meters).toBe(meters)
			t.expect(Rules.studs(size, dimensions) / dimensions.ReferenceHeightStuds).toBeNear(meters / 1.75, 1e-9)
		end
	end)

	t.test(
		"변이체 여섯 종은 원형 모델을 공유하지만 별도 해금과 텍스처 키를 가진다",
		function()
			local originals, count = {}, 0
			for id, def in definitions do
				local design = designs[id]
				if def.Tier == 1 then
					originals[design.Asset] = design
				end
			end
			for id, def in definitions do
				local design = designs[id]
				if def.Tier == 2 then
					count += 1
					t.expect(def.PriceKey).toBe(id)
					t.expect(design.Texture).toBe(id)
					t.expect(originals[design.Asset].Ability).toBe(design.Ability)
				end
			end
			t.expect(count).toBe(6)
		end
	)

	t.test(
		"특수 능력은 쿨타임 경계에서만 다시 시작되고 변이체 강화는 거리·범위·지속시간에 적용된다",
		function()
			t.expect(Rules.canActivate(false, 30, 29.9)).toBe(false)
			t.expect(Rules.canActivate(false, 30, 30)).toBe(true)
			t.expect(Rules.canActivate(true, 30, 31)).toBe(false)
			t.expect(Rules.tuned(config.Charge, 2, config.Tier2Reach).Distance).toBe(200)
			t.expect(Rules.tuned(config.Wrap, 2, config.Tier2Reach).Duration).toBe(6.25)
			t.expect(Rules.tuned(config.Dive, 2, config.Tier2Reach).Cooldown).toBe(22)
		end
	)

	t.test(
		"이름이 붙은 좌우 부위와 번호가 붙은 꼬리를 인식하고 미지정 파트는 그대로 둔다",
		function()
			local arm, index, side = Rig.segment("Arm_R2")
			t.expect({ arm, index, side }).toEqual({ "Arm", 2, -1 })
			local tail, order = Rig.segment("Tail_7")
			t.expect({ tail, order }).toEqual({ "Tail", 7 })
			t.expect(Rig.segment("Unassigned_5")).toBeNil()
		end
	)
end
