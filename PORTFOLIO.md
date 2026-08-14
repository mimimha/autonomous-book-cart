# 쫄래쫄래 — 사서 추종 자율주행 북카트

> SSAFY 15기 자율 프로젝트 (C101) · 6인 팀 · 2026-07 ~ 2026-08
> **담당: 임베디드(EM) — Jetson Orin Nano 상의 SLAM / Nav2 / 센서 융합 / MQTT 브릿지**

도서관 사서를 따라다니며 구역별 도서 정리를 돕는 ROS 2 기반 자율주행 북카트.
Face Recognition 이 아닌 **Person Re-ID** 로 동일 인물을 추적하고, SLAM 지도 위에서
구역 이동·도착 판정·슬롯 LED 점등까지 연결한다.

기술 상세와 실측 근거는 **[docs/PORTFOLIO_TECHNICAL.md](docs/PORTFOLIO_TECHNICAL.md)**.

---

## 담당 범위

```
                        [ 내가 담당한 영역 ]
  ┌───────────────────────────────────────────────────────────────┐
  │  YDLIDAR X4 Pro ──/scan_raw──┬──► rf2o (레이저 오도메트리)      │
  │                              └──► scan_mask_node ──/scan──┐    │
  │                                                            │    │
  │  STM32 엔코더 ──► wheel_odometry ─┐                        │    │
  │                  zupt_node ───────┼──► EKF ──odom→base_link│    │
  │                  odom_covariance ─┘                        │    │
  │                                                            ▼    │
  │                                        slam_toolbox / AMCL      │
  │                                             │ map→odom          │
  │                                             ▼                   │
  │                              cart_pose_publisher ──/robot_pose  │
  │                                             │                   │
  │  Nav2 (경로계획·제한 BackUp BT) ◄──goal──  goal_forwarder       │
  │        │                                    ▲                   │
  │        └──/cmd_vel──► STM32 차동구동        │                   │
  │                                    choll_mqtt_bridge            │
  └────────────────────────────────────────────┼──────────────────┘
                                                │ MQTT
  AI (YOLOv10s·ByteTrack·OSNet) ──/target_position┘   Backend ── Frontend
```

| 구성 요소 | 내용 |
|---|---|
| `choll_slam_bringup` | 라이다·rf2o·EKF 런치, `scan_mask_node` · `zupt_node` · `odom_covariance_node` |
| `choll_nav` | `cart_pose_publisher`(`/robot_pose`), `goal_forwarder`(goal 중재·추종 게이트) |
| `choll_nav2` | Nav2 파라미터, 제한 recovery BackUp 커스텀 BT, localization 런치 |
| `choll_mqtt_bridge` | MQTT ↔ ROS 2 양방향 브릿지 (BE 계약 구현) |
| `scripts/` | 원커맨드 기동·안전 종료·메모리 확보·MQTT 스니퍼·자기차폐 산정 |

---

## 핵심 성과 5개

### ① 정지 중 자세 드리프트 24° → 2.91° — ZUPT + EKF 3소스 융합

**문제**: `/cmd_vel` 이 0건인 90초 동안 지도상 yaw 가 **24°** 흘렀다. 레이저 스캔매칭이
정지 상태에서도 "움직였다"고 보고했기 때문.

**조치**: 휠 yaw 는 좌측 구동 슬립(전진 4.79% / 후진 11.86%, 밀기 대조 0.74%) 때문에
못 믿는다는 것을 실측으로 확인 → **yaw 는 rf2o, vx 는 휠, 휠 yaw 는 버린다**는 비대칭
융합을 공분산으로 선언. 여기에 엔코더가 완전히 멈췄을 때만 zero-velocity 를 주장하는
**ZUPT 노드**를 세 번째 소스로 추가.

**결과**: 정지 90초 yaw 표류 **2.908°** (기준 3° 이내), x/y 표류 0.005 / 0.001 m.
융합의 유효성을 보여주는 직접 증거 — 루프 클로저 직후 EKF yaw **+7.4°** vs 휠 **−56.6°**.

### ② rf2o 드리프트 −0.4°/s 의 원인이 "내가 켠 마스킹"이었음을 통제 실험으로 규명

**문제**: 카트 프레임이 라이다에 상시 장애물로 잡혀 Nav2 경로계획이 전멸했다. 드라이버
`ignore_array` 로 7섹터를 잘랐더니, 이번엔 정지 상태에서 yaw 가 **−0.4°/s 로 단조** 흘렀다.

