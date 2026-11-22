--!strict
-- [순수] 민간인 정제소 창·소환 탭의 상태·문구·배치(D-403). 클라이언트 RefineryController·Ui/RefineryView 가 쓴다. 서버 값은 표시용이다(기부·북마크·소환 판정은 서버 RefineryService).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 화면 크기는 'UIScale 적용 전 px'(다른 View 와 같은 규약). 설정 오류(Strings 키 누락·Config 값 비유한)는 error, 외부 값(서버 페이로드)은 오류 없이 nil/안전하게.
--
-- ■ Snapshot = { Seq, ServerTime, Refineries = { { Id, X, Y, Z, HpRatio, UnlockedCount, Saved, Last, Near } }, Detail = { Id, Near, HpRatio, Rows = { { VehicleId, Unlocked, Target, Total, DonorCount, Donors = { { Name, Amount, Mine } }, SummonFee } } }?,
--     Bookmarks = { { Id, Saved, Last, Unlocked = { { VehicleId, SummonFee } } } }, CooldownEndsAt, MaxBookmarks } — 서버 Refinery.GetState 응답.
-- ■ parseSnapshot(clientCfg, payload) → Snapshot?: 모양이 틀리거나 값이 유한하지 않으면 nil(새 표를 돌려준다 — 원본을 그대로 쓰지 않는다). Id·차량 Id 는 길이 1..clientCfg.MaxIdLength 문자열. acceptSnapshot(lastSeq, seq) → boolean.
-- ■ windowCompute(input) → WindowViewModel: 정제소 창(해금 목록·모금·기부·소환). input = { Snapshot, RefineryId, Registry(Data/Vehicles — Info[id].Group), Strings(Config.Strings 전체), Cfg(Config.Refinery), Step(선택한 기부 금액), Now(서버 시각),
--     Result = { Code, Ok, At }?, ResultClearSeconds }.
--     Rows = 묶음 머리글(Kind "Header") + 차량 줄(Kind "Vehicle": VehicleId·Name·StatusText·Percent(0~100)·Unlocked·Action("Donate"|"Summon")·ButtonText·ButtonEnabled) — 서버 Detail.Rows 순서(묶음 순서 → 레지스트리 순서).
--     기부 버튼 = 곁(Detail.Near)이고 아직 해금되지 않았을 때 켜짐, 글자 = format(DonateButton, 선택 금액). 소환 버튼 = 해금됐고 (곁이거나 북마크한 정제소)이고 쿨다운이 끝났을 때 켜짐, 글자 = format(SummonButton, 소환비) 또는 format(Cooldown, 남은 초).
--     StepRows = Cfg.Unlock.DonationSteps 마다 { Amount, Text(쉼표), Selected }. BookmarkText = 북마크했으면 BookmarkRemove 아니면 BookmarkAdd, BookmarkEnabled = 북마크했거나(해제는 어디서든) 곁일 때.
-- ■ bookmarksCompute(input) → BookmarksViewModel: 소환 탭(북마크한 정제소별 해금 차량). input = { Snapshot, Strings, Now, Result, ResultClearSeconds }. Rows = 정제소 구역(Kind "Section": RefineryId·Text·ButtonText(직접 북마크만 해제 버튼)) →
--     차량 줄(Kind "Vehicle": RefineryId·VehicleId·Name·StatusText(소환비)·ButtonText·ButtonEnabled) / 비어 있으면 Kind "Empty".
-- ■ resultMessage(strings, code) → (문구, 오류인가). "Ok" → (Window 가 아니라 Results.Ok, false), 모르는 코드 → Results.Error.
-- ■ toastText(strings, payload, nameOf) → string?: Refinery.Changed 페이로드 → 모든 민간인에게 보일 알림 문구(없으면 nil). nameOf(차량 Id) = 표시 이름.
-- ■ panelRect(ui, screen, rowCount) → Rect: 창 자리. 화면 가운데. 폭 = max(0, min(PanelWidth, screen.w - 2 × Padding)), 높이 = max(0, min(내용 높이, screen.h × PanelMaxHeightScale)).
-- ■ tabRects(garageUi, modUi, panel) → { Garage, Mods, Refinery }: 차고 창·정제소 창이 같이 쓰는 탭 버튼 셋의 자리(ModUiState.tabRects 의 세 칸 판).

local RefineryUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
-- 서버 Refinery.Changed 페이로드(모든 칸은 서버가 채운다 — Affected = 이 정제소가 부서질 때 내 해금·모금·북마크가 사라졌는가)
export type Changed = {
	Kind: string,
	Id: string,
	VehicleId: string?,
	Total: number?,
	Target: number?,
	Donor: string?,
	Amount: number?,
	Affected: boolean?,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error("RefineryUiState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function stringOf(tbl: any, key: string, where: string): string
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "string" then
		error("RefineryUiState: " .. where .. "." .. key .. " 문자열이 없다", 3)
	end
	return value
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("RefineryUiState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function isId(value: any, maxLength: number): boolean
	return type(value) == "string" and #value >= 1 and #value <= maxLength
end

local function commas(value: number): string
	local text = tostring(math.floor(value + 0.5))
	while true do
		local replaced, count = string.gsub(text, "^(-?%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if count == 0 then
			break
		end
	end
	return text
end
RefineryUiState.commas = commas

----------------------------------------------------------------------
-- 스냅샷
----------------------------------------------------------------------

function RefineryUiState.acceptSnapshot(lastSeq: any, seq: any): boolean
	return isFinite(seq) and (lastSeq == nil or seq > lastSeq)
end

local function parseRow(maxId: number, row: any): any?
	if
		type(row) ~= "table"
		or not isId(row.VehicleId, maxId)
		or type(row.Unlocked) ~= "boolean"
		or not isFinite(row.Target)
		or not isFinite(row.Total)
		or not isFinite(row.DonorCount)
		or not isFinite(row.SummonFee)
		or type(row.Donors) ~= "table"
	then
		return nil
	end
	local donors = {}
	for _, donor in row.Donors do
		if type(donor) ~= "table" or type(donor.Name) ~= "string" or not isFinite(donor.Amount) then
			return nil
		end
		table.insert(donors, { Name = donor.Name, Amount = donor.Amount, Mine = donor.Mine == true })
	end
	return {
		VehicleId = row.VehicleId,
		Unlocked = row.Unlocked,
		Target = row.Target,
		Total = row.Total,
		DonorCount = row.DonorCount,
		Donors = donors,
		SummonFee = row.SummonFee,
	}
end

function RefineryUiState.parseSnapshot(clientCfg: any, payload: any): any?
	local maxId = numberOf(clientCfg, "MaxIdLength", "clientCfg")
	if
		type(payload) ~= "table"
		or not isFinite(payload.Seq)
		or not isFinite(payload.CooldownEndsAt)
		or not isFinite(payload.MaxBookmarks)
		or type(payload.Refineries) ~= "table"
		or type(payload.Bookmarks) ~= "table"
	then
		return nil
	end
	local refineries = {}
	for _, entry in payload.Refineries do
		if
			type(entry) ~= "table"
			or not isId(entry.Id, maxId)
			or not isFinite(entry.X)
			or not isFinite(entry.Z)
			or not isFinite(entry.HpRatio)
			or not isFinite(entry.UnlockedCount)
		then
			return nil
		end
		table.insert(refineries, {
			Id = entry.Id,
			X = entry.X,
			Y = if isFinite(entry.Y) then entry.Y else 0,
			Z = entry.Z,
			HpRatio = entry.HpRatio,
			UnlockedCount = entry.UnlockedCount,
			Saved = entry.Saved == true,
			Last = entry.Last == true,
			Near = entry.Near == true,
		})
	end
	local bookmarks = {}
	for _, mark in payload.Bookmarks do
		if type(mark) ~= "table" or not isId(mark.Id, maxId) or type(mark.Unlocked) ~= "table" then
			return nil
		end
		local unlocked = {}
		for _, item in mark.Unlocked do
			if type(item) ~= "table" or not isId(item.VehicleId, maxId) or not isFinite(item.SummonFee) then
				return nil
			end
			table.insert(unlocked, { VehicleId = item.VehicleId, SummonFee = item.SummonFee })
		end
		table.insert(
			bookmarks,
			{ Id = mark.Id, Saved = mark.Saved == true, Last = mark.Last == true, Unlocked = unlocked }
		)
	end
	local detail: any = nil
	if payload.Detail ~= nil and payload.Detail ~= false then
		local source = payload.Detail
		if
			type(source) ~= "table"
			or not isId(source.Id, maxId)
			or type(source.Rows) ~= "table"
			or not isFinite(source.HpRatio)
		then
			return nil
		end
		local rows = {}
		for _, row in source.Rows do
			local parsed = parseRow(maxId, row)
			if parsed == nil then
				return nil
			end
			table.insert(rows, parsed)
		end
		detail = { Id = source.Id, Near = source.Near == true, HpRatio = source.HpRatio, Rows = rows }
	end
	return {
		Seq = payload.Seq,
		ServerTime = if isFinite(payload.ServerTime) then payload.ServerTime else 0,
		Refineries = refineries,
		Detail = detail,
		Bookmarks = bookmarks,
		CooldownEndsAt = payload.CooldownEndsAt,
		MaxBookmarks = payload.MaxBookmarks,
	}
end

----------------------------------------------------------------------
-- 문구
----------------------------------------------------------------------

function RefineryUiState.resultMessage(strings: any, code: any): (string, boolean)
	local results = tableOf(tableOf(strings, "Refinery", "Strings"), "Results", "Strings.Refinery")
	if code == "Ok" then
		return stringOf(results, "Ok", "Strings.Refinery.Results"), false
	end
	local text = if type(code) == "string" then results[code] else nil
	if type(text) == "string" then
		return text, true
	end
	return stringOf(results, "Error", "Strings.Refinery.Results"), true
end

function RefineryUiState.toastText(strings: any, payload: Changed | any, nameOf: (string) -> string): string?
	if type(payload) ~= "table" then
		return nil
	end
	local toast = tableOf(tableOf(strings, "Refinery", "Strings"), "Toast", "Strings.Refinery")
	local kind = payload.Kind
	if kind == "Added" then
		return stringOf(toast, "Added", "Strings.Refinery.Toast")
	elseif kind == "Removed" then
		return stringOf(
			toast,
			if payload.Affected == true then "RemovedAffected" else "Removed",
			"Strings.Refinery.Toast"
		)
	elseif kind == "Unlocked" and type(payload.VehicleId) == "string" then
		return string.format(stringOf(toast, "Unlocked", "Strings.Refinery.Toast"), nameOf(payload.VehicleId))
	elseif
		kind == "Funding"
		and type(payload.VehicleId) == "string"
		and type(payload.Donor) == "string"
		and isFinite(payload.Amount)
		and isFinite(payload.Total)
		and isFinite(payload.Target)
	then
		local percent = if payload.Target > 0
			then math.clamp(math.floor(payload.Total / payload.Target * 100), 0, 100)
			else 100
		return string.format(
			stringOf(toast, "Donated", "Strings.Refinery.Toast"),
			payload.Donor,
			nameOf(payload.VehicleId),
			commas(payload.Amount),
			percent
		)
	end
	return nil
end

local function messageOf(strings: any, result: any, now: number, clearSeconds: number): (string?, boolean)
	if type(result) ~= "table" or not isFinite(result.At) then
		return nil, false
	end
	local age = now - result.At
	if age < 0 or age >= clearSeconds then
		return nil, false
	end
	return RefineryUiState.resultMessage(strings, result.Code)
end

local function nameOfVehicle(strings: any, vehicleId: string): string
	local items = tableOf(strings, "Items", "Strings")
	local entry = items[vehicleId]
	return if type(entry) == "table" and type(entry.Name) == "string" then entry.Name else vehicleId
end

local function cooldownLeft(snapshot: any, now: number): number
	return math.max(0, snapshot.CooldownEndsAt - now)
end

----------------------------------------------------------------------
-- 정제소 창
----------------------------------------------------------------------

function RefineryUiState.windowCompute(input: any): any
	local text = tableOf(tableOf(input.Strings, "Refinery", "Strings"), "Window", "Strings.Refinery")
	local cfg = input.Cfg
	local snapshot = if input.Snapshot then input.Snapshot else nil -- false·nil = 아직 못 받음
	local detail = if snapshot ~= nil then snapshot.Detail else nil
	local steps = tableOf(tableOf(cfg, "Unlock", "Cfg"), "DonationSteps", "Cfg.Unlock")
	local message, isError = messageOf(input.Strings, input.Result, input.Now, input.ResultClearSeconds)

	-- 이 정제소의 북마크 상태: saved = 직접 북마크(해제 가능), bookmarked = 직접 또는 마지막 사용(어디서든 소환 가능)
	local bookmarked, saved = false, false
	if snapshot ~= nil and detail ~= nil then
		for _, entry in snapshot.Refineries do
			if entry.Id == detail.Id then
				saved = entry.Saved
				bookmarked = entry.Saved or entry.Last
			end
		end
	end

	local stepRows = {}
	for _, amount in steps do
		table.insert(stepRows, { Amount = amount, Text = commas(amount), Selected = input.Step == amount })
	end

	local rows: { any } = {}
	if detail ~= nil then
		local lastGroup: string? = nil
		local cooldown = cooldownLeft(snapshot, input.Now)
		local groupNames = tableOf(text, "Group", "Strings.Refinery.Window")
		for _, row in detail.Rows do
			local info = input.Registry.Info[row.VehicleId]
			local group = if type(info) == "table" and type(info.Group) == "string" then info.Group else ""
			if group ~= lastGroup then
				lastGroup = group
				table.insert(rows, {
					Kind = "Header",
					Key = "Header_" .. group,
					Text = if type(groupNames[group]) == "string" then groupNames[group] else group,
				})
			end
			local percent = if row.Target > 0 then math.clamp(math.floor(row.Total / row.Target * 100), 0, 100) else 100
			local statusText: string
			local buttonText: string
			local enabled: boolean
			local action: string
			if row.Unlocked then
				statusText = stringOf(text, "Unlocked", "Strings.Refinery.Window")
				action = "Summon"
				if cooldown > 0 then
					buttonText =
						string.format(stringOf(text, "Cooldown", "Strings.Refinery.Window"), math.ceil(cooldown))
					enabled = false
				else
					buttonText =
						string.format(stringOf(text, "SummonButton", "Strings.Refinery.Window"), commas(row.SummonFee))
					enabled = detail.Near or bookmarked
				end
				percent = 100
			else
				action = "Donate"
				if row.Total > 0 then
					statusText = string.format(
						stringOf(text, "Funding", "Strings.Refinery.Window"),
						commas(row.Total),
						commas(row.Target),
						percent
					)
					if row.DonorCount > 0 then
						statusText ..= string.format(
							stringOf(text, "FundingDonors", "Strings.Refinery.Window"),
							row.DonorCount
						)
					end
				else
					statusText = string.format(stringOf(text, "Cost", "Strings.Refinery.Window"), commas(row.Target))
				end
				buttonText =
					string.format(stringOf(text, "DonateButton", "Strings.Refinery.Window"), commas(input.Step or 0))
				enabled = detail.Near and (input.Step or 0) > 0
			end
			table.insert(rows, {
				Kind = "Vehicle",
				Key = "Row_" .. row.VehicleId,
				VehicleId = row.VehicleId,
				Name = nameOfVehicle(input.Strings, row.VehicleId),
				StatusText = statusText,
				Percent = percent,
				Unlocked = row.Unlocked,
				Action = action,
				ButtonText = buttonText,
				ButtonEnabled = enabled,
			})
		end
	end

	return {
		Title = if detail ~= nil
			then string.format(stringOf(text, "Title", "Strings.Refinery.Window"), detail.Id)
			else string.format(stringOf(text, "Title", "Strings.Refinery.Window"), input.RefineryId or "?"),
		HpText = if detail ~= nil
			then string.format(stringOf(text, "Hp", "Strings.Refinery.Window"), math.floor(detail.HpRatio * 100 + 0.5))
			else "",
		Loaded = detail ~= nil,
		Near = detail ~= nil and detail.Near,
		IsBookmarked = bookmarked,
		IsSaved = saved,
		BookmarkText = stringOf(text, if saved then "BookmarkRemove" else "BookmarkAdd", "Strings.Refinery.Window"),
		BookmarkEnabled = detail ~= nil and (saved or detail.Near),
		StepsLabel = stringOf(text, "StepsLabel", "Strings.Refinery.Window"),
		StepRows = stepRows,
		Rows = rows,
		MessageText = message,
		MessageIsError = isError,
		HintText = stringOf(text, "Hint", "Strings.Refinery.Window"),
		CloseText = stringOf(text, "CloseButton", "Strings.Refinery.Window"),
	}
end

----------------------------------------------------------------------
-- 소환 탭(북마크한 정제소)
----------------------------------------------------------------------

function RefineryUiState.bookmarksCompute(input: any): any
	local text = tableOf(tableOf(input.Strings, "Refinery", "Strings"), "Window", "Strings.Refinery")
	local snapshot = if input.Snapshot then input.Snapshot else nil -- false·nil = 아직 못 받음
	local message, isError = messageOf(input.Strings, input.Result, input.Now, input.ResultClearSeconds)
	local rows: { any } = {}
	if snapshot ~= nil then
		local cooldown = cooldownLeft(snapshot, input.Now)
		for _, mark in snapshot.Bookmarks do
			local tag = if mark.Saved
				then stringOf(text, "SavedTag", "Strings.Refinery.Window")
				else stringOf(text, "LastTag", "Strings.Refinery.Window")
			table.insert(rows, {
				Kind = "Section",
				Key = "Section_" .. mark.Id,
				RefineryId = mark.Id,
				Text = string.format(stringOf(text, "Title", "Strings.Refinery.Window"), mark.Id) .. " · " .. tag,
				ButtonText = if mark.Saved then stringOf(text, "BookmarkRemove", "Strings.Refinery.Window") else "",
				ButtonVisible = mark.Saved,
			})
			if #mark.Unlocked == 0 then
				table.insert(rows, {
					Kind = "Empty",
					Key = "Empty_" .. mark.Id,
					Text = stringOf(text, "EmptyUnlocked", "Strings.Refinery.Window"),
				})
			end
			for _, item in mark.Unlocked do
				local buttonText: string
				if cooldown > 0 then
					buttonText =
						string.format(stringOf(text, "Cooldown", "Strings.Refinery.Window"), math.ceil(cooldown))
				else
					buttonText =
						string.format(stringOf(text, "SummonButton", "Strings.Refinery.Window"), commas(item.SummonFee))
				end
				table.insert(rows, {
					Kind = "Vehicle",
					Key = "Mark_" .. mark.Id .. "_" .. item.VehicleId,
					RefineryId = mark.Id,
					VehicleId = item.VehicleId,
					Name = nameOfVehicle(input.Strings, item.VehicleId),
					StatusText = stringOf(text, "Unlocked", "Strings.Refinery.Window"),
					ButtonText = buttonText,
					ButtonEnabled = cooldown <= 0,
				})
			end
		end
		if #snapshot.Bookmarks == 0 then
			table.insert(
				rows,
				{ Kind = "Empty", Key = "Empty", Text = stringOf(text, "Empty", "Strings.Refinery.Window") }
			)
		end
	end
	return {
		Title = stringOf(text, "BookmarksTitle", "Strings.Refinery.Window"),
		Loaded = snapshot ~= nil,
		Rows = rows,
		MessageText = message,
		MessageIsError = isError,
		HintText = stringOf(text, "Hint", "Strings.Refinery.Window"),
		CloseText = stringOf(text, "CloseButton", "Strings.Refinery.Window"),
	}
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- rowCount = 보이는 줄 수(머리글·차량 줄 합). 줄 높이는 ui.RowHeight, 줄 사이 ui.RowGap.
function RefineryUiState.panelRect(ui: any, screen: Screen, rowCount: number): Rect
	local padding = numberOf(ui, "Padding", "ui")
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth", "ui"), screen.w - 2 * padding))
	local rows = if isFinite(rowCount) and rowCount > 0 then math.floor(rowCount) else 0
	local rowsHeight = if rows > 0
		then rows * numberOf(ui, "RowHeight", "ui") + (rows - 1) * numberOf(ui, "RowGap", "ui")
		else 0
	local items = 7 -- 제목·탭 줄·메시지·기부 금액 줄·목록·(힌트)·닫기
	local content = 2 * padding
		+ numberOf(ui, "TitleHeight", "ui")
		+ numberOf(ui, "TabHeight", "ui")
		+ numberOf(ui, "MessageHeight", "ui")
		+ numberOf(ui, "StepsHeight", "ui")
		+ rowsHeight
		+ numberOf(ui, "HintHeight", "ui")
		+ tableOf(ui, "CloseButtonSize", "ui")[2]
		+ (items - 1) * padding
	local height = math.max(0, math.min(content, screen.h * numberOf(ui, "PanelMaxHeightScale", "ui")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

function RefineryUiState.tabRects(garageUi: any, modUi: any, panel: Rect): { Garage: Rect, Mods: Rect, Refinery: Rect }
	local padding = numberOf(garageUi, "Padding", "garageUi")
	local size = tableOf(modUi, "TabButtonSize", "modUi")
	local buttonW, buttonH = size[1], size[2]
	local inner = panel.w - 2 * padding
	local width = buttonW
	if 3 * buttonW + 2 * padding > inner then
		width = math.max(0, (inner - 2 * padding) / 3)
	end
	local total = 3 * width + 2 * padding
	local startX = panel.x + (panel.w - total) / 2
	local rowTop = panel.y + padding + numberOf(garageUi, "TitleHeight", "garageUi") + padding
	local y = rowTop + (numberOf(modUi, "TabHeight", "modUi") - buttonH) / 2
	return {
		Garage = { x = startX, y = y, w = width, h = buttonH },
		Mods = { x = startX + width + padding, y = y, w = width, h = buttonH },
		Refinery = { x = startX + 2 * (width + padding), y = y, w = width, h = buttonH },
	}
end

return RefineryUiState
