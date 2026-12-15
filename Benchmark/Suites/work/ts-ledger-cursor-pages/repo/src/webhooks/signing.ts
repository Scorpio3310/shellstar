import { createHmac, timingSafeEqual } from "node:crypto";

/** How far a signature's time may be from the receiver's clock before the receiver should refuse it. */
export const DEFAULT_TOLERANCE_SECONDS = 300;

/**
 * The `Ledger-Signature` header of a delivery: the time it was signed, in whole seconds since the epoch,
 * and an HMAC-SHA256 of `<time>.<body>` with the endpoint's secret. The time is signed too, so that a
 * delivery cannot be replayed later with a fresh time.
 */
export function signatureHeader(body: string, secret: string, at: Date): string {
  const time = Math.floor(at.getTime() / 1000);
  return `t=${time},v1=${hmac(secret, `${time}.${body}`)}`;
}

function hmac(secret: string, payload: string): string {
  return createHmac("sha256", secret).update(payload).digest("hex");
}

function parseHeader(header: string): { time: number; signatures: string[] } | null {
  let time: number | null = null;
  const signatures: string[] = [];
  for (const part of header.split(",")) {
    const [key, value] = part.trim().split("=", 2);
    if (value === undefined) return null;
    if (key === "t") {
      if (!/^\d{1,12}$/.test(value)) return null;
      time = Number(value);
    } else if (key === "v1") {
      signatures.push(value);
    }
  }
  return time === null || signatures.length === 0 ? null : { time, signatures };
}

/**
 * What a receiver does with a delivery: true if one of the header's signatures matches the body and the
 * secret, and the header's time is within the tolerance of `now`. Ledger's own tests use it; it is
 * exported for integrations written in TypeScript.
 */
export function verifySignature(
  header: string,
  body: string,
  secret: string,
  now: Date,
  toleranceSeconds = DEFAULT_TOLERANCE_SECONDS,
): boolean {
  const parsed = parseHeader(header);
  if (!parsed) return false;
  if (Math.abs(now.getTime() / 1000 - parsed.time) > toleranceSeconds) return false;
  const expected = Buffer.from(hmac(secret, `${parsed.time}.${body}`), "hex");
  return parsed.signatures.some((signature) => {
    if (!/^[0-9a-f]{64}$/.test(signature)) return false;
    return timingSafeEqual(Buffer.from(signature, "hex"), expected);
  });
}
