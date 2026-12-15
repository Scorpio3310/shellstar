export function escapeHtml(text: string): string {
  return text
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

export function padRight(text: string, width: number): string {
  return text.length >= width ? text : text + " ".repeat(width - text.length);
}

export function padLeft(text: string, width: number): string {
  return text.length >= width ? text : " ".repeat(width - text.length) + text;
}

/** Shortens text to `width` characters, ending in "…" when anything was cut. */
export function truncate(text: string, width: number): string {
  if (text.length <= width) return text;
  if (width <= 1) return text.slice(0, width);
  return text.slice(0, width - 1) + "…";
}

/** Collapses runs of white space and trims, as names and descriptions are stored. */
export function squish(text: string): string {
  return text.replace(/\s+/g, " ").trim();
}

export function pluralize(count: number, one: string, many: string = one + "s"): string {
  return `${count} ${count === 1 ? one : many}`;
}
