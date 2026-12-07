import { useCallback, useEffect, useRef, useState } from 'react';
import { startLivePoller } from './live-poller';

interface Resource<T> {
  scope: string;
  data: T | null;
  error: Error | null;
  refreshing: boolean;
  updatedAt: Date | null;
}

/** Keep server data current without blanking a loaded view on every refresh. */
export function useLiveResource<T>(scope: string, load: () => Promise<T>, intervalMs = 4000, enabled = true) {
  const [state, setState] = useState<Resource<T>>({ scope, data: null, error: null, refreshing: enabled, updatedAt: null });
  const refreshRef = useRef<(() => void) | null>(null);
  const refresh = useCallback(() => refreshRef.current?.(), []);

  useEffect(() => {
    setState({ scope, data: null, error: null, refreshing: enabled, updatedAt: null });
    if (!enabled) return;
    const poller = startLivePoller({
      load,
      intervalMs,
      onStart: () => setState(previous => ({ ...previous, refreshing: true })),
      onValue: data => setState({ scope, data, error: null, refreshing: true, updatedAt: new Date() }),
      onError: error => setState(previous => ({ ...previous, error: error instanceof Error ? error : new Error('Could not refresh data') })),
      onFinish: () => setState(previous => ({ ...previous, refreshing: false })),
      host: {
        visible: () => document.visibilityState !== 'hidden',
        schedule: (callback, delay) => window.setTimeout(callback, delay),
        cancel: handle => window.clearTimeout(handle as number),
        subscribe: callback => {
          document.addEventListener('visibilitychange', callback);
          window.addEventListener('focus', callback);
          window.addEventListener('online', callback);
          return () => {
            document.removeEventListener('visibilitychange', callback);
            window.removeEventListener('focus', callback);
            window.removeEventListener('online', callback);
          };
        },
      },
    });
    refreshRef.current = poller.refresh;
    return () => {
      refreshRef.current = null;
      poller.stop();
    };
  }, [scope, load, intervalMs, enabled]);

  // A business/filter change must not render the previous scope even for one frame.
  const current = state.scope === scope ? state : { data: null, error: null, refreshing: enabled, updatedAt: null };
  return { ...current, busy: current.data === null && current.refreshing, refresh };
}
