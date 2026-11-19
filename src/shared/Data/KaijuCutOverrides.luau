--!strict
-- [Data: KaijuCutOverrides] 괴수 절단 비율 변경(D-384). F8 DevTools "관절 보정"의 [JOINT] 로그를 tools/equipment/collectJoints --apply 가 쓴다. 직접 고치지 않는다.
-- 괴수 GLB ID(에셋 또는 텍스처 변형 ID) → 구역 이름 → T/H/S 범위. tools/equipment/prepare_kaiju.py 가 Config.KaijuTemplates 의 같은 이름 구역 범위를 이 값으로 바꿔 자른다(Blender 를 다시 돌려야 반영된다).
return {}
