import { useEffect, useRef, useState } from 'react';
import { merchantHref, merchantPathname } from '../lib/site-paths';
import { Brand } from '../components/Brand';
import { Horizon, RiseWords, useReveal, useSpotlight, useTilt } from '../components/Motion';

const solutions = [
  {
    number: '01',
    title: 'Accept payments in person',
    description: 'Give customers convenient ways to pay at your counter with QR-based checkout and supported POS devices.',
    tags: ['QR payments', 'POS devices', 'Cashier access'],
  },
  {
    number: '02',
    title: 'Collect payments remotely',
    description: 'Create payment requests and share payment links when customers are not standing in front of you.',
    tags: ['Payment requests', 'Payment links', 'Online checkout'],
  },
  {
    number: '03',
    title: 'Manage your business',
    description: 'Track transaction status, reconcile collections, review settlements and manage refunds from your merchant dashboard.',
    tags: ['Reconciliation', 'Settlement reports', 'Refunds'],
  },
  {
    number: '04',
    title: 'Connect your systems',
    description: 'Connect your website or application to the payment collection API. Mobile money uses licensed providers, and card payments depend on an approved partner.',
    tags: ['Payment collection API', 'API keys', 'Webhooks'],
  },
];

const tickerItems = ['QR payments', 'POS devices', 'Payment requests', 'Payment links', 'Cashier access', 'Team roles', 'Reports', 'API keys', 'Webhooks', 'Business switching'];

const steps = [
  ['Create your account', 'Register with your work email and provide the details of the person responsible for the account.'],
  ['Add your business', 'Enter your registered business details and complete the verification steps required for your account.'],
  ['Set up how you collect', 'Configure the payment options, outlets and team access available to your business.'],
];

const solutionPaths = ['/solutions/in-person', '/solutions/remote', '/solutions/business-management', '/solutions/integrations'];

const menuGroups = [
  {
    key: 'solutions', label: 'Solutions', title: 'Payments for your business',
    description: 'Explore payment acceptance, collection and business management tools.',
    href: '/solutions', wide: true,
    links: solutions.map((item, index) => ({ title: item.title, description: item.description, href: solutionPaths[index], icon: ['▦', '↗', '▤', '⌘'][index] })),
  },
  {
    key: 'getting-started', label: 'Getting started', title: 'Start with SurePesa',
    description: 'Find out how to set up a business account.',
    href: '/getting-started', wide: false,
    links: [
      { title: 'How it works', description: 'Account setup and business verification', href: '/getting-started', icon: '→' },
      { title: 'Register your business', description: 'Create your business account', href: '/register', icon: '+' },
    ],
  },
  {
    key: 'developers', label: 'Developers', title: 'Connect your systems',
    description: 'Explore integration options and developer access.',
    href: '/developers', wide: false,
    links: [
      { title: 'API & webhooks', description: 'Integration and credential overview', href: '/developers', icon: '{ }' },
      { title: 'Developer workspace', description: 'Sign in to your authorised account', href: '/login', icon: '↗' },
    ],
  },
  {
    key: 'about', label: 'About us', title: 'About SurePesa',
    description: 'Learn more about SurePesa for Business.',
    href: '/about', wide: false,
    links: [
      { title: 'About the company', description: 'Our business payment platform', href: '/about', icon: 'i' },
      { title: 'Account setup', description: 'Learn how to get started', href: '/getting-started', icon: '→' },
    ],
  },
];

