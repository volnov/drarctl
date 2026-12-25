# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A `drarctl` command line client: a command registry, one file per resource
  action, global flags, help at three widths, `text`/`json`/`markdown`
  formatters and shell-style exit codes.
- `drarctl auth login` signs in with the OAuth 2.0 Device Authorization Grant,
  prints the `user_code` and verification link, polls with `interval`/`slow_down`
  and prints `auth me` on success. `auth me` and `auth logout` inspect and end
  the session.
- `requests list|get`, `fulfillment-requests list|get` and
  `fulfillment-reports list|get` read the account's records one page at a time.
- `requests get` and `fulfillment-requests get` show curator contacts from
  `curators_contact_info` or the request/product fallbacks as a `curator`
  section, skipping missing fields and keeping the structured curator data in
  JSON and markdown.
- Request detail views add `description`, `instructions`, variant `options`,
  print-spec STL links, `fulfillment_reports` shipping/tracking details and a
  `quality_check` notice when the check was not passed. The curated
  fulfillment-request record shares these sections across its commands, shows
  `quality_check` as `passed` or `not passed` when the result is present, and
  keeps `quality_check_passed` and `quality_check_comment` in JSON/markdown.
- `fulfillment-requests get|create|update|cancel|archive` show the related
  request's `print_specs` as the same curated section as `requests get` (and
  in JSON/markdown), preferring embedded specs and otherwise reading
  `/api/requests/<id>/print_specs` through the client cache.
- `fulfillment-requests create` creates a fulfillment request from an existing
  request with a reserved quantity and optional print time and printer id
  (scope `manage:requests`), validates values and prints the created curated
  record.
- `fulfillment-reports create` creates a fulfillment report for a fulfillment
  request (scope `manage:requests`), validates its flags before the API call
  and prints the created report.
- `fulfillment-reports update <id>` edits a fulfillment report's TTN, shipping
  method, quantity sent and comment (scope `manage:requests`), validates its
  flags before the API call and prints the updated report.
- `fulfillment-reports upload <id> --file=PATH` uploads one image to a
  fulfillment report and `remove <attachment-id>` deletes one (both scope
  `manage:requests`). Upload validates image type and size before the API call
  and prints the attachment.
- `fulfillment-requests update <id>` edits reserved and printed quantities,
  archive state, print time, printer model, touch and quality check comment
  (scope `manage:requests`) and prints the updated curated record. It needs at
  least one field and validates values before the API call.
- `fulfillment-requests cancel <id>` cancels a fulfillment request, optionally
  archiving it (scope `manage:requests`), and prints the cancelled curated
  record.
- `fulfillment-requests archive <id>` archives a fulfillment request
  (scope `manage:requests`) and prints the updated curated record. Archiving an
  active request cancels it and resets its quantities to the shipped quantity,
  or fulfills it when the shipped quantity covers the positive reserved quantity.
- `fulfillment-requests upload <id> --file=PATH` uploads one quality
  check image, video or audio file and `remove <attachment-id>` deletes
  one (both scope `manage:requests`). Upload validates file type and size before
  the API call and prints the attachment.
- `printers list` reads the printers registered on the account from
  `GET /api/user_printers` one page at a time.
- `printers create` and `printers update <id>` add and edit printers,
  including their status (scope `manage:printers`).
- `discussion-threads`, `discussion-answers` and `discussion-comments` list,
  get, create, update and delete community records and like or dislike them,
  with client methods and fake-server routes for every endpoint.
- `Drar::Client` and `Drar::Session` are usable as a library: stdlib
  `HTTP::Client`, tokens in memory or in a `Drar::SessionFile`,
  refresh-once-on-401.
- A `drarctl>` shell that dispatches each line through the same registry and
  shares one session.
- The session is kept in `$XDG_STATE_HOME/drarctl/session.json` (or
  `~/.local/state/drarctl/session.json`, a `0600` file in a `0700` folder), so
  `auth login` survives a reboot. A session left in the old
  `$TMPDIR/drarctl-<uid>/session.json` is read and moved on the next write.
  `DRAR_SESSION_FILE` moves it, `auth logout` removes it, and
  `DRAR_ACCESS_TOKEN` still beats it.
- The default session is encrypted with a local key in
  `$XDG_CONFIG_HOME/drarctl/session.key`; `DRAR_SESSION_KEY` and
  `DRAR_SESSION_KEY_FILE` supply a key instead.
