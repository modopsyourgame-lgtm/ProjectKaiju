--!nonstrict
-- 12-가 모달 패널(상점·클랜·차고·건설 메뉴·무전 패널·스폰 선택·차량 소환·괴수 선택·품질 설정)의 화면 안 점검. 계약: docs/stages/stage-12-13.md §3.2(modals)·§9, 결정 D-304.
-- 사양 문장: "모달 패널은 막 위에 뜨므로 HUD 와 겹쳐도 된다. 대신 모든 화면에서 화면 안에 들어가야 한다."
return function(t)
	local expect = t.expect
	local HudCtx = require("../hud/hudctx")
	local HudAudit = t.load("shared/Logic/HudAudit")
	local Hud = t.load("shared/Config/Hud")

	local ctx, HudLayout = HudCtx.new(t)

	local function boundsViolations(screen)
		local scale = HudLayout.scaleOf(ctx, screen)
		local options = {
			Scale = scale,
			MinButtonPx = Hud.MinButtonPx,
			Tolerance = math.huge, -- 모달끼리는 겹쳐도 된다(한 번에 하나만 열린다) — 겹침은 세지 않는다
			ExemptKindPairs = Hud.ExemptKindPairs,
		}
		return HudAudit.check(HudLayout.modals(ctx, screen), HudLayout.virtualScreen(ctx, screen), options)
	end

	t.describe("모달 패널은 모든 화면에서 화면 안이다", function()
		for _, screen in Hud.Screens do
			t.test(screen.Id, function()
				local violations = boundsViolations(screen)
				if #violations > 0 then
					error("모달 패널이 화면 밖으로 나간다\n" .. HudAudit.describe(violations), 0)
				end
			end)
		end
	end)

	t.describe("modals 가 돌려주는 요소", function()
		t.test(
			"Config.Hud.ModalRowCounts 의 대표 구역이 모두 들어 있다(Kind Panel · Group Modal · ID Modal.<이름>)",
			function()
				local ids = {}
				for _, element in HudLayout.modals(ctx, Hud.Screens[1]) do
					ids[element.Id] = element
					expect(element.Kind).toBe("Panel")
					expect(element.Group).toBe("Modal")
				end
				for _, name in { "Vehicle", "Spawn", "Farm", "Build", "Monster" } do
					expect(ids["Modal." .. name] ~= nil).toBe(true)
				end
				expect(ids["Modal.Mod"] ~= nil).toBe(true)
				expect(ids["Modal.Quality"] ~= nil).toBe(true)
				expect(ids["Modal.Refinery"] ~= nil).toBe(true) -- D-403 정제소 창
			end
		)

		t.test(
			"줄 수가 많아져도(ModalRowCounts × 3) 화면 높이에 맞춰 줄어 화면 안에 머문다",
			function()
				local big = table.clone(Hud)
				big.ModalRowCounts = {}
				for key, value in Hud.ModalRowCounts do
					big.ModalRowCounts[key] = value * 3
				end
				local bigCtx = table.clone(ctx)
				bigCtx.Hud = big
				for _, screen in Hud.Screens do
					local options = {
						Scale = HudLayout.scaleOf(bigCtx, screen),
						MinButtonPx = Hud.MinButtonPx,
						Tolerance = math.huge,
						ExemptKindPairs = Hud.ExemptKindPairs,
					}
					local violations = HudAudit.check(
						HudLayout.modals(bigCtx, screen),
						HudLayout.virtualScreen(bigCtx, screen),
						options
					)
					expect(#violations).toBe(0)
				end
			end
		)
	end)
end
