--!nonstrict
-- 4단계 순수 규칙 Logic/CombatUiState 스펙(계약 docs/stages/stage-4.md §3.5): 전투 HUD 상태·터치 배치·겹침 계산.
-- 사양 문장: "PC와 모바일을 모두 지원한다. 모바일 터치 조작(이동, 조준·사격 …)을 PC 조작과 함께 만든다." /
--           서버가 아직 확인하지 않은 발사는 화면 탄약에서 미리 뺀다(예측) — 서버 거절 발사는 LastFireSeq 로 정정된다.
-- 배치는 UIScale 적용 전 px(실제 화면 크기 / Config.Platform 배율)로 시험한다(다른 HUD 스펙과 같은 규약).
return function(t)
	local expect = t.expect
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Ui = t.load("shared/Config/Ui")
	local HudCfg = t.load("shared/Config/Hud")
	local Combat = t.load("shared/Config/Combat")
	local Weapons = t.load("shared/Config/Weapons")
	local Registry = t.load("shared/Data/Weapons")
	local Strings = t.load("shared/Config/Strings")
	local Platform = t.load("shared/Config/Platform")
	local Factions = t.load("shared/Data/Factions")

	local ui = Ui.Combat
	local ctx = { Ui = ui, Combat = Combat, Weapons = Weapons, Registry = Registry, Strings = Strings }
	local RIFLE = "Wpn_Rifle_T1"
	local PISTOL = "Wpn_Pistol_T1"
	local rifle = Weapons[RIFLE]

	local function slotOf(id, mag, reserve, endsAt, source)
		return { WeaponId = id, Source = source or "Default", Mag = mag, Reserve = reserve, ReloadEndsAt = endsAt }
	end

	local NIL = {} -- 변경 표에서 "nil 로 만든다" 를 뜻하는 표식

	-- 소총 한 자루를 든 기본 입력(PC, 살아 있음)
	local function input(changes)
		local base = {
			Snapshot = { Seq = 1, LastFireSeq = 0, Equipped = 1, Slots = { slotOf(RIFLE, 30, 120) } },
			PendingShots = 0,
			Alive = true,
			Now = 100,
			Hit = nil,
			Mobile = false,
			Spread = 0,
		}
		for key, value in changes or {} do
			if value == NIL then
				base[key] = nil
			else
				base[key] = value
			end
		end
		return base
	end

	local function view(changes)
		return CombatUiState.compute(ctx, input(changes))
	end

	local function snapshot(equipped, ...)
		return { Seq = 1, LastFireSeq = 0, Equipped = equipped, Slots = { ... } }
	end

	t.describe("displayMag: 서버 탄창 − 아직 서버가 확인하지 않은 발사", function()
		for _, case in
			{
				{ 30, 0, 30 },
				{ 30, 5, 25 },
				{ 3, 3, 0 },
				{ 3, 10, 0 }, -- 0 미만으로 내려가지 않는다
				{ 30, -4, 30 }, -- 음수 미확인은 0 으로
				{ 30, 0 / 0, 30 },
				{ 0 / 0, 2, 0 },
			}
		do
			t.test(
				string.format(
					"서버 %s − 미확인 %s = %s",
					tostring(case[1]),
					tostring(case[2]),
					tostring(case[3])
				),
				function()
					expect(CombatUiState.displayMag(case[1], case[2])).toBe(case[3])
				end
			)
		end
	end)

	t.describe("compute: 보이는 조건", function()
		t.test("살아 있고 스냅샷이 있으면 보인다", function()
			local vm = view()
			expect(vm.Visible).toBe(true)
			expect(vm.HasWeapon).toBe(true)
		end)

		t.test("살아 있지 않으면 전부 숨기고 버튼도 다 비활성", function()
			local vm = view({ Alive = false, Hit = { At = 100, Kind = "Kill" } })
			expect(vm.Visible).toBe(false)
			expect(vm.HasWeapon).toBe(false)
			expect(vm.MarkerVisible).toBe(false)
			expect(vm.FireEnabled).toBe(false)
			expect(vm.ReloadEnabled).toBe(false)
			expect(vm.SwitchEnabled).toBe(false)
			expect(vm.Slots).toEqual({})
		end)

		t.test("스냅샷이 아직 없으면(서버 응답 전) 숨긴다", function()
			local vm = view({ Snapshot = NIL })
			expect(vm.Visible).toBe(false)
			expect(vm.FireEnabled).toBe(false)
		end)

		t.test(
			"무기가 없어도(민간인 첫 스폰) 보이고 NoWeapon 문구, 발사·재장전 비활성",
			function()
				local vm = view({ Snapshot = snapshot(nil) })
				expect(vm.Visible).toBe(true)
				expect(vm.HasWeapon).toBe(false)
				expect(vm.WeaponName).toBe(Strings.Combat.NoWeapon)
				expect(vm.AmmoText).toBe("")
				expect(vm.FireEnabled).toBe(false)
				expect(vm.ReloadEnabled).toBe(false)
				expect(vm.Reloading).toBe(false)
				expect(vm.Hint).toBeNil()
			end
		)

		t.test(
			"Equipped 가 가리키는 슬롯이 없으면 무기 없음으로 본다(슬롯 줄은 그대로)",
			function()
				local vm = view({ Snapshot = snapshot(3, slotOf(RIFLE, 30, 120)) })
				expect(vm.HasWeapon).toBe(false)
				expect(#vm.Slots).toBe(1)
			end
		)

		t.test(
			"설정에 없는 무기 ID 가 와도 오류 없이 이름은 ID, 경고·재장전 판정만 포기",
			function()
				local vm = view({ Snapshot = snapshot(1, slotOf("Wpn_Future", 5, 5)) })
				expect(vm.HasWeapon).toBe(true)
				expect(vm.WeaponName).toBe(Strings.Combat.NoWeapon)
				expect(vm.Slots[1].Name).toBe("Wpn_Future")
				expect(vm.AmmoLow).toBe(false)
				expect(vm.ReloadEnabled).toBe(false)
			end
		)
	end)

	t.describe("compute: 탄약 문구·경고", function()
		t.test("무기 이름과 'n / m' 문구", function()
			local vm = view()
			expect(vm.WeaponName).toBe(Strings.Items[RIFLE].Name)
			expect(vm.AmmoText).toBe(string.format(Strings.Combat.Ammo, 30, 120))
		end)

		t.test("미확인 발사는 화면 탄약에서 미리 뺀다(예비 탄은 그대로)", function()
			local vm = view({ PendingShots = 4 })
			expect(vm.AmmoText).toBe(string.format(Strings.Combat.Ammo, 26, 120))
		end)

		t.test("미확인이 탄창보다 많아도 0 아래로 내려가지 않는다", function()
			local vm = view({ Snapshot = snapshot(1, slotOf(RIFLE, 2, 10)), PendingShots = 9 })
			expect(vm.AmmoText).toBe(string.format(Strings.Combat.Ammo, 0, 10))
		end)

		-- AmmoLow = 표시 탄창 <= 탄창 크기 × LowAmmoFraction (소총 30 × 0.25 = 7.5)
		for _, case in { { 30, false }, { 8, false }, { 7, true }, { 1, true }, { 0, true } } do
			t.test(string.format("AmmoLow: 표시 탄창 %d → %s", case[1], tostring(case[2])), function()
				local vm = view({ Snapshot = snapshot(1, slotOf(RIFLE, case[1], 120)) })
				expect(vm.AmmoLow).toBe(case[2])
				expect(vm.AmmoLow).toBe(case[1] <= rifle.MagazineSize * ui.LowAmmoFraction)
			end)
		end

		t.test("AmmoLow 은 미확인 발사를 뺀 값으로 판단한다", function()
			expect(view({ PendingShots = 22 }).AmmoLow).toBe(false) -- 30 - 22 = 8 (> 7.5)
			expect(view({ PendingShots = 23 }).AmmoLow).toBe(true) -- 7
			expect(view({ PendingShots = 21 }).AmmoLow).toBe(false) -- 9
		end)

		t.test("AmmoEmpty: 탄창과 예비 탄이 모두 0 일 때만", function()
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 0, 0)) }).AmmoEmpty).toBe(true)
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 0, 1)) }).AmmoEmpty).toBe(false)
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 1, 0)) }).AmmoEmpty).toBe(false)
			-- 미확인 발사로 표시 탄창이 0 이 되고 예비 탄도 0 이면 비어 있다
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 1, 0)), PendingShots = 1 }).AmmoEmpty).toBe(true)
		end)
	end)

	t.describe("compute: 힌트(탄약 없음 > 재장전 중 > R 재장전)", function()
		t.test("탄약 전부 소진: EmptyHint", function()
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 0, 0)) }).Hint).toBe(Strings.Combat.EmptyHint)
		end)

		t.test("재장전 중: Reloading 문구", function()
			local vm = view({ Snapshot = snapshot(1, slotOf(RIFLE, 0, 50, 101)) })
			expect(vm.Hint).toBe(Strings.Combat.Reloading)
		end)

		t.test(
			"PC 에서 탄창이 비고 예비 탄이 있으면 ReloadHint, 모바일에서는 힌트 없음",
			function()
				local empty = snapshot(1, slotOf(RIFLE, 0, 50))
				expect(view({ Snapshot = empty }).Hint).toBe(Strings.Combat.ReloadHint)
				expect(view({ Snapshot = empty, Mobile = true }).Hint).toBeNil()
			end
		)

		t.test("탄창이 남아 있으면 힌트 없음", function()
			expect(view().Hint).toBeNil()
		end)

		t.test("재장전 중이 EmptyHint 보다 앞서지 않는다(탄약 전부 소진이 우선)", function()
			local vm = view({ Snapshot = snapshot(1, slotOf(RIFLE, 0, 0, 101)) })
			expect(vm.Hint).toBe(Strings.Combat.EmptyHint)
		end)
	end)

	t.describe("compute: 재장전 진행", function()
		local endsAt = 110

		t.test("Reloading = ReloadEndsAt 가 있고 Now < ReloadEndsAt (경계에서 끝)", function()
			local snap = snapshot(1, slotOf(RIFLE, 0, 50, endsAt))
			expect(view({ Snapshot = snap, Now = endsAt - 0.01 }).Reloading).toBe(true)
			expect(view({ Snapshot = snap, Now = endsAt }).Reloading).toBe(false)
			expect(view({ Snapshot = snap, Now = endsAt + 5 }).Reloading).toBe(false)
			expect(view().Reloading).toBe(false)
		end)

		t.test(
			"ReloadFraction = 1 − 남은 시간 / ReloadTime, 0~1 로 자른다, 재장전 중이 아니면 0",
			function()
				local snap = snapshot(1, slotOf(RIFLE, 0, 50, endsAt))
				expect(view({ Snapshot = snap, Now = endsAt - rifle.ReloadTime }).ReloadFraction).toBeNear(0, 1e-9)
				expect(view({ Snapshot = snap, Now = endsAt - rifle.ReloadTime / 2 }).ReloadFraction).toBeNear(
					0.5,
					1e-9
				)
				expect(view({ Snapshot = snap, Now = endsAt - 0.01 }).ReloadFraction).toBeGreaterThan(0.99)
				expect(view({ Snapshot = snap, Now = endsAt - 100 }).ReloadFraction).toBe(0) -- 서버 시각이 한참 이르면 0
				expect(view({ Snapshot = snap, Now = endsAt }).ReloadFraction).toBe(0) -- 끝났다
				expect(view().ReloadFraction).toBe(0)
			end
		)
	end)

	t.describe("compute: 슬롯 줄(빈 칸은 만들지 않는다)", function()
		t.test("슬롯 번호 1..n 의 행: 라벨·이름·장착·파밍 표시", function()
			local snap = snapshot(2, slotOf(PISTOL, 12, 48, nil, "Unlocked"), slotOf(RIFLE, 30, 120, nil, "Farmed"))
			local vm = view({ Snapshot = snap })
			expect(#vm.Slots).toBe(2)
			expect(vm.Slots[1]).toEqual({
				Index = 1,
				Label = string.format(Strings.Combat.SlotLabel, 1),
				Name = Strings.Items[PISTOL].Name,
				Equipped = false,
				Empty = false,
				Farmed = false,
			})
			expect(vm.Slots[2].Equipped).toBe(true)
			expect(vm.Slots[2].Farmed).toBe(true)
			expect(vm.Slots[2].Label).toBe(string.format(Strings.Combat.SlotLabel, 2))
		end)

		t.test("장착은 한 칸뿐이고 Empty 행은 없다(MaxSlots 개까지)", function()
			local slots = {}
			for index = 1, Combat.MaxSlots do
				slots[index] = slotOf(RIFLE, 30, 120)
			end
			local vm = view({ Snapshot = snapshot(3, table.unpack(slots)) })
			expect(#vm.Slots).toBe(Combat.MaxSlots)
			local equipped = 0
			for _, row in vm.Slots do
				expect(row.Empty).toBe(false)
				if row.Equipped then
					equipped += 1
				end
			end
			expect(equipped).toBe(1)
			expect(vm.Slots[3].Equipped).toBe(true)
		end)
	end)

	t.describe("compute: 히트 마커(종류별 시간, 경계에서 끝)", function()
		local lifetimes = {
			Hit = Combat.Client.HitMarkerLifetime,
			Head = Combat.Client.HeadHitMarkerLifetime,
			Kill = Combat.Client.KillMarkerLifetime,
		}
		for kind, lifetime in lifetimes do
			t.test(
				string.format("%s: %.2f초 동안 보이고 알파가 1 → 0 으로 줄어든다", kind, lifetime),
				function()
					local at = 0 -- 부동소수 오차 없이 경계를 보려고 0 에서 시작
					local start = view({ Hit = { At = at, Kind = kind }, Now = at })
					expect(start.MarkerVisible).toBe(true)
					expect(start.MarkerKind).toBe(kind)
					expect(start.MarkerAlpha).toBeNear(1, 1e-9)
					local half = view({ Hit = { At = at, Kind = kind }, Now = at + lifetime / 2 })
					expect(half.MarkerVisible).toBe(true)
					expect(half.MarkerAlpha).toBeNear(0.5, 1e-9)
					expect(view({ Hit = { At = at, Kind = kind }, Now = at + lifetime }).MarkerVisible).toBe(false)
					expect(view({ Hit = { At = at, Kind = kind }, Now = at + lifetime + 1 }).MarkerVisible).toBe(false)
				end
			)
		end

		t.test("종류마다 시간이 다르다(처치 > 머리 > 일반)", function()
			expect(lifetimes.Kill > lifetimes.Head and lifetimes.Head > lifetimes.Hit).toBe(true)
			local now = 100 + lifetimes.Hit + 0.01
			expect(view({ Hit = { At = 100, Kind = "Hit" }, Now = now }).MarkerVisible).toBe(false)
			expect(view({ Hit = { At = 100, Kind = "Head" }, Now = now }).MarkerVisible).toBe(true)
			expect(view({ Hit = { At = 100, Kind = "Kill" }, Now = now }).MarkerVisible).toBe(true)
		end)

		t.test("마커가 없거나 모르는 종류거나 시각이 비정상이면 안 보인다", function()
			expect(view().MarkerVisible).toBe(false)
			expect(view({ Hit = { At = 100, Kind = "Crit" }, Now = 100 }).MarkerVisible).toBe(false)
			expect(view({ Hit = { At = 0 / 0, Kind = "Hit" }, Now = 100 }).MarkerVisible).toBe(false)
		end)

		t.test("마커 시각이 미래(서버 시각 오차)여도 알파는 1 을 넘지 않는다", function()
			local vm = view({ Hit = { At = 101, Kind = "Hit" }, Now = 100 })
			expect(vm.MarkerAlpha).toBeLessThanOrEqual(1)
		end)
	end)

	t.describe("compute: 버튼 활성화", function()
		t.test("정상: 발사·교체(슬롯 2 개 이상)·재장전(탄창 < 최대 + 예비 탄)", function()
			local snap = snapshot(1, slotOf(RIFLE, 10, 100), slotOf(PISTOL, 12, 48))
			local vm = view({ Snapshot = snap })
			expect(vm.FireEnabled).toBe(true)
			expect(vm.ReloadEnabled).toBe(true)
			expect(vm.SwitchEnabled).toBe(true)
		end)

		t.test("탄창 가득이면 재장전 비활성, 예비 탄 0 이어도 비활성", function()
			expect(view().ReloadEnabled).toBe(false)
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 10, 0)) }).ReloadEnabled).toBe(false)
			expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 29, 1)) }).ReloadEnabled).toBe(true)
		end)

		t.test(
			"표시 탄창이 0 이면 발사 비활성(미확인 발사 반영), 탄창이 있으면 활성",
			function()
				expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 3, 10)), PendingShots = 3 }).FireEnabled).toBe(false)
				expect(view({ Snapshot = snapshot(1, slotOf(RIFLE, 3, 10)), PendingShots = 2 }).FireEnabled).toBe(true)
			end
		)

		t.test("재장전 중이면 발사·재장전 모두 비활성(교체는 가능)", function()
			local snap = snapshot(1, slotOf(RIFLE, 5, 100, 110), slotOf(PISTOL, 12, 48))
			local vm = view({ Snapshot = snap, Now = 105 })
			expect(vm.FireEnabled).toBe(false)
			expect(vm.ReloadEnabled).toBe(false)
			expect(vm.SwitchEnabled).toBe(true)
		end)

		t.test("슬롯이 하나면 교체 비활성", function()
			expect(view().SwitchEnabled).toBe(false)
		end)
	end)

	t.describe("compute: 조준선 벌어짐 = min(최대, 기본 + 퍼짐 × 도당 픽셀)", function()
		for _, case in
			{
				{ 0, ui.CrosshairGap },
				{ 2, ui.CrosshairGap + 2 * ui.CrosshairPixelsPerDegree },
				{ 1000, ui.CrosshairMaxGap },
				{ -3, ui.CrosshairGap },
				{ 0 / 0, ui.CrosshairGap },
			}
		do
			t.test(string.format("퍼짐 %s° → %s px", tostring(case[1]), tostring(case[2])), function()
				expect(view({ Spread = case[1] }).CrosshairGap).toBeNear(case[2], 1e-9)
			end)
		end

		t.test("살아 있지 않아도(숨김) 값은 계산된다", function()
			expect(view({ Alive = false }).CrosshairGap).toBe(ui.CrosshairGap)
		end)
	end)

	t.describe("nextSlot: 휠·교체 버튼(끝에서 돌아온다)", function()
		local three = snapshot(2, slotOf(RIFLE, 1, 1), slotOf(PISTOL, 1, 1), slotOf(RIFLE, 1, 1))

		for _, case in { { 2, 1, 3 }, { 2, -1, 1 }, { 3, 1, 1 }, { 1, -1, 3 }, { 1, 5, 2 }, { 1, -0.2, 3 } } do
			t.test(string.format("장착 %d, 방향 %s → %d", case[1], tostring(case[2]), case[3]), function()
				local snap = table.clone(three)
				snap.Equipped = case[1]
				expect(CombatUiState.nextSlot(snap, case[2])).toBe(case[3])
			end)
		end

		t.test("슬롯 2 개: 다음 = 이전 = 다른 슬롯", function()
			local snap = snapshot(1, slotOf(RIFLE, 1, 1), slotOf(PISTOL, 1, 1))
			expect(CombatUiState.nextSlot(snap, 1)).toBe(2)
			expect(CombatUiState.nextSlot(snap, -1)).toBe(2)
		end)

		t.test("장착이 nil 이면 앞으로는 1 번, 뒤로는 마지막", function()
			local snap = table.clone(three)
			snap.Equipped = nil
			expect(CombatUiState.nextSlot(snap, 1)).toBe(1)
			expect(CombatUiState.nextSlot(snap, -1)).toBe(3)
		end)

		t.test("슬롯이 2 개 미만·스냅샷 없음·방향 0·NaN 이면 nil", function()
			expect(CombatUiState.nextSlot(nil, 1)).toBeNil()
			expect(CombatUiState.nextSlot(snapshot(1, slotOf(RIFLE, 1, 1)), 1)).toBeNil()
			expect(CombatUiState.nextSlot(snapshot(nil), 1)).toBeNil()
			expect(CombatUiState.nextSlot(three, 0)).toBeNil()
			expect(CombatUiState.nextSlot(three, 0 / 0)).toBeNil()
		end)
	end)

	t.describe("overlaps: 면적으로 겹칠 때만 true", function()
		local function r(x, y, w, h)
			return { x = x, y = y, w = w, h = h }
		end

		for _, case in
			{
				{ "겹친다", r(0, 0, 10, 10), r(5, 5, 10, 10), true },
				{ "한쪽이 다른 쪽 안에 있다", r(0, 0, 100, 100), r(40, 40, 10, 10), true },
				{ "같은 사각형", r(3, 3, 5, 5), r(3, 3, 5, 5), true },
				{ "맞닿기만 하면 false(오른쪽)", r(0, 0, 10, 10), r(10, 0, 10, 10), false },
				{ "맞닿기만 하면 false(아래)", r(0, 0, 10, 10), r(0, 10, 10, 10), false },
				{ "떨어져 있다", r(0, 0, 10, 10), r(20, 20, 5, 5), false },
				{ "가로만 겹치고 세로는 떨어짐", r(0, 0, 10, 10), r(5, 50, 10, 10), false },
				{ "0.01 만 겹쳐도 true", r(0, 0, 10, 10), r(9.99, 9.99, 10, 10), true },
				{
					"너비 0 사각형은 면적이 없어 겹치지 않는다",
					r(5, 5, 0, 10),
					r(0, 0, 100, 100),
					false,
				},
				{ "높이 0 사각형도", r(0, 0, 100, 100), r(5, 5, 10, 0), false },
			}
		do
			t.test(case[1], function()
				expect(CombatUiState.overlaps(case[2], case[3])).toBe(case[4])
				expect(CombatUiState.overlaps(case[3], case[2])).toBe(case[4]) -- 대칭
			end)
		end
	end)

	t.describe("배치 값: 설정과 화면 가장자리", function()
		local screen = { w = 800, h = 600 }

		t.test(
			"touchLayout: 버튼 크기는 설정 그대로, 높이 Hud.MinButtonPx 이상(터치 최소 크기)",
			function()
				local layout = CombatUiState.touchLayout(ui, { w = 777, h = 358 })
				expect({ layout.Fire.w, layout.Fire.h }).toEqual(ui.TouchFireSize)
				expect({ layout.Reload.w, layout.Reload.h }).toEqual(ui.TouchReloadSize)
				expect({ layout.Switch.w, layout.Switch.h }).toEqual(ui.TouchSwitchSize)
				for name, rect in layout do
					expect({ name, rect.h >= HudCfg.MinButtonPx and rect.w >= HudCfg.MinButtonPx }).toEqual({
						name,
						true,
					})
				end
			end
		)

		t.test(
			"reservedRects: 기본 UI 영역은 각자 모서리에 붙는다(점프 우하단·이동 스틱 좌하단·목록 우상단·채팅 좌상단)",
			function()
				local reserved = CombatUiState.reservedRects(ui, screen)
				local jump, stick = reserved.Jump, reserved.Thumbstick
				expect({ jump.x + jump.w, jump.y + jump.h, jump.w, jump.h }).toEqual({
					800,
					600,
					ui.JumpReserve[1],
					ui.JumpReserve[2],
				})
				expect({ stick.x, stick.y + stick.h, stick.w, stick.h }).toEqual({
					0,
					600,
					ui.ThumbstickReserve[1],
					ui.ThumbstickReserve[2],
				})
				expect({ reserved.PlayerList.x + reserved.PlayerList.w, reserved.PlayerList.y }).toEqual({ 800, 0 })
				expect({ reserved.Chat.x, reserved.Chat.y }).toEqual({ 0, 0 })
			end
		)

		t.test(
			"hudLayout(PC): 탄약 패널 = 오른쪽 아래 여백, 슬롯 바 = 아래 가운데(칸 수 × 폭 + 간격), 0 칸이면 폭 0",
			function()
				local hud = CombatUiState.hudLayout(ui, screen, false, 3)
				expect(hud.Ammo).toEqual({
					x = 800 - ui.AmmoPanelMargin - ui.AmmoPanelSize[1],
					y = 600 - ui.AmmoPanelMargin - ui.AmmoPanelSize[2],
					w = ui.AmmoPanelSize[1],
					h = ui.AmmoPanelSize[2],
				})
				local barWidth = 3 * ui.SlotButtonSize[1] + 2 * ui.SlotGap
				expect(hud.SlotBar).toEqual({
					x = (800 - barWidth) / 2,
					y = 600 - ui.SlotBarBottomMargin - ui.SlotButtonSize[2],
					w = barWidth,
					h = ui.SlotButtonSize[2],
				})
				expect(CombatUiState.hudLayout(ui, screen, false, 0).SlotBar.w).toBe(0)
				expect(CombatUiState.hudLayout(ui, screen, false, 1).SlotBar.w).toBe(ui.SlotButtonSize[1])
			end
		)

		t.test(
			"hudLayout: 재장전 막대는 조준선 아래 가운데, 조준선 사각형은 한 변 = 2 × CrosshairMaxGap 인 가운데 정사각형",
			function()
				for _, isTouch in { false, true } do
					local hud = CombatUiState.hudLayout(ui, screen, isTouch, 2)
					expect(hud.Crosshair).toEqual({
						x = 400 - ui.CrosshairMaxGap,
						y = 300 - ui.CrosshairMaxGap,
						w = 2 * ui.CrosshairMaxGap,
						h = 2 * ui.CrosshairMaxGap,
					})
					expect(hud.ReloadBar.x + hud.ReloadBar.w / 2).toBeNear(400, 1e-9)
					expect(hud.ReloadBar.y + hud.ReloadBar.h / 2).toBeNear(300 + ui.ReloadBarOffsetY, 1e-9)
				end
			end
		)

		t.test(
			"설정 값이 모자라거나 이상하면 error(조용히 틀린 배치를 만들지 않는다)",
			function()
				local broken = table.clone(ui)
				broken.TouchFireSize = nil
				expect(function()
					CombatUiState.touchLayout(broken, screen)
				end).toThrow("TouchFireSize")
				local broken2 = table.clone(ui)
				broken2.TouchGap = "큼"
				expect(function()
					CombatUiState.touchLayout(broken2, screen)
				end).toThrow("TouchGap")
			end
		)
	end)

	-- 겹침 없음(여러 화면 크기). 실제 기기 화면 크기를 UIScale(모바일 1.2 · PC 1)로 나눈 "배율 적용 전 px" 에서 본다.
	-- 보장하는 것:
	--   (1) 어디서나: 모든 요소가 화면 안, 터치 버튼·탄약 패널·슬롯 바는 서로 겹치지 않고 버튼은 100px 이상.
	--   (2) PC 화면: 위 요소들이 Roblox 기본 UI 추정 영역(플레이어 목록·채팅)과 3b 의 다른 HUD(진영 변경·카운트다운·포인트·상점·클랜)와도 겹치지 않는다.
	--   (3) 휴대폰 화면: 위쪽 가운데 카운트다운 띠(가장 넓게 어림)·왼쪽 가운데 포인트·상점·클랜 묶음·기본 UI 추정 영역(이동 스틱·점프·목록·채팅)이
	--       이미 서로 겹칠 만큼 좁아서(예: 667x375 → 556x312) 1~2 단계가 정한 자리와 100px 이상 버튼 세 개를 모두 피할 자리가 없다.
	--       그래서 아래 표의 개수(= 현재 알려진 겹침 수) 이하만 허용한다. **12 단계(모바일 최종 점검)에서 0 으로 줄이는 것이 과제**이고,
	--       배치가 좋아져서 개수가 줄면 표 값도 줄인다(개수가 늘면 실패).
	--   (4) 휴대폰 화면: 터치 버튼이 "눌러서 쓰는 다른 UI"(상점·클랜 열기 버튼, 진영 변경 버튼, 이동 스틱, 점프)를 가리는 개수는 knownBlockedMax 이하다.
	--       상점·클랜 열기 버튼은 DisplayOrder 가 전투 HUD 보다 높아서 겹친 부분의 터치는 그 버튼이 받고, 터치 버튼은 Active 라서 이동 스틱 위에서는 스틱 입력을 가로챈다.
	--       배치(touchLayout 의 avoid)가 이 겹침을 최소로 줄이지만, 좁은 화면(세로 휴대폰 등)에서는 100px 버튼 세 개가 들어갈 빈 자리가 모자라 남는다. 12 단계 과제: 0.
	local FACTION_COUNT = #Factions.List
	local BLOCKED_BY_TOUCH = { "ShopButton", "ClanButton", "ChangeButton", "Thumbstick", "Jump" }
	local SCREENS = {
		{
			name = "휴대폰 세로 360x640",
			size = { 360, 640 },
			mobile = true,
			knownExternalMax = 14,
			knownBlockedMax = 3,
		},
		{
			name = "휴대폰 가로 667x375",
			size = { 667, 375 },
			mobile = true,
			knownExternalMax = 14,
			knownBlockedMax = 3,
		},
		{
			name = "휴대폰 가로 844x390",
			size = { 844, 390 },
			mobile = true,
			knownExternalMax = 7,
			knownBlockedMax = 1,
		},
		{
			name = "휴대폰 가로 932x430",
			size = { 932, 430 },
			mobile = true,
			knownExternalMax = 4,
			knownBlockedMax = 0,
		},
		{ name = "PC 1280x720", size = { 1280, 720 }, mobile = false, knownExternalMax = 0, knownBlockedMax = 0 },
		{ name = "PC 800x600", size = { 800, 600 }, mobile = false, knownExternalMax = 0, knownBlockedMax = 0 },
		{ name = "PC 1920x1080", size = { 1920, 1080 }, mobile = false, knownExternalMax = 0, knownBlockedMax = 0 },
	}

	-- 한 화면·슬롯 수에서 (내부 겹침/화면 밖 목록, 외부 겹침 목록)
	local function audit(screenInfo, slotCount)
		local scale = if screenInfo.mobile then Platform.Mobile.UiScale else Platform.Pc.UiScale
		local screen = { w = screenInfo.size[1] / scale, h = screenInfo.size[2] / scale }
		-- 다른 HUD 의 영역: 배치가 피할 자리(avoid)이자 겹침을 세는 대상(external)
		local otherHud, avoid = {}, {}
		for name, rect in MapLoadingState.otherHudRects(Ui, screen, FACTION_COUNT) do
			if name ~= "FactionPanel" then -- 가운데 진영 선택 패널은 캐릭터가 없을 때만 떠서 전투 HUD 가 숨겨진다
				otherHud["다른HUD." .. name] = rect
				table.insert(avoid, rect)
			end
		end

		local own = {}
		if screenInfo.mobile then
			for name, rect in CombatUiState.touchLayout(ui, screen, avoid) do
				own["Touch" .. name] = rect
			end
		end
		local hud = CombatUiState.hudLayout(ui, screen, screenInfo.mobile, slotCount, avoid)
		own.Ammo = hud.Ammo
		own.SlotBar = hud.SlotBar

		local external = otherHud
		for name, rect in CombatUiState.reservedRects(ui, screen) do
			-- 점프·이동 스틱은 모바일 기본 UI 다(PC 에는 없다)
			if screenInfo.mobile or name == "PlayerList" or name == "Chat" then
				external["기본UI." .. name] = rect
			end
		end

		local internal, outside = {}, {}
		for name, rect in own do
			if rect.x < 0 or rect.y < 0 or rect.x + rect.w > screen.w or rect.y + rect.h > screen.h then
				table.insert(internal, name .. " 화면 밖")
			end
			for otherName, other in own do
				if name < otherName and CombatUiState.overlaps(rect, other) then
					table.insert(internal, name .. " × " .. otherName)
				end
			end
			for otherName, other in external do
				if CombatUiState.overlaps(rect, other) then
					table.insert(outside, name .. " × " .. otherName)
				end
			end
		end
		table.sort(internal)
		table.sort(outside)
		return internal, outside, own, screen
	end

	t.describe("여러 화면 크기: HUD 배치", function()
		for _, screenInfo in SCREENS do
			t.test(
				screenInfo.name .. ": 모든 요소가 화면 안이고 서로 겹치지 않는다(슬롯 0~최대)",
				function()
					for slotCount = 0, Combat.MaxSlots do
						local internal = audit(screenInfo, slotCount)
						expect({ slotCount, internal }).toEqual({ slotCount, {} })
					end
				end
			)

			t.test(
				string.format(
					"%s: 기본 UI 추정 영역·다른 HUD 와의 겹침 %s",
					screenInfo.name,
					if screenInfo.knownExternalMax == 0
						then "없음"
						else "<= " .. screenInfo.knownExternalMax .. " (12단계 과제)"
				),
				function()
					for slotCount = 0, Combat.MaxSlots do
						local _, outside = audit(screenInfo, slotCount)
						if #outside > screenInfo.knownExternalMax then
							error(
								string.format(
									"슬롯 %d: 겹침 %d 개 > 허용 %d: %s",
									slotCount,
									#outside,
									screenInfo.knownExternalMax,
									table.concat(outside, ", ")
								)
							)
						end
					end
				end
			)

			if screenInfo.mobile then
				t.test(
					string.format(
						"%s: 터치 버튼이 상점·클랜 버튼·이동 스틱 등을 가리는 개수 <= %d (12단계 과제)",
						screenInfo.name,
						screenInfo.knownBlockedMax
					),
					function()
						local _, outside = audit(screenInfo, 2)
						local blocked = {}
						for _, pair in outside do
							local touchName, otherName = string.match(pair, "^(Touch%a+) × [^.]+%.(%a+)$")
							if touchName ~= nil and table.find(BLOCKED_BY_TOUCH, otherName) ~= nil then
								table.insert(blocked, pair)
							end
						end
						if #blocked > screenInfo.knownBlockedMax then
							error(
								string.format(
									"겹침 %d 개 > 허용 %d: %s",
									#blocked,
									screenInfo.knownBlockedMax,
									table.concat(blocked, ", ")
								)
							)
						end
					end
				)

				t.test(screenInfo.name .. ": 터치 버튼 세 개는 높이·너비 Hud.MinButtonPx 이상", function()
					local _, _, own = audit(screenInfo, 2)
					for _, name in { "TouchFire", "TouchReload", "TouchSwitch" } do
						expect({ name, own[name].w >= HudCfg.MinButtonPx and own[name].h >= HudCfg.MinButtonPx }).toEqual({
							name,
							true,
						})
					end
				end)
			end
		end

		t.test(
			"조준선·재장전 막대는 어느 화면에서도 화면 안이고 막대는 조준선 사각형 안쪽 아래에 있다",
			function()
				for _, screenInfo in SCREENS do
					local scale = if screenInfo.mobile then Platform.Mobile.UiScale else Platform.Pc.UiScale
					local screen = { w = screenInfo.size[1] / scale, h = screenInfo.size[2] / scale }
					local hud = CombatUiState.hudLayout(ui, screen, screenInfo.mobile, 2)
					for _, name in { "Crosshair", "ReloadBar" } do
						local r = hud[name]
						expect({
							screenInfo.name,
							name,
							r.x >= 0 and r.y >= 0 and r.x + r.w <= screen.w and r.y + r.h <= screen.h,
						}).toEqual({ screenInfo.name, name, true })
					end
					expect(hud.ReloadBar.y > hud.Crosshair.y + hud.Crosshair.h / 2).toBe(true)
				end
			end
		)

		t.test(
			"PC 배치는 모바일 터치 버튼 없이도 탄약·슬롯이 서로 겹치지 않는다(슬롯 최대)",
			function()
				for _, size in { { 800, 600 }, { 640, 480 }, { 1920, 1080 } } do
					local hud = CombatUiState.hudLayout(ui, { w = size[1], h = size[2] }, false, Combat.MaxSlots)
					expect(CombatUiState.overlaps(hud.Ammo, hud.SlotBar)).toBe(false)
				end
			end
		)
	end)
end
