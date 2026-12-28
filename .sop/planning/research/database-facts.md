# Research: what the handbook says about the database

**Question:** how much of the database schema is already decided, and what has to be designed?

**Short answer:** all 27 table names and 14 enum names are fixed. The handbook never prints a column
list, but its functions, constants and tests name or imply many columns and rules. The rest is a design
decision. The [gaps](#gaps-and-suggested-fixes) at the end need a choice in the design.

**Table count:** the heading on page 9 says "Twenty-six tables", but the list below it has 27 names.
The report should say 27.

Page numbers are PDF pages of the handbook. In the tables below:

- **Named** columns and rules are written in the handbook.
- **Implied** means that a function parameter, constant or test shows that something is stored, but the
  column name is not given.

## Rules that apply to every table

| Rule | Page |
|---|---|
| Every tenant table has row-level security enabled and forced, filtered on `app.org_id` | 9, 338 |
| `orgs` and `users` sit above the tenant boundary and have no row-level security | 311, 346 |
| A table with both `org_id` and `site_id` has a composite foreign key to `sites (org_id, id)` | 11, 346 |
| Fifteen tables carry that composite key. The handbook does not list them | 11 |
| `audit_log` cannot be updated, deleted or truncated by any role | 11, 321, 338 |
| Events are deleted after 30 days and detections after 90 | 336 |

## Tables

### Tenancy

| Table | Named columns and rules | Implied | Pages |
|---|---|---|---|
| `orgs` | `id` | Creation time, because organisations are listed oldest first | 116, 335 |
| `users` | `email` (case-insensitive, unique), `locked_until` (a time, not a flag) | Password hash (argon2id), count of failed sign-ins | 44, 45, 47, 311 |
| `memberships` | `accepted_at`, empty until the invitation is accepted. Role is `owner` or `member` | User and organisation references | 59, 311, 319 |
| `sites` | `id`, `org_id`, `monitor_until`. Unique on `(org_id, id)`. Cannot enforce before the 7-day monitoring window closes | Name (up to 80 characters), mode, last contact time | 11, 53, 60, 256, 338 |
| `site_keys` | `id`, `org_id`, `site_id`, `prefix`, `key_hash`, `revoked_at` | Last use time | 10, 44 |

### Runtime

| Table | Named columns and rules | Implied | Pages |
|---|---|---|---|
| `events` | `event_id`, `ts` (to the millisecond) and the fields of contract CON-01. Unique on `(site_id, event_id)` | Fifteen values are written per event | 12, 53, 317, 318 |
| `detections` | `detection_id`, `attack_class`. Unique on `(site_id, detection_id)`. Copies the organisation, time, IP and route from the event, and outlives it | Rule or window id, matched field, severity, effective mode | 64, 65, 313, 336, 344 |
| `incidents` | `id`, `incident_id` (unique per site), `source_ip`, `attack_class`, `opened_at`, `last_seen_at`, `closed_at`, `correlated_finding_id` and a yes/no correlated flag. One open row per site, IP and class. `closed_at` is never before `opened_at` | Severity, number of detections | 117, 250, 325, 328, 331, 336 |
| `incident_detections` | `incident_id`, which points to `incidents.id`. A detection counts once | Detection reference | 331 |
| `rules` | 22 signature rules. They share one set of ids with the 4 sliding windows | Attack class, severity | 14, 73, 100 |
| `rule_settings` | `rule_id`, `enabled` (may be empty). One row per site and rule. A setting may weaken the site's mode, never strengthen it | Mode and threshold overrides, both optional | 73, 100, 101, 344 |

### Static analysis

| Table | Named columns and rules | Implied | Pages |
|---|---|---|---|
| `repos` | – | GitHub installation id, `owner/repo` name | 56, 157 |
| `scans` | `repo_id`, `sha`, `started_at`. Unique on `(repo_id, sha)`. Ends as `done`, `failed` or `timeout` | Finish time, files scanned, error text | 56, 167, 186, 340, 341 |
| `code_findings` | `snippet_redacted`, the only column that may hold customer code. One row per rule, file and line in a scan | File path, line, severity, status, attack class | 119, 203, 341, 342 |
| `dep_findings` | A new package version updates the row instead of adding one | Ecosystem, package, version, advisory, status, severity (may be empty) | 215, 217, 222, 347 |
| `audit_findings` | `observed_at`. Needs a verified domain and is deleted with it. Has no update time | Attack class, severity (may be empty) | 309, 327, 328 |
| `advisories` | – | Advisory id, severity, list of CWE ids | 217, 220 |
| `domain_verifications` | `verified_at`, `last_result`. A failed check keeps `verified_at` | Canonical domain, token | 156, 172, 309 |

### Correlation

| Table | Named columns and rules | Implied | Pages |
|---|---|---|---|
| `findings_index` | `attack_class`, `severity` (required), `route` (empty means the whole site), `status`, `first_seen_at`, `last_seen_at`. Its id never changes. A partial index covers open rows | Source type, source row, package | 119, 327, 328, 331 |

### Enforcement

| Table | Named columns and rules | Implied | Pages |
|---|---|---|---|
| `actions` | `org_id`, `site_id`, `incident_id` (points to `incidents.id`), `expires_at`. One proposal per incident | Kind, state, source, target, reason code, explanation, confidence, duration, rate | 11, 127, 137, 138, 233, 308, 319 |
| `approvals` | `requested_at`, `expires_at` (required, later than the request), `decided_by` (emptied if the user is deleted). A partial index covers undecided rows | Action reference, decision | 224, 320 |
| `blocks` | `until` (required), `state` (free text: `active`, `expired`, `undone`). A rate limit needs a rate. An address range with host bits set is rejected | Kind, address range, rate, action reference | 226, 322, 338 |
| `allowlist` | An address matches if it falls inside a listed range. It always wins over a block | Address range | 13, 322 |
| `agent_calls` | `severity_agreed`, which nothing reads | Provider, model, prompt version, fallback used, latency, token counts, cost, validator result and reason | 13, 127 |

### Delivery and record

| Table | Named columns and rules | Implied | Pages |
|---|---|---|---|
| `notifications` | `channel`, `status` (text, may be empty), `sent_at`, `incident_id` (no foreign key) | Recipient | 231, 324, 325, 333 |
| `devices` | `revoked_at`. Revoking keeps the row | Push address, user | 124, 229, 325 |
| `audit_log` | `org_id`, `actor_type`, `actor_id` (may be empty), `event` and `entity_type` (both required), `before`, `after`. Free text is limited to 2,000 characters | Entity id, time | 225, 321, 323 |

## Enum types

| Enum | Values | Status | Page |
|---|---|---|---|
| `severity` | `low`, `medium`, `high`, `critical` | Printed | 54 |
| `site_mode` | `monitor`, `enforce` | Printed | 60 |
| `action_kind` | `alert`, `temp_block`, `rate_limit`, `request_approval` | Printed | 233 |
| `action_state` | `proposed`, `awaiting_approval`, `applied`, `expired`, `undone`, `rejected`, `failed` | Collected from several places. The full list is not printed | 16, 233, 319 |
| `action_source` | `agent`, `fallback`, `human` | Printed | 233 |
| `approval_decision` | `rejected`, `expired` and one for approval | The word for approval is not printed | 320 |
| `block_kind` | – | Not printed. Contract CON-03 uses `block` and `limit` | 12 |
| `finding_source` | `code`, `dep`, `audit` | Printed | 249 |
| `finding_status` | `open`, `fixed`, `ignored` | Printed | 249 |
| `scan_status` | `queued`, `running`, `done`, `failed`, `timeout` | Collected from three places | 167, 339, 340 |
| `membership_role` | `owner`, `member` | Printed | 59 |
| `notification_channel` | `email`, `push` | Printed | 231 |
| `actor_type` | `user`, `agent`, `system` | Printed | 225 |
| `validator_result` | – | Not printed. Rejections are filed under more than one kind | 127, 138 |

`attack_class` is text, not an enum. Its eight allowed values come from contract CON-03: `sqli`, `xss`,
`path_traversal`, `cmdi`, `scanner`, `brute_force`, `rate_abuse` and `manual` (p. 34).

## How the tables connect

A solid line is a link the handbook states. A dashed line is implied by a function or test. Links that
only repeat the tenant, such as `site_id` in `detections`, are left out to keep the chart readable.

```mermaid
erDiagram
    orgs ||..o{ memberships : has
    users ||..o{ memberships : joins
    orgs ||--o{ sites : owns
    orgs ||--o{ audit_log : records
    sites ||--o{ site_keys : authenticates
    sites ||--o{ events : receives
    events |o--o{ detections : triggers
    rules ||..o{ detections : matches
    rules ||..o{ rule_settings : "is adjusted by"
    sites ||--o{ rule_settings : configures
    incidents ||--o{ incident_detections : groups
    detections ||..o{ incident_detections : "belongs to"
    sites ||..o{ repos : connects
    repos ||--o{ scans : "is scanned by"
    scans ||..o{ code_findings : finds
    repos ||..o{ dep_findings : has
    advisories ||..o{ dep_findings : describes
    sites ||..o{ domain_verifications : proves
    domain_verifications ||--o{ audit_findings : allows
    code_findings ||..o| findings_index : "is indexed in"
    dep_findings ||..o| findings_index : "is indexed in"
    audit_findings ||..o| findings_index : "is indexed in"
    findings_index |o--o{ incidents : "correlates with"
    incidents ||--o{ actions : "is answered by"
    incidents ||..o{ agent_calls : explains
    actions ||..o| approvals : "waits for"
    actions ||..o| blocks : creates
    users |o--o{ approvals : decides
    sites ||..o{ allowlist : exempts
    users ||..o{ notifications : receives
    users ||..o{ devices : owns
```

## Gaps and suggested fixes

The handbook admits some of these. The others appeared while collecting the facts above. Each fix is a
suggestion for the design, not a decision.

| # | Gap | Effect if left alone | Suggested fix | Page |
|---|---|---|---|---|
| 1 | `code_findings` has no `route` | A code weakness would match every attack on the site, which defeats the main feature | Add an optional `route` column | 342, 352 |
| 2 | `dep_findings` uniqueness ignores the ecosystem | npm and PyPI packages with the same name collide | The table already has an `ecosystem` column. Add it to the unique key, and leave the version out of that key | 215, 348, 352 |
| 3 | `attack_class` accepts any text | A misspelled class would never match, with no error | One shared domain type that allows only the eight values | 327 |
| 4 | `notifications.incident_id` has no foreign key | A notification can point to the wrong incident or to none | A real foreign key to `incidents.id` | 325 |
| 5 | `notifications.status` may be empty | An empty status can leave a message unsent | Required, starting as `queued` | 324 |
| 6 | `blocks.state` is free text | A typing error would hide a block | A check that allows only the three values | 226 |
| 7 | `findings_index` points to three different tables | The database cannot check one shared `source_id` | Three optional foreign keys, with a check that exactly one is set | 119 |
| 8 | Sliding windows have no table | `rule_settings.rule_id` cannot have a foreign key | List the 4 windows in `rules`, marked by a type column | 73, 100 |
| 9 | Three enums are not fully printed | – | Choose the missing values: `approved`; `block` and `limit`; `accepted`, `downgraded`, `rejected_schema` and `rejected_policy` | 12, 127, 320 |
| 10 | The GitHub webhook must find a repository before the customer is known | Row-level security hides every repository, so no scan starts | A third lookup function, like the two for site keys and sign-in | 10, 56 |
