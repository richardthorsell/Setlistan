// Own page-view counter. Pure logic without a database, so it can be tested without a network.
// We only count views per page and day. No IP address, no cookies, no link to a person, and the query string
// and # are removed from the address because they can contain ids.

const MAX_SEGMENTS = 3;
const MAX_LENGTH = 120;

// Browsers that are not people. A simple list is enough: the numbers should show trends, not be an audit.
const BOT = /bot|crawl|spider|slurp|facebookexternalhit|preview|headless|lighthouse|pingdom|uptime|monitor|curl|wget|python|node-fetch|axios|vercel-/i;

export function isBot(userAgent: string | null | undefined): boolean {
  return !userAgent || BOT.test(userAgent);
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Turns an address into a page that can be counted: "/l/5b1c…?x=7" becomes "/l/:id".
 * Returns null for anything that should not be counted (API calls, internal files, odd characters).
 */
export function normalizePath(raw: unknown): string | null {
  if (typeof raw !== "string" || raw.length === 0 || raw.length > 400) return null;
  let path = raw.split("#")[0].split("?")[0];
  if (!path.startsWith("/") || path.startsWith("//")) return null;
  if (path.length > 1) path = path.replace(/\/+$/, "");
  if (/^\/(api|_next)(\/|$)/.test(path)) return null;

  let segments: string[];
  try {
    segments = path.split("/").slice(1).map((s) => decodeURIComponent(s).toLowerCase());
  } catch {
    return null;
  }
  if (segments.length === 1 && segments[0] === "") return "/";
  if (segments.length > MAX_SEGMENTS) segments = segments.slice(0, MAX_SEGMENTS);

  const cleaned: string[] = [];
  for (const s of segments) {
    if (!/^[a-z0-9åäö._~-]{1,80}$/.test(s)) return null;
    // Ids, long codes and anything with digits count as "an id", so one shared list does not become a page of its own.
    cleaned.push(UUID.test(s) || /\d/.test(s) || s.length > 30 ? ":id" : s);
  }
  // Shared lists live under /l/<code>. The code is a secret link, so it is never kept, whatever it looks like.
  if (cleaned[0] === "l" && cleaned.length > 1) cleaned[1] = ":id";
  const result = `/${cleaned.join("/")}`;
  return result.length <= MAX_LENGTH ? result : null;
}
