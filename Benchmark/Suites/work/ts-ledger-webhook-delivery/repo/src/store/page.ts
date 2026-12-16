export interface PageRequest {
  offset: number;
  limit: number;
}

export interface PageResult<T> {
  items: T[];
  total: number;
}

export function paginate<T>(items: readonly T[], page: PageRequest): PageResult<T> {
  return { items: items.slice(page.offset, page.offset + page.limit), total: items.length };
}

interface Created {
  readonly id: string;
  readonly created_at: string;
}

/** The order of every list the API returns: newest first, and among records made at the same instant, the larger id first. */
export function newestFirst(a: Created, b: Created): number {
  if (a.created_at !== b.created_at) return a.created_at < b.created_at ? 1 : -1;
  return a.id < b.id ? 1 : a.id > b.id ? -1 : 0;
}
