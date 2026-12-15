import { useEffect, useState } from 'react';
import { Brand } from '../components/Brand';
import { merchantHref, merchantPathname } from '../lib/site-paths';
import merchantPhoto from '../assets/prism-merchant.webp';

const solutions = [
  {
    slug: 'in-person', title: 'In-person payments', label: 'At the counter',
    description: 'Use supported QR and POS checkout for customers paying in-store.',
    details: 'Connect an eligible POS device or display a merchant QR. Follow confirmed payments in your transaction history and give cashiers access to their assigned outlet.',
    tools: ['Merchant QR', 'Supported POS devices', 'Cashier access'],
  },
  {
    slug: 'remote', title: 'Payment links', label: 'Away from the counter',
    description: 'Send customers a payment link and follow its status from your dashboard.',
    details: 'Create a request for an agreed amount, share the link and check whether the payment is pending, confirmed or unsuccessful before fulfilling the order.',
    tools: ['Payment requests', 'Hosted checkout', 'Transaction status'],
  },
  {
    slug: 'business-management', title: 'Reports and settlements', label: 'After the sale',
    description: 'Reconcile collections, review settlements and manage eligible refunds.',
    details: 'Review transaction activity and recorded payment sources. Use reconciliation and settlement reports to follow collections, and track eligible refunds with the original transactions.',
    tools: ['Reconciliation', 'Settlement reports', 'Refunds'],
  },
  {
    slug: 'integrations', title: 'Payment collection API', label: 'In your own product',
    description: 'Connect your application to supported checkout flows and webhook events.',
    details: 'Use scoped API credentials and webhook events to integrate with your tools. Mobile money is routed through licensed providers. Card acceptance requires an approved partner.',
    tools: ['Payment intents', 'API credentials', 'Webhooks'],
  },
];

const setup = [
  ['Create your merchant account', 'Register with your email and add the contact details of the person responsible for the account.'],
  ['Add your business and documents', 'Enter your registered business details, then submit the relevant BRELA or TIN document for review.'],
  ['Check your status and set up payments', 'Follow the review in your dashboard and set up the payment tools available to your verified business.'],
];

const paymentStory = [
  { label: 'Create request', title: 'Create a request for TZS 45,000', description: 'Set the amount for an order from the merchant dashboard.', status: 'Request created', reference: 'Order #1042' },
  { label: 'Share link', title: 'Send the checkout link', description: 'The customer opens the link and chooses an available payment method.', status: 'Awaiting payment', reference: 'Order #1042' },
  { label: 'Track payment', title: 'Check the confirmed status', description: 'The merchant checks the record before fulfilling the order.', status: 'Payment confirmed', reference: 'Order #1042' },
];

function SiteHeader({ path }: { path: string }) {
  return (
    <header className="prism-site-header">
      <div className="prism-container prism-header-row">
        <a href={merchantHref('/')} aria-label="SurePesa for Business home"><Brand /></a>
        <nav className="prism-site-nav" aria-label="Main navigation">
          <a href={merchantHref('/solutions')} aria-current={path.startsWith('/solutions') ? 'page' : undefined}>Solutions</a>
          <a href={merchantHref('/getting-started')} aria-current={path === '/getting-started' ? 'page' : undefined}>Getting started</a>
          <a href={merchantHref('/developers')} aria-current={path === '/developers' ? 'page' : undefined}>Developers</a>
        </nav>
        <div className="prism-header-actions">
          <a className="prism-signin" href={merchantHref('/login')}>Sign in</a>
          <a className="btn prism-primary prism-header-cta" href={merchantHref('/register')}>Create account</a>
        </div>
      </div>
    </header>
  );
}

function StartLink({ children = 'Get started' }: { children?: string }) {
  return <a className="btn prism-primary" href={merchantHref('/register')}>{children}<span aria-hidden="true">→</span></a>;
}

function PaymentExample({ variant }: { variant: 'hero' | 'story' }) {
  const [active, setActive] = useState(0);
  const step = paymentStory[variant === 'hero' ? 2 : active];
  return (
    <div className={`prism-payment prism-payment--${variant}`}>
      <div className="prism-payment-head"><span>Payment request</span><span className="prism-example">Example</span></div>
      {variant === 'story' && <div className="prism-story-controls" role="group" aria-label="Payment request steps">
        {paymentStory.map((item, index) => <button type="button" key={item.label} aria-pressed={active === index} onClick={() => setActive(index)}>{item.label}</button>)}
      </div>}
      {variant === 'story' && <p className="visually-hidden" role="status">{step.status}</p>}
      <div className="prism-payment-body" key={step.label}>
        {variant === 'story' && <><h3>{step.title}</h3><p>{step.description}</p></>}
        <div className="prism-payment-value"><strong>TZS 45,000</strong><span className={step.label === 'Track payment' ? 'is-confirmed' : ''}><i aria-hidden="true" />{step.status}</span></div>
        <div className="prism-payment-line"><span>{step.reference}</span><span>Payment link</span></div>
      </div>
    </div>
  );
}

function SolutionGrid() {
  return (
    <div className="prism-solutions">
      {solutions.map((item, index) => <a className="prism-solution" data-tone={index} key={item.slug} href={merchantHref(`/solutions/${item.slug}`)}>
        <span className="prism-solution-context">{item.label}<span aria-hidden="true">→</span></span>
        <h3>{item.title}</h3>
        <p>{item.description}</p>
      </a>)}
    </div>
  );
}

