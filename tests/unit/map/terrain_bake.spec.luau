--!nonstrict
-- 구운 지형(D-407) 검사. 두 가지를 본다:
--   ① 열쇠 규칙(Logic/TerrainBake) — 계획 해시가 바뀌거나 지형 설정이 바뀌면 열쇠가 바뀌고, 같으면 같다. 비교 도구(diff)가 다른 항목을 잡는다(변이 시험 몫).
--   ② 장소 파일에 구워 둔 지형이 지금 소스와 같은가 — baked/terrain.manifest.json(scripts/bake_map 이 쓴다)의 계획 해시·열쇠·복셀 전체 요약이
--      지금 소스로 계산한 값과 같아야 한다. 맵 계획(Config.Map)·지형 설정(Config.MapBuild.Terrain)·지형 규칙 코드를 바꾸고 다시 굽지 않으면 여기서 실패하고, 어떻게 고치는지 알려 준다.
-- 계산은 계획 생성(약 20초) + 연산 목록 + chunkData 전체라 이 스펙은 30초 안팎 걸린다(tests/run COST_HINTS).
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local TerrainBake = require("../../../src/shared/Logic/TerrainBake")
local PlanHash = require("../../../src/shared/Logic/PlanHash")
local MapBuild = require("../../../src/shared/Config/MapBuild")
local TerrainBakeData = require("../../../tools/map/lib/TerrainBakeData")

local MANIFEST = "baked/terrain.manifest.json"
local HOW_TO_FIX =
	"맵 계획·지형 설정·지형 규칙을 바꿨으면 지형을 다시 구워야 한다: 프로젝트 루트에서 `lune run scripts/bake_map` (Roblox Studio 를 모두 닫은 뒤, 약 3분) 을 실행하고 baked/terrain.manifest.json 을 커밋한다."

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value do
		copy[k] = deepCopy(v)
	end
	return copy
end

return function(t)
	local expect = t.expect

	t.describe("구운 지형 열쇠(Logic/TerrainBake)", function()
		local terrain = MapBuild.Terrain

		t.test("같은 계획 해시·같은 지형 설정이면 같은 열쇠(16자리 16진)", function()
			local a = TerrainBake.key(PlanHash, "da71545e885a4e09", terrain)
			local b = TerrainBake.key(PlanHash, "da71545e885a4e09", deepCopy(terrain))
			expect(a).toBe(b)
			expect(#a).toBe(16)
			expect(string.find(a, "^%x+$") ~= nil).toBe(true)
		end)

		t.test("계획 해시가 다르면 열쇠가 다르다", function()
			expect(
				TerrainBake.key(PlanHash, "da71545e885a4e09", terrain)
					~= TerrainBake.key(PlanHash, "da71545e885a4e0a", terrain)
			).toBe(true)
		end)

		t.test(
			"심해 시작 x(D-408)가 다르면 열쇠가 다르고, 계산식은 정규화 x × 한 변 - 절반이다",
			function()
				local a = TerrainBake.key(PlanHash, "da71545e885a4e09", terrain, 5700)
				expect(a ~= TerrainBake.key(PlanHash, "da71545e885a4e09", terrain, 5704)).toBe(true)
				expect(a ~= TerrainBake.key(PlanHash, "da71545e885a4e09", terrain, nil)).toBe(true)
				expect(TerrainBake.deepSeaX({ Size = 15000, Coast = { DeepSea = { X = 0.88 } } })).toBe(5700)
				expect(TerrainBake.deepSeaX({ Size = 15000, Coast = {} })).toBeNil()
			end
		)

		t.test(
			"계획이 같아도 지형 설정(눈선·재질·타일 크기 …)이 다르면 열쇠가 다르다",
			function()
				local base = TerrainBake.key(PlanHash, "da71545e885a4e09", terrain)
				for key, value in terrain do
					local changed = deepCopy(terrain)
					if type(value) == "number" then
						changed[key] = value + 4
					elseif type(value) == "string" then
						changed[key] = value .. "x"
					elseif type(value) == "boolean" then
						changed[key] = not value
					else
						continue
					end
					expect(TerrainBake.key(PlanHash, "da71545e885a4e09", changed) ~= base).toBe(true)
				end
			end
		)
	end)

	t.describe("구운 지형 manifest 비교(diff)", function()
		local current = {
			PlanHash = "a",
			BakeKey = "b",
			VoxelDigest = "c",
			Ops = 10,
			VoxelCells = 20,
		}

		t.test("모두 같으면 문제가 없다", function()
			expect(#TerrainBakeData.diff(deepCopy(current), current)).toBe(0)
		end)

		t.test("항목 하나가 다를 때마다 정확히 한 줄을 돌려준다", function()
			for _, key in { "PlanHash", "BakeKey", "VoxelDigest", "Ops", "VoxelCells" } do
				local manifest = deepCopy(current)
				manifest[key] = if type(current[key]) == "number" then current[key] + 1 else "다름"
				local problems = TerrainBakeData.diff(manifest, current)
				expect(#problems).toBe(1)
			end
		end)

		t.test("manifest 항목이 빠져 있어도 다른 값으로 잡는다", function()
			local manifest = deepCopy(current)
			manifest.VoxelDigest = nil
			expect(#TerrainBakeData.diff(manifest, current)).toBe(1)
		end)
	end)

	t.describe("장소 파일에 구워 둔 지형이 지금 소스와 같다(baked/terrain.manifest.json)", function()
		t.test(
			"manifest 가 있고, 계획 해시·열쇠·복셀 전체 요약이 지금 소스의 값과 같다",
			function()
				if not fs.isFile(MANIFEST) then
					error("구운 지형 manifest 가 없다(" .. MANIFEST .. "). " .. HOW_TO_FIX, 0)
				end
				local manifest = serde.decode("json", fs.readFile(MANIFEST))
				expect(manifest.Format).toBe(1)
				local current = TerrainBakeData.compute()
				local problems = TerrainBakeData.diff(manifest, current)
				if #problems > 0 then
					error(
						"구운 지형이 지금 소스와 다르다.\n  - "
							.. table.concat(problems, "\n  - ")
							.. "\n"
							.. HOW_TO_FIX,
						0
					)
				end
			end
		)
	end)
end
