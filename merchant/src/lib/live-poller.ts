/** One request at a time. Stopped scopes never publish a late response. */
export interface PollHost {
  visible(): boolean;
  schedule(callback: () => void, delay: number): unknown;
  cancel(handle: unknown): void;
  subscribe(callback: () => void): () => void;
}

export function startLivePoller<T>({ load, onStart, onValue, onError, onFinish, host, intervalMs = 4000 }: {
  load: () => Promise<T>;
  onStart: () => void;
  onValue: (value: T) => void;
  onError: (error: unknown) => void;
  onFinish: () => void;
  host: PollHost;
  intervalMs?: number;
}) {
  let active = true;
  let running = false;
  let timer: unknown;

  const clear = () => {
    if (timer !== undefined) host.cancel(timer);
    timer = undefined;
  };
  const refresh = async () => {
    if (!active || running) return;
    clear();
    running = true;
    onStart();
    try {
      const value = await load();
      if (active) onValue(value);
    } catch (error) {
      if (active) onError(error);
    } finally {
      running = false;
      if (active) {
        onFinish();
        if (host.visible()) timer = host.schedule(() => { void refresh(); }, intervalMs);
      }
    }
  };
  const unsubscribe = host.subscribe(() => {
    clear();
    if (host.visible()) void refresh();
  });
  void refresh();
  return {
    refresh: () => { void refresh(); },
    stop: () => {
      active = false;
      clear();
      unsubscribe();
    },
  };
}