- `DRAR_PASSPHRASE`, or the passphrase `auth login` asks for on a terminal,
  encrypts the session file with AES-256-GCM under a PBKDF2 key.
- A session file that is a symlink or another user's is refused, a mode widened
  past `0600` is tightened on read, and `auth logout` warns when it cannot
  remove the file.
- API GET responses are cached under the XDG cache directory by their HTTP
  headers (`Cache-Control`, `Expires`, `Age`, `Date`, `ETag`), with conditional
  revalidation and mutation invalidation; `DRAR_CACHE_DIR` and
  `DRAR_CACHE_TTL` tune it. Printer types and filament sizes are built-in
  constants.
- `--verbose` traces cache hits, misses, revalidations and invalidations with
  the cache file path.
- `auth login` refuses to replace an encrypted session file with a plain one
  when no passphrase is available.
- `drarctl info` prints the current session's API URL, client id, access token,
  refresh token, expiry and expiry state without making a request. It works in
  one-shot mode and in the shell (`drarctl> info`).
- `drarctl auth status` reports the host, account, session file, masked token,
  scopes and expiry, verifies the token with `GET /api/oauth/me`, and exits
  non-zero when signed out, rejected, unreadable or unreachable.
- `drarctl auth token` prints the current access token unmasked for scripting,
  refreshing an expired one when the session can, and exits non-zero when the
  session is missing, expired or refused.
- `Drar::Fake::Server`, an in-process stand-in for the API used by the tests.
  It answers `POST /api/fulfillment_requests`, `PUT /api/fulfillment_requests/:id`,
  `POST /api/fulfillment_reports`, `PUT /api/fulfillment_reports/:id` and
  `POST`/`DELETE /api/attachments` (including fulfillment-report images),
  validating fields like the API.
- Public test entrypoints `require "drarctl/fake"` and
  `require "drarctl/cli/test_helper"`, plus `examples/fake_server.cr` and a
  README testing guide.
- `rake fmt`, `rake lint`, `rake test:all` and `rake build`, plus a GitHub
  Actions workflow.
- Cross-platform GitHub Actions builds for Linux (amd64, arm64), macOS (amd64,
  arm64) and Windows (amd64), with Crystal and shard caching, a
  format/lint/test gate before the builds and `--version`/`--help` smoke tests.
- A container image (`Dockerfile`) running as a non-root user, built and smoke
  tested in CI and published to GHCR on release tags.
- Tagged releases attach the platform archives and `SHA256SUMS` to the GitHub
  release.
- Action help shows an `EXAMPLES` section with copy-pasteable invocations for
  the commands that declare them (the list commands, `auth login`,
  `fulfillment-requests create`, `update` and `archive`, and
  `fulfillment-reports create` and `update`); a command without examples omits
  the section.
- List commands print a gh-style `Showing X of Y <resource>` summary before
  the text table, dimmed when color is on. Paginated endpoints use the
  page's total count; local catalog lists use the filtered match count before
  `--limit`.
- `printer-models list` shows `manufacturer` and `filament_size` columns with
  each model's manufacturer and filament size names, like `printers list`.
- `notifications list|get|read` reads the account's notifications (scope
  `notifications`). `list` shows every notification, and `list --unread` reads
  the unread ones from the active endpoint.
- `requests list --region` accepts full Ukrainian region names or the oblast
  name without ` область`, validates them case-insensitively, rejects unknown
  or empty names, and sends their canonical names to the API.
- `requests list` and `fulfillment-requests list` take `--day-start=DATE` and
  `--day-finish=DATE`, validate the dates and their order, and forward
  `day_start`/`day_end` to the API.
- The date-filtered lists share one validator: an inverted
  `--day-start`/`--day-finish` range is a usage error on `fulfillment-reports`
  too.
- `drarctl completion zsh|bash|fish` writes a shell completion script that
  covers every command, action and flag, and names positional arguments.

### Changed

- Breaking: `fulfillment-requests` and `fulfillment-reports` rename
  `attach-image` to `upload` and `remove-image` to `remove`. The arguments,
  `--file` flag, output and behavior are unchanged, and there is no alias for
  the old names. `remove` is the counterpart of `upload`.
