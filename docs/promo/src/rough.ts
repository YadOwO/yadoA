// 手绘线条：和 App Store 截图页同一套算法，按种子生成，同一个种子每次画出来一样。

export function rng(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function smooth(pts: [number, number][], closed = false): string {
  const n = pts.length;
  const f = (v: number) => v.toFixed(1);
  const g = (i: number) => (closed ? pts[(i + n) % n] : pts[Math.max(0, Math.min(n - 1, i))]);
  let d = `M${f(pts[0][0])} ${f(pts[0][1])}`;
  const last = closed ? n : n - 1;
  for (let i = 0; i < last; i++) {
    const p0 = g(i - 1), p1 = g(i), p2 = g(i + 1), p3 = g(i + 2);
    d += `C${f(p1[0] + (p2[0] - p0[0]) / 6)} ${f(p1[1] + (p2[1] - p0[1]) / 6)} ${f(p2[0] - (p3[0] - p1[0]) / 6)} ${f(p2[1] - (p3[1] - p1[1]) / 6)} ${f(p2[0])} ${f(p2[1])}`;
  }
  return d + (closed ? 'Z' : '');
}

/** 一条略带起伏的横线（下划线、分隔线）。 */
export function rulePath(w: number, seed: number, amp = 1.2, y = 3, step = 22): string {
  const R = rng(seed);
  const pts: [number, number][] = [];
  const ph = R() * 6.28, ph2 = R() * 6.28;
  const n = Math.max(3, Math.round(w / step));
  for (let i = 0; i <= n; i++) {
    const x = (i / n) * w;
    pts.push([x, y + amp * (Math.sin((i / n) * 6.28 * 1.6 + ph) * 0.7 + Math.sin((i / n) * 6.28 * 4.3 + ph2) * 0.3)]);
  }
  return smooth(pts);
}

/**
 * 手绘的一段圆弧：圆心 (cx, cy)，半径 r，从角度 a0 到 a1（弧度），半径上带一点抖动。
 * 用来画手机两侧的震动纹「( ( (」「) ) )」。
 */
export function roughArc(cx: number, cy: number, r: number, a0: number, a1: number, seed: number, amp = 1.6): string {
  const R = rng(seed);
  const n = 7;
  const ph = R() * 6.28;
  const pts: [number, number][] = [];
  for (let i = 0; i <= n; i++) {
    const a = a0 + ((a1 - a0) * i) / n;
    const rr = r + amp * Math.sin((i / n) * 6.28 * 1.3 + ph) + (R() - 0.5) * amp * 0.6;
    pts.push([cx + Math.cos(a) * rr, cy + Math.sin(a) * rr]);
  }
  return smooth(pts);
}
