# 概率性 Stall 筛卡汇总

- run: `/tmp/muxi-stall-results/muxi-card-stall-fast-20260731_122355`
- mode: `fast`
- cards: 64 | PASS=58 SUSPECT=0 FAIL=6
- global: **FAIL_SOME_CARDS**
- p_target: 0.001 | alpha_per_card: 0.05

## 跨卡同步
- max_cards_same_wall_sec: 1
- bursts (>=8 cards): 0

## FAIL 卡
- yjr-fs64-h14412_dev1: hits=17/3601 p_upper=0.007073 (p_upper_above_target)
- yjr-fs64-h1442_dev1: hits=3/3601 p_upper=0.002152 (p_upper_above_target)
- yjr-fs64-h1443_dev4: hits=3/3601 p_upper=0.002152 (p_upper_above_target)
- yjr-fs64-h1444_dev5: hits=13/3601 p_upper=0.005734 (p_upper_above_target)
- yjr-fs64-h1447_dev4: hits=1/3601 p_upper=0.001317 (p_upper_above_target)
- yjr-fs64-h1448_dev0: hits=3/3601 p_upper=0.002152 (p_upper_above_target)

## SUSPECT 卡
