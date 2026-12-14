`cache.js` is a cache that keeps at most `max` entries and forgets each entry `ttl` milliseconds after it was set, dropping the least recently used entry when it is full. The comment at the top of the file says exactly how it should behave, but the code does not do all of it: expired entries are still returned, reading an entry does not count as using it, and expired entries are still counted and can push out live ones.

Fix `cache.js` so that it behaves as its comment says. Keep its interface (`set`, `get`, `has`, `delete`, `clear`, `size`, `keys`, and the constructor's `max`, `ttl` and `now` options) as it is, and do not use the real clock: time comes only from `now()`.

Run the tests with `node --test test/cache.test.js` (or `npm test`).