- `fulfillment-requests create` takes `--request-id=ID` and `--printer-id=ID`
  instead of `--request=ID` and `--printer=ID`, so flags that name one resource
  by id consistently end in `-id`. Flags that accept a name or id
  (`--manufacturer`, `--model`, `--filament-size`, `--type`) keep no `-id`
  suffix, and commands acting on one record take `<id>` positionally.
- `printers list` takes `--manufacturer=ID|NAME`, and `--type` on `printers`
  and `printer-models` accepts a case-insensitive `FDM`/`SLA` or the type id
  `0`/`1`, like `printers create`. `printers list --type` is sent to
  `GET /api/user_printers` as `printer_type` (`FDM` or `SLA`) and still
  narrows the records locally.
- `notifications list --unread` takes an optional boolean, and `notifications
  read` prints its record under `id` instead of `user_notification_id`.
- `fulfillment-requests get|create|update|cancel|archive` show related
  fulfillment reports from `fulfillment_reports`, or fetch them from
  `/api/fulfillment_reports?fulfillment_request_id=<id>` when the payload omits
  the field. Related reports keep useful scalar fields and tracking entries,
  dropping nested request and product payloads. Text renders each report as a
  nested block, markdown adds a `fulfillment_reports` report table, JSON keeps
  the reports, and no reports omits the section. `fulfillment-reports list`
  takes `--fulfillment-request-id=ID` and filters locally too; creating or
  updating a report invalidates the cached fulfillment-request detail.
- `fulfillment-reports get`, `create` and `update` print nested resources
  (fulfillment request, request, request product, images, quality checks and
  tracking entries) as titled sections in text output instead of raw JSON.
  JSON and markdown still print every field.
- Help shows `--discussable-id=ID|CODE` and `--commentable-id=ID|CODE`, the
  values those flags accept. `discussion-threads update` marks its fields
  optional and asks for at least one.
- `notifications get` prints the inbox fields plus the option titles, never
  the nested notification JSON.
- `discussion-* create` reports every missing required flag at once, like the
  other create commands.
- `printers list` and `printer-models list` name `--type` values as `ID|NAME`,
  matching `printers create`, and a bad create type names the type ids it
  accepts.
- `printer-models list` shows a numeric printer type as `FDM` or `SLA`, like
  `printers list`.
- The `--page` flag is removed from the `requests`, `fulfillment-requests`,
  `fulfillment-reports`, `printers`, `printer-models` and
  `printer-manufacturers` list commands: they always start at the first page,
  and `--limit` still fetches later pages automatically. The discussion list
  commands keep `--page`.
- `printer-models list` reads the global `GET /api/printers/models` endpoint
  and forwards `--limit`, `--since`, `--query`/`--search`, `--sort` and
  `--type` as `type`, the printer type id.
- `printer-models list` takes one `--manufacturer=ID|NAME` filter instead of
  `--manufacturer-id` and its `--manufacture-id` alias. A name is resolved to
  its id through the manufacturers catalog.
- `printer-models list --limit` above 100 needs the default id sort.
- Action help names a command's arguments, such as `<id>`, instead of the
  generic `<argument>`.
- `--client-id` is an `auth login` flag only: other commands refuse it instead
  of accepting and ignoring it, and the program help no longer advertises it.
  `DRAR_CLIENT_ID` and the prompt are unchanged.
- `requests list` takes `--scope` instead of `--request-scope`. The API query
  parameter is still `scope`, and the allowed values are unchanged.
- `--scope` is an `auth login` flag and a `requests list` filter: other
  commands refuse it instead of accepting and ignoring it, and the program help
  no longer advertises it. `DRAR_SCOPE` and the default scope are unchanged.
- `requests list` no longer takes `--owned-request`.
- `auth login` reports the requested scope when the token endpoint answers
  `invalid_scope`.
- `auth login` makes a scheme-less verification URI clickable by treating it as
  HTTPS.
- Validation errors print an action headline and one bullet per field on
  stderr, for example `drarctl: printers create: the server rejected these values`
  followed by `* --x-size=235: Це поле не може бути порожнім.`. A bullet names
  the CLI flag that set the field and the value the run passed; the API field
  name follows in parentheses when the flag is not simply the field name with
  dashes, and `--verbose` shows it for every field. They exit `1`, and
  `--verbose` also traces the raw
  response body. An entry with the `null` or `invalid` code and no message falls
  back to `is missing` or `is not valid`; a body without usable fields falls
  back to a short status message.
