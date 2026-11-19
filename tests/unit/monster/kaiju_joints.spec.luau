--!nonstrict
-- 괴수 관절 보정 기록(D-384): [JOINT] 로그 해석·검증, 비율 ↔ 지역 좌표 변환, 데이터 병합·파일 만들기, 그리고 MonsterBody 가 쓰는 데이터 형식.
-- 로그 한 줄 형식은 Logic/KaijuJoints 머리말. 반영(tools/equipment/collectJoints --apply)이 쓰는 Data/KaijuJoints 의 모양을 여기서 고정한다.
return function(t)
	local KaijuJoints = t.load("shared/Logic/KaijuJoints")
	local Rig = t.load("shared/Logic/KaijuRig")
	local Design = t.load("shared/Data/KaijuDesign")
	local Templates = t.load("shared/Config/KaijuTemplates")
	local JointData = t.load("shared/Data/KaijuJoints")
	local expect = t.expect

	local models = { Bio_Land_T1 = true, Mech_Veil_T1 = true }
	local function validName(name)
		return name == "Body" or (Rig.segment(name)) ~= nil
	end
	-- 시험용 해석기: 아주 작은 JSON 대신 미리 만든 표를 돌려준다
	local function decodeWith(value)
		return function(_)
			return value
		end
	end
	local function parseWith(value, id)
		return KaijuJoints.parse("[JOINT] " .. (id or "Bio_Land_T1") .. " {}", models, decodeWith(value), validName)
	end

	t.describe("parse: [JOINT] 한 줄 해석", function()
		t.test("관절과 절단 비율을 가진 올바른 기록을 읽는다", function()
			local record = parseWith({
				Joints = { Leg_L1 = { 0.1, -0.4, 0 }, Head = { 0, 0, -0.5 } },
				Cuts = {
					{ Zone = "Neck", T = { 0.14, 0.26 } },
					{ Zone = "Leg_{side}1", H = { 0.2, 0.5 }, S = { 0.2, 1 } },
				},
			})
			expect(record).never.toBeNil()
			expect(record.Model).toBe("Bio_Land_T1")
			expect(record.Joints.Leg_L1[2]).toBe(-0.4)
			expect(#record.Cuts).toBe(2)
			expect(record.Cuts[2].S[1]).toBe(0.2)
		end)

		t.test("앞에 다른 글자(시간·로그 머리)가 붙어도 읽는다", function()
			local line = "12:00:01.123 Output [JOINT] Mech_Veil_T1 {x}"
			local record =
				KaijuJoints.parse(line, models, decodeWith({ Joints = { Cloth_1 = { 0, 0, 0 } } }), validName)
			expect(record).never.toBeNil()
			expect(record.Model).toBe("Mech_Veil_T1")
		end)

		t.test("모르는 괴수·형식 오류·비어 있는 기록은 버린다", function()
			expect(
				KaijuJoints.parse(
					"[JOINT] Nope_T1 {}",
					models,
					decodeWith({ Joints = { Head = { 0, 0, 0 } } }),
					validName
				)
			).toBeNil()
			expect(KaijuJoints.parse("[CALIB] Bio_Land_T1 {}", models, decodeWith({}), validName)).toBeNil()
			expect(parseWith({})).toBeNil() -- 관절도 절단도 없음
			expect(parseWith({ Joints = {} })).toBeNil()
			expect(KaijuJoints.parse("[JOINT] Bio_Land_T1 {}", models, function()
				error("bad json")
			end, validName)).toBeNil()
		end)

		t.test("조각 이름 규칙 위반·비율 범위 밖·성분 수 오류는 버린다", function()
			expect(parseWith({ Joints = { Tentacle = { 0, 0, 0 } } })).toBeNil()
			expect(parseWith({ Joints = { Head = { 0.6, 0, 0 } } })).toBeNil()
			expect(parseWith({ Joints = { Head = { 0, -0.51, 0 } } })).toBeNil()
			expect(parseWith({ Joints = { Head = { 0, 0 } } })).toBeNil()
			expect(parseWith({ Joints = { Head = { 0, 0, 0 / 0 } } })).toBeNil()
			expect(parseWith({ Joints = { Head = { "a", 0, 0 } } })).toBeNil()
		end)

		t.test("절단 범위가 올바르지 않으면 버린다", function()
			expect(parseWith({ Cuts = { { Zone = "Neck", T = { 0.3, 0.2 } } } })).toBeNil() -- 시작 >= 끝
			expect(parseWith({ Cuts = { { Zone = "Neck", T = { -0.1, 0.2 } } } })).toBeNil()
			expect(parseWith({ Cuts = { { Zone = "Neck", H = { 0.1, 1.2 } } } })).toBeNil()
			expect(parseWith({ Cuts = { { Zone = "Neck" } } })).toBeNil() -- 범위가 하나도 없음
			expect(parseWith({ Cuts = { { T = { 0, 0.2 } } } })).toBeNil() -- 구역 이름 없음
		end)
	end)

	t.describe("좌표 변환", function()
		t.test("비율 ↔ 지역 좌표가 서로 되돌려진다(크기가 달라도 같은 비율)", function()
			local size = { 4, 10, 2 }
			local offset = KaijuJoints.localOffset(size, { 0.25, -0.5, 0.1 })
			expect(offset[1]).toBeNear(1)
			expect(offset[2]).toBeNear(-5)
			expect(offset[3]).toBeNear(0.2)
			local back = KaijuJoints.fractionOf(size, offset)
			expect(back[1]).toBeNear(0.25)
			expect(back[2]).toBeNear(-0.5)
			local scaled = KaijuJoints.localOffset({ 8, 20, 4 }, back)
			expect(scaled[2]).toBeNear(-10) -- 두 배 크기면 두 배 위치
		end)

		t.test(
			"조각 밖으로 끌어낸 점은 ±0.5 로 잘리고, 크기가 0 이어도 터지지 않는다",
			function()
				local f = KaijuJoints.fractionOf({ 2, 2, 2 }, { 5, -5, 0 })
				expect(f[1]).toBe(0.5)
				expect(f[2]).toBe(-0.5)
				local flat = KaijuJoints.fractionOf({ 0, 1, 1 }, { 1, 0, 0 })
				expect(flat[1]).toBe(0.5)
			end
		)
	end)

	t.describe("merge·render: Data/KaijuJoints 만들기", function()
		t.test(
			"merge: 같은 조각은 새 값이 이기고 다른 조각·다른 괴수는 남으며 원본은 바뀌지 않는다",
			function()
				local old = { Bio_Land_T1 = { Leg_L1 = { 0, 0, 0 }, Head = { 0, 0, 0.1 } } }
				local record = { Model = "Bio_Land_T1", Joints = { Leg_L1 = { 0.2, 0.2, 0.2 } }, Cuts = {} }
				local merged = KaijuJoints.merge(old, record)
				expect(merged.Bio_Land_T1.Leg_L1[1]).toBe(0.2)
				expect(merged.Bio_Land_T1.Head[3]).toBe(0.1)
				expect(old.Bio_Land_T1.Leg_L1[1]).toBe(0) -- 원본 그대로
				local other = KaijuJoints.merge(
					merged,
					{ Model = "Mech_Veil_T1", Joints = { Cloth_1 = { 0, 0.5, 0 } }, Cuts = {} }
				)
				expect(other.Mech_Veil_T1.Cloth_1[2]).toBe(0.5)
				expect(other.Bio_Land_T1.Head).never.toBeNil()
				-- 관절이 없는(절단만 있는) 기록은 데이터를 바꾸지 않는다
				local same = KaijuJoints.merge(
					merged,
					{ Model = "Bio_Land_T1", Joints = {}, Cuts = { { Zone = "Neck", T = { 0.1, 0.2 } } } }
				)
				expect(same.Bio_Land_T1.Leg_L1[1]).toBe(0.2)
			end
		)

		t.test("render: 정렬된 고정 형식이고 두 번 만들어도 같다", function()
			local data = {
				Mech_Veil_T1 = { Cloth_1 = { 0, 0.5, -0.25 } },
				Bio_Land_T1 = { Leg_L1 = { 0.12345678, -0.4, 0 }, Head = { 0, 0, 0.1 } },
			}
			local text = KaijuJoints.render(data)
			expect(text).toBe(KaijuJoints.render(data))
			expect(text:sub(1, 8)).toBe("--!stric")
			local land = text:find("Bio_Land_T1", 1, true)
			local veil = text:find("Mech_Veil_T1", 1, true)
			expect(land < veil).toBe(true)
			expect(text:find("Head = { 0, 0, 0.1 },", 1, true)).never.toBeNil()
			expect(text:find("Leg_L1 = { 0.1235, -0.4, 0 },", 1, true)).never.toBeNil() -- 소수 넷째 자리까지
			expect(text:find("Cloth_1 = { 0, 0.5, -0.25 },", 1, true)).never.toBeNil()
			expect(text:sub(-2)).toBe("}\n")
		end)
	end)

	t.describe("F8 도구 도움 함수: 구역 찾기·경계 옮기기", function()
		local zones = Templates.Templates.Quadruped.Zones

		t.test("zoneForPiece: 조각 이름 → 템플릿 구역(좌우·번호 자리를 채운 이름)", function()
			expect(KaijuJoints.zoneForPiece(zones, "Neck").Name).toBe("Neck")
			expect(KaijuJoints.zoneForPiece(zones, "Leg_L1").Name).toBe("Leg_{side}1")
			expect(KaijuJoints.zoneForPiece(zones, "Leg_R2_2").Name).toBe("Leg_{side}2_2")
			expect(KaijuJoints.zoneForPiece(zones, "Tail_2").Name).toBe("Tail_{n}")
			expect(KaijuJoints.zoneForPiece(zones, "Body")).toBeNil() -- 몸통은 구역이 아니다
			expect(KaijuJoints.zoneForPiece(zones, "Wing_L1")).toBeNil() -- 이 템플릿에 없다
		end)

		t.test("adjustRange: 끝/시작을 옮기되 0~1·최소 폭을 지킨다", function()
			expect(KaijuJoints.adjustRange({ 0.14, 0.22 }, "End", 0.04)[2]).toBe(0.26)
			expect(KaijuJoints.adjustRange({ 0.14, 0.22 }, "Start", -0.04)[1]).toBe(0.1)
			expect(KaijuJoints.adjustRange({ 0.14, 0.22 }, "End", -0.07)).toBeNil() -- 폭 0.01 < 최소
			expect(KaijuJoints.adjustRange({ 0.9, 1 }, "End", 0.01)).toBeNil() -- 1 초과
			expect(KaijuJoints.adjustRange({ 0, 0.2 }, "Start", -0.01)).toBeNil() -- 0 미만
		end)

		t.test(
			"cutFor: 구역의 T 범위(없으면 H) 끝을 옮긴 절단 변경을 만든다. 이어서 옮기면 누적된다",
			function()
				local first = KaijuJoints.cutFor(zones, "Neck", 0.02)
				expect(first.Zone).toBe("Neck")
				expect(first.T[2]).toBe(0.24)
				expect(first.H).toBeNil()
				local second = KaijuJoints.cutFor(zones, "Neck", 0.02, first)
				expect(second.T[2]).toBe(0.26)
				local leg = KaijuJoints.cutFor(zones, "Leg_L1_2", -0.02)
				expect(leg.Zone).toBe("Leg_{side}1_2")
				expect(leg.T[2]).toBe(0.48) -- 이 구역은 T 범위가 있어 T 를 옮긴다
				expect(KaijuJoints.cutFor(zones, "Body", 0.02)).toBeNil()
				expect(KaijuJoints.cutFor(zones, "Neck", 5)).toBeNil()
			end
		)

		t.test("buildPayload 가 parse 로 다시 읽힌다(F8 로그 ↔ 반영 도구 왕복)", function()
			local payload = KaijuJoints.buildPayload(
				{ Leg_L1 = { 0.1, -0.3, 0 } },
				{ Neck = KaijuJoints.cutFor(zones, "Neck", 0.02), Head = { Zone = "Head", T = { 0, 0.16 } } }
			)
			expect(payload.Cuts[1].Zone).toBe("Head") -- 구역 이름 순
			local back = parseWith(payload)
			expect(back).never.toBeNil()
			expect(back.Joints.Leg_L1[2]).toBe(-0.3)
			expect(#back.Cuts).toBe(2)
		end)
	end)

	t.describe("절단 비율 변경 mergeCuts·renderCuts", function()
		t.test(
			"같은 구역은 축별로 새 값이 이기고 다른 구역·다른 괴수는 남으며 원본은 그대로다",
			function()
				local old = { Bio_Land_T1 = { { Zone = "Neck", T = { 0.14, 0.22 }, H = { 0.45, 1 } } } }
				local merged = KaijuJoints.mergeCuts(old, "Bio_Land_T1", {
					{ Zone = "Neck", T = { 0.14, 0.26 } },
					{ Zone = "Head", T = { 0, 0.16 } },
				})
				expect(#merged.Bio_Land_T1).toBe(2)
				local byZone = {}
				for _, cut in merged.Bio_Land_T1 do
					byZone[cut.Zone] = cut
				end
				expect(byZone.Neck.T[2]).toBe(0.26)
				expect(byZone.Neck.H[1]).toBe(0.45) -- 안 준 축은 그대로
				expect(byZone.Head.T[2]).toBe(0.16)
				expect(old.Bio_Land_T1[1].T[2]).toBe(0.22) -- 원본 그대로
				local other = KaijuJoints.mergeCuts(merged, "Bio_Sea_T1", { { Zone = "Jaw", H = { 0, 0.4 } } })
				expect(other.Bio_Sea_T1[1].Zone).toBe("Jaw")
				expect(#other.Bio_Land_T1).toBe(2)
				expect(#KaijuJoints.mergeCuts(merged, "Bio_Sea_T1", {}).Bio_Land_T1).toBe(2) -- 빈 변경은 그대로
			end
		)

		t.test("renderCuts: 정렬된 고정 형식이다", function()
			local text = KaijuJoints.renderCuts({
				Mech_Land_T1 = { { Zone = "Neck", T = { 0.14, 0.25 } } },
				Bio_Land_T1 = { { Zone = "Head", T = { 0, 0.16 }, H = { 0.1, 0.9 } } },
			})
			expect(text).toBe(KaijuJoints.renderCuts({
				Mech_Land_T1 = { { Zone = "Neck", T = { 0.14, 0.25 } } },
				Bio_Land_T1 = { { Zone = "Head", T = { 0, 0.16 }, H = { 0.1, 0.9 } } },
			}))
			expect(text:find('{ Zone = "Head", T = { 0, 0.16 }, H = { 0.1, 0.9 } },', 1, true)).never.toBeNil()
			expect(text:find("Bio_Land_T1", 1, true) < text:find("Mech_Land_T1", 1, true)).toBe(true)
		end)
	end)

	t.describe("저장된 데이터(Data/KaijuJoints)", function()
		t.test(
			"모든 항목이 실제 괴수 ID·규칙에 맞는 조각 이름·범위 안의 비율이다",
			function()
				for id, joints in JointData do
					expect(Design[id]).never.toBeNil()
					for name, fraction in joints do
						expect(validName(name)).toBe(true)
						expect(#fraction).toBe(3)
						for axis = 1, 3 do
							expect(fraction[axis] >= -0.5 and fraction[axis] <= 0.5).toBe(true)
						end
					end
				end
			end
		)
	end)
end
