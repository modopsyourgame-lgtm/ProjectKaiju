--!nonstrict
--# selene: allow(multiple_statements)
-- 이유: 검사 표를 한 줄 한 사례로 압축해 쓴 구역이라 한 줄에 문장이 여럿이다(800줄 상한).
-- 10b단계 bm-logic 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 대상: 검사 순서·경계(포함/제외)·swept 선분 판정·가로지름 판정(서 있다고 다시 울리지 않음)·장치 쿨다운·한 번만 발동·개수 상한·해금 우선 Source·피해 클램프·샘플 갱신 억제·UI 배치 산식.
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게). 변이 줄의 \n·\t 는 줄바꿈·탭으로 풀어 쓴다. 검사 표는 한 줄에 한 사례라 stylua 서식에서 뺀다(800줄 상한).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local LOGIC = "src/shared/Logic/"
	local BK = t.load("shared/Data/BuildKinds")
	local MODS = t.load("shared/Data/Mods")
	local Strings = t.load("shared/Config/Strings")

	-- stylua: ignore start
	local function same(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then return a == b end
		for key, value in a do if not same(value, b[key]) then return false end end
		for key in b do if a[key] == nil then return false end end
		return true
	end
	local function near(a, b) return math.abs(a - b) < 1e-6 end
	-- { { 실제값, 기대값 } } 가 모두 같은가
	local function all(list)
		for _, pair in list do if not same(pair[1], pair[2]) then return false end end
		return true
	end
	local function overlay(base, extra)
		for key, value in extra or {} do base[key] = if value == "<nil>" then nil else value end
		return base
	end
	-- 입력을 steps 순서대로 고쳐 가며 매번 codeOf(input) 가 기대 코드와 같은지 본다(검사 순서 확인)
	local function walk(codeOf, input, steps)
		for _, step in steps do
			if codeOf(input) ~= step[1] then return false end
			overlay(input, step[2])
		end
		return true
	end
	local function rectIs(r, x, y, w, h) return near(r.x, x) and near(r.y, y) and near(r.w, w) and near(r.h, h) end

	---------------------------------------------------------------------- BuildLedger
	local LCFG = {
		Structures = { Wall = { Hp = 600 }, PressurePlate = { Hp = 120 }, Tripwire = { Hp = 120 }, Refinery = { Hp = 8000 } },
		Limits = { PerPlayerKind = { Wall = 2, PressurePlate = 1, Tripwire = 1, Refinery = 1 }, MaxAlarmTotal = 2, MaxTotal = 4 },
	}
	local BIG = { Structures = LCFG.Structures, Limits = { PerPlayerKind = { Wall = 99, PressurePlate = 99, Tripwire = 99, Refinery = 99 }, MaxAlarmTotal = 99, MaxTotal = 99 } }
	local function ledgerOf(M, list)
		local ledger = M.new()
		for _, item in list do M.add(BIG, BK, ledger, item[1], item[2], item[3]) end
		return ledger
	end
	local ledgerChecks = {
		["add 순서·코드"] = function(M)
			local ledger = ledgerOf(M, { { "B1", "A", "Wall" } })
			return all({
				{ M.add(LCFG, BK, ledger, "", 7, "Nope"), "BadId" }, { M.add(LCFG, BK, ledger, "B1", 7, 5), "Duplicate" },
				{ M.add(LCFG, BK, ledger, "B2", 7, "Nope"), "BadKind" }, { M.add(LCFG, BK, ledger, "B2", 7, "Wall"), "BadOwner" }, { M.count(ledger), 1 },
			})
		end,
		["상한 경계·순서"] = function(M)
			local ledger = ledgerOf(M, { { "B1", "A", "Wall" } })
			local before = M.canAdd(LCFG, BK, ledger, "A", "Wall") -- 1/2
			M.add(LCFG, BK, ledger, "B2", "A", "Wall")
			local atLimit = M.add(LCFG, BK, ledger, "B3", "A", "Wall") -- 2/2
			local alarms = ledgerOf(M, { { "B1", "A", "PressurePlate" }, { "B2", "B", "Tripwire" } })
			local full = ledgerOf(M, { { "B1", "A", "PressurePlate" }, { "B2", "B", "Tripwire" }, { "B3", "D", "Wall" }, { "B4", "D", "Wall" } })
			return all({
				{ before, "Ok" }, { atLimit, "KindLimit" }, { M.count(ledger), 2 },
				{ M.canAdd(LCFG, BK, alarms, "C", "Wall"), "Ok" }, { M.canAdd(LCFG, BK, alarms, "C", "PressurePlate"), "AlarmLimit" },
				{ M.canAdd(LCFG, BK, ledgerOf(M, { { "B1", "A", "PressurePlate" }, { "B3", "D", "Wall" } }), "B", "Tripwire"), "Ok" },
				{ M.canAdd(LCFG, BK, full, "A", "PressurePlate"), "KindLimit" }, { M.canAdd(LCFG, BK, full, "C", "PressurePlate"), "AlarmLimit" },
				{ M.canAdd(LCFG, BK, full, "C", "Wall"), "TotalLimit" }, { M.alarmCount(BK, full), 2 },
			})
		end,
		["damage"] = function(M)
			local ledger = ledgerOf(M, { { "B1", "1", "Wall" }, { "B2", "1", "Wall" } })
			local big, again = M.damage(ledger, "B1", 5000), M.damage(ledger, "B1", 10)
			local partial, rest = M.damage(ledger, "B2", 599), M.damage(ledger, "B2", 1)
			local fresh = ledgerOf(M, { { "B1", "1", "Wall" } })
			return all({
				{ { big.Code, big.Applied, big.HpAfter, big.Destroyed }, { "Ok", 600, 0, true } }, { { again.Code, again.Applied }, { "Dead", 0 } },
				{ { partial.Applied, partial.HpAfter, partial.Destroyed }, { 599, 1, false } }, { rest.Destroyed, true },
				{ M.damage(ledger, "B9", -1).Code, "Unknown" }, { M.damage(fresh, "B1", 0).Code, "Invalid" }, { M.damage(fresh, "B1", 0 / 0).Code, "Invalid" },
				{ M.get(ledger, "B1") ~= nil, true }, -- HP 0 이어도 항목은 남는다
			})
		end,
		["damageAllowed"] = function(M)
			local rules = { Bullet = false, Melee = true, Heavy = true, Explosion = false }
			return all({
				{ M.damageAllowed(rules, "Melee", false), true }, { M.damageAllowed(rules, "Heavy", nil), true }, { M.damageAllowed(rules, "Melee", true), false },
				{ M.damageAllowed(rules, "Heavy", true), false }, { M.damageAllowed(rules, "Bullet", false), false },
				{ M.damageAllowed(rules, "Laser", false), false }, { M.damageAllowed(rules, 5, false), false },
			})
		end,
		["소유자 제거·조회"] = function(M)
			local list, expected = {}, {}
			for index = 12, 1, -1 do table.insert(list, { string.format("B%02d", index), if index % 3 == 0 then "2" else "1", "Wall" }) end
			for index = 1, 12 do if index % 3 ~= 0 then table.insert(expected, string.format("B%02d", index)) end end
			local ledger = ledgerOf(M, list)
			local ratioLedger = ledgerOf(M, { { "B1", "1", "Wall" } })
			M.damage(ratioLedger, "B1", 150)
			local ids = {}
			for _, entry in M.removeOwner(ledger, "1") do table.insert(ids, entry.Id) end
			return all({
				{ ids, expected }, { #M.ids(ledger), 4 }, { M.idsOf(ledgerOf(M, list), "2"), { "B03", "B06", "B09", "B12" } }, { M.ratio(ratioLedger, "B1"), 0.75 },
				{ M.countsOf(BK, ledgerOf(M, { { "B1", "1", "Wall" }, { "B2", "2", "Wall" } }), "1"), { Wall = 1, PressurePlate = 0, Tripwire = 0, Refinery = 0 } },
				{ M.get(ratioLedger, "B1"), { Id = "B1", OwnerKey = "1", Kind = "Wall", Hp = 450, MaxHp = 600 } },
			})
		end,
	}

	---------------------------------------------------------------------- BuildPlacement
	local PCFG = {
		Structures = { Wall = { Footprint = { w = 8, d = 2, h = 6 } }, Tripwire = { Footprint = { w = 10, d = 1, h = 3 }, PostInset = 0.5 } },
		Place = { Cooldown = 1, MaxDistance = 24, MaxHeightGap = 10, MinNormalY = 0.9, YawStep = 15, BaseKeepOut = 40, SpawnKeepOut = 20 },
		Remove = { MaxDistance = 40 },
	}
	local function pre(extra) return overlay({ Kind = "Wall", X = 10, Z = -5, Yaw = 45, Faction = "Civilian", Alive = true, Ready = true, Now = 100, LimitCode = "Ok", Distance = 10 }, extra) end
	local function probe(extra) return overlay({ HitGround = true, GroundY = 10, NormalY = 1, IsWater = false, OriginFootY = 10, KeepOutHit = false, Overlaps = 0 }, extra) end
	local function rbox(x, z, yaw, w, d, minY, maxY) return { Id = "", X = x, Z = z, Yaw = yaw, W = w, D = d, MinY = minY or 0, MaxY = maxY or 5 } end
	local function removeInput(extra) return overlay({ Id = "B1", Faction = "Civilian", Alive = true, Exists = true, OwnerKey = "7", RequesterKey = "7", Distance = 10 }, extra) end
	local placementChecks = {
		["precheck 순서"] = function(M)
			local input = pre({ Kind = "Nope", Faction = "Military", Alive = false, Ready = false, LastPlaceAt = 99.5, LimitCode = "KindLimit", Distance = 99 })
			return walk(function(i) return M.precheck(PCFG, BK, i) end, input, {
				{ "Invalid", { Kind = "Wall" } }, { "WrongFaction", { Faction = "Civilian" } }, { "NotAlive", { Alive = true } }, { "NotReady", { Ready = true } },
				{ "Cooldown", { LastPlaceAt = "<nil>" } }, { "KindLimit", { LimitCode = "Ok" } }, { "TooFar", { Distance = 0 } }, { "Ok", {} },
			})
		end,
		["precheck 경계"] = function(M)
			local function code(extra) return M.precheck(PCFG, BK, pre(extra)) end
			return all({
				{ code({ LastPlaceAt = 99 }), "Ok" }, { code({ LastPlaceAt = 99.01 }), "Cooldown" }, { code({ Distance = 24 }), "Ok" }, { code({ Distance = 24.01 }), "TooFar" },
				{ code({ Distance = 0 / 0 }), "TooFar" }, { code({ LimitCode = "AlarmLimit" }), "AlarmLimit" }, { code({ LimitCode = "TotalLimit" }), "TotalLimit" },
				{ code({ LimitCode = "BadKind" }), "Invalid" }, { code({ Yaw = math.huge }), "Invalid" }, { code({ X = "1" }), "Invalid" },
				{ code({ Faction = "<nil>" }), "WrongFaction" }, { code({ Alive = "<nil>" }), "NotAlive" },
			})
		end,
		["evaluate 순서·경계"] = function(M)
			local function code(extra) return M.evaluate(PCFG, probe(extra)) end
			local ordered = walk(function(i) return M.evaluate(PCFG, i) end, probe({ HitGround = false, IsWater = true, NormalY = 0.5, OriginFootY = 100, KeepOutHit = true, Overlaps = 2 }), {
				{ "NoGround", { HitGround = true } }, { "Water", { IsWater = false } }, { "Steep", { NormalY = 1 } }, { "TooFar", { OriginFootY = 10 } },
				{ "KeepOut", { KeepOutHit = false } }, { "Blocked", { Overlaps = 0 } }, { "Ok", {} },
			})
			return ordered and all({
				{ code({ NormalY = 0.9 }), "Ok" }, { code({ NormalY = 0.89 }), "Steep" }, { code({ GroundY = 20 }), "Ok" }, { code({ GroundY = 0 }), "Ok" },
				{ code({ GroundY = 20.01 }), "TooFar" }, { code({ GroundY = -0.01 }), "TooFar" }, { code({ GroundY = "<nil>" }), "NoGround" }, { code({ Overlaps = 1 }), "Blocked" },
			})
		end,
		["snapYaw"] = function(M)
			local out = {}
			for _, case in { { 7, 0 }, { 7.5, 15 }, { 22.5, 30 }, { 352.5, 0 }, { 375, 15 }, { -8, 345 }, { -7, 0 }, { 764, 45 } } do table.insert(out, { M.snapYaw(PCFG, case[1]), case[2] }) end
			table.insert(out, { M.snapYaw(PCFG, 0 / 0), nil })
			return all(out)
		end,
		["겹침"] = function(M)
			local a = rbox(0, 0, 0, 4, 4)
			return all({
				{ M.overlaps(a, rbox(4, 0, 0, 4, 4), 0), false }, { M.overlaps(a, rbox(3.99, 0, 0, 4, 4), 0), true }, { M.overlaps(a, rbox(4.3, 0, 0, 4, 4), 0.25), true },
				{ M.overlaps(a, rbox(4.3, 0, 0, 4, 4), 0.15), false }, { M.overlaps(a, rbox(4.3, 0, 0, 4, 4), 0), false },
				{ M.overlaps(rbox(0, 0, 0, 8, 2), rbox(5.2, 2.2, 45, 2, 2), 0), false }, { M.overlaps(rbox(0, 0, 0, 8, 2), rbox(4.5, 0.5, 45, 2, 2), 0), true },
				{ M.overlaps(rbox(0, 0, 0, 8, 2), rbox(5, 0, 90, 8, 2), 0), false }, -- 둘째 상자의 회전
				{ M.overlaps(rbox(0, 0, 90, 8, 2), rbox(0, 3.9, 0, 2, 2), 0), true }, { M.overlaps(rbox(0, 0, 90, 8, 2), rbox(0, 5, 0, 2, 2), 0), false },
				{ M.overlaps(a, rbox(0, 0, 0, 4, 4, 5, 9), 0), false }, { M.overlaps(a, rbox(0, 0, 0, 4, 4, 4.99, 9), 0), true }, { M.overlaps(a, rbox(0, 0, 0, 4, 4, 50, 60), 5), false },
				{ M.overlaps(a, rbox(0, 0, 0 / 0, 4, 4), 0), false }, { M.overlaps(a, rbox(0, 0, 0, 4, 4), -1), false },
			})
		end,
		["금지 반경"] = function(M)
			local base = { Id = "b", X = 0, Z = 0, Yaw = 0, W = 20, D = 20, MinY = 0, MaxY = 1 }
			local function hit(x, z, bases, points) return M.keepOutHit(PCFG, rbox(x, z, 0, 8, 2, 0, 6), bases, points) end
			return all({
				{ hit(50, 0, { base }, {}), true }, { hit(50.01, 0, { base }, {}), false }, { hit(0, 0, { base }, {}), true },
				{ hit(100, 80, {}, { { x = 100, z = 100 } }), true }, { hit(100, 79.9, {}, { { x = 100, z = 100 } }), false }, { hit(100, 80, {}, {}), false },
			})
		end,
		["기하"] = function(M)
			local b90 = M.bounds(rbox(10, 20, 90, 8, 2))
			local x1, z1, x2, z2 = M.wireEnds(PCFG, { X = 100, Z = 50, Yaw = 90, W = 10, D = 1 })
			local w1, _, w2 = M.wireEnds(PCFG, { X = 100, Z = 50, Yaw = 0, W = 10, D = 1 })
			local flat, turned = rbox(0, 0, 0, 8, 2), rbox(0, 0, 90, 8, 2)
			return all({
				{ M.bounds(rbox(10, 20, 0, 8, 2)), { MinX = 6, MinZ = 19, MaxX = 14, MaxZ = 21 } }, { near(b90.MinX, 9) and near(b90.MaxZ, 24) and near(b90.MaxX, 11), true },
				{ M.footprint(PCFG, "Wall", 5, -3, 90, 12), { Id = "", X = 5, Z = -3, Yaw = 90, W = 8, D = 2, MinY = 12, MaxY = 18 } },
				{ near(w1, 95.5) and near(w2, 104.5), true }, { near(x1, 100) and near(x2, 100) and near(z1, 54.5) and near(z2, 45.5), true },
				{ M.distanceToBox(flat, 1, 0.5), 0 }, { M.distanceToBox(flat, 7, 0), 3 }, { M.distanceToBox(flat, 0, -6), 5 }, { M.distanceToBox(flat, 7, 5), 5 },
				{ near(M.distanceToBox(turned, 0, -7), 3) and near(M.distanceToBox(turned, 7, 0), 6), true },
			})
		end,
		["checkRemove"] = function(M)
			local function code(extra) return M.checkRemove(PCFG, removeInput(extra)) end
			local ordered = walk(function(i) return M.checkRemove(PCFG, i) end, removeInput({ Id = "", Faction = "Military", Alive = false, Exists = false, OwnerKey = "8", Distance = 99 }), {
				{ "Invalid", { Id = "B1" } }, { "WrongFaction", { Faction = "Civilian" } }, { "NotAlive", { Alive = true } }, { "NotFound", { Exists = true } },
				{ "NotOwner", { OwnerKey = "7" } }, { "TooFar", { Distance = 40 } }, { "Ok", {} },
			})
			return ordered and all({ { code({ Distance = 40.01 }), "TooFar" }, { code({ Distance = 0 / 0 }), "TooFar" }, { code({ Id = 5 }), "Invalid" }, { code({ OwnerKey = "<nil>" }), "NotOwner" } })
		end,
	}

	---------------------------------------------------------------------- AlarmTrigger (수평 = (x, z), 발판 W=4·D=4, 사람 Radius 1)
	local ACFG = { Alarm = { Candidates = { Human = { Radius = 1, ReachAbove = 7, ReachBelow = 1.5 }, Monster = { Radius = 4, ReachAbove = 40, ReachBelow = 6 } } } }
	local MONSTER = { Radius = 4, ReachAbove = 40, ReachBelow = 6 }
	local function plate(extra) return overlay({ Id = "P1", Mode = "Plate", X = 0, Z = 0, Yaw = 0, W = 4, D = 4, MinY = 0, MaxY = 0.4 }, extra) end
	local function wire(extra) return overlay({ Id = "T1", Mode = "Wire", X = 0, Z = 0, Yaw = 0, W = 10, D = 1, MinY = 0, MaxY = 3, Wire = { x1 = -4.5, z1 = 0, x2 = 4.5, z2 = 0 } }, extra) end
	local function cand(from, to, extra)
		return overlay({ Key = "u1", From = { x = from[1], y = from[2], z = from[3] }, To = { x = to[1], y = to[2], z = to[3] }, Radius = 1, ReachAbove = 7, ReachBelow = 1.5 }, extra)
	end
	local function stand(x, y, z, extra) return cand({ x, y, z }, { x, y, z }, extra) end
	-- 후보 표로 질의를 만든다(경계가 겹치는 후보 Key). ranges 에 부른 범위를 기록한다
	local function world(devices, candidates, extra)
		local byKey, ranges = {}, {}
		for _, c in candidates do byKey[c.Key] = c end
		local input = {
			Devices = devices, Candidates = byKey, Now = 100, LastTriggerAt = {}, Cooldown = 8,
			Query = function(minX, minZ, maxX, maxZ)
				table.insert(ranges, { minX, minZ, maxX, maxZ })
				local keys = {}
				for key, c in byKey do
					if math.max(c.From.x, c.To.x) + c.Radius >= minX and math.min(c.From.x, c.To.x) - c.Radius <= maxX and math.max(c.From.z, c.To.z) + c.Radius >= minZ and math.min(c.From.z, c.To.z) - c.Radius <= maxZ then table.insert(keys, key) end
				end
				return keys
			end,
			Excluded = function() return false end,
		}
		return overlay(input, extra), ranges
	end
	local alarmChecks = {
		["plateHit 접촉"] = function(M)
			local long = plate({ Yaw = 90, W = 10, D = 2 })
			return all({
				{ M.plateHit(plate(), stand(0, 3, 0)), true }, { M.plateHit(plate(), stand(3, 3, 0)), true }, { M.plateHit(plate(), stand(3.01, 3, 0)), false },
				{ M.plateHit(plate(), stand(0, 3, 3.01)), false }, { M.plateHit(plate(), stand(3, 3, 3)), true }, { M.plateHit(plate(), stand(10, 3, 0)), false },
				{ M.plateHit(plate(), cand({ -50, 3, 0.5 }, { 50, 3, 0.5 })), true }, { M.plateHit(plate(), cand({ 0, 3, 40 }, { 0, 3, -40 })), true }, -- swept
				{ M.plateHit(plate(), cand({ -50, 3, 3.5 }, { 50, 3, 3.5 })), false }, { M.plateHit(plate(), cand({ -50, 3, 0 }, { -10, 3, 0 })), false },
				{ M.plateHit(long, stand(0, 3, 5.9)), true }, { M.plateHit(long, stand(2.1, 3, 0)), false }, { M.plateHit(long, stand(5.9, 3, 0)), false },
				{ M.plateHit(wire(), stand(0, 1, 0)), false }, { M.plateHit(plate({ X = 0 / 0 }), stand(0, 3, 0)), false },
			})
		end,
		["plateHit 높이"] = function(M)
			return all({
				{ M.plateHit(plate(), stand(0, 7.4, 0)), true }, { M.plateHit(plate(), stand(0, 7.41, 0)), false }, { M.plateHit(plate(), stand(0, -1.5, 0)), true },
				{ M.plateHit(plate(), stand(0, -1.51, 0)), false }, { M.plateHit(plate(), cand({ -10, 100, 0 }, { 0, 3, 0 })), false }, -- 들어갈 때 높이로 판정
				{ M.plateHit(plate(), cand({ -10, 3, 0 }, { 0, 9, 0 })), true }, { M.plateHit(plate(), cand({ 0, 3, 0 }, { 0, 100, 0 })), true },
				{ M.plateHit(plate(), stand(6, 20, 0, MONSTER)), true }, { M.plateHit(plate(), stand(6.01, 20, 0, MONSTER)), false }, { M.plateHit(plate(), stand(0, 40.5, 0, MONSTER)), false },
			})
		end,
		["wireHit 가로지름"] = function(M)
			local vertical = wire({ Wire = { x1 = 0, z1 = -4.5, x2 = 0, z2 = 4.5 } })
			return all({
				{ M.wireHit(wire(), cand({ 0, 1.5, -3 }, { 0, 1.5, 3 })), true }, { M.wireHit(wire(), cand({ 0, 1.5, 3 }, { 0, 1.5, -3 })), true },
				{ M.wireHit(wire(), cand({ 1, 1.5, -60 }, { 1, 1.5, 60 })), true }, { M.wireHit(wire(), stand(0, 1.5, 0)), false }, -- 선 위에 서 있다
				{ M.wireHit(wire(), stand(0, 1.5, 2)), false }, { M.wireHit(wire(), cand({ 0, 1.5, 2 }, { 3, 1.5, 5 })), false },
				{ M.wireHit(wire(), cand({ 0, 1.5, 0 }, { 0, 1.5, 3 })), false }, { M.wireHit(wire(), cand({ 0, 1.5, 0 }, { 0, 1.5, -3 })), false }, -- 선 위에서 출발
				{ M.wireHit(wire(), cand({ 0, 1.5, -3 }, { 0, 1.5, 0 })), true }, { M.wireHit(wire(), cand({ 0, 1.5, 3 }, { 0, 1.5, 0 })), true }, -- 선 위에 도착
				{ M.wireHit(vertical, cand({ -3, 1.5, 0 }, { 3, 1.5, 0 })), true }, { M.wireHit(vertical, cand({ -3, 1.5, 0 }, { -1, 1.5, 0 })), false },
				{ M.wireHit(plate(), cand({ 0, 1.5, -3 }, { 0, 1.5, 3 })), false },
			})
		end,
		["wireHit 범위·높이"] = function(M)
			local function across(x, y) return M.wireHit(wire(), cand({ x, y, -3 }, { x, y, 3 })) end
			return all({
				{ across(5.5, 1.5), true }, { across(5.6, 1.5), false }, { across(-5.5, 1.5), true }, { across(-5.6, 1.5), false }, { across(8, 1.5), false },
				{ across(0, 10), true }, { across(0, 10.01), false }, { across(0, -1.5), true }, { across(0, -1.51), false },
				{ M.wireHit(wire(), cand({ 0, 50, -3 }, { 0, 0, 3 })), false }, { M.wireHit(wire(), cand({ 0, 3, -3 }, { 0, 15, 3 })), true }, -- 가로지른 순간 y = 25 / 9
			})
		end,
		["scan 쿨다운·Checked"] = function(M)
			local function result(extra, cands) return M.scan(ACFG, (world({ plate() }, cands or { stand(0, 3, 0) }, extra))) end
			local excluded = world({ plate() }, { stand(0, 3, 0, { Key = "a" }), stand(1, 3, 0, { Key = "b" }) })
			excluded.Excluded = function(_, key) return key == "a" end
			local cooling, ready, rewound, scanned = result({ LastTriggerAt = { P1 = 92.01 } }), result({ LastTriggerAt = { P1 = 92 } }), result({ LastTriggerAt = { P1 = 200 } }), M.scan(ACFG, excluded)
			local far = { stand(0, 3, 5, { Key = "near" }) }
			for index = 1, 10 do table.insert(far, stand(1000 + index * 50, 3, 0, { Key = "far" .. index })) end
			local nearOnly = result(nil, far)
			return all({
				{ { #result().Triggers, result().Checked, result().Skipped }, { 1, 1, 0 } }, { { #cooling.Triggers, cooling.Checked, cooling.Skipped }, { 0, 0, 1 } },
				{ { #ready.Triggers, ready.Skipped }, { 1, 0 } }, { rewound.Skipped, 1 }, { { scanned.Triggers, scanned.Checked }, { { { DeviceId = "P1", CandidateKey = "b" } }, 1 } },
				{ { #nearOnly.Triggers, nearOnly.Checked }, { 0, 1 } }, -- 멀리 있는 후보는 질의에 안 잡힌다
				{ M.scan(ACFG, (world({}, { stand(0, 3, 0) }))), { Triggers = {}, Checked = 0, Skipped = 0 } },
			})
		end,
		["scan 순서·한 번만·질의"] = function(M)
			local first = M.scan(ACFG, (world({ plate() }, { stand(0, 3, 0, { Key = "b" }), stand(1, 3, 0, { Key = "a" }), stand(-1, 3, 0, { Key = "c" }) })))
			local lateInput = world({ plate() }, { stand(0, 3, 20, { Key = "a" }), stand(0, 3, 0, { Key = "b" }) })
			lateInput.Query = function() return { "b", "a", "a" } end
			local late = M.scan(ACFG, lateInput)
			local devices = { plate({ Id = "P2", X = 100 }), plate({ Id = "P1" }), wire({ Id = "P0", Z = -50, Wire = { x1 = -4.5, z1 = -50, x2 = 4.5, z2 = -50 } }) }
			local ordered = M.scan(ACFG, (world(devices, { stand(100, 3, 0, { Key = "u2" }), stand(0, 3, 0, { Key = "u1" }), cand({ 0, 1.5, -53 }, { 0, 1.5, -47 }, { Key = "u0" }) })))
			local ids = {}
			for _, trigger in ordered.Triggers do table.insert(ids, trigger.DeviceId .. ":" .. trigger.CandidateKey) end
			local rangeInput, ranges = world({ plate({ X = 10, Z = 20 }) }, {})
			M.scan(ACFG, rangeInput)
			return all({
				{ { first.Triggers, first.Checked }, { { { DeviceId = "P1", CandidateKey = "a" } }, 1 } }, { { late.Triggers, late.Checked }, { { { DeviceId = "P1", CandidateKey = "b" } }, 2 } },
				{ ids, { "P0:u0", "P1:u1", "P2:u2" } }, { ranges, { { 4, 14, 16, 26 } } },
			})
		end,
		["보조 규칙"] = function(M)
			local from = { x = 0, y = 0, z = 0 }
			return all({
				{ M.teleported(from, { x = 80, y = 0, z = 0 }, 80), false }, { M.teleported(from, { x = 80.01, y = 0, z = 0 }, 80), true }, { M.teleported(from, { x = 0 / 0, y = 0, z = 0 }, 80), true },
				{ M.recipients("20", { "30", "10", "20", "", 5, "10" }), { "20", "10", "30" } }, { M.recipients("20", nil), { "20" } },
				{ M.notifyDue(nil, 10, 3), true }, { M.notifyDue(7, 10, 3), true }, { M.notifyDue(7.01, 10, 3), false }, { M.notifyDue(11, 10, 3), true },
				{ M.candidateClass(false, true, true), "Human" }, { M.candidateClass(true, false, true), "Monster" }, { M.candidateClass(true, true, true), nil }, { M.candidateClass(true, true, false), "Monster" },
				{ M.deviceBounds(plate({ X = 10, Z = 20 }), 4), { MinX = 4, MinZ = 14, MaxX = 16, MaxZ = 26 } },
				{ M.candidateBounds(cand({ 5, 0, -3 }, { -2, 9, 8 })), { MinX = -3, MinZ = -4, MaxX = 6, MaxZ = 9 } },
			})
		end,
	}

	---------------------------------------------------------------------- ModLedger · ModRules
	local UNLOCKED = { Source = "Unlocked" }
	local modLedgerChecks = {
		["add 순서·Already"] = function(M)
			local ledger = M.new()
			M.add(MODS, ledger, "V1", "Mod_Health", UNLOCKED)
			return all({
				{ M.add(MODS, ledger, "", "Nope", { Source = "x" }), "BadKey" }, { M.add(MODS, ledger, "V1", "Nope", { Source = "x" }), "BadMod" },
				{ M.add(MODS, ledger, "V1", "Mod_Health", { Source = "x" }), "BadSource" }, { M.add(MODS, ledger, "V1", "Mod_Health", UNLOCKED), "Already" },
				{ M.add(MODS, ledger, "V2", "Mod_Health", { Source = "Farmed" }), "Ok" }, { M.get(ledger, "V2", "Mod_Health"), { Source = "Farmed" } }, { M.modCount(ledger), 2 },
			})
		end,
		["remove·list"] = function(M)
			local ledger = M.new()
			for _, mod in { "Mod_Speed", "Mod_Camo", "Mod_Health" } do M.add(MODS, ledger, "V1", mod, UNLOCKED) end
			M.add(MODS, ledger, "V2", "Mod_Camo", UNLOCKED)
			local listed, removed = M.list(MODS, ledger, "V1"), M.remove(ledger, "V1")
			return all({
				{ listed, { "Mod_Health", "Mod_Speed", "Mod_Camo" } }, { removed, { "Mod_Camo", "Mod_Health", "Mod_Speed" } }, { M.remove(ledger, "V1"), {} },
				{ M.has(ledger, "V1", "Mod_Camo"), false }, { M.has(ledger, "V2", "Mod_Camo"), true }, { { M.vehicleCount(ledger), M.modCount(ledger) }, { 1, 1 } },
			})
		end,
	}
	local MCFG = {
		Install = { Range = 20, Cooldown = 1, RequireEmpty = true, AllowOthersVehicles = false, TargetFaction = "Civilian" },
		Effects = { HealthScale = 1.5, SpeedScale = 1.25, DetectionScale = 0.6 },
		WeaponMount = { Allowed = { Wpn_Pistol_T1 = "VWpn_MountPistol_T1", Wpn_Smg_T1 = "VWpn_MountSmg_T1" }, RequireOwned = true },
	}
	local function target(extra) return overlay({ Alive = true, VehicleFaction = "Civilian", IsDefault = false, OwnerUserId = 7, Occupied = false }, extra) end
	local function minput(extra)
		return overlay({ ModId = "Mod_Health", Faction = "Civilian", Alive = true, Ready = true, UserId = 7, Target = target(), Seated = false, Distance = 5, Now = 100, Installed = false, Unlocked = true, FarmCount = 0, Owned = {} }, extra)
	end
	local modRulesChecks = {
		["check 순서"] = function(M)
			local input = minput({ ModId = "Nope", Faction = "Military", Alive = false, Ready = false, Target = "<nil>", Seated = true, Distance = 99, LastInstallAt = 99.5, Installed = true, Unlocked = false })
			return walk(function(i) return (M.check(MCFG, MODS, i)) end, input, {
				{ "Invalid", { ModId = "Mod_WeaponMount" } }, { "WrongFaction", { Faction = "Civilian" } }, { "NotAlive", { Alive = true } }, { "NotReady", { Ready = true } },
				{ "NoTarget", { Target = target({ VehicleFaction = "Military", OwnerUserId = 8 }) } }, { "WrongVehicle", { Target = target({ OwnerUserId = 8 }) } },
				{ "NotYours", { Target = target() } }, { "Seated", { Seated = false } }, { "TooFar", { Distance = 5 } }, { "Cooldown", { LastInstallAt = "<nil>" } },
				{ "Already", { Installed = false } }, { "NoPart", { Unlocked = true } }, { "BadOption", { Option = "Wpn_Smg_T1", Owned = { Wpn_Smg_T1 = true } } }, { "Ok", {} },
			})
		end,
		["check 경계"] = function(M)
			local function code(extra) return (M.check(MCFG, MODS, minput(extra))) end
			return all({
				{ code({ Distance = 20 }), "Ok" }, { code({ Distance = 20.01 }), "TooFar" }, { code({ Distance = 0 / 0 }), "TooFar" }, { code({ LastInstallAt = 99 }), "Ok" },
				{ code({ LastInstallAt = 99.01 }), "Cooldown" }, { code({ Seated = true }), "Seated" }, { code({ Target = target({ Occupied = true }) }), "Seated" },
				{ code({ Installed = true }), "Already" }, { code({ Alive = "<nil>" }), "NotAlive" }, { code({ Faction = "Military" }), "WrongFaction" }, { code({ ModId = "Wpn_Pistol_T1" }), "Invalid" },
			})
		end,
		["Source"] = function(M)
			local function result(extra) local code, source = M.check(MCFG, MODS, minput(extra)) return { code, source } end
			return all({
				{ result({ Unlocked = true, FarmCount = 3 }), { "Ok", "Unlocked" } }, { result({ Unlocked = false, FarmCount = 1 }), { "Ok", "Farmed" } },
				{ result({ Unlocked = false, FarmCount = 0.5 }), { "NoPart" } }, { result({ Unlocked = false, FarmCount = 0 }), { "NoPart" } },
				{ result({ Unlocked = false, FarmCount = 0, FreeInstall = true }), { "Ok", "Unlocked" } }, { result({ Unlocked = false, FarmCount = 2, FreeInstall = true }), { "Ok", "Unlocked" } },
				{ result({ Unlocked = false, FarmCount = 0, FreeInstall = true, Seated = true }), { "Seated" } },
			})
		end,
		["vehicleCheck"] = function(M)
			local open = { Install = overlay(table.clone(MCFG.Install), { AllowOthersVehicles = true }) }
			local function code(extra, cfg) return M.vehicleCheck(cfg or MCFG, target(extra), 7) end
			return all({
				{ M.vehicleCheck(MCFG, nil, 7), "NoTarget" }, { code({ Alive = false }), "NoTarget" }, { code({ VehicleFaction = "Military" }), "WrongVehicle" }, { code({ OwnerUserId = 8 }), "NotYours" },
				{ code({ OwnerUserId = 8, IsDefault = true }), "Ok" }, { code({ OwnerUserId = 7 }), "Ok" }, { code({ OwnerUserId = 8 }, open), "Ok" }, { code({ VehicleFaction = "Military" }, open), "WrongVehicle" },
			})
		end,
		["resolveOption"] = function(M)
			local function resolve(mod, option, owned) local ok, resolved = M.resolveOption(MCFG, MODS, mod, option, owned or { Wpn_Smg_T1 = true }) return { ok, resolved } end
			return all({
				{ resolve("Mod_WeaponMount", "Wpn_Smg_T1"), { true, "VWpn_MountSmg_T1" } }, { resolve("Mod_WeaponMount", "Wpn_Pistol_T1"), { false } }, -- 허용이지만 미보유
				{ resolve("Mod_WeaponMount", "Wpn_Rifle_T1", { Wpn_Rifle_T1 = true }), { false } }, -- 보유했지만 허용 밖
				{ resolve("Mod_WeaponMount", nil), { false } }, { resolve("Mod_Health", nil), { true } }, { resolve("Mod_Camo", "Wpn_Smg_T1"), { false } }, { resolve("Nope", nil), { false } },
			})
		end,
		["pickTarget"] = function(M)
			local function pick(list)
				local candidates = {}
				for _, item in list do table.insert(candidates, { Key = item[1], Distance = item[2], Eligible = item[3] ~= false }) end
				return M.pickTarget(MCFG, candidates)
			end
			return all({
				{ pick({ { "V3", 9 }, { "V1", 4 }, { "V2", 7 } }), "V1" }, { pick({ { "V9", 4 }, { "V10", 4 }, { "V2", 4 } }), "V10" }, { pick({ { "V1", 1, false }, { "V2", 15 } }), "V2" },
				{ pick({ { "V1", 20 } }), "V1" }, { pick({ { "V1", 20.01 } }), nil }, { pick({ { "V1", 0 / 0 }, { "V2", 3 } }), "V2" },
			})
		end,
		["effects·attr"] = function(M)
			local health, speed = M.effects(MCFG, MODS, { "Mod_Health" }, nil), M.effects(MCFG, MODS, { "Mod_Speed", "Mod_Reflector" }, nil)
			return all({
				{ { health.HealthScale, health.SpeedScale, health.DetectionScale }, { 1.5, 1, 1 } }, { { speed.HealthScale, speed.SpeedScale, speed.DetectionScale }, { 1, 1.25, 0.6 } },
				{ M.effects(MCFG, MODS, { "Mod_WeaponMount" }, "VWpn_MountSmg_T1").MountedWeapon, "VWpn_MountSmg_T1" }, { M.effects(MCFG, MODS, { "Mod_Health" }, "VWpn_MountSmg_T1").MountedWeapon, nil },
				{ { M.effects(MCFG, MODS, { "Mod_Camo" }, nil).Camo, M.effects(MCFG, MODS, {}, nil).Camo }, { true, false } },
				{ M.modsAttr(MODS, { "Mod_Camo", "Mod_Health", "Mod_Camo", "Nope" }), "Mod_Health,Mod_Camo" }, { M.modsAttr(MODS, {}), nil },
				{ M.parseModsAttr("abcd,abcde,,x", 4), { abcd = true, x = true } }, { M.parseModsAttr(5, 4), {} },
			})
		end,
	}

	---------------------------------------------------------------------- CamoSample
	local CCFG = {
		SampleInterval = 1.5, ForceInterval = 10, MinMoveDistance = 3, MaxPerTick = 2, BlendRatio = 0.6, ChangeEpsilon = 12, ColorStep = 8, DefaultColor = { 110, 120, 90 }, FallbackMaterial = "Fabric",
		Materials = { Grass = { 106, 127, 63 }, Sand = { 190, 170, 120 }, Fabric = { 80, 90, 70 } },
	}
	local function rgb(r, g, b) return { r = r, g = g, b = b } end
	local function pos(x, z) return { x = x, y = 5, z = z } end
	local camoChecks = {
		["sample"] = function(M)
			return all({
				{ M.sample(CCFG, { Material = "Grass", IsTerrain = true, TerrainColor = rgb(10, 20, 30) }), { Color = rgb(10, 20, 30), Material = "Grass" } },
				{ M.sample(CCFG, { Material = "Sand", IsTerrain = true }), { Color = rgb(190, 170, 120), Material = "Sand" } },
				{ M.sample(CCFG, { Material = "Sand", IsTerrain = false, Color = rgb(1, 2, 3), TerrainColor = rgb(9, 9, 9) }), { Color = rgb(1, 2, 3), Material = "Sand" } },
				{ M.sample(CCFG, { Material = "Neon", IsTerrain = false, Color = rgb(5, 6, 7) }), { Color = rgb(5, 6, 7), Material = "Fabric" } },
				{ M.sample(CCFG, { Material = "Neon", IsTerrain = false }), { Color = rgb(80, 90, 70), Material = "Fabric" } },
				{ M.sample(CCFG, { Material = "Grass", IsTerrain = false, Color = rgb(300, -5, 12.5) }).Color, rgb(255, 0, 13) },
				{ M.sample(CCFG, nil), nil }, { M.sample(CCFG, { Material = 5, IsTerrain = true }), nil },
			})
		end,
		["색 연산"] = function(M)
			return all({
				{ M.quantize(rgb(3, 4, 5), 8), rgb(0, 8, 8) }, { M.quantize(rgb(252, 255, 100), 8), rgb(255, 255, 104) }, { M.distance(rgb(0, 0, 0), rgb(3, 4, 0)), 5 },
				{ M.blend(nil, rgb(1, 2, 3), 0.1), rgb(1, 2, 3) }, { M.blend(rgb(0, 100, 200), rgb(100, 100, 0), 0.5), rgb(50, 100, 100) }, { M.blend(rgb(0, 0, 0), rgb(5, 5, 5), 0.5), rgb(3, 3, 3) },
				{ M.blend(rgb(0, 0, 0), rgb(10, 10, 10), 5), rgb(10, 10, 10) }, { M.blend(rgb(0, 0, 0), rgb(10, 10, 10), -1), rgb(0, 0, 0) },
				{ M.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), 0.25), rgb(0.25, 2.5, 25) }, { M.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), 9), rgb(1, 10, 100) },
			})
		end,
		["decide"] = function(M)
			local last, exact = { Color = rgb(96, 96, 96), Material = "Grass" }, { BlendRatio = 1, ColorStep = 4, ChangeEpsilon = 12 }
			local firstWrite, first = M.decide(CCFG, nil, { Color = rgb(101, 99, 3), Material = "Sand" })
			local bigWrite, big = M.decide(CCFG, last, { Color = rgb(196, 96, 96), Material = "Grass" })
			local smallWrite, small = M.decide(CCFG, last, { Color = rgb(100, 96, 96), Material = "Grass" })
			return all({
				{ { firstWrite, first }, { true, { Color = rgb(104, 96, 0), Material = "Sand" } } }, { { bigWrite, big }, { true, { Color = rgb(160, 96, 96), Material = "Grass" } } },
				{ smallWrite, false }, { small == last, true }, { (M.decide(CCFG, last, { Color = rgb(96, 96, 96), Material = "Sand" })), true },
				{ (M.decide(exact, last, { Color = rgb(108, 96, 96), Material = "Grass" })), true }, { (M.decide(exact, last, { Color = rgb(104, 96, 96), Material = "Grass" })), false },
			})
		end,
		["due"] = function(M)
			local function due(state, now, position) return M.due(CCFG, state, now, position) end
			return all({
				{ due({}, 100, pos(0, 0)), true }, { due({ LastAt = 200, LastPos = pos(0, 0) }, 100, pos(0, 0)), true }, { due({ LastAt = 99, LastPos = pos(0, 0) }, 100, pos(100, 0)), false },
				{ due({ LastAt = 98.5, LastPos = pos(0, 0) }, 100, pos(100, 0)), true }, { due({ LastAt = 95 }, 100, pos(0, 0)), true },
				{ due({ LastAt = 95, LastPos = pos(0, 0) }, 100, pos(3, 0)), true }, { due({ LastAt = 95, LastPos = pos(0, 0) }, 100, pos(2.99, 0)), false },
				{ due({ LastAt = 95, LastPos = pos(0, 0) }, 100, { x = 0, y = 500, z = 0 }), false }, { due({ LastAt = 91, LastPos = pos(0, 0) }, 100, pos(0, 0)), false },
				{ due({ LastAt = 90, LastPos = pos(0, 0) }, 100, pos(0, 0)), true },
			})
		end,
		["pickDue"] = function(M)
			local function entry(key, lastAt, x) return { Key = key, LastAt = lastAt, LastPos = pos(0, 0), Position = pos(x or 50, 0) } end
			local entries, many = { entry("c", 50), entry("a", 60), { Key = "z", Position = pos(0, 0) }, entry("b", 50) }, table.clone(CCFG)
			many.MaxPerTick = 10
			return all({
				{ M.pickDue(CCFG, entries, 100), { "z", "b" } }, { M.pickDue(many, entries, 100), { "z", "b", "c", "a" } },
				{ M.pickDue(CCFG, { entry("fresh", 99.5), entry("old", 10), entry("still", 95, 0) }, 100), { "old" } },
			})
		end,
		["paintable"] = function(M)
			local skip = { MountVisual = true }
			return all({
				{ M.paintable("Body", "Part", skip), true }, { M.paintable("Body", "MeshPart", skip), true }, { M.paintable("Body", "UnionOperation", skip), true },
				{ M.paintable("Body", "Seat", skip), false }, { M.paintable("Body", "Attachment", skip), false }, { M.paintable("MountVisual", "Part", skip), false }, { M.paintable(5, "Part", skip), false },
			})
		end,
	}

	---------------------------------------------------------------------- BuildUiState · ModUiState · VehicleWeapon
	local UI = {
		ModeBarButtonSize = { 88, 56 }, ModeBarGap = 10, ModeBarBottomMargin = 150, Padding = 14, TitleHeight = 56, MessageHeight = 36, RowHeight = 88, RowGap = 10, HintTextSize = 18,
		CloseButtonSize = { 140, 56 }, PanelWidth = 520, PanelMaxHeightScale = 0.88, OpenButtonSize = { 190, 48 }, OpenButtonGap = 8,
	}
	local BCFG = { Place = { MaxDistance = 24, MaxHeightGap = 10, MinNormalY = 0.9, YawStep = 15 }, Client = { GhostForward = 12 }, Limits = { PerPlayerKind = { Wall = 10, PressurePlate = 3, Tripwire = 3, Refinery = 1 } } }
	local GHOST_UI = { GhostValidColor = { 90, 200, 120 }, GhostInvalidColor = { 220, 80, 70 }, DemolishColor = { 150, 60, 50 }, GhostTransparency = 0.5 }
	local BAR = { "Rotate", "Place", "Demolish", "Cancel" }
	local buildUiChecks = {
		["bearing"] = function(M)
			local function dirAt(degrees) local rad = math.rad(degrees) return (M.bearing(0, 0, 100 * math.sin(rad), -100 * math.cos(rad))) end
			return all({
				{ { M.bearing(0, 0, 0, -10) }, { "N", 10 } }, { { M.bearing(0, 0, 10, 0) }, { "E", 10 } }, { { M.bearing(0, 0, 0, 10) }, { "S", 10 } }, { { M.bearing(0, 0, -10, 0) }, { "W", 10 } },
				{ { M.bearing(0, 0, 10, -10) }, { "NE", 14 } }, { { M.bearing(0, 0, -10, 10) }, { "SW", 14 } }, { { M.bearing(0, 0, 3, 4) }, { "SE", 5 } }, { { M.bearing(5, 5, 5, 5) }, { "N", 0 } },
				{ { dirAt(22.4), dirAt(22.6), dirAt(67.6), dirAt(337.4), dirAt(337.6), dirAt(202.6) }, { "N", "NE", "E", "NW", "N", "SW" } },
				{ select(2, M.bearing(0, 0, 0.5, 0)), 1 }, { select(2, M.bearing(0, 0, 0, -12.4)), 12 },
			})
		end,
		["toast"] = function(M)
			local function keys(toasts, now)
				local result = M.toastCompute({ Toasts = toasts, Now = now, CfgClient = { ToastSeconds = 6, MaxVisible = 3 }, UiCfg = { FadeSeconds = 0.4 } })
				local list = {}
				for _, row in result.Rows do table.insert(list, row.Key) end
				return list, result
			end
			local one, many = { { Key = "x", Text = "hello", At = 10 } }, {}
			for index = 1, 6 do table.insert(many, { Key = "k" .. index, Text = "t", At = 10 + index * 0.1 }) end
			local mixed = { { Key = "old", Text = "o", At = 1 }, { Key = "a", Text = "a", At = 10 }, { Key = "b", Text = "b", At = 10 }, { Key = "new", Text = "n", At = 12 }, { Key = "future", Text = "f", At = 20 } }
			local _, fading = keys(one, 15.8)
			return all({
				{ (keys(mixed, 13)), { "new", "b", "a" } }, { (keys(one, 15.99)), { "x" } }, { (keys(one, 16)), {} }, { (keys(one, 9.99)), {} }, { (keys(many, 11)), { "k6", "k5", "k4" } },
				{ near(fading.Rows[1].Alpha, 0.5), true },
			})
		end,
		["열기 버튼·막대·창"] = function(M)
			local bar, narrow, fit = M.modeBarRects(UI, { w = 1280, h = 720 }, BAR), M.modeBarRects(UI, { w = 360, h = 640 }, BAR), M.modeBarRects(UI, { w = 382, h = 640 }, BAR)
			local width, short = (360 - 28 - 30) / 4, M.panelRect(UI, { w = 844, h = 390 }, 3)
			return all({
				{ rectIs(M.openButtonRect(UI, { x = 100, y = 20, w = 220, h = 50 }), 115, 78, 190, 48), true }, { rectIs(bar.Rotate, 449, 514, 88, 56) and rectIs(bar.Cancel, 743, 514, 88, 56), true },
				{ rectIs(narrow.Rotate, 14, 434, width, 56) and rectIs(narrow.Cancel, 14 + 3 * (width + 10), 434, width, 56), true }, { rectIs(fit.Rotate, 0, 434, 88, 56), true },
				{ rectIs(M.panelRect(UI, { w = 1280, h = 720 }, 3), 380, 84, 520, 552), true }, { rectIs(M.panelRect(UI, { w = 1280, h = 720 }, 0), 380, 226, 520, 268), true },
				{ M.panelRect(UI, { w = 360, h = 640 }, 3).w, 332 }, { near(short.h, 390 * 0.88), true }, { M.panelRect(UI, { w = 1280, h = 720 }, -1).h, 268 },
			})
		end,
		["ghost"] = function(M)
			local function ghostInput(extra) return overlay({ Cfg = BCFG, UiCfg = GHOST_UI, Demolish = false, X = 10, Z = 0, Yaw = 0, PlayerX = 0, PlayerZ = 0, PlayerFootY = 10, Ground = { Hit = true, Y = 10, NormalY = 1, IsWater = false }, Count = 0, Limit = 3 }, extra) end
			local function code(extra) return M.ghostCompute(ghostInput(extra)).Code end
			local ordered = walk(function(i) return M.ghostCompute(i).Code end, ghostInput({ Count = 3, X = 100, Ground = { Hit = false } }), {
				{ "Full", { Count = 0 } }, { "TooFar", { X = 10 } }, { "NoGround", { Ground = { Hit = true, Y = 10, NormalY = 0.5, IsWater = true } } },
				{ "Water", { Ground = { Hit = true, Y = 10, NormalY = 0.5, IsWater = false } } }, { "Steep", { Ground = { Hit = true, Y = 10, NormalY = 1, IsWater = false } } }, { "Ok", {} },
			})
			return ordered and all({
				{ code({ Count = 2 }), "Ok" }, { code({ X = 24 }), "Ok" }, { code({ X = 24.01 }), "TooFar" }, { code({ Ground = { Hit = true, Y = 20, NormalY = 1 } }), "Ok" },
				{ code({ Ground = { Hit = true, Y = 20.01, NormalY = 1 } }), "TooFar" }, { code({ Ground = { Hit = true, Y = 10, NormalY = 0.9 } }), "Ok" }, { code({ Ground = { Hit = true, Y = 10, NormalY = 0.89 } }), "Steep" },
				{ M.ghostCompute(ghostInput()).Color, { r = 90, g = 200, b = 120 } }, { M.ghostCompute(ghostInput({ Count = 3 })).Color, { r = 220, g = 80, b = 70 } },
				{ M.ghostCompute(ghostInput({ Count = 3, Demolish = true })).Color, { r = 150, g = 60, b = 50 } },
			})
		end,
		["ghostPoint·rotateYaw"] = function(M)
			local function point(look, aim, touch) local r = M.ghostPoint(BCFG, { x = 0, y = 5, z = 0 }, look, aim, touch) return { math.round(r.x * 1000) / 1000, math.round(r.z * 1000) / 1000 } end
			return all({
				{ point({ x = 0, z = -1 }, { x = 10, z = -3 }, false), { 10, -3 } }, { point({ x = 0, z = -1 }, nil, false), { 0, -12 } }, { point({ x = 3, z = 4 }, { x = 10, z = -3 }, true), { 7.2, 9.6 } },
				{ point({ x = 0, z = 0 }, nil, true), { 0, -12 } }, { point({ x = 0, z = -1 }, { x = 30, z = 40 }, false), { 14.4, 19.2 } }, { point({ x = 0, z = -1 }, { x = 0, z = -24 }, false), { 0, -24 } },
				{ M.rotateYaw(BCFG, 0), 15 }, { M.rotateYaw(BCFG, 345), 0 }, { M.rotateYaw(BCFG, 350), 5 }, { M.rotateYaw(BCFG, 0 / 0), 0 },
			})
		end,
		["menu·parse"] = function(M)
			local function menu(extra)
				return M.menuCompute(overlay({
					Faction = "Civilian", CivilianFaction = "Civilian", Phase = "Alive", AlivePhase = "Alive", Registry = BK, Cfg = BCFG, Strings = Strings, Demolish = false, Now = 10,
					ResultClearSeconds = 3, IsTouch = false, Keys = { Open = "F", Place = "C", Rotate = "T", Demolish = "Y" },
				}, extra))
			end
			local full = menu({ Snapshot = { Seq = 1, CooldownEndsAt = 0, Counts = { Wall = 10, PressurePlate = 2, Tripwire = 0 } } })
			local function shown(now) return menu({ Now = now, Result = { Code = "Ok", Ok = true, At = 10 } }).MessageText ~= nil end
			local function okAt(extra) return menu({ Result = overlay({ Code = "Ok", Ok = true, At = 9 }, extra) }).MessageText end
			local cfg = { MaxIdLength = 8 }
			return all({
				{ { menu().ButtonVisible, #menu().Rows }, { true, 4 } }, { { menu({ Phase = "Lobby" }).ButtonVisible, #menu({ Phase = "Lobby" }).Rows }, { false, 0 } },
				{ { menu({ Faction = "Military" }).ButtonVisible, #menu({ Faction = "Military" }).Rows }, { false, 0 } }, { { full.Rows[1].CanSelect, full.Rows[2].CanSelect }, { false, true } },
				{ { menu({ Selected = "Wall" }).Rows[1].Selected, menu({ Selected = "Wall", Demolish = true }).Rows[1].Selected }, { true, false } },
				{ menu().HintText, string.format(Strings.Build.HintPc, "C", "T", "Y", "F") }, { menu({ IsTouch = true }).HintText, Strings.Build.HintTouch },
				{ menu({ Demolish = true, IsTouch = true }).HintText, Strings.Build.DemolishHint }, { okAt(), Strings.Build.OkPlaced }, { okAt({ Removed = true }), Strings.Build.OkRemoved },
				{ menu({ Result = { Code = "Water", Ok = false, At = 9 } }).MessageText, Strings.Build.Results.Water }, { { shown(10), shown(12.99), shown(13), shown(9.9) }, { true, true, false, false } },
				{ { M.acceptSnapshot(2, 2), M.acceptSnapshot(2, 3) }, { false, true } }, { M.parseSnapshot(cfg, BK, { Seq = 1, CooldownEndsAt = 0, Counts = { Wall = -1 } }), nil },
				{ M.parseSnapshot(cfg, BK, { Seq = 1, CooldownEndsAt = 0 }), nil }, { M.parseAlarm(cfg, BK, { DeviceId = "B1", Kind = "Wall", X = 0, Z = 0, ServerTime = 1 }), nil },
				{ M.parseAlarm(cfg, BK, { DeviceId = "B1", Kind = "Tripwire", X = 0, Z = 0, ServerTime = 1 }) ~= nil, true },
			})
		end,
	}
	local GARAGE = { Padding = 14, TitleHeight = 56, MessageHeight = 36, HeaderHeight = 36, CloseButtonSize = { 140, 64 }, PanelWidth = 560, PanelMaxHeightScale = 0.88 }
	local TABUI = { TabHeight = 48, TabButtonSize = { 140, 44 }, TargetHeight = 36, RowHeight = 96, OptionRowHeight = 44, RowGap = 10 }
	local MODCFG, WEAPONS, VEHICLE = { WeaponMount = { Allowed = { Wpn_Smg_T1 = "x", Wpn_Pistol_T1 = "y" } } }, { "Wpn_Pistol_T1", "Wpn_Smg_T1" }, { IsModel = true }
	local ALL_MODS = { Mod_Health = true, Mod_Speed = true, Mod_WeaponMount = true, Mod_Reflector = true, Mod_Camo = true }
	local function snapshot(extra) return overlay({ Seq = 1, Target = VEHICLE, TargetVehicleId = "Civ_Vehicle_1", Installed = {}, CooldownEndsAt = 0, OwnedWeapons = {} }, extra) end
	local function tabInput(extra) return overlay({ Snapshot = snapshot(), Registry = MODS, Cfg = MODCFG, Strings = Strings, FarmMods = {}, Unlocked = ALL_MODS, Now = 10, ResultClearSeconds = 3, WeaponItemOrder = WEAPONS }, extra) end
	local modUiChecks = {
		["tab 상태"] = function(M)
			local function row(extra, modId)
				local view = M.tabCompute(tabInput(extra))
				for _, r in view.Rows do if r.ModId == (modId or "Mod_Health") then return r, view end end
			end
			local ordered = walk(function(i) return M.tabCompute(i).Rows[1].Status end, tabInput({ Snapshot = snapshot({ Installed = { Mod_Health = true }, Target = "<nil>", CooldownEndsAt = 30 }), Unlocked = {} }), {
				{ "Installed", { Snapshot = snapshot({ Target = "<nil>", CooldownEndsAt = 30 }) } }, { "NoTarget", { Snapshot = snapshot({ CooldownEndsAt = 30 }) } },
				{ "NoPart", { Unlocked = { Mod_Health = true } } }, { "Cooldown", { Snapshot = snapshot() } }, { "Ready", {} },
			})
			local owned = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true } })
			local _, withOption = row({ Snapshot = owned })
			local _, coolingOption = row({ Snapshot = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true }, CooldownEndsAt = 99 }) })
			local narrow = { WeaponMount = { Allowed = { Wpn_Pistol_T1 = "y" } } }
			return ordered and all({
				{ row({ Snapshot = "<nil>" }).Status, "Unknown" }, { row({ Snapshot = snapshot({ CooldownEndsAt = 10 }) }).Status, "Ready" }, { row({ Snapshot = snapshot({ CooldownEndsAt = 10.01 }) }).Status, "Cooldown" },
				{ row({ Snapshot = snapshot({ CooldownEndsAt = 12.3 }) }).StatusText, string.format(Strings.Mod.StatusCooldown, 3) },
				{ row({ Unlocked = {}, FarmMods = { Mod_Health = 1 } }).CanInstall, true }, { row({ Unlocked = {}, FarmMods = { Mod_Health = 0 } }).CanInstall, false },
				{ row({ Unlocked = { Mod_Health = true }, FarmMods = { Mod_Health = 2 } }).SourceText, Strings.Mod.SourceUnlocked }, { row({ Unlocked = {}, FarmMods = { Mod_Health = 2 } }).SourceText, string.format(Strings.Mod.SourceFarmed, 2) },
				{ row({ Snapshot = owned }, "Mod_WeaponMount").CanInstall, false }, { row({ Snapshot = owned, SelectedOption = "Wpn_Smg_T1" }, "Mod_WeaponMount").CanInstall, true },
				{ row({ Snapshot = owned, SelectedOption = "Wpn_Pistol_T1" }, "Mod_WeaponMount").CanInstall, false }, { row({ Snapshot = owned, SelectedOption = "Wpn_Smg_T1", Cfg = narrow }, "Mod_WeaponMount").CanInstall, false },
				{ { withOption.OptionVisible, #withOption.OptionRows, coolingOption.OptionVisible }, { true, 2, true } },
				{ select(2, row({ Snapshot = snapshot({ Installed = { Mod_WeaponMount = true } }) })).OptionVisible, false },
			})
		end,
		["tab 결과·파싱"] = function(M)
			local function message(now) return M.tabCompute(tabInput({ Now = now, Result = { Code = "Ok", Ok = true, At = 10 } })).MessageText ~= nil end
			local function isInstance(value) return type(value) == "table" and value.IsModel == true end
			local function parse(extra) return M.parseSnapshot({ MaxIdLength = 16 }, MODS, snapshot(extra), isInstance) end
			return all({
				{ { message(10), message(12.99), message(13), message(9.9) }, { true, true, false, false } }, { parse() ~= nil, true }, { parse({ Target = {} }), nil }, { parse({ TargetVehicleId = "<nil>" }), nil },
				{ parse({ Installed = { Nope = true } }), nil }, { parse({ OwnedWeapons = { Wpn_Smg_T1 = false } }), nil }, { { M.acceptSnapshot(2, 2), M.acceptSnapshot(2, 3) }, { false, true } },
				{ { M.resultMessage(Strings, "Ok") }, { Strings.Mod.OkMessage, false } }, { { M.resultMessage(Strings, "???") }, { Strings.Mod.Results.Error, true } },
			})
		end,
		["panel·tab 배치"] = function(M)
			local tall = { w = 1280, h = 1400 }
			local five, withOptions, short = M.panelRect(GARAGE, TABUI, tall, 5, 0), M.panelRect(GARAGE, TABUI, tall, 5, 4), M.panelRect(GARAGE, TABUI, { w = 844, h = 390 }, 5, 4)
			local rects, squeezed = M.tabRects(GARAGE, TABUI, { x = 360, y = 100, w = 560, h = 800 }), M.tabRects(GARAGE, TABUI, { x = 40, y = 0, w = 200, h = 400 })
			return all({
				{ rectIs(five, 360, 271, 560, 858), true }, { rectIs(withOptions, 360, 143, 560, 1114), true }, { M.panelRect(GARAGE, TABUI, tall, 5, 1).h - five.h, 36 + 44 + 14 },
				{ M.panelRect(GARAGE, TABUI, { w = 360, h = 1400 }, 5, 0).w, 332 }, { near(short.h, 390 * 0.88), true },
				{ rectIs(rects.Garage, 493, 186, 140, 44) and rectIs(rects.Mods, 647, 186, 140, 44), true }, { rectIs(squeezed.Garage, 54, 86, 79, 44) and rectIs(squeezed.Mods, 147, 86, 79, 44), true },
			})
		end,
	}
	local VREG = { Info = { Static = { Weapons = { { Slot = 1, WeaponId = "VWpn_A" }, { Slot = 2, WeaponId = "VWpn_B" } } }, Plain = {} } }
	local vehicleWeaponChecks = {
		["거치 무기"] = function(M)
			return all({
				{ M.weaponsOfMounted(VREG, "Static", "VWpn_M"), { { Slot = 1, WeaponId = "VWpn_A" }, { Slot = 2, WeaponId = "VWpn_B" } } }, { M.weaponsOfMounted(VREG, "Plain", "VWpn_M"), { { Slot = 1, WeaponId = "VWpn_M" } } },
				{ M.weaponsOfMounted(VREG, "Plain", nil), {} }, { M.weaponsOfMounted(VREG, "Plain", 5), {} }, { M.weaponAtMounted(VREG, "Static", "VWpn_M", 2), "VWpn_B" },
				{ M.weaponAtMounted(VREG, "Static", "VWpn_M", 3), nil }, { M.weaponAtMounted(VREG, "Plain", "VWpn_M", 1), "VWpn_M" }, { M.weaponAtMounted(VREG, "Plain", "VWpn_M", 2), nil },
				{ M.weaponAtMounted(VREG, "Plain", "VWpn_M", 1.5), nil },
			})
		end,
	}
	-- stylua: ignore end

	-- 변이 줄: 모듈 ||| 설명 ||| 바꿀 문자열 ||| 대체(<empty> = 빈 문자열) ||| 검사 이름
	local MUTATIONS = [==[
BuildLedger ||| 종류별 상한이 상한 미만까지만 막음 ||| if BuildLedger.count(ledger, ownerKey, kind) >= limitOf(cfg, "PerPlayerKind", kind) then ||| if BuildLedger.count(ledger, ownerKey, kind) > limitOf(cfg, "PerPlayerKind", kind) then ||| 상한 경계·순서
BuildLedger ||| 경보 상한이 하나 더 허용됨 ||| >= limitOf(cfg, "MaxAlarmTotal", nil) ||| > limitOf(cfg, "MaxAlarmTotal", nil) ||| 상한 경계·순서
BuildLedger ||| 전체 상한이 하나 더 허용됨 ||| if BuildLedger.count(ledger) >= limitOf(cfg, "MaxTotal", nil) then ||| if BuildLedger.count(ledger) > limitOf(cfg, "MaxTotal", nil) then ||| 상한 경계·순서
BuildLedger ||| 벽도 경보 상한을 받음 ||| registry.Info[kind].Class == "Alarm" ||| true ||| 상한 경계·순서
BuildLedger ||| Duplicate 가 종류 검사 뒤로 밀림 ||| if entriesOf(ledger)[id] ~= nil then ||| if entriesOf(ledger)[id] ~= nil and type(kind) == "string" then ||| add 순서·코드
BuildLedger ||| BadOwner 검사 삭제 ||| if not isKey(ownerKey) then\n\t\treturn code.BadOwner ||| if false then\n\t\treturn code.BadOwner ||| add 순서·코드
BuildLedger ||| 피해가 HP 로 잘리지 않음 ||| local applied = math.min(amount, before) ||| local applied = amount ||| damage
BuildLedger ||| Destroyed 경계 ||| Destroyed = entry.Hp <= 0, ||| Destroyed = entry.Hp < 0, ||| damage
BuildLedger ||| HP 0 항목이 Dead 로 걸러지지 않음 ||| if before <= 0 then ||| if before < 0 then ||| damage
BuildLedger ||| 아군도 피해 줌 ||| or ally == true then ||| then ||| damageAllowed
BuildLedger ||| Id 정렬 삭제 ||| table.sort(list) ||| local _ = list ||| 소유자 제거·조회
BuildPlacement ||| 진영 검사 삭제(precheck) ||| or not isFinite(input.Yaw)\n\tthen\n\t\treturn code.Invalid\n\tend\n\tif input.Faction ~= BuildPlacement.FACTION then ||| or not isFinite(input.Yaw)\n\tthen\n\t\treturn code.Invalid\n\tend\n\tif false then ||| precheck 순서
BuildPlacement ||| 쿨다운 경계 ||| input.Now - input.LastPlaceAt < numberOf(cfg, "Place", "Cooldown") ||| input.Now - input.LastPlaceAt <= numberOf(cfg, "Place", "Cooldown") ||| precheck 경계
BuildPlacement ||| 설치 거리 경계 ||| distance > numberOf(cfg, "Place", "MaxDistance") ||| distance >= numberOf(cfg, "Place", "MaxDistance") ||| precheck 경계
BuildPlacement ||| 경사 경계 ||| (probe.NormalY :: number) < numberOf(cfg, "Place", "MinNormalY") ||| (probe.NormalY :: number) <= numberOf(cfg, "Place", "MinNormalY") ||| evaluate 순서·경계
BuildPlacement ||| 높이 차 경계 ||| if not (gap <= numberOf(cfg, "Place", "MaxHeightGap")) then ||| if not (gap < numberOf(cfg, "Place", "MaxHeightGap")) then ||| evaluate 순서·경계
BuildPlacement ||| 금지 반경 검사 삭제 ||| if probe.KeepOutHit == true then ||| if false then ||| evaluate 순서·경계
BuildPlacement ||| 방향 반올림이 내림 ||| math.floor(yaw / step + 0.5) ||| math.floor(yaw / step) ||| snapYaw
BuildPlacement ||| 맞닿음도 겹침 ||| >= radiusA + radiusB - EPSILON ||| >= radiusA + radiusB + EPSILON ||| 겹침
BuildPlacement ||| margin 무시 ||| local halfAx, halfAz = a.W / 2 + margin, a.D / 2 + margin ||| local halfAx, halfAz = a.W / 2, a.D / 2 ||| 겹침
BuildPlacement ||| 둘째 상자의 회전 무시 ||| local ta, tb = math.rad(a.Yaw), math.rad(b.Yaw) ||| local ta, tb = math.rad(a.Yaw), math.rad(a.Yaw) ||| 겹침
BuildPlacement ||| 기지 금지 반경 경계 ||| distanceToBox(base, box.X, box.Z) <= baseRadius ||| distanceToBox(base, box.X, box.Z) < baseRadius ||| 금지 반경
BuildPlacement ||| 트립와이어 끝점 방향 ||| return box.X - half * cosA, box.Z + half * sinA, box.X + half * cosA, box.Z - half * sinA ||| return box.X - half * cosA, box.Z - half * sinA, box.X + half * cosA, box.Z + half * sinA ||| 기하
BuildPlacement ||| 상자까지의 거리가 중심 거리 ||| local outX = math.max(math.abs(localX) - box.W / 2, 0) ||| local outX = math.abs(localX) ||| 기하
BuildPlacement ||| 철거 설치자 검사 삭제 ||| if input.OwnerKey ~= input.RequesterKey then ||| if false then ||| checkRemove
BuildPlacement ||| 철거 진영 검사 삭제 ||| #input.Id < 1 then\n\t\treturn code.Invalid\n\tend\n\tif input.Faction ~= BuildPlacement.FACTION then ||| #input.Id < 1 then\n\t\treturn code.Invalid\n\tend\n\tif false then ||| checkRemove
AlarmTrigger ||| 발판 부풀림(반경) 삭제 ||| device.W / 2 + cand.Radius, device.D / 2 + cand.Radius ||| device.W / 2, device.D / 2 ||| plateHit 접촉
AlarmTrigger ||| 발판이 도착점만 봄(swept 삭제) ||| local t = firstEntry(fromX, fromZ, toX - fromX, toZ - fromZ, ||| local t = firstEntry(toX, toZ, 0, 0, ||| plateHit 접촉
AlarmTrigger ||| 발판 높이를 도착 시점으로 판정 ||| return tMin ||| return 1 ||| plateHit 높이
AlarmTrigger ||| 높이 보간 삭제 ||| local y = cand.From.y + (cand.To.y - cand.From.y) * t ||| local y = cand.To.y ||| plateHit 높이
AlarmTrigger ||| 선 위에 서 있어도 다시 울림 ||| if not ((s0 < 0 and s1 >= 0) or (s0 > 0 and s1 <= 0)) then ||| if not ((s0 <= 0 and s1 >= 0) or (s0 >= 0 and s1 <= 0)) then ||| wireHit 가로지름
AlarmTrigger ||| 선 위에 도착하면 안 울림 ||| if not ((s0 < 0 and s1 >= 0) or (s0 > 0 and s1 <= 0)) then ||| if not ((s0 < 0 and s1 > 0) or (s0 > 0 and s1 < 0)) then ||| wireHit 가로지름
AlarmTrigger ||| 선 끝 연장(반경) 삭제 ||| along < -cand.Radius - EPSILON ||| along < -EPSILON ||| wireHit 범위·높이
AlarmTrigger ||| 가로지른 순간이 아니라 도착 높이 ||| local t = s0 / (s0 - s1) ||| local t = 1 ||| wireHit 범위·높이
AlarmTrigger ||| 쿨다운 경계 ||| input.Now - lastAt < input.Cooldown ||| input.Now - lastAt <= input.Cooldown ||| scan 쿨다운·Checked
AlarmTrigger ||| 설치자·클랜원도 발동시킴 ||| if cand == nil or input.Excluded(device.Id, key) then ||| if cand == nil then ||| scan 쿨다운·Checked
AlarmTrigger ||| 한 장치가 한 틱에 여러 번 발동 ||| \n\t\t\t\tbreak ||| \n\t\t\t\tlocal _ = 0 ||| scan 순서·한 번만·질의
AlarmTrigger ||| 후보 Key 사전순 삭제 ||| table.sort(keys) ||| local _ = keys ||| scan 순서·한 번만·질의
AlarmTrigger ||| 장치 Id 순서가 거꾸로 ||| return a.Id < b.Id ||| return a.Id > b.Id ||| scan 순서·한 번만·질의
AlarmTrigger ||| 질의 범위가 후보 반경을 빼먹음 ||| AlarmTrigger.deviceBounds(device, maxRadius) ||| AlarmTrigger.deviceBounds(device, 0.001) ||| scan 순서·한 번만·질의
AlarmTrigger ||| 순간이동 경계 ||| return math.sqrt(dx * dx + dz * dz) > maxStep ||| return math.sqrt(dx * dx + dz * dz) >= maxStep ||| 보조 규칙
AlarmTrigger ||| 알림 간격 경계 ||| return now - lastAt >= minInterval ||| return now - lastAt > minInterval ||| 보조 규칙
ModLedger ||| Already 검사 삭제 ||| if mods ~= nil and mods[modId] ~= nil then ||| if false then ||| add 순서·Already
ModLedger ||| list 가 registry 순서가 아님 ||| for _, modId in registry.List do ||| for _, modId in sortedKeys(mods) do ||| remove·list
ModRules ||| 군인도 개조 ||| if input.Faction ~= ModRules.FACTION then ||| if false then ||| check 순서
ModRules ||| 탑승자가 있는 차량도 개조 ||| (input.Seated == true or target.Occupied == true) ||| (input.Seated == true) ||| check 경계
ModRules ||| 내가 앉아 있어도 개조 ||| (input.Seated == true or target.Occupied == true) ||| (target.Occupied == true) ||| check 경계
ModRules ||| 거리 경계 ||| input.Distance > numberSetting(cfg, "Install", "Range") ||| input.Distance >= numberSetting(cfg, "Install", "Range") ||| check 경계
ModRules ||| 부품 없이 설치 ||| if input.Unlocked ~= true and not farmed and not free then ||| if false then ||| check 순서
ModRules ||| 해금이 있어도 파밍 부품을 소모 ||| if input.Unlocked ~= true and not free and farmed then ||| if not free and farmed then ||| Source
ModRules ||| FreeInstall 이 파밍을 소모 ||| if input.Unlocked ~= true and not free and farmed then ||| if input.Unlocked ~= true and farmed then ||| Source
ModRules ||| 군 차량 검사 삭제 ||| if target.VehicleFaction ~= setting(cfg, "Install", "TargetFaction") then ||| if false then ||| vehicleCheck
ModRules ||| 남의 소환 차량 허용 ||| and target.OwnerUserId ~= requesterUserId ||| and false ||| vehicleCheck
ModRules ||| 맵 기본 차량이 소유자 검사를 받음 ||| target.IsDefault ~= true ||| true ||| vehicleCheck
ModRules ||| 파괴된 차량도 대상 ||| if target == nil or target.Alive ~= true then ||| if target == nil then ||| vehicleCheck
ModRules ||| 무기 보유 검사 삭제 ||| if setting(cfg, "WeaponMount", "RequireOwned") == true and (type(owned) ~= "table" or owned[option] ~= true) then ||| if false then ||| resolveOption
ModRules ||| 허용 밖 무기 허용 ||| if type(resolved) ~= "string" then ||| if false then ||| resolveOption
ModRules ||| 가장 먼 차량을 고름 ||| or candidate.Distance < best.Distance ||| or candidate.Distance > best.Distance ||| pickTarget
ModRules ||| 개조 불가 차량도 대상 ||| and candidate.Eligible == true ||| and candidate.Eligible ~= nil ||| pickTarget
ModRules ||| 속도 배율에 체력 값 ||| result.SpeedScale = numberSetting(cfg, "Effects", "SpeedScale") ||| result.SpeedScale = numberSetting(cfg, "Effects", "HealthScale") ||| effects·attr
ModRules ||| 거치 무기가 안 실림 ||| result.MountedWeapon = mountedWeapon ||| result.MountedWeapon = nil ||| effects·attr
CamoSample ||| 허용 밖 재질이 대체 재질로 안 바뀜 ||| local material = if materials[hit.Material] ~= nil then hit.Material else cfg.FallbackMaterial ||| local material = hit.Material ||| sample
CamoSample ||| 지형/파트 색 출처 뒤바뀜 ||| if hit.IsTerrain == true then colorFrom(hit.TerrainColor) else colorFrom(hit.Color) ||| if hit.IsTerrain ~= true then colorFrom(hit.TerrainColor) else colorFrom(hit.Color) ||| sample
CamoSample ||| 반올림이 내림 ||| return math.floor(value + 0.5) ||| return math.floor(value) ||| 색 연산
CamoSample ||| 변화 경계 ||| CamoSample.distance(color, last.Color) >= epsilon ||| CamoSample.distance(color, last.Color) > epsilon ||| decide
CamoSample ||| 재질이 달라도 같은 값이면 안 씀 ||| last.Material ~= sample.Material or ||| false or ||| decide
CamoSample ||| 섞지 않고 즉시 바뀜 ||| CamoSample.blend(if last ~= nil then last.Color else nil, sample.Color, blendRatio) ||| CamoSample.blend(nil, sample.Color, blendRatio) ||| decide
CamoSample ||| 쓰지 않을 때 last 를 돌려주지 않음 ||| return false, last ||| return false, { Color = color, Material = sample.Material } ||| decide
CamoSample ||| 시계 되감김 처리 삭제 ||| if lastAt == nil or now < lastAt then ||| if lastAt == nil then ||| due
CamoSample ||| 샘플 간격 경계 ||| if elapsed < numberOf(cfg, "SampleInterval") then ||| if elapsed <= numberOf(cfg, "SampleInterval") then ||| due
CamoSample ||| 이동 거리 경계 ||| >= numberOf(cfg, "MinMoveDistance") ||| > numberOf(cfg, "MinMoveDistance") ||| due
CamoSample ||| 틱당 상한이 하나 더 ||| math.floor(numberOf(cfg, "MaxPerTick")) ||| math.floor(numberOf(cfg, "MaxPerTick")) + 1 ||| pickDue
CamoSample ||| 제외 이름이 안 걸러짐 ||| return type(skipNames) ~= "table" or skipNames[partName] ~= true ||| return true ||| paintable
BuildUiState ||| 북쪽 방향이 뒤집힘 ||| math.atan2(dx, -dz) ||| math.atan2(dx, dz) ||| bearing
BuildUiState ||| 방위 구간이 가운데가 아님 ||| math.floor((angle + 22.5) / 45) % 8 ||| math.floor(angle / 45) % 8 ||| bearing
BuildUiState ||| 토스트 만료 경계 ||| if age >= 0 and age < toastSeconds then ||| if age >= 0 and age <= toastSeconds then ||| toast
BuildUiState ||| 토스트가 투명해지지 않음 ||| remaining / fadeSeconds ||| 1 ||| toast
BuildUiState ||| 열기 버튼 간격 삭제 ||| garageRect.h + numberOf(ui, "OpenButtonGap", "ui") ||| garageRect.h ||| 열기 버튼·막대·창
BuildUiState ||| 막대가 딱 맞을 때도 줄임 ||| if count * buttonW + gaps > screen.w then ||| if count * buttonW + gaps >= screen.w then ||| 열기 버튼·막대·창
BuildUiState ||| 막대 아래 여백 삭제 ||| local y = screen.h - numberOf(ui, "ModeBarBottomMargin", "ui") - buttonH ||| local y = screen.h - buttonH ||| 열기 버튼·막대·창
BuildUiState ||| 창 최대 높이 무시 ||| math.min(content, screen.h * numberOf(ui, "PanelMaxHeightScale", "ui")) ||| content ||| 열기 버튼·막대·창
BuildUiState ||| 가득 참 경계 ||| if input.Count >= input.Limit then ||| if input.Count > input.Limit then ||| ghost
BuildUiState ||| 고스트 거리 경계 ||| math.sqrt(dx * dx + dz * dz) > maxDistance ||| math.sqrt(dx * dx + dz * dz) >= maxDistance ||| ghost
BuildUiState ||| 고스트 경사 경계 ||| (ground.NormalY :: number) < minNormalY ||| (ground.NormalY :: number) <= minNormalY ||| ghost
BuildUiState ||| 고스트 물 검사 삭제 ||| elseif ground.IsWater == true then ||| elseif false then ||| ghost
BuildUiState ||| 철거 색 조건 뒤집힘 ||| elseif input.Demolish then ||| elseif not input.Demolish then ||| ghost
BuildUiState ||| 고스트가 거리 제한을 안 받음 ||| if distance > maxDistance then ||| if false then ||| ghostPoint·rotateYaw
BuildUiState ||| 터치도 조준점을 씀 ||| if not isTouch and aimPoint ~= nil ||| if aimPoint ~= nil ||| ghostPoint·rotateYaw
BuildUiState ||| 회전 정규화 삭제 ||| return normalizeYaw(yaw + ||| return (yaw + ||| ghostPoint·rotateYaw
BuildUiState ||| 가득 찬 종류도 선택 가능 ||| CanSelect = snapshot == nil or count < limit, ||| CanSelect = snapshot == nil or count <= limit, ||| menu·parse
BuildUiState ||| 대기 단계에도 메뉴 표시 ||| and input.Phase == input.AlivePhase ||| and true ||| menu·parse
BuildUiState ||| 철거 모드에서도 선택 표시 ||| Selected = input.Selected == kind and not input.Demolish, ||| Selected = input.Selected == kind, ||| menu·parse
BuildUiState ||| 철거 안내가 사라짐 ||| local hint: string\n\tif input.Demolish then ||| local hint: string\n\tif false then ||| menu·parse
BuildUiState ||| PC 안내 키 순서 ||| local HINT_KEY_ORDER = { "Place", "Rotate", "Demolish", "Open" } ||| local HINT_KEY_ORDER = { "Open", "Place", "Rotate", "Demolish" } ||| menu·parse
BuildUiState ||| 낡은 스냅샷 수락 ||| return lastSeq == nil or seq > lastSeq ||| return lastSeq == nil or seq >= lastSeq ||| menu·parse
ModUiState ||| 설치됨이 우선하지 않음 ||| if snapshot ~= nil and snapshot.Installed[modId] == true then ||| if false then ||| tab 상태
ModUiState ||| 쿨다운 경계 ||| elseif cooldownRemaining > 0 then ||| elseif cooldownRemaining >= 0 then ||| tab 상태
ModUiState ||| 파밍 부품만 있으면 부품 없음 ||| elseif not unlocked and not (farmed > 0) then ||| elseif not unlocked then ||| tab 상태
ModUiState ||| 해금 우선 출처 ||| if unlocked then ||| if false then ||| tab 상태
ModUiState ||| 무기 보유 확인 삭제 ||| and snapshot.OwnedWeapons[selected] == true ||| and true ||| tab 상태
ModUiState ||| 쿨다운 중 무기 줄 숨김 ||| (status == ModUiState.RowStatus.Ready or status == ModUiState.RowStatus.Cooldown) ||| (status == ModUiState.RowStatus.Ready) ||| tab 상태
ModUiState ||| 대상이 Instance 인지 안 봄 ||| not isInstance(target) or ||| <empty> ||| tab 결과·파싱
ModUiState ||| 무기 구역 간격 삭제 ||| local items = if options >= 1 then 7 else 6 ||| local items = if options >= 1 then 6 else 6 ||| panel·tab 배치
ModUiState ||| 무기 구역 제목 높이 삭제 ||| optionBlock = numberOf(garageUi, "HeaderHeight", "garageUi") ||| optionBlock = 0 ||| panel·tab 배치
ModUiState ||| 탭이 좁을 때 안 줄임 ||| if 2 * buttonW + padding > inner then ||| if false then ||| panel·tab 배치
ModUiState ||| 탭 세로 가운데 삭제 ||| local y = rowTop + (numberOf(ui, "TabHeight", "ui") - buttonH) / 2 ||| local y = rowTop ||| panel·tab 배치
VehicleWeapon ||| 거치 무기가 정적 무기보다 우선 ||| if #fixed > 0 then ||| if false then ||| 거치 무기
]==]

	local checksByFile = {
		BuildLedger = ledgerChecks,
		BuildPlacement = placementChecks,
		AlarmTrigger = alarmChecks,
		ModLedger = modLedgerChecks,
		ModRules = modRulesChecks,
		CamoSample = camoChecks,
		BuildUiState = buildUiChecks,
		ModUiState = modUiChecks,
		VehicleWeapon = vehicleWeaponChecks,
	}

	local function unescape(text)
		return (string.gsub(string.gsub(text, "\\n", "\n"), "\\t", "\t"))
	end
	-- 변이 줄 → { 모듈, 설명, 바꿀 문자열, 대체, 검사 이름 }
	local function parseMutations(text)
		local list = {}
		for line in string.gmatch(text, "[^\n]+") do
			local fields = string.split(line, " ||| ")
			assert(#fields == 5, "변이 줄은 5 칸이어야 한다: " .. line)
			for index = 3, 4 do
				fields[index] = if fields[index] == "<empty>" then "" else unescape(fields[index])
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
