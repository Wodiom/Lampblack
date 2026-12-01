# wodiom-report-relay

Cloudflare Worker behind `https://report.wodiom.com/`. Wodiom apps post in-app reports here, and the `product` field says which app sent one. The Worker stores the report's images in R2 and files the report in the private repo `Wodiom/reports`: one issue per product and app, titled `Product: App (bundle ID)` and labelled with the product. Later reports on the same app go in as comments, and each adds a label for what's wrong.

It lives in the Lampblack repo for now because Lampblack is its only client. Lampblack's side is `App/Sources/Report/BadIconReport.swift`; change the payload in both places together.

## Adding a product

Add an entry to `PRODUCTS` in `src/report.js`: its display name, its report kinds with their headings and labels, its image names with their column titles, and which image is required. The key is the `product` value the app sends and the label its issues get.

## Layout

- `src/report.js`: products, validation and issue-body rendering, no Worker APIs.
- `src/index.js`: `POST /` takes reports; `GET /files/<uuid>/<name>.png` serves the stored images, which the issues embed. Also the rate limit, kill switch, R2 and GitHub calls.
- `test/relay.test.js`: `npm test` (plain `node --test`).

## Config

- `GITHUB_TOKEN` (secret): fine-grained token, Issues read/write on `Wodiom/reports` only. Set it with `npx wrangler secret put GITHUB_TOKEN`.
- `REPORTS_ENABLED` in `wrangler.toml`: set it to `"false"` and run `npm run deploy` to stop taking reports.
- R2 bucket `wodiom-reports` (binding `REPORT_FILES`).
- Rate limit: 3 reports per minute per IP (`REPORT_LIMITER`).

GitHub search can lag up to a minute behind, so two reports on a new app sent within that minute can open two issues.

## Deploy

```sh
npm install
npm test && npm run deploy
```

## Local run

Put `GITHUB_TOKEN=...` in `.dev.vars` (gitignored) and run `npx wrangler dev --port 8799`. Start a Debug build of Lampblack with `open --env LAMPBLACK_REPORT_URL=http://localhost:8799/ <path to Lampblack.app>`. Delete the test issues afterwards.
