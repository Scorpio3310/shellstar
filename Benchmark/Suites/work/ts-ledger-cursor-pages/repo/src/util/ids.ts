import { randomBytes } from "node:crypto";

/** Makes record ids such as `inv_3k9x1m2q8w7e`. The prefix says what kind of record an id belongs to. */
export interface IdGenerator {
  next(prefix: string): string;
}

const ALPHABET = "0123456789abcdefghjkmnpqrstvwxyz";

export const randomIds: IdGenerator = {
  next(prefix: string): string {
    const bytes = randomBytes(12);
    let body = "";
    for (const byte of bytes) body += ALPHABET[byte % ALPHABET.length];
    return `${prefix}_${body}`;
  },
};

/**
 * Ids counted per prefix and zero-padded, so that they sort in the order they were made:
 * `inv_000001`, `inv_000002`, … Used by the tests and by `seed`.
 */
export function sequentialIds(): IdGenerator {
  const counters = new Map<string, number>();
  return {
    next(prefix: string): string {
      const count = (counters.get(prefix) ?? 0) + 1;
      counters.set(prefix, count);
      return `${prefix}_${String(count).padStart(6, "0")}`;
    },
  };
}

export function hasPrefix(id: string, prefix: string): boolean {
  return id.startsWith(prefix + "_") && id.length > prefix.length + 1;
}
