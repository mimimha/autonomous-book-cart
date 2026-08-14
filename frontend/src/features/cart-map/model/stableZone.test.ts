import { describe, expect, it } from 'vitest';

import {
  INITIAL_ZONE_STREAK,
  REQUIRED_CONSECUTIVE_SAMPLES,
  isStable,
  observeZone,
  settledStreak,
} from './stableZone';

/** 같은 구역을 n번 연속 관찰한 결과 */
function observeRepeatedly(zone: number | null, times: number) {
  let streak = INITIAL_ZONE_STREAK;
  for (let i = 0; i < times; i += 1) {
    streak = observeZone(streak, zone);
  }
  return streak;
}

describe('stableZone', () => {
  it('초기 상태는 확정이 아니다', () => {
    expect(isStable(INITIAL_ZONE_STREAK)).toBe(false);
  });

  it('같은 구역이 이어지면 카운트를 올린다', () => {
    expect(observeRepeatedly(0, 1).count).toBe(1);
    expect(observeRepeatedly(0, 2).count).toBe(2);
  });

  it('연속 관찰이 기준치에 닿아야 확정된다', () => {
    expect(isStable(observeRepeatedly(0, REQUIRED_CONSECUTIVE_SAMPLES - 1))).toBe(false);
    expect(isStable(observeRepeatedly(0, REQUIRED_CONSECUTIVE_SAMPLES))).toBe(true);
  });

  it('구역이 바뀌면 카운트를 1부터 다시 센다', () => {
    const settled = observeRepeatedly(0, REQUIRED_CONSECUTIVE_SAMPLES);
    const switched = observeZone(settled, 1);
    expect(switched).toEqual({ zone: 1, count: 1 });
    expect(isStable(switched)).toBe(false);
  });

  it('구역 밖(null)도 똑같이 연속 관찰을 요구한다', () => {
    // 한 샘플 튄 것으로 "구역을 떠났다"가 확정되면 재진입 안내가 다시 나간다
    const inside = observeRepeatedly(0, REQUIRED_CONSECUTIVE_SAMPLES);
    expect(isStable(observeZone(inside, null))).toBe(false);
    expect(isStable(observeRepeatedly(null, REQUIRED_CONSECUTIVE_SAMPLES))).toBe(true);
  });

  it('카운트는 기준치에서 멈춘다 (무한히 커지지 않는다)', () => {
    expect(observeRepeatedly(0, REQUIRED_CONSECUTIVE_SAMPLES + 10).count).toBe(
      REQUIRED_CONSECUTIVE_SAMPLES,
    );
  });

  it('settledStreak은 곧바로 확정 상태다', () => {
    expect(isStable(settledStreak(1))).toBe(true);
    expect(settledStreak(1).zone).toBe(1);
    // 구역 밖으로 복구된 경우도 확정으로 본다
    expect(isStable(settledStreak(null))).toBe(true);
  });
});
