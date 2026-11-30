import { InvalidReport, KINDS, issueTitle, reportBody, searchQuery, validate } from "./report.js";

const MAX_BODY_BYTES = 1536 * 1024;
const FILES = /^\/lampblack\/files\/([0-9a-f-]{36})\/(light|lampblack|macos)\.png$/;

const json = (status, body) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

async function github(env, method, path, body) {
  const res = await fetch(`https://api.github.com${path}`, {
    method,
    headers: {
      authorization: `Bearer ${env.GITHUB_TOKEN}`,
      accept: "application/vnd.github+json",
      "x-github-api-version": "2022-11-28",
      "user-agent": "lampblack-report-relay",
      ...(body ? { "content-type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!res.ok) throw new Error(`GitHub ${res.status} on ${method} ${path}: ${await res.text()}`);
  return res.json();
}

/// Adds the report to the app's open issue, or opens one. Search can lag a
/// minute behind, so two quick reports on a new app may open two issues.
async function file(env, report, body) {
  const label = KINDS[report.kind];
  const q = encodeURIComponent(searchQuery(env.REPORTS_REPO, report));
  const found = await github(env, "GET", `/search/issues?q=${q}&sort=created&order=asc&per_page=1`);
  const existing = found.items?.[0];
  if (existing) {
    await github(env, "POST", `/repos/${env.REPORTS_REPO}/issues/${existing.number}/comments`, { body });
    await github(env, "POST", `/repos/${env.REPORTS_REPO}/issues/${existing.number}/labels`, { labels: [label] });
    return existing.number;
  }
  const issue = await github(env, "POST", `/repos/${env.REPORTS_REPO}/issues`, {
    title: issueTitle(report),
    body,
    labels: [label],
  });
  return issue.number;
}

async function serveFile(env, id, name) {
  const object = await env.REPORT_FILES.get(`${id}/${name}.png`);
  if (!object) return json(404, { error: "Not found." });
  return new Response(object.body, {
    headers: { "content-type": "image/png", "cache-control": "public, max-age=31536000, immutable" },
  });
}

export async function handle(request, env) {
  const url = new URL(request.url);
  const files = url.pathname.match(FILES);
  if (files && request.method === "GET") return serveFile(env, files[1], files[2]);
  if (url.pathname !== "/lampblack") return json(404, { error: "Not found." });
  if (request.method !== "POST") return json(405, { error: "Use POST." });
  if (env.REPORTS_ENABLED !== "true") return json(503, { error: "Reports are switched off right now." });

  const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
  if (env.REPORT_LIMITER) {
    const { success } = await env.REPORT_LIMITER.limit({ key: ip });
    if (!success) return json(429, { error: "Too many reports. Try again in a minute." });
  }

  const raw = await request.text();
  if (new TextEncoder().encode(raw).length > MAX_BODY_BYTES) return json(413, { error: "Report is too large." });

  let report;
  try {
    report = validate(JSON.parse(raw));
  } catch (err) {
    if (err instanceof InvalidReport) return json(400, { error: err.message });
    if (err instanceof SyntaxError) return json(400, { error: "Report isn't valid JSON." });
    throw err;
  }

  const id = crypto.randomUUID();
  const imageURLs = {};
  try {
    for (const [name, bytes] of Object.entries(report.images)) {
      await env.REPORT_FILES.put(`${id}/${name}.png`, bytes, { httpMetadata: { contentType: "image/png" } });
      imageURLs[name] = `${url.origin}/lampblack/files/${id}/${name}.png`;
    }
  } catch (err) {
    console.error(err);
    return json(502, { error: "Couldn't store the icons." });
  }

  try {
    const number = await file(env, report, reportBody(report, imageURLs));
    return json(201, { number });
  } catch (err) {
    console.error(err);
    return json(502, { error: "Couldn't reach GitHub." });
  }
}

export default { fetch: handle };
