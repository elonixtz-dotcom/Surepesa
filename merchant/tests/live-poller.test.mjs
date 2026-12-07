import assert from 'node:assert/strict';
import test from 'node:test';
import { startLivePoller } from '../src/lib/live-poller.ts';

function deferred() {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}
const flush = async () => { await Promise.resolve(); await Promise.resolve(); };
function environment() {
  let visible = true, listener = null, sequence = 0;
  const timers = new Map();
  return {
    host: {
      visible: () => visible,
      schedule: callback => { const id = ++sequence; timers.set(id, callback); return id; },
      cancel: id => { timers.delete(id); },
      subscribe: callback => { listener = callback; return () => { listener = null; }; },
    },
    get scheduled() { return timers.size; },
    get subscribed() { return listener !== null; },
    visibility(value) { visible = value; listener?.(); },
    next() {
      const entry = timers.entries().next().value;
      assert.ok(entry, 'A next refresh should be scheduled');
      timers.delete(entry[0]);
      entry[1]();
    },
  };
}
function observe(load, host) {
  const values = [], errors = [];
  let started = 0, finished = 0;
  const poller = startLivePoller({ load, host,
    onStart: () => { started++; }, onFinish: () => { finished++; },
    onValue: value => values.push(value), onError: error => errors.push(error),
  });
  return { poller, values, errors, get started() { return started; }, get finished() { return finished; } };
}

test('manual refresh and focus events cannot overlap a pending API request', async () => {
  const env = environment(), request = deferred();
  const observed = observe(() => request.promise, env.host);
  observed.poller.refresh();
  observed.poller.refresh();
  env.visibility(true);
  assert.equal(observed.started, 1);
  request.resolve({ status: 'PENDING' });
  await flush();
  assert.deepEqual(observed.values, [{ status: 'PENDING' }]);
  assert.equal(env.scheduled, 1);
  env.next();
  assert.equal(observed.started, 2);
  observed.poller.stop();
});

test('disposing a business scope discards its late response and removes listeners', async () => {
  const env = environment(), oldBusiness = deferred();
  const observed = observe(() => oldBusiness.promise, env.host);
  observed.poller.stop();
  oldBusiness.resolve({ businessId: 'previous-business', balance: '99999' });
  await flush();
  assert.deepEqual(observed.values, []);
  assert.equal(observed.finished, 0);
  assert.equal(env.scheduled, 0);
  assert.equal(env.subscribed, false);
  observed.poller.refresh();
  assert.equal(observed.started, 1);
});

test('background tabs pause polling and resume immediately when visible', async () => {
  const env = environment();
  const observed = observe(async () => 'server-value', env.host);
  await flush();
  assert.equal(env.scheduled, 1);
  env.visibility(false);
  assert.equal(env.scheduled, 0);
  assert.equal(observed.started, 1);
  env.visibility(true);
  await flush();
  assert.equal(observed.started, 2);
  assert.equal(env.scheduled, 1);
  observed.poller.stop();
  assert.equal(env.scheduled, 0);
});

test('a request finishing while hidden cannot restart background polling', async () => {
  const env = environment(), request = deferred();
  const observed = observe(() => request.promise, env.host);
  env.visibility(false);
  request.resolve('confirmed');
  await flush();
  assert.equal(env.scheduled, 0);
  assert.deepEqual(observed.values, ['confirmed']);
  env.visibility(true);
  assert.equal(observed.started, 2);
  observed.poller.stop();
});

test('network failure reports an error, then the next response restores updates', async () => {
  const env = environment();
  let attempts = 0;
  const observed = observe(async () => {
    if (++attempts === 1) throw new Error('Network unavailable');
    return { status: 'SUCCEEDED', amount: '1000' };
  }, env.host);
  await flush();
  assert.equal(observed.errors[0]?.message, 'Network unavailable');
  assert.deepEqual(observed.values, []);
  assert.equal(env.scheduled, 1);
  env.next();
  await flush();
  assert.deepEqual(observed.values, [{ status: 'SUCCEEDED', amount: '1000' }]);
  observed.poller.stop();
});
