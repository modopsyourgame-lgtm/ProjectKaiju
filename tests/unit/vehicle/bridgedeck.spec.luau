--!nonstrict
-- D-377 2단계 높이 지형: Logic/BridgeDeck 다리 상판 높이 조회. 높이 격자는 물 칸을 0 으로 담아서(MapHeight) 큰 강·수로를 건너는 다리(상판 = 수면 + 함선 높이 + 여유, GroundY 위 약 127) 위의 지면 높이를 모른다 →
-- 지상 차량 높이 점검(VehicleCheck)이 다리 위 정상 주행을 '공중에 뜸'으로 읽지 않으려면 상판 높이가 따로 필요하다. 이 스펙은 그 조회 규칙(폭 안·여유·경사 보간·여러 다리·입력 검증)을 본다.
return function(t)
	local expect = t.expect
	local BridgeDeck = t.load("shared/Logic/BridgeDeck")
	local TableUtil = t.load("shared/Util/TableUtil")

	local GROUND_Y = 20
	local MARGIN = 8

	-- 북쪽(z 증가) 방향 수평 다리: x = 100, z -200 ~ 200, 폭 20, 상판 높이(GroundY 기준) 127
	local function flatBridge()
		return {
			Bridges = { { Id = "BR1", Width = 20 } },
			Profiles = { BR1 = { { x = 100, z = -200, y = 127 }, { x = 100, z = 200, y = 127 } } },
		}
	end

	t.describe("build", function()
		t.test("다리가 없거나 roads 가 없으면 빈 색인이다(오류 없음)", function()
			expect(#BridgeDeck.build(nil, GROUND_Y, MARGIN).Pieces).toBe(0)
			expect(#BridgeDeck.build({}, GROUND_Y, MARGIN).Pieces).toBe(0)
			expect(#BridgeDeck.build({ Bridges = {}, Profiles = {} }, GROUND_Y, MARGIN).Pieces).toBe(0)
			expect(BridgeDeck.heightAt(BridgeDeck.build(nil, GROUND_Y, MARGIN), 0, 0)).toBeNil()
		end)

		t.test(
			"단면이 없거나 정점이 2 개 미만인 다리는 건너뛴다(단면이 없던 옛 평지 계획)",
			function()
				local roads = {
					Bridges = { { Id = "A", Width = 20 }, { Id = "B", Width = 20 }, { Id = "C", Width = 20 } },
					Profiles = {
						B = { { x = 0, z = 0, y = 5 } },
						C = { { x = 0, z = 0, y = 5 }, { x = 50, z = 0, y = 5 } },
					},
				}
				expect(#BridgeDeck.build(roads, GROUND_Y, MARGIN).Pieces).toBe(1)
			end
		)

		t.test("정점 n 개의 단면은 조각 n - 1 개, 입력을 바꾸지 않는다", function()
			local roads = {
				Bridges = { { Id = "BR", Width = 20 } },
				Profiles = { BR = { { x = 0, z = 0, y = 1 }, { x = 50, z = 0, y = 2 }, { x = 100, z = 0, y = 3 } } },
			}
			local snapshot = TableUtil.deepCopy(roads)
			expect(#BridgeDeck.build(roads, GROUND_Y, MARGIN).Pieces).toBe(2)
			expect(roads).toEqual(snapshot)
		end)

		t.test("groundY·margin 이 유한한 수(margin 은 0 이상)가 아니면 설정 오류", function()
			for _, bad in { 0 / 0, math.huge, "20" } do
				expect(function()
					BridgeDeck.build(flatBridge(), bad, MARGIN)
				end).toThrow("groundY")
			end
			for _, bad in { -1, 0 / 0, math.huge } do
				expect(function()
					BridgeDeck.build(flatBridge(), GROUND_Y, bad)
				end).toThrow("margin")
			end
		end)
	end)

	t.describe("heightAt", function()
		t.test("상판 위(중심선)는 GroundY + 단면 높이, 월드 높이로 돌려준다", function()
			local index = BridgeDeck.build(flatBridge(), GROUND_Y, MARGIN)
			expect(BridgeDeck.heightAt(index, 100, 0)).toBeNear(GROUND_Y + 127, 1e-9)
			expect(BridgeDeck.heightAt(index, 100, -200)).toBeNear(GROUND_Y + 127, 1e-9)
			expect(BridgeDeck.heightAt(index, 100, 200)).toBeNear(GROUND_Y + 127, 1e-9)
		end)

		t.test("가로 범위 = 폭 / 2 + margin(경계 포함), 그 밖은 nil", function()
			local index = BridgeDeck.build(flatBridge(), GROUND_Y, MARGIN)
			local reach = 20 / 2 + MARGIN
			expect(BridgeDeck.heightAt(index, 100 + reach, 0)).toBeNear(GROUND_Y + 127, 1e-9)
			expect(BridgeDeck.heightAt(index, 100 - reach, 0)).toBeNear(GROUND_Y + 127, 1e-9)
			expect(BridgeDeck.heightAt(index, 100 + reach + 0.01, 0)).toBeNil()
			expect(BridgeDeck.heightAt(index, 100 - reach - 0.01, 0)).toBeNil()
		end)

		t.test("다리 끝 바깥은 끝 점에서 reach 반경 안만 상판으로 본다(끝 점 높이)", function()
			local index = BridgeDeck.build(flatBridge(), GROUND_Y, MARGIN)
			expect(BridgeDeck.heightAt(index, 100, 200 + 10)).toBeNear(GROUND_Y + 127, 1e-9)
			expect(BridgeDeck.heightAt(index, 100, 200 + 18.01)).toBeNil()
			expect(BridgeDeck.heightAt(index, 100, -200 - 18.01)).toBeNil()
		end)

		t.test("오르막 다리는 정점 사이를 선형 보간한다(진입 램프)", function()
			local roads = {
				Bridges = { { Id = "R", Width = 20 } },
				Profiles = { R = { { x = 0, z = 0, y = 20 }, { x = 400, z = 0, y = 80 } } },
			}
			local index = BridgeDeck.build(roads, GROUND_Y, MARGIN)
			expect(BridgeDeck.heightAt(index, 0, 0)).toBeNear(GROUND_Y + 20, 1e-9)
			expect(BridgeDeck.heightAt(index, 200, 0)).toBeNear(GROUND_Y + 50, 1e-9)
			expect(BridgeDeck.heightAt(index, 100, 5)).toBeNear(GROUND_Y + 35, 1e-9) -- 옆으로 벗어나도 투영 위치의 높이
			expect(BridgeDeck.heightAt(index, 400, 0)).toBeNear(GROUND_Y + 80, 1e-9)
		end)

		t.test("꺾인 단면은 가까운 조각의 높이를 쓰고, 겹치면 가장 높은 값이다", function()
			local roads = {
				Bridges = { { Id = "A", Width = 20 }, { Id = "B", Width = 20 } },
				Profiles = {
					A = { { x = 0, z = 0, y = 10 }, { x = 100, z = 0, y = 10 }, { x = 100, z = 100, y = 30 } },
					B = { { x = 50, z = -50, y = 90 }, { x = 50, z = 50, y = 90 } }, -- A 의 첫 조각 위를 가로지르는 다른 다리(높은 층)
				},
			}
			local index = BridgeDeck.build(roads, GROUND_Y, MARGIN)
			expect(BridgeDeck.heightAt(index, 20, 0)).toBeNear(GROUND_Y + 10, 1e-9)
			expect(BridgeDeck.heightAt(index, 100, 50)).toBeNear(GROUND_Y + 20, 1e-9)
			expect(BridgeDeck.heightAt(index, 50, 0)).toBeNear(GROUND_Y + 90, 1e-9) -- 교차 지점: 높은 쪽
			expect(BridgeDeck.heightAt(index, 50, 30)).toBeNear(GROUND_Y + 90, 1e-9)
		end)

		t.test("대각선 다리: 수직 거리가 아니라 선분까지의 수평 거리로 잰다", function()
			local roads = {
				Bridges = { { Id = "D", Width = 20 } },
				Profiles = { D = { { x = 0, z = 0, y = 40 }, { x = 100, z = 100, y = 40 } } },
			}
			local index = BridgeDeck.build(roads, GROUND_Y, MARGIN)
			-- 선분 z = x 까지의 수평 거리 = |x - z| / sqrt(2): (60, 40) 은 14.14(범위 18 안), (80, 50) 은 21.21(밖)
			expect(BridgeDeck.heightAt(index, 60, 40)).toBeNear(GROUND_Y + 40, 1e-9)
			expect(BridgeDeck.heightAt(index, 80, 50)).toBeNil()
		end)

		t.test("길이 0 조각(같은 점 두 번)은 점으로 본다", function()
			local roads = {
				Bridges = { { Id = "P", Width = 20 } },
				Profiles = { P = { { x = 5, z = 5, y = 7 }, { x = 5, z = 5, y = 7 } } },
			}
			local index = BridgeDeck.build(roads, GROUND_Y, MARGIN)
			expect(BridgeDeck.heightAt(index, 5, 5)).toBeNear(GROUND_Y + 7, 1e-9)
			expect(BridgeDeck.heightAt(index, 5 + 18, 5)).toBeNear(GROUND_Y + 7, 1e-9)
			expect(BridgeDeck.heightAt(index, 5 + 18.01, 5)).toBeNil()
		end)

		t.test("margin 0 이면 폭 / 2 안만 상판이다", function()
			local index = BridgeDeck.build(flatBridge(), GROUND_Y, 0)
			expect(BridgeDeck.heightAt(index, 110, 0)).toBeNear(GROUND_Y + 127, 1e-9)
			expect(BridgeDeck.heightAt(index, 110.01, 0)).toBeNil()
		end)
	end)
end
