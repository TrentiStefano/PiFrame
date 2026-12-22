import assert from 'node:assert/strict';
import { test } from 'node:test';
import { verdict } from './verdict.mjs';

test('a silent protected run passes only when the control run reached the listener', () => {
  assert.equal(verdict({ control: true, guarded: false }), 'PASS');
});

test('a silent protected run without a working control proves nothing', () => {
  assert.equal(verdict({ control: false, guarded: false }), 'NO CONTROL');
});

test('a protected run that reaches the listener fails, with or without a control', () => {
  assert.equal(verdict({ control: true, guarded: true }), 'FAIL');
  assert.equal(verdict({ control: false, guarded: true }), 'FAIL');
});

test('an API the context does not offer is not counted as blocked by a protection', () => {
  assert.equal(verdict({ control: false, guarded: false, unavailable: true }), 'UNAVAILABLE');
});