function PublicNavigation({ currentPath }: { currentPath: string }) {
  const [open, setOpen] = useState<string | null>(null);
  const [mobileOpen, setMobileOpen] = useState(false);
  const header = useRef<HTMLElement>(null);
  const triggers = useRef<Record<string, HTMLButtonElement | null>>({});
  const mobileTrigger = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    function outside(event: PointerEvent) {
      if (event.target instanceof Node && !header.current?.contains(event.target)) {
        setOpen(null);
        setMobileOpen(false);
      }
    }
    function key(event: KeyboardEvent) {
      if (event.key === 'Escape') {
        if (open) {
          triggers.current[open]?.focus();
          setOpen(null);
        } else if (mobileOpen) {
          setMobileOpen(false);
          mobileTrigger.current?.focus();
        }
      }
    }
    document.addEventListener('pointerdown', outside);
    document.addEventListener('keydown', key);
    return () => {
      document.removeEventListener('pointerdown', outside);
      document.removeEventListener('keydown', key);
    };
  }, [open, mobileOpen]);

  return (
    <header className="public-header public-mega-header" ref={header}>
      <div className="public-header-inner">
        <a className="public-brand" href={merchantHref('/')} aria-label="SurePesa for Business home"><Brand /></a>
        <button ref={mobileTrigger} className="public-menu-toggle" type="button" aria-expanded={mobileOpen} aria-controls="public-main-nav" onClick={() => { setMobileOpen(v => !v); setOpen(null); }}>
          <span aria-hidden="true">{mobileOpen ? '×' : '☰'}</span><span>Menu</span>
        </button>
        <nav id="public-main-nav" className={`public-nav public-mega-nav${mobileOpen ? ' mobile-open' : ''}`} aria-label="Main navigation"
          onBlur={event => { if (!event.currentTarget.contains(event.relatedTarget)) setOpen(null); }}>
          <a className="public-home-link" href={merchantHref('/')} aria-current={currentPath === '/' ? 'page' : undefined} onPointerEnter={event => { if (event.pointerType === 'mouse') setOpen(null); }}>Home</a>
          {menuGroups.map(group => {
            const active = open === group.key;
            const selected = currentPath === group.href || currentPath.startsWith(group.href + '/');
            return (
              <div key={group.key} className={`public-nav-group${group.wide ? ' wide' : ''}`}
                onPointerEnter={event => { if (event.pointerType === 'mouse' && window.matchMedia('(min-width: 1001px)').matches) setOpen(group.key); }}
                onPointerLeave={event => {
                  if (event.pointerType === 'mouse' && window.matchMedia('(min-width: 1001px)').matches && !event.currentTarget.contains(document.activeElement)) setOpen(value => value === group.key ? null : value);
                }}>
                <button type="button" ref={node => { triggers.current[group.key] = node; }} className={`public-nav-trigger${selected ? ' selected' : ''}`} aria-expanded={active} aria-controls={`public-menu-${group.key}`}
                  onClick={event => {
                    const desktopMouse = event.detail > 0 && window.matchMedia('(hover: hover) and (min-width: 1001px)').matches;
                    setOpen(value => desktopMouse ? group.key : value === group.key ? null : group.key);
                  }}>
                  {group.label}<span className="public-chevron" aria-hidden="true" />
                </button>
                <div id={`public-menu-${group.key}`} hidden={!active} className={`public-menu-panel${group.wide ? ' public-menu-wide' : ''}`}>
                  {group.wide && <div className="public-menu-intro"><span>BUSINESS SOLUTIONS</span><h2>{group.title}</h2><p>{group.description}</p><a href={merchantHref(group.href)}>Explore all solutions →</a></div>}
                  <div className="public-menu-links">
                    {group.links.map(link => <a className="public-menu-link" key={link.title} href={merchantHref(link.href)} aria-current={currentPath === link.href ? 'page' : undefined}>
                      <span className="public-menu-icon" aria-hidden="true">{link.icon}</span>
                      <span><b>{link.title}</b><small>{link.description}</small></span><span className="public-menu-arrow" aria-hidden="true">→</span>
                    </a>)}
                  </div>
                </div>
              </div>
            );
          })}
        </nav>
        <div className="public-actions">
          <a className="public-login" href={merchantHref('/login')}>Sign in</a>
          <a className="btn primary public-register" href={merchantHref('/register')}>Create business account</a>
        </div>
      </div>
    </header>
  );
}

