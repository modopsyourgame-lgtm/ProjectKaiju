--!nonstrict
-- 4단계 combat-logic 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   WeaponRules   : 발사 간격 검사 삭제 / 장착 대기 검사 삭제 / 전량 재장전 계산 / 장착 때 재장전 취소 삭제
--   Ballistics    : 감쇠 무시 / 부위 배율 무시 / 감쇠 끝 이후 고정 삭제 / 펠릿 난수 u1·u2 순서 / 원뿔 √u1
--   DamageRules   : 킬 크레딧 창 무시 / 같은 클랜·괴수↔괴수 통과 판정 삭제 / 자해 규칙 삭제 / 의미 없는 피해 무시 삭제 / 유효 데미지 음수 / 회복 지연
--   Loadout       : Farmed 제거 삭제 / 슬롯 상한 무시(지급·스폰) / 장착 보정 삭제 / 출처 검증 삭제 / Default 우선·진영 필터 삭제
--   CombatUiState : 미확인 발사 반영 삭제 / 맞닿기도 겹침 / 마커 수명 무시
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다
-- (오류로 죽는 것도 실패로 센다). 검사 이름이 곧 "어느 규칙에서 잡혔는지"다.
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local WeaponRules = t.load("shared/Logic/WeaponRules")
	local Ballistics = t.load("shared/Logic/Ballistics")
	local DamageRules = t.load("shared/Logic/DamageRules")
	local Loadout = t.load("shared/Logic/Loadout")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local Combat = t.load("shared/Config/Combat")
	local Weapons = t.load("shared/Config/Weapons")
	local Registry = t.load("shared/Data/Weapons")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local LOGIC = "src/shared/Logic/"

	-- 값이 딱 떨어지는 시험용 무기(간격 0.25 초 · 감쇠 40~140 → 0.5)
	local gun = {
		FireMode = "Auto",
		Damage = 20,
		Pellets = 1,
		RoundsPerMinute = 240,
		MagazineSize = 4,
		ReserveAmmo = 6,
		ReloadTime = 2,
		EquipTime = 0.5,
		Range = 300,
		Spread = 1,
		MovingSpreadAdd = 1,
		SpreadPerShot = 0.5,
		SpreadRecoverPerSecond = 1,
		MaxSpread = 4,
		FalloffStart = 40,
		FalloffEnd = 140,
		MinDamageRatio = 0.5,
		MuzzleOffset = { 0, 0, 0 },
		RecoilPitch = 1,
		RecoilRecoverPerSecond = 1,
	}

	local function with(slot, changes)
		local copy = table.clone(slot)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	local function ids(state)
		local list = {}
		for _, entry in state.Entries do
			table.insert(list, entry.WeaponId)
		end
		return list
	end

	local function makeSlot(id)
		return { Made = id }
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

	local function same(a, b)
		if #a ~= #b then
			return false
		end
		for index, value in a do
			if b[index] ~= value then
				return false
			end
		end
		return true
	end

	----------------------------------------------------------------------
	-- 검사 모음 (이름 → 함수(모듈) → 규칙이 지켜지면 true)
	----------------------------------------------------------------------
	local weaponChecks = {
		{
			"간격이 모자라면 TooSoon",
			function(M)
				local slot = with(M.newSlot(gun, "G", 0), { LastFireAt = 10 })
				local tooSoon = M.tryFire(gun, slot, 10.1, 0)
				local later = M.tryFire(gun, slot, 10.25, 0)
				return tooSoon == "TooSoon" and later == "Ok"
			end,
		},
		{
			"장착 직후에는 EquipTime 동안 NotReady",
			function(M)
				local slot = M.onEquip(gun, M.newSlot(gun, "G", 0), 10)
				return M.tryFire(gun, slot, 10.4, 0) == "NotReady" and M.tryFire(gun, slot, 10.5, 0) == "Ok"
			end,
		},
		{
			"재장전은 예비 탄이 모자라면 있는 만큼만 채운다",
			function(M)
				local _, slot = M.startReload(gun, with(M.newSlot(gun, "G", 0), { Mag = 1, Reserve = 2 }), 0)
				local done = M.update(gun, slot, 5)
				return done.Mag == 3 and done.Reserve == 0
			end,
		},
		{
			"무기를 바꾸면 재장전이 취소된다(탄이 옮겨지지 않는다)",
			function(M)
				local _, slot = M.startReload(gun, with(M.newSlot(gun, "G", 0), { Mag = 1 }), 0)
				local swapped = M.onEquip(gun, slot, 1)
				return swapped.ReloadEndsAt == nil and M.update(gun, swapped, 99).Mag == 1
			end,
		},
	}

	local ballisticChecks = {
		{
			"거리 감쇠는 시작~끝 사이에서 선형으로 줄어든다",
			function(M)
				return math.abs(M.pelletDamage(gun, Combat, 90, "UpperTorso") - 15) < 1e-9
			end,
		},
		{
			"감쇠 끝 거리 이후는 MinDamageRatio 로 고정",
			function(M)
				return math.abs(M.pelletDamage(gun, Combat, 5000, "UpperTorso") - 10) < 1e-9
			end,
		},
		{
			"머리는 몸통의 배율(2 배)이고 팔다리는 0.75 배",
			function(M)
				local head = M.pelletDamage(gun, Combat, 0, "Head")
				local torso = M.pelletDamage(gun, Combat, 0, "UpperTorso")
				local limb = M.pelletDamage(gun, Combat, 0, "LeftHand")
				return math.abs(head - 40) < 1e-9 and math.abs(torso - 20) < 1e-9 and math.abs(limb - 15) < 1e-9
			end,
		},
		{
			"펠릿 난수는 u1 → u2 순서로 부른다",
			function(M)
				local sequence = { 1, 0 }
				local calls = 0
				local dirs = M.pelletDirections({ x = 0, y = 0, z = -1 }, 10, 1, function()
					calls += 1
					return sequence[calls]
				end)
				-- u1 = 1 (가장자리), u2 = 0 (오른쪽) → +x 쪽으로 10° 기울어야 한다
				return math.abs(dirs[1].x - math.sin(math.rad(10))) < 1e-9
			end,
		},
		{
			"원뿔 표본의 각도는 퍼짐 × √u1",
			function(M)
				local sample = M.sampleCone({ x = 0, y = 0, z = -1 }, 8, 0.25, 0)
				return math.abs(math.deg(math.asin(sample.x)) - 4) < 1e-9
			end,
		},
	}

	local damageChecks = {
		{
			"킬 크레딧 창을 넘으면 귀속하지 않는다",
			function(M)
				local book = M.newCreditBook()
				M.creditRecord(Combat, book, "V", 7, 10, 100, "Bullet")
				local inside = M.creditResolve(Combat, book, "V", 100 + Combat.KillCreditWindow)
				local outside = M.creditResolve(Combat, book, "V", 100 + Combat.KillCreditWindow + 1)
				return inside == 7 and outside == nil
			end,
		},
		{
			"의미 없는 피해(MeaningfulDamageMin 미만)는 크레딧을 갱신하지 않는다",
			function(M)
				local book = M.newCreditBook()
				M.creditRecord(Combat, book, "V", 7, 10, 100, "Bullet")
				local recorded = M.creditRecord(Combat, book, "V", 8, Combat.MeaningfulDamageMin / 2, 101, "Bullet")
				return recorded == false and M.creditResolve(Combat, book, "V", 102) == 7
			end,
		},
		{
			"피아 판정이 막으면(같은 클랜·괴수↔괴수) NotAllowed",
			function(M)
				local ok, code = M.decide(Combat, {
					Kind = "Bullet",
					AttackerIsPlayer = true,
					AttackerFaction = "Monster",
					VictimIsPlayer = true,
					VictimIsDummy = false,
					VictimAlive = true,
					IsSelf = false,
					RelationAllows = false,
				})
				return ok == false and code == "NotAllowed"
			end,
		},
		{
			"자해는 종류별로(총알은 SelfBlocked, 폭발은 허용)",
			function(M)
				local function decide(kind)
					return M.decide(Combat, {
						Kind = kind,
						AttackerIsPlayer = true,
						AttackerFaction = "Military",
						VictimIsPlayer = true,
						VictimIsDummy = false,
						VictimAlive = true,
						IsSelf = true,
						RelationAllows = true,
					})
				end
				local bulletOk, bulletCode = decide("Bullet")
				local blastOk = decide("Explosion")
				return bulletOk == false and bulletCode == "SelfBlocked" and blastOk == true
			end,
		},
		{
			"유효 데미지는 음수가 되지 않는다(회복은 0)",
			function(M)
				return M.effective(50, 70) == 0 and M.effective(100, 60) == 40
			end,
		},
		{
			"회복은 지연이 끝난 시점부터만 센다(걸음을 건너뛰어도 앞당기지 않는다)",
			function(M)
				local cfg = table.clone(Combat)
				cfg.RegenDelay = 6
				cfg.RegenPerSecond = 4
				local state = M.regenNoteHit(M.newRegenState(100, 9), 10)
				local _, early = M.regenStep(cfg, state, 60, 100, 15)
				local _, later = M.regenStep(cfg, state, 60, 100, 18)
				return early == 0 and later == 8
			end,
		},
	}

	local loadoutChecks = {
		{
			"파밍한 것은 잃으면 사라지고 해금한 것은 남는다(removeBySource)",
			function(M)
				local state = M.rebuild(Combat, Registry, "Civilian", unlocked("Wpn_Pistol_T1"), makeSlot)
				M.give(Combat, Registry, state, "Wpn_Rifle_T1", "Farmed", makeSlot)
				local removed = M.removeBySource(state, "Farmed")
				return removed == 1 and same(ids(state), { "Wpn_Pistol_T1" })
			end,
		},
		{
			"슬롯 상한을 넘으면 지급은 Full",
			function(M)
				local cfg = table.clone(Combat)
				cfg.MaxSlots = 1
				local state = M.newState()
				local first = M.give(cfg, Registry, state, "Wpn_Pistol_T1", "Farmed", makeSlot)
				local second = M.give(cfg, Registry, state, "Wpn_Smg_T1", "Farmed", makeSlot)
				return first == "Ok" and second == "Full" and #state.Entries == 1
			end,
		},
		{
			"스폰 때도 슬롯 상한을 넘는 뒤쪽은 버린다",
			function(M)
				local cfg = table.clone(Combat)
				cfg.MaxSlots = 2
				local all = unlocked("Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1")
				local state = M.rebuild(cfg, Registry, "Civilian", all, makeSlot)
				return same(ids(state), { "Wpn_Pistol_T1", "Wpn_Smg_T1" })
			end,
		},
		{
			"앞 순서 무기를 받아도 장착 인덱스는 같은 무기를 가리킨다",
			function(M)
				local state = M.newState()
				M.give(Combat, Registry, state, "Wpn_Shotgun_T1", "Farmed", makeSlot)
				M.give(Combat, Registry, state, "Wpn_Pistol_T1", "Farmed", makeSlot)
				local equipped = M.equipped(state)
				return equipped ~= nil and equipped.WeaponId == "Wpn_Shotgun_T1" and state.Equipped == 2
			end,
		},
		{
			"출처가 Names.WeaponSource 가 아니면 BadSource",
			function(M)
				local state = M.newState()
				return M.give(Combat, Registry, state, "Wpn_Pistol_T1", "Stolen", makeSlot) == "BadSource"
					and #state.Entries == 0
			end,
		},
		{
			"같은 무기가 Default 와 해금 둘 다면 하나만(Default 가 이긴다)",
			function(M)
				local cfg = table.clone(Combat)
				cfg.Loadout = { Defaults = { Civilian = { "Wpn_Pistol_T1" } }, AutoEquipOnSpawn = true }
				local state = M.rebuild(cfg, Registry, "Civilian", unlocked("Wpn_Pistol_T1"), makeSlot)
				return same(ids(state), { "Wpn_Pistol_T1" }) and state.Entries[1].Source == "Default"
			end,
		},
		{
			"군대는 해금한 민간 상품 무기를 받지 않는다(진영 필터)",
			function(M)
				local state = M.rebuild(Combat, Registry, "Military", unlocked("Wpn_Pistol_T1", "Wpn_Smg_T1"), makeSlot)
				return same(ids(state), { "Wpn_Rifle_T1" })
			end,
		},
	}

	local uiCtx = { Ui = Ui.Combat, Combat = Combat, Weapons = Weapons, Registry = Registry, Strings = Strings }
	local uiChecks = {
		{
			"서버가 아직 확인하지 않은 발사는 표시 탄창에서 뺀다",
			function(M)
				return M.displayMag(30, 5) == 25 and M.displayMag(3, 10) == 0
			end,
		},
		{
			"맞닿기만 한 사각형은 겹치지 않는다",
			function(M)
				local a = { x = 0, y = 0, w = 10, h = 10 }
				return M.overlaps(a, { x = 10, y = 0, w = 10, h = 10 }) == false
					and M.overlaps(a, { x = 9, y = 0, w = 10, h = 10 }) == true
			end,
		},
		{
			"히트 마커는 종류별 시간이 지나면 사라진다",
			function(M)
				local function marker(now)
					local vm = M.compute(uiCtx, {
						Snapshot = { Seq = 1, LastFireSeq = 0, Equipped = nil, Slots = {} },
						PendingShots = 0,
						Alive = true,
						Now = now,
						Hit = { At = 0, Kind = "Hit" },
						Mobile = false,
						Spread = 0,
					})
					return vm.MarkerVisible
				end
				return marker(0) == true and marker(Combat.Client.HitMarkerLifetime) == false
			end,
		},
	}

	-- 원본이 통과하는 검사 이름 목록(실패 이름 목록을 돌려준다. 오류도 실패)
	local function failedNames(checks, module)
		local failed = {}
		for _, check in checks do
			local ok, result = pcall(check[2], module)
			if not ok or result ~= true then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	t.describe("원본 모듈은 모든 검사를 통과한다", function()
		for _, group in
			{
				{ "WeaponRules", weaponChecks, WeaponRules },
				{ "Ballistics", ballisticChecks, Ballistics },
				{ "DamageRules", damageChecks, DamageRules },
				{ "Loadout", loadoutChecks, Loadout },
				{ "CombatUiState", uiChecks, CombatUiState },
			}
		do
			t.test(group[1], function()
				expect(failedNames(group[2], group[3])).toEqual({})
			end)
		end
	end)

	-- { 설명, 파일, 바꿀 문자열(소스에 정확히 한 번), 바뀐 문자열, 검사 모음, 잡아야 할 검사 이름 }
	local mutants = {
		{
			"발사 간격 검사 삭제",
			"WeaponRules.luau",
			"if now - current.LastFireAt < WeaponRules.interval(cfg) * (1 - tol) then",
			"if false then",
			weaponChecks,
			"간격이 모자라면 TooSoon",
		},
		{
			"장착 대기 검사 삭제",
			"WeaponRules.luau",
			"if now < current.ReadyAt then",
			"if false then",
			weaponChecks,
			"장착 직후에는 EquipTime 동안 NotReady",
		},
		{
			"재장전이 예비 탄을 무시하고 가득 채움",
			"WeaponRules.luau",
			"local take = math.max(0, math.min(cfg.MagazineSize - slot.Mag, slot.Reserve))",
			"local take = cfg.MagazineSize - slot.Mag",
			weaponChecks,
			"재장전은 예비 탄이 모자라면 있는 만큼만 채운다",
		},
		{
			"장착해도 재장전이 취소되지 않음",
			"WeaponRules.luau",
			"local equipped = table.clone(WeaponRules.cancelReload(slot))",
			"local equipped = table.clone(slot)",
			weaponChecks,
			"무기를 바꾸면 재장전이 취소된다(탄이 옮겨지지 않는다)",
		},
		{
			"거리 감쇠 무시",
			"Ballistics.luau",
			"Ballistics.falloff(cfg, distance) * Ballistics.partMultiplier(combat, partName)",
			"1 * Ballistics.partMultiplier(combat, partName)",
			ballisticChecks,
			"거리 감쇠는 시작~끝 사이에서 선형으로 줄어든다",
		},
		{
			"감쇠 끝 거리 이후 고정 삭제",
			"Ballistics.luau",
			"if distance >= cfg.FalloffEnd then",
			"if false then",
			ballisticChecks,
			"감쇠 끝 거리 이후는 MinDamageRatio 로 고정",
		},
		{
			"부위 배율 무시",
			"Ballistics.luau",
			"Ballistics.falloff(cfg, distance) * Ballistics.partMultiplier(combat, partName)",
			"Ballistics.falloff(cfg, distance) * 1",
			ballisticChecks,
			"머리는 몸통의 배율(2 배)이고 팔다리는 0.75 배",
		},
		{
			"펠릿 난수 u1·u2 순서 뒤바꿈",
			"Ballistics.luau",
			"local u1 = rand()\n\t\tlocal u2 = rand()",
			"local u2 = rand()\n\t\tlocal u1 = rand()",
			ballisticChecks,
			"펠릿 난수는 u1 → u2 순서로 부른다",
		},
		{
			"원뿔 표본이 √u1 대신 u1",
			"Ballistics.luau",
			"math.sqrt(math.clamp(u1, 0, 1))",
			"math.clamp(u1, 0, 1)",
			ballisticChecks,
			"원뿔 표본의 각도는 퍼짐 × √u1",
		},
		{
			"킬 크레딧 창 무시",
			"DamageRules.luau",
			"if now - entry.At <= cfg.KillCreditWindow then",
			"if true then",
			damageChecks,
			"킬 크레딧 창을 넘으면 귀속하지 않는다",
		},
		{
			"의미 없는 피해도 크레딧 갱신",
			"DamageRules.luau",
			"if effective < cfg.MeaningfulDamageMin then",
			"if false then",
			damageChecks,
			"의미 없는 피해(MeaningfulDamageMin 미만)는 크레딧을 갱신하지 않는다",
		},
		{
			"같은 클랜·괴수↔괴수 통과 판정 삭제",
			"DamageRules.luau",
			"if ctx.RelationAllows then",
			"if true then",
			damageChecks,
			"피아 판정이 막으면(같은 클랜·괴수↔괴수) NotAllowed",
		},
		{
			"자해 규칙 삭제",
			"DamageRules.luau",
			"if ctx.IsSelf then",
			"if false then",
			damageChecks,
			"자해는 종류별로(총알은 SelfBlocked, 폭발은 허용)",
		},
		{
			"유효 데미지가 음수(회복)를 허용",
			"DamageRules.luau",
			"return math.max(0, healthBefore - healthAfter)",
			"return healthBefore - healthAfter",
			damageChecks,
			"유효 데미지는 음수가 되지 않는다(회복은 0)",
		},
		{
			"회복이 지연 끝이 아니라 피격 시각부터 셈",
			"DamageRules.luau",
			"local from = math.max(state.LastTickAt, lastHitAt + cfg.RegenDelay)",
			"local from = math.max(state.LastTickAt, lastHitAt)",
			damageChecks,
			"회복은 지연이 끝난 시점부터만 센다(걸음을 건너뛰어도 앞당기지 않는다)",
		},
		{
			"Farmed 제거 삭제",
			"Loadout.luau",
			"if entry.Source ~= source then",
			"if true then",
			loadoutChecks,
			"파밍한 것은 잃으면 사라지고 해금한 것은 남는다(removeBySource)",
		},
		{
			"슬롯 상한 무시(지급)",
			"Loadout.luau",
			"if #state.Entries >= cfg.MaxSlots then",
			"if false then",
			loadoutChecks,
			"슬롯 상한을 넘으면 지급은 Full",
		},
		{
			"슬롯 상한 무시(스폰 재구성)",
			"Loadout.luau",
			"if index > cfg.MaxSlots then",
			"if false then",
			loadoutChecks,
			"스폰 때도 슬롯 상한을 넘는 뒤쪽은 버린다",
		},
		{
			"지급 때 장착 보정 삭제",
			"Loadout.luau",
			"elseif equipped >= insertAt then",
			"elseif false then",
			loadoutChecks,
			"앞 순서 무기를 받아도 장착 인덱스는 같은 무기를 가리킨다",
		},
		{
			"출처 검증 삭제",
			"Loadout.luau",
			"if not isSource(source) then",
			"if false then",
			loadoutChecks,
			"출처가 Names.WeaponSource 가 아니면 BadSource",
		},
		{
			"Default 우선(중복 제거) 삭제",
			"Loadout.luau",
			"if info ~= nil and sources[weaponId] == nil and info.Faction == faction then",
			"if info ~= nil and info.Faction == faction then",
			loadoutChecks,
			"같은 무기가 Default 와 해금 둘 다면 하나만(Default 가 이긴다)",
		},
		{
			"해금 무기의 진영 필터 삭제",
			"Loadout.luau",
			" and info.Faction == faction then",
			" then",
			loadoutChecks,
			"군대는 해금한 민간 상품 무기를 받지 않는다(진영 필터)",
		},
		{
			"미확인 발사 반영 삭제",
			"CombatUiState.luau",
			"return math.max(0, nonNegative(serverMag) - nonNegative(pendingShots))",
			"return nonNegative(serverMag)",
			uiChecks,
			"서버가 아직 확인하지 않은 발사는 표시 탄창에서 뺀다",
		},
		{
			"맞닿기만 해도 겹친 것으로 침",
			"CombatUiState.luau",
			"return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h",
			"return a.x <= b.x + b.w and b.x <= a.x + a.w and a.y <= b.y + b.h and b.y <= a.y + a.h",
			uiChecks,
			"맞닿기만 한 사각형은 겹치지 않는다",
		},
		{
			"히트 마커 수명 무시",
			"CombatUiState.luau",
			"if elapsed < lifetime then",
			"if true then",
			uiChecks,
			"히트 마커는 종류별 시간이 지나면 사라진다",
		},
	}

	t.describe("변이 시험: 핵심 줄을 망가뜨리면 해당 검사가 실패한다", function()
		for _, mutant in mutants do
			local label, file, find, replace, checks, caughtBy =
				mutant[1], mutant[2], mutant[3], mutant[4], mutant[5], mutant[6]
			t.test(string.format("%s → '%s' 에서 잡힌다", label, caughtBy), function()
				local module = Mutate.load(LOGIC .. file, find, replace)
				expect(table.find(failedNames(checks, module), caughtBy) ~= nil).toBe(true)
			end)
		end
	end)
end
