--!nonstrict
-- Relation 스펙(순수 로직: 피아 판정). 표(Config.Relation.Matrix)는 인자로 주입된다.
--   사양: "피아 판정(Config 표로 둘 것): 괴수↔인간: 적 / 괴수↔괴수: 항상 데미지 없음 /
--          인간↔인간(군인끼리, 민간인끼리, 군인↔민간인 모두): 공격 가능. 단 같은 클랜이면 데미지 없음."
--         (클랜 섹션) "같은 클랜끼리는 데미지가 없다."
-- 앞부분은 가짜 표로 로직만, 뒷부분은 실제 Config 표가 사양을 그대로 담고 있는지 검사한다.
return function(t)
	local Relation = t.load("shared/Logic/Relation")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Names = t.load("shared/Names")
	local Factions = t.load("shared/Data/Factions")
	local RelationConfig = t.load("shared/Config/Relation")

	local MATRIX = RelationConfig.Matrix -- 실제 Config 표(읽기 전용으로만 쓴다)
	local MONSTER = Names.Faction.Monster
	local MILITARY = Names.Faction.Military
	local CIVILIAN = Names.Faction.Civilian
	local HUMANS = { MILITARY, CIVILIAN }

	local function cell(canDamage, clanProtected, isEnemy)
		return { CanDamage = canDamage, ClanProtected = clanProtected, IsEnemy = isEnemy }
	end

	-- CanDamage / ClanProtected / IsEnemy 의 의미를 하나씩 따로 검사하려고 칸 종류별로 만든 가짜 표(공격자 X 한 줄)
	local function fakeMatrix()
		return {
			X = {
				Never = cell(false, false, false), -- 어떤 경우에도 데미지 없음
				NeverButEnemy = cell(false, false, true), -- 적이지만 데미지는 못 줌(IsEnemy 는 CanDamage 와 별개)
				Always = cell(true, false, false), -- 클랜과 무관하게 데미지
				AlwaysEnemy = cell(true, false, true),
				Clan = cell(true, true, false), -- 같은 클랜이면 무효
				ClanEnemy = cell(true, true, true),
			},
		}
	end

	-- 반복문 안에서 어떤 입력이 틀렸는지 알 수 있게 라벨을 붙여 비교한다
	local function expectBool(actual, expected, label)
		if actual ~= expected then
			error(string.format("%s: 기대 %s, 실제 %s", label, tostring(expected), tostring(actual)), 0)
		end
	end

	t.describe("Relation.entry", function()
		t.test("entry 는 표의 칸 그대로를 돌려준다", function()
			local matrix = fakeMatrix()
			t.expect(Relation.entry(matrix, "X", "Clan")).toBe(matrix.X.Clan)
			t.expect(Relation.entry(matrix, "X", "NeverButEnemy")).toEqual(cell(false, false, true))
		end)

		t.test("entry 는 공격자나 피해자가 nil 이면 nil", function()
			local matrix = fakeMatrix()
			t.expect(Relation.entry(matrix, nil, "Clan")).toBeNil()
			t.expect(Relation.entry(matrix, "X", nil)).toBeNil()
			t.expect(Relation.entry(matrix, nil, nil)).toBeNil()
		end)

		t.test("entry 는 표에 없는 진영이면 nil(대소문자도 구분한다)", function()
			local matrix = fakeMatrix()
			t.expect(Relation.entry(matrix, "Y", "Clan")).toBeNil()
			t.expect(Relation.entry(matrix, "X", "Missing")).toBeNil()
			t.expect(Relation.entry(matrix, "x", "Clan")).toBeNil()
			t.expect(Relation.entry(matrix, "X", "clan")).toBeNil()
			t.expect(Relation.entry(MATRIX, "monster", MILITARY)).toBeNil()
		end)

		t.test("entry 는 행이나 칸이 표 모양이 아니어도 오류 없이 nil", function()
			t.expect(Relation.entry({ X = "broken" }, "X", "Y")).toBeNil()
			t.expect(Relation.entry({ X = { Y = 5 } }, "X", "Y")).toBeNil()
			t.expect(Relation.entry({}, "X", "Y")).toBeNil()
		end)
	end)

	t.describe("Relation.canDamage / isEnemy (가짜 표로 로직만)", function()
		t.test("CanDamage 가 거짓인 칸은 같은 클랜 여부와 무관하게 데미지 없음", function()
			local matrix = fakeMatrix()
			for _, victim in { "Never", "NeverButEnemy" } do
				expectBool(Relation.canDamage(matrix, "X", victim, false), false, victim .. " / 다른 클랜")
				expectBool(Relation.canDamage(matrix, "X", victim, true), false, victim .. " / 같은 클랜")
			end
		end)

		t.test(
			"CanDamage 가 참이고 ClanProtected 가 거짓인 칸은 같은 클랜이어도 데미지 가능",
			function()
				local matrix = fakeMatrix()
				for _, victim in { "Always", "AlwaysEnemy" } do
					expectBool(Relation.canDamage(matrix, "X", victim, false), true, victim .. " / 다른 클랜")
					expectBool(Relation.canDamage(matrix, "X", victim, true), true, victim .. " / 같은 클랜")
				end
			end
		)

		t.test("ClanProtected 인 칸은 같은 클랜일 때만 데미지가 막힌다", function()
			local matrix = fakeMatrix()
			for _, victim in { "Clan", "ClanEnemy" } do
				expectBool(Relation.canDamage(matrix, "X", victim, false), true, victim .. " / 다른 클랜")
				expectBool(Relation.canDamage(matrix, "X", victim, true), false, victim .. " / 같은 클랜")
			end
		end)

		t.test("IsEnemy 는 CanDamage·클랜과 무관하게 칸의 값 그대로다", function()
			local matrix = fakeMatrix()
			expectBool(Relation.isEnemy(matrix, "X", "Never"), false, "Never")
			expectBool(Relation.isEnemy(matrix, "X", "NeverButEnemy"), true, "NeverButEnemy")
			expectBool(Relation.isEnemy(matrix, "X", "Always"), false, "Always")
			expectBool(Relation.isEnemy(matrix, "X", "AlwaysEnemy"), true, "AlwaysEnemy")
			expectBool(Relation.isEnemy(matrix, "X", "Clan"), false, "Clan")
			expectBool(Relation.isEnemy(matrix, "X", "ClanEnemy"), true, "ClanEnemy")
		end)

		t.test("칸이 없으면 데미지 없음/적 아님(안전한 기본)", function()
			local matrix = fakeMatrix()
			expectBool(Relation.canDamage(matrix, "X", "Missing", false), false, "없는 피해자")
			expectBool(Relation.canDamage(matrix, "Y", "Always", false), false, "없는 공격자")
			expectBool(Relation.isEnemy(matrix, "X", "Missing"), false, "없는 피해자")
			expectBool(Relation.isEnemy(matrix, "Y", "AlwaysEnemy"), false, "없는 공격자")
		end)

		t.test("canDamage 와 isEnemy 는 항상 boolean 을 돌려준다(nil 이 아니다)", function()
			local matrix = fakeMatrix()
			local victims = { "Never", "NeverButEnemy", "Always", "AlwaysEnemy", "Clan", "ClanEnemy", "Missing" }
			for _, victim in victims do
				for _, sameClan in { false, true } do
					t.expect(type(Relation.canDamage(matrix, "X", victim, sameClan))).toBe("boolean")
				end
				t.expect(type(Relation.isEnemy(matrix, "X", victim))).toBe("boolean")
			end
			t.expect(type(Relation.canDamage(matrix, nil, nil, false))).toBe("boolean")
			t.expect(type(Relation.isEnemy(matrix, nil, nil))).toBe("boolean")
		end)

		t.test("표만 바꾸면 판정이 바뀐다(표는 인자로 주입된다)", function()
			t.expect(Relation.canDamage(MATRIX, MONSTER, MONSTER, false)).toBe(false)
			local altered = TableUtil.deepCopy(MATRIX)
			altered[MONSTER][MONSTER].CanDamage = true
			altered[MONSTER][MONSTER].IsEnemy = true
			t.expect(Relation.canDamage(altered, MONSTER, MONSTER, false)).toBe(true)
			t.expect(Relation.isEnemy(altered, MONSTER, MONSTER)).toBe(true)
			-- 원본 Config 표는 그대로다
			t.expect(Relation.canDamage(MATRIX, MONSTER, MONSTER, false)).toBe(false)
		end)

		t.test("입력 표를 바꾸지 않는다(동결된 표 허용)", function()
			local matrix = TableUtil.deepFreeze(fakeMatrix())
			t.expect(Relation.canDamage(matrix, "X", "Clan", true)).toBe(false)
			t.expect(Relation.isEnemy(matrix, "X", "ClanEnemy")).toBe(true)
			t.expect(Relation.entry(matrix, "X", "Always")).toBe(matrix.X.Always)
		end)
	end)

	t.describe("사양 피아 표(실제 Config.Relation.Matrix)", function()
		t.test("괴수↔인간은 양방향 적이고 데미지 가능(같은 클랜 여부 무관)", function()
			for _, human in HUMANS do
				for _, sameClan in { false, true } do
					local label = string.format("%s / 같은 클랜 %s", human, tostring(sameClan))
					expectBool(Relation.canDamage(MATRIX, MONSTER, human, sameClan), true, "괴수→" .. label)
					expectBool(Relation.canDamage(MATRIX, human, MONSTER, sameClan), true, label .. "→괴수")
				end
				expectBool(Relation.isEnemy(MATRIX, MONSTER, human), true, "괴수→" .. human .. " 적")
				expectBool(Relation.isEnemy(MATRIX, human, MONSTER), true, human .. "→괴수 적")
			end
		end)

		t.test("괴수↔괴수는 sameClan 값과 무관하게 데미지 없음, 적도 아님", function()
			expectBool(Relation.canDamage(MATRIX, MONSTER, MONSTER, false), false, "다른 클랜")
			expectBool(Relation.canDamage(MATRIX, MONSTER, MONSTER, true), false, "같은 클랜")
			expectBool(Relation.isEnemy(MATRIX, MONSTER, MONSTER), false, "적")
		end)

		t.test("군인↔군인, 민간인↔민간인, 군인↔민간인(양방향)은 공격 가능", function()
			local humanPairs = {
				{ MILITARY, MILITARY },
				{ CIVILIAN, CIVILIAN },
				{ MILITARY, CIVILIAN },
				{ CIVILIAN, MILITARY },
			}
			for _, pair in humanPairs do
				expectBool(Relation.canDamage(MATRIX, pair[1], pair[2], false), true, pair[1] .. "→" .. pair[2])
			end
		end)

		t.test("같은 클랜이면 인간끼리 데미지 없음", function()
			local humanPairs = {
				{ MILITARY, MILITARY },
				{ CIVILIAN, CIVILIAN },
				{ MILITARY, CIVILIAN },
				{ CIVILIAN, MILITARY },
			}
			for _, pair in humanPairs do
				expectBool(Relation.canDamage(MATRIX, pair[1], pair[2], true), false, pair[1] .. "→" .. pair[2])
			end
		end)

		t.test("인간끼리는 적이 아니다(포인트 기준, D-008)", function()
			for _, attacker in HUMANS do
				for _, victim in HUMANS do
					expectBool(Relation.isEnemy(MATRIX, attacker, victim), false, attacker .. "→" .. victim)
				end
			end
		end)

		t.test("사양 표 전체: 모든 (공격자, 피해자) 칸이 사양 원문과 같다", function()
			-- 사양 원문을 표로 옮긴 기대값. { 다른 클랜일 때 데미지, 같은 클랜일 때 데미지, 적 }
			local expected = {
				[MONSTER] = {
					[MONSTER] = { false, false, false },
					[MILITARY] = { true, true, true },
					[CIVILIAN] = { true, true, true },
				},
				[MILITARY] = {
					[MONSTER] = { true, true, true },
					[MILITARY] = { true, false, false },
					[CIVILIAN] = { true, false, false },
				},
				[CIVILIAN] = {
					[MONSTER] = { true, true, true },
					[MILITARY] = { true, false, false },
					[CIVILIAN] = { true, false, false },
				},
			}
			for attacker, row in expected do
				for victim, want in row do
					local label = attacker .. "→" .. victim
					expectBool(
						Relation.canDamage(MATRIX, attacker, victim, false),
						want[1],
						label .. " 데미지(다른 클랜)"
					)
					expectBool(
						Relation.canDamage(MATRIX, attacker, victim, true),
						want[2],
						label .. " 데미지(같은 클랜)"
					)
					expectBool(Relation.isEnemy(MATRIX, attacker, victim), want[3], label .. " 적")
				end
			end
		end)
	end)

	t.describe("안전한 기본", function()
		t.test("nil·알 수 없는 진영은 데미지 없음/적 아님", function()
			local unknowns = { "Ghost", "monster", "MILITARY", "", " Monster" }
			for _, unknown in unknowns do
				for _, known in { MONSTER, MILITARY, CIVILIAN } do
					for _, sameClan in { false, true } do
						expectBool(
							Relation.canDamage(MATRIX, unknown, known, sameClan),
							false,
							unknown .. "→" .. known
						)
						expectBool(
							Relation.canDamage(MATRIX, known, unknown, sameClan),
							false,
							known .. "→" .. unknown
						)
					end
					expectBool(Relation.isEnemy(MATRIX, unknown, known), false, unknown .. "→" .. known .. " 적")
					expectBool(Relation.isEnemy(MATRIX, known, unknown), false, known .. "→" .. unknown .. " 적")
				end
			end
			-- 진영 미선택(nil)
			for _, known in { MONSTER, MILITARY, CIVILIAN } do
				expectBool(Relation.canDamage(MATRIX, nil, known, false), false, "nil→" .. known)
				expectBool(Relation.canDamage(MATRIX, known, nil, false), false, known .. "→nil")
				expectBool(Relation.isEnemy(MATRIX, nil, known), false, "nil→" .. known .. " 적")
				expectBool(Relation.isEnemy(MATRIX, known, nil), false, known .. "→nil 적")
			end
			expectBool(Relation.canDamage(MATRIX, nil, nil, true), false, "nil→nil")
			expectBool(Relation.isEnemy(MATRIX, nil, nil), false, "nil→nil 적")
		end)
	end)

	t.describe("Relation.validate", function()
		local function registryOf()
			return { List = { "Monster", "Military", "Civilian" } }
		end

		t.test("실제 Config.Relation.Matrix 가 validate 통과", function()
			local ok, reason = Relation.validate(Factions, MATRIX)
			t.expect(ok).toBe(true)
			t.expect(reason).toBeNil()
		end)

		t.test("모든 쌍·세 필드가 boolean 이면 통과(가짜 레지스트리)", function()
			local matrix = {
				P = { P = cell(true, true, false), Q = cell(false, false, true) },
				Q = { P = cell(false, true, true), Q = cell(true, false, false) },
			}
			local ok, reason = Relation.validate({ List = { "P", "Q" } }, matrix)
			t.expect(ok).toBe(true)
			t.expect(reason).toBeNil()
		end)

		t.test("validate: 칸 누락을 검출하고 이유에 어느 칸인지 적는다", function()
			local matrix = TableUtil.deepCopy(MATRIX)
			matrix[MILITARY][CIVILIAN] = nil
			local ok, reason = Relation.validate(registryOf(), matrix)
			t.expect(ok).toBe(false)
			t.expect(type(reason)).toBe("string")
			t.expect(reason).toContain("[Military][Civilian]")
		end)

		t.test("validate: 공격자 행 누락을 검출하고 이유에 진영 이름을 적는다", function()
			local matrix = TableUtil.deepCopy(MATRIX)
			matrix[CIVILIAN] = nil
			local ok, reason = Relation.validate(registryOf(), matrix)
			t.expect(ok).toBe(false)
			t.expect(reason).toContain("Civilian")
		end)

		t.test("validate: 비불리언 필드를 검출하고 이유에 칸과 필드를 적는다", function()
			local wrongType = TableUtil.deepCopy(MATRIX)
			wrongType[MONSTER][MILITARY].CanDamage = "yes"
			local ok1, reason1 = Relation.validate(registryOf(), wrongType)
			t.expect(ok1).toBe(false)
			t.expect(reason1).toContain("[Monster][Military].CanDamage")

			local missingField = TableUtil.deepCopy(MATRIX)
			missingField[CIVILIAN][CIVILIAN].ClanProtected = nil
			local ok2, reason2 = Relation.validate(registryOf(), missingField)
			t.expect(ok2).toBe(false)
			t.expect(reason2).toContain("[Civilian][Civilian].ClanProtected")

			local numeric = TableUtil.deepCopy(MATRIX)
			numeric[MILITARY][MONSTER].IsEnemy = 1
			local ok3, reason3 = Relation.validate(registryOf(), numeric)
			t.expect(ok3).toBe(false)
			t.expect(reason3).toContain("[Military][Monster].IsEnemy")
		end)

		t.test("validate: 칸 자리에 테이블이 아닌 값이 있으면 칸 누락으로 본다", function()
			local matrix = TableUtil.deepCopy(MATRIX)
			matrix[MONSTER][CIVILIAN] = true
			local ok, reason = Relation.validate(registryOf(), matrix)
			t.expect(ok).toBe(false)
			t.expect(reason).toContain("[Monster][Civilian]")
		end)

		t.test("validate: 표가 테이블이 아니면 거짓과 이유", function()
			for _, bad in { "표", 5, true } do
				local ok, reason = Relation.validate(registryOf(), bad)
				t.expect(ok).toBe(false)
				t.expect(type(reason)).toBe("string")
			end
			local okNil, reasonNil = Relation.validate(registryOf(), nil)
			t.expect(okNil).toBe(false)
			t.expect(type(reasonNil)).toBe("string")
		end)

		t.test("validate: 진영이 하나 늘면 그 행·열도 있어야 통과한다", function()
			local registry = { List = { "Monster", "Military", "Civilian", "Rebel" } }
			local ok, reason = Relation.validate(registry, MATRIX)
			t.expect(ok).toBe(false)
			t.expect(reason).toContain("Rebel")
		end)

		t.test("validate: 검사할 진영이 없으면(빈 List) 통과", function()
			local ok, reason = Relation.validate({ List = {} }, {})
			t.expect(ok).toBe(true)
			t.expect(reason).toBeNil()
		end)

		t.test("validate 는 입력을 바꾸지 않는다(동결된 표·레지스트리 허용)", function()
			local matrix = TableUtil.deepFreeze(TableUtil.deepCopy(MATRIX))
			local registry = TableUtil.deepFreeze(registryOf())
			local ok = Relation.validate(registry, matrix)
			t.expect(ok).toBe(true)
		end)
	end)
end
