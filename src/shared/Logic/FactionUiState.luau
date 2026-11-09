--!strict
-- [순수] 진영 선택 UI 의 상태 계산(버튼 활성/비활성, 'n/상한' 문자열, 카운트다운 표기). 그리기는 클라이언트 View 가 한다.
-- 계약: docs/stages/stage-1.md §3.6. 문자열은 Config.Strings 테이블을 인자로 받는다(하드코딩 금지).
-- 서버 값은 표시용이다: 여기서 "누를 수 있음"으로 계산돼도 확정은 서버가 다시 검증한다.

local FactionUiState = {}

-- 서버가 방송하는 인원 집계(docs §6). Seq 는 서버가 변경마다 올리는 번호
export type Snapshot = {
	Seq: number,
	Counts: { [string]: number },
	Caps: { [string]: number },
}

export type Input = {
	Registry: { List: { string } }, -- Data/Factions
	Strings: any, -- Config.Strings
	Snapshot: Snapshot?, -- 아직 못 받았으면 nil
	MyFaction: string?, -- 내 Player Attribute Faction
	Phase: string?, -- 내 Player Attribute SpawnPhase (SpawnFlow.Phase 값)
	SpawnAt: number, -- 내 Player Attribute SpawnAt(서버 시간)
	Now: number, -- workspace:GetServerTimeNow()
	MenuOpen: boolean, -- 사용자가 '진영 변경' 으로 연 상태
}

export type ButtonModel = {
	Faction: string,
	Label: string, -- 진영 표시 이름
	Desc: string, -- 한 줄 설명
	CountText: string, -- "3/45" (스냅샷이 없으면 "-")
	Enabled: boolean, -- 누를 수 있는가
	IsCurrent: boolean, -- 내가 지금 이 진영인가
	IsFull: boolean,
	Hint: string, -- 현재 진영이면 CurrentMarker, 가득 차면 FullMarker, 아니면 ""
}

export type ViewModel = {
	MenuVisible: boolean, -- 선택 패널을 보이는가
	CanClose: boolean, -- 패널을 닫을 수 있는가(진영 선택 전에는 false)
	Title: string,
	ShowWarning: boolean, -- 전환 경고문을 보이는가(이미 진영이 있을 때)
	WarningText: string,
	Buttons: { ButtonModel }, -- Registry.List 순서
	ChangeButtonVisible: boolean, -- 작은 '진영 변경' 버튼: 진영이 있고 패널이 닫혀 있을 때
	ChangeButtonText: string,
	CountdownVisible: boolean,
	CountdownText: string,
}

-- 남은 시간을 올림해서 정수 초로 셀 때의 부동소수 허용오차. 14.0000001 같은 오차로 표시가 한 칸 튀지 않게 한다.
-- RespawnTimer.secondsLeft 와 같은 식이다(순수 모듈끼리는 require 할 수 없어서 직접 계산한다: 계약 §3.6).
local SECONDS_EPSILON = 1e-6

-- 카운트다운을 보여 주는 SpawnFlow 단계 → Strings.Countdown 의 키. 이 외의 단계(Alive, Spawning, Unselected)는 보여 주지 않는다.
local COUNTDOWN_KEYS: { [string]: string } = {
	Dead = "Respawn",
	Switching = "Switching",
	Joining = "Joining",
}

-- NaN 과 ±무한대를 제외한 숫자인가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Strings[section][key] 문자열을 안전하게 꺼낸다. 중간 표나 값이 없거나 문자열이 아니면 fallback.
-- 문자열 표가 불완전해도(Config 실수) 화면 전체가 오류로 멈추지 않게 한다. 누락은 스펙(정합 검사)이 잡는다.
local function lookup(strings: any, section: string, key: string, fallback: string): string
	if type(strings) ~= "table" then
		return fallback
	end
	local group = (strings :: { [string]: any })[section]
	if type(group) ~= "table" then
		return fallback
	end
	local value = (group :: { [string]: any })[key]
	if type(value) ~= "string" then
		return fallback
	end
	return value
end

-- 표시용 정수: 숫자가 아니거나 유한하지 않으면 0, 소수는 내린다
local function wholeNumber(value: any): number
	if not isFinite(value) then
		return 0
	end
	return math.floor(value :: number)
end

-- 서버 시각 기준 남은 시간을 올림한 정수 초(최소 0). RespawnTimer.secondsLeft 와 같은 값.
-- Attribute 가 아직 복제되지 않아 값이 비정상이어도(nil/NaN) 오류 없이 0 으로 본다(= 카운트다운 숨김).
local function secondsUntil(spawnAt: number, now: number): number
	if not isFinite(spawnAt) or not isFinite(now) then
		return 0
	end
	return math.max(0, math.ceil(math.max(0, spawnAt - now) - SECONDS_EPSILON))
end

-- { [문자열]: 유한한 숫자 } 형식(인원·상한 표)이면 그 복사본을, 아니면 nil 을 돌려준다. 검증과 복사를 한 번에 한다.
local function copyNumberMap(value: any): { [string]: number }?
	if type(value) ~= "table" then
		return nil
	end
	local copy: { [string]: number } = {}
	for key, entry in value :: { [any]: any } do
		if type(key) ~= "string" or not isFinite(entry) then
			return nil
		end
		copy[key] = entry
	end
	return copy