- Error messages no longer show the HTTP status: the API's explanation is
  shown alone, or a short generic message when the body has none.
- A long-lived `drarctl>` shell now picks up session file changes made by
  another run.
- OAuth token errors are read from both the flat RFC shape and the nested
  `{"error": {"code": ..., "message": ...}}` envelope, so
  `authorization_pending`, `slow_down`, `access_denied` and expired codes all
  work against the real API.
- `auth login` stops at the device code's lifetime, maps `invalid_grant` to the
  expired-code message, and no longer polls forever.
- Network failures answer a readable message and exit `1`; a malformed
  `--api-url` is a usage error (`2`). `auth logout` never fails over a network.
- A failed refresh keeps the session instead of clearing it, so a network or
  server error cannot throw away a long-lived refresh token.
- A `401` on an access token that has not expired no longer triggers a refresh:
  the refusal is reported and the session is left alone, because that kind of
  `401` is a missing scope or role, not an expiry.
- A refresh token the API refuses is kept instead of being thrown away with the
  session, so a permission error cannot sign you out.
- `Client#refresh!` reports a missing refresh token, and a session file it
  cannot write, as themselves instead of folding both into "the session
  expired".
- `auth logout` forgets the session even when the file cannot be unlocked: it
  removes the file instead of failing.
- `--verbose` prints the session file path plus one request line (method, URL,
  headers, body) and one response line (status, headers, body) per HTTP call,
  with authorization and token fields redacted, and other credential headers
  such as cookies, proxy authorization and API keys replaced too.
- `--insecure` skips TLS certificate verification for a local API with a
  self-signed certificate.
- `fulfillment-requests list` shows `PRODUCT` and `UPDATED_AT` columns.
- `fulfillment-requests get` prints a concise curated summary (request, product,
  product variant name and localized options or SKU/slug, quantities and
  timestamps) instead of every raw field and the nested request JSON.
- `requests get` renders curated text sections for `product` (name, variant,
  pressman images), `location` (locality, region and country), `print_details`
  (arrays joined by commas, filament type IDs mapped to names) and `print_specs`
  (one structured block per spec with `name`, `quantity` and nested
  `print_details`, with HTML stripped and `&nbsp;` replaced by spaces in
  post-processing text) and `progress`, with bold section titles
  and typed value colors. When the detail omits `product_print_specs`, it falls
  back to `/api/requests/<id>/print_specs`, and specs without a quantity show a
  blank `quantity` line. It omits `highlighted`, `request_key`, `plastic_return`,
  `address_id`, `description`, `color` and `address`; JSON and markdown keep the
  readable `print_specs` strings and product name.
- Requests identify themselves as `drarctl/v<version> (<os>/<arch>)`, for
  example `drarctl/v0.1.0 (linux/amd64)`.
- `Page.parse` accepts `results`, `data`, bare arrays, `data.records`/`items`,
  string totals and both envelopes. `Fields` survives non-hash paths, keeps
  arrays of objects, and reads `bigint` values without overflow.
- `Session#store` keeps the previous refresh token when a response omits it.
- `expires_at`, and any other `*_at` field the API sends as epoch seconds, is
  printed in RFC 3339 instead of as a bare number.
- The read action is `get` for all three resources:
  `requests get`, `fulfillment-requests get`, `fulfillment-reports get`.
- `auth login` asks for
  `user read:requests read:printers manage:printers manage:requests` by
  default, because `printers list` needs `read:printers`, the printer
  mutations need `manage:printers` and the fulfillment-request update needs
  `manage:requests`. An older session keeps the scope it was granted; sign in
  again with `--scope` to widen it.
- List output no longer prints a `page X of Y` footer; each list shows only the
  requested page and looks like a flat result.
- `requests list`, `fulfillment-requests list` and `fulfillment-reports list`
  share gh-style list flags: `--limit` for the fetch size (default 30),
  `--page` and
  `--web` (opens the matching web-app
  page, or prints its URL when the output is not a terminal; `DRAR_WEB_URL`
  moves the app). They also take the filters their API supports. Requests take
  `--query`/`--search` (`-S` is short for `--search`), `--type`,
  `--scope`, `--sort`, `--difficulty`, `--category`, `--filament-type`,
  `--printer-type`, `--nozzle-diameter`, `--product-color`, `--region`,
  the boolean product filters and
  `--min-product-size`/`--max-product-size`; fulfillment requests take
  `--query`/`--search` (`-S` is short for `--search`), `--sort`, `--archived`,
  `--state` (the friendly spelling of archived),
  `--request-id`, `--product-code` and `--request-type`; fulfillment reports
  take `--query`/`--search`, `--sort`, `--day-start` and `--day-finish`.
  Invalid values are usage errors before the API is called, and the
  `Drar::Client` list methods accept a trailing `filters` hash. `printers list`
  gains `--web`; its filters stay local and `--sort` is sent to the API.
