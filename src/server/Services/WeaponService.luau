--!strict
-- [서버 서비스 · Priority 55] WeaponService: 무기 로드아웃 소유·탄약 확정·장착/재장전 리모트·손에 붙는 무기 외형·상태 스냅샷.
-- 계약: docs/stages/stage-4.md §3.6, §6, §7 (D-083, D-085, D-088).
--
-- 이 파일은 얇은 연결부다. 규칙은 전부 순수 모듈이 한다: 슬롯 상태 기계 = Logic/WeaponRules, 소지품 목록 = Logic/Loadout.
-- 여기서는 Roblox 이벤트(스폰·사망·진영·구매·리모트·Heartbeat) ↔ 순수 규칙 호출 + 결과 적용(Attribute·모델·리모트·시그널)만 한다.
--
-- [핵심 불변식]
--   - 탄약은 서버만 확정한다. 클라이언트는 슬롯 번호만 보내고(발사는 CombatService 가 tryConsumeShot 으로 확정), 스냅샷으로 정정된다.
--   - 모든 요청 처리는 시작할 때 "재장전 완료 반영(WeaponRules.update)"을 먼저 적용한다(Heartbeat 간격만큼 늦지 않게).
--   - 사망·진영 전환에서는 출처와 상관없이 모든 소지품을 지운다(사양: 파밍한 것은 잃으면 사라진다. 해금한 것은 다음 스폰에 다시 받는다).
--   - 서비스끼리 require 하지 않는다: SpawnService·FactionService·ShopService·DataService 는 ctx.Services 로 받고, 없으면(시험 세계) 건너뛴다.
--   - 무기 외형 모델은 CanQuery=false 라서 다른 사람의 총이 탄을 막지 않는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local WeaponData = require(Shared:WaitForChild("EquipmentData")).Rifles
local Loadout = require(Shared:WaitForChild("Logic"):WaitForChild("Loadout"))
local WeaponRules = require(Shared:WaitForChild("Logic"):WaitForChild("WeaponRules"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 리모트로 보내는 슬롯 한 칸(읽기 전용 복사)
export type SlotView = {
	WeaponId: string,
	Source: string,
	Mag: number,
	Reserve: number,
	ReloadEndsAt: number?,
}

export type LoadoutView = {
	Equipped: number?,
	Slots: { SlotView },
}

export type Snapshot = {
	Seq: number,
	LastFireSeq: number,
	Equipped: number?,
	Slots: { SlotView },
	ServerTime: number,
}

export type ShotInfo = {
	WeaponId: string,
	Cfg: WeaponRules.WeaponCfg,
	Bloom: number,
	Before: WeaponRules.Slot, -- 이 발사 직전의 슬롯(재장전 완료 반영 뒤). 투사체를 못 만들 때 refundShot 이 되돌린다(D-398)
}

type Record = {
	State: Loadout.State,
	MilitaryRifle: string?,
	Alive: boolean,
	Faction: string?,
	Character: Model?,
	LastFireSeq: number,
	SnapshotSeq: number,
	Dirty: boolean,
	LastSentAt: number,
	Held: Model?,
	Janitor: Janitor.Janitor, -- 캐릭터 하나의 수명 동안 유지되는 연결
}

local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local EquipmentGrip = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentGrip"))

local WeaponService = {}
WeaponService.Name = "WeaponService"
WeaponService.Priority = 55

-- 소지품이 바뀔 때(프로필 갱신 뒤가 아니라 상태·외형 갱신이 끝난 뒤) 알린다. 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   :Connect(function(player: Player, reason: string) end)   reason ∈ "Spawn" | "Give" | "Remove" | "Equip" | "Cleared"
WeaponService.LoadoutChanged = Signal.new()

local REASON_SPAWN = "Spawn"
local REASON_GIVE = "Give"
local REASON_REMOVE = "Remove"
local REASON_EQUIP = "Equip"
local REASON_CLEARED = "Cleared"

-- tryConsumeShot 이 WeaponRules.Code 말고 돌려주는 코드
local CODE_NOT_ALIVE = "NotAlive"
local CODE_NOT_OWNED = "NotOwned"
local CODE_NOT_EQUIPPED = "NotEquipped"
local CODE_INVALID = "Invalid"

local HELD_MODEL_NAME = Names.Child.HeldWeapon
local RIG_R6 = "R6"
local RIG_R15 = "R15"
local RIG_ROOT = "Root"
local R6_HAND_PART = "Right Arm"
local R15_HAND_PART = "RightHand"
local ROOT_PART = "HumanoidRootPart"

local records: { [Player]: Record } = {}
local serviceJanitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local tickElapsed = 0

-- Init 에서 채운다(없을 수 있다: 시험 세계)
local factionService: any = nil
local shopService: any = nil
local dataService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function weaponCfg(weaponId: string): WeaponRules.WeaponCfg
	return Config.Weapons[weaponId]
end

local function newRecord(): Record
	return {
		State = Loadout.newState(),
		Alive = false,
		Faction = nil,
		Character = nil,
		LastFireSeq = 0,
		SnapshotSeq = 0,
		Dirty = false,
		LastSentAt = -math.huge,
		Held = nil,
		Janitor = Janitor.new(),
	}
end

local function ensureRecord(player: Player): Record
	local record = records[player]
	if record == nil then
		record = newRecord()
		records[player] = record
	end
	return record
end

-- 값이 접속 중인 Player 인가(가짜 Instance 도 같은 방식으로 판별하려고 typeof 로 가른다)
local function isPlayer(value: any): boolean
	if typeof(value) ~= "Instance" then
		return false
	end
	local instance = value :: Instance
	return instance:IsA("Player")
end

----------------------------------------------------------------------
-- 슬롯 보조
----------------------------------------------------------------------

-- 재장전 완료를 반영한다(모든 슬롯). 바뀐 것이 있으면 Dirty.
local function settle(record: Record, now: number)
	for _, entry in record.State.Entries do
		local updated = WeaponRules.update(weaponCfg(entry.WeaponId), entry.Slot, now)
		if updated ~= entry.Slot then
			entry.Slot = updated
			record.Dirty = true
		end
	end
end

local function makeSlotFactory(now: number): (weaponId: string) -> any
	return function(weaponId: string): any
		return WeaponRules.newSlot(weaponCfg(weaponId), weaponId, now)
	end
end

-- 장착 중인 항목의 무기 ID(없으면 nil)
local function equippedId(record: Record): string?
	local entry = Loadout.equipped(record.State)
	if entry == nil then
		return nil
	end
	return entry.WeaponId
end

-- 장착한 슬롯에 장착 대기(EquipTime)를 건다. 재장전은 취소된다(WeaponRules.onEquip).
local function applyOnEquip(record: Record, now: number)
	local entry = Loadout.equipped(record.State)
	if entry ~= nil then
		entry.Slot = WeaponRules.onEquip(weaponCfg(entry.WeaponId), entry.Slot, now)
	end
end

----------------------------------------------------------------------
-- 손에 붙는 무기 외형
----------------------------------------------------------------------

local function destroyHeld(record: Record)
	local held = record.Held
	record.Held = nil
	if held ~= nil then
		held:Destroy()
	end
end

-- 모델의 모든 BasePart 를 "총이 탄·충돌·물리에 끼어들지 않게" 설정한다.
local function configureHeldParts(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			local part = descendant :: BasePart
			part.Anchored = false
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.Massless = true
		end
	end
end

-- 모델에서 붙일 기준 파트를 정한다: PrimaryPart, 없으면 처음 찾은 BasePart(실제 모델이 PrimaryPart 를 안 정했을 때).
local function primaryPartOf(model: Model): BasePart?
	local primary = model.PrimaryPart
	if primary ~= nil then
		return primary
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			model.PrimaryPart = descendant :: BasePart
			return descendant :: BasePart
		end
	end
	return nil
end

-- 장착 무기에 맞게 Character Attribute 와 손의 모델을 갱신한다(이전 모델은 Destroy).
local function refreshHeld(record: Record)
	destroyHeld(record)
	local character = record.Character
	local weaponId = equippedId(record)
	if character ~= nil then
		character:SetAttribute(Names.Attr.EquippedWeapon, weaponId) -- nil 이면 지워진다
	end
	if character == nil or weaponId == nil then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		Log.warn("Weapon", "%s: 캐릭터에 Humanoid 가 없어 무기 외형을 붙이지 않는다", character.Name)
		return
	end

	-- 붙일 파트: R15 RightHand / R6 Right Arm / 없으면 HumanoidRootPart
	local rigKey = if humanoid.RigType == Enum.HumanoidRigType.R6 then RIG_R6 else RIG_R15
	local handName = if rigKey == RIG_R6 then R6_HAND_PART else R15_HAND_PART
	local anchorPart = character:FindFirstChild(handName)
	local offsetKey = rigKey
	if anchorPart == nil or not anchorPart:IsA("BasePart") then
		anchorPart = character:FindFirstChild(ROOT_PART)
		offsetKey = RIG_ROOT
	end
	if anchorPart == nil or not anchorPart:IsA("BasePart") then
		Log.warn("Weapon", "%s: 무기를 붙일 파트가 없다(%s, %s)", character.Name, handName, ROOT_PART)
		return
	end
	local anchor = anchorPart :: BasePart

	local info = WeaponData.Info[weaponId]
	local assetId = info.AssetId
	if record.Faction == Names.Faction.Military and weaponId == "Wpn_Rifle_T1" then
		assetId = Config.Combat.Loadout.DefaultMilitaryRifleAppearance
	end
	local model = ModelFactory.create(assetId)
	model:SetAttribute("AssetId", info.AssetId)
	model.Name = HELD_MODEL_NAME
	configureHeldParts(model)
	local primary = primaryPartOf(model)
	if primary == nil then
		Log.warn("Weapon", "%s: 무기 모델에 파트가 없다", weaponId)
		model:Destroy()
		return
	end

	local offset: { number } = Config.Combat.HeldOffset[offsetKey]
	local pose = Config.WeaponPose
	local poseSpec = pose and pose.Enabled and pose.ByClass[info.Class]
	local torso = character:FindFirstChild(if rigKey == RIG_R6 then "Torso" else "UpperTorso")
	if poseSpec and torso and torso:IsA("BasePart") then
		anchor = torso
		offset = poseSpec.Grip
		model:SetAttribute("WeaponPoseClass", info.Class)
	end
	model:PivotTo(anchor.CFrame * CFrame.new(offset[1], offset[2], offset[3]) * EquipmentGrip.offset(model))
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = primary
	weld.Parent = primary
	model.Parent = character -- Parent 는 마지막(붙이기를 다 끝낸 뒤 복제한다)
	record.Held = model
end

----------------------------------------------------------------------
-- 스냅샷
----------------------------------------------------------------------

local function slotViews(record: Record): { SlotView }
	local views: { SlotView } = {}
	for _, entry in record.State.Entries do
		local slot: WeaponRules.Slot = entry.Slot
		table.insert(views, {
			WeaponId = entry.WeaponId,
			Source = entry.Source,
			Mag = slot.Mag,
			Reserve = slot.Reserve,
			ReloadEndsAt = slot.ReloadEndsAt,
		})
	end
	return views
end

local function buildSnapshot(record: Record, now: number): Snapshot
	return {
		Seq = record.SnapshotSeq,
		LastFireSeq = record.LastFireSeq,
		Equipped = record.State.Equipped,
		Slots = if record.Alive then slotViews(record) else {},
		ServerTime = now,
	}
end

-- 변경이 있고 StateSendInterval 이상 지났으면 본인에게 보낸다. 살아 있지 않게 된 플레이어에게는 빈 Slots 를 한 번 보낸다(Dirty 가 그 신호).
local function sendIfDue(player: Player, record: Record, now: number)
	if not record.Dirty or now - record.LastSentAt < Config.Combat.StateSendInterval then
		return
	end
	record.Dirty = false
	record.LastSentAt = now
	record.SnapshotSeq += 1
	Net.fireClient(Names.Remote.CombatState, player, buildSnapshot(record, now))
end

----------------------------------------------------------------------
-- 소지품을 비우는 정리(사망·진영 전환·캐릭터 파괴)
----------------------------------------------------------------------

-- 모든 소지품·모델을 지운다. LastFireSeq 는 유지한다(리스폰 뒤에도 단조). 이미 비어 있고 살아 있지도 않으면 아무것도 하지 않는다.
local function clearAll(player: Player, record: Record, reason: string)
	local wasActive = record.Alive or #record.State.Entries > 0 or record.Held ~= nil
	record.Janitor:Cleanup()
	destroyHeld(record)
	local character = record.Character
	if character ~= nil then
		character:SetAttribute(Names.Attr.EquippedWeapon, nil)
	end
	record.State = Loadout.newState()
	record.Alive = false
	record.Character = nil
	record.Faction = nil
	if wasActive then
		record.Dirty = true -- 빈 스냅샷을 한 번 보낸다
		WeaponService.LoadoutChanged:Fire(player, reason)
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 지금 소지품(읽기 전용 복사). 살아 있지 않으면 nil.
function WeaponService.getLoadout(player: Player): LoadoutView?
	local record = records[player]
	if record == nil or not record.Alive then
		return nil
	end
	settle(record, serverNow())
	return { Equipped = record.State.Equipped, Slots = slotViews(record) }
end

function WeaponService.getEquippedWeaponId(player: Player): string?
	local record = records[player]
	if record == nil or not record.Alive then
		return nil
	end
	return equippedId(record)
end

-- 무기를 지급한다(파밍 10단계·구매 즉시 지급 내부). 반환 (성공 여부, 코드). 코드 = Loadout.Code 또는 "NotAlive" | "Invalid"(인자 형식).
function WeaponService.giveWeapon(player: Player, weaponId: any, source: any): (boolean, string)
	if not isPlayer(player) or type(weaponId) ~= "string" or type(source) ~= "string" then
		return false, CODE_INVALID
	end
	local record = records[player]
	if record == nil or not record.Alive then
		return false, CODE_NOT_ALIVE
	end
	local now = serverNow()
	settle(record, now)
	local before = record.State.Equipped
	local code = Loadout.give(Config.Combat, WeaponData, record.State, weaponId, source, makeSlotFactory(now))
	if code ~= Loadout.Code.Ok then
		return false, code
	end
	if before == nil then
		-- 첫 무기를 얻어 바로 든다(Loadout.give 가 장착으로 정했다)
		applyOnEquip(record, now)
		refreshHeld(record)
	end
	record.Dirty = true
	WeaponService.LoadoutChanged:Fire(player, REASON_GIVE)
	return true, code
end

-- Farmed 출처를 모두 지운다(지운 수). 장착 무기가 지워져 다른 무기를 들게 되면 외형도 갱신한다.
function WeaponService.clearFarmed(player: Player): number
	local record = records[player]
	if record == nil or not record.Alive then
		return 0
	end
	local now = serverNow()
	settle(record, now)
	local beforeId = equippedId(record)
	local removed = Loadout.removeBySource(record.State, Names.WeaponSource.Farmed)
	if removed == 0 then
		return 0
	end
	if equippedId(record) ~= beforeId then
		applyOnEquip(record, now)
		refreshHeld(record)
	end
	record.Dirty = true
	WeaponService.LoadoutChanged:Fire(player, REASON_REMOVE)
	return removed
end

-- CombatService 전용: 발사 번호 단조 확인. seq 가 직전보다 크고 차이가 MaxFireSeqGap 이하면 기록하고 true.
function WeaponService.noteFireSeq(player: Player, seq: number): boolean
	local record = records[player]
	if record == nil or type(seq) ~= "number" or seq ~= seq then
		return false
	end
	if seq <= record.LastFireSeq or seq - record.LastFireSeq > Config.Combat.MaxFireSeqGap then
		return false
	end
	record.LastFireSeq = seq
	record.Dirty = true -- 거절돼도 클라이언트가 예측을 정정할 수 있게 스냅샷을 보낸다
	return true
end

-- CombatService 전용: 보유·장착·WeaponRules.tryFire. Ok 이면 탄 소모·LastFireAt 확정, 탄이 0 이 되면(AutoReloadWhenEmpty) 곧바로 재장전 시작.
-- 코드 = WeaponRules.Code 또는 "NotAlive" | "NotOwned"(그 슬롯이 없다) | "NotEquipped"(장착 중이 아니다) | "Invalid".
function WeaponService.tryConsumeShot(player: Player, slot: number, now: number): (string, ShotInfo?)
	local record = records[player]
	if record == nil or not record.Alive then
		return CODE_NOT_ALIVE, nil
	end
	if type(slot) ~= "number" or slot ~= math.floor(slot) then
		return CODE_INVALID, nil
	end
	local entry = record.State.Entries[slot]
	if entry == nil then
		return CODE_NOT_OWNED, nil
	end
	if record.State.Equipped ~= slot then
		return CODE_NOT_EQUIPPED, nil
	end

	local cfg = weaponCfg(entry.WeaponId)
	local before: WeaponRules.Slot = entry.Slot
	local bloom = WeaponRules.currentBloom(cfg, before, now)
	local code, after = WeaponRules.tryFire(cfg, before, now, Config.Combat.FireIntervalTolerance)
	if after ~= before then
		entry.Slot = after -- 실패해도 재장전 완료 같은 시간 경과는 반영된다
		record.Dirty = true
	end
	if code ~= WeaponRules.Code.Ok then
		return code, nil
	end

	if Config.Combat.Loadout.AutoReloadWhenEmpty and WeaponRules.needsAutoReload(after) then
		local _, reloading = WeaponRules.startReload(cfg, after, now)
		entry.Slot = reloading
	end
	record.Dirty = true
	return WeaponRules.Code.Ok, { WeaponId = entry.WeaponId, Cfg = cfg, Bloom = bloom, Before = before }
end

-- CombatService 전용(D-398): tryConsumeShot 으로 탄을 쓴 뒤 투사체를 만들지 못했을 때(동시 투사체 상한 등) 그 발사를 없던 일로 되돌린다 — 탄창·재장전·발사 간격이 발사 직전 상태가 된다.
-- 같은 슬롯에 같은 무기를 아직 장착 중일 때만 되돌리고(그 사이 무기를 바꿨거나 죽었으면 아무것도 하지 않는다), 되돌렸는지 돌려준다.
function WeaponService.refundShot(player: Player, slot: number, shot: ShotInfo): boolean
	local record = records[player]
	if record == nil or not record.Alive or type(slot) ~= "number" or type(shot) ~= "table" then
		return false
	end
	local entry = record.State.Entries[slot]
	if entry == nil or entry.WeaponId ~= shot.WeaponId or record.State.Equipped ~= slot then
		return false
	end
	entry.Slot = shot.Before
	record.Dirty = true
	return true
end

-- 리모트로 보내는 것과 같은 값. 살아 있지 않으면 nil.
function WeaponService.getSnapshot(player: Player): Snapshot?
	local record = records[player]
	if record == nil or not record.Alive then
		return nil
	end
	local now = serverNow()
	settle(record, now)
	return buildSnapshot(record, now)
end

----------------------------------------------------------------------
-- 이벤트 처리
----------------------------------------------------------------------

local function savedMilitaryRifle(player: Player): string?
	if not dataService then
		return nil
	end
	local ok, id = dataService.query(player, function(profile)
		return profile.SelectedMilitaryRifle
	end)
	local info = if ok and type(id) == "string" then WeaponData.Info[id] else nil
	if
		info
		and info.Faction == Names.Faction.Military
		and info.Class == "Rifle"
		and shopService
		and shopService.isUnlocked(player, id)
	then
		return id
	end
	return nil
end

-- 군대의 휴대 무기 상품 중 소총(Class "Rifle")은 기본 지급 슬롯을 바꿔 끼우고(selectMilitaryRifle), 그 밖의 무기(휴대용 로켓 발사기, D-398)는 상점에서 해금하면 별도 슬롯으로 받는다.
local function isMilitaryExtraWeapon(info: any): boolean
	return type(info) == "table"
		and info.Faction == Names.Faction.Military
		and info.ItemId ~= nil
		and info.Class ~= "Rifle"
end

-- 상품 ID 가 군대의 '별도 슬롯' 무기 상품인가
local function isMilitaryExtraItem(itemId: any): boolean
	for _, weaponId in WeaponData.List do
		local info = WeaponData.Info[weaponId]
		if info.ItemId == itemId then
			return isMilitaryExtraWeapon(info)
		end
	end
	return false
end

local function onCharacterSpawned(player: Player, character: Model, faction: string)
	-- 낡은 호출(그 사이 다른 캐릭터로 바뀌었거나 플레이어가 나갔다)은 무시한다
	if player.Parent ~= Players or typeof(character) ~= "Instance" or player.Character ~= character then
		return
	end
	local record = ensureRecord(player)
	record.Janitor:Cleanup()
	destroyHeld(record)

	local now = serverNow()
	record.Character = character
	local disguised = character:GetAttribute(Names.Attr.KaijuDisguised) == true
	if disguised then
		faction = Names.Faction.Civilian
	end
	record.Faction = faction
	record.Alive = true
	record.State = Loadout.rebuild(Config.Combat, WeaponData, faction, function(itemId: string): boolean
		if disguised then
			return true
		end
		-- 군대는 장비 소총(바꿔 끼우는 슬롯)을 여기서 받지 않고, 해금한 별도 슬롯 무기(로켓 발사기 D-398)만 받는다
		if shopService == nil or (faction == Names.Faction.Military and not isMilitaryExtraItem(itemId)) then
			return false
		end
		local ok, unlocked = pcall(shopService.isUnlocked, player, itemId)
		return ok and unlocked == true
	end, makeSlotFactory(now))
	local selected = savedMilitaryRifle(player)
	record.MilitaryRifle = selected
	if
		faction == Names.Faction.Military
		and selected ~= nil
		and shopService ~= nil
		and shopService.isUnlocked(player, selected)
		and record.State.Entries[1] ~= nil
	then
		record.State.Entries[1].WeaponId = selected
		record.State.Entries[1].Source = Names.WeaponSource.Unlocked
	end
	applyOnEquip(record, now)
	refreshHeld(record)
	record.Dirty = true

	-- 캐릭터가 사라지면(진영 전환·이탈·5단계 제거) 소지품도 정리한다
	record.Janitor:Add(character.Destroying:Connect(function()
		if record.Character == character then
			clearAll(player, record, REASON_CLEARED)
		end
	end))
	WeaponService.LoadoutChanged:Fire(player, REASON_SPAWN)
end

local function onCharacterDied(player: Player, character: Model, _faction: string?)
	local record = records[player]
	if record == nil or record.Character ~= character then
		return -- 이미 정리했거나 낡은 사건
	end
	clearAll(player, record, REASON_CLEARED)
end

local function onFactionChanged(player: Player, _newFaction: string?, _oldFaction: string?, reason: string)
	if reason ~= "Switch" and reason ~= "Left" then
		return
	end
	local record = records[player]
	if record == nil then
		return
	end
	clearAll(player, record, REASON_CLEARED)
end

-- 상점 상품 ID 에 연결된 무기 ID(없으면 nil)
local function weaponIdForItem(itemId: any): string?
	for _, weaponId in WeaponData.List do
		if WeaponData.Info[weaponId].ItemId == itemId then
			return weaponId
		end
	end
	return nil
end

local function currentFactionOf(player: Player, record: Record): string?
	if factionService ~= nil then
		return factionService.getFaction(player)
	end
	return record.Faction
end

-- 군 소총은 같은 지급 슬롯의 탄약·발사 간격을 공유한다. 장착을 바꿔도 재장전되지 않는다.
local function selectMilitaryRifle(player: Player, weaponId: any): boolean
	local record = records[player]
	local info = if type(weaponId) == "string" then WeaponData.Info[weaponId] else nil
	if
		record == nil
		or not record.Alive
		or player.Parent ~= Players
		or currentFactionOf(player, record) ~= Names.Faction.Military
		or info == nil
		or info.Faction ~= Names.Faction.Military
		or info.Class ~= "Rifle"
		or shopService == nil
		or not shopService.isUnlocked(player, weaponId)
	then
		return false
	end
	for index, entry in record.State.Entries do
		if WeaponData.Info[entry.WeaponId].Class == "Rifle" then
			if not dataService then
				return false
			end
			local saved = dataService.mutate(player, function(profile)
				return ProfileSchema.selectMilitaryRifle(profile, weaponId)
			end, { Reason = "RifleSelection", Priority = true, Transactional = true })
			if not saved then
				return false
			end
			record.MilitaryRifle = weaponId
			if entry.WeaponId ~= weaponId or record.State.Equipped ~= index then
				entry.WeaponId = weaponId
				entry.Source = Names.WeaponSource.Unlocked
				record.State.Equipped = index
				applyOnEquip(record, serverNow())
				refreshHeld(record)
				record.Dirty = true
				WeaponService.LoadoutChanged:Fire(player, REASON_EQUIP)
			end
			return true
		end
	end
	return false
end

-- 구매 즉시 지급: 살아 있고 그 진영 상품이면 바로 소지품에 넣는다(Unlocked).
local function onUnlockChanged(player: Player, itemId: any)
	if not Config.Combat.Loadout.GiveOnUnlock then
		return
	end
	local record = records[player]
	if record == nil or not record.Alive then
		return
	end
	local weaponId = weaponIdForItem(itemId)
	if weaponId == nil or WeaponData.Info[weaponId].Faction ~= currentFactionOf(player, record) then
		return
	end
	local info = WeaponData.Info[weaponId]
	if info.Faction == Names.Faction.Military and not isMilitaryExtraWeapon(info) then
		selectMilitaryRifle(player, weaponId)
		return
	end
	WeaponService.giveWeapon(player, weaponId, Names.WeaponSource.Unlocked)
end

-- 프로필이 늦게 로드되면(이미 스폰한 뒤): 해금한 무기를 보충한다(이미 가진 것은 건너뛴다).
local function onProfileLoaded(player: Player, _info: any)
	local record = records[player]
	if record == nil or not record.Alive or shopService == nil then
		return
	end
	local faction = currentFactionOf(player, record)
	if faction == Names.Faction.Military then
		record.MilitaryRifle = savedMilitaryRifle(player)
		if record.MilitaryRifle ~= nil then
			selectMilitaryRifle(player, record.MilitaryRifle)
		end
		-- 해금한 별도 슬롯 무기(로켓 발사기 D-398)도 보충한다(이미 가진 것은 giveWeapon 이 건너뛴다)
		for _, weaponId in WeaponData.List do
			local info = WeaponData.Info[weaponId]
			if isMilitaryExtraWeapon(info) then
				local ok, unlocked = pcall(shopService.isUnlocked, player, info.ItemId)
				if ok and unlocked == true then
					WeaponService.giveWeapon(player, weaponId, Names.WeaponSource.Unlocked)
				end
			end
		end
		return
	end
	for _, weaponId in WeaponData.List do
		local info = WeaponData.Info[weaponId]
		if info.ItemId ~= nil and info.Faction == faction then
			local ok, unlocked = pcall(shopService.isUnlocked, player, info.ItemId)
			if ok and unlocked == true then
				WeaponService.giveWeapon(player, weaponId, Names.WeaponSource.Unlocked)
			end
		end
	end
end

local function onPlayerAdded(player: Player)
	ensureRecord(player)
end

local function onPlayerRemoving(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	records[player] = nil
	record.Janitor:Cleanup()
	destroyHeld(record)
end

-- Heartbeat 한 곳: 재장전 완료 반영 + 상태 전송(WeaponTickInterval 마다)
local function onHeartbeat(deltaTime: number)
	tickElapsed += deltaTime
	if tickElapsed < Config.Combat.WeaponTickInterval then
		return
	end
	tickElapsed = 0
	local now = serverNow()
	for player, record in records do
		if record.Alive then
			settle(record, now)
		end
		sendIfDue(player, record, now)
	end
end

----------------------------------------------------------------------
-- 리모트
----------------------------------------------------------------------

-- Combat.Equip (RemoteEvent, C→S). 실제 슬롯 번호 또는 맨손 요청 0.
local function handleEquip(player: Player, slot: any)
	local record = records[player]
	if record == nil or not record.Alive or player.Parent ~= Players then
		return
	end
	local now = serverNow()
	settle(record, now)
	local previous = record.State.Equipped
	if previous == slot or (slot == 0 and previous == nil) then
		return
	end
	if slot == 0 then
		record.State.Equipped = nil
	elseif Loadout.equip(record.State, slot) ~= Loadout.Code.Ok then
		return -- 없는 슬롯(상태는 그대로)
	end
	if previous ~= nil then
		local entry = record.State.Entries[previous]
		if entry ~= nil then
			entry.Slot = WeaponRules.cancelReload(entry.Slot)
		end
	end
	applyOnEquip(record, now)
	refreshHeld(record)
	record.Dirty = true
	WeaponService.LoadoutChanged:Fire(player, REASON_EQUIP)
end

-- Combat.Reload (RemoteEvent, C→S). 장착 중인 슬롯 번호와 같을 때만 재장전을 시작한다.
local function handleReload(player: Player, slot: any)
	local record = records[player]
	if record == nil or not record.Alive or player.Parent ~= Players then
		return
	end
	local now = serverNow()
	settle(record, now)
	if record.State.Equipped ~= slot then
		return
	end
	local entry = Loadout.equipped(record.State)
	if entry == nil then
		return
	end
	local code, updated = WeaponRules.startReload(weaponCfg(entry.WeaponId), entry.Slot, now)
	if code == WeaponRules.Code.Ok then
		entry.Slot = updated
		record.Dirty = true
	end
end

-- Combat.GetState (RemoteFunction, C→S). 접속·스폰 직후 한 번 받아 간다. 살아 있지 않으면 nil.
-- 받아 간 값이 이후 이벤트보다 새 것으로 취급되도록 Seq 를 새로 매긴다.
local function handleGetState(player: Player): Snapshot?
	local record = records[player]
	if record == nil or not record.Alive then
		return nil
	end
	local now = serverNow()
	settle(record, now)
	record.SnapshotSeq += 1
	record.Dirty = false
	record.LastSentAt = now
	return buildSnapshot(record, now)
end

local function validateSlot(slot: any): boolean
	return Validate.integer(slot, 1, Config.Combat.MaxSlots)
end

function WeaponService.Init(ctx: Context)
	local spawnService = ctx.Services.SpawnService
	factionService = ctx.Services.FactionService
	shopService = ctx.Services.ShopService
	dataService = ctx.Services.DataService

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.CombatState)
	Net.onServerEvent(Names.Remote.CombatEquip, handleEquip, function(slot: any): boolean
		return slot == 0 or validateSlot(slot)
	end)
	Net.onServerEvent(Names.Remote.CombatReload, handleReload, validateSlot)
	Net.onServerInvoke(Names.Remote.CombatGetState, handleGetState)
	Net.onServerInvoke(Names.Remote.EquipmentRifle, selectMilitaryRifle)

	serviceJanitor:Cleanup()
	for _, record in records do
		record.Janitor:Cleanup()
	end
	if spawnService ~= nil then
		serviceJanitor:Add(spawnService.CharacterSpawned:Connect(onCharacterSpawned))
		serviceJanitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))
	end
	if factionService ~= nil then
		serviceJanitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	end
	if shopService ~= nil and shopService.UnlockChanged ~= nil then
		serviceJanitor:Add(shopService.UnlockChanged:Connect(onUnlockChanged))
	end
	if dataService ~= nil and dataService.ProfileLoaded ~= nil then
		serviceJanitor:Add(dataService.ProfileLoaded:Connect(onProfileLoaded))
	end
	serviceJanitor:Add(Players.PlayerAdded:Connect(onPlayerAdded))
	serviceJanitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	serviceJanitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 record 를 만든다
	for _, player in Players:GetPlayers() do
		ensureRecord(player)
	end
end

return WeaponService
