import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import { handle } from "../src/index.js";
import { reportBody, validate } from "../src/report.js";

const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]).toString("base64");

const good = () => ({
  product: "lampblack",
  productVersion: "0.1.0",
  kind: "logo",
  app: { name: "Canva", bundleID: "com.canva.CanvaDesktop", version: "1.98.0" },
  macos: "27.3",
  iconStyle: "RegularDark",
  reviewNote: "",
  note: "The logo | went white\nall over",
  email: "me@example.com",
  images: { light: PNG, lampblack: PNG, macos: PNG },
});

let stored;
let calls;
let searchHits;
const env = () => ({
  GITHUB_TOKEN: "t",
  REPORTS_REPO: "o/reports",
  REPORTS_ENABLED: "true",
  REPORT_FILES: {
    put: async (key, bytes) => stored.set(key, bytes),
    get: async (key) => (stored.has(key) ? { body: stored.get(key) } : null),
  },
});

const post = (body) =>
  new Request("https://report.wodiom.com/", {
    method: "POST",
    body: typeof body === "string" ? body : JSON.stringify(body),
  });

const realFetch = globalThis.fetch;
beforeEach(() => {
  stored = new Map();
  calls = [];
  searchHits = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, method: init.method, body: init.body ? JSON.parse(init.body) : null });
    if (url.includes("/search/issues")) return new Response(JSON.stringify({ items: searchHits }));
    return new Response(JSON.stringify({ number: 12 }), { status: 201 });
  };
});
afterEach(() => (globalThis.fetch = realFetch));

test("a first report stores the images and opens an issue titled with the product and bundle ID", async () => {
  const res = await handle(post(good()), env());
  assert.equal(res.status, 201);
  assert.deepEqual(await res.json(), { number: 12 });

  assert.equal(stored.size, 3);
  const [key] = stored.keys();
  assert.match(key, /^[0-9a-f-]{36}\/light\.png$/);

  assert.ok(decodeURIComponent(calls[0].url).includes('label:lampblack in:title "(com.canva.CanvaDesktop)"'));
  const create = calls[1];
  assert.equal(create.url, "https://api.github.com/repos/o/reports/issues");
  assert.equal(create.body.title, "Lampblack: Canva (com.canva.CanvaDesktop)");
  assert.deepEqual(create.body.labels, ["lampblack", "logo"]);
  assert.ok(create.body.body.includes(`https://report.wodiom.com/files/${key}`));
  assert.ok(create.body.body.includes("me@example.com"));
});

test("a report on an app with an open issue becomes a comment and adds its label", async () => {
  searchHits = [{ number: 4 }];
  const res = await handle(post({ ...good(), kind: "macos" }), env());
  assert.equal(res.status, 201);
  assert.deepEqual(await res.json(), { number: 4 });
  assert.equal(calls[1].url, "https://api.github.com/repos/o/reports/issues/4/comments");
  assert.equal(calls[2].url, "https://api.github.com/repos/o/reports/issues/4/labels");
  assert.deepEqual(calls[2].body, { labels: ["lampblack", "macos-version"] });
  assert.equal(calls.length, 3);
});

test("stored images are served back as PNGs", async () => {
  await handle(post(good()), env());
  const e = env();
  e.REPORT_FILES.get = async (key) => (stored.has(key) ? { body: stored.get(key) } : null);
  const [key] = stored.keys();
  const res = await handle(new Request(`https://report.wodiom.com/files/${key}`), e);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("content-type"), "image/png");

  const missing = await handle(
    new Request("https://report.wodiom.com/files/00000000-0000-0000-0000-000000000000/light.png"),
    e,
  );
  assert.equal(missing.status, 404);
});

test("rejects what the app shouldn't send, before storing anything", async () => {
  const bad = [
    { ...good(), kind: "ugly" },
    { ...good(), product: "nope" },
    { ...good(), product: undefined },
    { ...good(), app: { name: "Canva", bundleID: "com.canva/../x" } },
    { ...good(), email: "nope" },
    { ...good(), images: { lampblack: PNG } },
    { ...good(), images: { light: Buffer.from("GIF89a").toString("base64") } },
    { ...good(), images: { light: PNG, extra: PNG } },
  ];
  for (const report of bad) {
    const res = await handle(post(report), env());
    assert.equal(res.status, 400, JSON.stringify(await res.json()));
  }
  assert.equal(stored.size, 0);
  assert.equal(calls.length, 0);
});

test("switched off, it turns reports away", async () => {
  const res = await handle(post(good()), { ...env(), REPORTS_ENABLED: "false" });
  assert.equal(res.status, 503);
});

test("GitHub failing is a 502", async () => {
  globalThis.fetch = async () => new Response("down", { status: 500 });
  const original = console.error;
  console.error = () => {};
  try {
    assert.equal((await handle(post(good()), env())).status, 502);
  } finally {
    console.error = original;
  }
});

test("the body keeps the table intact and pings nobody", () => {
  const report = validate({ ...good(), note: "ask @octocat", app: { ...good().app, name: "A|B" } });
  const body = reportBody(report, { light: "https://x/l.png" });
  assert.ok(body.includes("@\u200Boctocat"));
  assert.ok(body.includes("| App | A\\|B 1.98.0 |"));
  assert.ok(body.includes("| Product | Lampblack 0.1.0 |"));
  assert.ok(!body.includes("alt=\"Lampblack\""));
});
