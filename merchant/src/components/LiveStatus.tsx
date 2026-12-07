export function LiveStatus({ updatedAt, refreshing, error = false }: { updatedAt: Date | null; refreshing: boolean; error?: boolean }) {
  return <span className={`live-status${error ? ' interrupted' : ''}`} title={updatedAt ? `Last updated ${updatedAt.toLocaleTimeString('en-GB')}` : undefined}>
    <i aria-hidden="true" />
    {error ? 'Updates interrupted · retrying' : !updatedAt ? 'Connecting…' : refreshing ? 'Updating…' : 'Updates automatically'}
  </span>;
}
