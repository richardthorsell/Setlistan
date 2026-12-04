import { isBot, normalizePath } from "@/lib/pageviews";
import { adminClient } from "@/lib/supabase/admin";

export const runtime = "nodejs";

// Receives "a page was shown" from the browser. Open to everyone (also logged-out visitors), but only stores a count per
// page and day. Always answers 204, so a failure is never visible to the visitor.
export async function POST(request: Request) {
  try {
    if (isBot(request.headers.get("user-agent"))) return new Response(null, { status: 204 });
    const text = await request.text();
    if (text.length > 500) return new Response(null, { status: 204 });
    const path = normalizePath((JSON.parse(text) as { path?: unknown }).path);
    const admin = adminClient();
    if (path && admin) await admin.rpc("track_page_view", { p_path: path });
  } catch {
    // Statistics must never disturb the app.
  }
  return new Response(null, { status: 204 });
}
