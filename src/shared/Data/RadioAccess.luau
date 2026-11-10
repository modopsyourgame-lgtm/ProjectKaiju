--!strict
-- [Data 레지스트리: RadioAccess] 진영별 무전 사용 방식과 송신 대상 종류(11단계, docs/stages/stage-11.md §3). 수치(주파수 번호 등)는 두지 않고 Config.Radio 를 참조한다.
-- 진영 키 = Names.Faction. 클랜 하위 채널을 쓸 수 있는 진영은 Config.Clan.RadioFactions 가 정한다(여기에 복제하지 않는다).
-- 순수 데이터(require 금지).
--
-- 필드(Info[진영])
--   Mode  "None"    무전기를 쓸 수 없다(괴수. 서버가 모든 무전 요청을 WrongFaction 으로 거절)
--         "Fixed"   스폰 때 공용 주파수(Config.Radio.Frequency.Military)에 자동 참가하고 바꿀 수 없다(군대)
--         "Tunable" 처음에는 채널이 없고 주파수 번호를 맞춰야 참가한다(민간인). 군 공용 번호는 맞출 수 없다

return {
	Modes = { "None", "Fixed", "Tunable" },
	Targets = { "Frequency", "Clan" }, -- 송신·채팅 대상 종류(Names.RadioTarget 과 같다)
	Info = {
		Monster = { Mode = "None" },
		Military = { Mode = "Fixed" },
		Civilian = { Mode = "Tunable" },
	},
}
