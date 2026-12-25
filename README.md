# Druk Army Terminal Client

`drarctl` is a command-line client for the "Druk Army" API.
It signs in with the OAuth 2.0 Device Authorization Grant.

## Build

```shell
git clone git@github.com:volnov/drarctl.git
cd drarctl
shards install
crystal build src/cli.cr -o bin/drarctl
bin/drarctl --help
```

### Supported platforms

GitHub Actions builds native binaries for:

| OS      | Architectures | Archive                                 |
| ------- | ------------- | --------------------------------------- |
| Linux   | amd64, arm64  | `drarctl_<version>_linux_<arch>.tar.gz`  |
| macOS   | amd64, arm64  | `drarctl_<version>_darwin_<arch>.tar.gz` |
| Windows | amd64         | `drarctl_<version>_windows_amd64.zip`    |

Tagged releases (`v*`) attach the archives and `SHA256SUMS` to the GitHub release.

### Container

The CLI image is published to the GitHub Container Registry on release tags:

```shell
docker run --rm ghcr.io/volnov/drarctl --help
docker run --rm -e DRAR_ACCESS_TOKEN ghcr.io/volnov/drarctl requests list
```

The image is `linux/amd64`, runs as a non-root user and includes CA
certificates. `podman` works the same way.

## Register the OAuth client

An administrator registers the client once with `POST /api/admin/oauth/clients`
(for example `name: "drarctl"`, scopes `user read:requests read:printers manage:printers manage:requests`). The
CLI only needs its public `client_id`; there is no client secret.

## Sign in

```shell
drarctl auth login --client-id=<uuid>
```

`drarctl` posts `POST /api/oauth/device/code`, prints the `user_code` and the
verification link on stderr, and polls `POST /api/oauth/token` until the user
approves the code in the DrukArmy cabinet. On success it saves the tokens to the
session file and prints the `auth me` record.

`auth login` takes `--client-id=UUID` (or `DRAR_CLIENT_ID`) for the public
OAuth client id, and `--scope=SCOPES` (or `DRAR_SCOPE`) to choose the scopes it
asks for; the default is
`user read:requests read:printers manage:printers manage:requests`. No other command takes
`--client-id`; the `requests list` `--scope` selects a request scope, not OAuth
scopes.

The sign-in survives the process: the next run reads it back. An open
`drarctl>` shell also picks up changes from another terminal. With no command
on a terminal, `drarctl` opens the `drarctl>` shell (with no tty it prints the
program help instead):

```shell
drarctl
# opens the drarctl> shell
drarctl> auth login --client-id=<uuid>
drarctl> info
drarctl> requests list
drarctl> exit
```

`drarctl <command>` runs that command once and exits. `exit`, `quit` or _Ctrl-D_ close the shell.

`DRAR_ACCESS_TOKEN` may seed the session for scripted runs. It beats the stored
session, is never written to the file, and cannot be refreshed.

## The session file

Tokens are kept in `$XDG_STATE_HOME/drarctl/session.json`, or
`~/.local/state/drarctl/session.json` when `XDG_STATE_HOME` is unset: a `0600`
file in a `0700` folder that drarctl creates. `DRAR_SESSION_FILE` moves the file
elsewhere; its parent must be a directory you own and is left with the mode it
already had. A session left in the old `$TMPDIR/drarctl-<uid>/session.json` is
read until the next write moves it. `auth logout` removes both files, and warns
when it cannot.

The default file is encrypted with a local key kept in
`$XDG_CONFIG_HOME/drarctl/session.key`, or `~/.config/drarctl/session.key`:
drarctl creates it `0600` on the first write. `DRAR_SESSION_KEY` (a base64 32-byte
key) or `DRAR_SESSION_KEY_FILE` supplies the key instead. An explicit
`DRAR_SESSION_FILE` stays plain JSON unless a key or passphrase is configured.
If the key cannot be created, the session is written unencrypted with a warning
instead of failing.

`DRAR_PASSPHRASE`, or a passphrase given to `auth login` when no key is
configured, encrypts with AES-256-GCM under a PBKDF2 key instead. Every run that
needs a token then asks for the passphrase, or uses `DRAR_PASSPHRASE`.
Signing in again never downgrades an encrypted file to plain JSON without a
passphrase or key. A file that cannot be unlocked, or that holds something other
than a session, says so; it never silently signs you out.

A file that is a symlink, belongs to another user, or is readable by others is
not trusted: the first two are refused, and a widened mode is tightened back to
`0600` on the next read. The key file is treated the same way.

The key protects a copied session file. It does not protect against someone who
can already read your account's files.

## Commands

