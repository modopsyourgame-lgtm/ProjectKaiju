--!nonstrict
-- 9b 스캐폴딩 정합 시험(설계자 작성, 통과 중): 조각 분할 도구 설정(Config.Fracture)이 게임 쪽(Config.Destruction·Config.Map)과 어긋나지 않는지, 값이 사양 범위인지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값 조정만 허용, 키 삭제·이름 변경은 요청). 계약: docs/stages/stage-9b.md §4·§9, 결정 D-231~D-240.
-- 사양 문장: "조각당 삼각형은 Config 상한(임시 2000) 이하" · "1 stud = 0.28m" · "조각 경계 합집합이 원본 경계와 일치(오차 1% 이내)" · "단면에는 'Interior' 재질".
return function(t)
	local Cfg = t.load("shared/Config/Fracture")
	local Destruction = t.load("shared/Config/Destruction")
	local MapCfg = t.load("shared/Config/Map")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function eachNumber(tbl, path, visit)
		for key, value in tbl do
			local name = path .. "." .. tostring(key)
			if type(value) == "table" then
				eachNumber(value, name, visit)
			elseif type(value) == "number" then
				visit(name, value)
			end
		end
	end

	t.describe("9b 스캐폴딩 정합: Config.Fracture", function()
		t.test("필수 섹션이 모두 있다", function()
			for _, name in
				{
					"Manifest",
					"Input",
					"Scale",
					"Decimate",
					"Grid",
					"Cut",
					"Merge",
					"Piece",
					"Support",
					"Checks",
					"Output",
					"Preview",
					"Timeouts",
					"Samples",
				}
			do
				t.expect(type(Cfg[name])).toBe("table")
			end
		end)

		t.test(
			"manifest 규칙은 Config.Destruction.Manifest 와 같은 값이다(Version·MaxPieces·MaxNameLength·BoundsTolerance·VolumeTolerance·MaxErrors)",
			function()
				for _, key in
					{ "Version", "MaxPieces", "MaxNameLength", "BoundsTolerance", "VolumeTolerance", "MaxErrors" }
				do
					t.expect(Cfg.Manifest[key]).toBe(Destruction.Manifest[key])
				end
			end
		)

		t.test("벽 구간 폭은 게임의 PieceWidth(Destruction.Grid·Map.Budget)와 같다", function()
			t.expect(Cfg.Grid.PieceWidth).toBe(Destruction.Grid.PieceWidth)
			t.expect(Cfg.Grid.PieceWidth).toBe(MapCfg.Budget.PieceWidth)
			t.expect(Cfg.Support.SupportSpread).toBe(Destruction.Grid.SupportSpread)
		end)

		t.test(
			"사양 고정값: 1 stud = 0.28 m · 조각 삼각형 상한 2000 · 경계 오차 1% · 단면 재질 Interior",
			function()
				t.expect(Cfg.Scale.MetersPerStud).toBe(0.28)
				t.expect(Cfg.Piece.MaxTriangles).toBe(2000)
				t.expect(Cfg.Checks.BoundsErrorRatio).toBe(0.01)
				t.expect(Cfg.Cut.CapMaterialName).toBe("Interior")
			end
		)

		t.test(
			"모든 수치는 유한한 양수다(음수·0·NaN 금지, 0 이 의미 있는 키는 없다)",
			function()
				local problems = {}
				eachNumber(Cfg, "Fracture", function(name, value)
					if not isPositive(value) then
						table.insert(problems, name .. " = " .. tostring(value))
					end
				end)
				t.expect(problems).toEqual({})
			end
		)

		t.test("범위 관계: 비율은 0~1, 목표·상한 순서, 층·크기 하한 <= 상한", function()
			t.expect(Cfg.Merge.MinVolumeRatio < 1).toBe(true)
			t.expect(Cfg.Decimate.MinRatio < 1).toBe(true)
			t.expect(Cfg.Decimate.TargetTolerance < 1).toBe(true)
			t.expect(Cfg.Piece.RetryRatioStep < 1).toBe(true)
			t.expect(Cfg.Checks.BoundsErrorRatio < 1).toBe(true)
			t.expect(Cfg.Cut.PlaneNudge < Cfg.Grid.PieceWidth / 10).toBe(true)
			t.expect(Cfg.Input.MinHeightStuds <= Cfg.Input.MaxHeightStuds).toBe(true)
			t.expect(Cfg.Input.MinFloors <= Cfg.Input.MaxFloors).toBe(true)
			t.expect(Cfg.Input.MaxFloors <= 99).toBe(true) -- 조각 이름의 층 자리가 2자리
			t.expect(Cfg.Input.NameReserve < Cfg.Manifest.MaxNameLength).toBe(true)
			t.expect(Cfg.Grid.MaxCellsPerFloor <= Cfg.Grid.MaxCells).toBe(true)
			t.expect(Cfg.Grid.MaxCellsPerFloor <= 999).toBe(true) -- 구간 번호 자리 <= 3 (NameReserve 가 가정)
			t.expect(Cfg.Piece.MaxTriangles < Cfg.Decimate.TargetTriangles).toBe(true)
			t.expect(Cfg.Timeouts.BuildingSeconds < Cfg.Timeouts.BlenderSeconds).toBe(true)
			t.expect(Cfg.Timeouts.BlenderSeconds <= Cfg.Timeouts.SelftestSeconds).toBe(true)
			t.expect(math.floor(Cfg.Output.DecimalPlaces)).toBe(Cfg.Output.DecimalPlaces)
		end)

		t.test("FBX 축 설정과 렌더 엔진 목록이 있다", function()
			t.expect(Cfg.Output.Fbx.AxisUp).toBe("Y")
			t.expect(Cfg.Output.Fbx.AxisForward).toBe("-Z")
			t.expect(#Cfg.Preview.EngineOrder >= 2).toBe(true)
		end)

		t.test(
			"샘플 2종: 이름은 건물명 규칙, 층 수 정수, 높이/층이 층 높이 > 0, 탑 샘플은 본체 층 < 전체 층",
			function()
				for _, key in { "Box", "LTower" } do
					local sample = Cfg.Samples[key]
					t.expect(string.match(sample.Name, "^[A-Za-z0-9_#%-]+$") ~= nil).toBe(true)
					t.expect(#sample.Name <= Cfg.Manifest.MaxNameLength - Cfg.Input.NameReserve).toBe(true)
					t.expect(math.floor(sample.Floors)).toBe(sample.Floors)
					t.expect(sample.HeightStuds / sample.Floors > 0).toBe(true)
					t.expect(
						sample.HeightStuds >= Cfg.Input.MinHeightStuds
							and sample.HeightStuds <= Cfg.Input.MaxHeightStuds
					)
						.toBe(true)
					t.expect(sample.SlabThickness < sample.HeightStuds / sample.Floors).toBe(true)
				end
				t.expect(Cfg.Samples.Box.Name ~= Cfg.Samples.LTower.Name).toBe(true)
				t.expect(Cfg.Samples.LTower.BodyFloors < Cfg.Samples.LTower.Floors).toBe(true)
				t.expect(Cfg.Samples.LTower.TowerSize <= Cfg.Samples.LTower.WingBWidth).toBe(true)
			end
		)
	end)
end
