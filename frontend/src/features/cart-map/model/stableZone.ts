/**
 * 구역 판정 안정화 — 같은 구역이 연속 몇 번 관찰돼야 "확정"으로 볼지 센다.
 *
 * 카트 위치는 오차를 안고 온다. 구역 경계 근처(예: 800 서가 정차점 x 53.0%와 Z2 경계 x 55.1%는
 * 약 11cm 거리)에서는 좌표가 조금만 흔들려도 판정이 매 샘플 들락날락하고, 그때마다 도착 모달이
 * 다시 뜬다. 한 샘플만 보고 판정하지 않고 연속 관찰을 요구해 이 깜빡임을 없앤다.
 *
 * 규칙은 BE `StableZoneTracker`와 같다 — 양쪽이 다른 기준으로 판정하면
 * 화면의 구역과 DB·LED의 구역이 어긋난다.
 */

/** BE StableZoneTracker.REQUIRED_CONSECUTIVE_SAMPLES와 같은 값 (연속 3회) */
export const REQUIRED_CONSECUTIVE_SAMPLES = 3;

export interface ZoneStreak {
  /** 관찰 중인 구역 인덱스 (구역 밖이면 null) */
  zone: number | null;
  /** 연속 관찰 횟수 — REQUIRED_CONSECUTIVE_SAMPLES에서 멈춘다(무한히 커질 이유가 없다) */
  count: number;
}

/** 아직 아무것도 관찰하지 않은 초기 상태 */
export const INITIAL_ZONE_STREAK: ZoneStreak = { zone: null, count: 0 };

/**
 * 새 관찰 하나를 반영한다. 직전과 같은 구역이면 카운트를 올리고, 다르면 1부터 다시 센다.
 *
 * `null`(구역 밖)도 똑같이 센다 — "구역을 떠났다"에도 연속 관찰을 요구해야
 * 한 샘플 튄 것 때문에 재진입 안내가 다시 나가는 일이 없다.
 */
export function observeZone(previous: ZoneStreak, zone: number | null): ZoneStreak {
  const count = previous.zone === zone ? previous.count + 1 : 1;
  return { zone, count: Math.min(count, REQUIRED_CONSECUTIVE_SAMPLES) };
}

/** 이 구역을 확정으로 볼 수 있는가 */
export function isStable(streak: ZoneStreak): boolean {
  return streak.count >= REQUIRED_CONSECUTIVE_SAMPLES;
}

/**
 * 이미 확정된 상태로 시작한다 (REST 재조회 복구용).
 * 서버가 알려준 구역은 이미 BE에서 안정화를 거친 값이라 다시 셀 필요가 없다.
 */
export function settledStreak(zone: number | null): ZoneStreak {
  return { zone, count: REQUIRED_CONSECUTIVE_SAMPLES };
}
