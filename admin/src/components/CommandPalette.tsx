import { Fragment, useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { api, Page, Permission } from '../lib/api';
import { useAuth } from '../lib/auth';

export interface PaletteTarget {
  to: string;
  label: string;
  icon: string;
  permission: Permission;
}

interface Item {
  key: string;
  group: string;
  label: string;
  hint?: string;
  icon: string;
  run: () => void;
}

interface CustomerHit { id: string; name: string; phoneNumber: string | null; status: string }

/**
 * Ctrl/⌘ K: jump to any page the officer may open, or find a customer by name, phone, email
 * or SPX reference without leaving the keyboard. Results only include what the role allows;
 * the server checks permissions again on every request.
 */
export function CommandPalette({ targets, open, onClose }: { targets: PaletteTarget[]; open: boolean; onClose: () => void }) {
  const navigate = useNavigate();
  const { can } = useAuth();
  const [q, setQ] = useState('');
  const [active, setActive] = useState(0);
  const [customers, setCustomers] = useState<CustomerHit[]>([]);
  const input = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (!open) return;
    setQ('');
    setActive(0);
    setCustomers([]);
    setTimeout(() => input.current?.focus(), 0);
  }, [open]);

  // Customer lookup, debounced; needs at least 3 characters.
  useEffect(() => {
    if (!open || !can('customers:view') || q.trim().length < 3) {
      setCustomers([]);
      return;
    }
    const t = setTimeout(() => {
      api<Page<CustomerHit>>(`/customers?q=${encodeURIComponent(q.trim())}&pageSize=5`)
        .then((r) => setCustomers(r.items))
        .catch(() => setCustomers([]));
    }, 220);
    return () => clearTimeout(t);
  }, [q, open, can]);

  const items = useMemo<Item[]>(() => {
    const go = (to: string) => () => {
      navigate(to);
      onClose();
    };
    const needle = q.trim().toLowerCase();
    const pages = targets
      .filter((t) => can(t.permission) && (!needle || t.label.toLowerCase().includes(needle)))
      .map((t) => ({ key: t.to, group: 'Go to', label: t.label, icon: t.icon, run: go(t.to) }));
    const people = customers.map((c) => ({
      key: `c:${c.id}`,
      group: 'Customers',
      label: c.name,
      hint: `${c.phoneNumber ?? ''}${c.status === 'SUSPENDED' ? ' · suspended' : ''}`,
      icon: '☺',
      run: go(`/customers/${c.id}`),
    }));
    return [...people, ...pages];
  }, [q, targets, customers, can, navigate, onClose]);

  useEffect(() => setActive((a) => Math.min(a, Math.max(0, items.length - 1))), [items.length]);

  if (!open) return null;

  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === 'ArrowDown') { e.preventDefault(); setActive((a) => (a + 1) % Math.max(1, items.length)); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); setActive((a) => (a - 1 + items.length) % Math.max(1, items.length)); }
    else if (e.key === 'Enter') { e.preventDefault(); items[active]?.run(); }
    else if (e.key === 'Escape') onClose();
  };

  let lastGroup = '';
  return (
    <div className="palette-backdrop" onMouseDown={onClose}>
      <div className="palette" role="dialog" aria-modal="true" aria-label="Command palette" onMouseDown={(e) => e.stopPropagation()}>
        <input
          ref={input}
          className="input"
          placeholder="Jump to a page, or find a customer by name, phone or SPX reference…"
          value={q}
          onChange={(e) => { setQ(e.target.value); setActive(0); }}
          onKeyDown={onKey}
          role="combobox"
          aria-expanded="true"
          aria-controls="palette-list"
          aria-activedescendant={items[active] ? `pal-${active}` : undefined}
        />
        <ul id="palette-list" role="listbox">
          {items.length === 0 && <li aria-disabled="true">No matches.</li>}
          {items.map((it, i) => {
            const header = it.group !== lastGroup ? <li className="group" role="presentation">{it.group}</li> : null;
            lastGroup = it.group;
            return (
              <Fragment key={it.key}>
                {header}
                <li id={`pal-${i}`} role="option" aria-selected={i === active} onMouseEnter={() => setActive(i)} onClick={it.run}>
                  <span aria-hidden="true" style={{ width: 18, textAlign: 'center' }}>{it.icon}</span>
                  {it.label}
                  {it.hint && <span className="hint">{it.hint}</span>}
                </li>
              </Fragment>
            );
          })}
        </ul>
        <footer><span><kbd>↑</kbd> <kbd>↓</kbd> move</span><span><kbd>Enter</kbd> open</span><span><kbd>Esc</kbd> close</span></footer>
      </div>
    </div>
  );
}