- Every list command shows the first 30 records by default. The API-backed
  lists (`requests`, `fulfillment-requests`, `fulfillment-reports` and
  `printers`) keep `--page` and `--limit`; a `--limit` larger than the
  endpoint's maximum page size (100 records per page for the fulfillment lists
  and printers, 50 for `requests list`) now fetches subsequent pages
  automatically in the background until the requested count or available
  total is reached, stopping early on partial or empty pages and respecting
  the API's totals, instead of rejecting the flag as a usage error.
- `printers list` reads the paginated `GET /api/user_printers` envelope and
  uses its `total_count`/`total_pages`; empty or missing results list no
  printers. Its local filters read every page before applying `--page` and
  `--limit`; `--sort` is sent to the API.
- List commands no longer accept `--per-page`: `--limit` is the only fetch-size
  flag. API requests still send the `per_page` query parameter.
- `printers list` validates `--status`, `--type` and `--manufacturer`, and
  `printer-models list` validates `--type` and its manufacturer id before the
  API is called or `--web` opens.
- `printers create` takes `--model=ID|NAME` instead of `--printer-model-id`:
  it resolves the catalog model and POSTs the full printer payload (model
  name, type, sizes, manufacturer id, filament size id or `0`, image URL or
  `null`, custom name or `null`), with explicit flags overriding the model.
  Without `--model` the required flags are unchanged, and an unknown or
  ambiguous model name fails before the create call. It reports every missing
  required flag at once, validates positive sizes and ids and rejects empty
  flag values. `--printer-type` accepts `FDM` or `SLA` in any case and sends
  the uppercase value.
- `printers create` takes `--type=ID|NAME` instead of `--printer-type` and
  `--manufacturer=ID|NAME` instead of `--printer-manufacturer-id`: the type
  accepts `FDM`/`SLA` or the ids `0`/`1`, and the manufacturer accepts a
  positive id or a catalog name. `--custom-name` is removed; `--name` is the
  custom name and also fills the API's required name when no `--model` is given.
  `--filament-size=ID|NAME` replaces `--filament-size-id` and resolves a size
  name from the built-in filament sizes.
- `printers update` only changes a printer's status, matching the web app: it
  takes `--status` and no longer edits any other field. The old `--name`,
  `--custom-name`, size, `--printer-type`, `--printer-manufacturer-id`,
  `--printer-model-id`, `--filament-size-id` and `--image-url` flags are
  removed.
- `printers status` is removed: change a printer's status with
  `printers update <id> --status`.
- The `<id>` of `get`, `delete` and `update` commands must be a positive
  integer, checked before the API is called.
- Validation errors with a `null` code name the missing field, for example
  `x_size is missing`.
- `Drar::Fake::Server` validates `POST /api/user_printers` like the API and
  answers `422` with field errors; it fills a printer's details from its
  `printer_model_id` when they are omitted.
- The list methods of `Drar::Client` and `Drar::Page.parse` default to 30
  records per page (was 25), matching the CLI's `--limit` default.
- `text` output gained gh-style ANSI color: styled/underlined headers and
  type-colored values (accent identifiers, dimmed timestamps, yellow booleans
  and plain strings), with blue keys in the single-record `get` view. `--color` forces color on and `--no-color` forces it off; automatic
  mode honors `NO_COLOR`, `CLICOLOR` and `CLICOLOR_FORCE`. Color is on by
  default for an interactive stdout TTY and off when piped/redirected; `json`
  and `markdown` stay plain, and column alignment uses visible text width.
- List tables print a dashed rule under the header, and numeric columns
  (`quantity`, `reserved`, `printed`, `shipped`, `quantity_sent`, counts and
  amounts) are right-aligned in `text` and `markdown`; identifiers such as
  `id`, `request` and `ttn` stay left-aligned.