function SetupSteps() {
  return <ol className="prism-setup-steps">
    {setup.map(([title, text]) => <li key={title}><h3>{title}</h3><p>{text}</p></li>)}
  </ol>;
}

function Home() {
  return (
    <>
      <section className="prism-public-hero prism-atmosphere">
        <div className="prism-container prism-hero-grid">
          <div className="prism-hero-copy">
            <p className="prism-kicker">Payments for Tanzanian businesses</p>
            <h1>Get paid.<em>Stay on top of it.</em></h1>
            <p className="prism-lead">Accept payments at your counter or online, then track every collection from your business dashboard.</p>
            <div className="prism-hero-actions">
              <StartLink />
              <a className="prism-text-link" href={merchantHref('/solutions')}>Explore business solutions <span aria-hidden="true">→</span></a>
            </div>
          </div>
          <figure className="prism-hero-media">
            <img src={merchantPhoto} width="1200" height="800" alt="" fetchPriority="high" />
            <figcaption><PaymentExample variant="hero" /></figcaption>
          </figure>
        </div>
      </section>

      <section className="prism-container prism-section" aria-labelledby="solution-title">
        <div className="prism-section-heading">
          <div><p className="prism-kicker">Solutions</p><h2 id="solution-title">From checkout to reconciliation.</h2></div>
          <p>Take payments wherever you sell and see what happened to each transaction.</p>
        </div>
        <SolutionGrid />
      </section>

      <section className="prism-story-band" aria-labelledby="story-title">
        <div className="prism-container prism-story-grid">
          <div><p className="prism-kicker">A payment link in practice</p><h2 id="story-title">Know when an order has been paid.</h2><p>Follow a sample request from the moment you create it to the confirmation in your dashboard.</p></div>
          <PaymentExample variant="story" />
        </div>
      </section>

      <section className="prism-container prism-section prism-setup-grid" aria-labelledby="setup-title">
        <div><p className="prism-kicker">Getting started</p><h2 id="setup-title">Set up your business.</h2><p className="prism-lead">Create your workspace, submit your business details and follow your verification status.</p><StartLink>Create your account</StartLink></div>
        <SetupSteps />
      </section>
    </>
  );
}

function Interior({ path, title }: { path: string; title: string }) {
  const solution = solutions.find(item => path === `/solutions/${item.slug}`);
  const description = solution?.description ?? (
    path === '/getting-started' ? 'Prepare your business details and follow the review from your merchant dashboard.'
      : path === '/developers' ? 'Use the payment collection API to connect your website or application to SurePesa.'
      : path === '/about' ? 'SurePesa for Business is a payments platform from SURECOM LIMITED in Dar es Salaam, Tanzania.'
      : 'Explore payment acceptance, transaction tracking and how to connect your systems.'
  );
  return (
    <>
      <section className="prism-interior-hero prism-atmosphere">
        <div className="prism-container">
          <a className="prism-text-link" href={merchantHref(solution ? '/solutions' : '/')}>{solution ? '← All solutions' : '← Home'}</a>
          <h1>{title}</h1><p className="prism-lead">{description}</p>
        </div>
      </section>
      <section className="prism-container prism-section">
        {solution ? <div className="prism-setup-grid"><div><h2>How it works</h2><p className="prism-lead">{solution.details}</p><StartLink /></div><ul className="prism-detail-list">{solution.tools.map(tool => <li key={tool}>{tool}</li>)}</ul></div>
          : path === '/getting-started' ? <div className="prism-setup-grid"><div><h2>What you need</h2><p className="prism-lead">Have your business registration or tax identification details and the corresponding supporting document ready.</p><StartLink /></div><SetupSteps /></div>
          : path === '/developers' ? <div className="prism-setup-grid"><div><h2>Start in your developer workspace</h2><p className="prism-lead">An authorised user can manage scoped API credentials and webhook destinations from the merchant dashboard.</p><a className="btn prism-primary" href={merchantHref('/login')}>Sign in for developer access</a></div><ul className="prism-detail-list"><li>Payment intents and hosted checkout</li><li>Scoped API credentials</li><li>Webhook events</li></ul></div>
          : path === '/about' ? <div className="prism-setup-grid"><div><h2>Business payment tools</h2><p className="prism-lead">Collect payments, see transaction status and give your team access to the tools it needs.</p><StartLink /></div></div>
          : <SolutionGrid />}
      </section>
    </>
  );
}

export function LandingPage() {
  const path = merchantPathname();
  const solution = solutions.find(item => path === `/solutions/${item.slug}`);
  const title = solution?.title ?? ({ '/solutions': 'Business solutions', '/getting-started': 'Getting started', '/developers': 'Developers', '/about': 'About SurePesa' } as Record<string, string>)[path];
  useEffect(() => {
    document.title = title ? `${title} | SurePesa for Business` : 'SurePesa for Business';
    return () => { document.title = 'SurePesa for Business'; };
  }, [title]);

  return (
    <div className="prism-site">
      <SiteHeader path={path} />
      <main>{title ? <Interior path={path} title={title} /> : <Home />}</main>
      <footer className="prism-site-footer">
        <div className="prism-container prism-footer-row">
          <a href={merchantHref('/')} aria-label="SurePesa for Business home"><Brand /></a>
          <span>SURECOM LIMITED · Dar es Salaam, Tanzania</span>
          <nav aria-label="Footer navigation"><a href={merchantHref('/about')}>About</a><a href={merchantHref('/getting-started')}>Getting started</a><a href={merchantHref('/login')}>Sign in</a></nav>
        </div>
      </footer>
    </div>
  );
}
