# 기술 상세 — 임베디드(SLAM / Nav2 / 센서 융합 / MQTT)

> [PORTFOLIO.md](../PORTFOLIO.md) 의 각 성과를 **문제 → 원인 분석 → 해결 → 실측 검증**
> 순으로 서술한다. 모든 수치는 [tests/TEST_LOG.md](../tests/TEST_LOG.md) 에 원본 출력과
> 함께 기록돼 있다.
>
> **검증 표기**: ✅ 실기 측정(원본 출력 있음) · 🟡 부분 검증 · ⚠️ 한계 있음 · 🔴 미해결
>
> 성능 "목표"(10 FPS · 지연 100 ms · GPU 6 GB)는 프로젝트 헌장의 목표치이며 **실측이
> 아니다.** 이 문서는 실측된 것만 성과로 다룬다.

## 목차

1. [센서 융합 — 왜 휠 yaw 를 버렸는가](#1-센서-융합--왜-휠-yaw-를-버렸는가)
2. [ZUPT — 정지를 관측으로 만들기](#2-zupt--정지를-관측으로-만들기)
3. [자기차폐 마스킹 — 해결책이 새 문제를 만든 경우](#3-자기차폐-마스킹--해결책이-새-문제를-만든-경우)
4. [Nav2 회전 발진 — 제어기가 아니라 액추에이터](#4-nav2-회전-발진--제어기가-아니라-액추에이터)
5. [후진 정책 — 금지의 근거를 검증하기](#5-후진-정책--금지의-근거를-검증하기)
6. [BE 계약 역공학 — 문서 3개가 서로 다를 때](#6-be-계약-역공학--문서-3개가-서로-다를-때)
7. [사서 추종 — 두 가지 구성과 유지거리](#7-사서-추종--두-가지-구성과-유지거리)
8. [Jetson 통합 메모리 — CUDA OOM 진단](#8-jetson-통합-메모리--cuda-oom-진단)
9. [테스트 설계 — ROS 없이 검증 가능하게](#9-테스트-설계--ros-없이-검증-가능하게)
10. [미해결 과제](#10-미해결-과제)

---

## 1. 센서 융합 — 왜 휠 yaw 를 버렸는가

### 문제

카트의 지도상 위치를 만드는 소스가 **레이저 스캔매칭(rf2o) 하나**뿐이었다. 특징 없는
벽·복도에서 스캔매칭이 죽으면 위치를 잃는다. 휠 오도메트리를 더해야 했다.

그런데 휠 오도메트리를 그대로 융합하니 **"오도메트리는 우회전인데 카트는 좌회전"** 이
실제로 관측됐다.

### 원인 분석

좌우 구동륜의 슬립을 분리 측정했다.

| 시험 | 좌우 엔코더 비율 | 해석 |
|---|---|---|
| 전진 1 m | 1.0479 (**+4.79%**) | 좌측이 4.79% 더 돈다 |
| 후진 1.05 m | 1.1186 (**+11.86%**) | 후진은 더 심하다 |
| **모터 정지 상태로 밀기** | **1.0074 (+0.74%)** | ← 결정적 |

밀기 대조에서 0.74% 밖에 안 나온다는 것은 **센서(엔코더) 문제가 아니라 구동계 문제**라는
뜻이다. 제자리 90° 회전에서는 **+106.95°(+18.8% 과대)** 를 보고했고, 역산한 유효 트레드는
0.4515 m(물리 0.42 m)였다.

추가로 스펀지 타이어라 유효 구름반지름이 하중·속도에 따라 변한다. **"정확한 바퀴 상수"는
원리적으로 존재하지 않는다.**

### 해결

상수를 더 정확히 쫓는 것을 **중단**하고, 각 소스의 불확실성을 공분산으로 선언해 EKF 가
가중 평균하도록 맡겼다. 축별로 비대칭하게 골랐다.

```
yaw / yaw rate  ← rf2o 스캔매칭   : 바퀴 슬립·타이어 변형과 무관
vx              ← 휠 오도메트리    : rf2o 가 특징 없는 벽에서 죽을 때 버팀
휠 yaw          ← 버린다          : 좌측 구동 슬립 4.79% / 11.86%
```

이 비대칭은 config 가 아니라 **발행 노드 쪽 공분산**으로 표현된다.

| 소스 | `twist_angular_variance` | 의미 |
|---|---|---|
| 휠 (`wheel_odometry.yaml`) | 0.25 | 일부러 크게 = 못 믿는다 |
| rf2o (`odom_covariance_node`) | 0.0025 | 100배 작게 = 믿는다 |
| ZUPT (`zupt_node`) | 0.0001 | 정지 중에는 이걸 택하게 |

`odom1_config` 에서 **vx 하나만 `true`** 로 둔 것이 이 설정에서 가장 중요한 한 줄이다.

### ⚠️ 부수 문제 — upstream 이 공분산을 안 채운다

`rf2o_laser_odometry` 는 `pose.covariance` / `twist.covariance` 를 **전혀 채우지 않는다**
(`CLaserOdometry2DNode.cpp` 에 covariance 대입이 한 줄도 없다). 36원소가 전부 0으로 나가고,
`robot_localization` 은 0 을 **"이 측정에는 오차가 없다"** 로 읽는다. 그대로 넣으면 EKF 가
rf2o 만 절대 신뢰해 융합이 성립하지 않는다.

upstream 은 직접 수정 금지 규칙이 있어, **공분산만 찍어 다시 발행하는 얇은 중계 노드**를
앞에 끼웠다. 헤더·포즈·속도는 한 값도 바꾸지 않는다.

방어적 설계 하나 — 분산이 0 이하로 들어오면 `ValueError` 를 던진다. 0 은 "오차 없음"으로
읽혀 융합기가 그 소스만 신뢰하게 되므로, 설정 실수를 조용히 통과시키면 안 된다.

### 검증 ✅

TF 소유권이 하나임을 먼저 확인했다 — EKF 를 켜면 rf2o 의 `publish_tf` 를 런치가 자동으로
내린다. 둘 다 발행하면 TF 트리가 깨진다.

```
=== rf2o publish_tf ===   Boolean value is: False
=== EKF publish_tf ===    Boolean value is: True
map → odom          1000건  50.0 Hz
odom → base_link     201건  10.0 Hz   ✅ 발행자 하나
진단 [0] ekf_filter_node: ... appears to be functioning properly.
```

융합이 실제로 작동한 직접 증거 — 실제로는 출발점에 복귀한 시점의 추정값 비교:

| | x | y | yaw |
|---|---|---|---|
| EKF `/odometry/filtered` | −0.072 | −0.073 | **+7.4°** |
| 휠 `/wheel/odom` | +0.590 | +0.743 | **−56.6°** |

휠 yaw 가 **64° 틀렸다.** 2차 주행에서도 EKF −53° vs 휠 +121° 로 재현됐다.
휠 yaw 를 융합했다면 그 오차가 그대로 지도에 실렸을 것이다.

---

## 2. ZUPT — 정지를 관측으로 만들기

### 문제

`/cmd_vel` 이 **0건**인 90초 동안 `map→base_link` 의 yaw 가 **24°** 흘렀다(−77° → −53°).
카트는 완전히 정지해 있었다.

### 원인 분석

지도상 위치는 모터가 아니라 레이저 스캔매칭이 만든다. 연속 스캔을 비교해 이동량을
추정하므로 스캔이 애매하면 정지 상태에서도 "움직였다"고 보고한다. 그리고 §1 에서
휠 yaw 를 버렸으므로, **yaw 를 견제할 소스가 rf2o 하나뿐**이라 rf2o 가 헛돌면 그대로 실린다.

rf2o 의 정지 드리프트율은 **일정하지도 않다** — 측정마다 −1.08 / −0.383 / +1.23 °/s 로
부호까지 바뀐다. 보정 상수로 뺄 수 있는 성질이 아니다.

### 해결

**엔코더가 양쪽 다 정확히 0 변화면 카트는 확실히 정지 상태다.** 이건 슬립과 무관한 사실이다
— 슬립은 "바퀴는 도는데 안 나간다"이지 그 반대가 아니다. 이때만 zero-velocity 를 **작은
공분산**으로 EKF 에 넣는다.

| 상수 | 값 | 물리적 근거 |
|---|---|---|
| `count_tolerance` | 2 counts | 68160 counts/rev 기준 1 count = 0.0000054 m → 2 counts 는 0.01 mm 수준 = 사실상 완전 정지만 통과 |
| `hold_sec` | 0.3 s | 감속 직후의 잔여 운동을 피한다 |
| `variance` | 1e-4 | σ 0.01 m/s — rf2o(0.0025)보다 25배 작아 정지 중에는 EKF 가 이쪽을 택한다 |

설계 원칙 두 가지:
- **움직일 때는 아무것도 발행하지 않는다.** EKF 는 측정이 없으면 예측만 하므로 안전하다.
  이 노드는 "정지"만 주장하고, 움직일 때의 속도는 절대 주장하지 않는다.
- **포즈는 싣지 않는다**(공분산 1e6). 속도만 관측한다.

### 검증 ✅

카트를 완전히 정지시킨 채 90초 방치.

```
=== /robot_pose 감시 90초 ===
  수신 건수   : 891  (평균 9.9 Hz)    끊김 0회
  처음 : x=-0.0167  y=-0.0008  yaw=  +4.492 deg
  마지막: x=-0.0213  y=-0.0013  yaw=  +7.370 deg
  === 표류량 (최대-최소) ===
      x   : 0.0049 m      y   : 0.0005 m      yaw : 2.908 deg
✅ yaw 표류 2.91 deg < 3 deg
✅ 위치 표류 x 0.005 / y 0.001 m < 0.05 m
```

ZUPT 가 실제로 발행 중임을 별도 확인 — `/odom_zupt` 10 Hz(20초당 200건), twist 전부 0,
pose covariance 1e6, 엔코더 9.8 Hz 값변화 0.

**⚠️ 정직한 한계**: 24° 는 EKF·ZUPT 없이 slam_toolbox 매핑 모드에서, 2.91° 는 ZUPT + EKF
상태에서 측정됐다. 같은 세션 내 A/B 통제 실험이 아니다. "동일 하드웨어·동일 90초 정지
조건"이라는 점까지가 이 비교가 보장하는 범위다.

---

## 3. 자기차폐 마스킹 — 해결책이 새 문제를 만든 경우

### 문제

카트 프레임(합판 선반)이 라이다 시야에 상시 들어와 **0.13 m 거리의 장애물**로 잡혔다.
Nav2 는 카트가 항상 벽에 둘러싸여 있다고 보고 경로계획에 전부 실패했다.

### 1차 시도와 그 실패

먼저 자기차폐 각도를 객관적으로 산정하는 도구를 만들었다. bag 하나(정지→직진→정지→회전→
정지→복귀→정지)에서 정지 구간을 자동 검출하고, **여러 자세에서 (방위, 거리)가 모두 불변인
빈만** 자기 구조물로 판정한다 — 사람·가구는 카트가 움직이면 방위·거리가 바뀌므로 자동으로
배제된다.

통행인 오염을 3중으로 배제했다: ① 200스캔(18초)을 4구간으로 쪼개 지속성 확인 → 9구간 모두
`OOOO` ② 10분 간격 2회 측정에서 8구간이 같은 방위·거리로 재현 ③ 0.12~0.18 m 는 사람이 설
수 없는 거리.

산정 결과를 드라이버 `ignore_array` 에 넣었다. 자기차폐 9구간 전부 소멸, 최소 관측 거리
0.13 m → **1.00 m**. 성공한 것처럼 보였다.

**그런데 정지 상태에서 yaw 가 −0.4°/s 로 단조 드리프트하기 시작했다.**

### 원인 분석 — 통제 실험 4회

조건을 하나씩 바꿔 30~60초 정지 상태의 yaw 를 측정했다.

| # | 조건 | 30초 yaw 변화 | `map→base` vs `odom→base` | 판정 |
|---|---|---|---|---|
| 1 | 드라이버 마스킹 7섹터 | **−72 → −84° (−12°, 단조)** | −84° vs −28° (SLAM이 필사적 보정) | 🔴 |
| 2 | 같은 마스킹 + `invalid_range_is_inf` | −45 → −35° (+10°) | 큰 차이 | 🔴 |
| 3 | **마스킹 없음** | −6.1 → −6.6° (진동, 누적 0) | **완전 일치** | ✅ |
| 4 | **별도 노드로 이관** (rf2o 는 원본) | 60초 진동, 누적 0 | **완전 일치** | ✅ |

`−12° / 30 s = −0.4°/s` 가 그 수치의 출처다.

**해석**: 스캔의 19.3%가 무효가 되면 rf2o 가 range 이미지 경계에서 허위 gradient 를 만든다.
동시에 — 이게 반직관적인 부분인데 — **고정된 구조물 포인트는 센서 좌표계에서 완전히 고정
이라 스캔매칭을 붙잡아 주는 역할을 하고 있었다.** 실험 3에서 `map→base` 가 `odom→base` 와
정확히 일치한 것이 근거다(slam_toolbox 가 보정할 게 없었다).

부수 발견 하나 — 실험 1과 2의 차이는 파라미터 효과가 아니라 **실행별 산포**였다.
`invalid_range_is_inf` 는 마스킹 빔에 적용되지 않는다(SDK 가 `range=0.0` 을 직접 박고
드라이버의 inf 변환은 거기에 적용되지 않는다). 자기 실험의 한 축을 스스로 무효화했다.

### 해결

**토픽을 분기했다.** rf2o 에는 원본을, 나머지에는 마스킹된 것을 준다.

```
드라이버 → /scan_raw ──┬──► rf2o                      (전체 스캔 → 드리프트 0)
                       └──► scan_mask_node → /scan ──► slam_toolbox / Nav2 / AI
```

`/scan` 이 계약 토픽이므로 걸러진 쪽이 이름을 유지한다 — **구독 측 변경은 없다.**

이어서 각도 기반 마스킹을 **박스 판정**으로 교체했다. 반사점이 카트 몸통 박스 안쪽이면
버린다.

```
r_box(θ) = min(t_x, t_y) + margin,   t_x = max_x/cosθ 또는 min_x/cosθ
```

기하학적 근거: 박스 안은 카트 자기 몸통이고, 거기에 실제 장애물이 있다면 이미 카트에 닿아
있는 상태다. 각도와 무관하므로 **카트를 옮기거나 케이블이 흘러도 재산정이 필요 없다.**

### ⚠️ 여기서 또 자기 가정이 틀렸다

초기 박스 구현은 `laser_frame` 원점을 차체 중심으로 **가정**하고 ±half_x × ±half_y 를 썼다.
실측하니 그 가정이 깨졌다 — 라이다는 `base_link` 보다 전방 +0.05 에 있고, 차체는
`x ∈ [−0.55, +0.05]` 로 **비대칭**이다.

대칭 가정의 결과:
- 정면 0.357 m 까지 지웠는데 **그 구간에는 카트가 없다** → **정면 벽을 통째로 지우고 있었다**
  (Nav2 가 앞의 벽을 못 봄)
- 동시에 후방 −0.36~−0.55 의 실제 몸통과 측면 ±0.184~±0.22 는 안 지워 자기 반사가 장애물로 남음

비대칭 박스로 교체하고 공차를 비율(+15%)에서 **절대 여유(0.03 m)** 로 바꿨다.

### 검증 ✅

`/scan_raw` 와 `/scan` 을 동시 스냅샷:

```
raw   유효 374/430        scan  유효 360/430
  전방 ±30         raw  67/ 72  →  scan  67/ 72  (제거 0)
  좌 60~120       raw  54/ 71  →  scan  50/ 71  (제거 4)
  우 -120~-60     raw  58/ 72  →  scan  52/ 72  (제거 6)
  후방 150~180     raw  26/ 37  →  scan  24/ 37  (제거 2)
  전방 ±30 최근접: raw 1.0779999494552612  scan 1.0779999494552612
```

**전방 제거 0빔, 최근접 거리가 raw 와 비트 단위로 동일** — 정면 벽을 더 이상 지우지 않는다.
마스킹 규모는 빔 기준 83/430 = **19.3%**(각도 폭 기준으로는 71.6°/360° = 19.9%).

### 설계 세부 — 왜 NaN 인가

마스킹 값으로 0.0 도 inf 도 쓸 수 없었다.

| 값 | 문제 |
|---|---|
| `0.0` | Nav2 는 `range_min` 미만으로 무시하지만, rf2o 처럼 0 을 유효값으로 오해하는 소비자가 있을 수 있다 |
| `inf` | Nav2 obstacle_layer 가 `range_max - ε` 로 바꿔 **raytrace 클리어링**을 유발 → 그 방향의 실제 장애물을 지운다 |
| **`NaN`** | `laser_geometry` · RViz · costmap 모두 그냥 버린다 ✅ |

---

## 4. Nav2 회전 발진 — 제어기가 아니라 액추에이터

### 문제

Nav2 가 목표를 향해 제자리에서 좌우로 발진하고 SUCCEEDED 에 도달하지 못했다.
90초 타임아웃, 목표까지 1.07 m 남김. **3일간 원인 미확정으로 기록만 남겼다.**

### 원인 분석

플래너·컨트롤러 파라미터를 의심하는 대신, **명령과 실제 PWM 을 같은 타임라인에 놓고
대조**했다.

- 회전 명령의 **33.8%(534/1581)가 모터 데드존 미만** → 바퀴가 아예 돌지 않음
- `/stm/pwm = 0,0` 이 전체의 **20.7%**

제어기는 정상적으로 회전을 명령하고 있었고, 액추에이터가 그걸 무시하고 있었다.
피드백 루프가 열려 있으니 오차가 줄지 않아 명령 부호가 계속 뒤집혔다.

### 해결

STM 브릿지에 데드존 보상을 넣었다. 동일 목표로 A/B.

### 검증 ✅

| | A: 보상 0.0 | B: 보상 1.2 |
|---|---|---|
| `angular.z` 부호반전 | **53회** | **2회** |
| yaw 거동 | −79°↔−94° ±7° 진동 | −180→+155→+133→+112 단조 |
| 데드존 미만 회전명령 | 33.8% (534/1581) | 37.5% (24/64) |
| `/stm/pwm = 0,0` | 20.7% | **71.4%** |
| 결과 | 90 s 타임아웃, 1.07 m 남김 | ABORTED 27 s (계획 실패 — 별건) |

B 의 `/stm/pwm=0,0` 이 71.4% 로 **올라간** 것은 회전이 빨리 끝나 대기 시간이 늘었기
때문이다. 발진 자체는 사라졌다.

---

## 5. 후진 정책 — 금지의 근거를 검증하기

### 문제

벽 근접 시 Nav2 가 `Spin → Collision Ahead - Exiting Spin` 으로 정체했다. 회전할 공간이
없으니 **공간을 만드는 동작**이 필요했다. 그런데 팀 규칙은 "후진 절대 금지"였다.

### 원인 분석 — 금지의 근거 3개를 하나씩 검증

| # | 원래 근거 | 검증 결과 |
|---|---|---|
| ① | 후방 라이다 미커버 | **무효** — 후방 유효율이 좌우와 동일 (⚠️ 원본 로그 미보존) |
| ② | STM32 방향전환 200 ms 홀드 | **유효하나 영향 한정** — `motor.c` 진입 조건이 `(limited × requested) < 0` 이라 정지(limited==0)에서 출발하면 홀드를 타지 않는다 |
| ③ | behavior_server 가 velocity_smoother 를 우회해 `/cmd_vel` 직접 발행 | **무효** — `SetRemap("cmd_vel","cmd_vel_nav")` 도입 후 runtime 확인 결과 4개 플러그인 전부 `/cmd_vel_nav` 로 발행. `/cmd_vel` 발행자는 `velocity_smoother` 1개뿐 |

3개 중 2개가 무효였다.

### 해결 — 3종 세트

정상 주행은 계속 금지하고, **recovery 에서만** 유계로 허용한다.

| 위치 | 설정 | 역할 |
|---|---|---|
| DWB | `min_vel_x: 0.0` | 정상 주행 후진 금지 (**유일한** 방어선) |
| 커스텀 BT | `<BackUp backup_dist="0.10" backup_speed="0.10"/>` | recovery 만 허용 |
| velocity_smoother | `min_velocity[x]: -0.10` | 위 음수 vx 가 clamp 되지 않게 |

⚠️ **이 3개는 한 세트다.** 하나만 바꾸면 조용히 무력화되거나 의도치 않은 후진이 열린다.
`min_velocity[x]` 가 0.0 이면 BackUp 의 음수 vx 가 0으로 clamp 되어 카트가 안 움직이고
`time_allowance` 만료까지 헛돈다.

**BT 배치 순서**에도 이유가 있다 — RoundRobin 에서 `ClearingActions` 다음, `Spin` **앞**.
직전 정체가 "회전 공간 부족"이었으므로 공간을 만드는 동작이 Spin 보다 먼저 와야 한다.

**`backup_speed 0.10` 은 임의값이 아니라 PWM 데드존 하한이다**:
`PWM = 10 × wheel_rad/s`, 데드존 ≈ PWM 17 → wheel 1.7 rad/s → `v = 1.7 × 0.0587 ≈ 0.10 m/s`.
0.05 m/s 는 PWM 8.5 로 데드존 안쪽이라 카트가 움직이지 않는다.

**반복은 구조적으로 유계**: RoundRobin 자식 4개 + `retries 6` → BackUp 최대 2회 = **0.20 m**.

### 안전은 Nav2 collision prediction 에 맡겼다 — 역어셈블로 확정

설치본에 `.cpp` 가 없어 `libnav2_costmap_2d_client.so` 의
`CostmapTopicCollisionChecker::isCollisionFree` 를 역어셈블했다.

```asm
mov  x0, #0xc00000000000 ; movk x0, #0x406f, lsl #48   → 0x406FC00000000000 = double 254.0
fmov d1, x0 ; fcmpe d0, d1                              → scorePose(pose) vs 254.0
```

🔴 **임계값은 253 이 아니라 254 다.** **INSCRIBED(253) 은 collision 이 아니다** —
inflation 셀은 거부를 유발하지 않는다. (이전 검토에서 "inscribed 0.15 m 가 마진을 준다"고
쓴 계산은 틀렸다. 정정함.)

예견 범위: `cycle_frequency(10.0) × simulate_ahead_time(2.0) = 20` 사이클 × 0.01 m =
**0.19 m**(0.20 아님). `backup_dist=0.10` 이면 `|sim|≥0.10` 에서 break 하므로 실제 예견은
0.09 m 뿐이다.

**순서가 핵심**: `if (!isCollisionFree(...)) { stopRobot(); return FAILED; }` 가
`vel_pub_->publish()` **앞**에 있다 → 첫 사이클에서 거부되면 `/cmd_vel_nav` 에 **단 1건도
안 나간다.**

### 검증 ✅ 2건

**(1) 빈 공간 0.10 m 후진 — SUCCEEDED**
```
requested distance : 0.100 m        requested speed : 0.100 m/s
base_link distance : 0.1023 m       (액션 구간, map→base_link)
  + settle(4s)     : 0.1263 m       overshoot: 0.0240 m
duration           : 2.60 s
cmd_vel     vx     : min -0.1000  max +0.0000  (n=72)
action result      : SUCCEEDED      collision abort : 없음
```
음수 vx 가 smoother 를 정확히 통과했다(`-0.1000` 그대로, clamp 없음).

**(2) 후방 장애물 — 2 ms 만에 거부**
```
action result   : ABORTED (GoalStatus 6)
displacement    : 0.0000 m
/cmd_vel vx     : min=+0.0000 max=+0.0000 (n=20, negatives=0)
behavior log    : collision+1  timeout+0  → FAILED 사유 = COLLISION PREDICTION

1786284677.258  Running backup
1786284677.260  Collision Ahead - Exiting DriveOnHeading     ← 2 ms 후
1786284677.260  backup failed / Aborting handle
```
**음수 `/cmd_vel` 0건** — 소스 순서 분석과 정확히 일치한다. 명령이 아예 안 나갔다.

4중 안전 설계(collision 거부 / 하네스 auto-cancel / `time_allowance` / 물리 완충 0.213 m)를
깔았고 **전부 미발동**했다.

### 시험 설계 자체의 결함을 잡아 고친 기록

초기 시도에서 pre-flight sweep 이 `-0.00`(현재 pose 에서 이미 충돌)을 PASS 로 통과시켰다.
원인은 버그가 아니라 **박스를 옮긴 직후 작업자가 카트 옆에 서 있어** LETHAL 셀이 padded
footprint 에 닿은 것이었다. 그대로 실행했다면 거부는 나오지만 **"예측"이 아니라 "이미 충돌
중"이라 거부된 것**이라 검증 목적을 달성하지 못한다. 최소 거리 게이트 0.05 m 와 5초 안정성
샘플링을 추가했다.

### ⚠️ 남은 한계 2건 (스스로 기록)

1. **요청 0.10 m → 실효 0.126 m.** 관측 속도와 smoother 감속으로 계산한 물리 코스팅은
   약 0.3 cm 뿐이라, 2.4 cm 의 대부분은 물리적 밀림이 아니라 **정착 구간의 AMCL `map→odom`
   보정**일 가능성이 높다. → 좁은 공간 계획 시에는 보수적으로 **0.13 m** 로 잡는다.
2. **속도 추종 39%** — 명령 0.10 m/s vs 실측 평균 0.039 m/s.
3. ⚠️ **0.1023 m 는 ground truth 가 아니다.** `map→base_link` 역시 AMCL+EKF 추정값이므로,
   어느 쪽이 물리적으로 맞는지 이 시험은 판정하지 못한다. 바닥 줄자 calibration 이 필요하다.

---

## 6. BE 계약 역공학 — 문서 3개가 서로 다를 때

### 문제

카트 위치를 MQTT 로 보내도 BE 의 구역 판정과 LED 점등이 동작하지 않았다. 그리고 토픽명을
적은 문서 3개가 서로 달랐다.

### 원인 분석

**(a) 브로커를 직접 관측했다.** `mosquitto_sub` 가 없어 paho 로 `#` 전체 구독 스니퍼를
만들었다(읽기 전용, 발행 안 함).

```
[status/target]    115건  ~4.58 Hz
[status/position]   45건  ~1.80 Hz  {"x":-0.008,"y":-0.0,"yaw":0.0591,"timestamp":"..."}
[carts/status]       1건            {"status":"offline"}   ← 리테인 잔재
```

**(b) BE Java 소스를 직접 읽었다.**

| 항목 | 문서에 적힌 것 | 실제 BE 코드 |
|---|---|---|
| 위치 | `carts/{cartId}/telemetry/position` | **`status/position`** |
| RFID | `choll/cart/rfid` | **`status/slot`** (`grep choll/` → 0건) |
| 하트비트 | `carts/status` | **`status/cart`** |

BE 가 읽는 키는 `x`, `y`, `timestamp` **뿐**이다 (`record PositionPayload(x, y, timestamp)`).
EM 이 보내는 `yaw` 는 파싱조차 되지 않고, FE 에는 `TEMPORARY_YAW = ZERO` 상수가 나간다.
→ "yaw 가 반영 안 된다"는 증상의 원인이 EM 이 아니라 BE 라는 것을 특정했다.

**(c) 진짜 블로커를 찾았다.**

```properties
mqtt.position-unit=${MQTT_POSITION_UNIT:pixels}   # ← 기본값이 pixels
```
```java
if (UNIT_METERS.equalsIgnoreCase(positionUnit)) {   // "meters" 일 때만
    ... coordinateConverter.toImagePixels(x, y, map) ...
}
// pixels 이면 이 블록을 통째로 건너뛴다 → 원본 x,y 를 그대로 픽셀로 쓴다
```

EM 이 SLAM 미터 `x=1.235` 를 보내면 BE 는 **픽셀 1.235** 로 읽는다 → 지도 좌상단 구석 →
**구역 판정 전멸 → LED 가 절대 안 켜진다.**

**부수 발견**: 같은 설정이 `NavigationService.toSlamTarget()` 에서 MOVE 의 `target` 을
`null` 로 만들고, EM 브릿지는 `target` 없는 MOVE 를 거부한다. 즉 **BE 의 이동 명령이 EM 에
도달한 적이 없었다** — 그때까지 씨름하던 Nav2 튜닝 문제와 **완전히 별개**였다.

또 하나 — `library_maps` 에 해당 행이 없으면 meters 모드에서 매 메시지마다
`ResourceNotFoundException` 이 나고, 이 예외는 핸들러의 catch 절에 **안 걸려서** 트랜잭션이
깨진다. 그래서 요청서에 **"지도 등록을 meters 전환보다 먼저"** 라는 순서를 명시했다.

### 해결

파일:줄 단위 요청서를 만들어 BE 담당자에게 전달하고, EM 쪽 계약 문서를 정본으로 확정했다.

상행 주행 결과는 신설을 제안하려다 **BE 에 이미 수신부가 있음을 발견**했다. 받는 7종이
ROS `/cart/nav_status` 7종과 정확히 일치해서 **신규 계약 협의 없이 중계만** 붙였다.
제안했던 `requestId` 필드는 불필요했다.

🔴 BE 는 모르는 상태를 `default -> log.warn` 으로 **조용히 버린다.** 그러면 FE 에서 카트가
영원히 "이동 중"으로 남는다. 그래서 **브릿지에서 계약 밖 문자열을 걸러 내고 경고를 남긴다.**

```python
if build_nav_result_payload(status) is None:
    self.get_logger().warning(
        f"계약 밖 주행 상태라 발행하지 않음: {msg.data!r} "
        "(BE는 모르는 값을 조용히 버려 이동 세션이 안 끝난다)"
    )
```

QoS 도 용도별로 나눴다 — 위치는 QoS0(유실돼도 다음 게 온다), 주행 결과는 **QoS1**
(유실되면 BE 세션이 안 끝난다). 구독 측은 `goal_forwarder` 의 래치 발행에 맞춰
TRANSIENT_LOCAL 로 받는다 → 브릿지가 늦게 떠도 현재 상태를 즉시 받아 BE 와 동기화된다.

### 검증 ✅

실브로커 E2E (BE 상태를 건드리지 않으려 테스트 토픽으로 우회):

```
[ROS 발행] /cart/nav_status = IDLE        → [MQTT] {"status":"IDLE"}
[ROS 발행] /cart/nav_status = NAVIGATING  → [MQTT] {"status":"NAVIGATING"}
[ROS 발행] /cart/nav_status = NAVIGATING  ← 중복, 발행 안 됨 ✅
[ROS 발행] /cart/nav_status = SUCCEEDED   → [MQTT] {"status":"SUCCEEDED"}
[ROS 발행] /cart/nav_status = PAUSED      ← 계약 밖, 걸러짐 ✅
[ROS 발행] /cart/nav_status = CANCELED    → [MQTT] {"status":"CANCELED"}

ROS 발행 6건 → MQTT 수신 4건       RESULT: PASS
```

계약 회귀 테스트를 넣어 **BE switch case 7종과의 집합 일치를 강제**했다
(`test_nav_result_states_match_backend_contract`). 어느 한쪽만 바뀌면 여기서 깨진다.

---

## 7. 사서 추종 — 두 가지 구성과 유지거리

### 문제 1 — FE 추종 버튼이 카트에 도달하지 않았다

BE 는 `cmd/move/cart` 로 `FOLLOW_START/PAUSE/STOP` 을 이미 보내고 있었다. 그런데
AI `fe_bridge_node` 는 `SELECT_TARGET` 외 전부 무시하고, EM 브릿지는 **경고 로그만** 남겼다.
아무도 받지 않는 명령이었다.

### 해결

브릿지가 `/cart/follow_mode` 로 **래치(TRANSIENT_LOCAL)** 발행하고, `goal_forwarder` 가
이를 게이트로 쓴다. 래치인 이유: FE 가 추종을 켠 뒤 `goal_forwarder` 가 재기동해도 현재
모드를 즉시 받아야 한다(VOLATILE 이면 버튼을 다시 눌러야 한다).

PAUSE/STOP 은 진행 중 goal 도 취소한다 — 안 그러면 버튼을 눌러도 카트가 마지막 목표까지
계속 간다. 취소 경로를 새로 쓰지 않고 **검증된 `_on_cancel` 을 그대로 탄다**(goal 응답
대기 창의 취소 유실 처리까지 재사용).

### 문제 2 — 사서가 다가오면 카트가 물러선다

AI 의 비례 제어로 거리를 유지하던 시절의 실측:

```
목표 1.00 m — 중앙값 1.076 m (양호)   표준편차 0.411 m   범위 0.315 ~ 2.996 m
  < 0.74 m   후진          151  12.0%   ← 최소 0.315 m 까지 접근
  0.74~1.00  후진(데드존)   389  30.9%
  > 1.26     전진          245  19.5%
후진 명령 469/1257 = 37%,  cmd_v 최소 −0.353 m/s
```

**사람이 자연스럽게 걸으면 거리 유지가 안 된다**는 것이 실측으로 드러났다. 그리고 후진은
사서가 책을 꺼내려 다가올 때 카트가 멀어지는 문제를 만든다.

### 해결 — 후진 요구 자체를 제거

비례 제어를 튜닝하는 대신 **goal 을 사람 위치가 아니라 1 m 앞에 찍었다**
(`approach_distance: 1.0`). 사서가 다가와도 Nav2 는 이미 목표에 도착한 상태라 물러서지
않는다. `0.0` 이면 사람 좌표 자체가 goal 이 되어 카트가 사람을 밀고 들어간다.

안전 요구가 어디서 충족되는지 매핑했다:

| 요구 | 설정 | 위치 |
|---|---|---|
| 후진 금지 | `min_vel_x: 0.0` | `nav2_params.yaml` |
| 전방 물체 시 정지 | `ObstacleFootprint` critic | `nav2_params.yaml` |
| 벽 회피 | `inflation_radius` 0.25/0.30 + 비대칭 footprint | `nav2_params.yaml` |
| 사서에 안 부딪힘 | `approach_distance: 1.0` | `interface.launch.py` |

### ⚠️ 이 값이 나중에 버그를 만들었고, 스스로 잡았다

`approach_distance` 가 **추종 경로와 BE 구역 이동 경로의 공통 통로**에 걸려 있었다.
구역 이동에서도 1 m 당긴 지점이 goal 이 되어 `xy_goal_tolerance 0.35` 와 합쳐 **최대
1.35 m 못 미친 곳에서 SUCCEEDED** → FE 가 "1구역에 도착했어요" 를 띄웠다.

수정은 파라미터를 새로 만들지 않고 **기존 `throttle` 플래그를 재사용**했다 —
추종은 스트림(throttle=True), 구역 이동은 단발(throttle=False)이라 이미 구분되어 있었다.

```python
approach_distance = (
    float(self.get_parameter("approach_distance").value) if throttle else 0.0
)
```

🟡 **이 수정의 실기 재현 검증은 미완이다.** 진단은 코드 추적 기반이다.

### 두 가지 추종 구성

포트폴리오 관점에서 이 부분이 설계 판단이 가장 많이 들어간 곳이다.

| | Nav2 추종 | 단순 추종 |
|---|---|---|
| `legacy_control` | false | true |
| `/cmd_vel` 발행자 | `velocity_smoother` | AI `control_node` |
| AI 역할 | `/target_position` 발행까지 | 방위각·거리 → PID → 직접 구동 |
| 필요 스택 | 라이다+SLAM+AMCL+Nav2+`goal_forwarder` | **라이다만** |
| 후진 방어 | `approach_distance` + `min_vel_x` | `allow_reverse: False` 이중 클램프 |
| 장애물 정지 | Nav2 `ObstacleFootprint` | 정면 ±30° / 0.8 m 정지 |
| 지도 없이 | ❌ | ✅ |
| 장애물 우회 | 🔴 미성립 | 해당 없음(정지만) |

🔴 **동시에 켜면 안 된다.** `/cmd_vel` 발행자가 2개가 되면 두 명령이 번갈아 실려 카트가
예측 불가하게 움직인다. `ros2 topic info /cmd_vel -v` 의 Publisher count 가 유일한 확인
수단이다 — `ros2 node list` 는 유령 노드를 보고하므로 믿을 수 없다.

단순 추종이 지도 없이 성립하는 이유: `control_node` 는 `/target_person`(카메라 방위각)과
`/scan`(라이다 거리) **두 개만** 구독한다. TF·지도·오도메트리를 일절 쓰지 않는다.
반대로 지도 밖에서 AMCL 을 켜 두면 스캔이 지도와 안 맞아 발산하고 `/robot_pose` 가 엉뚱한
좌표를 내보내므로 **켜는 게 오히려 해롭다.**

단순 추종의 후진 방어는 Nav2 와 다른 경로다 — 오차 단계와 PID 출력 단계에서 **이중
클램프** 한다(D항이 음수를 만들 수 있으므로 한 번으로는 부족하다). 전방 장애물 정지는
전진만 0으로 하고 **회전은 유지**해 사서를 계속 바라본다.

⚠️ 임계값(0.8 m)은 `target_distance_m`(1.0)보다 **작아야** 한다 — 같거나 크면 추종 대상
본인이 걸려 카트가 영원히 전진하지 못한다.

### 검증 ✅ 종단 관통

```
=== 추종 파이프라인 감시 90초 ===
  /person_tracks   : 2562건
  /target_person   :  863건        ← Re-ID 등록 성공
  /target_position :  863건        ← 지도 좌표 산출
  /cmd_vel         :  500건 (최대 속도 0.464)

추종 전 : {"x":-0.008,"y":-0.0,  "yaw":0.0591, ...}
추종 후 : {"x":-1.158,"y":0.597, "yaw":-2.1831, ...}   1.79 Hz
```

### 첫 시도 실패를 로그가 아니라 데이터로 특정한 사례

AI 가 다른 터미널에서 돌아 `reid_node` 로그를 읽을 수 없는 상황이었다. Re-ID 등록 게이트
조건을 `person_tracks` bbox 로 **직접 계산하는 프로브**를 만들었다.

```
=== 10초 관측: 샘플 40개 ===
  트랙 ID 분포: {103: 40}          ← FE 모달에서 고른 ID 는 97
  bbox  x:350~638   y:1~472   (화면 640x480)
  화면 면적 대비: 44.1%   ✅ 면적 44.1% <= 50%
  🔴 좌우 잘림 (x 350~638, 여유 4.0px 필요) → crop_side_margin_px 위반
```

원인 2개를 동시에 특정했다 — bbox 우측이 화면 경계에 2 px 까지 붙어 크롭 품질 게이트를
위반했고, ByteTrack ID 가 97 → 103 으로 드리프트해 선택이 거부됐다. **둘 다 사람이
카메라에 너무 가까워 생긴다.**

### 🔴 스스로 기록한 남은 리스크

추종 중 `nav_status` 가 **NAVIGATING ↔ SUCCEEDED 를 90초에 20여 회** 오간다. 1 m 앞 goal
이라 금방 도달하고 곧바로 새 goal 이 오기 때문이다. 그 전이가 `status/nav-result` 로 BE 에
올라간다.

**추종 중에 구역 이동을 걸면 추종이 뱉는 SUCCEEDED 가 그 이동 세션을 즉시 종료시킬 수
있다.** BE 는 반대 방향만 막고 있고 `NavigationService.start` 는 FOLLOWING 여부를 검사하지
않는다. 코드로 막으려면 계약 변경이 필요해 BE 합의 대상으로 남기고, **운용 규칙(추종과
구역 이동을 동시에 걸지 않는다)** 으로 대응했다.

---

## 8. Jetson 통합 메모리 — CUDA OOM 진단

### 문제

원커맨드 기동 스크립트 첫 실행에서 AI 9노드 중 **`reid_node` 하나만** 죽었다.
FE 는 "추종 시작에 실패했어요" 를 띄웠다.

### 원인 분석

```
[reid_node] NvMapMemAllocInternalTagged: 1075072515 error 12
[reid_node] torch.AcceleratorError: CUDA error: out of memory
[reid_node]   File ".../module.py", line 1370, in convert
[reid_node]     return t.to(              ← OSNet 을 GPU 로 올리는 지점
```

`error 12` = ENOMEM (Tegra NvMap 할당기). 그런데 메모리는 남아 있었다.

```
$ free -m
Mem:  7619 total   4319 used   457 free   2841 buff/cache   3025 available
$ tegrastats
RAM 4482/7620MB (lfb 10x4MB) SWAP 2/3810MB
```

**`lfb 10x4MB` 가 결정적이다.** available 3 GB 로 여유가 있어 보이지만, Orin Nano 는
GPU/CPU **통합 메모리**라 CUDA 할당은 **연속 물리 블록**을 요구한다. 최대 연속 빈 블록이
4 MB 뿐이면 총량과 무관하게 실패한다. zram 스왑 3.8 GB 는 2 MB 만 쓰이고 있었다 —
CUDA 할당에는 애초에 쓰이지 못한다.

점유를 집계했다.

| 사용처 | RSS |
|---|---|
| AI (8노드, 그중 `detector_node` 단독 1193 MB) | 1915 MB |
| **VS Code + Claude Code 확장** | **1728 MB** |
| 데스크톱 GUI | 850 MB |
| EM 라이다/SLAM/EKF/MQTT | 458 MB |
| STM 브릿지 | 170 MB |

개발 환경(VS Code)이 AI 스택과 맞먹는 메모리를 쓰고 있었다.

### 해결

두 갈래로 줄였다.

1. **불필요한 것만 내리는 스크립트** — AI 스택 + 데모 무관 GUI 유틸리티만 종료.
   EM 스택과 데스크톱 세션(gnome-shell·Xorg)은 **보존**한다(세션을 끊으면 RViz 를 못 띄운다).
2. **소비자 없는 노드 제외** — launch 인자 2개를 추가해 단순 추종에서 쓰이지 않는
   `target_position_node`(약 100 MB)와 `debug_visualization_node`(115 MB)를 끈다.
   기본값은 `true` 라 기존 동작은 바뀌지 않는다.

### 검증 ✅

```
=== 종료 전 ===  RAM 4480/7620MB (lfb 10x4MB)   available 2989
=== 종료 후 ===  RAM 2970/7620MB (lfb 49x4MB)   available 4501
```

**RAM 1510 MB 확보, `lfb` 연속 블록 10개 → 49개 (4.9배).**

```
[reid_node] [INFO] [reid_node]: Re-ID node started with OSNet_x1_0 (device=cuda)
```

### 같은 세션에서 찾은 두 번째 문제 — AMCL lifecycle 정지

`/cmd_vel` 배선은 맞았는데 `/robot_pose` 가 무발행이었다. TF 에 `odom→base_link` 만 있고
`map→odom` 이 없었다.

```
$ ros2 lifecycle get /amcl         → inactive [2]
$ ros2 lifecycle get /map_server   → inactive [2]
```

런치가 `autostart: "true"` 인데도 lifecycle_manager 가 activate 까지 밀지 못했다
(메모리 압박 하 타임아웃 추정, **근본 원인 미확정**). 수동 activate 후:

```
$ ros2 topic hz /robot_pose        → average rate: 9.984
$ ros2 run tf2_ros tf2_echo map odom
- Translation: [0.022, 0.061, 0.000]
```

→ 기동 스크립트에 **상태 확인 후 configure/activate 를 밀어 올리는 루프**를 넣었다.
이미 `active` 면 no-op 이다. 증상이 "위치가 아예 안 나온다"로만 드러나 원인을 찾기
어려웠기 때문에, 자동 복구와 문서화를 함께 했다.

---

## 9. 테스트 설계 — ROS 없이 검증 가능하게

### 문제

ROS 노드는 실기 없이 검증하기 어렵다. 그런데 실기(카트)는 하나뿐이고 팀원과 공유한다.
카트가 offline 인 날에는 아무것도 검증할 수 없었다.

### 해결 — 순수 모듈 분리

계산 로직을 `rclpy` 를 임포트하지 않는 모듈로 뺐다.

| 모듈 | 내용 | 테스트 |
|---|---|---|
| `nav_logic.py` | `yaw_to_quaternion` · `heading_between` · `orientation_is_unset` · `compute_approach_point` · `should_send_goal` · `make_goal_pose_2d` | **31개** |
| `bridge_logic.py` | MQTT 페이로드 파싱·생성, 상태 정규화, 스로틀 판정 | **27개** |

`conftest.py` 한 줄로 ROS 미설치 환경에서도 임포트가 되게 했다.

```
$ python3 -m pytest choll_nav/test/test_nav_logic.py choll_mqtt_bridge/test/ -q
58 passed in 0.19s
```

**설계가 실제로 효용을 낸 사례**: 카트가 offline 이던 날 노트북에서 브릿지 신규 기능
27개 테스트를 돌려 구현을 검증했다.

### 계약 회귀 테스트

가장 값어치 있었던 테스트는 **집합 일치를 강제하는 것**이다.

```python
def test_nav_result_states_match_backend_contract():
    # BE NavigationService.applyCartNavResult 의 switch case 7종과 1:1
```

BE 가 상태를 추가하거나 EM 이 이름을 바꾸면 이 테스트가 깨진다. 계약은 문서로 지켜지지
않는다 — 테스트로 지켜야 한다.

### 경계값을 의도적으로 테스트한 예

`should_send_goal` 8개 중 하나는 **정확히 경계값**을 통과하는지 본다. 스로틀 간격과 최소
이동거리가 `>` 인지 `>=` 인지가 실제 동작을 바꾸기 때문이다. `compute_approach_point` 는
**standoff 안쪽(사람이 유지거리보다 가까울 때)** 에 로봇 위치를 반환하는지 본다 — 이게
없으면 goal 이 로봇 뒤로 가서 후진이 발생한다.

---

## 10. 미해결 과제

정직하게 남긴다.

| # | 과제 | 상태 |
|---|---|---|
| 1 | **장애물 우회 미성립** — P2P goal 도달은 SUCCEEDED 지만 경로 위 박스를 비켜가지 않는다 | 🔴 시연에서 동적 장애물 시나리오 회피 |
| 2 | **FE 대상 선택 트랙 ID 불일치** — FE 가 보낸 ID 와 현재 ByteTrack ID 가 달라 등록 0건 | 🔴 AI 파트 영역. `auto_select` 로 우회 |
| 3 | **최종 yaw 데드존** — 도달 후 제자리 회전 안 됨(명령 18.1 °/s vs 실측 −0.02 °/s) | 🔴 후보 `min_speed_theta 0.60`, 미적용 |
| 4 | `nav.launch.py` 속도 인자 개선안(`RewrittenYaml` 리스트 원소 치환 불가 우회) | ⚠️ stash 보관, 팀원 작업과 겹쳐 보류 |
| 5 | BE `MQTT_POSITION_UNIT=meters` + `library_maps` 등록 | ⚠️ 외부 의존, 미확인 |
| 6 | 단순 추종에서 FE 추종 정지 버튼 무력 (`reid_node` 외부 리셋 진입점 없음) | ⚠️ AI 파트 영역 |
| 7 | `cmd_vel` 중재자(mux) — 추종과 구역 이동 동시 지원 | 설계 합의, 미구현 |
| 8 | 휠 오도메트리 scale 정식 보정 (180°/360° ×3+3 절차) | 미수행 |
| 9 | STM32 재부팅 탐지 → 엔코더 rebaseline | 미구현. 현재는 EKF 마할라노비스 rejection 5.0 으로 스파이크만 걸러 낸다 (**근본 대책 아님**) |
| 10 | ground truth 부재 — 거리 검증이 추정값끼리의 비교 | ⚠️ 바닥 줄자 calibration 필요 |

### 방법론상 명시해 둔 한계

- `ObstacleFootprint.scale` A/B 는 **경로가 달라 통제된 비교가 아니다** — +0.008 m 를
  개선의 증거로 읽으면 안 된다.
- scan endpoint 의 occupied 셀 적중률(42~43%)은 **양자화 지배 지표라 쓰지 말 것.**
- `/odom_rf2o` 의 pose 를 디버깅·시각화 기준으로 믿으면 안 된다(드리프트율 비일정).
- 매핑 중 조작자 다리가 스캔에 들어가는 영향을 **분리 측정하지 못했다.**
- BT 주석의 후방 유효율 수치는 실측했으나 **원본 로그를 보존하지 못했다.**

---

## 개인 GitHub 로 올릴 때

이 저장소는 팀 GitLab(`lab.ssafy.com`)이 원본이다. 개인 계정으로 올린다면:

```bash
git remote add github git@github.com:<계정>/<저장소>.git
git push github <브랜치>:main
```

- 자격증명은 저장소에 없다 — 런치 인자와 환경변수로 받는다.
- 브로커 주소 `i15c101.p.ssafy.io` 는 SSAFY 제공 **데모용 임시 인프라**로 프로젝트 종료와
  함께 회수된다. 5개 파일에 하드코딩돼 있으나 다른 파트 코드까지 걸쳐 있어 환경변수화는
  팀 합의 대상으로 남겼다.
- 팀 저장소 전체를 개인 계정에 올리는 것은 **팀 동의를 먼저 받을 것.**
