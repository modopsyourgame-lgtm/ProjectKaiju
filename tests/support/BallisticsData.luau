--!nonstrict
-- 탄도 표(Logic/BallisticRules) 시험·도구용 환경 만들기(D-397). 진짜 게임과 같은 집계(Config/init + Equipment.extendConfig + VehicleDynamics.apply, EquipmentData 레지스트리)를
-- tests/support/ItemDetailData 로 만들고 그 위에 표 행·마크다운을 만든다. 손으로 쓴 무기 목록이 없다 — 무기를 데이터에 한 줄 더하면 표가 따라 늘어난다.
--   local BallisticsData = require("../../support/BallisticsData")
--   local data = BallisticsData.new(t)    -- { Logic, Config, Registry, BaseEnv, AllEnv, BaseRows(), AllRows(), Markdown() }
--   data.BaseEnv / BaseRows() = 기본 무기(Data/VehicleWeapons·Data/Weapons·Config.Ballistics.Others)  → docs/BALLISTICS.md 의 표
--   data.AllEnv  / AllRows()  = 장비 확장 무기 ID(`<기본 ID>_<그룹>_<단계>`) 전부 포함(레지스트리)       → 구조 시험
--   BallisticsData.new(t, { Logic = 변이본 })   -- 변이 시험: 같은 데이터에 다른 Logic/BallisticRules 를 쓴다
-- Markdown() 은 docs/BALLISTICS.md 가 '<!-- BALLISTICS-TABLE:BEGIN/END -->' 사이에 싣는 글이다(tools/ballistics/printTable --write 가 문서를 갱신하고 tests/unit/projectile/ballistics_doc.spec 이 같은지 검사한다).

local ItemDetailData = require("./ItemDetailData")

local BallisticsData = {}

BallisticsData.Begin = "<!-- BALLISTICS-TABLE:BEGIN -->"
BallisticsData.End = "<!-- BALLISTICS-TABLE:END -->"

local AIM_TEXT = {
	Turret = "화면 조준점(위·아래 포함) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감",
	FixedCone = "화면 조준점 → 기수 원뿔 안으로 자름(고정 무장 — 원뿔 밖은 기체 조종) · 서버도 같은 원뿔로 자름",
	TurretStraight = "화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감",
	FixedConeStraight = "화면 조준점으로 곧장 → 기수 원뿔 안으로 자름(고정 무장 — 원뿔 밖은 기체 조종) · 서버도 같은 원뿔로 자름",
	TurretArc = "화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감",
	FixedConeArc = "화면 조준점에 닿는 낮은 호의 고각 → 기수 원뿔 안으로 자름(고정 무장) · 서버도 같은 원뿔로 자름",
	Drop = "조준과 무관하게 아래로 투하(기체 속도를 물려받는다)",
	Hitscan = "카메라 조준선(위·아래 포함)을 서버가 쏴 즉시 명중 판정",
	Auto = "서버가 괴수를 자동 조준(선행 조준 + 고각 보정)",
	Camera = "화면 조준점으로 곧장(위·아래 포함) — 서버가 단위 방향을 받아 서버 원점에서 직선 투사체로 쏜다(CombatService)",
}

local SERVER_TEXT = {
	Vehicle = "VehicleWeaponService → ProjectileService",
	Infantry = "CombatService(즉시 명중 · 로켓은 서버가 ProjectileService 투사체로 쏜다)",
	Other = "AntiAirService → ProjectileService",
}

local function number(value)
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%g", value)
end

