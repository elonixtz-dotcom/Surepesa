import { useEffect, useRef } from 'react';
import { SurePesaMark } from './SurePesaMark';

export const prefersReducedMotion = () =>
  typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

export function Splash() {
  return <div className="prism-splash prism-atmosphere" role="status" aria-label="Loading SurePesa for Business">
    <SurePesaMark size={50} />
  </div>;
}

const NUMBER = /^([^\d-]*)(-?[\d,]+(?:\.\d+)?)(.*)$/;

/**
 * Counts a displayed number up from zero on first mount ("45,500", "3", "99.5%").
 * Screen readers get the final value straight away; the animated digits are hidden from them.
 */
export function CountUp({ value, duration = 1100, delay = 0 }: { value: string; duration?: number; delay?: number }) {
  const ref = useRef<HTMLSpanElement>(null);
  const match = NUMBER.exec(value);

  useEffect(() => {
    const el = ref.current;
    if (!el || !match) return;
    const [, prefix, raw, suffix] = match;
    const target = Number(raw!.replace(/,/g, ''));
    const decimals = raw!.includes('.') ? raw!.split('.')[1]!.length : 0;
    const grouped = raw!.includes(',') || Math.abs(target) >= 1000;
    const format = (n: number) =>
      prefix + n.toLocaleString('en-US', { minimumFractionDigits: decimals, maximumFractionDigits: decimals, useGrouping: grouped }) + suffix;
    if (prefersReducedMotion() || !Number.isFinite(target) || target === 0) {
      el.textContent = value;
      return;
    }
    let frame = 0;
    let start = 0;
    el.textContent = format(0);
    const tick = (now: number) => {
      if (!start) start = now + delay;
      const t = Math.min(Math.max((now - start) / duration, 0), 1);
      const eased = t === 1 ? 1 : 1 - Math.pow(2, -10 * t); // ease-out expo
      el.textContent = t === 1 ? value : format(target * eased);
      if (t < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
    // Only on mount and when the value itself changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [value]);

  if (!match) return <>{value}</>;
  return (
    <>
      <span className="visually-hidden">{value}</span>
      <span ref={ref} aria-hidden="true">{value}</span>
    </>
  );
}
