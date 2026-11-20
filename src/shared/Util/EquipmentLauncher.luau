--!strict
-- 미사일 발사 차량의 발사관 지정(D-391). 발사관 = 포신과 같은 방식으로 F8 에서 부품을 눌러 지정한다.
-- 우선순위: F8 저장값(Config.EquipmentCorrections[외형 ID].Launcher / LauncherPitch) → 기존 고정 설정(Config.FirePreparation.Visuals).
-- 발사관 끝(EquipmentMuzzle)과 전개 동작(EquipmentDeployment)이 같은 지정을 읽는다.
local Shared = script.Parent.Parent
local Config = require(Shared:WaitForChild("Config"))

local EquipmentLauncher = {}

export type Spec = { Launcher: { string }, Pitch: number }

function EquipmentLauncher.spec(id: string): Spec?
	local saved = (Config.EquipmentCorrections :: any)[id]
	if saved and saved.Launcher and #saved.Launcher > 0 then
		return { Launcher = saved.Launcher, Pitch = saved.LauncherPitch or Config.FirePreparation.AngledPitch }
	end
	return (Config.FirePreparation.Visuals :: any)[id]
end

-- 전개 각도: 수직 발사대는 VerticalPitch, 경사 발사대는 AngledPitch (Config.FirePreparation.Vehicles[장비 ID].Mode)
function EquipmentLauncher.pitchFor(id: string): number
	local vehicle = (Config.FirePreparation.Vehicles :: any)[id]
	return if vehicle and vehicle.Mode == "Vertical"
		then Config.FirePreparation.VerticalPitch
		else Config.FirePreparation.AngledPitch
end

return EquipmentLauncher