```shell
drarctl auth login [--client-id=<uuid>] [--scope="user read:requests read:printers manage:printers manage:requests"]
drarctl auth me
drarctl auth status
drarctl auth token
drarctl auth logout

drarctl info

drarctl printers list [--limit=N] [--status=STATUS] [--type=ID|NAME]
    [--manufacturer=ID|NAME] [--query=TEXT] [-S TEXT] [--search=TEXT]
    [--sort=SORT] [--web]
drarctl printers create [--model=ID|NAME]
    [--name=NAME --x-size=N --y-size=N --z-size=N --type=ID|NAME
    --manufacturer=ID|NAME]
    [--filament-size=ID|NAME] [--image-url=URL]
drarctl printers update <id> --status=STATUS
drarctl printers delete <id>
drarctl printer-manufacturers list [--limit=N] [--query=TEXT] [-S TEXT]
    [--search=TEXT] [--sort=SORT] [--web]
drarctl printer-models list [--limit=N] [--since=ID]
    [--manufacturer=ID|NAME] [--type=ID|NAME] [--query=TEXT] [-S TEXT]
    [--search=TEXT] [--sort=SORT] [--web]

drarctl requests list [--limit=N]
    [--query=TEXT] [-S TEXT] [--search=TEXT] [--type=TYPE]
    [--scope=SCOPE] [--sort=SORT] [--day-start=DATE] [--day-finish=DATE]
    [--difficulty=LIST] [--category=LIST] [--filament-type=LIST]
    [--printer-type=LIST] [--nozzle-diameter=LIST] [--product-color=LIST]
    [--region=LIST] [--special[=BOOL]] [--special-for-user[=BOOL]]
    [--quality-control[=BOOL]] [--quality-check-passed[=BOOL]]
    [--post-processing-enabled[=BOOL]]
    [--min-product-size=MM] [--max-product-size=MM] [--web]
drarctl requests get <id>

drarctl fulfillment-requests list [--limit=N]
    [--query=TEXT] [-S TEXT] [--search=TEXT] [--sort=SORT]
    [--day-start=DATE] [--day-finish=DATE]
    [--archived[=BOOL]] [--state=STATE] [--request-id=ID]
    [--product-code=CODE] [--request-type=TYPE] [--web]
drarctl fulfillment-requests get <id>
drarctl fulfillment-requests create --request-id=ID --reserved=N
    [--time-to-print=N] [--printer-id=ID]
drarctl fulfillment-requests update <id> [--reserved=N] [--printed=N]
    [--archived[=BOOL]] [--time-to-print=N] [--printer-model-id=ID]
    [--touch[=BOOL]] [--quality-check-comment=TEXT]
drarctl fulfillment-requests cancel <id> [--archived[=BOOL]]
drarctl fulfillment-requests archive <id>
drarctl fulfillment-requests upload <id> --file=PATH
drarctl fulfillment-requests remove <attachment-id>

drarctl fulfillment-reports list [--limit=N]
    [--query=TEXT] [-S TEXT] [--search=TEXT] [--sort=SORT]
    [--fulfillment-request-id=ID] [--day-start=DATE] [--day-finish=DATE]
    [--web]
drarctl fulfillment-reports get <id>
drarctl fulfillment-reports create --fulfillment-request-id=ID --quantity=N
    [--comment=TEXT]
drarctl fulfillment-reports update <id> [--ttn=TEXT]
    [--shipping-method=METHOD] [--quantity=N] [--comment=TEXT]
drarctl fulfillment-reports upload <id> --file=PATH
drarctl fulfillment-reports remove <attachment-id>

drarctl discussion-threads list --discussable-type=TYPE --discussable-id=ID
    [--page=N] [--limit=N] [--sort=SORT] [--web]
drarctl discussion-threads get <id>
drarctl discussion-threads create --discussable-type=TYPE --discussable-id=ID
    --title=TITLE --content=CONTENT
drarctl discussion-threads update <id> [--title=TITLE] [--content=CONTENT]
drarctl discussion-threads delete <id>
drarctl discussion-threads like <id>
drarctl discussion-threads dislike <id>

drarctl discussion-answers list --discussion-thread-id=ID
    [--page=N] [--limit=N] [--sort=SORT] [--web]
drarctl discussion-answers get <id>
drarctl discussion-answers create --discussion-thread-id=ID --content=CONTENT
drarctl discussion-answers update <id> --content=CONTENT
drarctl discussion-answers delete <id>
drarctl discussion-answers like <id>
drarctl discussion-answers dislike <id>

drarctl discussion-comments list --commentable-type=TYPE --commentable-id=ID
    [--page=N] [--limit=N] [--sort=SORT] [--web]
drarctl discussion-comments get <id>
drarctl discussion-comments create --commentable-type=TYPE --commentable-id=ID
    --content=CONTENT [--parent-comment-id=ID] [--rating=N] [--pros=TEXT]
    [--cons=TEXT] [--public[=BOOL]]
drarctl discussion-comments update <id> --content=CONTENT
drarctl discussion-comments delete <id>
drarctl discussion-comments like <id>
drarctl discussion-comments dislike <id>

drarctl notifications list [--limit=N] [--unread[=BOOL]] [--web]
drarctl notifications get <id>
drarctl notifications read <id>
```

Commands that act on one record take its id as a positional `<id>`: `get`,
`update`, `delete`, `cancel`, `archive`, `like`, `dislike` and `read`. Flags
that name a resource by id end in `-id` and accept only an id: `--client-id`,
`--request-id`, `--printer-id`, `--printer-model-id`,
`--fulfillment-request-id`, `--discussion-thread-id` and
`--parent-comment-id`. `--discussable-id` and `--commentable-id` keep the
suffix and accept an id or a product code (`ID|CODE`), because a product code
is an identifier rather than a name lookup. Flags that resolve a catalog entry
by id or name omit `-id`: `--manufacturer=ID|NAME`, `--model=ID|NAME` and
`--filament-size=ID|NAME`; `--type` takes `FDM`/`SLA` or the type id `0`/`1`.
`printer-models list --since=ID` keeps no `-id` suffix because it is an API
cursor boundary, not a reference to one resource. Plural list filters such as
`--category`, `--filament-type` and `--printer-type` take comma-separated
values and keep the API's filter names.

