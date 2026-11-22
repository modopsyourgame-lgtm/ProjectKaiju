--!nonstrict
-- 10a단계 farm-logic 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 대상: 검사 순서·경계(포함/제외)·재충전 시계 되감김·가중 추첨 경계와 난수 1회·제외 규칙·장부 세대(Epoch)·해금 우선 Source·배치 부호·창 배치.
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Registry = t.load("shared/Data/Vehicles")
	local LOGIC = "src/shared/Logic/"

	local function same(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then
			return a == b
		end
		for key, value in a do
			if not same(value, b[key]) then
				return false
			end
		end
		for key in b do
			if a[key] == nil then
				return false
			end
		end
		return true
	end
	local function near(a, b)
		return math.abs(a - b) < 1e-9
	end
	-- base 에 extra 를 덮어쓴다("<nil>" 은 지운다)
	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end
	local function fixed(value)
		return function()
			return value
		end
	end
	-- "A=1;B=x;C=true" → { A = 1, B = "x", C = true }
	local function kv(text)
		local out = {}
		for key, value in string.gmatch(text, "([%w_]+)=([^;]*)") do
			out[key] = if value == "true" then true elseif value == "false" then false else tonumber(value) or value
		end
		return out
	end
	-- 입력을 patch 순서대로 고쳐 가며 매번 codeOf(input) 가 기대 코드와 같은지 본다(검사 순서 확인)
	local function walk(codeOf, input, steps)
		for _, step in steps do
			if codeOf(input) ~= step[1] then
				return false
			end
			overlay(input, step[2])
		end
		return true
	end
	-- { { 인자, 기대값 } } 를 fn 으로 모두 확인
	local function vec(fn, cases)
		for _, case in cases do
			if not same(fn(case[1]), case[2]) then
				return false
			end
		end
		return true
	end
	local function idsOf(entries)
		local list = {}
		for _, entry in entries do
			table.insert(list, entry.Id)
		end
		return list
	end

	-- FarmSite
	local SCFG = {
		Site = kv("Kind=House;MaxSites=3;MaxDistance=28;MaxHeightGap=14"),
		Refill = kv("Seconds=300;CheckInterval=2"),
		Player = kv("Cooldown=2;NoticeInterval=0.5"),
	}
	local function sinput(extra)
		local base = { Site = { Id = "H", Phase = "Ready" }, Faction = "Civilian", Alive = true, Ready = true }
		return overlay(overlay(base, { Now = 100, Distance = 10, HeightGap = 3, Intact = true }), extra)
	end
	local function house(id, x)
		return { Id = id, Kind = "House", Center = { x = x, z = 0 } }
	end
	local function states(list)
		local map = {}
		for _, item in list do
			map[item[1]] = { Id = item[1], Phase = item[2], RefillAt = item[3] }
		end
		return map
	end

	local siteChecks = {
		["check 순서"] = function(M)
			local input = sinput({ Site = "<nil>", Faction = "Military", Alive = false, Ready = false })
			overlay(input, { Distance = 99, HeightGap = 99, LastFarmAt = 99.5, Intact = false })
			local empty = { Id = "H", Phase = "Empty" }
			return walk(
				function(i)
					return M.check(SCFG, i)
				end,
				input,
				{
					{ "Invalid", { Site = empty } },
					{ "WrongFaction", { Faction = "Civilian" } },
					{ "NotAlive", { Alive = true } },
					{ "NotReady", { Ready = true } },
					{ "TooFar", { Distance = 0, HeightGap = 0 } },
					{ "Cooldown", { LastFarmAt = "<nil>" } },
					{ "Damaged", { Intact = true } },
					{ "Empty", { Site = { Id = "H", Phase = "Ready" } } },
					{ "Ok", {} },
				}
			)
		end,
		["check 경계"] = function(M)
			return vec(function(p)
				return M.check(SCFG, sinput(p))
			end, {
				{ { Distance = 28, HeightGap = 14 }, "Ok" },
				{ { Distance = 28.01 }, "TooFar" },
				{ { HeightGap = 14.01 }, "TooFar" },
				{ { Distance = 0 / 0 }, "TooFar" },
				{ { LastFarmAt = 98.01 }, "Cooldown" },
				{ { LastFarmAt = 98 }, "Ok" },
				{ { Now = 0 / 0 }, "Invalid" },
			})
		end,
		["dueIds 경계"] = function(M)
			local map = states({ { "B", "Empty", 100 }, { "C", "Empty", 100.5 }, { "D", "Ready" } })
			map.Rewind = { Id = "Rewind", Phase = "Empty", RefillAt = 400.5 }
			map.Edge = { Id = "Edge", Phase = "Empty", RefillAt = 400 }
			return same(M.dueIds(SCFG, map, 100, 1), { "B", "Rewind" })
		end,
		["dueIds 정렬"] = function(M)
			local list = {}
			for _, id in { "H5", "H1", "H4", "H2", "H3", "H7", "H6" } do
				table.insert(list, { id, "Empty" })
			end
			return same(M.dueIds(SCFG, states(list), 0, 1), { "H1", "H2", "H3", "H4", "H5", "H6", "H7" })
		end,
		["재충전 배율"] = function(M)
			local taken = M.take(SCFG, M.newState("H"), 1000, 0.1)
			return near(taken.RefillAt, 1030)
				and taken.Phase == "Empty"
				and same(M.dueIds(SCFG, states({ { "A", "Empty", 1031 } }), 1000, 0.1), { "A" })
		end,
		["sitesFromPlan"] = function(M)
			local shop = { Id = "A_shop", Kind = "Shop", Center = { x = 0, z = 0 } }
			local sites =
				M.sitesFromPlan(SCFG, { house("H5", 5), house("H2", 2), shop, house("H4", 4), house("H1", 1) })
			return same(idsOf(sites), { "H1", "H2", "H4" }) and sites[2].x == 2
		end,
	}

	-- FarmLoot
	local ITEMS = {
		W1 = kv("Kind=Weapon;Sort=20"),
		W2 = kv("Kind=Weapon;Sort=10"),
		V1 = kv("Kind=Vehicle;Sort=5"),
		M1 = kv("Kind=Mod;Sort=1"),
		M2 = kv("Kind=Mod;Sort=1"),
	}
	local LCFG = { Weights = kv("W1=3;W2=2;V1=1;M1=4;M2=5"), MaxPerItem = 2 }
	local function ownedWith(extra)
		return overlay(
			{ Unlocked = {}, WeaponIds = {}, WeaponSlotsFull = false, VehicleCounts = {}, ModCounts = {} },
			extra
		)
	end
	-- 난수 값마다 고른 ID 목록
	local function rolls(M, entries, excluded, values)
		local picked = {}
		for _, value in values do
			local pick = M.roll(entries, fixed(value), excluded)
			table.insert(picked, if pick then pick.Id else "nil")
		end
		return picked
	end

	local lootChecks = {
		["entries 정렬"] = function(M)
			return same(idsOf(M.entries(LCFG, ITEMS)), { "W2", "W1", "V1", "M1", "M2" })
		end,
		["roll 경계"] = function(M)
			local even = M.entries({ Weights = kv("W2=2;W1=2;V1=2;M1=2") }, ITEMS) -- 합 8
			return same(rolls(M, even, nil, { 0.25, 0.5, 0.75, 0.2499, 0 }), { "W1", "V1", "M1", "W2", "W2" })
		end,
		["roll 가중치"] = function(M)
			local entries = M.entries(LCFG, ITEMS) -- W2(2) W1(3) V1(1) M1(4) M2(5)
			local values = { 1.99 / 15, 2.01 / 15, 5.01 / 15, 14.99 / 15 }
			return same(rolls(M, entries, nil, values), { "W2", "W1", "V1", "M2" })
		end,
		["roll 제외"] = function(M)
			local entries = M.entries(LCFG, ITEMS)
			return same(rolls(M, entries, { W2 = true, M2 = true }, { 0, 3 / 8, 0.999 }), { "W1", "V1", "M1" })
		end,
		["roll 호출 횟수"] = function(M)
			local entries = M.entries(LCFG, ITEMS)
			local calls = 0
			local function rand()
				calls += 1
				return 0.5
			end
			M.roll(entries, rand, nil)
			local afterOne = calls
			local all = {}
			for _, entry in entries do
				all[entry.Id] = true
			end
			return afterOne == 1 and M.roll(entries, rand, all) == nil and calls == 1
		end,
		["roll 범위·NaN"] = function(M)
			local entries = M.entries(LCFG, ITEMS)
			local ok = pcall(M.roll, entries, fixed(0 / 0), nil)
			return same(rolls(M, entries, nil, { -3, 1, 7 }), { "W2", "M2", "M2" }) and not ok
		end,
		["제외 해금"] = function(M)
			local unlocked = { W1 = true, V1 = true, M2 = true, M1 = false }
			local excluded = M.excludedIds(LCFG, M.entries(LCFG, ITEMS), ownedWith({ Unlocked = unlocked }))
			return same(excluded, { W1 = true, V1 = true, M2 = true })
		end,
		["제외 무기"] = function(M)
			local entries = M.entries(LCFG, ITEMS)
			return same(M.excludedIds(LCFG, entries, ownedWith({ WeaponIds = { "W2" } })), { W2 = true })
				and same(M.excludedIds(LCFG, entries, ownedWith({ WeaponSlotsFull = true })), { W1 = true, W2 = true })
		end,
		["제외 상한"] = function(M)
			local entries = M.entries(LCFG, ITEMS)
			return vec(function(p)
				return M.excludedIds(LCFG, entries, ownedWith(p))
			end, {
				{ { VehicleCounts = { V1 = 2 }, ModCounts = { M1 = 1, M2 = 2 } }, { V1 = true, M2 = true } },
				{ { VehicleCounts = { M1 = 9 }, ModCounts = { V1 = 9 } }, {} },
				{ { VehicleCounts = { V1 = 1 } }, {} },
			})
		end,
	}
	-- FarmLedger
	local GCFG = { Loot = { MaxPerItem = 2 } }
	local ledgerChecks = {
		["add 상한"] = function(M)
			local ledger = M.newLedger()
			local codes = {}
			for _ = 1, 3 do
				table.insert(codes, M.add(GCFG, ledger, "Mod", "M"))
			end
			return same(codes, { "Ok", "Ok", "Full" }) and M.count(ledger, "Mod", "M") == 2
		end,
		["add 순서"] = function(M)
			local ledger = M.newLedger()
			ledger.Mods.M = 2
			return vec(function(args)
				return M.add(GCFG, ledger, args[1], args[2])
			end, {
				{ { "Weapon", "M" }, "BadKind" },
				{ { "Mod", "" }, "BadId" },
				{ { "Mod", 5 }, "BadId" },
				{ { "Mod", "M" }, "Full" },
			}) and ledger.Mods[""] == nil
		end,
		["consume 세대"] = function(M)
			local ledger = M.newLedger()
			ledger.Vehicles.V = 3
			local epoch = ledger.Epoch
			return vec(function(e)
				return M.consume(ledger, "Vehicle", "V", if e == "<nil>" then nil else e)
			end, { { epoch + 1, false }, { epoch - 1, false }, { epoch, true }, { "<nil>", true } }) and ledger.Vehicles.V == 1
		end,
		["consume 소모"] = function(M)
			local ledger = M.newLedger()
			ledger.Vehicles.V = 1
			return M.consume(ledger, "Vehicle", "V", nil) == true
				and ledger.Vehicles.V == nil
				and M.consume(ledger, "Vehicle", "V", nil) == false
				and M.consume(ledger, "Mod", "Q", nil) == false
		end,
		["clear"] = function(M)
			local ledger = M.newLedger()
			ledger.Vehicles.V = 2
			ledger.Mods.A = 3
			local removed = M.clear(ledger)
			local before = ledger.Epoch
			return removed == 5
				and before == 2
				and M.clear(ledger) == 0
				and ledger.Epoch == 3
				and same(ledger.Vehicles, {})
				and same(ledger.Mods, {})
		end,
	}
	-- FarmSummon
	local function vehicleCfg()
		return {
			Summon = {
				Cooldown = 10,
				MaxTotalVehicles = 5,
				EnabledClasses = { Ground = true, Air = false, Ship = false },
				SummonFactions = { Monster = false, Military = true, Civilian = true },
			},
		}
	end
	local FARM = kv("MaxStepUp=5;MaxStepDown=8;MinNormalY=0.8;BoxClearance=1;BoxLift=1.5;BoxExtraHeight=2")
	FARM.Candidates = { kv("Forward=14;Right=0"), kv("Forward=14;Right=10"), kv("Forward=6;Right=-16") }
	local function minput(extra)
		local base = { VehicleId = "Civ_Vehicle_1", Faction = "Civilian", Alive = true, Ready = true }
		return overlay(
			overlay(base, { Unlocked = true, HasFarmRight = false, Now = 1000, LiveCount = 0, ReplacedCount = 0 }),
			extra
		)
	end
	local function probe(extra)
		local base = { OriginFootY = 10, HitGround = true, GroundY = 10, NormalY = 1, IsWater = false, Overlaps = 0 }
		return overlay(base, extra)
	end
	local function summonCode(M, cfg)
		return function(p)
			return (M.check(cfg or vehicleCfg(), Registry, minput(p)))
		end
	end
	local function verdict(M)
		return function(p)
			local ok, code = M.evaluate(FARM, probe(p))
			return (if ok then "OK:" else "NO:") .. code
		end
	end

	local summonChecks = {
		["check 순서"] = function(M)
			local input =
				minput({ VehicleId = 5, Faction = "Military", Alive = false, Ready = false, Unlocked = false })
			overlay(input, { LastSummonAt = 999, LiveCount = 9 })
			return walk(
				function(i)
					return (M.check(vehicleCfg(), Registry, i))
				end,
				input,
				{
					{ "Invalid", { VehicleId = "Mil_Fighter_T1" } },
					{ "Disabled", { VehicleId = "Civ_Vehicle_2" } },
					{ "WrongFaction", { Faction = "Civilian" } },
					{ "NotAlive", { Alive = true } },
					{ "NotReady", { Ready = true } },
					{ "NotUnlocked", { HasFarmRight = true } },
					{ "Cooldown", { LastSummonAt = "<nil>" } },
					{ "LimitReached", { LiveCount = 0 } },
					{ "Ok", {} },
				}
			)
		end,
		["check 진영"] = function(M)
			local civOff = vehicleCfg()
			civOff.Summon.SummonFactions.Civilian = false
			return vec(summonCode(M), {
				{ { VehicleId = "Mil_Tank_T1" }, "WrongFaction" },
				{ { Faction = "Military" }, "WrongFaction" },
				{ {}, "Ok" },
			}) and summonCode(M, civOff)({}) == "WrongFaction"
		end,
		["check 권리"] = function(M)
			return vec(summonCode(M), {
				{ { Unlocked = false }, "NotUnlocked" },
				{ { Unlocked = false, HasFarmRight = true }, "Ok" },
			})
		end,
		["check Source"] = function(M)
			local function source(p)
				return select(2, M.check(vehicleCfg(), Registry, minput(p)))
			end
			return vec(source, {
				{ { Unlocked = true, HasFarmRight = true }, "Unlocked" },
				{ { Unlocked = false, HasFarmRight = true }, "Farmed" },
				{ { Alive = false }, nil },
			})
		end,
		["check 쿨다운"] = function(M)
			return vec(summonCode(M), { { { LastSummonAt = 991 }, "Cooldown" }, { { LastSummonAt = 990 }, "Ok" } })
		end,
		["check 상한"] = function(M)
			return vec(summonCode(M), {
				{ { LiveCount = 4 }, "Ok" },
				{ { LiveCount = 5 }, "LimitReached" },
				{ { LiveCount = 5, ReplacedCount = 1 }, "Ok" },
				{ { LiveCount = 6, ReplacedCount = 1 }, "LimitReached" },
			})
		end,
		["yawDegrees"] = function(M)
			return near(M.yawDegrees(0, -1), 0)
				and near(M.yawDegrees(1, 0), -90)
				and near(M.yawDegrees(-1, 0), 90)
				and near(math.abs(M.yawDegrees(0, 1)), 180)
				and M.yawDegrees(0, 0) == 0
		end,
		["candidates 기본"] = function(M)
			local list = M.candidates(FARM, { x = 100, y = 5, z = 200 }, { x = 0, z = -1 })
			local function at(index, x, z)
				return list[index].Index == index and near(list[index].x, x) and near(list[index].z, z)
			end
			return #list == 3 and at(1, 100, 186) and at(2, 110, 186) and at(3, 84, 194) and list[3].Yaw == 0
		end,
		["candidates 회전"] = function(M)
			local list = M.candidates(FARM, { x = 0, y = 0, z = 0 }, { x = 1, z = 0 })
			return near(list[1].x, 14) and near(list[2].z, 10) and near(list[1].Yaw, -90)
		end,
		["candidates 정규화"] = function(M)
			local scaled = M.candidates(FARM, { x = 0, y = 0, z = 0 }, { x = 3, z = 4 })
			local zero = M.candidates(FARM, { x = 1, y = 0, z = 1 }, { x = 0, z = 0 })
			return near(scaled[1].x, 8.4) and near(scaled[1].z, 11.2) and near(zero[1].x, 1) and near(zero[1].z, -13)
		end,
		["probeBox"] = function(M)
			local box = M.probeBox(FARM, { x = 6, y = 3, z = 10 })
			return same(box.Size, { x = 8, y = 5, z = 12 })
				and box.Lift == 1.5
				and same(M.probeBox(FARM, { 6, 3, 10 }), box)
		end,
		["evaluate 순서"] = function(M)
			local bad = probe({ HitGround = false, IsWater = true, NormalY = 0.1, GroundY = 30, Overlaps = 3 })
			return walk(
				function(p)
					return select(2, M.evaluate(FARM, p))
				end,
				bad,
				{
					{ "NoGround", { HitGround = true } },
					{ "Water", { IsWater = false } },
					{ "Steep", { NormalY = 1 } },
					{ "StepUp", { GroundY = -30 } },
					{ "StepDown", { GroundY = 10 } },
					{ "Blocked", { Overlaps = 0 } },
					{ "Ok", {} },
				}
			)
		end,
		["evaluate 경계"] = function(M)
			return vec(verdict(M), {
				{ { NormalY = 0.8 }, "OK:Ok" },
				{ { NormalY = 0.79 }, "NO:Steep" },
				{ { GroundY = 15 }, "OK:Ok" },
				{ { GroundY = 15.01 }, "NO:StepUp" },
				{ { GroundY = 2 }, "OK:Ok" },
				{ { GroundY = 1.99 }, "NO:StepDown" },
				{ { Overlaps = 1 }, "NO:Blocked" },
			})
		end,
	}
	-- FarmUiState
	local CLIENT = kv("MaxIdLength=8;ToastSeconds=4;MaxVisible=3;ResultClearSeconds=3")
	local GARAGE = kv(
		"OpenButton=차고;Hint=힌트;Current=현재:%s;ModCount=%s x%d;SourceUnlocked=해금;SourceFarmed=파밍 x%d"
	)
	overlay(
		GARAGE,
		kv(
			"SourceNone=없음;StatusReady=가능;StatusNotOwned=필요;StatusCooldown=대기 %d초;StatusUnknown=확인 중"
		)
	)
	overlay(GARAGE, kv("EmptyVehicles=차량 없음;EmptyMods=부품 없음;OkMessage=꺼냄"))
	GARAGE.Results = kv("NoSpace=자리 없음;Error=실패")
	local STRINGS = {
		Items = {
			Civ_Vehicle_1 = kv("Name=차량1;Desc=설명1"),
			Civ_Vehicle_2 = kv("Name=차량2"),
			Mod_A = kv("Name=부품A"),
		},
		Farm = {
			Toast = overlay(
				kv("Weapon=W:%s;Vehicle=V:%s;Mod=M:%s;Empty=비었음"),
				{ Rejected = kv("TooFar=멀다;Unknown=모름") }
			),
			Garage = GARAGE,
		},
	}
	local PANEL =
		kv("PanelWidth=560;PanelMaxHeightScale=0.88;Padding=14;TitleHeight=56;MessageHeight=36;HeaderHeight=36")
	overlay(PANEL, kv("RowHeight=96;ModRowHeight=40;RowGap=10"))
	PANEL.CloseButtonSize = { 140, 64 }

	local function snap(extra)
		return overlay({ Seq = 1, Vehicles = {}, Mods = {}, CooldownEndsAt = 0 }, extra)
	end
	local function toast(key, at)
		return { Key = key, At = at, Result = { Kind = "Empty", Code = "Empty" } }
	end
	local function toastRows(M, toasts, now)
		local input = { Toasts = toasts, Now = now, CfgClient = CLIENT, UiCfg = { FadeSeconds = 1 }, Strings = STRINGS }
		local rows = M.toastCompute(input).Rows
		local keys = {}
		for _, row in rows do
			table.insert(keys, row.Key)
		end
		return keys, rows
	end
	local function garage(M, extra)
		local base = { Faction = "Civilian", CivilianFaction = "Civilian", Phase = "Alive", AlivePhase = "Alive" }
		overlay(base, {
			Registry = Registry,
			Strings = STRINGS,
			Unlocked = {},
			ModOrder = { "Mod_A" },
			Now = 100,
			ResultClearSeconds = 3,
		})
		return M.garageCompute(overlay(base, extra))
	end
	local function row(model, id)
		for _, entry in model.Rows do
			if entry.VehicleId == id then
				return entry
			end
		end
		return nil
	end
	-- 차량 줄 한 필드(patch 로 입력을 바꾼 차고 계산)
	local function rowField(M, id, field)
		return function(patch)
			return row(garage(M, patch), id)[field]
		end
	end
	local OWNED = { Civ_Vehicle_1 = true }
	local function cooldownSnap(endsAt)
		return snap({ CooldownEndsAt = endsAt })
	end

	local uiChecks = {
		["acceptSnapshot"] = function(M)
			return vec(function(args)
				return M.acceptSnapshot(if args[1] == "<nil>" then nil else args[1], args[2])
			end, {
				{ { "<nil>", 1 }, true },
				{ { 5, 6 }, true },
				{ { 5, 5 }, false },
				{ { 5, 4 }, false },
				{ { 1, 0 / 0 }, false },
				{ { 1, "9" }, false },
			})
		end,
		["parseSnapshot 방어"] = function(M)
			return vec(function(p)
				return M.parseSnapshot(CLIENT, snap(p)) ~= nil
			end, {
				{ { CooldownEndsAt = -1 }, false },
				{ { CooldownEndsAt = 0 }, true },
				{ { Vehicles = { V = 0 } }, false },
				{ { Mods = { M = 1.5 } }, false },
				{ { Mods = { [""] = 1 } }, false },
				{ { Vehicles = { ["123456789"] = 1 } }, false },
				{ { Vehicles = { ["12345678"] = 1 } }, true },
				{ { CurrentVehicleId = "123456789" }, false },
			})
		end,
		["parseResult"] = function(M)
			return vec(function(payload)
				return M.parseResult(CLIENT, payload)
			end, {
				{ { Kind = "Weapon", ItemId = "Id" }, { Kind = "Weapon", ItemId = "Id", Code = "Ok" } },
				{ { Kind = "Mod" }, nil },
				{ { Kind = "Rejected" }, nil },
				{ { Kind = "Rejected", Code = "TooFar" }, { Kind = "Rejected", Code = "TooFar" } },
				{ { Kind = "Empty" }, { Kind = "Empty", Code = "Empty" } },
				{ { Kind = "Hack", ItemId = "Id" }, nil },
			})
		end,
		["toast 경계"] = function(M)
			local keys =
				toastRows(M, { toast("old", 6), toast("edge", 6.01), toast("same", 10), toast("future", 10.5) }, 10)
			return same(keys, { "same", "edge" })
		end,
		["toast 정렬"] = function(M)
			local keys =
				toastRows(M, { toast("a", 8), toast("b", 9), toast("c", 9), toast("d", 7), toast("e", 9.5) }, 10)
			return same(keys, { "e", "c", "b" })
		end,
		["toast 페이드"] = function(M)
			local _, rows = toastRows(M, { toast("fresh", 10), toast("fading", 6.5) }, 10)
			return rows[1].Alpha == 1 and near(rows[2].Alpha, 0.5)
		end,
		["toastMessage"] = function(M)
			local got, kind = M.toastMessage(STRINGS, { Kind = "Weapon", ItemId = "Civ_Vehicle_1", Code = "Ok" })
			local rejected, rejectedKind = M.toastMessage(STRINGS, { Kind = "Rejected", Code = "Zzz" })
			return got == "W:차량1" and kind == "Got" and rejected == "모름" and rejectedKind == "Rejected"
		end,
		["garage 버튼"] = function(M)
			return vec(function(p)
				return garage(M, p).ButtonVisible
			end, {
				{ {}, true },
				{ { Faction = "Military" }, false },
				{ { Faction = "<nil>" }, false },
				{ { Phase = "Dead" }, false },
			}) and #garage(M, { Faction = "Military" }).Rows == 0
		end,
		["garage 상태"] = function(M)
			return vec(rowField(M, "Civ_Vehicle_1", "Status"), {
				{ {}, "NotOwned" },
				{ { Unlocked = OWNED }, "Unknown" },
				{ { Unlocked = OWNED, Snapshot = cooldownSnap(102.2) }, "Cooldown" },
				{ { Unlocked = OWNED, Snapshot = cooldownSnap(100) }, "Ready" },
				{ { Snapshot = cooldownSnap(500) }, "NotOwned" },
			})
		end,
		["garage 출처"] = function(M)
			local farmed =
				{ Unlocked = OWNED, Snapshot = snap({ Vehicles = { Civ_Vehicle_1 = 2, Civ_Vehicle_2 = 3 } }) }
			return rowField(M, "Civ_Vehicle_1", "SourceText")(farmed) == "해금"
				and rowField(M, "Civ_Vehicle_2", "SourceText")(farmed) == "파밍 x3"
				and rowField(M, "Civ_Vehicle_2", "SourceText")({}) == "없음"
		end,
		["garage 부품"] = function(M)
			local mods =
				garage(M, { Snapshot = snap({ Mods = { Mod_A = 2, Mod_Z = 0 } }), ModOrder = { "Mod_A", "Mod_Z" } })
			local current = garage(M, { Snapshot = snap({ CurrentVehicleId = "Civ_Vehicle_2" }) })
			return #mods.ModRows == 1
				and mods.ModRows[1].Text == "부품A x2"
				and current.CurrentText == "현재:차량2"
				and row(current, "Civ_Vehicle_2").IsCurrent == true
				and row(current, "Civ_Vehicle_1").IsCurrent == false
		end,
		["garage 메시지"] = function(M)
			return vec(function(at)
				return garage(M, { Result = { Code = "NoSpace", At = at } }).MessageText
			end, { { 97.01, "자리 없음" }, { 97, nil }, { 101, nil } }) and garage(
				M,
				{ Result = { Code = "NoSpace", At = 99 } }
			).MessageIsError == true
		end,
		["panelRect 높이"] = function(M)
			return vec(function(counts)
				return M.panelRect(PANEL, { w = 1280, h = 2000 }, counts[1], counts[2]).h
			end, { { { 2, 3 }, 312 + 202 + 140 }, { { 0, 0 }, 312 + 40 }, { { 1, 1 }, 312 + 96 + 40 } })
		end,
		["panelRect 배치"] = function(M)
			local wide = M.panelRect(PANEL, { w = 1280, h = 2000 }, 2, 3)
			local narrow = M.panelRect(PANEL, { w = 360, h = 640 }, 2, 3)
			return wide.x == 360
				and wide.y == (2000 - wide.h) / 2
				and narrow.w == 332
				and near(narrow.h, 640 * 0.88)
				and narrow.x == 14
		end,
	}

	----------------------------------------------------------------------
	-- 변이 목록: 모듈 ||| 설명 ||| 바꿀 문자열(소스에 정확히 한 번) ||| 대체 ||| 검사 이름
	----------------------------------------------------------------------
	local MUTATIONS = [==[
FarmSite ||| 진영 검사 삭제 ||| if input.Faction ~= FarmSite.FACTION then ||| if false then ||| check 순서
FarmSite ||| 생존 검사 삭제 ||| if input.Alive ~= true then ||| if false then ||| check 순서
FarmSite ||| 준비 검사 삭제 ||| if input.Ready ~= true then ||| if false then ||| check 순서
FarmSite ||| Damaged 검사 삭제 ||| if input.Intact ~= true then ||| if false then ||| check 순서
FarmSite ||| Empty 검사 삭제 ||| if site.Phase ~= FarmSite.Phase.Ready then ||| if false then ||| check 순서
FarmSite ||| Empty 가 Damaged 보다 먼저 ||| if input.Intact ~= true then ||| if input.Intact ~= true and site.Phase == "Ready" then ||| check 순서
FarmSite ||| Cooldown 이 TooFar 보다 먼저(TooFar 는 쿨다운 없을 때만) ||| if not isFinite(distance) or distance > maxDistance or not isFinite(gap) or gap > maxHeightGap then ||| if input.LastFarmAt == nil and (not isFinite(distance) or distance > maxDistance or not isFinite(gap) or gap > maxHeightGap) then ||| check 순서
FarmSite ||| 쿨다운 검사 삭제 ||| if last ~= nil and input.Now - last < cooldown then ||| if false then ||| check 순서
FarmSite ||| 쿨다운 경계 제외(<=) ||| input.Now - last < cooldown ||| input.Now - last <= cooldown ||| check 경계
FarmSite ||| 거리 경계 제외(>=) ||| distance > maxDistance ||| distance >= maxDistance ||| check 경계
FarmSite ||| 높이 경계 제외(>=) ||| gap > maxHeightGap ||| gap >= maxHeightGap ||| check 경계
FarmSite ||| 재충전 경계 제외(<) ||| at <= now ||| at < now ||| dueIds 경계
FarmSite ||| 되감김 경계 변경(>=) ||| or at > now + window then ||| or at >= now + window then ||| dueIds 경계
FarmSite ||| Ready 지점도 재충전 대상 ||| if state.Phase ~= FarmSite.Phase.Empty then ||| if false then ||| dueIds 경계
FarmSite ||| 시계 되감김 보정 삭제 ||| or at > now + window ||| <empty> ||| dueIds 경계
FarmSite ||| 재충전 목록 정렬 삭제 ||| table.sort(due) ||| <empty> ||| dueIds 정렬
FarmSite ||| RefillAt 없는 Empty 를 즉시 되살리지 않음 ||| if at == nil or not isFinite(at) or ||| if at ~= nil and (not isFinite(at)) or ||| dueIds 정렬
FarmSite ||| take 가 배율 무시 ||| RefillAt = now + refillSeconds(cfg, timeScale) ||| RefillAt = now + refillSeconds(cfg, 1) ||| 재충전 배율
FarmSite ||| dueIds 가 배율 무시 ||| local window = refillSeconds(cfg, timeScale) ||| local window = refillSeconds(cfg, 1) ||| 재충전 배율
FarmSite ||| 지점 Kind 필터 삭제 ||| building.Kind ~= kind ||| false ||| sitesFromPlan
FarmSite ||| 지점 수 상한 삭제 ||| math.min(#found, math.max(0, math.floor(maxSites))) ||| #found ||| sitesFromPlan
FarmSite ||| 지점 Id 정렬 반전 ||| return a.Id < b.Id ||| return a.Id > b.Id ||| sitesFromPlan
FarmLoot ||| 정렬에서 Kind 순서 무시 ||| if rank[a.Id] ~= rank[b.Id] then ||| if false then ||| entries 정렬
FarmLoot ||| 정렬에서 Sort 무시 ||| if a.Sort ~= b.Sort then ||| if false then ||| entries 정렬
FarmLoot ||| 누적합과 같으면 그 항목(<=) ||| if target < cumulative then ||| if target <= cumulative then ||| roll 경계
FarmLoot ||| 가중치 무시(균등 추첨) ||| total += entry.Weight ||| total += 1 ||| roll 가중치
FarmLoot ||| 제외 표 무시 ||| local skip: { [string]: boolean } = excluded or {} ||| local skip: { [string]: boolean } = {} ||| roll 제외
FarmLoot ||| rand 를 두 번 부름 ||| local value = rand() ||| local value = (rand() + rand()) / 2 ||| roll 호출 횟수
FarmLoot ||| 항목이 없어도 rand 부름 ||| if total <= 0 or last == nil then ||| rand() if total <= 0 or last == nil then ||| roll 호출 횟수
FarmLoot ||| 해금한 상품을 빼지 않음 ||| if unlocked[id] == true then ||| if false then ||| 제외 해금
FarmLoot ||| 가진 무기를 빼지 않음 ||| if held[id] == true or owned.WeaponSlotsFull == true then ||| if owned.WeaponSlotsFull == true then ||| 제외 무기
FarmLoot ||| 슬롯 가득을 무시 ||| if held[id] == true or owned.WeaponSlotsFull == true then ||| if held[id] == true then ||| 제외 무기
FarmLoot ||| 차량 상한 경계 제외(>) ||| if (vehicleCounts[id] or 0) >= maxPerItem then ||| if (vehicleCounts[id] or 0) > maxPerItem then ||| 제외 상한
FarmLoot ||| 부품 상한 경계 제외(>) ||| if (modCounts[id] or 0) >= maxPerItem then ||| if (modCounts[id] or 0) > maxPerItem then ||| 제외 상한
FarmLoot ||| 차량이 부품 표를 봄 ||| if (vehicleCounts[id] or 0) >= maxPerItem then ||| if (modCounts[id] or 0) >= maxPerItem then ||| 제외 상한
FarmLedger ||| 상한 경계 제외(>) ||| if current >= maxPerItem then ||| if current > maxPerItem then ||| add 상한
FarmLedger ||| BadId 검사 삭제 ||| if type(id) ~= "string" or id == "" then ||| if false then ||| add 순서
FarmLedger ||| 세대 검사 삭제 ||| if epoch ~= nil and epoch ~= ledger.Epoch then ||| if false then ||| consume 세대
FarmLedger ||| nil 세대를 낡은 것으로 취급 ||| if epoch ~= nil and epoch ~= ledger.Epoch then ||| if epoch ~= ledger.Epoch then ||| consume 세대
FarmLedger ||| 0 개 키를 지우지 않음 ||| if current == 1 then ||| if false then ||| consume 소모
FarmLedger ||| clear 가 세대를 올리지 않음 ||| ledger.Epoch += 1 ||| <empty> ||| clear
FarmLedger ||| clear 가 종류 수로 셈 ||| removed += amount ||| removed += 1 ||| clear
FarmSummon ||| Invalid 검사 삭제(모르는 ID 통과) ||| if info == nil then ||| if false then ||| check 순서
FarmSummon ||| Disabled 검사 삭제 ||| if type(enabled) ~= "table" or enabled[info.Class] ~= true then ||| if false then ||| check 순서
FarmSummon ||| 생존 검사 삭제 ||| if input.Alive ~= true then ||| if false then ||| check 순서
FarmSummon ||| 준비 검사 삭제 ||| if input.Ready ~= true then ||| if false then ||| check 순서
FarmSummon ||| 해금도 권리도 없는 소환 허용 ||| if input.Unlocked ~= true and input.HasFarmRight ~= true and input.RefineryRight ~= true then ||| if false then ||| check 순서
FarmSummon ||| 쿨다운 검사 삭제 ||| if last ~= nil and input.Now - last < cooldown then ||| if false then ||| check 순서
FarmSummon ||| 상한 검사 삭제 ||| if input.LiveCount - input.ReplacedCount >= maxTotal then ||| if false then ||| check 순서
FarmSummon ||| NotUnlocked 가 Cooldown 뒤 ||| if input.Unlocked ~= true and input.HasFarmRight ~= true and input.RefineryRight ~= true then ||| if input.Unlocked ~= true and input.HasFarmRight ~= true and input.RefineryRight ~= true and (input.LastSummonAt == nil or input.Now - input.LastSummonAt >= cooldown) then ||| check 순서
FarmSummon ||| LimitReached 가 Cooldown 앞 ||| if last ~= nil and input.Now - last < cooldown then ||| if last ~= nil and input.Now - last < cooldown and input.LiveCount - input.ReplacedCount < maxTotal then ||| check 순서
FarmSummon ||| 민간 차량 진영 일치 검사 삭제 ||| or not factionOk then ||| then ||| check 진영
FarmSummon ||| 소환 진영 허용 표 무시 ||| or allowed[faction] ~= true ||| <empty> ||| check 진영
FarmSummon ||| 파밍 권리 무시 ||| if input.Unlocked ~= true and input.HasFarmRight ~= true and input.RefineryRight ~= true then ||| if input.Unlocked ~= true then ||| check 권리
FarmSummon ||| 해금 대신 권리를 먼저 씀 ||| if input.Unlocked == true then ||| if input.Unlocked == true and input.HasFarmRight ~= true then ||| check Source
FarmSummon ||| 쿨다운 경계 제외(<=) ||| input.Now - last < cooldown ||| input.Now - last <= cooldown ||| check 쿨다운
FarmSummon ||| 상한이 대체 몫 무시 ||| input.LiveCount - input.ReplacedCount >= maxTotal ||| input.LiveCount >= maxTotal ||| check 상한
FarmSummon ||| 상한 경계 제외(>) ||| input.LiveCount - input.ReplacedCount >= maxTotal ||| input.LiveCount - input.ReplacedCount > maxTotal ||| check 상한
FarmSummon ||| yaw 부호 반전 ||| math.atan2(-fx, -fz) ||| math.atan2(fx, -fz) ||| yawDegrees
FarmSummon ||| yaw 가 정면을 +Z 로 봄 ||| math.atan2(-fx, -fz) ||| math.atan2(-fx, fz) ||| yawDegrees
FarmSummon ||| 오른쪽 부호 반전 ||| local rightX, rightZ = -forwardZ, forwardX ||| local rightX, rightZ = forwardZ, -forwardX ||| candidates 기본
FarmSummon ||| Forward 방향 반전 ||| x = origin.x + forwardX * forward + rightX * right ||| x = origin.x - forwardX * forward + rightX * right ||| candidates 회전
FarmSummon ||| 시선 정규화 삭제 ||| return lookX / length, lookZ / length ||| return lookX, lookZ ||| candidates 정규화
FarmSummon ||| 기본 정면을 +Z 로 ||| local forwardZ: number = fz or -1 ||| local forwardZ: number = fz or 1 ||| candidates 정규화
FarmSummon ||| 후보 순서 뒤집기 ||| table.insert(result, { ||| table.insert(result, 1, { ||| candidates 기본
FarmSummon ||| 지면 없음 검사 삭제 ||| if probe.HitGround ~= true or ||| if false and ||| evaluate 순서
FarmSummon ||| 물 검사 삭제 ||| if probe.IsWater == true then ||| if false then ||| evaluate 순서
FarmSummon ||| 급경사 검사 삭제 ||| if normalY < minNormalY then ||| if false then ||| evaluate 순서
FarmSummon ||| 오르막 검사 삭제 ||| if groundY - probe.OriginFootY > maxStepUp then ||| if false then ||| evaluate 순서
FarmSummon ||| 내리막 검사 삭제 ||| if probe.OriginFootY - groundY > maxStepDown then ||| if false then ||| evaluate 순서
FarmSummon ||| 겹침 검사 삭제 ||| if probe.Overlaps > 0 then ||| if false then ||| evaluate 순서
FarmSummon ||| 물이 급경사 뒤 ||| if probe.IsWater == true then ||| if probe.IsWater == true and normalY >= minNormalY then ||| evaluate 순서
FarmSummon ||| 경사 경계 제외(<=) ||| if normalY < minNormalY then ||| if normalY <= minNormalY then ||| evaluate 경계
FarmSummon ||| 오르막 경계 제외(>=) ||| groundY - probe.OriginFootY > maxStepUp ||| groundY - probe.OriginFootY >= maxStepUp ||| evaluate 경계
FarmSummon ||| 내리막 경계 제외(>=) ||| probe.OriginFootY - groundY > maxStepDown ||| probe.OriginFootY - groundY >= maxStepDown ||| evaluate 경계
FarmUiState ||| 같은 번호 스냅샷 채택 ||| return lastSeq == nil or seq > lastSeq ||| return lastSeq == nil or seq >= lastSeq ||| acceptSnapshot
FarmUiState ||| 옛 번호 스냅샷 채택 ||| return lastSeq == nil or seq > lastSeq ||| return true ||| acceptSnapshot
FarmUiState ||| 음수 쿨다운 허용 ||| or cooldownEndsAt < 0 then ||| then ||| parseSnapshot 방어
FarmUiState ||| ID 길이 경계 제외(<) ||| #value <= maxLength ||| #value < maxLength ||| parseSnapshot 방어
FarmUiState ||| 토스트 보이는 시간 경계 제외(<=) ||| age < toastSeconds ||| age <= toastSeconds ||| toast 경계
FarmUiState ||| 토스트 오래된 것이 위 ||| return a.Toast.At > b.Toast.At ||| return a.Toast.At < b.Toast.At ||| toast 정렬
FarmUiState ||| 같은 시각이면 입력 앞쪽이 위 ||| return a.Index > b.Index ||| return a.Index < b.Index ||| toast 정렬
FarmUiState ||| 토스트 최대 줄 수 무시 ||| math.min(#alive, math.max(0, math.floor(maxVisible))) ||| #alive ||| toast 정렬
FarmUiState ||| 열기 버튼 진영 검사 삭제 ||| and input.Faction == input.CivilianFaction ||| <empty> ||| garage 버튼
FarmUiState ||| 열기 버튼 생존 검사 삭제 ||| and input.Phase == input.AlivePhase ||| <empty> ||| garage 버튼
FarmUiState ||| NotOwned 상태 삭제 ||| if not unlocked and farmed == 0 then ||| if false then ||| garage 상태
FarmUiState ||| Unknown 상태 삭제 ||| elseif snapshot == nil then ||| elseif false then ||| garage 상태
FarmUiState ||| Cooldown 상태 삭제 ||| elseif snapshot.CooldownEndsAt - now > 0 then ||| elseif false then ||| garage 상태
FarmUiState ||| 출처에서 해금이 파밍 뒤 ||| if unlocked then ||| if unlocked and farmed == 0 then ||| garage 출처
FarmUiState ||| 개수 0 부품도 표시 ||| if count > 0 then ||| if count >= 0 then ||| garage 부품
FarmUiState ||| 결과 메시지가 사라지지 않음 ||| age < input.ResultClearSeconds ||| age <= input.ResultClearSeconds ||| garage 메시지
FarmUiState ||| 부품 0 줄 자리 삭제 ||| (if mods == 0 then modRowHeight else ||| (if mods == 0 then 0 else ||| panelRect 높이
FarmUiState ||| 창 너비가 화면 여백을 한쪽만 뺌 ||| screen.w - 2 * padding ||| screen.w - padding ||| panelRect 배치
FarmUiState ||| 창 최대 높이 무시 ||| math.max(0, math.min(content, screen.h * numberOf(ui, "PanelMaxHeightScale", "ui"))) ||| content ||| panelRect 배치
]==]

	local checksByFile = {
		FarmSite = siteChecks,
		FarmLoot = lootChecks,
		FarmLedger = ledgerChecks,
		FarmSummon = summonChecks,
		FarmUiState = uiChecks,
	}

	-- 변이 줄 → { 모듈, 설명, 바꿀 문자열, 대체, 검사 이름 }
	local function parseMutations(text)
		local list = {}
		for line in string.gmatch(text, "[^\n]+") do
			local fields = string.split(line, " ||| ")
			assert(#fields == 5, "변이 줄은 5 칸이어야 한다: " .. line)
			for index = 3, 4 do
				fields[index] = if fields[index] == "<empty>" then "" else fields[index]
			end
			table.insert(list, fields)
		end
		return list
	end

	t.describe("원본은 모든 검사를 통과한다", function()
		for file, checks in checksByFile do
			t.test(file, function()
				local original = Mutate.original(LOGIC .. file .. ".luau")
				for name, check in checks do
					local ok, result = pcall(check, original)
					if not (ok and result == true) then
						error("원본이 검사를 통과하지 못했다: " .. name .. " " .. tostring(result), 0)
					end
				end
			end)
		end
	end)

	t.describe("변이체는 지정한 검사에서 실패한다", function()
		for _, mutation in parseMutations(MUTATIONS) do
			local file, description, find, replace, checkName = table.unpack(mutation)
			t.test(file .. ": " .. description, function()
				local check = checksByFile[file][checkName]
				if check == nil then
					error("검사가 없다: " .. checkName, 0)
				end
				local mutant = Mutate.load(LOGIC .. file .. ".luau", find, replace)
				local ok, result = pcall(check, mutant) -- 오류로 죽는 것도 실패로 센다
				expect(ok and result == true).toBe(false)
			end)
		end
	end)
end
