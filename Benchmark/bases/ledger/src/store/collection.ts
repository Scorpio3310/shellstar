export interface Identified {
  readonly id: string;
}

/**
 * Records of one kind, by id, in the order they were inserted. Records go in and come out as copies, so
 * that a caller that changes an object it got does not change what is stored until it calls `update`.
 */
export interface Collection<T extends Identified> {
  get(id: string): T | undefined;
  all(): T[];
  insert(record: T): void;
  update(record: T): void;
  delete(id: string): boolean;
  count(): number;
}

export class MemoryCollection<T extends Identified> implements Collection<T> {
  readonly #records = new Map<string, T>();
  readonly #name: string;
  #onChange: () => void;

  constructor(name: string, records: readonly T[] = [], onChange: () => void = () => {}) {
    this.#name = name;
    this.#onChange = onChange;
    for (const record of records) this.#records.set(record.id, structuredClone(record));
  }

  get(id: string): T | undefined {
    const record = this.#records.get(id);
    return record === undefined ? undefined : structuredClone(record);
  }

  all(): T[] {
    return [...this.#records.values()].map((record) => structuredClone(record));
  }

  insert(record: T): void {
    if (this.#records.has(record.id)) throw new Error(`${this.#name}: ${record.id} exists already`);
    this.#records.set(record.id, structuredClone(record));
    this.#onChange();
  }

  update(record: T): void {
    if (!this.#records.has(record.id)) throw new Error(`${this.#name}: no ${record.id} to update`);
    this.#records.set(record.id, structuredClone(record));
    this.#onChange();
  }

  delete(id: string): boolean {
    const deleted = this.#records.delete(id);
    if (deleted) this.#onChange();
    return deleted;
  }

  count(): number {
    return this.#records.size;
  }

  /** What a file store writes: the records as they are, in order. */
  snapshot(): T[] {
    return [...this.#records.values()];
  }
}
