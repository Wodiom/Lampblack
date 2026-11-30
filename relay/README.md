# lampblack-report-relay

Cloudflare Worker behind `https://report.wodiom.com/lampblack`. Lampblack's Report Bad Icon sheet posts here. The Worker stores the report's icons in R2 and files the report in the private repo `Wodiom/lampblack-reports`: one issue per app, titled `Name (bundle ID)`, with later reports on the same app added as comments and labelled by what's wrong.

The app side is `App/Sources/Report/BadIconReport.swift`. Change the payload in both places together.

## Layout

- `src/report.js`: validation and issue-body rendering, no Worker APIs.
- `src/index.js`: the routes, rate limit, kill switch, R2 and GitHub calls. `GET /lampblack/files/<uuid>/<name>.png` serves the stored icons, which the issues embed.
- `test/relay.test.js`: `npm test` (plain `node --test`).

## Config

- `GITHUB_TOKEN` (secret): fine-grained token, Issues read/write on `Wodiom/lampblack-reports` only. Set it with `npx wrangler secret put GITHUB_TOKEN`.
- `REPORTS_ENABLED` in `wrangler.toml`: set it to `"false"` and run `npm run deploy` to stop taking reports.
- R2 bucket `lampblack-reports` (binding `REPORT_FILES`).
- Rate limit: 3 reports per minute per IP (`REPORT_LIMITER`).

GitHub search can lag up to a minute behind, so two reports on a new app sent within that minute can open two issues.

## Deploy

```sh
npm install
npm test && npm run deploy
```

## Local run

Put `GITHUB_TOKEN=...` in `.dev.vars` (gitignored) and run `npx wrangler dev --port 8799`. Start a Debug build of Lampblack with `open --env LAMPBLACK_REPORT_URL=http://localhost:8799/lampblack <path to Lampblack.app>`. Delete the test issues afterwards.
