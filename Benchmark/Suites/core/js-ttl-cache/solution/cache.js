'use strict';

// A cache that keeps at most `max` entries and forgets each one `ttl` milliseconds after it was set.
// When it is full, the entry that was used least recently goes first. Setting or reading an entry
// counts as using it. Time comes from `now()`, so that tests can move it without waiting.
//
// An entry set at time t lives while now() < t + ttl. From t + ttl on it is gone: get() does not
// return it, has() is false, and it is not counted in size or listed by keys(). Entries that are
// gone never push out live ones.
class TTLCache {
  constructor({ max = 100, ttl = 60000, now = Date.now } = {}) {
    if (!Number.isInteger(max) || max < 1) throw new RangeError('max must be a whole number of at least 1');
    if (!(typeof ttl === 'number' && ttl > 0)) throw new RangeError('ttl must be a positive number of milliseconds');
    this.max = max;
    this.ttl = ttl;
    this.now = now;
    // key -> { value, expires }. A Map keeps the order of insertion: the least recently used first.
    this.entries = new Map();
  }

  // Forgets every entry whose time is up.
  prune() {
    const now = this.now();
    for (const [key, entry] of this.entries) {
      if (entry.expires <= now) this.entries.delete(key);
    }
  }

  set(key, value) {
    this.entries.delete(key);
    this.prune();
    this.entries.set(key, { value, expires: this.now() + this.ttl });
    while (this.entries.size > this.max) {
      const oldest = this.entries.keys().next().value;
      this.entries.delete(oldest);
    }
    return this;
  }

  get(key) {
    const entry = this.entries.get(key);
    if (entry === undefined) return undefined;
    this.entries.delete(key);
    if (entry.expires <= this.now()) return undefined;
    // Put back at the end: now the most recently used.
    this.entries.set(key, entry);
    return entry.value;
  }

  has(key) {
    const entry = this.entries.get(key);
    return entry !== undefined && entry.expires > this.now();
  }

  delete(key) {
    return this.entries.delete(key);
  }

  clear() {
    this.entries.clear();
  }

  get size() {
    this.prune();
    return this.entries.size;
  }

  // The live keys, the least recently used first.
  keys() {
    const now = this.now();
    return [...this.entries].filter(([, entry]) => entry.expires > now).map(([key]) => key);
  }
}

module.exports = { TTLCache };
