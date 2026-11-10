--!nonstrict
-- 10b단계 BuildPlacement(설치·철거 검증과 기하) 스펙. 계약: docs/stages/stage-10b.md §3.2, 결정 D-267·D-270.
-- 사양: "건설(민간인만)", "서버 권한: 건설은 서버에서만 확정한다(y 는 서버 Raycast)", "군대는 건설과 개조를 할 수 없다".
-- 규칙 시험은 고정 설정 표로 한다. 실제 Config 와의 연결은 마지막 describe 에서만 본다.
return function(t)
	local expect = t.expect
	local BuildPlacement = t.load("shared/Logic/BuildPlacement")
	local Registry = t.load("shared/Data/BuildKinds")
	local RealConfig = t.load("shared/Config/Build")
	local Melee = t.load("shared/Logic/StructureMelee")

	local CFG = {
		Structures = {
			Wall = { Footprint = { w = 8, d = 2, h = 6 } },
			Tripwire = { Footprint = { w = 10, d = 1, h = 3 }, PostInset = 0.5 },
		},
		Place = {
			Cooldown = 1,
			MaxDistance = 24,
			MaxHeightGap = 10,
			MinNormalY = 0.9,
			YawStep = 15,
			BaseKeepOut = 40,
			SpawnKeepOut = 20,
		},
		Remove = { MaxDistance = 40 },
	}

	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end

	local function precheckInput(extra)
		return overlay({
			Kind = "Wall",
			X = 10,
			Z = -5,
			Yaw = 45,
			Faction = "Civilian",
			Alive = true,
			Ready = true,
			Now = 100,
			LastPlaceAt = nil,
			LimitCode = "Ok",
			Distance = 10,
		}, extra)
	end
	local function precheck(extra)
		return BuildPlacement.precheck(CFG, Registry, precheckInput(extra))
	end

	t.describe(
		"precheck 검사 순서: Invalid → WrongFaction → NotAlive → NotReady → Cooldown → 개수 상한 → TooFar",
		function()
			t.test(
				"모든 조건이 어긋난 입력을 하나씩 고쳐 가며 순서대로 코드가 바뀐다",
				function()
					local input = precheckInput({
						Kind = "Nope",
						Faction = "Military",
						Alive = false,
						Ready = false,
						LastPlaceAt = 99.5,
						LimitCode = "KindLimit",
						Distance = 99,
					})
					local steps = {
						{ "Invalid", { Kind = "Wall" } },
						{ "WrongFaction", { Faction = "Civilian" } },
						{ "NotAlive", { Alive = true } },
						{ "NotReady", { Ready = true } },
						{ "Cooldown", { LastPlaceAt = "<nil>" } },
						{ "KindLimit", { LimitCode = "Ok" } },
						{ "TooFar", { Distance = 0 } },
						{ "Ok", {} },
					}
					for _, step in steps do
						expect(BuildPlacement.precheck(CFG, Registry, input)).toBe(step[1])
						overlay(input, step[2])
					end
				end
			)

			t.test(
				"Invalid: 종류가 문자열이 아니거나 registry 에 없음, X·Z·Yaw 가 유한한 숫자가 아님",
				function()
					for _, extra in
						{
							{ Kind = "Nope" },
							{ Kind = 5 },
							{ Kind = "<nil>" },
							{ X = "1" },
							{ Z = 0 / 0 },
							{ Yaw = math.huge },
							{ Yaw = "<nil>" },
						}
					do
						expect(precheck(extra)).toBe("Invalid")
					end
					expect(precheck({ Kind = "PressurePlate" })).toBe("Ok")
				end
			)

			t.test("군인·괴수·진영 없음은 WrongFaction(사양: 군대는 건설할 수 없다)", function()
				for _, faction in { "Military", "Monster", "<nil>" } do
					expect(precheck({ Faction = faction })).toBe("WrongFaction")
				end
			end)

			t.test("Alive·Ready 는 true 일 때만 통과(nil·거짓은 거절)", function()
				expect(precheck({ Alive = "<nil>" })).toBe("NotAlive")
				expect(precheck({ Ready = "<nil>" })).toBe("NotReady")
			end)

			t.test(
				"Cooldown 경계: 정확히 Cooldown 초가 지나면 통과, 직전은 거절, 처음(nil)은 통과, 시계가 되감기면 거절",
				function()
					expect(precheck({ LastPlaceAt = 99 })).toBe("Ok") -- 100 - 99 = 1 = Cooldown
					expect(precheck({ LastPlaceAt = 99.01 })).toBe("Cooldown")
					expect(precheck({ LastPlaceAt = 101 })).toBe("Cooldown") -- Now < LastPlaceAt
				end
			)

			t.test("개수 상한 코드는 그대로 전달하고, 그 밖의 값은 Invalid", function()
				for _, code in { "KindLimit", "AlarmLimit", "TotalLimit" } do
					expect(precheck({ LimitCode = code })).toBe(code)
				end
				for _, code in { "BadKind", "BadOwner", "Weird" } do
					expect(precheck({ LimitCode = code })).toBe("Invalid")
				end
			end)

			t.test(
				"TooFar 경계: MaxDistance 와 같으면 통과, 넘으면 거절, 비유한 거리는 거절",
				function()
					expect(precheck({ Distance = 24 })).toBe("Ok")
					expect(precheck({ Distance = 24.01 })).toBe("TooFar")
					expect(precheck({ Distance = 0 / 0 })).toBe("TooFar")
					expect(precheck({ Distance = math.huge })).toBe("TooFar")
				end
			)
		end
	)

	t.describe(
		"evaluate 검사 순서: NoGround → Water → Steep → TooFar(높이) → KeepOut → Blocked",
		function()
			local function probe(extra)
				return overlay({
					HitGround = true,
					GroundY = 10,
					NormalY = 1,
					IsWater = false,
					OriginFootY = 10,
					KeepOutHit = false,
					Overlaps = 0,
				}, extra)
			end
			t.test(
				"모든 조건이 어긋난 입력을 하나씩 고쳐 가며 순서대로 코드가 바뀐다",
				function()
					local input = probe({
						HitGround = false,
						IsWater = true,
						NormalY = 0.5,
						OriginFootY = 100,
						KeepOutHit = true,
						Overlaps = 2,
					})
					local steps = {
						{ "NoGround", { HitGround = true } },
						{ "Water", { IsWater = false } },
						{ "Steep", { NormalY = 1 } },
						{ "TooFar", { OriginFootY = 10 } },
						{ "KeepOut", { KeepOutHit = false } },
						{ "Blocked", { Overlaps = 0 } },
						{ "Ok", {} },
					}
					for _, step in steps do
						expect(BuildPlacement.evaluate(CFG, input)).toBe(step[1])
						overlay(input, step[2])
					end
				end
			)

			t.test("NoGround: 맞지 않았거나 GroundY·NormalY 가 비유한", function()
				for _, extra in
					{
						{ HitGround = false },
						{ GroundY = "<nil>" },
						{ GroundY = 0 / 0 },
						{ NormalY = "<nil>" },
						{ NormalY = math.huge },
					}
				do
					expect(BuildPlacement.evaluate(CFG, probe(extra))).toBe("NoGround")
				end
			end)

			t.test("Steep 경계: NormalY 가 MinNormalY 와 같으면 통과, 아래면 거절", function()
				expect(BuildPlacement.evaluate(CFG, probe({ NormalY = 0.9 }))).toBe("Ok")
				expect(BuildPlacement.evaluate(CFG, probe({ NormalY = 0.89 }))).toBe("Steep")
			end)

			t.test(
				"높이 TooFar 경계: 위·아래 모두 MaxHeightGap 와 같으면 통과, 넘으면 거절",
				function()
					expect(BuildPlacement.evaluate(CFG, probe({ GroundY = 20 }))).toBe("Ok")
					expect(BuildPlacement.evaluate(CFG, probe({ GroundY = 0 }))).toBe("Ok")
					expect(BuildPlacement.evaluate(CFG, probe({ GroundY = 20.01 }))).toBe("TooFar")
					expect(BuildPlacement.evaluate(CFG, probe({ GroundY = -0.01 }))).toBe("TooFar")
					expect(BuildPlacement.evaluate(CFG, probe({ OriginFootY = 0 / 0 }))).toBe("TooFar")
				end
			)

			t.test("Water 는 IsWater 가 true 일 때만, Blocked 는 Overlaps 가 1 이상일 때", function()
				expect(BuildPlacement.evaluate(CFG, probe({ IsWater = "<nil>" }))).toBe("Ok")
				expect(BuildPlacement.evaluate(CFG, probe({ Overlaps = 1 }))).toBe("Blocked")
			end)
		end
	)

	t.describe("snapYaw", function()
		t.test("YawStep 의 가장 가까운 배수(0.5 는 위로)로 [0, 360) 정규화", function()
			local cases = {
				{ 0, 0 },
				{ 7, 0 },
				{ 7.5, 15 },
				{ 8, 15 },
				{ 22, 15 },
				{ 22.5, 30 },
				{ 359, 0 },
				{ 352.5, 0 }, -- 360 → 0
				{ 360, 0 },
				{ 375, 15 },
				{ -7, 0 },
				{ -8, 345 },
				{ -15, 345 },
				{ 720 + 44, 45 },
			}
			for _, case in cases do
				expect(BuildPlacement.snapYaw(CFG, case[1])).toBe(case[2])
			end
		end)

		t.test("비유한이거나 숫자가 아니면 nil", function()
			for _, value in { 0 / 0, math.huge, -math.huge, "10", true } do
				expect(BuildPlacement.snapYaw(CFG, value)).toBeNil()
			end
			expect(BuildPlacement.snapYaw(CFG, nil)).toBeNil()
		end)
	end)

	t.describe("footprint·bounds·distanceToBox·wireEnds", function()
		t.test("footprint 는 StructureMelee.Box 모양이고 MinY = 지면, MaxY = 지면 + 높이", function()
			local box = BuildPlacement.footprint(CFG, "Wall", 5, -3, 90, 12)
			expect(box).toEqual({ Id = "", X = 5, Z = -3, Yaw = 90, W = 8, D = 2, MinY = 12, MaxY = 18 })
			expect(pcall(BuildPlacement.footprint, CFG, "Nope", 0, 0, 0, 0)).toBe(false)
		end)

		t.test("footprint 는 StructureMelee.select 에 그대로 넘겨 쓸 수 있다", function()
			local box = BuildPlacement.footprint(CFG, "Wall", 0, -10, 0, 0)
			box.Id = "B1"
			local attack = {
				Origin = { x = 0, y = 3, z = 0 },
				Direction = { x = 0, y = 0, z = -1 },
				Range = 12,
				AngleDegrees = 60,
				VerticalReach = 10,
			}
			local hits = Melee.select({ RangePadding = 2, MaxStructuresPerAttack = 3 }, attack, { box })
			expect(#hits).toBe(1)
			expect(hits[1].Id).toBe("B1")
		end)

		t.test("bounds: 회전된 직사각형의 축 정렬 경계(Yaw 0·90·45)", function()
			local box = { Id = "", X = 10, Z = 20, Yaw = 0, W = 8, D = 2, MinY = 0, MaxY = 1 }
			expect(BuildPlacement.bounds(box)).toEqual({ MinX = 6, MinZ = 19, MaxX = 14, MaxZ = 21 })
			box.Yaw = 90
			local b = BuildPlacement.bounds(box)
			expect(b.MinX).toBeNear(9, 1e-9)
			expect(b.MaxX).toBeNear(11, 1e-9)
			expect(b.MinZ).toBeNear(16, 1e-9)
			expect(b.MaxZ).toBeNear(24, 1e-9)
			box.Yaw = 45
			local half = (4 + 1) * math.sqrt(2) / 2
			expect(BuildPlacement.bounds(box).MaxX).toBeNear(10 + half, 1e-9)
		end)

		t.test(
			"distanceToBox: 안이면 0, 변 바깥은 수직 거리, 모서리 바깥은 대각 거리, 회전을 따른다",
			function()
				local box = { Id = "", X = 0, Z = 0, Yaw = 0, W = 8, D = 2, MinY = 0, MaxY = 1 }
				expect(BuildPlacement.distanceToBox(box, 1, 0.5)).toBe(0)
				expect(BuildPlacement.distanceToBox(box, 4, 1)).toBe(0) -- 경계 위
				expect(BuildPlacement.distanceToBox(box, 7, 0)).toBe(3)
				expect(BuildPlacement.distanceToBox(box, 0, -6)).toBe(5)
				expect(BuildPlacement.distanceToBox(box, 7, 5)).toBe(5) -- 모서리 (4,1) 에서 (3,4)
				box.Yaw = 90 -- 로컬 X 의 월드 방향 = (cos90, -sin90) = (0, -1): 긴 변이 Z 방향
				expect(BuildPlacement.distanceToBox(box, 0, -7)).toBeNear(3, 1e-9)
				expect(BuildPlacement.distanceToBox(box, 7, 0)).toBeNear(6, 1e-9)
			end
		)

		t.test("wireEnds: 로컬 ±(W/2 - PostInset) 를 월드로 — Yaw 0 은 X 축, Yaw 90 은 Z 축", function()
			local box = { Id = "", X = 100, Z = 50, Yaw = 0, W = 10, D = 1, MinY = 0, MaxY = 3 }
			local x1, z1, x2, z2 = BuildPlacement.wireEnds(CFG, box)
			expect(x1).toBeNear(95.5, 1e-9)
			expect(x2).toBeNear(104.5, 1e-9)
			expect(z1).toBeNear(50, 1e-9)
			expect(z2).toBeNear(50, 1e-9)
			box.Yaw = 90
			x1, z1, x2, z2 = BuildPlacement.wireEnds(CFG, box)
			expect(x1).toBeNear(100, 1e-9)
			expect(x2).toBeNear(100, 1e-9)
			expect(math.min(z1, z2)).toBeNear(45.5, 1e-9)
			expect(math.max(z1, z2)).toBeNear(54.5, 1e-9)
			expect(math.abs(z2 - z1)).toBeNear(9, 1e-9)
			-- 로컬 +X 끝(둘째 점)의 월드 방향 = (cos90, -sin90) = -Z
			expect(z2).toBeNear(45.5, 1e-9)
		end)
	end)

	t.describe(
		"overlaps (겹침 = 수평 엄격히 겹침 ∧ 높이 엄격히 겹침, margin 만큼 부풀림)",
		function()
			local function box(x, z, yaw, w, d, minY, maxY)
				return { Id = "", X = x, Z = z, Yaw = yaw, W = w, D = d, MinY = minY or 0, MaxY = maxY or 5 }
			end

			t.test("맞닿기만 하면 겹침이 아니다(margin 0), 조금이라도 파고들면 겹침", function()
				local a = box(0, 0, 0, 4, 4)
				expect(BuildPlacement.overlaps(a, box(4, 0, 0, 4, 4), 0)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(3.99, 0, 0, 4, 4), 0)).toBe(true)
				expect(BuildPlacement.overlaps(a, box(0, -4, 0, 4, 4), 0)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(4, 4, 0, 4, 4), 0)).toBe(false) -- 모서리 맞닿음
			end)

			t.test(
				"margin 은 바깥으로 부풀린다: 떨어져 있어도 margin 안이면 겹침, 상자마다 margin 만큼",
				function()
					local a = box(0, 0, 0, 4, 4)
					local b = box(4.3, 0, 0, 4, 4) -- 간격 0.3
					expect(BuildPlacement.overlaps(a, b, 0)).toBe(false)
					expect(BuildPlacement.overlaps(a, b, 0.25)).toBe(true) -- 각 상자 0.25 → 0.5 > 0.3
					expect(BuildPlacement.overlaps(a, b, 0.1)).toBe(false)
					expect(BuildPlacement.overlaps(a, b, 0.15)).toBe(false) -- 0.3 맞닿음 = 겹침 아님
				end
			)

			t.test(
				"회전한 상자: 마름모 모서리는 분리축 정리로 가려낸다(경계 상자로는 겹쳐 보이는 경우)",
				function()
					local wall = box(0, 0, 0, 8, 2)
					local diamond = box(5.2, 2.2, 45, 2, 2) -- 대각선 반길이 √2 ≈ 1.41, 벽 모서리 (4, 1) 는 마름모 밖
					expect(BuildPlacement.overlaps(wall, diamond, 0)).toBe(false)
					local close = box(4.5, 0.5, 45, 2, 2)
					expect(BuildPlacement.overlaps(wall, close, 0)).toBe(true)
					-- 같은 상자를 90 도 돌려도 결과는 같다(대칭)
					expect(BuildPlacement.overlaps(box(0, 0, 90, 8, 2), box(0, 5, 0, 2, 2), 0)).toBe(false)
					expect(BuildPlacement.overlaps(box(0, 0, 90, 8, 2), box(0, 3.9, 0, 2, 2), 0)).toBe(true)
					expect(BuildPlacement.overlaps(diamond, wall, 0)).toBe(false)
				end
			)

			t.test("높이 구간이 맞닿기만 하거나 떨어져 있으면 겹침이 아니다", function()
				local a = box(0, 0, 0, 4, 4, 0, 5)
				expect(BuildPlacement.overlaps(a, box(0, 0, 0, 4, 4, 5, 9), 0)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(0, 0, 0, 4, 4, 4.99, 9), 0)).toBe(true)
				expect(BuildPlacement.overlaps(a, box(0, 0, 0, 4, 4, -3, 0), 0)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(0, 0, 0, 4, 4, 50, 60), 5)).toBe(false) -- margin 은 높이에 적용하지 않는다
			end)

			t.test("비유한 값·음수 margin 이 있으면 false", function()
				local a = box(0, 0, 0, 4, 4)
				expect(BuildPlacement.overlaps(a, box(0, 0 / 0, 0, 4, 4), 0)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(0, 0, math.huge, 4, 4), 0)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(0, 0, 0, 4, 4), -1)).toBe(false)
				expect(BuildPlacement.overlaps(a, box(0, 0, 0, 4, 4), 0 / 0)).toBe(false)
			end)
		end
	)

	t.describe("keepOutHit", function()
		local base = { Id = "base", X = 0, Z = 0, Yaw = 0, W = 20, D = 20, MinY = 0, MaxY = 1 }
		local function at(x, z)
			return { Id = "", X = x, Z = z, Yaw = 0, W = 8, D = 2, MinY = 0, MaxY = 6 }
		end
		t.test("기지 직사각형에서 BaseKeepOut 이하 거리면 금지(경계 포함), 중심 기준", function()
			expect(BuildPlacement.keepOutHit(CFG, at(50, 0), { base }, {})).toBe(true) -- 거리 40
			expect(BuildPlacement.keepOutHit(CFG, at(50.01, 0), { base }, {})).toBe(false)
			expect(BuildPlacement.keepOutHit(CFG, at(0, 0), { base }, {})).toBe(true) -- 안
			expect(BuildPlacement.keepOutHit(CFG, at(80, 80), { base }, {})).toBe(false)
		end)
		t.test("스폰 점에서 SpawnKeepOut 이하 거리면 금지(경계 포함)", function()
			local points = { { x = 100, z = 100 } }
			expect(BuildPlacement.keepOutHit(CFG, at(100, 80), {}, points)).toBe(true)
			expect(BuildPlacement.keepOutHit(CFG, at(100, 79.9), {}, points)).toBe(false)
			expect(BuildPlacement.keepOutHit(CFG, at(100, 80), {}, {})).toBe(false)
		end)
		t.test("여러 기지·점 중 하나라도 걸리면 true", function()
			local far = { Id = "far", X = 500, Z = 500, Yaw = 0, W = 20, D = 20, MinY = 0, MaxY = 1 }
			expect(BuildPlacement.keepOutHit(CFG, at(505, 505), { base, far }, { { x = 0, z = 900 } })).toBe(true)
			expect(BuildPlacement.keepOutHit(CFG, at(300, 300), { base, far }, { { x = 0, z = 900 } })).toBe(false)
		end)
	end)

	t.describe(
		"checkRemove 검사 순서: Invalid → WrongFaction → NotAlive → NotFound → NotOwner → TooFar",
		function()
			local function removeInput(extra)
				return overlay({
					Id = "B1",
					Faction = "Civilian",
					Alive = true,
					Exists = true,
					OwnerKey = "7",
					RequesterKey = "7",
					Distance = 10,
				}, extra)
			end
			t.test(
				"모든 조건이 어긋난 입력을 하나씩 고쳐 가며 순서대로 코드가 바뀐다",
				function()
					local input = removeInput({
						Id = "",
						Faction = "Military",
						Alive = false,
						Exists = false,
						OwnerKey = "8",
						Distance = 99,
					})
					local steps = {
						{ "Invalid", { Id = "B1" } },
						{ "WrongFaction", { Faction = "Civilian" } },
						{ "NotAlive", { Alive = true } },
						{ "NotFound", { Exists = true } },
						{ "NotOwner", { OwnerKey = "7" } },
						{ "TooFar", { Distance = 40 } },
						{ "Ok", {} },
					}
					for _, step in steps do
						expect(BuildPlacement.checkRemove(CFG, input)).toBe(step[1])
						overlay(input, step[2])
					end
				end
			)
			t.test(
				"Id 는 길이 1 이상 문자열, 설치자(OwnerKey == RequesterKey)만, 거리 경계 포함",
				function()
					expect(BuildPlacement.checkRemove(CFG, removeInput({ Id = 5 }))).toBe("Invalid")
					expect(BuildPlacement.checkRemove(CFG, removeInput({ Id = "<nil>" }))).toBe("Invalid")
					expect(BuildPlacement.checkRemove(CFG, removeInput({ OwnerKey = "<nil>" }))).toBe("NotOwner")
					expect(BuildPlacement.checkRemove(CFG, removeInput({ Distance = 40.01 }))).toBe("TooFar")
					expect(BuildPlacement.checkRemove(CFG, removeInput({ Distance = 0 / 0 }))).toBe("TooFar")
				end
			)
		end
	)

	t.describe("실제 Config.Build 연결", function()
		t.test(
			"진영 문자열과 Code 표가 Names·계약과 맞고, 실제 설정으로 모든 종류의 footprint 를 만든다",
			function()
				local Names = t.load("shared/Names")
				expect(BuildPlacement.FACTION).toBe(Names.Faction.Civilian)
				for _, kind in Registry.List do
					local box = BuildPlacement.footprint(RealConfig, kind, 0, 0, 0, 0)
					local size = RealConfig.Structures[kind].Footprint
					expect(box.W).toBe(size.w)
					expect(box.MaxY).toBe(size.h)
				end
				expect(BuildPlacement.snapYaw(RealConfig, 20)).toBe(15)
				local x1, _, x2 = BuildPlacement.wireEnds(RealConfig, { X = 0, Z = 0, Yaw = 0, W = 10, D = 1 })
				expect(x2 - x1).toBeNear(10 - 2 * RealConfig.Structures.Tripwire.PostInset, 1e-9)
			end
		)
	end)
end
