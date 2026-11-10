--!strict
-- [Data 레지스트리: Mods] 차량 개조 5종의 식별자와 구조적 사실(10b단계, docs/stages/stage-10b.md §3). 수치는 두지 않고 Config.Mod 를 참조한다.
-- 개조 ID = Names.Item 의 Mod_* = Data/Unlocks/Civilian 의 Kind "Mod" 상품 = Strings.Items 의 키(이름·설명). 한 차량에 종류별 1개.
-- 순수 데이터(require 금지). 개조를 늘리려면 여기·Names.Item·Data/Unlocks/Civilian·Config.Shop.Prices·Strings.Items·Config.Mod 를 함께 추가한다.
--
-- 필드
--   Effect   적용 방식 "HealthScale" | "SpeedScale" | "DetectionScale" | "WeaponMount" | "Camo"(Logic/ModRules.effects 가 읽는다)
--   Options  true 면 설치 요청에 option(무기 상품 ID)이 필요하다(WeaponMount 만). 아니면 nil
--   Sort     차고 창 '개조' 탭 표시 순서(Data/Unlocks/Civilian 의 Sort 와 같은 값)

return {
	List = { "Mod_Health", "Mod_Speed", "Mod_WeaponMount", "Mod_Reflector", "Mod_Camo" }, -- 표시·검사 순서(= Sort 오름차순)
	Effects = { "HealthScale", "SpeedScale", "DetectionScale", "WeaponMount", "Camo" },
	Info = {
		Mod_Health = { Effect = "HealthScale", Sort = 310 },
		Mod_Speed = { Effect = "SpeedScale", Sort = 320 },
		Mod_WeaponMount = { Effect = "WeaponMount", Options = true, Sort = 330 },
		Mod_Reflector = { Effect = "DetectionScale", Sort = 340 },
		Mod_Camo = { Effect = "Camo", Sort = 350 },
	},
}