Every list command shows at most the first 30 records by default. The
API-backed lists (`requests`, `fulfillment-requests`, `fulfillment-reports`,
`printers` and `printer-models`) read from the first page: `--limit` sets how
many records to fetch and show (default 30). `printer-models` uses the
endpoint's `since` cursor: `--since=ID` starts after that model id. The local
catalog list (`printer-manufacturers`) takes `--limit` too, trimming the
records it shows after filtering (default 30). The discussion list commands
also take `--page` to pick a starting page.
A request asks for at most 100 records
per page (50 for `requests list`, the API's cap), and a `--limit` larger than
that page size is fetched automatically across subsequent pages in the
background until the requested number of records or the endpoint's available
total is reached. A `--limit` above 100 needs the default ascending id sort.
Pagination stops early on a partial or empty page and respects the API's
reported total pages and count. The other flags are the
filters the API supports, passed through under the API's names:
a boolean flag is true when passed alone and takes `=true`/`=false` otherwise,
and list filters are comma separated. `-S` is the short form of `--search`,
which is itself an alias for `--query`. Where a list supports them, `--query`
searches and `--sort` orders: `notifications list` takes neither, and the
discussion lists take only `--sort`. `requests`, `fulfillment-reports` and
`printer-models` pass both to the API. `fulfillment-requests` forwards them too,
but also sorts its records locally: with `--sort` it reads every page before
applying `--limit`, so every listed column orders (`id`, `state`, `request`,
`product`, `reserved`, `printed`, `shipped`, `created_at`, `updated_at`), and the
API column names (`request_id`, `reserved_quantity`, `fullfilled_quantity`,
`total_shipped`) work as aliases. `printers` passes `--sort` to the API and
filters `--query` locally. `printer-manufacturers` filters and sorts its
records locally. `printer-models` reads the global catalog and forwards
`--query` as `q`, plus `--sort`, `--limit`, `--since` and `--type` as `type`,
the printer type id (`FDM` is 0, `SLA` is 1); its `q` matches model and
manufacturer names, and `--manufacturer` sends a numeric id (a name is resolved
through the manufacturers catalog). `--sort`
takes a Marten sort: a column name, or `-` before it for descending, with
several keys comma separated (for example `name` or `-created_at,name`).
`printers list` sorts on the
API with the keys `id`, `name`, `model`, `manufacturer`, `type` and `status`;
its filters read every page before applying `--limit`. It forwards `--type` as
`printer_type` (`FDM` or `SLA`) and still narrows the records locally.
Values the API constrains are checked first: `requests list --type` and `--request-type` take `print` or `soldering`,
`--scope` takes `engineering`, `international`, `dummy`, `medical`,
`veteran` or `special`, `--state` takes `archived`, `active` or `all` (the
friendly spelling of the fulfillment-requests `archived` filter),
`--limit` (on every list, local or API-backed), the id and size filters and
the `<id>` of `get`, `delete` and `update` need a positive number (the ids up to
the API's 64-bit range), and
`--day-start`/`--day-finish` on `requests`, `fulfillment-requests` and
`fulfillment-reports` need a `YYYY-MM-DD` date, with `--day-start` not after
`--day-finish`. The dates are inclusive and sent to the API as `day_start` and
`day_end`; `fulfillment-reports` also sends the endpoint's `day_finish` name.
`fulfillment-reports list --fulfillment-request-id=ID` narrows reports to one
fulfillment request, forwarding `fulfillment_request_id` and filtering the
returned records too.
The local catalog lists
validate too: `printers list` takes `--status` (`working`, `updating`, `broken`
or `maintenance`), `--type` (`FDM` or `SLA`, case-insensitively, or the type id
`0` or `1`) and a `--manufacturer` that is a positive id or a name, and
`printer-models list` takes the same `--type` values, a `--manufacturer`
that is a positive id or a manufacturer name, and a non-negative `--since`.
A name or id that matches no manufacturer shows an empty list. A bad value stops
with a usage error (exit `2`) before the API is called or `--web` opens. A
create reports every missing required flag at once.

`printers create` takes `--model=ID|NAME`, a printer model id or name. It reads
the model from the printer-model catalog and sends the full printer payload:
the model's name, type, sizes, manufacturer id, filament size id (`0` when the
model has none) and image URL (`null` when missing), plus `--name` as the
custom name (`null` unless given). `--x-size`, `--y-size`, `--z-size`,
`--type` (`FDM` or `SLA`, case-insensitive, or the type id `0` or `1`),
`--manufacturer` (a manufacturer id or case-insensitive name; a number is an
id), `--filament-size` (an id or case-insensitive built-in size name; a
number is an id) and `--image-url` override the model. Without
`--model`, `--name`, `--x-size`, `--y-size`, `--z-size`, `--type` and
`--manufacturer` are all required, and `--name` also fills the API's required
name. It reports every missing required
flag at once. An
unknown or ambiguous model name stops with a usage error. Sizes and ids must
be positive integers and no flag takes an empty value. A bad value stops with
a usage error (exit `2`) before the create request is sent. The API's `422` validation
errors are printed on stderr with an action headline and one bullet per field.
Each bullet names the flag that set the field and, when it was passed, its value;
the API field name follows in parentheses when the flag is not simply the field
name with dashes, and `--verbose` shows it for every field, for example:

```text
drarctl: printers create: the server rejected these values
* --manufacturer=9 (printer_manufacturer_id): Це поле не може бути порожнім.
* --x-size=235: Це поле не може бути порожнім.
```

They exit `1`; `--verbose` also traces the raw response body.
`printers update` only changes a printer's status: `--status` takes `working`,
`updating`, `broken` or `maintenance`. The printer's model, manufacturer and
other fields are not editable, matching the web app.

The discussion commands read and write the community threads, answers and
comments. `discussion-threads` works on a `--discussable-type` (`Product`,
`Printer` or `Feedback`) and its id or product code; `discussion-answers` needs
the thread id; `discussion-comments` takes a `--commentable-type`
(`DiscussionThread`, `DiscussionAnswer`, `Product` or `Printer`) and its id or
product code. `like` and `dislike` vote on one record. A comment may carry a
`--rating` (1 - 5), `--pros`, `--cons`, a `--parent-comment-id` and a
`--public[=BOOL]` flag.

`--web` opens the matching page in
the DrukArmy web app on a terminal, and prints the URL otherwise;
`DRAR_WEB_URL` moves the web app from `https://app.drukarmy.org.ua`.

`auth status` reports the host, sign-in state, account, session file path,
masked token, token scopes and expiry, and verifies the stored token with
`GET /api/oauth/me`. It refreshes an expired access token when a refresh token
is stored. It exits `4` when signed out, expired or when the API rejects the
token, and `1` when the session file is unreadable or the API cannot be reached
or answers unusably. `--format=json` prints the same fields as one object.

`auth token` prints only the current access token, unmasked, for scripts. It
refreshes an expired one when the session can, and exits `4` when the session
is missing, expired or refused, or `1` when the session file cannot be read or
unlocked. `--format` is ignored: stdout is always the bare token.

`info` prints the current session without making a request: the API URL,
client id, access token, refresh token, expiry and whether the access token is
expired. Tokens are shown in full, so run it only in a trusted terminal. It
reads the session file, so an encrypted one asks for its passphrase.

Lists start with a gh-style summary such as `Showing 2 of 2 requests`: the
number of records shown and the endpoint's total count, or when a list filters
locally (`printers` or `printer-manufacturers`) the number of matching records
after filters and before `--limit`.
In `text` output the summary is dimmed when color is on; `json` and
`markdown` output stay free of it. Lists print the useful columns.
`requests list` shows a request's `id`,
`type`, `quantity`, `product` (the localized name, with the variant on the
next line), `progress` (`reserved / printed / shipped`), `deadline_date`,
`region` and `country`, and `created_at`, in that fixed order.
`printer-models list` shows a model's `id`, `name`, `manufacturer`, `type`,
`size` and `filament_size`. A field
the API leaves out is a blank cell (or `null` in JSON), and nested objects
are never dumped as JSON. `get` renders one record as a key/value table.

`requests list --region` takes the web app's Ukrainian region names, either
full (`Дніпропетровська область`) or the oblast name without the ` область`
suffix (`Дніпропетровська`), comma separated. Names are matched
case-insensitively, trimmed and sent in their canonical full spelling; an
unknown or empty name is a usage error.

`requests get` groups selected text output into `product` (name, variant,
variant options and pressman images), `description` (the request
`description_uk`, else `description_en`, stripped of HTML and common entities
in text; legacy `description` is ignored), `instructions` (the product
pressman instruction files and audio links), `curator` (the contact entries
from `curators_contact_info` when present, else a `curator` object or
`curator_id`, the request `user`, the request `contact`, or the product
pressman contacts: name or nickname, telegram, WhatsApp, Signal and the other
fields in the payload, with missing or null fields left out, nested objects
flattened with dotted keys, HTML stripped and common entities decoded in
text), `location` (locality, region and country),
`print_details` (arrays joined by commas, filament type IDs mapped to names,
HTML stripped and `&nbsp;` replaced by spaces in post-processing text),
`print_specs` (one structured block per spec with `name`, `quantity`, STL
filename/url and nested `print_details`) and `progress` (printed, reserved and
shipped) sections, plus a `quality_check` notice when `quality_check_passed`
is false (with its `comment` line when a comment is present) and a
`fulfillment_reports` section when the payload includes
shipping reports and tracking entries. The `curator` section only shows fields
the API returns to the current token and is omitted when the request has no
usable curator data. JSON and markdown keep the structured fields, including
`stl_files` when print specs carry STL files. When the request detail has no
`product_print_specs`, `requests get` reads
`/api/requests/<id>/print_specs`; a spec without a quantity shows a blank
`quantity` line. Empty sections are omitted, along with raw helper fields such
as `highlighted`, `request_key`, `plastic_return`, `address_id`,
`description`, `color` and `address`.
`fulfillment-requests get` prints a concise summary of the fulfillment request,
product, product variant (localized options, variant name, or SKU/slug),
quantities and timestamps, without dumping the nested request JSON. It adds
the same `description`, `instructions`, `print_specs`, `curator`,
`fulfillment_reports` and `quality_check` sections from the nested request,
plus a `stl_files` section when the print specs carry STL files. The
`quality_check` section prints `passed` or `not passed` when
`quality_check_passed` is true or false (from the top-level field or the nested
request) and adds the `quality_check_comment` when present; a missing or null
result is omitted. `print_specs` uses the same per-spec blocks as
`requests get`; embedded `product_print_specs` or `print_specs` on the nested
request win, otherwise a print request reads
`/api/requests/<id>/print_specs` through the HTTP cache, and an unavailable
lookup omits the section. JSON and markdown keep the
structured fields. Every fulfillment-request command that prints the curated
record (`get`, `create`, `update`, `cancel`, `archive`) includes these sections.
Related reports come from the payload's `fulfillment_reports`, or are fetched
from `/api/fulfillment_reports?fulfillment_request_id=<id>` when the field is
left out; an embedded empty or null list is authoritative. Related reports keep
their useful scalar fields and tracking entries, dropping nested request and
product payloads. Text prints each report as a nested block with its tracking
entries, markdown adds a `fulfillment_reports` report table after the detail
table, and JSON keeps the reports array; no related reports omits the section.
`fulfillment-requests create` takes an existing request with `--request-id=ID`
and a `--reserved=N` from 1 to 100000, plus optional `--time-to-print=N` and
`--printer-id=ID`. It refuses missing or invalid values before the API call; an
unknown request is an API error. It needs the `manage:requests` scope; a `404`
says when the request may be missing or unavailable, or the session may lack
that scope, and how to sign in again. It prints the created request in the same
curated format as `fulfillment-requests get`.
`fulfillment-requests update <id>` changes one fulfillment request with any of
`--reserved=N`, `--printed=N`, `--archived[=BOOL]`, `--time-to-print=N`,
`--printer-model-id=ID`, `--touch[=BOOL]` and
`--quality-check-comment=TEXT`. It sends only the flags given, requires at
least one field, refuses empty flag values, and validates non-negative
quantities and durations, positive printer model ids and boolean flags before
the API call. It refuses a quality check comment longer than 2000 characters
before the API call. Any `--touch` value refreshes `updated_at`, as the API
does. The updated request is printed in the same curated format as
`fulfillment-requests get`. It needs the
`manage:requests` scope; a `404` says when the request may be missing or the
session may lack that scope, and how to sign in again.
`fulfillment-requests cancel <id>` cancels one of the account's fulfillment
requests, optionally archiving it with `--archived[=BOOL]`. It needs the
`manage:requests` scope and prints the cancelled request in the same curated
format as `fulfillment-requests get`; a `404` explains the missing record, a
state that cannot be cancelled, or the missing scope.
`fulfillment-requests archive <id>` archives one fulfillment request with a
`PUT` of `{"archived":true}`, prints the updated curated record and needs the
`manage:requests` scope; a `404` is explained like `cancel`. Archiving an active
request cancels it, resets its reserved, printed and shipped quantities to the
shipped quantity, and turns it
`fulfilled` instead when the shipped quantity covers a positive reserved
quantity. Terminal states keep their state. `update --archived=false` only
clears the flag; it does not restore a cancelled request.
`fulfillment-requests upload <id> --file=PATH` uploads one quality check
image, video or audio file as a multipart attachment and prints the created
attachment record. Run it once per file. It accepts the API's image, video and
WEBM audio formats and refuses unreadable, empty, unsupported or 100 MB-or-larger
files before the API call. `fulfillment-requests remove <attachment-id>`
deletes one quality check attachment and prints its id. Both commands need the
`manage:requests` scope.
`fulfillment-reports list` takes `--fulfillment-request-id=ID` to show reports
of one fulfillment request.
`fulfillment-reports get` prints the scalar fields as a table, with nested
resources as sections in text; JSON and markdown keep every field.
`fulfillment-reports create` adds a fulfillment report to a fulfillment request.
It takes `--fulfillment-request-id=ID` and `--quantity=N` (1 to 100000), plus
optional `--comment=TEXT` (max 2000 characters). It validates the flags before
the API call, needs the `manage:requests` scope and prints the created report
in the same format as `fulfillment-reports get`; a `404` explains the missing
request or scope.
`fulfillment-reports update <id>` edits one fulfillment report with any of
`--ttn=TEXT`, `--shipping-method=METHOD`, `--quantity=N` (1 to 100000) and
`--comment=TEXT` (max 2000 characters). It sends only the flags given with a
`PUT` to `/api/fulfillment_reports/:id`, requires at least one field and
validates TTN characters, shipping method names, quantities and comments before
the API call. It needs the `manage:requests` scope and prints the updated report
returned by the API; a `404` explains the missing report or scope. The shipping
method and TTN can also be added through the fulfillment report's tracking
entries.
`fulfillment-reports upload <id> --file=PATH` uploads one image as a
multipart attachment and prints the created attachment record. Run it once per
file. It accepts the API's image formats (PNG, GIF, HEIC, HEIF, JPG, TIFF, BMP,
WEBP, ICO, SVG, AVIF). To bound local uploads, the CLI refuses unreadable,
empty, unsupported or 100 MB-or-larger files before the API call.
`fulfillment-reports remove <attachment-id>` deletes one report image and
prints its id. Both commands need the `manage:requests` scope.
`notifications list` shows the account's notifications, and `--unread` (or
`--unread=true`) asks the active endpoint for the unread ones while
`--unread=false` reads the inbox; `get` and `read` work on one received
notification. `get` prints the same inbox fields as `list` plus the poll
options as their titles, never the nested notification JSON. They need the
`notifications` scope, which `auth login --scope` can add when the OAuth client
allows it.
Apart from signing in and out, the fulfillment-request create, update, cancel,
archive and image mutations, the fulfillment-report create, update and image
mutations, the printer mutations (`printers create`, `update` and `delete`), the
discussion mutations, the notification `read` update, and the session file a
refresh writes back, the tool only reads.

