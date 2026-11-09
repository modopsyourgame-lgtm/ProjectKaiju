--!nonstrict
return function(t)
	local AssetSpec = t.load("shared/Logic/AssetSpec")

	local function valid()
		return {
			Label = "테스트",
			Shape = "Box",
			Size = { 4, 2, 6 },
			Color = { 10, 20, 30 },
			Parts = {
				{ Name = "Seat1", Kind = "Seat", Offset = { 0, 1, 0 } },
				{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0, -3 }, Size = nil },
			},
		}
	end

	t.describe("AssetSpec.validate", function()
		t.test("올바른 명세는 통과한다", function()
			local ok, reason = AssetSpec.validate("Test_Asset", valid())
			t.expect(ok).toBe(true)
			t.expect(reason).toBeNil()
		end)

		t.test("ID 형식 검사", function()
			t.expect((AssetSpec.validate("1bad", valid()))).toBe(false)
			t.expect((AssetSpec.validate("has space", valid()))).toBe(false)
			t.expect((AssetSpec.validate("", valid()))).toBe(false)
			t.expect((AssetSpec.validate("Bio_Land_T1", valid()))).toBe(true)
		end)

		t.test("필수 필드 검사", function()
			local spec = valid()
			spec.Label = ""
			t.expect((AssetSpec.validate("A", spec))).toBe(false)

			spec = valid()
			spec.Shape = "Sphere"
			t.expect((AssetSpec.validate("A", spec))).toBe(false)

			spec = valid()
			spec.Size = { 1, 2 }
			t.expect((AssetSpec.validate("A", spec))).toBe(false)

			spec = valid()
			spec.Size = { 1, 0, 3 }
			t.expect((AssetSpec.validate("A", spec))).toBe(false)
		end)

		t.test("Color 검사", function()
			local spec = valid()
			spec.Color = { 256, 0, 0 }
			t.expect((AssetSpec.validate("A", spec))).toBe(false)
			spec.Color = { 1.5, 0, 0 }
			t.expect((AssetSpec.validate("A", spec))).toBe(false)
			spec.Color = nil
			t.expect((AssetSpec.validate("A", spec))).toBe(true)
		end)

		t.test(
			"ShowLabel 은 생략하거나 불리언이어야 한다(3a단계: 수가 많은 것의 이름표 끄기)",
			function()
				local spec = valid()
				spec.ShowLabel = false
				t.expect((AssetSpec.validate("A", spec))).toBe(true)
				spec.ShowLabel = "no"
				t.expect((AssetSpec.validate("A", spec))).toBe(false)
			end
		)

		t.test("Parts 검사: 이름 중복, Body 예약어, Kind, Offset", function()
			local spec = valid()
			spec.Parts[2].Name = "Seat1"
			t.expect((AssetSpec.validate("A", spec))).toBe(false)

			spec = valid()
			spec.Parts[1].Name = "Body"
			t.expect((AssetSpec.validate("A", spec))).toBe(false)

			spec = valid()
			spec.Parts[1].Kind = "Wing"
			t.expect((AssetSpec.validate("A", spec))).toBe(false)

			spec = valid()
			spec.Parts[1].Offset = { 0, 0 }
			t.expect((AssetSpec.validate("A", spec))).toBe(false)
		end)

		t.test("명세가 테이블이 아니면 거부", function()
			t.expect((AssetSpec.validate("A", nil))).toBe(false)
			t.expect((AssetSpec.validate("A", "x"))).toBe(false)
		end)
	end)
end
