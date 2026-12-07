import { Fragment, useEffect, useRef } from 'react';
import type { RefObject } from 'react';
import { SurePesaMark } from './SurePesaMark';

/**
 * Motion primitives for the "dusk over water" look shared with the customer app.
 * Everything here animates transform and opacity only, and settles immediately when the
 * visitor asks for reduced motion.
 */

export const prefersReducedMotion = () =>
  typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/**
 * Decorative dusk horizon: night sky, a sun rising behind a planet-like arc with a glowing
 * rim, its reflection on the water and a slowly drifting grid. Purely visual (aria-hidden).
 */
export function Horizon({ variant = 'hero' }: { variant?: 'hero' | 'panel' | 'banner' | 'page' }) {
  return (
    <div className={`horizon hz-${variant}`} aria-hidden="true">
      <div className="hz-sky" />
      <div className="hz-stars"><i /><i /><i /></div>
      <div className="hz-sun" />
      <div className="hz-arc" />
      <div className="hz-water"><div className="hz-grid" /></div>
      <div className="hz-reflect" />
      <div className="hz-glint-track"><div className="hz-glint" /></div>
    </div>
  );
}

/** Branded launch screen while the session is being checked (replaces a blank page). */
export function Splash() {
  return (
    <div className="splash" role="status" aria-label="Loading SurePesa for Business">
      <Horizon variant="panel" />
      <div className="splash-mark">
        <span className="splash-halo" />
        <SurePesaMark className="brand-mark" />
      </div>
    </div>
  );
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

/**
 * Reveals every [data-reveal] element inside the container as it scrolls into view.
 * Content stays visible without JavaScript: the hidden starting state only applies once
 * the observer is running (html.reveal-ready).
 */
export function useReveal(container: RefObject<HTMLElement>, deps: unknown[] = []) {
  useEffect(() => {
    const root = container.current;
    if (!root) return;
    const items = Array.from(root.querySelectorAll<HTMLElement>('[data-reveal]:not(.is-in)'));
    if (prefersReducedMotion() || !('IntersectionObserver' in window)) {
      items.forEach((el) => el.classList.add('is-in'));
      return;
    }
    document.documentElement.classList.add('reveal-ready');
    const io = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          entry.target.classList.add('is-in');
          io.unobserve(entry.target);
        }
      },
      { rootMargin: '0px 0px -8% 0px', threshold: 0.12 },
    );
    items.forEach((el) => io.observe(el));
    return () => io.disconnect();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
}

/** Gentle 3D tilt toward the pointer (fine pointers only). Writes a transform, nothing else. */
export function useTilt<T extends HTMLElement>(max = 6) {
  const ref = useRef<T>(null);
  useEffect(() => {
    const el = ref.current;
    if (!el || prefersReducedMotion() || !window.matchMedia('(hover: hover) and (pointer: fine)').matches) return;
    let frame = 0;
    const move = (e: PointerEvent) => {
      const r = el.getBoundingClientRect();
      const x = (e.clientX - r.left) / r.width - 0.5;
      const y = (e.clientY - r.top) / r.height - 0.5;
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => {
        el.style.transform = `perspective(1100px) rotateX(${(-y * max).toFixed(2)}deg) rotateY(${(x * max).toFixed(2)}deg)`;
      });
    };
    const leave = () => {
      cancelAnimationFrame(frame);
      el.style.transform = '';
    };
    el.addEventListener('pointermove', move);
    el.addEventListener('pointerleave', leave);
    return () => {
      cancelAnimationFrame(frame);
      el.removeEventListener('pointermove', move);
      el.removeEventListener('pointerleave', leave);
    };
  }, [max]);
  return ref;
}

/**
 * One delegated listener that lets any `.spot` card carry a soft glow under the pointer.
 * The glow is a pseudo-element moved with transform (see horizon.css), so nothing repaints.
 */
export function useSpotlight() {
  useEffect(() => {
    if (!window.matchMedia('(hover: hover) and (pointer: fine)').matches) return;
    let frame = 0;
    const move = (e: PointerEvent) => {
      const card = (e.target as Element | null)?.closest?.('.spot') as HTMLElement | null;
      if (!card) return;
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => {
        const r = card.getBoundingClientRect();
        card.style.setProperty('--mx', `${e.clientX - r.left}px`);
        card.style.setProperty('--my', `${e.clientY - r.top}px`);
      });
    };
    document.addEventListener('pointermove', move, { passive: true });
    return () => {
      cancelAnimationFrame(frame);
      document.removeEventListener('pointermove', move);
    };
  }, []);
}

/** Splits a headline into words that rise in one after another. */
export function RiseWords({ text, start = 0 }: { text: string; start?: number }) {
  const words = text.split(' ');
  return (
    <>
      {words.map((w, i) => (
        <Fragment key={`${w}-${i}`}>
          <span className="rise-word">
            <span style={{ ['--w' as string]: start + i }}>{w}</span>
          </span>
          {i < words.length - 1 ? ' ' : ''}
        </Fragment>
      ))}
    </>
  );
}