**조치**: 조건을 바꾼 **통제 실험 4회**로 마스킹 자체가 원인임을 특정. 스캔의 19.3%가
무효가 되면 rf2o 가 range 이미지 경계에서 허위 gradient 를 만들고, 반대로 고정된 구조물
포인트는 스캔매칭을 **붙잡아 주는** 역할을 하고 있었다. → 토픽을 분기해 rf2o 에는 원본
`/scan_raw` 를, 나머지에는 마스킹된 `/scan` 을 주는 별도 노드로 이관. 이후 각도 기반
마스킹을 **박스 판정**으로 교체해 카트를 옮겨도 재산정이 필요 없게 만들었다.

**결과**: 누적 드리프트 0(진동만), `map→base` 가 `odom→base` 와 완전 일치.
전방 제거 0빔 — **정면 벽을 더 이상 지우지 않는다**(이전 구현은 0.357 m 까지 지웠다).

### ③ Nav2 회전 발진의 진짜 원인은 모터 데드존 — 부호반전 53회 → 2회

**문제**: Nav2 가 목표를 향해 제자리에서 좌우로 발진하고 SUCCEEDED 에 도달하지 못했다.
플래너·컨트롤러 파라미터를 의심했으나 3일간 원인 미확정으로 남았다.

**조치**: 명령과 실제 PWM 을 동시에 기록해 대조 → 회전 명령의 **33.8%가 모터 데드존
미만**이라 바퀴가 아예 돌지 않았다. 제어기 문제가 아니라 액추에이터 문제였다.
데드존 보상을 STM 브릿지에 넣고 동일 목표로 A/B.

**결과**

| | 보상 없음 | 보상 1.2 |
|---|---|---|
| `angular.z` 부호반전 | **53회** | **2회** |
| yaw 거동 | ±7° 진동 | 단조 수렴 |
| `/stm/pwm = 0,0` 비율 | 20.7% | 71.4% |

### ④ 후진 정책 — "금지"에서 "유계 허용"으로, 근거를 실측으로 갈아치움

**문제**: 벽 근접 시 Nav2 가 `Spin → Collision Ahead - Exiting Spin` 으로 정체했다.
회전할 공간이 없으니 공간을 만드는 동작이 필요했지만, 팀 규칙은 "후진 절대 금지"였다.

**조치**: 금지의 근거 3개를 하나씩 검증 → **2개가 무효**였다. ① 후방 라이다 미커버 →
실측 유효율은 좌우와 동일 ③ behavior_server 가 smoother 를 우회 → `SetRemap` 도입 후
4개 플러그인 전부 smoother 를 통과. 남은 ②(STM 방향전환 홀드)는 정지에서 출발하면
타지 않는다. → recovery 에서만 0.10 m 후진을 허용하는 커스텀 BT 를 만들고, 반복이
구조적으로 유계임을 확인(RoundRobin 4자식 × retries 6 → 최대 2회 = 0.20 m).

안전은 Nav2 의 collision prediction 에 맡겼다. 설치본에 `.cpp` 가 없어 `.so` 를
**역어셈블**해 임계값이 253(INSCRIBED)이 아니라 **254(LETHAL)** 임을 확정했다.

**결과**: 빈 공간 0.10 m 후진 SUCCEEDED(요청 0.100 vs 실측 0.1023 m) /
후방 장애물 시 **2 ms 만에 거부, 음수 `/cmd_vel` 0건, 이동 0.0000 m**.

### ⑤ BE MQTT 계약을 역공학해 "위치가 도달해도 기능이 죽는" 원인 특정

**문제**: 문서 3개가 서로 다른 토픽명을 적고 있었고, BE 로 위치를 보내도 구역 판정과
LED 가 동작하지 않았다.

**조치**: 브로커를 `#` 로 전체 구독하는 스니퍼를 만들어 실제 트래픽을 관측하고, BE
Java 소스를 직접 읽어 계약을 확정. 문서에 있던 `carts/{cartId}/telemetry/position` ·
`choll/cart/rfid` 는 **BE 코드에 존재하지 않았다**.

발견한 진짜 블로커: `mqtt.position-unit` 기본값이 `pixels` 여서 BE 가 SLAM 미터 `x=1.235` 를
**픽셀 1.235** 로 해석 → 지도 좌상단 구석 → 구역 판정 전멸 → LED 가 절대 안 켜진다.
같은 설정이 MOVE 명령의 `target` 도 `null` 로 만들어 **BE 이동 명령이 EM 에 도달한 적이
없었다** — Nav2 튜닝 문제와 완전히 별개였다.