export function LandingPage() {
  const currentPath = merchantPathname();
  const solutionIndex = solutionPaths.indexOf(currentPath);
  const solutionPage = currentPath === '/solutions' || solutionIndex !== -1;
  const infoPage = solutionPage || ['/getting-started', '/developers', '/about'].includes(currentPath);
  const home = !infoPage;
  const pageTitle = solutionIndex !== -1 ? solutions[solutionIndex].title : solutionPage ? 'Business solutions' : currentPath === '/getting-started' ? 'Getting started' : currentPath === '/developers' ? 'Developer resources' : 'About SurePesa';
  useEffect(() => {
    document.title = home ? 'SurePesa for Business' : pageTitle + ' | SurePesa for Business';
    return () => { document.title = 'SurePesa for Business'; };
  }, [home, pageTitle]);
  const site = useRef<HTMLElement>(null);
  const stage = useTilt<HTMLDivElement>(5);
  useReveal(site, [currentPath]);
  useSpotlight();
  return (
    <main className="public-site" ref={site}>
      <style>{publicNavigationStyles}</style>
      <PublicNavigation currentPath={currentPath} />
      {!home && <section className="public-page-heading"><Horizon variant="page" /><div><a href={merchantHref('/')}>Home</a><span aria-hidden="true"> / </span>{solutionIndex !== -1 && <><a href={merchantHref('/solutions')}>Solutions</a><span aria-hidden="true"> / </span></>}<span>{pageTitle}</span><h1>{pageTitle}</h1><p>SurePesa for Business</p></div></section>}

      {home && <><section className="public-hero">
        <Horizon variant="hero" />
        <div className="public-hero-grid">
          <div className="public-hero-copy">
            <span className="public-kicker"><i /> SUREPESA FOR BUSINESS</span>
            <h1><RiseWords text="Business payments," /> <em><RiseWords text="made clearer." start={2} /></em></h1>
            <p className="public-hero-lead">
              Accept and manage payments with practical tools for your business — from QR and POS checkout to payment requests, links and team workspaces.
            </p>
            <div className="public-hero-actions">
              <a className="btn primary" href={merchantHref('/register')}>Get started <span aria-hidden="true">→</span></a>
              <a className="public-text-link" href={merchantHref('/solutions')}>Explore business solutions <span aria-hidden="true">→</span></a>
            </div>
          </div>

          <div className="public-stage">
          <div className="public-stage-halo" aria-hidden="true" />
          <div className="public-stage-float">
          <div className="public-hero-visual" ref={stage} aria-label="Illustration of the SurePesa business payment workspace">
            <div className="public-visual-glow" />
            <div className="public-visual-top">
              <span className="public-window-dots"><i /><i /><i /></span>
              <span>BUSINESS WORKSPACE</span>
              <span className="public-live-mark"><i /> PAYMENT TOOLS</span>
            </div>
            <div className="public-visual-body">
              <div className="public-visual-sidebar">
                <div className="public-mini-brand">S</div>
                <span className="active"><i>⌂</i> Overview</span>
                <span><i>▦</i> QR payments</span>
                <span><i>↗</i> Payment links</span>
                <span><i>↔</i> Transactions</span>
                <span><i>♙</i> Team access</span>
              </div>
              <div className="public-visual-main">
                <div className="public-visual-heading">
                  <div><small>YOUR BUSINESS</small><b>Payment workspace</b></div>
                  <span>Illustrative preview</span>
                </div>
                <div className="public-visual-cards">
                  <div><small>PAYMENT ACCEPTANCE</small><b>QR & POS</b><span>In-person checkout</span></div>
                  <div><small>REMOTE COLLECTION</small><b>Payment links</b><span>Share a request</span></div>
                </div>
                <div className="public-visual-activity">
                  <div className="public-activity-title"><b>Business activity</b><span>Workspace tools</span></div>
                  <div className="public-activity-row"><i className="activity-icon orange">▦</i><span><b>QR payment</b><small>Customer checkout</small></span><strong>Ready to use</strong></div>
                  <div className="public-activity-row"><i className="activity-icon pale">↗</i><span><b>Payment request</b><small>Share a payment link</small></span><strong>Manage</strong></div>
                  <div className="public-activity-row"><i className="activity-icon dark">♙</i><span><b>Team workspace</b><small>Role-based access</small></span><strong>Organised</strong></div>
                </div>
              </div>
            </div>
            <div className="public-visual-caption"><span /> One workspace for your business payment operations</div>
          </div>
          </div>
          <div className="public-visual-reflection" aria-hidden="true" />
          </div>
        </div>
      </section>

      <div className="public-ticker" role="presentation">
        <div className="public-ticker-track">
          {[0, 1].map(copy => tickerItems.map(item => <span key={`${copy}-${item}`} aria-hidden={copy === 1 ? true : undefined}>{item}</span>))}
        </div>
      </div>

      <section className="public-proof">
        <div data-reveal><b>PAYMENTS</b><span>Accept through supported channels</span></div>
        <div data-reveal style={{ ['--d' as string]: 80 }}><b>VISIBILITY</b><span>Follow your business activity</span></div>
        <div data-reveal style={{ ['--d' as string]: 160 }}><b>CONTROL</b><span>Give teams appropriate access</span></div>
        <div data-reveal style={{ ['--d' as string]: 240 }}><b>INTEGRATION</b><span>Connect supported workflows</span></div>
      </section>

      </>}

      {solutionPage && <section className="public-section public-solutions" id="solutions">
        <div className="public-section-heading" data-reveal>
          <span className="public-kicker">BUSINESS SOLUTIONS</span>
          <h2>{solutionIndex !== -1 ? solutions[solutionIndex].title : "The tools to collect and manage payments."}</h2>
          <p>{solutionIndex !== -1 ? solutions[solutionIndex].description : "Bring everyday payment acceptance and business operations into one organised workspace."}</p>
        </div>
        <div className="public-solution-grid">
          {(solutionIndex === -1 ? solutions : [solutions[solutionIndex]]).map((solution, index) => (
            <article className="public-solution-card spot" key={solution.number} data-reveal style={{ ['--d' as string]: index * 90 }}>
              <span className="public-card-number">{solution.number}</span>
              <h3>{solution.title}</h3>
              <p>{solution.description}</p>
              <div className="public-tags">{solution.tags.map(tag => <span key={tag}>{tag}</span>)}</div>
              {solutionIndex === -1 && <a className="public-text-link public-solution-link" href={merchantHref(solutionPaths[solutions.indexOf(solution)])}>Learn more <span aria-hidden="true">→</span></a>}
            </article>
          ))}
        </div>
      </section>}
      {currentPath === "/getting-started" && <section className="public-how" id="how-it-works">
        <div className="public-how-intro" data-reveal>
          <span className="public-kicker">GETTING STARTED</span>
          <h2>From business details to a ready workspace.</h2>
          <p>Start with your account and business information. The available payment services depend on the required setup, verification and activation.</p>
          <a className="public-text-link" href={merchantHref('/register')}>Register your business <span aria-hidden="true">→</span></a>
        </div>
        <div className="public-steps">
          {steps.map(([title, description], index) => (
            <div className="public-step" key={title} data-reveal style={{ ['--d' as string]: index * 110 }}>
              <span className="public-step-number">0{index + 1}</span>
              <div><h3>{title}</h3><p>{description}</p></div>
            </div>
          ))}
        </div>
      </section>}

      {currentPath === "/developers" && <section className="public-developers" id="developers" data-reveal>
        <div className="public-dev-mark" aria-hidden="true"><span>{'{ }'}</span><i /><i /></div>
        <div className="public-dev-copy">
          <span className="public-kicker">FOR DEVELOPERS</span>
          <h2>Build payment flows around your business.</h2>
          <p>Business integrations can use API credentials and webhook events to connect supported payment workflows with your own applications and systems.</p>
          <a className="btn light" href={merchantHref('/login')}>Sign in for developer access <span aria-hidden="true">→</span></a>
          <small>API access and available capabilities are subject to account permissions and service activation.</small>
        </div>
      </section>}

      {currentPath === "/about" && <section className="public-about" id="about" data-reveal>
        <div>
          <span className="public-kicker">ABOUT SUREPESA</span>
          <h2>Designed for the way businesses work.</h2>
        </div>
        <div>
          <p>SurePesa for Business is a business payment workspace from SURECOM LIMITED, built to help businesses accept payments, follow transactions and coordinate the people who manage their operations.</p>
          <p>From a single business to teams working across multiple outlets, the workspace brings payment tools and business access into one place.</p>
        </div>
      </section>}

      {home && <section className="public-home-shortcuts"><div className="public-section-heading" data-reveal><span className="public-kicker">EXPLORE SUREPESA</span><h2>Find the information you need.</h2></div><div className="public-shortcut-grid">{menuGroups.map((group, index) => <a className="spot" href={merchantHref(group.href)} key={group.key} data-reveal style={{ ['--d' as string]: index * 80 }}><b>{group.label}</b><span>{group.description}</span><i aria-hidden="true">→</i></a>)}</div></section>}

      <section className="public-final-cta" data-reveal>
        <div><span className="public-kicker">SUREPESA FOR BUSINESS</span><h2>Make your business payments easier to manage.</h2></div>
        <div><a className="btn primary" href={merchantHref('/register')}>Create a business account <span aria-hidden="true">→</span></a><a className="public-text-link" href={merchantHref('/login')}>Already registered? Sign in</a></div>
      </section>

      <footer className="public-footer">
        <div className="public-footer-main">
          <div className="public-footer-brand"><Brand inverse /><p>Business payment tools for collecting, tracking and managing payments.</p></div>
          <div><b>Explore</b><a href={merchantHref('/solutions')}>Solutions</a><a href={merchantHref('/getting-started')}>How it works</a><a href={merchantHref('/developers')}>Developers</a></div>
          <div><b>Your account</b><a href={merchantHref('/login')}>Sign in</a><a href={merchantHref('/register')}>Create account</a></div>
          <div><b>Company</b><span>SURECOM LIMITED</span><span>Dar es Salaam, Tanzania</span></div>
        </div>
        <div className="public-footer-bottom"><span>© {new Date().getFullYear()} SURECOM LIMITED. All rights reserved.</span><span>SurePesa for Business</span></div>
      </footer>
    </main>
  );
}