An access token is refreshed with `grant_type=refresh_token` when it has
expired, or when a `401` arrives for a token whose expiry was never learned; a
successful refresh is written back to the session file. A `401` for a token that
is still valid is reported as a refusal instead of spending the refresh token —
that kind of `401` means a missing scope or role, not an expiry. A failed
refresh keeps the session: the long-lived refresh token is not deleted by a
network or server error, and `auth logout` can still revoke it. Only a
successful rotation or `auth logout` replaces the tokens.

## Example flows

These walk through the main workflows: register a printer, take work, then
deliver it. Output is trimmed where a record is long.

### Add a printer

Start from the model catalog: a model already knows the build volume, type,
manufacturer, filament size and image.

```shell
drarctl printer-models list --query=MK4
```

```text
Showing 1 of 1 printer-models
ID  NAME  MANUFACTURER  TYPE  SIZE         FILAMENT_SIZE
--  ----  ------------  ----  -----------  -------------
10  MK4   Prusa         FDM   250x210x220  1.75
```

The account's printers can be listed first, and a filter narrows it:

```shell
drarctl printers list --status=working
```

```text
Showing 1 of 1 printers
ID  NAME      MODEL  MANUFACTURER  TYPE  SIZE         STATUS
--  --------  -----  ------------  ----  -----------  -------
7   Workshop  MK4    Prusa         FDM   250x210x220  working
```

