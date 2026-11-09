--!strict
-- [순수] 무기 한 자루의 발사·재장전·장착 상태 기계(4단계 combat-logic). 계약: docs/stages/stage-4.md §3.1.
-- 서버(WeaponService)가 확정하고, 클라이언트(CombatController)가 같은 규칙으로 탄약을 "예측"한다(서버 스냅샷으로 정정). 설정(Config.Weapons[id])·시각은 인자로 받는다.
--
-- 상태 Slot 은 값처럼 다룬다: 모든 함수는 입력 Slot 을 바꾸지 않고 **새 Slot 을 돌려준다**(실패해도 재장전 완료 같은 시간 경과는 반영된 새 Slot).
-- 시각은 workspace:GetServerTimeNow() 초(클라이언트는 같은 서버 시각 기준). now 가 NaN·무한대이면 Code.Invalid 와 입력 그대로의 Slot.
--
-- 사양 연결: 서버 검증 = "무기 보유·장착 중·탄창 > 0·재장전 중 아님·마지막 발사로부터 무기 간격 × (1 − 허용 오차) 이상".
--
-- tryFire 검사 순서(계약, 첫 실패에서 멈춘다): update(재장전 완료 반영) → Reloading(ReloadEndsAt ~= nil) → NotReady(now < ReadyAt, 장착 직후) →
--   NoAmmo(Mag <= 0) → TooSoon(now - LastFireAt < interval × (1 - tolerance)) → Ok.
--   Ok 이면 Mag - 1, LastFireAt = now, Bloom = min(MaxSpread, currentBloom + SpreadPerShot)(그 시각 기준으로 회복한 값에 더한다), BloomAt = now.
-- startReload: Reloading(이미 재장전 중) → Full(Mag >= MagazineSize) → NoReserve(Reserve <= 0) → Ok(ReloadEndsAt = now + ReloadTime). 장전 완료(update): take = min(MagazineSize - Mag, Reserve),
--   Mag += take, Reserve -= take, ReloadEndsAt = nil(전량 재장전 — 도중에 무기를 바꾸면 cancelReload/onEquip 이 취소해서 아무것도 옮기지 않는다).
-- onEquip: 재장전 취소 + ReadyAt = now + EquipTime. newSlot: 가득 찬 탄창, Reserve = ReserveAmmo, LastFireAt = -math.huge, ReadyAt = 0, Bloom = 0.

local WeaponRules = {}

export type WeaponCfg = {
	FireMode: string, -- "Auto" | "Semi"
	Damage: number,
	Pellets: number,
	RoundsPerMinute: number,
	MagazineSize: number,
	ReserveAmmo: number,
	ReloadTime: number,
	EquipTime: number,
	Range: number,
	Spread: number,
	MovingSpreadAdd: number,
	SpreadPerShot: number,
	SpreadRecoverPerSecond: number,
	MaxSpread: number,
	FalloffStart: number,
	FalloffEnd: number,
	MinDamageRatio: number,
	MuzzleOffset: { number }, -- { 오른쪽, 위, 앞 }
	RecoilPitch: number,
	RecoilRecoverPerSecond: number,
}

export type Slot = {
	WeaponId: string,
	Mag: number, -- 탄창 잔량(정수)
	Reserve: number, -- 예비 탄(정수)
	ReloadEndsAt: number?, -- 재장전 완료 시각(서버 시간). 재장전 중이 아니면 nil
	LastFireAt: number, -- 마지막으로 발사를 받아들인 시각(-math.huge = 아직 없음)
	ReadyAt: number, -- 이 시각 이후에 발사할 수 있다(장착 직후 대기)
	Bloom: number, -- BloomAt 시점에 쌓여 있던 연사 퍼짐(도)
	BloomAt: number,
}

-- 결과 코드(문자열). 클라이언트 예측도 같은 코드를 쓴다.
WeaponRules.Code = {
	Ok = "Ok",
	NoAmmo = "NoAmmo",
	Reloading = "Reloading",
	NotReady = "NotReady",
	TooSoon = "TooSoon",
	Full = "Full",
	NoReserve = "NoReserve",
	Invalid = "Invalid",
}

-- 숫자이고 NaN·±무한대가 아닌가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 새 슬롯(가득 찬 탄창 + 예비 탄). weaponId·cfg 가 이상하면 error(설정 실수는 빨리 드러낸다).
function WeaponRules.newSlot(cfg: WeaponCfg, weaponId: string, now: number): Slot
	if type(weaponId) ~= "string" or weaponId == "" then
		error("WeaponRules.newSlot: weaponId 는 비어 있지 않은 문자열이어야 한다")
	end
	if type(cfg) ~= "table" then
		error("WeaponRules.newSlot: 무기 설정(cfg)이 표가 아니다: " .. weaponId)
	end
	local magazine: any = cfg.MagazineSize
	local reserve: any = cfg.ReserveAmmo
	if not isFinite(magazine) or magazine < 1 or magazine ~= math.floor(magazine) then
		error("WeaponRules.newSlot: MagazineSize 는 1 이상의 정수여야 한다: " .. weaponId)
	end
	if not isFinite(reserve) or reserve < 0 or reserve ~= math.floor(reserve) then
		error("WeaponRules.newSlot: ReserveAmmo 는 0 이상의 정수여야 한다: " .. weaponId)
	end
	if not isFinite(now) then
		error("WeaponRules.newSlot: now 가 유한한 숫자가 아니다")
	end
	return {
		WeaponId = weaponId,
		Mag = magazine,
		Reserve = reserve,
		ReloadEndsAt = nil,
		LastFireAt = -math.huge,
		ReadyAt = 0,
		Bloom = 0,
		BloomAt = now,
	}
