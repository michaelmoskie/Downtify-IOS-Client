# Design note: custom request headers for gated servers (#122)

Status: proposal only, no code. Requested use case: a server behind Cloudflare Access (or similar) that needs headers such as `CF-Access-Client-Id` / `CF-Access-Client-Secret` before the app's requests reach Downtify.

## Goals
- Let the user attach a small set of static headers to every request made to their server.
- Keep secrets out of logs, diagnostics and backups.

## Non-goals
- Interactive browser logins (Google/SSO). Service-token headers only.
- Headers for third-party hosts (artwork CDNs, etc.).

## Where headers must be applied
Requests are built in several places, each with its own `URLRequest(...)`:
`ConnectionService.swift` (auth status, pairing, sign-in), `LibraryAPIClient.swift`, `LibraryCollectionsAPI.swift`, `PodcastsAPI.swift`, `CatalogAPI.swift`, plus the playback/download paths that fetch audio and artwork.
Proposal: add one `ServerRequestDecorator` (applies the headers for the active server) and call it from a single shared request-building helper, instead of patching each site. Playback uses `AVURLAsset`, so it needs `AVURLAssetHTTPHeaderFieldsKey` in its options, and downloads need the same on their `URLSession` requests.

## Storage
- Per server profile; values in the Keychain next to the session (`KeychainSessionStore`), not UserDefaults.
- Header names may be stored in clear; values are secret.

## UI
- Setup screen: collapsible "Advanced: custom headers" with name/value rows (max ~8).
- Validation: names are RFC 7230 tokens; reject `Authorization`, `Host`, `Content-Length` and anything the app sets itself.
- Setup connection test must send the headers, so Cloudflare-gated servers can be paired at all.

## Security and diagnostics
- Redact values in the Network Debug overlay and "Copy details" output (header names only).
- Send headers only to the configured server origin; drop them on cross-origin redirects.
- Add the same redaction check to the release debug-hook script if it greps logs.

## Open questions
1. One global header set per server, or per-route?
2. Is a pairing-code flow still possible when the gate blocks the first request? (Likely yes once the setup test sends headers.)
3. Localization: new strings need all 9 locales (parity script).

## Suggested slices
1. Decorator + Keychain storage + unit tests (no UI).
2. Wire the decorator into the API clients and AVURLAsset/download paths.
3. Setup UI + redaction + simulator check against a local header-checking stub server.
