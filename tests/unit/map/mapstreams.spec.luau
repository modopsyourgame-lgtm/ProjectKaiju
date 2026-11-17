--!nonstrict
-- 3a단계 geo: MapStreams(FNV-1a salt·이름 붙은 Rng 스트림). 계약: docs/stages/stage-3a.md §3.2, 결정 D-055.
return function(t)
	local MapStreams = t.load("shared/Logic/MapStreams")
	local Rng = t.load("shared/Util/Rng")
	local Map = t.load("shared/Config/Map")
	local expect = t.expect

	local function firstValues(rng, count)
		local list = {}
		for _ = 1, count do
			table.insert(list, rng:float())
		end
		return list
	end

	-- Names 상수의 이름 문자열을 정렬해 모은다(pairs 순서에 의존하지 않게)
	local function allNames()
		local names = {}
		for _, name in MapStreams.Names do
			table.insert(names, name)
		end
		table.sort(names)
		return names
	end

	t.describe("salt: FNV-1a 32비트", function()
		t.test("알려진 참조값과 같다('' / 'a' / 'foobar')", function()
			expect(MapStreams.salt("")).toBe(0x811C9DC5)
			expect(MapStreams.salt("a")).toBe(0xE40C292C)
			expect(MapStreams.salt("foobar")).toBe(0xBF9CF968)
		end)

		t.test("항상 0 ~ 2^32-1 의 정수이고 같은 이름은 같은 값", function()
			for _, name in allNames() do
				local s = MapStreams.salt(name)
				expect(s).toBe(math.floor(s))
				expect(s).toBeGreaterThanOrEqual(0)
				expect(s).toBeLessThan(4294967296)
				expect(MapStreams.salt(name)).toBe(s)
			end
		end)
	end)

	t.describe(
		"스트림 이름은 유일하다(같은 이름을 두 곳이 쓰면 난수가 똑같아진다)",
		function()
			t.test("Names 상수의 이름 문자열과 salt 가 모두 서로 다르다", function()
				local seenName, seenSalt = {}, {}
				local count = 0
				for constant, name in MapStreams.Names do
					count += 1
					expect(type(name)).toBe("string")
					expect(seenName[name]).toBeNil()
					seenName[name] = constant
					local s = MapStreams.salt(name)
					if seenSalt[s] ~= nil then
						error("salt 충돌: " .. constant .. " 과 " .. seenSalt[s], 0)
					end
					seenSalt[s] = constant
				end
				expect(count).toBe(12) -- 계약 §3.2 표의 상수 개수 11 + D-377 항공형 괴수 스트림 SpawnMonsterAir
				expect(MapStreams.Names.SpawnMonsterAir).toBe("Spawn.MonsterAir")
			end)

			t.test("하위 키로 만든 이름도 서로 다르다(구역·마을·군집별 스트림)", function()
				local seen = {}
				for _, base in { MapStreams.Names.CityLots, MapStreams.Names.TownHouses, MapStreams.Names.ForestTrees } do
					for _, sub in { "HarborNorth", "LakeCity", "T01", "T02", 1, 2, 3, 40 } do
						local name = MapStreams.key(base, sub)
						expect(seen[name]).toBeNil()
						seen[name] = true
						local s = MapStreams.salt(name)
						expect(seen[s]).toBeNil()
						seen[s] = true
					end
				end
			end)

			t.test("key 는 '이름/하위키' 형식이고 문자열·숫자만 받는다", function()
				expect(MapStreams.key("Cities.Lots", "HarborNorth")).toBe("Cities.Lots/HarborNorth")
				expect(MapStreams.key("Forest.Trees", 12)).toBe("Forest.Trees/12")
				expect(function()
					MapStreams.key("Forest.Trees", nil)
				end).toThrow("하위키")
			end)
		end
	)

	t.describe("같은 시드 → 같은 수열, 다른 시드 → 다른 수열, 파생 스트림 독립", function()
		t.test("같은 시드·같은 이름이면 두 Streams 가 같은 수열을 낸다", function()
			local a = MapStreams.new(Rng, Map.Seed)
			local b = MapStreams.new(Rng, Map.Seed)
			expect(firstValues(MapStreams.get(a, "Towns.Sites"), 20)).toEqual(
				firstValues(MapStreams.get(b, "Towns.Sites"), 20)
			)
		end)

		t.test("다른 시드는 다른 수열", function()
			local a = MapStreams.new(Rng, 1)
			local b = MapStreams.new(Rng, 2)
			expect(firstValues(MapStreams.get(a, "Towns.Sites"), 5)).never.toEqual(
				firstValues(MapStreams.get(b, "Towns.Sites"), 5)
			)
		end)

		t.test(
			"get 은 호출 순서·횟수와 무관하게 항상 처음 상태의 새 생성기를 돌려준다",
			function()
				local streams = MapStreams.new(Rng, Map.Seed)
				local first = firstValues(MapStreams.get(streams, "Roads.Tiebreak"), 10)
				-- 다른 스트림을 많이 써도, 같은 스트림 객체를 계속 써도 다음 get 은 처음부터
				local other = MapStreams.get(streams, "Cities.Hubs")
				for _ = 1, 1000 do
					other:float()
				end
				local used = MapStreams.get(streams, "Roads.Tiebreak")
				for _ = 1, 50 do
					used:float()
				end
				expect(firstValues(MapStreams.get(streams, "Roads.Tiebreak"), 10)).toEqual(first)
				local fresh = MapStreams.new(Rng, Map.Seed)
				expect(firstValues(MapStreams.get(fresh, "Roads.Tiebreak"), 10)).toEqual(first) -- 다른 이름을 먼저 뽑지 않은 새 Streams 와도 같다
			end
		)

		t.test(
			"이름이 다른 스트림은 서로 다른 수열(모든 이름의 첫 8개 값이 쌍마다 다르다)",
			function()
				local streams = MapStreams.new(Rng, Map.Seed)
				local names = allNames()
				table.insert(names, MapStreams.key(MapStreams.Names.ForestTrees, 1))
				table.insert(names, MapStreams.key(MapStreams.Names.ForestTrees, 2))
				local seenFirst = {}
				for _, name in names do
					local values = firstValues(MapStreams.get(streams, name), 8)
					local fingerprint = table.concat(values, ",")
					if seenFirst[fingerprint] ~= nil then
						error(
							"스트림 " .. name .. " 이 " .. seenFirst[fingerprint] .. " 과 같은 수열이다",
							0
						)
					end
					seenFirst[fingerprint] = name
				end
			end
		)

		t.test("Streams 는 시드와 주입한 Rng 모듈을 담는다", function()
			local streams = MapStreams.new(Rng, 123)
			expect(streams.Seed).toBe(123)
			expect(streams.Rng).toBe(Rng)
		end)
	end)

	t.describe("오류 경로", function()
		t.test("빈 이름·문자열이 아닌 이름은 오류", function()
			local streams = MapStreams.new(Rng, 1)
			expect(function()
				MapStreams.get(streams, "")
			end).toThrow("이름")
			expect(function()
				MapStreams.get(streams, nil)
			end).toThrow("이름")
		end)

		t.test("new: Rng 모듈이 아니거나 시드가 숫자가 아니면 오류", function()
			expect(function()
				MapStreams.new({}, 1)
			end).toThrow("rngModule")
			expect(function()
				MapStreams.new(nil, 1)
			end).toThrow("rngModule")
			expect(function()
				MapStreams.new(Rng, "7")
			end).toThrow("seed")
			expect(function()
				MapStreams.new(Rng, 0 / 0)
			end).toThrow("seed")
		end)
	end)
end
