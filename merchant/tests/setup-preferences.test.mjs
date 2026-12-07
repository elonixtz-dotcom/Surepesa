import assert from 'node:assert/strict';
import test from 'node:test';
import { firstPaymentSuggestionSkipped, requiredSetupSteps, skipFirstPaymentSuggestion } from '../src/lib/setup-preferences.ts';

test('unreceived first payment and unavailable payout do not block completed business setup', () => {
  const steps = [
    { key: 'details', done: true },
    { key: 'verification', done: true },
    { key: 'payout', done: false },
    { key: 'first_payment', done: false },
  ];
  const required = requiredSetupSteps(steps);
  assert.equal(required.length, 2);
  assert.equal(required.every(step => step.done), true);
  assert.equal(steps.find(step => step.key === 'first_payment').done, false);
  assert.equal(requiredSetupSteps([{ key: 'verification', done: false }]).every(step => step.done), false);
});

test('skipping the first-payment suggestion persists only for the selected business', () => {
  const values = new Map();
  const storage = { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, value) };
  assert.equal(firstPaymentSuggestionSkipped('business-a', storage), false);
  assert.equal(skipFirstPaymentSuggestion('business-a', storage), true);
  assert.equal(firstPaymentSuggestionSkipped('business-a', storage), true);
  assert.equal(firstPaymentSuggestionSkipped('business-b', storage), false);
  assert.equal(skipFirstPaymentSuggestion('', storage), false);
  assert.equal(values.size, 1);
});

test('unavailable browser storage does not break onboarding or the skip action', () => {
  const storage = { getItem: () => { throw new Error('Blocked'); }, setItem: () => { throw new Error('Blocked'); } };
  assert.equal(firstPaymentSuggestionSkipped('business-a', storage), false);
  assert.equal(skipFirstPaymentSuggestion('business-a', storage), false);
});
