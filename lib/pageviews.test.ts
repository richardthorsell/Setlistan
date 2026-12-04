import { test } from "node:test";
import assert from "node:assert/strict";

import { isBot, normalizePath } from "./pageviews.ts";

test("normalizePath tar bort frågedel och id:n", () => {
  assert.equal(normalizePath("/"), "/");
  assert.equal(normalizePath("/sets?x=abc"), "/sets");
  assert.equal(normalizePath("/l/5b1c2d3e-1111-2222-3333-444455556666/x#y"), "/l/:id/x");
  assert.equal(normalizePath("/prov/123/"), "/prov/:id");
  assert.equal(normalizePath("/Login"), "/login");
});

test("normalizePath kapar djupa adresser och avvisar sådant som inte ska räknas", () => {
  assert.equal(normalizePath("/a/b/c/d/e"), "/a/b/c");
  assert.equal(normalizePath("/api/hub"), null);
  assert.equal(normalizePath("/_next/static/x.js"), null);
  assert.equal(normalizePath("//evil.example"), null);
  assert.equal(normalizePath("/med mellanslag"), null);
  assert.equal(normalizePath("/%E0%A4%A"), null);
  assert.equal(normalizePath(42), null);
  assert.equal(normalizePath("/" + "x".repeat(500)), null);
  // ett långt namn blir ett id och kan alltså inte skapa en egen rad per påhittad adress
  assert.equal(normalizePath("/" + "x".repeat(40)), "/:id");
});

test("isBot känner igen robotar och saknad user-agent", () => {
  assert.equal(isBot(null), true);
  assert.equal(isBot("Mozilla/5.0 (compatible; Googlebot/2.1)"), true);
  assert.equal(isBot("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1"), false);
});

test("shared list codes are never kept, even when they look harmless", () => {
  assert.equal(normalizePath("/l/abcdef"), "/l/:id");
  assert.equal(normalizePath("/l"), "/l");
});
