import { SurePesaMark } from './SurePesaMark';

/** SurePesa for Business wordmark with the SURECOM-style mark. */
export function Brand({ inverse = false }: { inverse?: boolean }) {
  return (
    <div className={`brand${inverse ? ' inverse' : ''}`}>
      <SurePesaMark className="brand-mark" />
      <span>
        <span className="brand-sure">Sure</span><span className="brand-pesa">Pesa</span> <small>for Business</small>
      </span>
    </div>
  );
}
