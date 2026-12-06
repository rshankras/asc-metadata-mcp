# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Swift MCP (Model Context Protocol) server that lets Claude Code manage the full App Store Connect lifecycle. It exposes 68 tools over stdio transport across 15 categories: metadata (10), creative assets (1), in-app events (5), analytics/performance (4), sales/finance (2), customer reviews (4), custom product pages (5), product page optimization/A/B testing (5), in-app purchases (5), subscriptions (5), pricing/availability (4), release management (3), app configuration (3), beta testing/TestFlight (7), and webhooks (5).

## Build

```bash
swift build -c release   # server binary: .build/release/asc-metadata-mcp
swift test               # unit tests for the ASCMetadataCore target
```

No linting or CI is configured. Tests cover only `ASCMetadataCore` (CSV parsing, locale and keyword validation); tool handlers talk to the live API and have no tests.

## Architecture

**Package layout:** two targets. `ASCMetadataCore` (`Sources/ASCMetadataCore/`) holds pure, dependency-free helpers (`CSVParser`, `LocaleHelper`) and is the only unit-tested code; tools that use them `import ASCMetadataCore`. The `asc-metadata-mcp` executable (`Sources/asc-metadata-mcp/`) holds `main.swift`, `Config/`, `Helpers/`, `Tools/`, and `Log.swift`.

**Entry point:** `Sources/asc-metadata-mcp/main.swift` — loads auth config, creates an `AppStoreConnectClient`, and declares a single `registry` array of `(tool, handle)` pairs that drives both `tools/list` and `tools/call`, so the two cannot drift. Diagnostics go to stderr via `Log` (stdout is the JSON-RPC stream); `ASC_LOG_LEVEL` is `debug` | `info` | `error` (default `info`). Tool arguments are never logged.

**Tool pattern:** Each tool is an `enum` in `Sources/asc-metadata-mcp/Tools/` with:
- A static `tool` property defining MCP metadata (name, description, inputSchema)
- A static async `handle(arguments:client:)` function

All write tools support `dryRun: true` and return old/new values for confirmation.

**Two ASC entity types for metadata:**
- **AppInfoLocalizations** — name, subtitle (via `UpdateNameTool`)
- **AppStoreVersionLocalizations** — keywords, description, promo text, what's new (via other update tools)

`VersionLocalizationHelper` is shared across tools that need to look up the active version's localization.

**Analytics & Performance tools:**
- `GetPerfMetricsTool` — calls `perfPowerMetrics` API for iOS performance/power data with regression insights
- `GetDiagnosticsTool` — fetches diagnostic signatures from builds, auto-resolves latest valid build
- `SetupAnalyticsReportsTool` — creates ONGOING analytics report requests (one-time prerequisite)
- `GetAnalyticsReportTool` — API chain: finds report request → lists reports → lists ALL instances (paged) and picks the newest unless `date` is given → downloads EVERY segment → parses and concatenates CSV. Raw rows page with `offset`/`limit`; `groupBy`/`sum` return summed totals over all rows (never truncated). Instances come back oldest-first from the API, so never take `.first` without sorting.

**In-App Event tools:**
- `ListAppEventsTool` — lists events for an app with nested localizations, optional eventState filter (client-side)
- `CreateAppEventTool` — creates an event with optional initial localization in the same call; supports badge, priority, purpose, territorySchedules
- `UpdateAppEventTool` — fetches current event then patches changed attributes; shows old/new diffs
- `DeleteAppEventTool` — fetches event details for confirmation then deletes
- `UpdateEventLocalizationTool` — creates or updates event localization (auto-detects via locale match); validates locale and character limits

**Sales & Finance tools:**
- `GetSalesReportTool` — downloads sales/trends reports via `client.download()`, parses gzip-compressed TSV. **Note:** SUBSCRIPTION, SUBSCRIPTION_EVENT, and SUBSCRIBER report types are deprecated by Apple mid-2026; use `GetAnalyticsReportTool` with COMMERCE category instead.
- `GetFinanceReportTool` — downloads monthly financial settlement reports via `client.download()`, parses gzip-compressed TSV

**Customer Reviews tools:**
- `ListReviewsTool` — lists reviews with filtering by rating, territory, response status; sorting by rating/date
- `GetReviewTool` — gets a single review with its developer response
- `RespondToReviewTool` — creates a developer response to a review; shows review context
- `DeleteReviewResponseTool` — deletes a developer response

**Creative Assets tool:**
- `GetCreativeAssetsTool` — read-only. apps/{id}/appStoreVersions → version localizations → `appStoreVersionLocalizations/{id}/placements` filtered to `PRODUCT_PAGE_HEADER_ASSET` and `APP_STORE_SEARCH_RESULTS_ASSET` (App Asset Library). Checks the live version and the newest one when they differ; summary status `set` / `partial` / `none` (`set` = both placed and `PARENT_APPROVED` in every locale).

**Custom Product Pages tools:**
- `ListCustomPagesTool` — lists custom product pages with versions and states
- `CreateCustomPageTool` — creates a new custom product page
- `UpdateCustomPageTool` — updates name or visibility
- `DeleteCustomPageTool` — deletes a custom product page
- `CreateCustomPageVersionTool` — creates a new version for localized content updates

