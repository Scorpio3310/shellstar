'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

// The cache of the work tree under test. It is loaded in each test, so that a file that no longer loads
// fails every test and not the whole run.
function load() {
  return require(path.join(process.cwd(), 'cache.js')).TTLCache;
}

function clock(start = 1000) {
  let time = start;
  return { now: () => time, advance: (ms) => { time += ms; } };
}

test('an expired entry is not returned', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', 'x');
  time.advance(150);
  assert.equal(cache.get('a'), undefined);
});

test('an entry is gone exactly at set time + ttl', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', 'x');
  time.advance(99);
  assert.equal(cache.get('a'), 'x');
  time.advance(1);
  assert.equal(cache.get('a'), undefined);
  assert.equal(cache.has('a'), false);
});

test('reading an entry counts as using it', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 2, ttl: 1000, now: time.now });
  cache.set('a', 1);
  cache.set('b', 2);
  assert.equal(cache.get('a'), 1);
  cache.set('c', 3);
  assert.equal(cache.get('b'), undefined);
  assert.equal(cache.get('a'), 1);
  assert.equal(cache.get('c'), 3);
});

test('reading changes the order of keys()', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 3, ttl: 1000, now: time.now });
  cache.set('a', 1).set('b', 2).set('c', 3);
  cache.get('a');
  assert.deepEqual(cache.keys(), ['b', 'c', 'a']);
});

test('size leaves out expired entries', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', 1);
  time.advance(60);
  cache.set('b', 2);
  assert.equal(cache.size, 2);
  time.advance(50);
  assert.equal(cache.size, 1);
  time.advance(100);
  assert.equal(cache.size, 0);
});

test('expired entries do not push out live ones', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 2, ttl: 100, now: time.now });
  cache.set('a', 1);
  time.advance(60);
  cache.set('b', 2);
  time.advance(10);
  cache.get('a');
  time.advance(40);
  // 'a' expired at 100 although it was read last. 'b' lives until 160.
  cache.set('c', 3);
  assert.equal(cache.get('b'), 2);
  assert.equal(cache.get('c'), 3);
  assert.deepEqual(cache.keys(), ['b', 'c']);
});

test('setting a key again renews its time', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', 1);
  time.advance(80);
  cache.set('a', 2);
  time.advance(80);
  assert.equal(cache.get('a'), 2);
});

test('a live entry is returned', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', { n: 1 });
  assert.deepEqual(cache.get('a'), { n: 1 });
  assert.equal(cache.get('missing'), undefined);
});

test('the least recently set entry goes first when full', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 2, ttl: 1000, now: time.now });
  cache.set('a', 1).set('b', 2).set('c', 3);
  assert.equal(cache.has('a'), false);
  assert.deepEqual(cache.keys(), ['b', 'c']);
});

test('has() follows the time', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', 1);
  assert.equal(cache.has('a'), true);
  time.advance(100);
  assert.equal(cache.has('a'), false);
});

test('delete and clear', () => {
  const TTLCache = load(), time = clock();
  const cache = new TTLCache({ max: 5, ttl: 100, now: time.now });
  cache.set('a', 1).set('b', 2);
  assert.equal(cache.delete('a'), true);
  assert.equal(cache.delete('a'), false);
  assert.deepEqual(cache.keys(), ['b']);
  cache.clear();
  assert.equal(cache.size, 0);
  assert.deepEqual(cache.keys(), []);
});

test('the constructor refuses a bad max or ttl', () => {
  const TTLCache = load();
  assert.throws(() => new TTLCache({ max: 0 }), RangeError);
  assert.throws(() => new TTLCache({ max: 1.5 }), RangeError);
  assert.throws(() => new TTLCache({ ttl: 0 }), RangeError);
});
