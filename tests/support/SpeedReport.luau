--!nonstrict
-- 속도 보고서 만들기(D-383): 종류별 비율·맵 가로지르는 시간 표와 실제 최고 속도 칸이 비어 있는 기종 목록. tools/speed/report 와 시험(tests/unit/speed)이 같은 함수를 쓴다.
--   local SpeedReport = require("../../support/SpeedReport")
--   local report = SpeedReport.new(t)          -- { Rows(), Blank(), Markdown() }
-- 진짜 Config·명부·Logic/Speed 로 계산한다(손으로 적은 목록이 없다): 값이 채워지면 목록·표가 따라 바뀐다.

local ItemDetailData = require("./ItemDetailData")

local SpeedReport = {}

SpeedReport.Begin = "<!-- SPEED-REPORT:BEGIN -->"
SpeedReport.End = "<!-- SPEED-REPORT:END -->"

local GROUP_LABELS = {
	Tank = "전차",
	Apc = "장갑차",
	Artillery = "자주포",
	Launcher = "미사일 발사차량",
	Radar = "레이더 차량",
	Helicopter = "헬리콥터",
	Ship = "함선",
	Bomber = "폭격기",
	Fighter = "전투기",
}

local function seconds(value)
	if value == nil then
		return "-"
	end
	local total = math.floor(value + 0.5)
	return string.format("%d초 (%d분 %02d초)", total, total // 60, total % 60)
end

function SpeedReport.new(t, options)
	local data = ItemDetailData.new(t, options)
	local Speed = t.load("shared/Logic/Speed")
	local config = data.Config
	local size = config.Map.Size
	local reference = 10000 -- D-382 전 맵 크기(비교용)

	local function gameSpeed(entry)
		local id, group = entry.Id, entry.Group
		if group == "Ship" then
			return config.Ship.Stats[id].MaxSpeed
		elseif group == "Helicopter" or group == "Bomber" or group == "Fighter" then
			return config.Aircraft.Stats[id].MaxSpeed
		end
		return config.Vehicle.Stats[id].Drive.MaxSpeed
	end

	local report = {}

	-- 명부의 차량·항공기·함선 한 줄씩: { Id, Name, Group, Class, SpeedKmh, GameSpeed, KmhEquivalent }
	function report.Rows()
		local rows = {}
		for _, entry in data.Roster do
			if entry.Group ~= "Rifle" then
				local class = Speed.classOf(config.Speed, entry.Id, entry.Group)
				local game = gameSpeed(entry)
				table.insert(rows, {
					Id = entry.Id,
					Name = entry.Name,
					Group = entry.Group,
					Class = class,
					SpeedKmh = entry.SpeedKmh,
					GameSpeed = game,
					KmhEquivalent = Speed.toKmh(config.Speed, class, game),
				})
			end
		end
		return rows
	end

	-- 실제 최고 속도 칸이 비어 있는 기종(묶음 순서, 명부 순서)
	function report.Blank()
		local blank = {}
		for _, row in report.Rows() do
			if not Speed.validKmh(row.SpeedKmh) then
				table.insert(blank, row)
			end
		end
		return blank
	end

	function report.Markdown()
		local lines = {}
		local function add(text)
			table.insert(lines, text)
		end
		local rows = report.Rows()

		add("### 종류별 비율과 맵 가로지르는 시간 (대표 속도 기준)")
		add("")
		add(
			string.format(
				"게임 속도(studs/초) = 실제 속도(km/h) × 비율. 대표 속도는 비율 첫 값을 지금 게임 속도와 비슷하게 맞출 때 쓴 **어림값**이며 장비 데이터가 아니다. 맵 한 변 %d studs(이전 %d)를 가로지르는 시간.",
				size,
				reference
			)
		)
		add("")
		add(
			"| 종류 | 비율 | 대표 실제 속도(km/h) | 대표 게임 속도(studs/초) | 가로지르기 10000 | 가로지르기 "
				.. size
				.. " |"
		)
		add("|---|---:|---:|---:|---:|---:|")
		for _, class in config.Speed.Order do
			local entry = config.Speed.Classes[class]
			local game = entry.Ratio * entry.ReferenceKmh
			add(
				string.format(
					"| %s | %.2f | %d | %.1f | %s | %s |",
					class,
					entry.Ratio,
					entry.ReferenceKmh,
					game,
					seconds(Speed.crossingSeconds(reference, game)),
					seconds(Speed.crossingSeconds(size, game))
				)
			)
		end
		add("")
		add(
			"### 지금 게임 속도 범위 (실제 속도 칸이 비어 있어 기본 기체 × 단계 배율을 쓴다)"
		)
		add("")
		add(
			"| 종류 | 기종 수 | 게임 속도(studs/초) 최소~최대 | 환산 km/h 최소~최대 | 가로지르기 "
				.. size
				.. " 가장 빠름~가장 느림 |"
		)
		add("|---|---:|---:|---:|---:|")
		for _, class in config.Speed.Order do
			local count, lo, hi = 0, math.huge, 0
			for _, row in rows do
				if row.Class == class then
					count += 1
					lo, hi = math.min(lo, row.GameSpeed), math.max(hi, row.GameSpeed)
				end
			end
			if count > 0 then
				local ratio = config.Speed.Classes[class].Ratio
				add(
					string.format(
						"| %s | %d | %.1f ~ %.1f | %.0f ~ %.0f | %s ~ %s |",
						class,
						count,
						lo,
						hi,
						lo / ratio,
						hi / ratio,
						seconds(Speed.crossingSeconds(size, hi)),
						seconds(Speed.crossingSeconds(size, lo))
					)
				)
			end
		end
		add("")
		local blank = report.Blank()
		add(string.format("### 실제 최고 속도가 비어 있는 기종 (%d / %d)", #blank, #rows))
		add("")
		local lastGroup = nil
		for _, row in blank do
			if row.Group ~= lastGroup then
				lastGroup = row.Group
				add("")
				add(string.format("**%s (%s)**", GROUP_LABELS[row.Group] or row.Group, row.Group))
			end
			add(
				string.format(
					"- `%s` %s — 종류 %s, 지금 게임 속도 %.1f studs/초 (환산 %.0f km/h)",
					row.Id,
					row.Name,
					tostring(row.Class),
					row.GameSpeed,
					row.KmhEquivalent or 0
				)
			)
		end
		return table.concat(lines, "\n")
	end

	return report
end

return SpeedReport
