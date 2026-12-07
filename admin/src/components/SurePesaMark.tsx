import { useId } from 'react';

/**
 * The SurePesa mark in the SURECOM style: a red U-shield with an orange tick cutting through it.
 * The same shapes are in tools/brand/make_logo.py, which makes the favicons and app icons.
 */
export function SurePesaMark({ className, size }: { className?: string; size?: number }) {
  const mask = `spk-${useId().replace(/:/g, '')}`;
  return (
    <svg className={className} width={size} height={size} viewBox="0 0 100 100" aria-hidden="true" focusable="false">
      <defs>
        <mask id={mask}>
          <rect x="-10" y="-10" width="120" height="120" fill="#fff" />
          <path d={TICK} fill="#000" stroke="#000" strokeWidth="6.4" strokeLinejoin="round" />
        </mask>
      </defs>
      <path d={SHIELD} fill="#EC2434" mask={`url(#${mask})`} />
      <path d={TICK} fill="#F28220" />
    </svg>
  );
}

const SHIELD = 'M16 12H39V54A11 11 0 0 0 61 54V12H84V54A34 34 0 0 1 16 54Z';
const TICK = 'M19 47L27 41L46 62L86 3L94 9L47 80Z';
