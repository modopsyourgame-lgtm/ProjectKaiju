--!nonstrict
-- 7b단계: Logic/AssetSpec 파트 선택 필드 CanCollide·Label 검증(항모 갑판 패드·표식). 계약: docs/stages/stage-7b.md §1·§2, 결정 D-189.
-- 규칙: CanCollide 는 불리언, Label 은 비어 있지 않은 문자열이어야 한다(생략 가능). 3D 모양을 추측하지 않고 이름표·충돌 여부만 명세로 둔다.
return function(t)
	local expect = t.expect
	local AssetSpec = t.load("shared/Logic/AssetSpec")

	local function spec(partExtra)
		local part = { Name = "DeckPad1", Kind = "Part", Offset = { 0, 7, 5 }, Size = { 20, 0.4, 40 } }
		for key, value in partExtra or {} do
			part[key] = if value == "<nil>" then nil else value
		end
		return { Label = "항공모함", Shape = "Box", Size = { 40, 14, 200 }, Parts = { part } }
	end

	t.describe("CanCollide: 생략하거나 불리언이어야 한다", function()
		t.test("생략·true·false 는 통과", function()
			for _, value in { "<nil>", true, false } do
				local ok, reason = AssetSpec.validate("Mil_Carrier_T1", spec({ CanCollide = value }))
				expect(ok).toBe(true)
				expect(reason).toBeNil()
			end
		end)

		t.test("불리언이 아니면(숫자·문자열·표) 어느 파트인지 알려 주며 실패", function()
			for _, value in { 0, 1, "false", {} } do
				local ok, reason = AssetSpec.validate("Mil_Carrier_T1", spec({ CanCollide = value }))
				expect(ok).toBe(false)
				expect(reason).toContain("CanCollide")
				expect(reason).toContain("Parts[1]")
			end
		end)
	end)

	t.describe("Label: 생략하거나 비어 있지 않은 문자열이어야 한다", function()
		t.test("생략·일반 문자열은 통과", function()
			expect((AssetSpec.validate("Mil_Carrier_T1", spec({ Label = "항공 패드" })))).toBe(true)
			expect((AssetSpec.validate("Mil_Carrier_T1", spec({ Label = "<nil>" })))).toBe(true)
		end)

		t.test("빈 문자열·문자열이 아닌 값은 실패", function()
			for _, value in { "", 5, true, {} } do
				local ok, reason = AssetSpec.validate("Mil_Carrier_T1", spec({ Label = value }))
				expect(ok).toBe(false)
				expect(reason).toContain("Label")
			end
		end)
	end)

	t.describe("실제 항모 명세", function()
		t.test("Assets/Vehicles 의 항모 명세는 CanCollide·Label 이 있어도 통과한다", function()
			local Assets = t.load("shared/Assets/Vehicles")
			expect((AssetSpec.validate("Mil_Carrier_T1", Assets.Mil_Carrier_T1))).toBe(true)
		end)
	end)
end
