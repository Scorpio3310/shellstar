import type { Sequences } from "./store.ts";

export class MemorySequences implements Sequences {
  readonly #values: Map<string, number>;
  readonly #onChange: () => void;

  constructor(values: Record<string, number> = {}, onChange: () => void = () => {}) {
    this.#values = new Map(Object.entries(values));
    this.#onChange = onChange;
  }

  next(name: string): number {
    const value = (this.#values.get(name) ?? 0) + 1;
    this.#values.set(name, value);
    this.#onChange();
    return value;
  }

  peek(name: string): number {
    return this.#values.get(name) ?? 0;
  }

  snapshot(): Record<string, number> {
    return Object.fromEntries(this.#values);
  }
}
