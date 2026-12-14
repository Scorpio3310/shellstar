'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { TTLCache } = require('../cache.js');

// A clock the tests move by hand.
function clock(start = 0) {
  let time = start;
  return { now: () => time, advance: (ms) => { time += ms; } };
}

test('keeps a value until it expires', () => {
  const time = clock();
  const cache = new TTLCache({ max: 3, ttl: 1000, now: time.now });
  cache.set('a', 1);
  time.advance(999);
  assert.equal(cache.get('a'), 1);
});

test('forgets a value once it has expired', () => {
  const time = clock();
  const cache = new TTLCache({ max: 3, ttl: 1000, now: time.now });
  cache.set('a', 1);
  time.advance(1000);
  assert.equal(cache.get('a'), undefined);
});

test('drops the least recently set entry when full', () => {
  const cache = new TTLCache({ max: 2, ttl: 1000, now: () => 0 });
  cache.set('a', 1).set('b', 2).set('c', 3);
  assert.deepEqual(cache.keys(), ['b', 'c']);
});
