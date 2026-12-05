export class PetGestureDetector {
  private lastAngle: number | null = null;
  private lastTime = 0;
  private sweepStart = 0;
  private accumulatedAngle = 0;
  private lastDirection = 0;
  private lastTriggerAt = -Infinity;

  reset(): void {
    this.lastAngle = null;
    this.accumulatedAngle = 0;
    this.lastDirection = 0;
    this.sweepStart = 0;
  }

  feed(
    point: { x: number; y: number } | null,
    center: { x: number; y: number } | null,
    nowSec: number
  ): boolean {
    if (!point || !center) {
      this.reset();
      return false;
    }
    if (nowSec - this.lastTriggerAt < 4.0) {
      this.reset();
      return false;
    }
    if (this.lastAngle !== null && nowSec - this.lastTime > 0.45) {
      this.reset();
    }
    const dx = point.x - center.x;
    const dy = point.y - center.y;
    const radius = Math.hypot(dx, dy);
    if (radius < 8.0) return false;

    const angle = Math.atan2(dy, dx);
    this.lastTime = nowSec;
    if (this.lastAngle === null) {
      this.lastAngle = angle;
      this.sweepStart = nowSec;
      return false;
    }
    let delta = angle - this.lastAngle;
    this.lastAngle = angle;
    while (delta > Math.PI) delta -= 2 * Math.PI;
    while (delta < -Math.PI) delta += 2 * Math.PI;

    if (Math.abs(delta) < 0.04) return false;
    if (Math.abs(delta) > 1.6) {
      this.reset();
      this.lastAngle = angle;
      this.sweepStart = nowSec;
      return false;
    }

    const dir = delta > 0 ? 1 : -1;
    if (this.lastDirection !== 0 && dir !== this.lastDirection) {
      this.accumulatedAngle = delta;
      this.lastDirection = dir;
      this.sweepStart = nowSec;
      return false;
    }
    if (this.lastDirection === 0) {
      this.lastDirection = dir;
      this.sweepStart = nowSec;
    }
    this.accumulatedAngle += delta;
    if (nowSec - this.sweepStart > 2.6) {
      this.accumulatedAngle = delta;
      this.sweepStart = nowSec;
      return false;
    }
    if (Math.abs(this.accumulatedAngle) >= 2 * Math.PI * 1.15) {
      this.reset();
      this.lastTriggerAt = nowSec;
      return true;
    }
    return false;
  }
}