- `requests list` shows the localized `product` name with the variant on the
  next line, `progress` (`reserved / printed / shipped`), `deadline_date`,
  `region` and `country` next to `id`, `type`, `quantity` and `created_at`.
  Columns keep a fixed order, missing values are blank (`null` in JSON), and
  nested objects are never dumped as raw JSON. The `state` column is left out
  for now.
- Multi-line cells keep text columns aligned, and a newline in a markdown cell
  is written as `<br>`.
- Help groups flags instead of mixing them: an action's own flags are listed
  under `<RESOURCE> <ACTION> OPTIONS` and the shared ones under
  `GLOBAL OPTIONS`, and the program and resource help use `GLOBAL OPTIONS`
  too. Flag order, wording and alignment are unchanged within each group.
- Every list command shares `--query`/`--search` (`-S`) and `--sort`.
  Requests, fulfillment requests and fulfillment reports pass both to the API.
  Printers pass `--sort` to the API and filter `--query` locally; printer
  models and printer manufacturers filter and sort their records locally.
- `printers list --sort` is sent to `GET /api/user_printers` in Marten format
  (`field` or `-field`), mapped from `id`, `name`, `model`, `manufacturer`,
  `type` and `status`. `size` is no longer accepted.
- Every list `--sort` takes Marten syntax only: `field` or `-field`, comma
  separated for several keys. `field asc`/`field desc` are refused with a usage
  error, and the value is forwarded unchanged (after the printer mapping).
- The `printers` resource help now says it adds, edits, changes the status of
  and deletes printers instead of only listing them, and the printer commands
  document their actions with examples.
- `auth login` examples pass `--client-id`, matching the flag the command needs
  when no terminal can prompt.
- The README no longer calls the CLI read-only, documents `--scope` next to
  `--client-id` as an `auth login` flag, and states the shared `--limit`
  default and positive-number validation for local catalog lists too.
- The README walks through adding a printer, starting work and delivering a
  fulfillment with real command output.
- `auth status` reports an expired session separately from a missing one, and
  refreshes an expired access token when a refresh token is stored.

### Fixed

- A bad `--format` is a usage error before any command reads or changes data,
  not only for lists.
- Responses that vary only on `Origin` are cached, so
  `/api/requests/<id>/print_specs` stays reusable.
- `fulfillment-requests update` refuses a quality check comment longer than
  2000 characters before the API call.
- `fulfillment-requests cancel`/`archive` and `fulfillment-reports
  create`/`update` explain a `404` with the `manage:requests` scope and how to
  sign in again.
- Positional ids, `fulfillment-requests list --request-id` and
  `discussion-answers list --discussion-thread-id` accept the API's 64-bit ids.
- `requests get` reads the product name with the same Ukrainian-first fallback
  as `requests list`, and `fulfillment-requests list` falls back past a missing
  `name_uk`.
- `fulfillment-requests list --sort` orders every field. The sort is forwarded
  under the API column name (`request_id`, `reserved_quantity`,
  `fullfilled_quantity`, `total_shipped`, ...) and applied locally after every
  page is read, so `--sort=id` and `--sort=-id` no longer return the same order.
- `fulfillment-requests create` explains a `404` from the API: the request may
  be missing or unavailable to the account, or the session may lack
  `manage:requests`; it names the scope and how to sign in again.
- `fulfillment-requests create` accepts request ids beyond `Int32`, up to the
  API's `Int64` range.
- `--color` styles identifier and cross-resource reference fields (`request`,
  `fulfillment_request`, `printer`, `manufacturer`, `model`, `product`, `ttn`,
  `sku`, `slug`, `branch`, `branches`, `*_id`, `*_ids`) like `id` in lists and
  details; plain output is unchanged.
- `fulfillment-requests update` explains a `404` from the API: the request may
  be missing or another account's, or the session may lack `manage:requests`;
  it names the scope and how to sign in again.
- The fake server applies only `archived` when updating a cancelled fulfillment
  request, matching the API.
- `printer-models list` reads the filament size from the API's `size` field, so
  the `FILAMENT_SIZE` column is not blank for real responses.
- The session no longer needs a daily sign-in: the 90-day refresh token is kept
  in a persistent XDG file instead of `/tmp`, and a transient refresh failure no
  longer deletes it.

[Unreleased]: https://github.com/volnov/drarctl
