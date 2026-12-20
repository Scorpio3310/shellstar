/** Where the service gets the time from. Everything that stamps a record takes a Clock, never `new Date()`. */
export interface Clock {
  now(): Date;
}

export const systemClock: Clock = {
  now: () => new Date(),
};

/** A clock that stands still until it is moved: for tests and for replaying imports. */
export interface ManualClock extends Clock {
  set(iso: string): void;
  advance(milliseconds: number): void;
}

export function manualClock(start: string): ManualClock {
  let current = parseInstant(start);
  return {
    now: () => new Date(current),
    set(iso: string) {
      current = parseInstant(iso);
    },
    advance(milliseconds: number) {
      current += milliseconds;
    },
  };
}

export function fixedClock(iso: string): Clock {
  const instant = parseInstant(iso);
  return { now: () => new Date(instant) };
}

function parseInstant(iso: string): number {
  const time = Date.parse(iso);
  if (Number.isNaN(time)) throw new RangeError(`not an instant: ${iso}`);
  return time;
}
