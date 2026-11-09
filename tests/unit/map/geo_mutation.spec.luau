--!nonstrict
-- 3a단계 geo 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 각 변이체마다 같은 검사 묶음을 원본과 변이체에 적용해, 원본은 전부 통과하고 변이체는 지정한 검사 이름에서 실패해야 한다.
-- (검사 묶음은 coast.spec / navmask.spec / mapstreams.spec / mapgeom.spec / river.spec / mapspace.spec 의 핵심 규칙을 모듈 인자로 다시 쓴 것이다.)
return function(t)
	local Mutate = require("../../support/Mutate")
	local TestConfig = require("../../support/MapTestConfig")
	local Map = t.load("shared/Config/Map")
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

	t.describe("변이: 해안선 제어점 무시(shoreX 가 첫 구간만 쓴다)", function()
		local checks = {
			{
				"해안선 x≈0.77, 남쪽(z>0.85)에서 동쪽으로 휘어 x≈0.98 까지",
				function(M)
					return math.abs(M.shoreX(coastData, 3900) - 3600) < 1e-6
						and math.abs(M.shoreX(coastData, 5000) - 4800) < 1e-6
				end,
			},
			{
				"남쪽에서 휜 해안은 같은 x 라도 z 에 따라 육지·바다가 갈린다",
				function(M)
					return M.isSea(coastData, 3500, 0) and not M.isSea(coastData, 3500, 4000)
				end,
			},
			{
				"해안 거리·깊이(꺾임 구간)",
				function(M)
					return M.depthAt(coastData, 4400, 4200) == 0 and M.signedDistance(coastData, 2701, 4200) < 0
				end,
			},
		}

		t.test(
			"제어점을 무시한 변이체는 '해안선 x≈0.77 … x≈0.98' 검사에서 잡힌다",
			function()
				expectCaught(
					"Coast.luau",
					"local i = segmentIndex(points, zc)",
					"local i = 1",
					checks,
					"해안선 x≈0.77, 남쪽(z>0.85)에서 동쪽으로 휘어 x≈0.98 까지"
				)
			end
		)

		t.test("같은 변이체를 '남쪽에서 휜 해안' 검사도 잡는다", function()
			local mutant = Mutate.load(LOGIC .. "Coast.luau", "local i = segmentIndex(points, zc)", "local i = 1")
			expect(
				table.find(
					failedChecks(mutant, checks),
					"남쪽에서 휜 해안은 같은 x 라도 z 에 따라 육지·바다가 갈린다"
				) ~= nil
			).toBe(true)
		end)
	end)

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
				"기본 설정: 하류 넓은 강은 항행 가능, 상류 좁은 강은 불가",
				function(NavMask)
					local cfg = TestConfig.fast()
					local grid = NavMask.build(cfg, coastData, rivers)
					return NavMask.isNavigableIn(grid, 1600, -550) and not NavMask.isNavigableIn(grid, -4800, -4200)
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

		t.test("같은 변이체를 '하류 넓은 강은 항행 가능' 검사도 잡는다", function()
			local mutant = Mutate.load(
				LOGIC .. "NavMask.luau",
				"local navigable = width >= navMin",
				"local navigable = width < navMin"
			)
			expect(
				table.find(
					failedChecks(mutant, gridChecks),
					"기본 설정: 하류 넓은 강은 항행 가능, 상류 좁은 강은 불가"
				) ~= nil
			).toBe(true)
		end)

		t.test(
			"구간 목록(reaches)의 비교를 반대로 한 변이체는 '구간의 점은 모두 폭 ≥ 기준' 검사에서 잡힌다",
			function()
				local checks = {
					{
						"구간의 점은 모두 폭 ≥ 기준이고 본류 하류 한 구간이다",
						function(NavMask)
							local reaches = NavMask.reaches(Map, rivers)
							if #reaches ~= 1 or reaches[1].RiverId ~= "Main" then
								return false
							end
							for _, p in reaches[1].Points do
								if p.w < Map.NavMinWidth then
									return false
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
					"구간의 점은 모두 폭 ≥ 기준이고 본류 하류 한 구간이다"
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
