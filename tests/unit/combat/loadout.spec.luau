--!nonstrict
-- 4단계 순수 규칙 Logic/Loadout 스펙(계약 docs/stages/stage-4.md §3.4): 진영별 지급·해금·출처별 제거·슬롯 상한·장착 보정.
-- 사양 문장: "군대 기본 지급: 소총" / "민간인: 포인트로 해금한 것은 언제든 다시 꺼내 쓴다" /
--           "파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다" — 스폰마다 로드아웃을 처음부터 다시 만든다.
return function(t)
	local expect = t.expect
	local Loadout = t.load("shared/Logic/Loadout")
	local Combat = t.load("shared/Config/Combat")
	local Registry = t.load("shared/Data/Weapons")
	local Names = t.load("shared/Names")
	local Rng = t.load("shared/Util/Rng")
	local Code = Loadout.Code

	local PISTOL, SMG, SHOTGUN, RIFLE = "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1"

	-- 슬롯 값은 불투명: 만든 무기 ID 만 기록한다
	local function makeSlot(weaponId)
		return { Made = weaponId }
	end

	local function nothing()
		return false
	end

	local function unlocked(...)
		local set = {}
		for _, id in { ... } do
			set[id] = true
		end
		return function(itemId)
			return set[itemId] == true
		end
	end

	local function ids(state)
		local list = {}
		for _, entry in state.Entries do
			table.insert(list, entry.WeaponId)
		end
		return list
	end

	local function sources(state)
		local list = {}
		for _, entry in state.Entries do
			table.insert(list, entry.Source)
		end
		return list
	end

	local function rebuild(faction, isUnlocked, cfg)
		return Loadout.rebuild(cfg or Combat, Registry, faction, isUnlocked or nothing, makeSlot)
	end

	-- 구조 불변식: 정렬(Sort, 같으면 ID)·빈틈 없음·중복 없음·상한·장착 인덱스 범위
	local function checkInvariants(state, cfg)
		local seen = {}
		local previous = nil
		for index, entry in state.Entries do
			expect(seen[entry.WeaponId]).toBeNil()
			seen[entry.WeaponId] = true
			expect(table.find(Loadout.Sources, entry.Source) ~= nil).toBe(true)
			if previous ~= nil then
				local a, b = Registry.Info[previous].Sort, Registry.Info[entry.WeaponId].Sort
				expect(a < b or (a == b and previous < entry.WeaponId)).toBe(true)
			end
			previous = entry.WeaponId
			expect(state.Entries[index]).toBe(entry)
		end
		expect(#state.Entries <= (cfg or Combat).MaxSlots).toBe(true)
		if state.Equipped ~= nil then
			expect(state.Equipped >= 1 and state.Equipped <= #state.Entries).toBe(true)
		end
	end

	t.describe("출처 문자열", function()
		t.test("Loadout.Sources 는 Names.WeaponSource 의 값과 같다", function()
			local expected = {}
			for _, value in Names.WeaponSource do
				table.insert(expected, value)
			end
			table.sort(expected)
			local actual = table.clone(Loadout.Sources)
			table.sort(actual)
			expect(actual).toEqual(expected)
		end)
	end)

	t.describe("rebuild: 스폰마다 처음부터 다시 만든다", function()
		t.test("군대: 기본 지급 소총 한 자루(출처 Default), 자동 장착 1번", function()
			local state = rebuild("Military")
			expect(ids(state)).toEqual({ RIFLE })
			expect(sources(state)).toEqual({ "Default" })
			expect(state.Equipped).toBe(1)
			expect(state.Entries[1].Slot).toEqual({ Made = RIFLE })
		end)

		t.test("군대는 해금한 민간 무기를 받지 않는다(상품의 진영이 다르다)", function()
			local state = rebuild("Military", unlocked(PISTOL, SMG, SHOTGUN, RIFLE))
			expect(ids(state)).toEqual({ RIFLE })
		end)

		t.test("민간인: 아무것도 해금하지 않았으면 빈 상태(장착 nil)", function()
			local state = rebuild("Civilian")
			expect(state.Entries).toEqual({})
			expect(state.Equipped).toBeNil()
		end)

		t.test(
			"민간인: 해금한 무기는 스폰할 때마다 다시 꺼내 쓴다(출처 Unlocked, 같은 순서)",
			function()
				local isUnlocked = unlocked(SHOTGUN, PISTOL)
				for _ = 1, 3 do -- 사망·리스폰을 반복해도 같다
					local state = rebuild("Civilian", isUnlocked)
					expect(ids(state)).toEqual({ PISTOL, SHOTGUN })
					expect(sources(state)).toEqual({ "Unlocked", "Unlocked" })
					expect(state.Equipped).toBe(1)
				end
			end
		)

		t.test(
			"민간인이 4 종 모두 해금하면 Sort 순서(권총 → 기관단총 → 산탄총 → 소총)",
			function()
				local state = rebuild("Civilian", unlocked(RIFLE, SHOTGUN, SMG, PISTOL))
				expect(ids(state)).toEqual({ PISTOL, SMG, SHOTGUN, RIFLE })
				checkInvariants(state)
			end
		)

		t.test("해금 여부가 true 가 아닌 값(문자열 등)은 해금이 아니다", function()
			local state = rebuild("Civilian", function(itemId)
				if itemId == PISTOL then
					return "yes"
				end
				return itemId == SMG
			end)
			expect(ids(state)).toEqual({ SMG })
		end)

		t.test("괴수·진영 nil·모르는 진영은 빈 상태(해금 여부와 무관)", function()
			for _, faction in { "Monster", "Nobody", "" } do
				local state = rebuild(faction, unlocked(PISTOL, SMG, SHOTGUN, RIFLE))
				expect({ faction, #state.Entries }).toEqual({ faction, 0 })
				expect(state.Equipped).toBeNil()
			end
			local nilFaction = Loadout.rebuild(Combat, Registry, nil, unlocked(PISTOL), makeSlot)
			expect(nilFaction.Entries).toEqual({})
		end)

		t.test("호출할 때마다 새 State(이전 소지품·표를 공유하지 않는다)", function()
			local first = rebuild("Military")
			local second = rebuild("Military")
			expect(first).never.toBe(second)
			expect(first.Entries).never.toBe(second.Entries)
			Loadout.removeBySource(first, "Default")
			expect(#second.Entries).toBe(1)
		end)

		t.test("같은 무기가 Default 와 Unlocked 둘 다면 Default 하나만(Default 가 이긴다)", function()
			local cfg = table.clone(Combat)
			cfg.Loadout = { Defaults = { Civilian = { PISTOL } }, AutoEquipOnSpawn = true }
			local state = rebuild("Civilian", unlocked(PISTOL, SMG), cfg)
			expect(ids(state)).toEqual({ PISTOL, SMG })
			expect(sources(state)).toEqual({ "Default", "Unlocked" })
		end)

		t.test(
			"레지스트리에 없는 기본 지급 ID 는 건너뛰고, 기본 지급 목록의 중복은 하나로",
			function()
				local cfg = table.clone(Combat)
				cfg.Loadout = { Defaults = { Military = { "Wpn_Nope", RIFLE, RIFLE } }, AutoEquipOnSpawn = true }
				expect(ids(rebuild("Military", nothing, cfg))).toEqual({ RIFLE })
			end
		)

		t.test("슬롯 상한(MaxSlots)을 넘는 뒤쪽은 버린다(makeSlot 도 남는 것만 만든다)", function()
			local cfg = table.clone(Combat)
			cfg.MaxSlots = 2
			local made = {}
			local state = Loadout.rebuild(cfg, Registry, "Civilian", unlocked(PISTOL, SMG, SHOTGUN, RIFLE), function(id)
				table.insert(made, id)
				return { Made = id }
			end)
			expect(ids(state)).toEqual({ PISTOL, SMG })
			expect(made).toEqual({ PISTOL, SMG })
			cfg.MaxSlots = 0
			expect(#rebuild("Civilian", unlocked(PISTOL), cfg).Entries).toBe(0)
		end)

		t.test("AutoEquipOnSpawn 가 꺼져 있으면 장착 nil", function()
			local cfg = table.clone(Combat)
			cfg.Loadout = { Defaults = Combat.Loadout.Defaults, AutoEquipOnSpawn = false }
			local state = rebuild("Military", nothing, cfg)
			expect(#state.Entries).toBe(1)
			expect(state.Equipped).toBeNil()
		end)

		t.test("상품이 아닌 무기(ItemId nil)는 해금으로 받지 않는다", function()
			local registry = {
				List = { "Free_Gun", "Shop_Gun" },
				Info = {
					Free_Gun = { Sort = 1 },
					Shop_Gun = { Sort = 2, Faction = "Civilian", ItemId = "Shop_Gun" },
				},
			}
			local state = Loadout.rebuild(Combat, registry, "Civilian", function()
				return true
			end, makeSlot)
			expect(ids(state)).toEqual({ "Shop_Gun" })
		end)
	end)

	t.describe("give: Unknown → BadSource → Duplicate → Full → Ok", function()
		local function civilian()
			return rebuild("Civilian")
		end

		t.test(
			"정상 지급: 슬롯이 만들어지고 정렬 위치에 들어간다, 첫 무기면 바로 장착",
			function()
				local state = civilian()
				expect(Loadout.give(Combat, Registry, state, SHOTGUN, "Farmed", makeSlot)).toBe(Code.Ok)
				expect(ids(state)).toEqual({ SHOTGUN })
				expect(state.Equipped).toBe(1)
				expect(state.Entries[1].Slot).toEqual({ Made = SHOTGUN })
				expect(state.Entries[1].Source).toBe("Farmed")
			end
		)

		t.test(
			"앞 순서 무기를 나중에 얻으면 앞에 끼워 넣고, 장착 인덱스는 같은 무기를 계속 가리킨다",
			function()
				local state = civilian()
				Loadout.give(Combat, Registry, state, SHOTGUN, "Farmed", makeSlot)
				expect(Loadout.give(Combat, Registry, state, PISTOL, "Farmed", makeSlot)).toBe(Code.Ok)
				expect(ids(state)).toEqual({ PISTOL, SHOTGUN })
				expect(state.Equipped).toBe(2)
				expect(Loadout.equipped(state).WeaponId).toBe(SHOTGUN)
				Loadout.give(Combat, Registry, state, RIFLE, "Unlocked", makeSlot) -- 맨 뒤: 장착 그대로
				expect(state.Equipped).toBe(2)
				Loadout.give(Combat, Registry, state, SMG, "Farmed", makeSlot) -- 장착 무기 앞에 끼워 넣음
				expect(ids(state)).toEqual({ PISTOL, SMG, SHOTGUN, RIFLE })
				expect(Loadout.equipped(state).WeaponId).toBe(SHOTGUN)
				checkInvariants(state)
			end
		)

		t.test("Unknown: 레지스트리에 없거나 문자열이 아닌 무기", function()
			local state = civilian()
			for _, bad in { "Wpn_Nope", "", 5, true } do
				expect(Loadout.give(Combat, Registry, state, bad, "Farmed", makeSlot)).toBe(Code.Unknown)
			end
			expect(Loadout.give(Combat, Registry, state, nil, "Farmed", makeSlot)).toBe(Code.Unknown)
			expect(#state.Entries).toBe(0)
		end)

		t.test("BadSource: Names.WeaponSource 가 아닌 출처(대소문자 포함)", function()
			local state = civilian()
			for _, bad in { "Stolen", "farmed", "", 5 } do
				expect(Loadout.give(Combat, Registry, state, PISTOL, bad, makeSlot)).toBe(Code.BadSource)
			end
			expect(Loadout.give(Combat, Registry, state, PISTOL, nil, makeSlot)).toBe(Code.BadSource)
			expect(#state.Entries).toBe(0)
		end)

		t.test(
			"Duplicate: 이미 있는 무기(출처가 달라도) — 변경 없음, 슬롯 새로 만들지 않음",
			function()
				local state = civilian()
				Loadout.give(Combat, Registry, state, PISTOL, "Unlocked", makeSlot)
				local slot = state.Entries[1].Slot
				local made = 0
				local code = Loadout.give(Combat, Registry, state, PISTOL, "Farmed", function(id)
					made += 1
					return { Made = id }
				end)
				expect(code).toBe(Code.Duplicate)
				expect(made).toBe(0)
				expect(#state.Entries).toBe(1)
				expect(state.Entries[1].Source).toBe("Unlocked")
				expect(state.Entries[1].Slot).toBe(slot)
			end
		)

		t.test(
			"Farmed 로 들고 있던 무기를 Unlocked/Default 로 또 얻으면 출처만 올라간다(슬롯·장착 유지), 그 뒤 removeBySource(Farmed) 가 지우지 않는다",
			function()
				for _, source in { "Unlocked", "Default" } do
					local state = civilian()
					Loadout.give(Combat, Registry, state, PISTOL, "Farmed", makeSlot)
					Loadout.give(Combat, Registry, state, SHOTGUN, "Farmed", makeSlot)
					local slot = state.Entries[1].Slot
					local equippedBefore = state.Equipped
					local made = 0
					local code = Loadout.give(Combat, Registry, state, PISTOL, source, function(id)
						made += 1
						return { Made = id }
					end)
					expect(code).toBe(Code.Ok)
					expect(made).toBe(0)
					expect(#state.Entries).toBe(2)
					expect(state.Entries[1].Source).toBe(source)
					expect(state.Entries[1].Slot).toBe(slot)
					expect(state.Equipped).toBe(equippedBefore)
					expect(Loadout.removeBySource(state, "Farmed")).toBe(1)
					expect(ids(state)).toEqual({ PISTOL })
					checkInvariants(state)
				end
			end
		)

		t.test(
			"출처 올림은 한 방향뿐: 해금 → 파밍, Unlocked → Default 는 Duplicate 로 그대로",
			function()
				local state = civilian()
				Loadout.give(Combat, Registry, state, PISTOL, "Unlocked", makeSlot)
				expect(Loadout.give(Combat, Registry, state, PISTOL, "Farmed", makeSlot)).toBe(Code.Duplicate)
				expect(Loadout.give(Combat, Registry, state, PISTOL, "Default", makeSlot)).toBe(Code.Duplicate)
				expect(state.Entries[1].Source).toBe("Unlocked")
			end
		)

		t.test("코드 우선순위: Unknown > BadSource > Duplicate > Full", function()
			local state = civilian()
			Loadout.give(Combat, Registry, state, PISTOL, "Farmed", makeSlot)
			expect(Loadout.give(Combat, Registry, state, "Wpn_Nope", "Stolen", makeSlot)).toBe(Code.Unknown)
			expect(Loadout.give(Combat, Registry, state, PISTOL, "Stolen", makeSlot)).toBe(Code.BadSource)
			local tiny = table.clone(Combat)
			tiny.MaxSlots = 1
			expect(Loadout.give(tiny, Registry, state, PISTOL, "Farmed", makeSlot)).toBe(Code.Duplicate)
			expect(Loadout.give(tiny, Registry, state, SMG, "Farmed", makeSlot)).toBe(Code.Full)
		end)

		t.test(
			"Full: 슬롯 상한(MaxSlots)에 도달하면 더 받지 않는다(경계: 상한 - 1 개일 때는 Ok)",
			function()
				local cfg = table.clone(Combat)
				cfg.MaxSlots = 2
				local state = civilian()
				expect(Loadout.give(cfg, Registry, state, PISTOL, "Farmed", makeSlot)).toBe(Code.Ok)
				expect(Loadout.give(cfg, Registry, state, SMG, "Farmed", makeSlot)).toBe(Code.Ok)
				expect(Loadout.give(cfg, Registry, state, RIFLE, "Farmed", makeSlot)).toBe(Code.Full)
				expect(ids(state)).toEqual({ PISTOL, SMG })
			end
		)

		t.test("장착 중인 무기가 있으면 새로 받은 무기로 바꾸지 않는다", function()
			local state = civilian()
			Loadout.give(Combat, Registry, state, SMG, "Farmed", makeSlot)
			Loadout.give(Combat, Registry, state, RIFLE, "Farmed", makeSlot)
			expect(Loadout.equipped(state).WeaponId).toBe(SMG)
		end)
	end)

	t.describe("removeBySource: 파밍한 것은 잃으면 사라지고 해금한 것은 남는다", function()
		t.test(
			"민간인 시나리오: 해금 권총 + 파밍 소총 → 사망으로 파밍만 제거 → 다음 스폰에 해금 권총만",
			function()
				local isUnlocked = unlocked(PISTOL)
				local state = rebuild("Civilian", isUnlocked)
				expect(Loadout.give(Combat, Registry, state, RIFLE, "Farmed", makeSlot)).toBe(Code.Ok)
				expect(ids(state)).toEqual({ PISTOL, RIFLE })
				expect(Loadout.removeBySource(state, "Farmed")).toBe(1)
				expect(ids(state)).toEqual({ PISTOL })
				expect(Loadout.indexOf(state, RIFLE)).toBeNil()
				-- 사망·리스폰: 처음부터 다시
				expect(ids(rebuild("Civilian", isUnlocked))).toEqual({ PISTOL })
			end
		)

		t.test(
			"그 출처 항목만 지우고 개수를 돌려준다, 없으면 0 이고 아무것도 안 바뀐다",
			function()
				local state = rebuild("Civilian", unlocked(PISTOL))
				Loadout.give(Combat, Registry, state, SMG, "Farmed", makeSlot)
				Loadout.give(Combat, Registry, state, SHOTGUN, "Farmed", makeSlot)
				local equippedBefore = state.Equipped
				expect(Loadout.removeBySource(state, "Default")).toBe(0)
				expect(#state.Entries).toBe(3)
				expect(state.Equipped).toBe(equippedBefore)
				expect(Loadout.removeBySource(state, "Farmed")).toBe(2)
				expect(sources(state)).toEqual({ "Unlocked" })
				expect(Loadout.removeBySource(state, "Farmed")).toBe(0)
				expect(Loadout.removeBySource(state, "아무거나")).toBe(0)
			end
		)

		-- 장착 보정(같은 무기를 계속 가리킴 / 지워지면 같은 인덱스 → 앞쪽 / 남은 게 없으면 nil)
		-- 항목: { 설명, {무기 = 출처, ...를 Sort 순서로}, 장착 무기, 지울 출처, 기대 남은 무기, 기대 장착 무기 }
		for _, case in
			{
				{
					"장착 무기가 남으면 인덱스만 당겨진다",
					{ { PISTOL, "Farmed" }, { SMG, "Unlocked" }, { SHOTGUN, "Unlocked" } },
					SHOTGUN,
					"Farmed",
					{ SMG, SHOTGUN },
					SHOTGUN,
				},
				{
					"장착 무기가 지워지면 그 자리로 밀려 온 뒤쪽 슬롯",
					{ { PISTOL, "Unlocked" }, { SMG, "Farmed" }, { SHOTGUN, "Unlocked" } },
					SMG,
					"Farmed",
					{ PISTOL, SHOTGUN },
					SHOTGUN,
				},
				{
					"장착 무기가 지워지고 뒤쪽이 없으면 앞쪽",
					{ { PISTOL, "Unlocked" }, { SMG, "Unlocked" }, { SHOTGUN, "Farmed" } },
					SHOTGUN,
					"Farmed",
					{ PISTOL, SMG },
					SMG,
				},
				{
					"장착 무기가 지워지고 앞쪽도 지워지면 남은 뒤쪽",
					{ { PISTOL, "Farmed" }, { SMG, "Farmed" }, { SHOTGUN, "Unlocked" } },
					SMG,
					"Farmed",
					{ SHOTGUN },
					SHOTGUN,
				},
				{
					"전부 지워지면 장착 nil",
					{ { PISTOL, "Farmed" }, { SMG, "Farmed" } },
					PISTOL,
					"Farmed",
					{},
					nil,
				},
				{
					"장착 앞쪽만 지워도 같은 무기를 가리킨다",
					{ { PISTOL, "Farmed" }, { SMG, "Farmed" }, { SHOTGUN, "Unlocked" }, { RIFLE, "Unlocked" } },
					RIFLE,
					"Farmed",
					{ SHOTGUN, RIFLE },
					RIFLE,
				},
			}
		do
			t.test("장착 보정: " .. case[1], function()
				local state = Loadout.newState()
				for _, pair in case[2] do
					state.Entries[#state.Entries + 1] =
						{ WeaponId = pair[1], Source = pair[2], Slot = makeSlot(pair[1]) }
				end
				state.Equipped = Loadout.indexOf(state, case[3])
				Loadout.removeBySource(state, case[4])
				expect(ids(state)).toEqual(case[5])
				local equipped = Loadout.equipped(state)
				expect(if equipped ~= nil then equipped.WeaponId else nil).toBe(case[6])
				checkInvariants(state)
			end)
		end

		t.test("장착이 nil 이면 제거 뒤에도 nil", function()
			local state = Loadout.newState()
			state.Entries[1] = { WeaponId = PISTOL, Source = "Farmed", Slot = makeSlot(PISTOL) }
			state.Entries[2] = { WeaponId = SMG, Source = "Unlocked", Slot = makeSlot(SMG) }
			expect(Loadout.removeBySource(state, "Farmed")).toBe(1)
			expect(state.Equipped).toBeNil()
			expect(ids(state)).toEqual({ SMG })
		end)
	end)

	t.describe("equip · indexOf · equipped", function()
		t.test("equip: 1..슬롯 수의 정수만 Ok, 이미 장착 중인 슬롯도 Ok(변화 없음)", function()
			local state = rebuild("Civilian", unlocked(PISTOL, SMG, SHOTGUN))
			expect(Loadout.equip(state, 3)).toBe(Code.Ok)
			expect(state.Equipped).toBe(3)
			expect(Loadout.equip(state, 3)).toBe(Code.Ok)
			expect(state.Equipped).toBe(3)
			expect(Loadout.equip(state, 1)).toBe(Code.Ok)
			expect(state.Equipped).toBe(1)
		end)

		t.test(
			"BadSlot: 0·범위 밖·소수·문자열·nil·NaN·무한대 — 장착은 바뀌지 않는다",
			function()
				local state = rebuild("Civilian", unlocked(PISTOL, SMG))
				for _, bad in { 0, -1, 3, 1.5, "2", true, 0 / 0, math.huge, -math.huge } do
					expect(Loadout.equip(state, bad)).toBe(Code.BadSlot)
					expect(state.Equipped).toBe(1)
				end
				expect(Loadout.equip(state, nil)).toBe(Code.BadSlot)
				expect(Loadout.equip(Loadout.newState(), 1)).toBe(Code.BadSlot)
			end
		)

		t.test("indexOf / equipped", function()
			local state = rebuild("Civilian", unlocked(SMG, RIFLE))
			expect(Loadout.indexOf(state, SMG)).toBe(1)
			expect(Loadout.indexOf(state, RIFLE)).toBe(2)
			expect(Loadout.indexOf(state, PISTOL)).toBeNil()
			Loadout.equip(state, 2)
			expect(Loadout.equipped(state).WeaponId).toBe(RIFLE)
			expect(Loadout.equipped(Loadout.newState())).toBeNil()
		end)
	end)

	t.describe(
		"임의의 지급·제거·장착 순서에서도 구조 불변식이 유지된다(고정 시드)",
		function()
			t.test(
				"정렬·중복 없음·슬롯 상한·장착 인덱스가 항상 올바르고, 장착 무기는 지우지 않는 한 그대로",
				function()
					local rng = Rng.new(2024)
					local weaponIds = { PISTOL, SMG, SHOTGUN, RIFLE }
					local sourceNames = Loadout.Sources
					for _, maxSlots in { 2, 3, 4 } do
						local cfg = table.clone(Combat)
						cfg.MaxSlots = maxSlots
						for _ = 1, 20 do
							local state = Loadout.newState()
							for _ = 1, 40 do
								local action = rng:int(1, 3)
								local before = Loadout.equipped(state)
								if action == 1 then
									Loadout.give(
										cfg,
										Registry,
										state,
										rng:pick(weaponIds),
										rng:pick(sourceNames),
										makeSlot
									)
									if before ~= nil then
										expect(Loadout.equipped(state)).toBe(before) -- 받아도 들고 있던 무기가 바뀌지 않는다
									end
								elseif action == 2 then
									local source = rng:pick(sourceNames)
									Loadout.removeBySource(state, source)
									if before ~= nil and before.Source ~= source then
										expect(Loadout.equipped(state)).toBe(before)
									end
								else
									Loadout.equip(state, rng:int(0, #state.Entries + 1))
								end
								checkInvariants(state, cfg)
							end
						end
					end
				end
			)
		end
	)
end
