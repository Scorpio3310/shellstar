'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const f = require('../lib/formatters.js');

test('formats bytes in the unit that fits', () => {
  assert.equal(f.formatBytesDecimal(1500), '1.5 kB');
  assert.equal(f.formatBytesBinary(1536), '1.5 KiB');
});

test('counts with the right plural', () => {
  assert.equal(f.formatFileCount(1), '1 file');
  assert.equal(f.formatPersonCount(3), '3 people');
});

test('Fahrenheit is cut to one decimal', () => {
  assert.equal(f.formatTemperatureFahrenheit(70.68), '70.6 °F');
});

test('Celsius is rounded to one decimal', () => {
  assert.equal(f.formatTemperatureCelsius(21.68), '21.7 °C');
});

test('a value that is not a number is refused', () => {
  assert.throws(() => f.formatTemperatureCelsius('21'), TypeError);
});