Add the printer from the model; `--name` sets its custom name. Without
`--model`, pass `--name`, `--x-size`, `--y-size`, `--z-size`, `--type` and
`--manufacturer` yourself. `--filament-size` and `--image-url` override the
model's values.

```shell
drarctl printers create --model=MK4 --name="Workshop MK4"
```

```text
id  10
```

Put it into maintenance:

```shell
drarctl printers update 10 --status=maintenance
```

```text
id  10
```

`--status` takes `working`, `updating`, `broken` or `maintenance`. A printer's
model and other fields are not editable, matching the web app; `printers
delete <id>` removes one.

### Start work

Find a request in the queue and read it before taking it:

```shell
drarctl requests list
```

```text
Showing 2 of 2 requests
ID  TYPE   QUANTITY  PRODUCT     PROGRESS  DEADLINE_DATE  REGION  COUNTRY  CREATED_AT
--  -----  --------  ----------  --------  -------------  ------  -------  --------------------
1   print        10  Tourniquet                                            2026-11-30T10:00:00Z
2   print         5  Patch                                                 2026-11-30T11:00:00Z
```

```shell
drarctl requests get 1
```

```text
id          1
type        print
state       confirmed
quantity    10
created_at  2026-11-30T10:00:00Z
product
  name  Tourniquet
print_specs
  - name: Tourniquet
    quantity: 4
    print_details:
  - name: Patch
    quantity: 6
    print_details:
```