const publicNavigationStyles = `
.public-site { overflow: clip; }
.public-mega-header { z-index: 60; }
.public-mega-header .public-header-inner { position: relative; gap: 24px; }
.public-mega-nav { align-self: stretch; gap: clamp(14px, 1.7vw, 25px); }
.public-home-link { display:flex; align-items:center; white-space:nowrap; }
.public-home-link[aria-current="page"], .public-nav-trigger.selected { color:#ffb27a; }
.public-nav-group { display:flex; position:relative; align-items:stretch; }
.public-nav-group.wide { position:static; }
.public-nav-trigger { background:transparent; color:#d7c1b0; border:0; padding:0; display:flex; align-items:center; gap:7px; white-space:nowrap; font:600 13px var(--font); cursor:pointer; }
.public-nav-trigger:hover,.public-nav-trigger[aria-expanded="true"] { color:#ffb27a; }
.public-menu-panel:not([hidden]) { animation: menu-in 280ms var(--ease-glide) both; transform-origin: top center; }
@keyframes menu-in { from { opacity:0; transform:translateY(-6px) scale(.985); } }
.public-mega-nav a.public-menu-link { transition: background-color 160ms ease; }
.public-menu-arrow { transition: transform 200ms var(--ease-glide); }
.public-mega-nav a.public-menu-link:hover .public-menu-arrow { transform: translateX(3px); }
.public-chevron { width:6px; height:6px; margin-top:-3px; border-right:1.5px solid currentColor; border-bottom:1.5px solid currentColor; transform:rotate(45deg); transition:transform 150ms; }
.public-nav-trigger[aria-expanded="true"] .public-chevron { transform:rotate(225deg); margin-top:3px; }
.public-menu-panel { position:absolute; top:100%; left:0; z-index:65; min-width:310px; padding:10px; border:1px solid #e9d9cc; border-radius:0 0 14px 14px; background:#fffaf6; box-shadow:0 20px 55px rgb(35 22 15 / 18%); }
.public-menu-panel[hidden] { display:none !important; }
.public-nav-group:last-child .public-menu-panel { left:auto; right:0; }
.public-menu-wide { left:24px; right:24px; display:grid; grid-template-columns:minmax(220px,.85fr) minmax(0,1.65fr); gap:22px; padding:22px; background:#261a12; color:#fff7ef; border-color:#5c3825; }
.public-menu-intro { display:flex; flex-direction:column; align-items:flex-start; justify-content:center; padding:26px; border-radius:10px; background:#fff0e2; color:#28180e; }
.public-menu-intro>span { color:#9b4418; font-size:10px; font-weight:700; letter-spacing:.12em; }
.public-menu-intro h2 { margin:14px 0 8px; font-size:28px; letter-spacing:-.035em; }
.public-menu-intro p { margin:0 0 17px; font-size:13px; color:#654d3d; line-height:1.7; }
.public-mega-nav .public-menu-intro a { color:#a53d0b; font-size:12px; }
.public-menu-links { display:grid; gap:5px; }
.public-menu-wide .public-menu-links { grid-template-columns:repeat(2,minmax(0,1fr)); gap:9px; align-content:center; }
.public-mega-nav a.public-menu-link { display:grid; grid-template-columns:32px minmax(0,1fr) 14px; align-items:start; gap:11px; padding:13px; border-radius:9px; color:#332217; }
.public-mega-nav a.public-menu-link:hover,.public-mega-nav a.public-menu-link:focus-visible,.public-mega-nav a.public-menu-link[aria-current="page"] { background:#fae8da; }
.public-menu-wide a.public-menu-link { color:#fff4e8; }
.public-menu-wide a.public-menu-link:hover,.public-menu-wide a.public-menu-link:focus-visible,.public-menu-wide a.public-menu-link[aria-current="page"] { background:#483021; }
.public-menu-icon { width:32px; height:32px; display:grid; place-items:center; border-radius:8px; background:#f6e0d0; color:#9f3f10; font-size:15px; font-weight:700; }
.public-menu-wide .public-menu-icon { background:#56331e; color:#ffad75; }
.public-menu-link b { display:block; font-size:13px; line-height:1.4; }
.public-menu-link small { display:block; margin-top:5px; color:#705c4e; font-size:11px; font-weight:400; line-height:1.55; }
.public-menu-wide .public-menu-link small { color:#d7bead; }
.public-menu-arrow { margin-top:3px; color:#b34a16; }
.public-menu-wide .public-menu-arrow { color:#ffad75; }
.public-menu-toggle { display:none; }
.public-page-heading { background:#24180f; color:#fff3e8; padding:48px max(24px,calc((100vw - 1104px)/2)); }
.public-page-heading>div { max-width:1104px; }
.public-page-heading a,.public-page-heading span { color:#e4bb9d; font-size:13px; }
.public-page-heading a:hover { color:#fff; }
.public-page-heading h1 { margin:24px 0 7px; font-size:clamp(36px,5vw,58px); letter-spacing:-.045em; }
.public-page-heading p { margin:0; color:#cdb7a6; font-size:14px; }
.public-site .public-about { padding-top:70px; }
.public-home-shortcuts { max-width:1172px; margin:0 auto; padding:52px 34px 62px; }
.public-home-shortcuts h2 { margin:10px 0; font-size:clamp(25px,3vw,34px); }
.public-home-shortcuts .public-section-heading { margin-bottom:24px; }
.public-shortcut-grid { display:grid; grid-template-columns:repeat(4,minmax(0,1fr)); gap:12px; }
.public-shortcut-grid>a { display:grid; gap:10px; padding:19px; border:1px solid #e8ded4; border-radius:12px; color:#332217; background:#fffdfa; }
.public-shortcut-grid>a:hover { border-color:#db9b72; }
.public-shortcut-grid b { font-size:15px; }
.public-shortcut-grid span { font-size:12px; color:#705c4e; line-height:1.55; }
.public-shortcut-grid i { color:#b34a16; font-style:normal; }
.public-solution-link { margin-top:20px; }
@media(max-width:1000px) {
  .public-mega-header .public-header-inner { flex-wrap:wrap; min-height:68px; gap:12px; padding:12px 20px; }
  .public-mega-header .public-actions { margin-left:auto; }
  .public-menu-toggle { display:inline-flex; align-items:center; gap:6px; background:transparent; border:1px solid rgb(255 178 122 / 25%); border-radius:8px; min-height:40px; padding:0 12px; color:#f3e4d8; font-size:12px; cursor:pointer; }
  .public-menu-toggle>span:first-child { font-size:20px; line-height:1; }
  .public-mega-nav { display:none; order:4; width:100%; margin:0; padding:6px 0 0; overflow-y:auto; max-height:65dvh; gap:0; }
  .public-mega-nav.mobile-open { display:flex; flex-direction:column; align-items:stretch; justify-content:flex-start; }
  .public-home-link,.public-nav-trigger { min-height:46px; padding:0 10px; font-size:14px!important; }
  .public-nav-trigger { justify-content:space-between; width:100%; }
  .public-nav-group { flex-direction:column; border-top:1px solid rgb(255 178 122 / 14%); }
  .public-menu-panel,.public-menu-wide { position:static; min-width:0; width:100%; padding:7px; border:0; border-radius:10px; box-shadow:none; }
  .public-menu-wide { grid-template-columns:1fr; gap:8px; }
  .public-menu-wide .public-menu-intro { padding:16px; }
  .public-menu-intro h2 { font-size:21px; }
  .public-menu-wide .public-menu-links { grid-template-columns:1fr; }
  .public-mega-nav a.public-menu-link { font-size:13px; }
  .public-shortcut-grid { grid-template-columns:repeat(2,minmax(0,1fr)); }
}
@media(max-width:520px) {
  .public-mega-header .public-header-inner { padding:10px 14px; gap:8px; }
  .public-menu-toggle { margin-left:auto; padding:0 9px; min-height:36px; }
  .public-mega-header .public-actions { width:100%; justify-content:flex-end; }
  .public-mega-header .public-register { font-size:11px; }
  .public-mega-header .public-login { font-size:12px; }
  .public-home-shortcuts { padding:40px 20px 48px; }
  .public-shortcut-grid { grid-template-columns:1fr; }
  .public-site .public-about { padding-top:40px; }
}
`;
