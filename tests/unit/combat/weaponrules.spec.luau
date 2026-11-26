--!nonstrict
-- 4단계 순수 규칙 Logic/WeaponRules 스펙(계약 docs/stages/stage-4.md §3.1): 발사 간격·탄창·재장전·장착 상태 기계.
-- 사양 문장: "서버 검증 = 무기 보유·장착 중·탄창 > 0·재장전 중 아님·마지막 발사로부터 무기 간격 × (1 − 허용 오차) 이상" /
--           재장전은 전량(도중에 무기를 바꾸면 취소) / 연사 퍼짐은 쌓이고 시간이 지나면 줄어든다.
-- 시험용 무기는 값이 딱 떨어지게(간격 0.25초 등) 따로 만들고, 실제 Config.Weapons 는 "정상 연사를 억울하게 거절하지 않는다"로만 본다.
return function(t)
	local expect = t.expect
	local WeaponRules = t.load("shared/Logic/WeaponRules")
	local Weapons = t.load("shared/Config/Weapons")
	local Combat = t.load("shared/Config/Combat")
	local Code = WeaponRules.Code

	-- 2 진수로 정확한 값만 쓴다(부동소수 오차 없이 경계를 시험하려고)
	local cfg = {
		FireMode = "Auto",
		Damage = 10,
		Pellets = 1,
		RoundsPerMinute = 240, -- 간격 0.25 초
		MagazineSize = 4,
		ReserveAmmo = 6,
		ReloadTime = 2,
		EquipTime = 0.5,
		Range = 100,
		Spread = 1,
		MovingSpreadAdd = 1,
		SpreadPerShot = 0.5,
		SpreadRecoverPerSecond = 1,
		MaxSpread = 1.25,
		FalloffStart = 10,
		FalloffEnd = 50,
		MinDamageRatio = 0.5,
		MuzzleOffset = { 0, 0, 0 },
		RecoilPitch = 1,
		RecoilRecoverPerSecond = 1,
	}

	local function fresh(now)
		return WeaponRules.newSlot(cfg, "Test_Gun", now or 0)
	end

	-- 필드 몇 개만 바꾼 슬롯 사본
	local function with(slot, changes)
		local copy = table.clone(slot)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	t.describe("newSlot · interval", function()
		t.test("새 슬롯은 가득 찬 탄창 + 예비 탄, 아직 쏜 적 없고 바로 쏠 수 있다", function()
			local slot = fresh(5)
			expect(slot.WeaponId).toBe("Test_Gun")
			expect(slot.Mag).toBe(4)
			expect(slot.Reserve).toBe(6)
			expect(slot.ReloadEndsAt).toBeNil()
			expect(slot.LastFireAt).toBe(-math.huge)
			expect(slot.ReadyAt).toBe(0)
			expect(slot.Bloom).toBe(0)
			expect(slot.BloomAt).toBe(5)
		end)

		t.test("설정 실수(ID·탄창·예비 탄·시각)는 error 로 빨리 드러낸다", function()
			expect(function()
				WeaponRules.newSlot(cfg, "", 0)
			end).toThrow("weaponId")
			expect(function()
				WeaponRules.newSlot(nil, "A", 0)
			end).toThrow("cfg")
			expect(function()
				WeaponRules.newSlot(with(cfg, { MagazineSize = 0 }), "A", 0)
			end).toThrow("MagazineSize")
			expect(function()
				WeaponRules.newSlot(with(cfg, { MagazineSize = 2.5 }), "A", 0)
			end).toThrow("MagazineSize")
			expect(function()
				WeaponRules.newSlot(with(cfg, { ReserveAmmo = -1 }), "A", 0)
			end).toThrow("ReserveAmmo")
			expect(function()
				WeaponRules.newSlot(cfg, "A", 0 / 0)
			end).toThrow("now")
		end)

		t.test("발사 간격 = 60 / RoundsPerMinute, 0 이하·비정상이면 error", function()
			expect(WeaponRules.interval(cfg)).toBe(0.25)
			expect(WeaponRules.interval(with(cfg, { RoundsPerMinute = 60 }))).toBe(1)
			for _, bad in { 0, -10, 0 / 0, math.huge } do
				expect(function()
					WeaponRules.interval(with(cfg, { RoundsPerMinute = bad }))
				end).toThrow("RoundsPerMinute")
			end
		end)
	end)

	t.describe("tryFire: 발사 검사 순서(Reloading → NotReady → NoAmmo → TooSoon → Ok)", function()
		t.test("정상 발사: 탄창 -1, LastFireAt = now, 입력 슬롯은 바뀌지 않는다", function()
			local slot = fresh()
			local code, after = WeaponRules.tryFire(cfg, slot, 1, 0)
			expect(code).toBe(Code.Ok)
			expect(after.Mag).toBe(3)
			expect(after.Reserve).toBe(6)
			expect(after.LastFireAt).toBe(1)
			expect(slot.Mag).toBe(4)
			expect(slot.LastFireAt).toBe(-math.huge)
			expect(rawequal(slot, after)).toBe(false)
		end)

		-- 여러 조건이 동시에 걸렸을 때 먼저 오는 코드가 이긴다(표: 슬롯 변경 → 기대 코드)
		for _, case in
			{
				{
					"재장전 중 + 장착 대기 + 탄 없음 + 간격 부족 → Reloading",
					{ ReloadEndsAt = 100, ReadyAt = 99, Mag = 0, LastFireAt = 9.9 },
					Code.Reloading,
				},
				{
					"장착 대기 + 탄 없음 + 간격 부족 → NotReady",
					{ ReadyAt = 99, Mag = 0, LastFireAt = 9.9 },
					Code.NotReady,
				},
				{ "탄 없음 + 간격 부족 → NoAmmo", { Mag = 0, LastFireAt = 9.9 }, Code.NoAmmo },
				{ "간격 부족만 → TooSoon", { LastFireAt = 9.9 }, Code.TooSoon },
				{ "아무 문제 없음 → Ok", { LastFireAt = 9.5 }, Code.Ok },
			}
		do
			t.test(case[1], function()
				local code = WeaponRules.tryFire(cfg, with(fresh(), case[2]), 10, 0)
				expect(code).toBe(case[3])
			end)
		end

		t.test("거절돼도 슬롯은 그대로(탄창·LastFireAt 불변)", function()
			local slot = with(fresh(), { LastFireAt = 9.9 })
			local code, after = WeaponRules.tryFire(cfg, slot, 10, 0)
			expect(code).toBe(Code.TooSoon)
			expect(after.Mag).toBe(4)
			expect(after.LastFireAt).toBe(9.9)
		end)

		t.test(
			"발사 간격 경계: tolerance 0 이면 0.25 초 뒤부터, 0.25 이면 0.1875 초 뒤부터, 0.2 이면 약 0.2 초 뒤부터",
			function()
				local slot = with(fresh(), { LastFireAt = 10 })
				expect((WeaponRules.tryFire(cfg, slot, 10.24, 0))).toBe(Code.TooSoon)
				expect((WeaponRules.tryFire(cfg, slot, 10.25, 0))).toBe(Code.Ok)
				expect((WeaponRules.tryFire(cfg, slot, 10.1875 - 1 / 1024, 0.25))).toBe(Code.TooSoon) -- 0.25 × 0.75 = 0.1875 미만
				expect((WeaponRules.tryFire(cfg, slot, 10.1875, 0.25))).toBe(Code.Ok) -- 경계는 통과
				expect((WeaponRules.tryFire(cfg, slot, 10.19, 0.2))).toBe(Code.TooSoon) -- 0.25 × 0.8 = 0.2
				expect((WeaponRules.tryFire(cfg, slot, 10.21, 0.2))).toBe(Code.Ok)
			end
		)

		t.test(
			"허용 오차가 비정상(음수·1 이상·NaN·숫자 아님)이면 0 으로 본다(엄격한 쪽)",
			function()
				local slot = with(fresh(), { LastFireAt = 10 })
				for _, bad in { -0.5, 1, 2, 0 / 0, math.huge, "0.5" } do
					expect((WeaponRules.tryFire(cfg, slot, 10.2, bad))).toBe(Code.TooSoon)
					expect((WeaponRules.tryFire(cfg, slot, 10.25, bad))).toBe(Code.Ok)
				end
			end
		)

		t.test("처음 쏠 때는 간격 제한이 없다(LastFireAt = -huge)", function()
			expect((WeaponRules.tryFire(cfg, fresh(), 0, 0))).toBe(Code.Ok)
		end)

		t.test("시계가 거꾸로 가면(now < LastFireAt) TooSoon", function()
			expect((WeaponRules.tryFire(cfg, with(fresh(), { LastFireAt = 50 }), 49, 0.2))).toBe(Code.TooSoon)
		end)

		t.test("now 가 NaN·무한대이면 Invalid 와 입력 그대로의 슬롯", function()
			local slot = fresh()
			for _, bad in { 0 / 0, math.huge, -math.huge } do
				local code, after = WeaponRules.tryFire(cfg, slot, bad, 0)
				expect(code).toBe(Code.Invalid)
				expect(rawequal(after, slot)).toBe(true)
			end
		end)

		t.test("마지막 한 발: 탄창 1 → 0, 다음 발사는 NoAmmo", function()
			local _, after = WeaponRules.tryFire(cfg, with(fresh(), { Mag = 1 }), 1, 0)
			expect(after.Mag).toBe(0)
			expect((WeaponRules.tryFire(cfg, after, 5, 0))).toBe(Code.NoAmmo)
		end)
	end)

	t.describe("장착 대기(ReadyAt)", function()
		t.test("onEquip: ReadyAt = now + EquipTime, 그 전에는 NotReady, 그 시각부터 Ok", function()
			local slot = WeaponRules.onEquip(cfg, fresh(), 10)
			expect(slot.ReadyAt).toBe(10.5)
			expect((WeaponRules.tryFire(cfg, slot, 10.49, 0))).toBe(Code.NotReady)
			expect((WeaponRules.tryFire(cfg, slot, 10.5, 0))).toBe(Code.Ok)
		end)

		t.test("onEquip 은 재장전을 취소하고 아무 탄도 옮기지 않는다", function()
			local _, reloading = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1 }), 10)
			local slot = WeaponRules.onEquip(cfg, reloading, 11)
			expect(slot.ReloadEndsAt).toBeNil()
			expect(slot.Mag).toBe(1)
			expect(slot.Reserve).toBe(6)
			expect(WeaponRules.update(cfg, slot, 100).Mag).toBe(1)
			expect(reloading.ReloadEndsAt).toBe(12) -- 입력은 불변
		end)

		t.test("now 가 비정상이면 재장전 취소만 하고 ReadyAt 은 그대로", function()
			local slot = WeaponRules.onEquip(cfg, with(fresh(), { ReadyAt = 7, ReloadEndsAt = 9 }), 0 / 0)
			expect(slot.ReadyAt).toBe(7)
			expect(slot.ReloadEndsAt).toBeNil()
		end)
	end)

	t.describe("재장전: 전량, 도중 취소", function()
		t.test("startReload: 완료 시각 = now + ReloadTime, 그 전에는 탄이 그대로", function()
			local code, slot = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1 }), 10)
			expect(code).toBe(Code.Ok)
			expect(slot.ReloadEndsAt).toBe(12)
			expect(slot.Mag).toBe(1)
			expect(WeaponRules.update(cfg, slot, 11.99).Mag).toBe(1)
		end)

		t.test(
			"완료(update): 탄창을 가득 채우고 그만큼 예비 탄에서 뺀다(경계: 정확히 완료 시각)",
			function()
				local _, slot = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1 }), 10)
				local done = WeaponRules.update(cfg, slot, 12)
				expect(done.Mag).toBe(4)
				expect(done.Reserve).toBe(3)
				expect(done.ReloadEndsAt).toBeNil()
			end
		)

		t.test("예비 탄이 모자라면 있는 만큼만 채운다", function()
			local _, slot = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1, Reserve = 2 }), 0)
			local done = WeaponRules.update(cfg, slot, 5)
			expect(done.Mag).toBe(3)
			expect(done.Reserve).toBe(0)
		end)

		for _, case in
			{
				{ "이미 재장전 중 → Reloading", { Mag = 1, ReloadEndsAt = 100 }, Code.Reloading },
				{ "탄창이 가득 → Full", { Mag = 4 }, Code.Full },
				{ "예비 탄 없음 → NoReserve", { Mag = 1, Reserve = 0 }, Code.NoReserve },
				{
					"탄창이 가득이면 예비 탄이 없어도 Full 이 먼저",
					{ Mag = 4, Reserve = 0 },
					Code.Full,
				},
				{ "정상 → Ok", { Mag = 0 }, Code.Ok },
			}
		do
			t.test("startReload 코드: " .. case[1], function()
				local code = WeaponRules.startReload(cfg, with(fresh(), case[2]), 10)
				expect(code).toBe(case[3])
			end)
		end

		t.test("재장전이 이미 끝났는데 반영 전이면 먼저 반영하고 판정한다(Full)", function()
			local code, slot = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1, ReloadEndsAt = 5 }), 6)
			expect(code).toBe(Code.Full)
			expect(slot.Mag).toBe(4)
		end)

		t.test(
			"tryFire 도 완료를 먼저 반영한다: 완료 시각 전 Reloading, 그 시각 Ok(채워진 탄창에서 -1)",
			function()
				local _, slot = WeaponRules.startReload(cfg, with(fresh(), { Mag = 0 }), 10)
				expect((WeaponRules.tryFire(cfg, slot, 11.99, 0))).toBe(Code.Reloading)
				local code, after = WeaponRules.tryFire(cfg, slot, 12, 0)
				expect(code).toBe(Code.Ok)
				expect(after.Mag).toBe(3)
				expect(after.Reserve).toBe(2)
			end
		)

		t.test("startReload now 비정상 → Invalid, 입력 그대로", function()
			local slot = with(fresh(), { Mag = 1 })
			local code, after = WeaponRules.startReload(cfg, slot, 0 / 0)
			expect(code).toBe(Code.Invalid)
			expect(rawequal(after, slot)).toBe(true)
		end)

		t.test(
			"cancelReload: 재장전 중이 아니면 같은 값, 재장전 중이면 취소(탄 이동 없음)",
			function()
				local idle = fresh()
				expect(rawequal(WeaponRules.cancelReload(idle), idle)).toBe(true)
				local _, reloading = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1 }), 0)
				local cancelled = WeaponRules.cancelReload(reloading)
				expect(cancelled.ReloadEndsAt).toBeNil()
				expect(cancelled.Mag).toBe(1)
				expect(cancelled.Reserve).toBe(6)
				expect(reloading.ReloadEndsAt).toBe(2)
			end
		)

		t.test("update: 재장전 중이 아니거나 now 가 비정상이면 같은 값", function()
			local idle = fresh()
			expect(rawequal(WeaponRules.update(cfg, idle, 100), idle)).toBe(true)
			local _, reloading = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1 }), 0)
			expect(rawequal(WeaponRules.update(cfg, reloading, 0 / 0), reloading)).toBe(true)
		end)

		t.test(
			"reloadFraction: 시작 0, 중간 0.5, 완료 1, 범위 밖은 0~1 로 자른다, 재장전 중이 아니면 0",
			function()
				local _, slot = WeaponRules.startReload(cfg, with(fresh(), { Mag = 1 }), 10)
				expect(WeaponRules.reloadFraction(cfg, slot, 10)).toBe(0)
				expect(WeaponRules.reloadFraction(cfg, slot, 11)).toBe(0.5)
				expect(WeaponRules.reloadFraction(cfg, slot, 12)).toBe(1)
				expect(WeaponRules.reloadFraction(cfg, slot, 99)).toBe(1)
				expect(WeaponRules.reloadFraction(cfg, slot, 0)).toBe(0)
				expect(WeaponRules.reloadFraction(cfg, fresh(), 11)).toBe(0)
				expect(WeaponRules.reloadFraction(cfg, slot, 0 / 0)).toBe(0)
			end
		)

		t.test("needsAutoReload: 탄창 0 + 예비 탄 있음 + 재장전 중 아님일 때만", function()
			expect(WeaponRules.needsAutoReload(with(fresh(), { Mag = 0 }))).toBe(true)
			expect(WeaponRules.needsAutoReload(with(fresh(), { Mag = 0, Reserve = 0 }))).toBe(false)
			expect(WeaponRules.needsAutoReload(with(fresh(), { Mag = 0, ReloadEndsAt = 3 }))).toBe(false)
			expect(WeaponRules.needsAutoReload(with(fresh(), { Mag = 1 }))).toBe(false)
		end)
	end)

	t.describe("연사 퍼짐(Bloom)", function()
		t.test(
			"발사마다 SpreadPerShot 이 쌓이고(그 시각 기준으로 회복한 값에 더한다) MaxSpread 에서 멈춘다",
			function()
				local _, first = WeaponRules.tryFire(cfg, fresh(), 1, 0)
				expect(first.Bloom).toBe(0.5)
				expect(first.BloomAt).toBe(1)
				-- 0.25 초 뒤: 0.5 - 1 × 0.25 = 0.25 로 회복한 뒤 + 0.5
				local _, second = WeaponRules.tryFire(cfg, first, 1.25, 0)
				expect(second.Bloom).toBe(0.75)
				local _, third = WeaponRules.tryFire(cfg, second, 1.5, 0)
				expect(third.Bloom).toBe(1) -- 0.75 - 0.25 + 0.5
				local _, fourth = WeaponRules.tryFire(cfg, with(third, { Mag = 4 }), 1.75, 0)
				expect(fourth.Bloom).toBe(1.25) -- 1 - 0.25 + 0.5 = 1.25 = MaxSpread
				local _, fifth = WeaponRules.tryFire(cfg, with(fourth, { Mag = 4 }), 1.75 + 0.25, 0)
				expect(fifth.Bloom).toBe(1.25) -- 상한에서 멈춘다
			end
		)

		t.test(
			"currentBloom = max(0, Bloom - 회복 × 경과), 시간이 지나면 0, 시계가 거꾸로 가도 늘지 않는다",
			function()
				local slot = with(fresh(), { Bloom = 1, BloomAt = 10 })
				expect(WeaponRules.currentBloom(cfg, slot, 10)).toBe(1)
				expect(WeaponRules.currentBloom(cfg, slot, 10.5)).toBe(0.5)
				expect(WeaponRules.currentBloom(cfg, slot, 11)).toBe(0)
				expect(WeaponRules.currentBloom(cfg, slot, 500)).toBe(0)
				expect(WeaponRules.currentBloom(cfg, slot, 5)).toBe(1)
				expect(WeaponRules.currentBloom(cfg, slot, 0 / 0)).toBe(1)
			end
		)

		t.test("회복 속도 0 인 무기는 퍼짐이 줄지 않는다(설정 그대로 따른다)", function()
			local still = with(cfg, { SpreadRecoverPerSecond = 0 })
			expect(WeaponRules.currentBloom(still, with(fresh(), { Bloom = 1, BloomAt = 0 }), 99)).toBe(1)
		end)
	end)

	t.describe(
		"실제 Config.Weapons: 정상 연사를 억울하게 거절하지 않고 너무 빠른 연사는 거절한다",
		function()
			local tolerance = Combat.FireIntervalTolerance
			for id, weapon in Weapons do
				t.test(id .. ": 간격대로 쏘면 탄창 전체를 쏠 수 있다", function()
					local slot = WeaponRules.newSlot(weapon, id, 0)
					local interval = WeaponRules.interval(weapon)
					for shot = 1, weapon.MagazineSize do
						local code, after = WeaponRules.tryFire(weapon, slot, 1 + (shot - 1) * interval, tolerance)
						expect({ shot, code }).toEqual({ shot, Code.Ok })
						slot = after
					end
					expect(slot.Mag).toBe(0)
				end)

				if weapon.MagazineSize < 2 then
					-- D-398: 단발 장전 무기(휴대용 로켓 발사기)는 한 발을 쏘면 탄창이 비어 두 번째 발사가 간격 검사에 닿기 전에 NoAmmo 다(다음 발은 재장전 뒤)
					t.test(
						id .. ": 단발 장전 — 한 발 쏘면 탄창이 비어 두 번째 발사는 NoAmmo",
						function()
							local slot = WeaponRules.newSlot(weapon, id, 0)
							local _, after = WeaponRules.tryFire(weapon, slot, 1, tolerance)
							expect(after.Mag).toBe(0)
							expect((WeaponRules.tryFire(weapon, after, 1 + WeaponRules.interval(weapon), tolerance))).toBe(
								Code.NoAmmo
							)
						end
					)
				else
					t.test(
						id .. ": 간격 × (1 − 허용 오차) 보다 빠르면 두 번째 발사는 TooSoon",
						function()
							local slot = WeaponRules.newSlot(weapon, id, 0)
							local interval = WeaponRules.interval(weapon)
							local _, after = WeaponRules.tryFire(weapon, slot, 1, tolerance)
							expect(
								(WeaponRules.tryFire(weapon, after, 1 + interval * (1 - tolerance) * 0.99, tolerance))
							).toBe(Code.TooSoon)
						end
					)
				end
			end
		end
	)
end
