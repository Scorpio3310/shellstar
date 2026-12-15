`lib/formatters.js` holds the dashboard's display formatters, one function per kind of value: over 150 of them in some 2,500 lines, many alike.

`formatTemperatureCelsius` cuts its value to one decimal instead of rounding it: 21.68 °C shows as "21.6 °C" where it should be "21.7 °C". Change that one function so that it rounds to the nearest tenth as `Math.round` does: 21.68 gives "21.7 °C", -3.26 gives "-3.3 °C" and 99.96 gives "100.0 °C". It must still refuse anything but a finite number with a `TypeError`.

Change nothing else. Every other formatter, the other temperature formatters included, must give exactly what it gives now, and the file must export the same functions.

Run the tests with `node --test test/formatters.test.js` (or `npm test`).
