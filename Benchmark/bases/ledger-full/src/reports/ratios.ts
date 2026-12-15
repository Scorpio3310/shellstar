/**
 * Ratios as reports show them: decimal text with a fixed number of decimals, rounded half up (away from
 * zero), worked out in whole numbers so that 2/3 is "0.7" on every machine. Reports never divide
 * floating-point numbers; DSO, shares and averages of days all come through here.
 */
export function ratio(numerator: bigint | number, denominator: bigint | number, decimals = 1): string | null {
  const n = BigInt(numerator);
  const d = BigInt(denominator);
  if (d === 0n) return null;
  const negative = n < 0n !== d < 0n;
  const a = n < 0n ? -n : n;
  const b = d < 0n ? -d : d;
  const scale = 10n ** BigInt(decimals);
  const scaled = (a * scale * 2n + b) / (2n * b);
  const whole = scaled / scale;
  const fraction = scaled % scale;
  const text = decimals === 0 ? `${whole}` : `${whole}.${fraction.toString().padStart(decimals, "0")}`;
  return negative && scaled !== 0n ? `-${text}` : text;
}

/** `part` as a percentage of `whole`: percentOf(1, 3) is "33.3". Null when the whole is zero. */
export function percentOf(part: bigint | number, whole: bigint | number, decimals = 1): string | null {
  return ratio(BigInt(part) * 100n, whole, decimals);
}

/** Whole days compared without dividing: whether a/b is more than c/d, for positive b and d. */
export function largerRatio(a: number, b: number, c: number, d: number): boolean {
  return BigInt(a) * BigInt(d) > BigInt(c) * BigInt(b);
}
