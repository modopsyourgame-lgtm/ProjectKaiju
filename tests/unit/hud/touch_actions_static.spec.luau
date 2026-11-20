--!nonstrict
-- 12-나 PC 조작 ↔ 터치 요소 전수 점검(실제 표 Data/TouchActions · 실제 Config · 실제 소스 파일 · 실제 HudLayout 요소 ID). 계약: docs/stages/stage-12-13.md §3.3·§9, 결정 D-307.
-- 사양 문장: "모바일 터치 조작(이동, 조준·사격, 차량·항공기·함선 조종, 건설, 무전 송신 버튼)을 PC 조작과 함께 만든다."
--   (1) 표의 모든 PC 키 설정이 Config 에 실제로 있고 (2) 터치 버튼은 소스에 표지 문자열이 있고 HudLayout 이 그 요소를 터치 화면에서 수집하며
--   (3) 터치 대응이 없는 항목(None)은 0 개이고 (4) Config 에 새 PC 키 설정을 만들면 표에 없어 실패한다(역방향).
local fs = require("@lune/fs")

return function(t)
	local expect = t.expect
	local TouchParity = t.load("shared/Logic/TouchParity")
	local TouchActions = t.load("shared/Data/TouchActions")
	local HudLayout = t.load("shared/Logic/HudLayout")
	local Hud = t.load("shared/Config/Hud")
	local HudCtx = require("../hud/hudctx")

	-- 집계 Config 와 같은 모양: { 섹션이름 = 테이블 }
	local Config = {}
	for _, file in fs.readDir("src/shared/Config") do
		local section = string.match(file, "^(.+)%.luau$")
		if section ~= nil and section ~= "init" then
			Config[section] = t.load("shared/Config/" .. section)
		end
	end

	local ctx = HudCtx.new(t)
	local elementIds = {}
	for _, scene in Hud.Scenes do
		for _, screen in Hud.Screens do
			if screen.Touch then
				for _, element in HudLayout.collect(ctx, scene.Groups, screen) do
					elementIds[element.Id] = true
				end
			end
		end
	end

	local function readSource(path)
		if fs.isFile(path) then
			return fs.readFile(path)
		end
		return nil
	end

	local audit = function()
		return TouchParity.audit(
			TouchActions.List,
			{ Config = Config, ReadSource = readSource, ElementIds = elementIds }
		)
	end

	t.describe("표 전수 점검", function()
		t.test(
			"표의 모든 항목이 audit 를 통과한다(PC 키 설정·소스 표지·HudLayout 요소 ID)",
			function()
				local problems = audit()
				if #problems > 0 then
					error("터치 대응 점검 실패 " .. #problems .. "건\n" .. table.concat(problems, "\n"), 0)
				end
			end
		)

		t.test(
			"터치 대응이 없는 항목(Touch.Kind None)은 0 개(있으면 사유를 PROGRESS.md 에 보고)",
			function()
				expect(#TouchParity.waivers(TouchActions.List)).toBe(0)
			end
		)

		t.test(
			"사양의 조작 묶음(이동·조준·사격·재장전·무기 전환·차량 탑승·하차·항공기·함선·건설·무전)이 표에 모두 있다",
			function()
				local ids = {}
				for _, action in TouchActions.List do
					ids[action.Id] = true
				end
				for _, id in
					{
						"Move.Walk",
						"Combat.Aim",
						"Combat.Fire",
						"Combat.Reload",
						"Combat.Switch",
						"Vehicle.Board",
						"Vehicle.Drive",
						"Vehicle.Exit",
						"VehicleWeapon.Fire",
						"VehicleWeapon.FreeLook",
						"Aircraft.Flare",
						"Aircraft.Ascend",
						"Aircraft.Descend",
						"Ship.SlotSelect",
						"Build.Place",
						"Build.Rotate",
						"Build.Demolish",
						"Clan.Share",
						"Vehicle.Prepare",
					}
				do
					expect(ids[id]).toBe(true)
				end
			end
		)
	end)

	t.describe("역방향: Config 의 PC 키 설정은 모두 표에 있다", function()
		t.test(
			"collectConfigKeys 결과 중 표에도 IgnoreConfigKeys 에도 없는 것이 없다(새 PC 키를 만들면 표를 갱신해야 한다)",
			function()
				local missing = TouchParity.missingKeys(
					TouchActions.List,
					TouchParity.collectConfigKeys(Config),
					TouchActions.IgnoreConfigKeys
				)
				if #missing > 0 then
					error("표에 없는 PC 키 설정: " .. table.concat(missing, ", "), 0)
				end
			end
		)

		t.test(
			"표를 일부러 비우면 역방향 점검이 실제 Config 의 키를 잡는다(점검이 살아 있다)",
			function()
				local missing =
					TouchParity.missingKeys({}, TouchParity.collectConfigKeys(Config), TouchActions.IgnoreConfigKeys)
				expect(#missing > 5).toBe(true)
			end
		)
	end)

	t.describe("터치 요소는 터치 화면의 어떤 장면에서든 수집된다", function()
		t.test(
			"표의 모든 Button 요소 ID 가 PC 전용이 아니다(터치 화면에서 실제로 나온다)",
			function()
				for _, action in TouchActions.List do
					if action.Touch.Kind == "Button" then
						expect(elementIds[action.Touch.Element]).toBe(true)
					end
				end
			end
		)
	end)
end
