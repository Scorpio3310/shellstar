/**
 * Exact decimal numbers for money and quantities. A Decimal is an integer number of units at a scale:
 * `{ units: 12345n, scale: 3 }` is 12.345. Nothing here goes through a float, so 0.1 + 0.2 is 0.3 and
 * 1.005 rounds to 1.01.
 */
export interface Decimal {
  readonly units: bigint;
  readonly scale: number;
}

const TEXT = /^([+-])?(\d+)(?:\.(\d+))?$/;
const MAX_SCALE = 12;

export function decimal(units: bigint, scale = 0): Decimal {
  if (!Number.isInteger(scale) || scale < 0) throw new RangeError(`bad scale: ${scale}`);
  return { units, scale };
}

export function isDecimalText(text: string): boolean {
  const match = TEXT.exec(text);
  return match !== null && (match[3] ?? "").length <= MAX_SCALE;
}

/** Reads "12", "-0.5" or "1234.5678". No exponents, no thousands separators, at most 12 decimals. */
export function parseDecimal(text: string): Decimal {
  const match = TEXT.exec(text.trim());
  if (!match) throw new RangeError(`not a decimal number: ${JSON.stringify(text)}`);
  const [, sign, whole, fraction = ""] = match;
  if (fraction.length > MAX_SCALE) throw new RangeError(`too many decimals: ${text}`);
  const units = BigInt(whole + fraction);
  return { units: sign === "-" ? -units : units, scale: fraction.length };
}

export function fromInteger(value: number | bigint): Decimal {
  if (typeof value === "number" && !Number.isSafeInteger(value)) throw new RangeError(`not an integer: ${value}`);
  return { units: BigInt(value), scale: 0 };
}

/** The same value with more decimals. Never loses digits, so it cannot lower the scale. */
export function rescale(value: Decimal, scale: number): Decimal {
  if (scale < value.scale) throw new RangeError(`cannot rescale ${toPlainString(value)} to ${scale} decimals exactly`);
  return { units: value.units * 10n ** BigInt(scale - value.scale), scale };
}

function align(a: Decimal, b: Decimal): [bigint, bigint, number] {
  const scale = Math.max(a.scale, b.scale);
  return [rescale(a, scale).units, rescale(b, scale).units, scale];
}

export function add(a: Decimal, b: Decimal): Decimal {
  const [x, y, scale] = align(a, b);
  return { units: x + y, scale };
}

export function subtract(a: Decimal, b: Decimal): Decimal {
  const [x, y, scale] = align(a, b);
  return { units: x - y, scale };
}

export function multiply(a: Decimal, b: Decimal): Decimal {
  return { units: a.units * b.units, scale: a.scale + b.scale };
}

export function negate(value: Decimal): Decimal {
  return { units: -value.units, scale: value.scale };
}

/** The value divided by 10^places, exactly: 7.5 shifted by 2 is 0.075. */
export function shift(value: Decimal, places: number): Decimal {
  return { units: value.units, scale: value.scale + places };
}

export function compare(a: Decimal, b: Decimal): number {
  const [x, y] = align(a, b);
  return x < y ? -1 : x > y ? 1 : 0;
}

export function sign(value: Decimal): number {
  return value.units < 0n ? -1 : value.units > 0n ? 1 : 0;
}

export function isZero(value: Decimal): boolean {
  return value.units === 0n;
}

/**
 * Rounds to `digits` decimals, half away from zero ("half-up" on invoices: 0.5 → 1, -0.5 → -1), and gives the
 * result as units at that scale: rounding 2.345 to 2 digits gives 235n.
 */
export function roundHalfUp(value: Decimal, digits: number): bigint {
  if (digits >= value.scale) return rescale(value, digits).units;
  const divisor = 10n ** BigInt(value.scale - digits);
  const negative = value.units < 0n;
  const magnitude = negative ? -value.units : value.units;
  let quotient = magnitude / divisor;
  if ((magnitude % divisor) * 2n >= divisor) quotient += 1n;
  return negative ? -quotient : quotient;
}

/**
 * Rounds to `digits` decimals, half to even ("banker's rounding"): a value exactly half way goes to the even
 * neighbour (0.125 → 0.12, 0.135 → 0.14), any other to the nearer one. Only per-invoice tax rounds this way
 * (docs/rounding.md); everything else rounds half up.
 */
export function roundHalfEven(value: Decimal, digits: number): bigint {
  if (digits >= value.scale) return rescale(value, digits).units;
  const divisor = 10n ** BigInt(value.scale - digits);
  const negative = value.units < 0n;
  const magnitude = negative ? -value.units : value.units;
  let quotient = magnitude / divisor;
  const twice = (magnitude % divisor) * 2n;
  if (twice > divisor || (twice === divisor && quotient % 2n === 1n)) quotient += 1n;
  return negative ? -quotient : quotient;
}

/** Drops trailing zeros of the fraction: 1.2500 becomes 1.25, 3.000 becomes 3. */
export function normalize(value: Decimal): Decimal {
  let { units, scale } = value;
  while (scale > 0 && units % 10n === 0n) {
    units /= 10n;
    scale -= 1;
  }
  return { units, scale };
}

/** Plain digits with exactly `scale` decimals: `{units: -5n, scale: 2}` is "-0.05". */
export function toPlainString(value: Decimal): string {
  const negative = value.units < 0n;
  const digits = (negative ? -value.units : value.units).toString().padStart(value.scale + 1, "0");
  const whole = value.scale === 0 ? digits : digits.slice(0, digits.length - value.scale);
  const fraction = value.scale === 0 ? "" : "." + digits.slice(digits.length - value.scale);
  return (negative ? "-" : "") + whole + fraction;
}
