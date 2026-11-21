--!strict
-- [순수] 지상 발사차 무기 전환 규칙(D-401). Roblox 를 쓰지 않는다(require·전역 API 없음). 설정 Config.GroundWeaponSwitch.
-- 사용하는 곳: 클라이언트 Controllers/GroundWeaponSwitchController(PC 키·터치 버튼이 지금 동작할지 정한다).
--
-- ■ available(cfg, input) → boolean: 무기 전환이 동작하는 상황인가. input = { Role = "Driver" | "Passenger" | nil, Class = "Ground" | "Air" | "Ship" | nil, SlotCount }.
--     Enabled ∧ 운전석(Driver) ∧ 지상 차량(Class Ground) ∧ 무기 슬롯 2개 이상. 항공기·함선은 각자의 컨트롤러가 무기 전환을 맡는다(여기서는 동작하지 않는다).
-- ■ buttonVisible(cfg, input) → boolean: 터치 버튼을 보일지 = available ∧ input.Touch.

local GroundWeaponSwitch = {}

export type Input = { Role: string?, Class: string?, SlotCount: number?, Touch: boolean? }

local function isCount(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value >= 0
end

function GroundWeaponSwitch.available(cfg: any, input: Input): boolean
	if type(cfg) ~= "table" or cfg.Enabled ~= true then
		return false
	end
	return input.Role == "Driver"
		and input.Class == "Ground"
		and isCount(input.SlotCount)
		and (input.SlotCount :: number) >= 2
end

function GroundWeaponSwitch.buttonVisible(cfg: any, input: Input): boolean
	return input.Touch == true and GroundWeaponSwitch.available(cfg, input)
end

return GroundWeaponSwitch
