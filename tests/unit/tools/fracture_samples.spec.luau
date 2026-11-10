--!nonstrict
-- 9b fracture-lune: 커밋된 샘플 manifest(tools/fracture/samples/*.manifest.json, 진짜 파이프라인 산출물)를 9a 게임 코드로 검증한다. 계약: docs/stages/stage-9b.md §9, 결정 D-232.
-- 사양 문장: "manifest.json도 함께 출력한다" + "같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다" → 도구 출력은 BuildingManifest.validate·index 를 통과하고 Support 가 동작해야 한다.
-- 샘플이 아직 없으면 실패한다(fracture-blender 가 `lune run scripts/fracture selftest --update-samples` 로 만든 뒤 통과). 검사 하네스 자체는 generateBox 출력과 일부러 깨뜨린 복사본으로 따로 점검한다.
local serde = require("@lune/serde")

return function(t)
	local Manifest = t.load("shared/Logic/BuildingManifest")
	local Support = t.load("shared/Logic/Support")
	local Destruction = t.load("shared/Config/Destruction")
	local Cfg = t.load("shared/Config/Fracture")

	local SAMPLES_DIR = Cfg.Samples.Directory
	local SUFFIX = ".manifest.json"

	-- manifest 에 들어 있어야 하는 필드(삼각형 수·재질 같은 것은 manifest 에 없다)
	local TOP_KEYS = { Version = true, Name = true, Size = true, Floors = true, FloorHeight = true, Pieces = true }
	local PIECE_KEYS = {
		Name = true,
		Center = true,
		Size = true,
		Volume = true,
		Floor = true,
		Neighbors = true,
		SupportedBy = true,
	}

	-- manifest 하나를 감사한다. 문제 문구 목록(비어 있으면 통과). expectedName 은 파일 이름에서 온 건물명.
	local function audit(manifest, expectedName)
		local problems = {}
		local function add(text)
			table.insert(problems, text)
		end

		local ok, errors = Manifest.validate(Destruction.Manifest, manifest)
		if not ok then
			for _, message in errors do
				add("validate: " .. message)
			end
			return problems -- 형식이 깨졌으면 아래 규칙은 의미가 없다
		end

		if manifest.Name ~= expectedName then
			add("Name 이 파일 이름과 다르다: " .. manifest.Name .. " vs " .. expectedName)
		end
		for key in manifest do
			if not TOP_KEYS[key] then
				add("manifest 에 없어야 할 필드: " .. tostring(key))
			end
		end

		local count = #manifest.Pieces
		if count > Destruction.Manifest.MaxPieces then
			add("조각 수가 MaxPieces 를 넘는다: " .. count)
		end

		local hasGround = false
		local totalVolume = 0
		local tolerance = Destruction.Manifest.BoundsTolerance
		local size = manifest.Size
		for _, piece in manifest.Pieces do
			for key in piece do
				if not PIECE_KEYS[key] then
					add(piece.Name .. ": 조각에 없어야 할 필드 " .. tostring(key))
				end
			end
			-- 이름 = <건물명>_<층 2자리>_<구간 번호 또는 Core>, 층 자리 = Floor(합친 조각도 Primary 칸의 층)
			local floorText, sectionText = string.match(piece.Name, "^" .. expectedName .. "_(%d%d)_(%w+)$")
			if floorText == nil then
				add(piece.Name .. ": 이름이 <건물명>_<층 2자리>_<구간> 규칙이 아니다")
			else
				if tonumber(floorText) ~= piece.Floor then
					add(
						piece.Name
							.. ": 이름의 층("
							.. floorText
							.. ")과 Floor("
							.. piece.Floor
							.. ")가 다르다"
					)
				end
				if sectionText ~= "Core" and string.match(sectionText, "^%d%d+$") == nil then
					add(piece.Name .. ": 구간 자리는 2자리 이상 숫자 또는 Core 여야 한다")
				end
			end
			if piece.Floor == 0 then
				hasGround = true
			end
			totalVolume += piece.Volume
			local boxVolume = piece.Size.x * piece.Size.y * piece.Size.z
			if piece.Volume > boxVolume * (1 + Destruction.Manifest.VolumeTolerance) then
				add(piece.Name .. ": Volume 이 상자 부피보다 크다")
			end
			-- 조각 상자가 건물 경계(x∈±w/2, y∈[0,h], z∈±d/2) 안
			local halfX, halfY, halfZ = piece.Size.x / 2, piece.Size.y / 2, piece.Size.z / 2
			if
				piece.Center.x - halfX < -size.x / 2 - tolerance
				or piece.Center.x + halfX > size.x / 2 + tolerance
				or piece.Center.y - halfY < -tolerance
				or piece.Center.y + halfY > size.y + tolerance
				or piece.Center.z - halfZ < -size.z / 2 - tolerance
				or piece.Center.z + halfZ > size.z / 2 + tolerance
			then
				add(piece.Name .. ": 조각 상자가 건물 Size 밖으로 나간다")
			end
		end
		if not hasGround then
			add("Floor 0(접지) 조각이 없다")
		end
		if totalVolume <= 0 then
			add("Σ Volume 이 양수가 아니다")
		end
		return problems
	end

	-- 한 조각을 뺐을 때 무너지는 조각: Support 를 쓰지 않는 독립 기준 구현(층 오름차순으로 '접지이거나 서 있는 받침이 있으면 선다')
	local function referenceCollapsed(index, removed)
		local order = {}
		for i = 1, index.Count do
			order[i] = i
		end
		table.sort(order, function(a, b)
			if index.Floors[a] ~= index.Floors[b] then
				return index.Floors[a] < index.Floors[b]
			end
			return a < b
		end)
		local standing = {}
		for _, i in order do
			if not removed[i] then
				local supporters = index.SupportedBy[i]
				if #supporters == 0 then
					standing[i] = true
				else
					for _, s in supporters do
						if standing[s] then
							standing[i] = true
							break
						end
					end
				end
			end
		end
		local collapsed = {}
		for i = 1, index.Count do
			if not removed[i] and not standing[i] then
				table.insert(collapsed, i)
			end
		end
		return collapsed
	end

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

	t.describe("샘플 검사 하네스 점검(generateBox 출력과 일부러 깨뜨린 복사본)", function()
		local function harnessManifest()
			return Manifest.generateBox(
				Destruction.Grid,
				{ Name = "HarnessBox", Width = 24, Depth = 24, Floors = 3, FloorHeight = 12 }
			)
		end

		t.test("게임이 만든 박스 건물은 감사를 통과한다", function()
			t.expect(audit(harnessManifest(), "HarnessBox")).toEqual({})
		end)

		-- 조각 이름을 바꾸고 다른 조각의 이웃·받침 참조도 함께 바꾼다(이름 규칙만 깨고 참조 관계는 유지)
		local function renamePiece(m, old, new)
			for _, piece in m.Pieces do
				for i, name in piece.Neighbors do
					if name == old then
						piece.Neighbors[i] = new
					end
				end
				for i, name in piece.SupportedBy do
					if name == old then
						piece.SupportedBy[i] = new
					end
				end
				if piece.Name == old then
					piece.Name = new
				end
			end
		end

		t.test(
			"형식을 일부러 깬 복사본을 거부한다(이름 중복·비대칭 이웃·떠 있는 조각·건물 밖 조각·이름 규칙·층 불일치·삼각형 필드)",
			function()
				local breakers = {
					duplicateName = {
						function(m)
							m.Pieces[2].Name = m.Pieces[1].Name
						end,
						"validate:",
					},
					asymmetricNeighbor = {
						function(m)
							table.remove(m.Pieces[1].Neighbors, 1) -- 상대 쪽은 그대로 두어 비대칭
						end,
						"validate:",
					},
					floatingPiece = {
						function(m)
							m.Pieces[#m.Pieces].SupportedBy = {} -- 위층 조각이 받침 없이 떠 있다
						end,
						"validate:",
					},
					outsideBounds = {
						function(m)
							m.Pieces[1].Center.x = m.Size.x * 3
						end,
						"validate:",
					},
					badNameRule = {
						function(m)
							renamePiece(m, m.Pieces[3].Name, "Other_" .. m.Pieces[3].Name)
						end,
						"규칙이 아니다",
					},
					floorNameMismatch = {
						function(m)
							renamePiece(m, m.Pieces[#m.Pieces].Name, "HarnessBox_01_99") -- 마지막 조각은 2층(Floor 2)이다
						end,
						"Floor(",
					},
					triangleField = {
						function(m)
							m.Pieces[1].Triangles = 312
						end,
						"없어야 할 필드",
					},
					wrongBuildingName = {
						function(m)
							m.Name = "Elsewhere"
						end,
						"파일 이름과 다르다",
					},
				}
				for label, entry in breakers do
					local broken = harnessManifest()
					entry[1](broken)
					local text = table.concat(audit(broken, "HarnessBox"), "; ")
					if string.find(text, entry[2], 1, true) == nil then
						error(
							"깨뜨린 복사본("
								.. label
								.. ")을 감사가 기대한 이유("
								.. entry[2]
								.. ")로 거부하지 않았다: "
								.. text
						)
					end
				end
			end
		)

		t.test("붕괴 기준 구현은 게임 Support.remove 와 같은 답을 낸다(하네스 건물)", function()
			local index = Manifest.index(harnessManifest())
			for i = 1, index.Count do
				local alive = Support.newAlive(index)
				local collapsed = Support.remove(index, alive, { i })
				t.expect(collapsed).toEqual(referenceCollapsed(index, { [i] = true }))
			end
		end)
	end)

	t.describe("커밋된 샘플 manifest", function()
		local files = t.listFiles(SAMPLES_DIR, SUFFIX)
		local sampleNames = { Cfg.Samples.Box.Name, Cfg.Samples.LTower.Name }

		t.test(
			"샘플이 2개 이상 커밋돼 있고 Config 의 두 샘플(박스·L 자 탑)이 들어 있다",
			function()
				t.expect(#files).toBeGreaterThanOrEqual(2)
				for _, name in sampleNames do
					t.expect(table.find(files, SAMPLES_DIR .. "/" .. name .. SUFFIX)).toBeTruthy()
				end
			end
		)

		for _, path in files do
			local name = string.sub(string.match(path, "[^/]+$"), 1, -#SUFFIX - 1)
			local manifest = serde.decode("json", t.readFile(path))

			t.describe(name, function()
				t.test(
					"BuildingManifest.validate(Destruction.Manifest)·index 를 통과하고 이름·층·접지·경계·부피 규칙을 지킨다",
					function()
						t.expect(audit(manifest, name)).toEqual({})
						local index = Manifest.index(manifest)
						t.expect(index.Count).toBe(#manifest.Pieces)
						t.expect(#index.Grounded).toBeGreaterThan(0)
						t.expect(index.TotalVolume).toBeGreaterThan(0)
					end
				)

				t.test(
					"Config.Samples 의 층 수·높이·가로·세로와 맞는다(1% 이내, 사양: 목표 높이에 맞춰 스케일)",
					function()
						local spec = nil
						for _, candidate in { Cfg.Samples.Box, Cfg.Samples.LTower } do
							if candidate.Name == name then
								spec = candidate
							end
						end
						if spec == nil then
							return -- Config 에 없는 추가 샘플은 형식 검사만 한다
						end
						t.expect(manifest.Floors).toBe(spec.Floors)
						local ratio = Cfg.Checks.BoundsErrorRatio
						t.expect(math.abs(manifest.Size.y - spec.HeightStuds) / spec.HeightStuds)
							.toBeLessThanOrEqual(ratio)
						t.expect(manifest.FloorHeight)
							.toBeNear(spec.HeightStuds / spec.Floors, 0.01 * spec.HeightStuds / spec.Floors)
						local width = spec.Width or spec.WingAWidth
						local depth = spec.Depth or spec.WingBDepth
						t.expect(math.abs(manifest.Size.x - width) / width).toBeLessThanOrEqual(ratio)
						t.expect(math.abs(manifest.Size.z - depth) / depth).toBeLessThanOrEqual(ratio)
						t.expect(#manifest.Pieces).toBeGreaterThanOrEqual(2)
					end
				)

				t.test(
					"게임 훅과 맞는다: 조각 하나를 제거하면 무너지는 조각이 SupportedBy 역간선 계산과 정확히 같다",
					function()
						local index = Manifest.index(manifest)
						for i = 1, index.Count do
							local alive = Support.newAlive(index)
							local collapsed = Support.remove(index, alive, { i })
							local expected = referenceCollapsed(index, { [i] = true })
							if #collapsed ~= #expected then
								error(
									string.format(
										"조각 %d(%s) 제거: 무너진 조각 수 %d, 기대 %d",
										i,
										manifest.Pieces[i].Name,
										#collapsed,
										#expected
									)
								)
							end
							for k = 1, #expected do
								if collapsed[k] ~= expected[k] then
									error(
										string.format(
											"조각 %d(%s) 제거: 무너진 목록이 기준과 다르다",
											i,
											manifest.Pieces[i].Name
										)
									)
								end
							end
							-- 무너진 조각은 전부 제거한 조각보다 위층이다(받침 없이 아래가 무너지는 일은 없다)
							for _, fell in collapsed do
								t.expect(index.Floors[fell]).toBeGreaterThan(index.Floors[i])
							end
						end
					end
				)

				t.test(
					"접지(Floor 0) 조각을 모두 제거하면 나머지 조각이 전부 연쇄 붕괴한다(모든 조각이 접지로 이어진다)",
					function()
						local index = Manifest.index(manifest)
						local alive = Support.newAlive(index)
						local removed = {}
						for _, i in index.Grounded do
							table.insert(removed, i)
						end
						local collapsed = Support.remove(index, alive, removed)
						t.expect(#collapsed).toBe(index.Count - #removed)
						t.expect(Support.aliveCount(alive)).toBe(0)
					end
				)
			end)
		end
	end)
end
