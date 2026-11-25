--!nonstrict
-- 스트리밍 지형 보호(D-411) 순수 규칙·설정 검사. 컨트롤러(TerrainGuardController)의 레이·속성 쓰기는 Roblox 전용이라 Studio 실측(docs/map/README.md)으로 본다.
local StreamGuard = require("../../../src/shared/Logic/StreamGuard")
local Cfg = require("../../../src/shared/Config/StreamGuard")
local Names = require("../../../src/shared/Names")

return function(t)
	local expect = t.expect

	t.describe("설정", function()
		t.test(
			"보호 폴더는 Workspace.Map 아래 건물·나무·도로·기지 폴더 이름과 같다(Names.Folder)",
			function()
				local wanted = {
					Names.Folder.MapBuildings,
					Names.Folder.MapTrees,
					Names.Folder.MapRoads,
					Names.Folder.MapBases,
				}
				local got = table.clone(Cfg.Folders)
				table.sort(wanted)
				table.sort(got)
				expect(got).toEqual(wanted)
			end
		)

		t.test("수치가 올바른 범위다", function()
			expect(Cfg.Enabled).toBe(true)
			expect(Cfg.RaysPerFrame >= 1).toBe(true)
			expect(Cfg.RayStartUp >= 0).toBe(true)
			expect(Cfg.RayLength > 0).toBe(true)
			expect(Cfg.RetrySeconds > 0).toBe(true)
			expect(Cfg.SlowAfterSeconds > Cfg.RetrySeconds).toBe(true)
			expect(Cfg.SlowRetrySeconds > Cfg.RetrySeconds).toBe(true)
			expect(Cfg.HiddenModifier > 0 and Cfg.HiddenModifier <= 1).toBe(true)
		end)
	end)

	t.describe("isGuarded", function()
		t.test("보호 폴더만 true", function()
			for _, name in Cfg.Folders do
				expect(StreamGuard.isGuarded(Cfg.Folders, name)).toBe(true)
			end
			for _, name in { "Other", "", "buildings", "Terrain", "BuildingPieces" } do
				expect(StreamGuard.isGuarded(Cfg.Folders, name)).toBe(false)
			end
			expect(StreamGuard.isGuarded({}, "Trees")).toBe(false)
		end)
	end)

	t.describe("decide", function()
		t.test("아래에 지형이 있으면 언제나 보인다", function()
			expect(StreamGuard.decide(true, 0, 0, 15)).toBe("Show")
			expect(StreamGuard.decide(true, 0, 100, 15)).toBe("Show")
		end)

		t.test("지형이 늦으면 가린 상태로 다시 확인한다", function()
			expect(StreamGuard.decide(false, 10, 10, 15)).toBe("Wait")
			expect(StreamGuard.decide(false, 10, 24.9, 15)).toBe("Wait")
		end)

		t.test("오래 기다려도 지형이 없으면 계속 가린 채 확인한다", function()
			expect(StreamGuard.decide(false, 10, 25, 15)).toBe("WaitSlow")
			expect(StreamGuard.decide(false, 10, 1000, 15)).toBe("WaitSlow")
		end)

		t.test("시각이 거꾸로 가거나 숫자가 이상하면 대기한 시간을 0 으로 본다", function()
			expect(StreamGuard.decide(false, 50, 10, 15)).toBe("Wait")
			expect(StreamGuard.decide(false, 0 / 0, 10, 15)).toBe("Wait")
			expect(StreamGuard.decide(false, 10, 0 / 0, 15)).toBe("Wait")
		end)
	end)

	t.describe("게시 버전 48 공군기지의 부분 스트리밍", function()
		local function check(kind, length, probe)
			return StreamGuard.checkFootprint(kind, length, Cfg, 1, Cfg.RaysPerFrame, probe)
		end

		t.test("맵 가장자리 나무는 맵 안쪽만 검사한다", function()
			local half = 7500
			expect(StreamGuard.treeProbeAxis(-7473.97, -32, half)).toBe(-7473.97)
			expect(StreamGuard.treeProbeAxis(7468, 32, half)).toBe(7468)
			expect(StreamGuard.treeProbeAxis(7475, -32, half)).toBe(7443)
		end)

		t.test("Tree08359 밑면보다 낮은 임시 지면과 주변 누락을 각각 구분한다", function()
			local bottom = 87.869
			local function supports(centerHeight, edgeLoaded)
				return check("Tree", 0, function(x, z, center)
					if center then
						return StreamGuard.hasGround(centerHeight, bottom - Cfg.TreeGroundTolerance)
					end
					return (x ~= 0 or z ~= -32) or edgeLoaded
				end)
			end
			expect(supports(81.67, true)).toBe(false)
			expect(supports(89.87, false)).toBe(false)
			expect(supports(89.87, true)).toBe(true)
		end)

		t.test("RA00085#3·RA00114는 중심과 한 끝만 준비되면 가려 둔다", function()
			for _, road in { { 160, 1 }, { 120, -1 } } do
				local length, missingSide = road[1], road[2]
				expect(check("Road", length, function(_, z)
					return math.abs(z - missingSide * length * 0.48) > 0.01
				end)).toBe(false)
			end
			expect(check("Road", 160, function()
				return StreamGuard.hasGround(25.50, nil)
			end)).toBe(true)
		end)

		t.test("긴 다리는 끝과 중간을 확인하며 수면 위 상판도 표시한다", function()
			local points = {}
			expect(check("Road", 1000, function(_, z)
				table.insert(points, z)
				return StreamGuard.hasGround(0, nil)
			end)).toBe(true)
			table.sort(points)
			expect(points[1]).toBe(-480)
			expect(points[#points]).toBe(480)
			for i = 2, #points do
				expect(points[i] - points[i - 1] <= Cfg.RoadSampleSpacing).toBe(true)
			end
		end)

		t.test(
			"한 프레임에 한 지점씩 이어가고 누락 이후에는 중심부터 다시 확인한다",
			function()
				local function yes()
					return true
				end
				local ready, cursor, used = StreamGuard.checkFootprint("Tree", 0, Cfg, 1, 0, yes)
				expect(ready == nil and cursor == 1 and used == 0).toBe(true)
				for _ = 1, 4 do
					ready, cursor, used = StreamGuard.checkFootprint("Tree", 0, Cfg, cursor, 1, yes)
					expect(ready == nil and used == 1).toBe(true)
				end
				ready, cursor, used = StreamGuard.checkFootprint("Tree", 0, Cfg, cursor, 1, function()
					return false
				end)
				expect(ready == false and cursor == 1 and used == 1).toBe(true)
				ready, cursor, used = StreamGuard.checkFootprint("Tree", 0, Cfg, cursor, 5, yes)
				expect(ready == true and used == 5).toBe(true)
				ready, cursor, used = StreamGuard.checkFootprint("Center", 1000, Cfg, 1, 1, yes)
				expect(ready == true and used == 1).toBe(true)
			end
		)
	end)

	t.describe("nextCheck", function()
		t.test("지금 + 재확인 간격(음수면 0)", function()
			expect(StreamGuard.nextCheck(5, 0.4)).toBe(5.4)
			expect(StreamGuard.nextCheck(5, -3)).toBe(5)
		end)
	end)
end