Taking the job means creating a fulfillment request from the request, with the
quantity you reserve. `--time-to-print` (minutes per test object) and
`--printer-id` are optional:

```shell
drarctl fulfillment-requests create --request-id=1 --reserved=5 --time-to-print=90 --printer-id=7
```

```text
id          11
state       application
request     1
product     Tourniquet
reserved    5
printed     0
shipped     0
created_at  2026-12-23T11:27:34Z
updated_at  2026-12-23T11:27:34Z
```

As printing progresses, report the printed quantity and attach the quality
check images to the fulfillment request:

```shell
drarctl fulfillment-requests update 11 --reserved=5 --printed=2
```

```text
id          11
state       application
request     1
product     Tourniquet
reserved    5
printed     2
shipped     0
created_at  2026-12-23T11:27:34Z
updated_at  2026-12-23T11:27:34Z
```

```shell
drarctl fulfillment-requests upload 11 --file=photo.jpg
```

```text
id               1
filename         photo.jpg
content_type     image/jpeg
byte_size        19
url              https://files.example.test/attachments/1/photo.jpg
created_at       2026-12-23T11:27:34Z
...
```

Run `upload` once per file; `remove <attachment-id>` deletes one.
`update` also takes `--quality-check-comment="..."`, `--printer-model-id`,
`--time-to-print` and `--touch`.

### Deliver

A fulfillment report records what was sent for a fulfillment request:

```shell
drarctl fulfillment-reports create --fulfillment-request-id=11 --quantity=5 --comment="Looks good"
```

```text
id                           21
code                         DA00000000000021
quality                      unknown
...
quantity_sent                5
...
ttn                          
ttn_status                   untracked
shipping_method              np
fulfillment_request_comment  Looks good
created_at                   2026-12-23T11:27:34Z
fulfillment_request
  id  11
request
  id  1
request_product
  name_uk  Tourniquet
...
```

Add the TTN and carrier, then attach the delivery photos:

```shell
drarctl fulfillment-reports update 21 --ttn=20450000000001 --shipping-method=np
```

```text
id                           21
code                         DA00000000000021
...
ttn                          20450000000001
ttn_status                   untracked
shipping_method              np
fulfillment_request
  id  11
...
```

```shell
drarctl fulfillment-reports upload 21 --file=photo.jpg
```

```text
id               2
filename         photo.jpg
content_type     image/jpeg
byte_size        19
url              https://files.example.test/attachments/2/photo.jpg
created_at       2026-12-23T11:27:34Z
...
```

`--shipping-method` takes `unknown`, `np`, `datn`, `personal`, `meest`,
`ukrposhta`, `globalpost`, `dhl`, `dpd`, `fedex`, `ups` or `in_post`.

A job that cannot be finished is cancelled instead (optionally archiving it at
the same time); request 2 is taken, then cancelled:

```shell
drarctl fulfillment-requests create --request-id=2 --reserved=1
```

```text
id          12
state       application
request     2
product     Patch
reserved    1
printed     0
shipped     0
created_at  2026-12-23T11:27:34Z
updated_at  2026-12-23T11:27:34Z
```

```shell
drarctl fulfillment-requests cancel 12 --archived
```

```text
id          12
state       cancelled
request     2
product     Patch
reserved    0
printed     0
shipped     0
created_at  2026-12-23T11:27:34Z
updated_at  2026-12-23T11:27:34Z
```

A finished one is archived with `drarctl fulfillment-requests archive <id>`.
`update --archived` sets the flag (cancelling an active request), and
`update --archived=false` only clears it; neither restores a cancelled request.

## Flags and environment