function BallisticsData.new(t, options)
	local Logic = if options ~= nil and options.Logic ~= nil
		then options.Logic
		else t.load("shared/Logic/BallisticRules")
	local detail = ItemDetailData.new(t)
	local config = detail.Config
	local cfgLofted = config.FirePreparation.LaunchPaths.Lofted
	local registry = detail.Registry

	local function env(vehicle, infantry)
		return {
			Cfg = config.Ballistics,
			Config = config,
			Vehicle = vehicle,
			VehicleConfig = config.VehicleWeapons,
			Infantry = infantry,
			InfantryConfig = config.Weapons,
		}
	end

	local data = {
		Logic = Logic,
		Config = config,
		Registry = registry,
		Roster = detail.Roster,
		BaseEnv = env(t.load("shared/Data/VehicleWeapons"), t.load("shared/Data/Weapons")),
		AllEnv = env(registry.Weapons, registry.Rifles),
	}

	function data.BaseRows()
		return Logic.rows(data.BaseEnv)
	end

	function data.AllRows()
		return Logic.rows(data.AllEnv)
	end

	local function gravityText(row)
		if row.Source == "Infantry" and row.Delivery == "Hitscan" then
			return "0 (즉시 명중 — 낙하 없음)"
		end
		local text = number(row.Effective)
		if row.Rule == "Straight" and row.Gravity ~= row.Effective then
			text ..= " (설정 " .. number(row.Gravity) .. " 무시)"
		end
		if row.StraightRange ~= nil then
			text ..= " (직접 조준 " .. number(row.StraightRange) .. " 이내는 0)"
		end
		if row.Delivery == "Drop" then
			text ..= " (투하)"
		end
		return text .. " ← `" .. row.GravityField .. "`"
	end

	local function pitchText(row)
		if row.PitchMin == nil then
			return "—"
		end
		if row.Aim == "Drop" then
			return number(row.PitchMin) .. "° 고정"
		end
		local range = number(row.PitchMin) .. "~" .. number(row.PitchMax) .. "°"
		return if row.Aim == "FixedCone" then range .. " (원뿔)" else range .. " (포탑)"
	end

	local function guidanceText(row)
		if row.Source ~= "Vehicle" then
			return "무유도"
		end
		local parts = {}
		if row.TurnRate ~= nil then
			table.insert(parts, "유도 " .. number(row.TurnRate) .. "°/초")
		end
		if row.Targeted then
			table.insert(parts, if row.HighArc then "좌표 사격(곡사)" else "좌표 사격")
		end
		if row.LaunchPath ~= nil then
			table.insert(
				parts,
				"호 " .. row.LaunchPath .. "(꼭대기 = 거리의 " .. number(cfgLofted.PeakFraction * 100) .. "%)"
			)
		end
		if #parts == 0 then
			return "무유도"
		end
		return table.concat(parts, " · ")
	end

	-- 방향 결정 칸: 포탑·원뿔은 규칙(직선/포물선)에 따라 고각 보정 여부가 다르다
	local function aimText(row)
		if row.Aim == "Turret" or row.Aim == "FixedCone" then
			local key = row.Aim
				.. (if row.Rule == "Straight" then "Straight" elseif row.Rule == "Arc" then "Arc" else "")
			return AIM_TEXT[key]
		end
		return AIM_TEXT[row.Aim] or row.Aim
	end

	local function famLabel(row)
		local entry = if row.Family ~= nil then config.Ballistics.Families[row.Family] else nil
		return if entry ~= nil then entry.Label else "(군 없음)"
	end

	-- docs/BALLISTICS.md 에 싣는 표(마크다운). 데이터에서만 만든다.
	function data.Markdown(envOverride)
		local tableEnv = envOverride or data.BaseEnv
		local rows = Logic.rows(tableEnv)
		local lines = {}
		local function add(text)
			table.insert(lines, text)
		end
		local labels = config.Ballistics.RuleLabels
		add("### 규칙표 (Config.Ballistics.Families)")
		add("")
		add("| 군 | 규칙 | 설명 | 이 군의 무기 |")
		add("| --- | --- | --- | --- |")
		local families = {}
		for family in config.Ballistics.Families do
			table.insert(families, family)
		end
		table.sort(families, function(a, b)
			local ra, rb = config.Ballistics.Families[a].Rule, config.Ballistics.Families[b].Rule
			if ra ~= rb then
				local order = { Straight = 1, Arc = 2, Unruled = 3 }
				return (order[ra] or 9) < (order[rb] or 9)
			end
			return a < b
		end)
		for _, family in families do
			local entry = config.Ballistics.Families[family]
			local members = {}
			for _, row in rows do
				if row.Family == family then
					table.insert(members, "`" .. row.Id .. "`")
				end
			end
			add(
				string.format(
					"| `%s` | %s | %s | %s |",
					family,
					labels[entry.Rule] or entry.Rule,
					entry.Label,
					if #members > 0 then table.concat(members, " ") else "(아직 없음)"
				)
			)
		end
		add("")
		add(
			"### 모든 발사체 (기본 무기 "
				.. #rows
				.. "개 — 장비 확장 ID 는 기본 무기와 같은 군이다)"
		)
		add("")
		add(
			"| 무기 ID | 군 | 탄 종류 | 탄도 | 중력 (실제 값 ← 설정 필드) | 방식 | 유도·좌표 | 고각 범위 | 방향 결정 (화면 조준점 반영) | 서버 계산 |"
		)
		add("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
		for _, row in rows do
			add(
				string.format(
					"| `%s` | %s | %s | %s | %s | %s | %s | %s | %s | %s |",
					row.Id,
					famLabel(row),
					row.Ammo or "—",
					labels[row.Rule] or "(규칙 없음)",
					gravityText(row),
					row.Delivery == "Hitscan" and "즉시 명중"
						or (row.Delivery == "Drop" and "투하" or "투사체"),
					guidanceText(row),
					pitchText(row),
					aimText(row),
					SERVER_TEXT[row.Source] or row.Source
				)
			)
		end
		local empty = Logic.emptyFamilies(tableEnv, rows)
		if #empty > 0 then
			add("")
			for _, family in empty do
				local entry = config.Ballistics.Families[family]
				add(
					string.format(
						"- 무기가 아직 없는 군: `%s` — %s · %s",
						family,
						labels[entry.Rule] or entry.Rule,
						entry.Label
					)
				)
			end
		end
		return table.concat(lines, "\n")
	end

	return data
end

return BallisticsData
