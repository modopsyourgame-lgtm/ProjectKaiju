--!strict
-- [Data: KaijuJoints] 괴수 관절 위치 보정(D-384). F8 DevTools "관절 보정"의 [JOINT] 로그를 tools/equipment/collectJoints --apply 가 쓴다. 직접 고치지 않는다.
-- 괴수 에셋 ID → 조각 이름 → { fx, fy, fz }: 조각 중심에서 조각 크기의 몇 배인가(-0.5 ~ 0.5). 없는 조각은 MonsterBody 가 이웃 조각 쪽 가장자리 근처에 자동으로 정한다.
return {}