**결과**: 정본 계약표 확정 + BE 담당자에게 파일:줄 단위 요청서 전달. 상행
`status/nav-result` 는 BE 에 이미 수신부가 있음을 발견해 **신규 계약 협의 없이 중계만**
붙였고, BE 가 모르는 값을 조용히 버려 세션이 안 끝나는 문제를 브릿지에서 필터링으로 막았다.

---

## 엔지니어링 방식

**프레임워크 독립 순수 모듈** — `nav_logic.py` · `bridge_logic.py` 는 `rclpy` 를
임포트하지 않는다. 덕분에 ROS 미설치 환경에서 **58개 단위 테스트**(31 + 27)가 그대로
돌아간다. 카트가 offline 이던 날 노트북에서 구현을 검증한 실제 사례가 있다.
그중 하나는 **BE 의 switch case 7종과 집합 일치를 강제하는 계약 회귀 테스트**로,
어느 한쪽이 바뀌면 테스트가 깨진다.

**측정으로 자기 가정을 무너뜨린 기록** — 이 저장소의 `[fix]` 커밋 절반이 그렇다.
카트 치수 좌우/전후 뒤바뀜, 라이다 TF x 0.30 → 0.05, 대칭 박스 가정, 후진 금지 근거,
collision threshold 253 → 254, 감속비 100:1 → 51:1. 코드 주석에 "이전에 X라고 쓴
계산은 틀렸다. 정정함" 형태로 남겨 뒀다.

**안 되는 것을 안 된다고 쓴 기록** — 6,000줄 넘는 테스트 로그에서 ✅ / 🟡 / 🔴 / ⚠️ 를
구분해 왔다. 장애물 우회 미성립, 최종 yaw 데드존, ground truth 부재(추정값끼리 비교하고
있음을 명시)는 해결되지 않은 채로 기록돼 있다.

---

## 기술 스택

| 영역 | 사용 기술 |
|---|---|
| 플랫폼 | Jetson Orin Nano 8GB (JetPack 6.x · Ubuntu 22.04 arm64), STM32 NUCLEO, Raspberry Pi |
| 미들웨어 | ROS 2 Humble, colcon, Fast DDS |
| SLAM / Nav | slam_toolbox, AMCL, Nav2 (DWB · BehaviorTree.CPP), robot_localization EKF |
| 센서 | YDLIDAR X4 Pro (128000 baud), 휠 엔코더, RGB 카메라 |
| 통신 | MQTT (paho), UART Serial |
| 언어·도구 | Python 3.10 (ruff · pytest), C++, Bash |

**팀 구성**: FE(React+TS) · BE(Spring Boot+MySQL+MQTT) · AI(YOLOv10s TensorRT·ByteTrack·
OSNet Re-ID) · EM(본인 담당 영역 + 모터·RFID·LED 협업)

---

## 문서

| 문서 | 내용 |
|---|---|
| [docs/PORTFOLIO_TECHNICAL.md](docs/PORTFOLIO_TECHNICAL.md) | 기술 상세 — 문제·원인분석·해결·실측 검증 |
| [tests/TEST_LOG.md](tests/TEST_LOG.md) | 실측 원장 (원본 출력 포함, 2026-07-27 ~) |
| [embedded/Lidar/README.md](embedded/Lidar/README.md) | 셋업·검증 절차 (STEP A~E) |
| [embedded/Lidar/scripts/README.md](embedded/Lidar/scripts/README.md) | 운영·진단 스크립트 |
| [embedded/Lidar/docs/ROS2_API.md](embedded/Lidar/docs/ROS2_API.md) | ROS 2 토픽 계약 (AI-EM 명세 대조) |
| [embedded/CLAUDE.md](embedded/CLAUDE.md) | MQTT 계약 정본 (BE 소스 실측 확정) |
| [embedded/Lidar/docs/HANDOFF_JETSON.md](embedded/Lidar/docs/HANDOFF_JETSON.md) | 실기 인계 — 미해결 과제·기준선 수치 |

> ⚠️ 브로커 주소 `i15c101.p.ssafy.io` 는 SSAFY 가 제공한 **데모용 임시 인프라**로,
> 프로젝트 종료와 함께 회수된다. 자격증명은 저장소에 없다(런치 인자·환경변수).