end

-- 발사 간격(초) = 60 / RoundsPerMinute. RoundsPerMinute 가 0 이하·비정상이면 error(설정 실수).
function WeaponRules.interval(cfg: WeaponCfg): number
	local rpm: any = cfg.RoundsPerMinute
	if not isFinite(rpm) or rpm <= 0 then
		error("WeaponRules.interval: RoundsPerMinute 는 0 보다 큰 유한한 수여야 한다")
	end
	return 60 / rpm
end

-- 시간 경과 반영: ReloadEndsAt <= now 이면 재장전을 완료한다. 그 밖에는 같은 값.
function WeaponRules.update(cfg: WeaponCfg, slot: Slot, now: number): Slot
	local endsAt = slot.ReloadEndsAt
	if endsAt == nil or not isFinite(now) or endsAt > now then
		return slot
	end
	local take = math.max(0, math.min(cfg.MagazineSize - slot.Mag, slot.Reserve))
	local done = table.clone(slot)
	done.Mag = slot.Mag + take
	done.Reserve = slot.Reserve - take
	done.ReloadEndsAt = nil
	return done
end

-- 지금의 연사 퍼짐(도) = max(0, Bloom - SpreadRecoverPerSecond × (now - BloomAt)). now 가 BloomAt 보다 이르면(시계 역행) 경과 0 으로 본다.
function WeaponRules.currentBloom(cfg: WeaponCfg, slot: Slot, now: number): number
	if not isFinite(now) then
		return slot.Bloom
	end
	local elapsed = math.max(0, now - slot.BloomAt)
	return math.max(0, slot.Bloom - cfg.SpreadRecoverPerSecond * elapsed)
end

-- 발사 시도. 위 검사 순서. 반환 (코드, 새 Slot). tolerance = Config.Combat.FireIntervalTolerance(0 이상 1 미만, 비정상이면 0 으로 본다).
function WeaponRules.tryFire(cfg: WeaponCfg, slot: Slot, now: number, tolerance: number): (string, Slot)
	if not isFinite(now) then
		return WeaponRules.Code.Invalid, slot
	end
	local current = WeaponRules.update(cfg, slot, now)
	if current.ReloadEndsAt ~= nil then
		return WeaponRules.Code.Reloading, current
	end
	if now < current.ReadyAt then
		return WeaponRules.Code.NotReady, current
	end
	if current.Mag <= 0 then
		return WeaponRules.Code.NoAmmo, current
	end
	local tol = tolerance
	if not isFinite(tol) or tol < 0 or tol >= 1 then
		tol = 0
	end
	if now - current.LastFireAt < WeaponRules.interval(cfg) * (1 - tol) then
		return WeaponRules.Code.TooSoon, current
	end
	local fired = table.clone(current)
	fired.Bloom = math.min(cfg.MaxSpread, WeaponRules.currentBloom(cfg, current, now) + cfg.SpreadPerShot)
	fired.BloomAt = now
	fired.Mag = current.Mag - 1
	fired.LastFireAt = now
	return WeaponRules.Code.Ok, fired
end

-- 재장전 시작. 반환 (코드, 새 Slot).
function WeaponRules.startReload(cfg: WeaponCfg, slot: Slot, now: number): (string, Slot)
	if not isFinite(now) then
		return WeaponRules.Code.Invalid, slot
	end
	local current = WeaponRules.update(cfg, slot, now)
	if current.ReloadEndsAt ~= nil then
		return WeaponRules.Code.Reloading, current
	end
	if current.Mag >= cfg.MagazineSize then
		return WeaponRules.Code.Full, current
	end
	if current.Reserve <= 0 then
		return WeaponRules.Code.NoReserve, current
	end
	local started = table.clone(current)
	started.ReloadEndsAt = now + cfg.ReloadTime
	return WeaponRules.Code.Ok, started
end

-- 재장전 취소(무기 교체·사망). 재장전 중이 아니면 같은 값.
function WeaponRules.cancelReload(slot: Slot): Slot
	if slot.ReloadEndsAt == nil then
		return slot
	end
	local cancelled = table.clone(slot)
	cancelled.ReloadEndsAt = nil
	return cancelled
end

-- 장착: 재장전 취소 + ReadyAt = now + EquipTime. now 가 비정상이면 재장전 취소만 한다.
function WeaponRules.onEquip(cfg: WeaponCfg, slot: Slot, now: number): Slot
	local equipped = table.clone(WeaponRules.cancelReload(slot))
	if isFinite(now) then
		equipped.ReadyAt = now + cfg.EquipTime
	end
	return equipped
end

-- 재장전 진행률 0~1(재장전 중이 아니면 0). HUD 막대용.
function WeaponRules.reloadFraction(cfg: WeaponCfg, slot: Slot, now: number): number
	local endsAt = slot.ReloadEndsAt
	if endsAt == nil or not isFinite(now) then
		return 0
	end
	if cfg.ReloadTime <= 0 then
		return 1
	end
	return math.clamp(1 - (endsAt - now) / cfg.ReloadTime, 0, 1)
end

-- 탄창이 비었고 예비 탄이 있고 재장전 중이 아니면 true(Config.Combat.Loadout.AutoReloadWhenEmpty 일 때 서비스가 곧바로 startReload).
function WeaponRules.needsAutoReload(slot: Slot): boolean
	return slot.Mag <= 0 and slot.Reserve > 0 and slot.ReloadEndsAt == nil
end

return WeaponRules
