import type { ReactNode } from 'react';
import { Brand } from './Brand';
import { merchantHref } from '../lib/site-paths';

export function PrismJourney({ title, detail, context, action, stage, children }: {
  title: string;
  detail: string;
  context?: ReactNode;
  action?: ReactNode;
  stage?: number;
  children: ReactNode;
}) {
  return (
    <div className="prism-journey prism-atmosphere" data-stage={stage}>
      <header className="prism-container prism-journey-header">
        <a href={merchantHref('/')} aria-label="SurePesa for Business home"><Brand /></a>
        {action ?? <a className="prism-text-link" href={merchantHref('/')}>← Back to Business</a>}
      </header>
      <main className="prism-container prism-journey-grid">
        <aside className="prism-journey-context">
          <p className="prism-kicker">SurePesa for Business</p>
          <h2>{title}</h2>
          <p>{detail}</p>
          {context}
        </aside>
        <div className="prism-journey-panel">{children}</div>
      </main>
    </div>
  );
}
