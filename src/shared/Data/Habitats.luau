--!strict
-- [Data 레지스트리: Habitats] 괴수 서식지(육지/바다/항공)의 식별자와 구조적 사실. 수치는 두지 않고 Config.Monster 를 참조한다(Habitat·Environment 표).
-- 순수 데이터(require 금지). Logic/Habitat 이 인자로 받아 쓴다. 식별자는 Data/Unlocks/Monsters 의 Habitat 과 같은 문자열.
--
-- 필드
--   SpawnSurface    스폰 점 표면: 3a 계획 Spawn.Monster 점의 Surface("Land" | "Sea")와 맞춘다. 항공형은 5a 에서 육지 점(비행은 5b)
--   SpawnRegions    선호하는 스폰 지역(계획 Spawn.Monster 점의 Region, D-377): 육지형 = 서쪽 산지·북쪽 구릉 가장자리, 항공형 = 맵 서·북 가장자리, 바다형 = 바깥 바다.
--                   그런 점이 없으면 같은 표면의 아무 점으로 물러난다(Habitat.pickSpawnPoint)
--   WaterDependent  true 면 물/육지 상태(Habitat.environment)에 따라 Config.Monster.Environment[서식지] 가 적용된다
--   CanFly          true 면 비행·착륙 전환을 할 수 있다(5b: FlightService 의 토글 검사·FlightController·FlightHudState 가 읽는다. Config.Monster.Flight.Enabled 가 false 면 꺼진다)

return {
	List = { "Land", "Sea", "Air" }, -- 표시·검사 순서
	Info = {
		Land = {
			SpawnSurface = "Land",
			SpawnRegions = { "WestMountains", "NorthHills" },
			WaterDependent = false,
			CanFly = false,
		},
		Sea = { SpawnSurface = "Sea", SpawnRegions = { "OuterSea" }, WaterDependent = true, CanFly = false },
		Air = { SpawnSurface = "Land", SpawnRegions = { "Edge" }, WaterDependent = false, CanFly = true },
	},
	-- 계열 식별자(Data/Unlocks/Monsters 의 Family). 표시·검사 순서
	Families = { "Bio", "NonBio" },
}