end

-- "3/45"
function FactionUiState.countText(count: number, cap: number): string
	return string.format("%d/%d", wholeNumber(count), wholeNumber(cap))
end

-- 새로 받은 집계(incoming: 네트워크에서 온 값이라 형식을 검증한다)를 현재 값과 합친다.
-- 형식이 올바르고 incoming.Seq 가 current.Seq 보다 클 때만 incoming 을 채택(낡은/중복 방송 무시). 아니면 current 를 그대로 돌려준다.
-- 채택할 때는 Seq/Counts/Caps 만 깊게 복사해 돌려준다: 이후 incoming 이 바뀌어도, 결과를 바꿔도 서로 영향이 없다.
function FactionUiState.mergeSnapshot(current: Snapshot?, incoming: any): Snapshot?
	if type(incoming) ~= "table" then
		return current
	end
	local fields = incoming :: { [string]: any }
	local seq = fields.Seq
	if not isFinite(seq) then
		return current
	end
	-- current 의 Seq 가 망가져 있으면(있을 수 없지만) 비교할 수 없으므로 새 값을 받는다.
	if current ~= nil and isFinite(current.Seq) and not (seq > current.Seq) then
		return current
	end
	local counts = copyNumberMap(fields.Counts)
	local caps = copyNumberMap(fields.Caps)
	if counts == nil or caps == nil then
		return current
	end
	return { Seq = seq, Counts = counts, Caps = caps }
end

-- 카운트다운 문자열. phase 가 Dead/Switching/Joining 이고 seconds > 0 일 때만 Strings.Countdown 형식, 아니면 ""
function FactionUiState.countdownText(strings: any, phase: string?, seconds: number): string
	if phase == nil or not isFinite(seconds) or seconds <= 0 then
		return ""
	end
	local key = COUNTDOWN_KEYS[phase]
	if key == nil then
		return ""
	end
	local template = lookup(strings, "Countdown", key, "")
	if template == "" then
		return ""
	end
	return string.format(template, seconds)
end

-- 서버 응답 코드(FactionRules.Code 또는 "Throttled") → 메시지. 알 수 없는 코드/nil 이면 ""
function FactionUiState.messageFor(strings: any, code: string?): string
	if code == nil then
		return ""
	end
	return lookup(strings, "SelectResult", code, "")
end

-- 화면 상태 전체 계산. 규칙은 docs/stages/stage-1.md §3.6 의 표를 따른다.
function FactionUiState.compute(input: Input): ViewModel
	local strings = input.Strings
	local myFaction = input.MyFaction
	local snapshot = input.Snapshot
	local menuOpen = input.MenuOpen == true

	-- 진영 선택 전에는 패널이 항상 열려 있다(접속 시 진영 선택 화면). 선택 후에는 '진영 변경' 으로 열었을 때만 보인다.
	local hasFaction = myFaction ~= nil
	local menuVisible = not hasFaction or menuOpen

	local buttons: { ButtonModel } = {}
	for _, faction in input.Registry.List do
		local isCurrent = faction == myFaction
		local button: ButtonModel = {
			Faction = faction,
			Label = lookup(strings, "Faction", faction, faction),
			Desc = lookup(strings, "FactionDesc", faction, ""),
			CountText = "-",
			Enabled = false,
			IsCurrent = isCurrent,
			IsFull = false,
			Hint = "",
		}
		-- 집계를 아직 못 받았거나 이 진영의 상한을 모르면 인원은 '-' 이고 누를 수 없다(서버가 어차피 다시 검증한다).
		local cap = if snapshot ~= nil then snapshot.Caps[faction] else nil
		if snapshot ~= nil and cap ~= nil then
			local count = snapshot.Counts[faction] or 0
			button.CountText = FactionUiState.countText(count, cap)
			button.IsFull = count >= cap
			button.Enabled = not isCurrent and not button.IsFull
		end
		if isCurrent then
			button.Hint = lookup(strings, "FactionSelect", "CurrentMarker", "")
		elseif button.IsFull then
			button.Hint = lookup(strings, "FactionSelect", "FullMarker", "")
		end
		table.insert(buttons, button)
	end

	-- 카운트다운은 단계(Phase)를 아는 동안에만. 살아 있거나 남은 시간이 0 이면 문자열이 비어 숨겨진다.
	local countdown = ""
	if input.Phase ~= nil then
		countdown = FactionUiState.countdownText(strings, input.Phase, secondsUntil(input.SpawnAt, input.Now))
	end

	return {
		MenuVisible = menuVisible,
		CanClose = hasFaction,
		Title = lookup(strings, "FactionSelect", "Title", ""),
		ShowWarning = hasFaction and menuVisible,
		WarningText = lookup(strings, "FactionSelect", "SwitchWarning", ""),
		Buttons = buttons,
		ChangeButtonVisible = hasFaction and not menuOpen,
		ChangeButtonText = lookup(strings, "FactionSelect", "ChangeButton", ""),
		CountdownVisible = countdown ~= "",
		CountdownText = countdown,
	}
end

return FactionUiState
