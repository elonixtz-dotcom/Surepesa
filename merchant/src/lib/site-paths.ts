const base = import.meta.env.BASE_URL.replace(/\/$/, '');

export const merchantHref = (path: string) => `${base}${path}`;

export function merchantPathname() {
  const path = window.location.pathname;
  return (path === base || path.startsWith(`${base}/`) ? path.slice(base.length) : path).replace(/\/$/, '') || '/';
}