**Product Page Optimization tools (A/B Testing):**
- `ListExperimentsTool` — lists experiments with optional state filter
- `CreateExperimentTool` — creates a new experiment with platform and traffic proportion
- `UpdateExperimentTool` — updates name, traffic proportion, or starts/stops experiment
- `DeleteExperimentTool` — deletes an experiment
- `CreateExperimentTreatmentTool` — adds a treatment variant to an experiment

**In-App Purchase tools:**
- `ListIAPTool` — lists IAPs with state/type filters
- `GetIAPTool` — gets detailed IAP info
- `CreateIAPTool` — creates consumable, non-consumable, or non-renewing subscription IAP
- `UpdateIAPTool` — updates name, review note, family sharing
- `DeleteIAPTool` — deletes an IAP

**Subscription tools:**
- `ListSubscriptionGroupsTool` — lists subscription groups with nested subscriptions
- `CreateSubscriptionGroupTool` — creates a new subscription group
- `ListSubscriptionsTool` — lists subscriptions within a group
- `CreateSubscriptionTool` — creates a subscription with period, group level, etc.
- `UpdateSubscriptionTool` — updates subscription metadata

**Pricing & Availability tools:**
- `GetAppPricingTool` — gets current pricing schedule with manual/automatic prices
- `ListPricePointsTool` — lists available price tiers for a territory
- `GetAvailabilityTool` — gets territory availability with status details
- `UpdateAvailabilityTool` — updates territory availability settings

**Release Management tools:**
- `CreatePhasedReleaseTool` — enables phased release for a version
- `UpdatePhasedReleaseTool` — pauses, resumes, or completes a phased release
- `DeletePhasedReleaseTool` — removes phased release (immediate 100% rollout)

**App Configuration tools:**
- `GetAgeRatingTool` — gets age rating declaration via appInfo chain
- `UpdateAgeRatingTool` — updates content descriptors and age rating overrides
- `UpdateAccessibilityTool` — creates or updates accessibility declarations (VoiceOver, captions, etc.)

**Beta Testing / TestFlight tools:**
- `ListBetaGroupsTool` — lists TestFlight groups with optional filters
- `CreateBetaGroupTool` — creates a beta group with public link and feedback settings
- `UpdateBetaGroupTool` — updates group settings
- `DeleteBetaGroupTool` — deletes a beta group
- `AddBetaTesterTool` — adds a tester by email to a group
- `ListBetaFeedbackCrashesTool` — lists crash feedback from testers with device info, comments, and build details; filters by device, OS, platform, build
- `ListBetaFeedbackScreenshotsTool` — lists screenshot feedback from testers with screenshot URLs, device info, and comments; same filters as crashes

**Webhook tools:**
- `ListWebhooksTool` — lists webhooks configured for an app with URL, event subscriptions, and enabled state
- `CreateWebhookTool` — creates a webhook with URL, HMAC secret, and event type subscriptions (12 event types: build uploads, beta feedback, version state changes, etc.)
- `UpdateWebhookTool` — updates webhook URL, name, secret, event subscriptions, or enabled state; shows old/new diff
- `DeleteWebhookTool` — deletes a webhook; fetches details for confirmation
- `PingWebhookTool` — sends a test ping to verify webhook endpoint is reachable

**Helpers:**
- `LocaleHelper` validates locales against 35+ supported App Store locales and provides keyword validation (100 char limit, duplicate/plural/space warnings)
- `CSVParser` parses tab-separated analytics report data downloaded from Apple's pre-signed URLs
- `AppInfoSelector` picks the right `AppInfo` record (one exists per state; the API does not order them)
- `ResponseErrorFormatter` turns asc-swift `ResponseError`s into readable ASC error messages
- `ZonedDateFixingTransport` (`Config/`) wraps `URLSession` and appends `Z` to zone-less fractional ISO-8601 date strings in outgoing bodies. asc-swift's Swift 6 `encodeISO8601Date` omits the time zone and ASC rejects the value (`ENTITY_ERROR.ATTRIBUTE.TYPE` on appEvent territorySchedules). Still needed as of asc-swift 1.8.0; remove once upstream fixes the encoder.

## Key Dependencies

- `MCP` from [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk) (from 0.12.0; currently resolves to 0.12.1) — MCP protocol. Build text results with `.text(text:annotations:_meta:)`; the older `.text("…")` factory is deprecated
- `AppStoreConnect` from [aaronsky/asc-swift](https://github.com/aaronsky/asc-swift) (from 1.7.0; currently resolves to 1.8.0) — App Store Connect API client

## Configuration

Auth config lives at `~/.asc-metadata-mcp/config.json` with `issuerID`, `privateKeyID`, `privateKeyPath` (path to `.p8` key file), and optional `vendorNumber`. See `config.json.example`. The environment variables `ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_PRIVATE_KEY_PATH` (and optional `ASC_VENDOR_NUMBER`) take precedence over the file.

## Character Limits (enforced in tools)

Name: 30, Subtitle: 30, Keywords: 100, Description: 4000, Promo Text: 170, What's New: 4000.

**Event localization limits:** Name: 30, Short Description: 50, Long Description: 120.

## Adding a New Tool

1. Create `Sources/asc-metadata-mcp/Tools/NewTool.swift` as an `enum` with static `tool` and `handle()`
2. Register in `main.swift`: add one `(NewTool.tool, NewTool.handle)` entry to `registry`
