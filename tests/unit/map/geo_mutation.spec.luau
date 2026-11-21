--!nonstrict
-- 3a단계 geo 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 각 변이체마다 같은 검사 묶음을 원본과 변이체에 적용해, 원본은 전부 통과하고 변이체는 지정한 검사 이름에서 실패해야 한다.
-- (검사 묶음은 coast.spec / navmask.spec / mapstreams.spec / mapgeom.spec / river.spec / mapspace.spec 의 핵심 규칙을 모듈 인자로 다시 쓴 것이다.)
-- D-377: 새 해안(동쪽 ∪ 남쪽 ∪ 내해 − 섬)·새 물길(큰 강·수로·호수·개울)에 맞춰 검사를 다시 썼고, 남쪽 바다·내해·섬·만 입구 변이체를 더했다.
return function(t)
	local Mutate = require("../../support/Mutate")
	local TestConfig = require("../../support/MapTestConfig")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local Coast = t.load("shared/Logic/Coast")
	local River = t.load("shared/Logic/River")
	local expect = t.expect

	local LOGIC = "src/shared/Logic/"

	-- 검사 묶음 { {이름, function(모듈) → boolean} } 을 모듈에 적용해 실패한 검사 이름 목록을 돌려준다(오류도 실패)
	local function failedChecks(module, checks)
		local failed = {}
		for _, check in checks do
			local ok, result = pcall(check[2], module)
			if not ok or result ~= true then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	-- 원본은 모두 통과, 변이체는 expectedName 검사에서 실패(그 밖의 검사에서도 실패할 수 있다)
	local function expectCaught(file, find, replace, checks, expectedName)
		local original = Mutate.original(LOGIC .. file)
		expect(failedChecks(original, checks)).toEqual({})
		local mutant = Mutate.load(LOGIC .. file, find, replace)
		local failed = failedChecks(mutant, checks)
		expect(#failed).toBeGreaterThan(0)
		expect(table.find(failed, expectedName) ~= nil).toBe(true)
	end

	local coastData = Coast.build(Map)
	local rivers = River.build(Map)

	-- 흔들림 0 으로 꺾은 단순 해안(만·섬 없음): 동쪽 (3000,-5000) → (3000,0) → (4000,2000) → (2000,3800), 남쪽 (-5000,3800) → (-1000,3000) → (2000,3800).
	-- 정확한 값으로 제어점 사이 보간을 검사하는 데 쓴다(원본 Coast 로 만든 데이터를 변이체에 넘긴다).
	local bentData = (function()
		local cfg = TestConfig.withSeed(Map, Map.Seed)
		cfg.Coast.Jitter = { Amplitude = 0, Wavelength = 700, Step = 100, Taper = 300 }
		cfg.Coast.Bay = nil
		cfg.Coast.Islands = {}
		cfg.Coast.Points = { { X = 0.8, Z = 0 }, { X = 0.8, Z = 0.5 }, { X = 0.9, Z = 0.7 }, { X = 0.7, Z = 0.88 } }
		cfg.Coast.South.Points = { { X = 0, Z = 0.88 }, { X = 0.4, Z = 0.8 }, { X = 0.7, Z = 0.88 } }
		return Coast.build(cfg)
	end)()

	t.describe("변이: 해안선 제어점 무시(shoreX 가 첫 구간만 쓴다)", function()
		local checks = {
			{
				"동쪽 해안선(x ≥ 0.80 은 바다) — shoreX 는 모든 꼭짓점에서 그 점의 x 이고 0.80 에서 육지 쪽으로만 흔들린다",
				function(M)
					for i = 1, #coastData.Points, 4 do
						local p = coastData.Points[i]
						local x = M.shoreX(coastData, p.z)
						if math.abs(x - p.x) > 1e-6 or x > 3000 or x < 3000 - Map.Coast.Jitter.Amplitude - 0.01 then
							return false
						end
					end
					return true
				end,
			},
			{
				"꺾인 해안: 제어점 사이는 선형 보간",
				function(M)
					return math.abs(M.shoreX(bentData, 1000) - 3500) < 0.05
						and math.abs(M.shoreX(bentData, 2900) - 3000) < 0.05
				end,
			},
			{
				"꺾인 해안은 같은 x 라도 z 에 따라 육지·바다가 갈린다",
				function(M)
					return M.isSea(bentData, 3500, 0) and not M.isSea(bentData, 3500, 2000)
				end,
			},
			{
				"해안 거리·깊이(꺾임 구간)",
				function(M)
					return M.depthAt(bentData, 3900, 1900) == 0 and M.signedDistance(bentData, 3101, 1900) < 0
				end,
			},
		}

		t.test(
			"제어점을 무시한 변이체는 '동쪽 해안선 … shoreX 는 모든 꼭짓점에서' 검사에서 잡힌다",
			function()
				expectCaught(
					"Coast.luau",
					"local i = segmentIndexZ(points, zc)",
					"local i = 1",
					checks,
					"동쪽 해안선(x ≥ 0.80 은 바다) — shoreX 는 모든 꼭짓점에서 그 점의 x 이고 0.80 에서 육지 쪽으로만 흔들린다"
				)
			end
		)

		t.test(
			"같은 변이체를 '꺾인 해안은 같은 x 라도 z 에 따라 육지·바다가 갈린다' 검사도 잡는다",
			function()
				local mutant = Mutate.load(LOGIC .. "Coast.luau", "local i = segmentIndexZ(points, zc)", "local i = 1")
				local failed = failedChecks(mutant, checks)
				expect(
					table.find(failed, "꺾인 해안은 같은 x 라도 z 에 따라 육지·바다가 갈린다")
						~= nil
				).toBe(true)
				expect(table.find(failed, "꺾인 해안: 제어점 사이는 선형 보간") ~= nil).toBe(true)
			end
		)

		t.test(
			"남쪽 해안선 보간(shoreZ)이 첫 구간만 쓰는 변이체도 '꺾인 남쪽 해안' 검사에서 잡힌다",
			function()
				local southChecks = {
					{
						"꺾인 남쪽 해안: 제어점 사이는 선형 보간",
						function(M)
							return math.abs(M.shoreZ(bentData, -3000) - 3400) < 0.05
								and math.abs(M.shoreZ(bentData, 500) - 3400) < 0.05
						end,
					},
				}
				expectCaught(
					"Coast.luau",
					"local i = segmentIndexX(points, xc)",
					"local i = 1",
					southChecks,
					"꺾인 남쪽 해안: 제어점 사이는 선형 보간"
				)
			end
		)
	end)

	t.describe(
		"변이: 바다 판정(동쪽 ∪ 남쪽 ∪ 내해 − 섬)에서 한 부분을 빼먹는다",
		function()
			local checks = {
				{
					"남쪽 바다: z ≥ 0.88 은 바다",
					function(M)
						return M.isSea(coastData, -3000, 4000) and M.isSea(coastData, 2000, 4500)
					end,
				},
				{
					"내해(만) 안은 바다이고 seaRegion 은 Bay",
					function(M)
						return M.isSea(coastData, 200, 2500) and M.seaRegion(coastData, 200, 2500) == "Bay"
					end,
				},
				{
					"섬 안은 육지(동쪽 바다 안인데도)이고 islandAt 이 Id 를 돌려준다",
					function(M)
						return not M.isSea(coastData, 4200, 1200)
							and M.islandAt(coastData, 4200, 1200) == "IslandE"
							and M.isSea(coastData, 4200, 300)
					end,
				},
				{
					"동쪽·남쪽 바다는 Outer",
					function(M)
						return M.seaRegion(coastData, 4000, 0) == "Outer"
							and M.seaRegion(coastData, -3000, 4500) == "Outer"
					end,
				},
				{
					"만 입구 아래 남쪽 해안선은 해안이 아니다(해안 거리가 입구 끝까지)",
					function(M)
						return M.distanceToShore(coastData, 200, 3850) > 500
					end,
				},
			}

			t.test(
				"남쪽 바다를 판정에서 빼면 '남쪽 바다: z ≥ 0.88 은 바다' 에서 잡힌다",
				function()
					expectCaught(
						"Coast.luau",
						"local sea = x > Coast.shoreX(data, z) or z > Coast.shoreZ(data, x) or inBay(data, x, z)",
						"local sea = x > Coast.shoreX(data, z) or inBay(data, x, z)",
						checks,
						"남쪽 바다: z ≥ 0.88 은 바다"
					)
				end
			)

			t.test(
				"내해를 판정에서 빼면 '내해(만) 안은 바다이고 seaRegion 은 Bay' 에서 잡힌다",
				function()
					expectCaught(
						"Coast.luau",
						"local sea = x > Coast.shoreX(data, z) or z > Coast.shoreZ(data, x) or inBay(data, x, z)",
						"local sea = x > Coast.shoreX(data, z) or z > Coast.shoreZ(data, x)",
						checks,
						"내해(만) 안은 바다이고 seaRegion 은 Bay"
					)
				end
			)

			t.test("섬이 바다를 덮지 않으면 '섬 안은 육지' 에서 잡힌다", function()
				expectCaught(
					"Coast.luau",
					"if sea and data.Islands ~= nil and #data.Islands > 0 and inIsland(data, x, z) then",
					"if false then",
					checks,
					"섬 안은 육지(동쪽 바다 안인데도)이고 islandAt 이 Id 를 돌려준다"
				)
			end)

			t.test(
				"seaRegion 이 내해를 Outer 로 돌려주면 '내해(만) 안은 바다이고 seaRegion 은 Bay' 에서 잡힌다",
				function()
					expectCaught(
						"Coast.luau",
						'return "Bay"',
						'return "Outer"',
						checks,
						"내해(만) 안은 바다이고 seaRegion 은 Bay"
					)
				end
			)

			t.test(
				"만 입구 구간을 해안에서 빼지 않으면 '만 입구 아래 남쪽 해안선은 해안이 아니다' 에서 잡힌다",
				function()
					expectCaught(
						"Coast.luau",
						"return (a.x + b.x) / 2 > x0 and (a.x + b.x) / 2 < x1",
						"return false",
						checks,
						"만 입구 아래 남쪽 해안선은 해안이 아니다(해안 거리가 입구 끝까지)"
					)
				end
			)
		end
	)

	t.describe("변이: 항행 비교 반대(>= → <)", function()
		local function mini(width, navMin)
			local cfg = {
				Size = 400,
				NavMinWidth = navMin,
				Raster = { CellSize = 10, BedStep = 0.5 },
				Coast = { Points = { { X = 0.9, Z = 0 }, { X = 0.9, Z = 1 } }, SeaDepth = 20, ShoreRampWidth = 40 },
				Rivers = {
					Order = { "A" },
					DepthPerWidth = 0.1,
					MinDepth = 2,
					MaxDepth = 10,
					A = {
						Kind = "Main",
						Points = { { X = 0.1, Z = 0.5, Width = width }, { X = 0.7, Z = 0.5, Width = width } },
					},
				},
			}
			return cfg, Coast.build(cfg), River.build(cfg)
		end

		local gridChecks = {
			{
				"폭이 기준과 같으면 항행 가능(>=)",
				function(NavMask)
					local cfg, c, r = mini(100, 100)
					return NavMask.isNavigableIn(NavMask.build(cfg, c, r), -100, 0)
				end,
			},
			{
				"폭이 기준보다 좁으면 항행 불가(협소)",
				function(NavMask)
					local cfg, c, r = mini(100, 101)
					return not NavMask.isNavigableIn(NavMask.build(cfg, c, r), -100, 0)
				end,
			},
			{
				"기본 설정: 하류 넓은 큰 강·수로는 항행 가능, 좁은 개울은 불가",
				function(NavMask)
					-- 기본 래스터(20 studs): 큰 강 (0.66, 0.31) 폭 480 · 수로 (0.30, 0.55) 폭 260 · 서쪽 개울 (0.08, 0.34) 폭 40
					local grid = NavMask.build(Map, coastData, rivers, nil, Coast)
					return NavMask.isNavigableIn(grid, 1600, -1900)
						and NavMask.isNavigableIn(grid, -2000, 500)
						and not NavMask.isNavigableIn(grid, -4200, -1600)
				end,
			},
		}

		t.test(
			"마스크 분류의 비교를 반대로 한 변이체는 '폭이 기준과 같으면 항행 가능' 검사에서 잡힌다",
			function()
				expectCaught(
					"NavMask.luau",
					"local navigable = width >= navMin",
					"local navigable = width < navMin",
					gridChecks,
					"폭이 기준과 같으면 항행 가능(>=)"
				)
			end
		)

		t.test(
			"같은 변이체를 '하류 넓은 큰 강·수로는 항행 가능, 좁은 개울은 불가' 검사도 잡는다",
			function()
				local mutant = Mutate.load(
					LOGIC .. "NavMask.luau",
					"local navigable = width >= navMin",
					"local navigable = width < navMin"
				)
				expect(
					table.find(
						failedChecks(mutant, gridChecks),
						"기본 설정: 하류 넓은 큰 강·수로는 항행 가능, 좁은 개울은 불가"
					) ~= nil
				).toBe(true)
			end
		)

		t.test(
			"구간 목록(reaches)의 비교를 반대로 한 변이체는 '구간의 점은 모두 폭 ≥ 기준' 검사에서 잡힌다",
			function()
				local checks = {
					{
						"구간의 점은 모두 폭 ≥ 기준이고 큰 강·수로·호수(본체 + 만 셋)가 각각 한 구간이다",
						function(NavMask)
							local reaches = NavMask.reaches(Map, rivers)
							if #reaches ~= 6 then
								return false
							end
							local expectedIds = { "Main", "Canal", "Lake", "LakeNorth", "LakeSouth", "LakeWest" } -- D-380: 호수는 물길 넷
							for i, reach in reaches do
								if reach.RiverId ~= expectedIds[i] or #reach.Points ~= #rivers[i].Points then
									return false
								end
								for _, p in reach.Points do
									if p.w < Map.NavMinWidth then
										return false
									end
								end
							end
							return true
						end,
					},
				}
				expectCaught(
					"NavMask.luau",
					"local bOk = b.w >= navMin",
					"local bOk = b.w < navMin",
					checks,
					"구간의 점은 모두 폭 ≥ 기준이고 큰 강·수로·호수(본체 + 만 셋)가 각각 한 구간이다"
				)
			end
		)
	end)

	t.describe("변이: 스트림 이름 충돌(두 이름이 같은 salt)", function()
		local checks = {
			{
				"스트림 이름의 salt 는 모두 서로 다르다",
				function(M)
					local seen = {}
					for _, name in M.Names do
						local s = M.salt(name)
						if seen[s] then
							return false
						end
						seen[s] = true
					end
					return true
				end,
			},
			{
				"FNV-1a 참조값('foobar')",
				function(M)
					return M.salt("foobar") == 0xBF9CF968
				end,
			},
		}

		t.test(
			"이름의 첫 글자만 해시하는 변이체는 'salt 는 모두 서로 다르다' 검사에서 잡힌다",
			function()
				expectCaught(
					"MapStreams.luau",
					"for i = 1, #name do",
					"for i = 1, 1 do",
					checks,
					"스트림 이름의 salt 는 모두 서로 다르다"
				)
			end
		)

		t.test("같은 변이체를 FNV 참조값 검사도 잡는다", function()
			local mutant = Mutate.load(LOGIC .. "MapStreams.luau", "for i = 1, #name do", "for i = 1, 1 do")
			expect(table.find(failedChecks(mutant, checks), "FNV-1a 참조값('foobar')") ~= nil).toBe(true)
		end)
	end)

	t.describe("변이: 그 밖의 핵심 규칙(레이아웃·도로가 기대는 판정)", function()
		t.test(
			"rectsOverlap 이 맞닿음도 겹침으로 보면 '맞닿기만 하면 겹침 아님' 에서 잡힌다",
			function()
				local checks = {
					{
						"맞닿기만 하면 겹침 아님",
						function(M)
							local a = { x0 = 0, z0 = 0, x1 = 10, z1 = 10 }
							return not M.rectsOverlap(a, { x0 = 10, z0 = 0, x1 = 20, z1 = 10 })
								and M.rectsOverlap(a, { x0 = 9.9, z0 = 0, x1 = 20, z1 = 10 })
						end,
					},
				}
				expectCaught(
					"MapGeom.luau",
					"b.x0 < a.x1 + g",
					"b.x0 <= a.x1 + g",
					checks,
					"맞닿기만 하면 겹침 아님"
				)
			end
		)

		t.test("강 안 판정에서 반폭 경계를 빼면 '정확히 반폭은 강 안' 에서 잡힌다", function()
			local cfg = {
				Size = 1000,
				Rivers = {
					Order = { "A" },
					DepthPerWidth = 0.1,
					MinDepth = 2,
					MaxDepth = 10,
					A = {
						Kind = "Main",
						Points = { { X = 0.1, Z = 0.5, Width = 10 }, { X = 0.9, Z = 0.5, Width = 50 } },
					},
				},
			}
			local checks = {
				{
					"정확히 반폭은 강 안",
					function(M)
						local list = M.build(cfg)
						return M.query(list, 0, 15).Inside and not M.query(list, 0, 15.001).Inside
					end,
				},
			}
			expectCaught(
				"River.luau",
				"local isInside = dist <= width / 2",
				"local isInside = dist < width / 2",
				checks,
				"정확히 반폭은 강 안"
			)
		end)

		t.test(
			"Yaw 회전 방향(부호)이 뒤집히면 'Yaw 90 이면 로컬 +X 가 월드 -Z' 에서 잡힌다",
			function()
				local checks = {
					{
						"Yaw 90 이면 로컬 +X(동)가 월드 -Z(북)로 간다",
						function(M)
							local x, z = M.rotate(90, 10, 0)
							return x == 0 and z == -10
						end,
					},
				}
				expectCaught(
					"MapSpace.luau",
					"return lx * c + lz * s, -lx * s + lz * c",
					"return lx * c + lz * s, lx * s + lz * c",
					checks,
					"Yaw 90 이면 로컬 +X(동)가 월드 -Z(북)로 간다"
				)
			end
		)
	end)
end