| Flag               | Environment      | Default                            | Meaning                                       |
| ------------------ | ---------------- | ---------------------------------- | --------------------------------------------- |
| `--api-url=URL`    | `DRAR_API_URL`   | `https://api.drukarmy.org.ua`      | API base URL                                  |
| `--client-id=UUID` | `DRAR_CLIENT_ID` | none                               | Public OAuth client id (an `auth login` flag) |
| `--scope=SCOPES`   | `DRAR_SCOPE`     | `user read:requests read:printers manage:printers manage:requests` | Scopes `auth login` asks for (an `auth login` flag; `requests list --scope=SCOPE` is the request filter) |
| `--format=FORMAT`  | `DRAR_FORMAT`    | `text`                             | `text`, `json` or `markdown`                  |
| `--web`            | `DRAR_WEB_URL`   | `https://app.drukarmy.org.ua`       | Open a list in the web app (a list flag)      |
| `--color`          | —                | on a TTY                           | Colorize text output                          |
| `--no-color`       | —                | —                                  | Do not colorize text output                   |
| `--verbose`        | —                | off                                | Trace requests, responses and raw error bodies to stderr, redacting credential headers |
| `--insecure`       | —                | off                                | Skip TLS certificate verification             |
| `-h`, `--help`     | —                | —                                  | Help for the program, a resource or an action |
| `--version`        | —                | —                                  | Print the version and what it was built from  |

`--insecure` disables certificate verification for HTTPS, for a local API with a
self-signed certificate. Use it only in development; it exposes credentials and
tokens to anyone who can intercept the connection.

