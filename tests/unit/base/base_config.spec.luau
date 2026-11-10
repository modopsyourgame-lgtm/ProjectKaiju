--!nonstrict
-- 8단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 기지 HP·반파·재건·방공의 Config·Assets·Names·Strings·Ui·Debug·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-8.md §3·§4·§5·§9, 결정 D-202~D-215.
-- 사양 문장: "기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다" · "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다" · "소총은 파괴하지 못한다".
return function(t)
	local Names = t.load("shared/Names")
	local Base = t.load("shared/Config/Base")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local Projectile = t.load("shared/Config/Projectile")
	local MapCfg = t.load("shared/Config/Map")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Debug = t.load("shared/Config/Debug")
	local AssetsAntiAir = t.load("shared/Assets/AntiAir")
	local AssetsMap = t.load("shared/Assets/Map")
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local BaseLedger = t.load("shared/Logic/BaseLedger")
	local BaseStatus = t.load("shared/Logic/BaseStatus")
	local StructureMelee = t.load("shared/Logic/StructureMelee")
	local AntiAir = t.load("shared/Logic/AntiAir")
	local BaseUiState = t.load("shared/Logic/BaseUiState")
	local ProjectileLogic = t.load("shared/Logic/Projectile")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	local function placeholders(text)
		local _, count = string.gsub(text, "%%[sd]", "")
		return count
	end

	t.describe("8단계 스캐폴딩 정합: Config.Base · Names", function()
		t.test(
			"반파 비율·재건 시간은 사양 값(50%, 30분)이고 소총(Bullet)은 구조물에 피해를 주지 못한다",
			function()
				t.expect(Base.HalfDestroyedRatio).toBe(0.5)
				t.expect(Base.RebuildSeconds).toBe(1800)
				t.expect(Base.DamageKinds.Bullet).toBe(false)
				t.expect(Base.DamageKinds.Melee).toBe(true)
				t.expect(Names.DamageKind.Bullet).toBe("Bullet")
			end
		)

		t.test("DamageKinds 의 키는 Names.DamageKind 전부와 같다", function()
			for key in Names.DamageKind do
				t.expect({ key, type(Base.DamageKinds[key]) }).toEqual({ key, "boolean" })
			end
			for key in Base.DamageKinds do
				t.expect({ key, Names.DamageKind[key] ~= nil }).toEqual({ key, true })
			end
		end)

		t.test("수치 키는 유한한 양수고 Notify·Debug 기본값이 라이브 값이다", function()
			t.expect(isPositive(Base.CheckInterval)).toBe(true)
			for _, key in { "DamageMultiplier", "MaxStructuresPerAttack" } do
				t.expect(isPositive(Base.Melee[key])).toBe(true)
			end
			t.expect(type(Base.Melee.RangePadding)).toBe("number")
			t.expect(Base.Publish.RatioStep > 0 and Base.Publish.RatioStep <= 1).toBe(true)
			t.expect(isPositive(Base.Publish.MinInterval)).toBe(true)
			for _, key in { "ToastSeconds", "MaxVisible", "WaitForChildTimeout", "MaxIdLength" } do
				t.expect(isPositive(Base.Client[key])).toBe(true)
			end
			t.expect(Base.Notify.Factions.Military).toBe(true)
			for faction in Base.Notify.Factions do
				t.expect({ faction, Names.Faction[faction] ~= nil }).toEqual({ faction, true })
			end
			t.expect(Debug.Base.StructureDamageMultiplier).toBe(1)
			t.expect(Debug.Base.RebuildTimeScale).toBe(1)
			t.expect(Debug.Base.VerboseLog).toBe(false)
			t.expect(Debug.AntiAir.VerboseLog).toBe(false)
			t.expect(Debug.AntiAir.Disabled).toBe(false)
		end)

		t.test(
			"Names: 새 Attribute·태그·리모트·폴더·상태 이름이 계약과 같고 상태 문자열이 순수 모듈과 같다",
			function()
				t.expect(Names.Attr.StructureHpRatio).toBe("StructureHpRatio")
				t.expect(Names.Attr.BaseState).toBe("BaseState")
				t.expect(Names.Attr.BaseHpRatio).toBe("BaseHpRatio")
				t.expect(Names.Attr.BaseRebuildAt).toBe("BaseRebuildAt")
				t.expect(Names.Tag.AntiAirTurret).toBe("AntiAirTurret")
				t.expect(Names.Remote.BaseStatusChanged).toBe("Base.StatusChanged")
				t.expect(Names.Folder.AntiAir).toBe("AntiAirTurrets")
				t.expect(Names.BaseState).toEqual(BaseStatus.State)
				t.expect(Names.BaseEvent).toEqual(BaseStatus.Event)
				-- 서버→클라이언트 이벤트에는 호출 제한이 없다(클라이언트→서버 요청 리모트가 없다)
				t.expect(Net.RateLimitOverrides[Names.Remote.BaseStatusChanged]).toBeNil()
			end
		)

		t.test(
			"모든 기지 종류는 방공 자리가 있고 구조물 HP 는 양수이며 한 구조물만으로 반파가 되지 않는다",
			function()
				for kindName, kind in MapCfg.BaseKinds do
					t.expect({ kindName, #kind.AntiAirSlots >= 1 }).toEqual({ kindName, true })
					local total = 0
					local largest = 0
					for _, s in kind.Structures do
						t.expect(isPositive(s.Hp)).toBe(true)
						total += s.Hp
						largest = math.max(largest, s.Hp)
					end
					if kind.Pier ~= nil then
						total += kind.Pier.Hp
						largest = math.max(largest, kind.Pier.Hp)
					end
					t.expect({ kindName, largest / total < Base.HalfDestroyedRatio }).toEqual({ kindName, true })
				end
			end
		)
	end)

	t.describe("8단계 스캐폴딩 정합: Config.AntiAir · Assets", function()
		t.test(
			"포탄은 Config.Projectile.Limits 안이고 포탑 한 대·전체 상한이 투사체 상한 아래다",
			function()
				local w = AntiAirCfg.Weapon
				local limits = Projectile.Limits
				t.expect(w.Speed <= limits.MaxSpeed and isPositive(w.Speed)).toBe(true)
				t.expect(w.Gravity >= 0 and w.Gravity <= limits.MaxGravity).toBe(true)
				t.expect(isPositive(w.Lifetime) and w.Lifetime <= limits.MaxLifetime).toBe(true)
				t.expect(isPositive(w.MaxRange) and w.MaxRange <= limits.MaxRange).toBe(true)
				t.expect(w.Explosion.Radius > 0 and w.Explosion.Radius <= limits.MaxExplosionRadius).toBe(true)
				t.expect(w.Explosion.FullRadius >= 0 and w.Explosion.FullRadius <= w.Explosion.Radius).toBe(true)
				t.expect(w.Explosion.EdgeRatio >= 0 and w.Explosion.EdgeRatio <= 1).toBe(true)
				t.expect(w.Explosion.Damage > 0 and w.Explosion.Damage <= limits.MaxExplosionDamage).toBe(true)
				t.expect(w.MaxLivePerTurret <= limits.MaxPerOwner and isPositive(w.MaxLivePerTurret)).toBe(true)
				t.expect(w.MaxLiveTotal < limits.MaxTotal and w.MaxLiveTotal >= w.MaxLivePerTurret).toBe(true)
				t.expect(#w.Id >= 1 and #w.Id <= 64).toBe(true)
				t.expect(w.Kind == Names.DamageKind.Heavy or w.Kind == Names.DamageKind.Explosion).toBe(true)
				t.expect(isPositive(w.FireInterval)).toBe(true)
				t.expect(w.LeadIterations >= 1 and w.LeadIterations == math.floor(w.LeadIterations)).toBe(true)
				t.expect(isPositive(w.MaxLeadSeconds)).toBe(true)
			end
		)

		t.test(
			"표적 조건: 사거리 안쪽 하한·포탄 사거리 이상·괴수만 맞히는 진영 목록(아군 오사 필터)",
			function()
				local tcfg = AntiAirCfg.Targeting
				t.expect(tcfg.MinRange >= 0 and tcfg.MinRange < tcfg.Range).toBe(true)
				t.expect(AntiAirCfg.Weapon.MaxRange >= tcfg.Range).toBe(true)
				t.expect(AntiAirCfg.Weapon.Speed * AntiAirCfg.Weapon.Lifetime >= tcfg.Range).toBe(true)
				t.expect(tcfg.TargetFactions).toEqual({ Names.Faction.Monster })
				t.expect(isPositive(tcfg.MaxLosChecks)).toBe(true)
				t.expect(type(tcfg.RequireLineOfSight)).toBe("boolean")
				t.expect(type(AntiAirCfg.DisableWhenHalfDestroyed)).toBe("boolean")
				t.expect(isPositive(AntiAirCfg.TickInterval)).toBe(true)
				t.expect(isPositive(AntiAirCfg.Barrel.AngleEpsilon) and isPositive(AntiAirCfg.Barrel.MinInterval))
					.toBe(true)
				t.expect(AntiAirCfg.Balance.HitRatio > 0 and AntiAirCfg.Balance.HitRatio <= 1).toBe(true)
			end
		)

		t.test(
			"포탑 에셋: 유효한 명세이고 포구 길이·회전 중심이 Barrel 파트와 맞는다",
			function()
				local id = AntiAirCfg.Turret.AssetId
				local spec = AssetsAntiAir[id]
				t.expect(spec ~= nil).toBe(true)
				local ok, why = AssetSpec.validate(id, spec)
				t.expect({ ok, why }).toEqual({ true, nil })
				local barrel
				for _, part in spec.Parts do
					if part.Name == "Barrel" then
						barrel = part
					end
				end
				t.expect(barrel ~= nil).toBe(true)
				local pivot = AntiAirCfg.Turret.PivotOffset
				t.expect(barrel.Offset[1]).toBe(pivot[1])
				t.expect(barrel.Offset[2]).toBe(pivot[2])
				-- 포신 앞(-Z) 끝 = Offset.z - Size.z / 2 = 회전 중심 - MuzzleLength
				t.expect(barrel.Offset[3] - barrel.Size[3] / 2).toBe(pivot[3] - AntiAirCfg.Weapon.MuzzleLength)
				t.expect(AssetsMap.MapPad_AntiAir ~= nil).toBe(true)
			end
		)
	end)

	t.describe("8단계 스캐폴딩 정합: Strings · Ui · 순수 모듈 시그니처", function()
		t.test("Strings.Base: 서식 자리표시자 수와 모든 기지 이름이 있다", function()
			t.expect(placeholders(Strings.Base.HalfDestroyed)).toBe(2)
			t.expect(placeholders(Strings.Base.Rebuilt)).toBe(1)
			t.expect(#Strings.Base.UnknownName > 0).toBe(true)
			for _, base in MapCfg.Bases do
				local name = Strings.Base.Names[base.Id]
				t.expect({ base.Id, type(name) == "string" and #name > 0 }).toEqual({ base.Id, true })
			end
		end)

		t.test("Ui.BaseToast: 표시 순서(스폰 선택 창 48 위·진영 선택 50 아래)·크기·색", function()
			local ui = Ui.BaseToast
			t.expect(ui.DisplayOrder > Ui.SpawnChoice.DisplayOrder).toBe(true)
			t.expect(ui.DisplayOrder < Ui.FactionSelect.DisplayOrder).toBe(true)
			t.expect(isPositive(ui.Size[1]) and isPositive(ui.Size[2])).toBe(true)
			for _, key in
				{
					"AnchorGap",
					"Gap",
					"ScreenMargin",
					"MinWidth",
					"TextSize",
					"CornerRadius",
					"FadeSeconds",
					"WaitForChildTimeout",
				}
			do
				t.expect({ key, isPositive(ui[key]) }).toEqual({ key, true })
			end
			t.expect(ui.MinWidth <= ui.Size[1]).toBe(true)
			t.expect(ui.FadeSeconds < Base.Client.ToastSeconds).toBe(true)
			for _, key in { "HalfDestroyedColor", "RebuiltColor", "TextColor" } do
				t.expect(#ui[key]).toBe(3)
			end
		end)

		t.test("순수 모듈 시그니처가 계약의 함수 이름을 모두 갖는다", function()
			hasFunctions(BaseLedger, {
				"new",
				"damage",
				"restoreBase",
				"hp",
				"baseOf",
				"ratio",
				"totals",
				"structureIds",
				"baseIds",
				"kindAllowed",
				"quantize",
				"publishDecision",
			})
			hasFunctions(BaseStatus, { "new", "onRatio", "check", "remaining", "isHalfDestroyed" })
			hasFunctions(StructureMelee, { "boxOf", "select", "damageFor" })
			hasFunctions(AntiAir, {
				"isEnabled",
				"pickTarget",
				"aim",
				"canFire",
				"markFired",
				"spawnSpec",
				"barrelUpdate",
				"angleDiff",
				"sustainedDps",
			})
			hasFunctions(BaseUiState, {
				"parseEvent",
				"dedupKey",
				"accept",
				"minutesLeft",
				"baseName",
				"message",
				"eventsFromAttributes",
				"compute",
				"toastRects",
			})
			hasFunctions(ProjectileLogic, { "victimAllowed" })
			t.expect(BaseLedger.Code.Ok).toBe("Ok")
			t.expect(BaseStatus.Event.Rebuilt).toBe(Names.BaseEvent.Rebuilt)
		end)
	end)
end
