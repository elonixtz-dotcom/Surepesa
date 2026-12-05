import { Brand } from '../components/Brand';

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
    description: 'Keep business activity organised with transaction history, outlets, team workspaces and role-based access.',
    tags: ['Business switching', 'Team roles', 'Reports'],
  },
  {
    number: '04',
    title: 'Connect your systems',
    description: 'Use business API credentials and webhooks to connect supported payment workflows to your own systems.',
    tags: ['API keys', 'Webhooks', 'Developer workspace'],
  },
];

const steps = [
  ['Create your account', 'Register with your work email and provide the details of the person responsible for the account.'],
  ['Add your business', 'Enter your registered business details and complete the verification steps required for your account.'],
  ['Set up how you collect', 'Configure the payment options, outlets and team access available to your business.'],
];

export function LandingPage() {
  return (
    <main className="public-site">
      <header className="public-header">
        <div className="public-header-inner">
          <a className="public-brand" href="/" aria-label="SurePesa for Business home"><Brand /></a>
          <nav className="public-nav" aria-label="Main navigation">
            <a href="#solutions">Solutions</a>
            <a href="#how-it-works">How it works</a>
            <a href="#developers">Developers</a>
            <a href="#about">About</a>
          </nav>
          <div className="public-actions">
            <a className="public-login" href="/login">Sign in</a>
            <a className="btn primary public-register" href="/register">Create business account</a>
          </div>
        </div>
      </header>

      <section className="public-hero">
        <div className="public-hero-grid">
          <div className="public-hero-copy">
            <span className="public-kicker"><i /> SUREPESA FOR BUSINESS</span>
            <h1>Business payments, <em>made clearer.</em></h1>
            <p className="public-hero-lead">
              Accept and manage payments with practical tools for your business — from QR and POS checkout to payment requests, links and team workspaces.
            </p>
            <div className="public-hero-actions">
              <a className="btn primary" href="/register">Get started <span aria-hidden="true">→</span></a>
              <a className="public-text-link" href="#solutions">Explore business solutions <span aria-hidden="true">↓</span></a>
            </div>
            <div className="public-hero-notes">
              <span><b>01</b> Accept payments</span>
              <span><b>02</b> Manage activity</span>
              <span><b>03</b> Connect your tools</span>
            </div>
          </div>

          <div className="public-hero-visual" aria-label="Illustration of the SurePesa business payment workspace">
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
      </section>

      <section className="public-proof">
        <div><b>PAYMENTS</b><span>Accept through supported channels</span></div>
        <div><b>VISIBILITY</b><span>Follow your business activity</span></div>
        <div><b>CONTROL</b><span>Give teams appropriate access</span></div>
        <div><b>INTEGRATION</b><span>Connect supported workflows</span></div>
      </section>

      <section className="public-section public-solutions" id="solutions">
        <div className="public-section-heading">
          <span className="public-kicker">BUSINESS SOLUTIONS</span>
          <h2>The tools to collect and manage payments.</h2>
          <p>Bring everyday payment acceptance and business operations into one organised workspace.</p>
        </div>
        <div className="public-solution-grid">
          {solutions.map((solution) => (
            <article className="public-solution-card" key={solution.number}>
              <span className="public-card-number">{solution.number}</span>
              <h3>{solution.title}</h3>
              <p>{solution.description}</p>
              <div className="public-tags">{solution.tags.map(tag => <span key={tag}>{tag}</span>)}</div>
            </article>
          ))}
        </div>
      </section>

      <section className="public-how" id="how-it-works">
        <div className="public-how-intro">
          <span className="public-kicker">GETTING STARTED</span>
          <h2>From business details to a ready workspace.</h2>
          <p>Start with your account and business information. The available payment services depend on the required setup, verification and activation.</p>
          <a className="public-text-link" href="/register">Register your business <span aria-hidden="true">→</span></a>
        </div>
        <div className="public-steps">
          {steps.map(([title, description], index) => (
            <div className="public-step" key={title}>
              <span className="public-step-number">0{index + 1}</span>
              <div><h3>{title}</h3><p>{description}</p></div>
            </div>
          ))}
        </div>
      </section>

      <section className="public-developers" id="developers">
        <div className="public-dev-mark" aria-hidden="true"><span>{'{ }'}</span><i /><i /></div>
        <div className="public-dev-copy">
          <span className="public-kicker">FOR DEVELOPERS</span>
          <h2>Build payment flows around your business.</h2>
          <p>Business integrations can use API credentials and webhook events to connect supported payment workflows with your own applications and systems.</p>
          <a className="btn light" href="/login">Sign in for developer access <span aria-hidden="true">→</span></a>
          <small>API access and available capabilities are subject to account permissions and service activation.</small>
        </div>
      </section>

      <section className="public-about" id="about">
        <div>
          <span className="public-kicker">ABOUT SUREPESA</span>
          <h2>Designed for the way businesses work.</h2>
        </div>
        <div>
          <p>SurePesa for Business is a business payment workspace from SURECOM LIMITED, built to help businesses accept payments, follow transactions and coordinate the people who manage their operations.</p>
          <p>From a single business to teams working across multiple outlets, the workspace brings payment tools and business access into one place.</p>
        </div>
      </section>

      <section className="public-final-cta">
        <div><span className="public-kicker">SUREPESA FOR BUSINESS</span><h2>Make your business payments easier to manage.</h2></div>
        <div><a className="btn primary" href="/register">Create a business account <span aria-hidden="true">→</span></a><a className="public-text-link" href="/login">Already registered? Sign in</a></div>
      </section>

      <footer className="public-footer">
        <div className="public-footer-main">
          <div className="public-footer-brand"><Brand inverse /><p>Business payment tools for collecting, tracking and managing payments.</p></div>
          <div><b>Explore</b><a href="#solutions">Solutions</a><a href="#how-it-works">How it works</a><a href="#developers">Developers</a></div>
          <div><b>Your account</b><a href="/login">Sign in</a><a href="/register">Create account</a></div>
          <div><b>Company</b><span>SURECOM LIMITED</span><span>Dar es Salaam, Tanzania</span></div>
        </div>
        <div className="public-footer-bottom"><span>© {new Date().getFullYear()} SURECOM LIMITED. All rights reserved.</span><span>SurePesa for Business</span></div>
      </footer>
    </main>
  );
}