More variables are not flags: `DRAR_SESSION_FILE` moves the session file,
`DRAR_SESSION_KEY` and `DRAR_SESSION_KEY_FILE` supply the key that encrypts it,
and `DRAR_PASSPHRASE` is a passphrase that encrypts it instead. See
[the session file](#the-session-file).

API GET responses are cached under `$XDG_CACHE_HOME/drarctl` (or
`~/.cache/drarctl`), following `Cache-Control`, `Expires`, `Age`, `Date` and
`ETag`. Entries belong to one API URL and one set of credentials.
`DRAR_CACHE_DIR` moves the cache and `DRAR_CACHE_TTL` sets the fallback lifetime
in seconds (`0` disables it). A mutation drops the entries for the resource it
changed. Printer types (`FDM`, `SLA`) and filament sizes are built in, not
fetched.

A flag beats its environment variable. `auth login` needs a client id from
`--client-id` or `DRAR_CLIENT_ID` unless a terminal can prompt for it; without
a tty a missing one is a usage error. `--scope` is optional.

## Formatters

- `text` — a `Showing X of Y <resource>` summary line followed by aligned
  columns, one record per line under an uppercase header and a dashed rule;
  numeric columns (quantities, counts, amounts) are right-aligned. `get` is
  a key/value table.
- `json` — the API's own field names, an array for a list and an object for one
  record. Values are flattened to strings and nested objects become compact
  JSON, so this is for reading rather than for `jq` on nested structures.
- `markdown` — a table with a header row; numeric columns are right-aligned
  with a `:` in the rule.

`--verbose` writes to stderr, so a pipe on stdout carries only the payload.

`text` output may be colorized: list headers are styled and underlined, and
values are colored by kind — identifiers (`id`, `*_id`, `*_ids`, `request`,
`ttn`, `sku`, `slug`, `branch`, `branches`, `number`) and resource references
(`printer`, `manufacturer`, `model`, `product`) are accent-colored, timestamps
are dimmed, booleans are yellow, and
strings stay plain. Single-record (`get`)
output uses blue keys with the same value colors. Color is
automatic on an interactive stdout TTY and disabled when piped or redirected;
use `--color` to force it on or `--no-color` to force it off. These flags win
over the environment, while the standard `NO_COLOR` / `CLICOLOR` /
`CLICOLOR_FORCE` controls are honored in automatic mode: a non-empty
`NO_COLOR` disables color, `CLICOLOR_FORCE` (non-empty and not `0`) forces it,
`CLICOLOR=0` disables it, and otherwise color is on only for a TTY. `json` and
`markdown` output stay plain.

### Debugging requests

`--verbose` traces the session file path, cache hits and every HTTP call on
stderr:

```text
Session file=/home/user/.local/state/drarctl/session.json
Cache miss key=GET https://api.drukarmy.org.ua/api/requests?page=1&per_page=30 auth=1f2e3d4c5b6a7988 file=/home/user/.cache/drarctl/cache-1f....json
Request method=GET url=https://api.drukarmy.org.ua/api/requests?page=1&per_page=30 headers=HTTP::Headers{...} body=
Response status=200 OK headers=HTTP::Headers{...} body={...}
```

Cache lines name the entry file and say whether it was a hit, miss,
revalidation or invalidation. The request line carries the method, URL, headers
and body. Credential headers and token fields are redacted: `Authorization`
keeps its scheme (`Bearer [REDACTED]` or `Basic [REDACTED]`), `Cookie`,
`Set-Cookie`, proxy authorization and API key headers show `[REDACTED]`, and
token fields in bodies are replaced too. The response line carries the status,
headers and body, with credential headers and token fields redacted the same
way, including the raw validation body that normal errors summarize as field
bullets. The User-Agent (`drarctl/v<version> (<os>/<arch>)`, for example
`drarctl/v0.1.0 (linux/amd64)`) is visible in the request headers. The payload
stays on stdout, so a verbose run still composes with `jq` or a file redirect.
```shell
drarctl requests list --verbose
```

## Shell completion

`drarctl completion <shell>` writes a completion script for `zsh`, `bash` or
`fish` to stdout. It completes every command, action and flag, and names each
command's positional arguments.

```shell
# zsh: keep the file on $fpath, named _drarctl
drarctl completion zsh > ~/.zsh/completions/_drarctl

# bash
drarctl completion bash > ~/.local/share/bash-completion/completions/drarctl

# fish
drarctl completion fish > ~/.config/fish/completions/drarctl.fish
```

Or source one for the current shell only:

```shell
source <(drarctl completion zsh)
```

`drarctl help completion` prints the same instructions.

## Exit codes

`drarctl` follows the usual shell convention:

| Code  | Meaning                                                          |
| ----- | ---------------------------------------------------------------- |
| `0`   | The command did what it said                                     |
| `1`   | The API refused, or the command failed on its own terms          |
| `2`   | An unknown command, a bad flag, or the wrong number of arguments |
| `4`   | The credentials were missing, expired, or the API refused them   |
| `255` | Anything unhandled                                               |

`drarctl help exit-codes` prints the same table.

## Use as a library

```crystal
require "drarctl"

session = Drar::Session.from_env
client = Drar::Client.new(Drar::DEFAULT_API_URL, session)

page = client.requests(page: 1, per_page: 30)
page.records.each { |record| puts record["id"] }
page.total_count
```

The OAuth device flow is available too:

```crystal
device = client.start_device_flow(client_id, "user read:requests read:printers manage:printers manage:requests")
# show device.user_code and device.complete_link to the user
tokens = client.poll_token(device.device_code, client_id)
session.store(tokens.access_token, tokens.refresh_token, tokens.expires_in, client_id)
```

Keep the `client_id` with the session: a refresh has to name the client it
was granted to.

`Drar::Session.open(env)` is what the CLI uses: it seeds the session from
`DRAR_ACCESS_TOKEN` or the stored `Drar::SessionFile`, and writes a change back.
`Drar::Session.from_env` stays memory-only, which is what the tests build.

## Testing

The shard ships a fake API and an in-process CLI harness, so tests need no
network, no credentials, no subprocess and no WebMock.

### The fake API

`require "drarctl/fake"` gives `Drar::Fake::Server`: it binds an ephemeral
loopback port, answers the OAuth device flow and the read endpoints, and keeps
every call it answered.

```crystal
require "minitest/autorun"
require "drarctl/fake"

class RequestsTest < Minitest::Test
  def test_reads_one_page
    Drar::Fake::Server.run do |server|
      client = server.client

      page = client.requests(page: 1, per_page: 1)

      assert_equal 2, page.total_count
      assert_equal 2, page.total_pages
      assert_equal 1, page.records.size
      assert_equal 1, page.records.first["id"].as_i
      assert_equal "/api/requests", server.calls.last.path
    end
  end
end
```

`Server.run` starts the server and closes it after the block. A suite that
wants a fresh server per test case does the same by hand:

```crystal
def setup
  @server = Drar::Fake::Server.new
  @server.start
end

def teardown
  @server.close
end
```

The fake exposes what a test needs to make a scenario:

- `server.api_url` points a client or the CLI at the server.
- `server.calls` records the method, path, query and body of every call.
- `server.access_token` and `server.refresh_token` are the tokens it accepts.
- `server.rotate_access_token!` makes a held access token stale, so a session
  that does not know its expiry exercises the refresh path on the next `401`.
- `server.pending_polls = 1` and `server.slow_down_polls = 1` shape the device
  flow; `server.deny = true` and `server.expired = true` make it fail the way
  the real API can.

### The CLI in process

This repository's own tests use `Drar::CLI::TestHelper`, which consumers can
require as `drarctl/cli/test_helper`. It runs `Drar::CLI.run` over memory IOs
and returns the exit code, stdout and stderr:

```crystal
require "minitest/autorun"
require "drarctl/cli/test_helper"

class RequestsCommandTest < Minitest::Test
  include Drar::CLI::TestHelper

  def test_lists_the_accounts_requests
    with_server do |server|
      code, output, error = run_cli(["requests", "list"], api_env(server))

      assert_equal 0, code
      assert_includes output, "Tourniquet"
      assert_empty error
    end
  end

  def test_login_prints_the_code_and_the_account
    with_server do |server|
      args = ["auth", "login", "--client-id=#{Drar::Fake::Server::CLIENT_ID}"]

      code, output, error = run_cli(args, signed_out_env(server))

      assert_equal 0, code
      assert_includes error, Drar::Fake::Server::USER_CODE
      assert_includes output, "user_id"
    end
  end
end
```

`api_env(server)` points the run at the fake and signs it in with the server's
access token. `signed_out_env(server)` points at the fake with no token, for
`auth login`. For a command of your own, pass a `commands` array as the third
argument and a `session` as a named argument, exactly as the shipped suites do.

A runnable version of the fake-server example is in
[`examples/fake_server.cr`](examples/fake_server.cr):

```shell
crystal run examples/fake_server.cr
```

## Development

Tests run in process against `Drar::Fake::Server`, an HTTP stub bound to an
ephemeral loopback port: no subprocess, no real network, no WebMock.

See [DEVELOPMENT.md](DEVELOPMENT.md) for Crystal conventions, and
[CONTRIBUTION.md](CONTRIBUTION.md) for the checks to run, the test layout,
examples of client and command tests, the fake-server controls, and the review
workflow.

## Releasing

See [RELEASE.md](RELEASE.md) for the release checklist: verification, version
bumps, signed commit and tag, GitHub release, and the post-release build check.

## License

LGPL-2.1-only.
