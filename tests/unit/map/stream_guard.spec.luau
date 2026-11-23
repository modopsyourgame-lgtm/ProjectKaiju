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
			expect(Cfg.GiveUpSeconds > Cfg.RetrySeconds).toBe(true) -- 포기 전에 한 번은 다시 확인한다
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
			expect(StreamGuard.decide(true, 0, 100, 15)).toBe("Show") -- 한참 기다린 뒤에 지형이 와도 보인다(포기보다 앞선다)
		end)

		t.test("지형이 없으면 포기 시간 전까지 기다린다", function()
			expect(StreamGuard.decide(false, 10, 10, 15)).toBe("Wait")
			expect(StreamGuard.decide(false, 10, 24.9, 15)).toBe("Wait")
		end)

		t.test("지형이 없고 포기 시간이 지나면 포기하고 보인다(경계 포함)", function()
			expect(StreamGuard.decide(false, 10, 25, 15)).toBe("GiveUp")
			expect(StreamGuard.decide(false, 10, 1000, 15)).toBe("GiveUp")
		end)

		t.test("시각이 거꾸로 가거나 숫자가 이상하면 대기한 시간을 0 으로 본다", function()
			expect(StreamGuard.decide(false, 50, 10, 15)).toBe("Wait")
			expect(StreamGuard.decide(false, 0 / 0, 10, 15)).toBe("Wait")
			expect(StreamGuard.decide(false, 10, 0 / 0, 15)).toBe("Wait")
		end)
	end)

	t.describe("nextCheck", function()
		t.test("지금 + 재확인 간격(음수면 0)", function()
			expect(StreamGuard.nextCheck(5, 0.4)).toBe(5.4)
			expect(StreamGuard.nextCheck(5, -3)).toBe(5)
		end)
	end)
end
