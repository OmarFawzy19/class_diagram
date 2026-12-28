# The 27 tables, column by column

**Status:** proposed design. The handbook names the tables, but it lists few of their columns.

These tables are made from the tested database, so they match [schema.sql](schema.sql). They list 251 columns.
Report section 4.3.5.1 will use them.

- **PK** is the primary key. **FK** is a foreign key, a link to another table.
- **Required** says whether the column must have a value.
- Types in `small letters` are explained in [the design](detailed-design.md#types).

## Tenancy

### `orgs`

A customer: the team or company that uses Sentry Loop.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `name` | TEXT |  | Yes | Name of the organization |
| `created_at` | TIMESTAMPTZ |  | Yes | When the organization was created |

**Rule**

- An organization that has audit log rows cannot be deleted.

### `users`

A person who can sign in. One person can belong to several organizations.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `email` | CITEXT |  | Yes | Sign-in address. Capital and small letters count as the same |
| `name` | TEXT |  | No | Name shown to the team |
| `password_hash` | TEXT |  | No | Password hash (argon2id). Empty until an invited person sets a password |
| `failed_logins` | INTEGER |  | Yes | Failed sign-ins in a row |
| `locked_until` | TIMESTAMPTZ |  | No | End of the temporary lock after too many failed sign-ins |
| `created_at` | TIMESTAMPTZ |  | Yes | When the user was added |

**Rule**

- One account per email address.

### `memberships`

Connects a user to an organization and gives the user a role.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `org_id` | UUID | PK, FK → `orgs` | Yes | The organization |
| `user_id` | UUID | PK, FK → `users` | Yes | The user |
| `role` | `membership_role` |  | Yes | owner or member |
| `invited_at` | TIMESTAMPTZ |  | Yes | When the invitation was sent |
| `accepted_at` | TIMESTAMPTZ |  | No | When the user accepted. Empty means invited only |

**Rule**

- One row per organization and user.

### `sites`

One protected web application.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK → `orgs` | Yes | Organization that owns the site |
| `name` | TEXT |  | Yes | Name shown in the dashboard, up to 80 characters |
| `mode` | `site_mode` |  | Yes | monitor only watches, enforce can also block |
| `monitor_until` | TIMESTAMPTZ |  | Yes | End of the first 7 days, when a new site can only watch |
| `last_seen_at` | TIMESTAMPTZ |  | No | Last time the SDK sent data |
| `created_at` | TIMESTAMPTZ |  | Yes | When the site was added |

**Rule**

- A new site only watches for its first 7 days. It cannot be set to `enforce` before `monitor_until`.

### `site_keys`

Secret keys that the SDK uses to send data for a site.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that the key belongs to |
| `prefix` | TEXT |  | Yes | Public first part of the key, used to find it |
| `key_hash` | TEXT |  | Yes | Hash of the key. The key itself is never stored |
| `created_at` | TIMESTAMPTZ |  | Yes | When the key was created |
| `last_used_at` | TIMESTAMPTZ |  | No | Last time the key was used |
| `revoked_at` | TIMESTAMPTZ |  | No | When the key was turned off. Empty means it still works |

**Rules**

- A prefix is used only once.
- A site can have at most five working keys. The program checks this, not the database.

## Runtime

### `events`

Metadata of one request to a protected site. Kept for 30 days.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `site_id` | UUID | PK, FK → `sites` | Yes | Site that received the request |
| `event_id` | UUID | PK | Yes | Id created by the SDK |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `ts` | TIMESTAMPTZ(3) |  | Yes | Time of the request, to the millisecond |
| `method` | TEXT |  | Yes | HTTP method, such as GET |
| `path` | TEXT |  | Yes | Requested path, such as /api/users/42 |
| `route` | TEXT |  | Yes | Route pattern, such as /api/users/:id |
| `status` | SMALLINT |  | Yes | HTTP status code of the response |
| `duration_ms` | INTEGER |  | Yes | Response time in milliseconds |
| `content_length` | BIGINT |  | No | Content length in bytes, if known |
| `ip` | INET |  | Yes | IP address of the visitor |
| `query` | JSONB |  | Yes | Query parameters, with secret values removed |
| `headers` | JSONB |  | Yes | The seven allowed headers only |
| `sdk` | JSONB |  | Yes | Name and version of the SDK |

**Rule**

- The same event is stored once per site, even if it arrives twice.

### `detections`

One rule that matched one event. An observation, not proof of an attack. Kept for 90 days.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site where the rule matched |
| `detection_id` | UUID |  | Yes | Id made from the event, rule and field, so a repeated message gives the same id |
| `event_id` | UUID | FK → `events` | No | Event that matched. Emptied when the event is deleted |
| `rule_id` | TEXT | FK → `rules` | Yes | Rule or window that matched |
| `attack_class` | `attack_class` |  | Yes | Type of attack, copied from the rule |
| `severity` | `severity` |  | Yes | How serious the match is, copied from the rule |
| `mode` | `site_mode` |  | Yes | Mode of the rule for this site at that time |
| `matched_field` | TEXT |  | No | Where it matched, such as query_value:id |
| `excerpt` | TEXT |  | No | Short part of the text that matched, up to 200 characters |
| `ts` | TIMESTAMPTZ(3) |  | Yes | Time of the request, copied from the event |
| `source_ip` | INET |  | Yes | IP address, copied from the event |
| `route` | TEXT |  | No | Route pattern, copied from the event. Empty for a window |

**Rules**

- The same detection is stored once per site, even if it arrives twice.
- It keeps its own copy of the time, address and route, because the event is deleted first.

### `incidents`

Detections grouped by site, IP address and attack class. Not proof that an attack worked.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id, used inside the database |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that was targeted |
| `incident_id` | UUID |  | Yes | Id used in links and messages |
| `source_ip` | INET |  | Yes | IP address that sent the requests |
| `attack_class` | `attack_class` |  | Yes | Type of attack |
| `severity` | `severity` |  | Yes | Highest severity so far. It never goes down |
| `detection_count` | INTEGER |  | Yes | Number of detections. It stays correct after old detections are deleted |
| `correlated` | BOOLEAN |  | Yes | True if it matched a known weakness. It stays true |
| `correlated_finding_id` | UUID | FK → `findings_index` | No | The matching weakness. Emptied if the finding is deleted |
| `opened_at` | TIMESTAMPTZ |  | Yes | First detection |
| `last_seen_at` | TIMESTAMPTZ |  | Yes | Latest detection |
| `closed_at` | TIMESTAMPTZ |  | No | When it was closed. Empty means open |

**Rules**

- Only one incident can be open for the same site, address and attack class.
- An incident cannot close before it opened.

### `incident_detections`

Puts each detection in one incident, and never counts it twice.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `detection_id` | UUID | PK, FK → `detections` | Yes | The detection |
| `incident_id` | UUID | FK → `incidents` | Yes | The incident that it belongs to |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `added_at` | TIMESTAMPTZ |  | Yes | When it was added |

**Rule**

- A detection belongs to at most one incident.

### `rules`

The signature rules and sliding windows of the detector. Shared by all customers.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | TEXT | PK | Yes | Short unique name, such as nullbyte-in-path |
| `kind` | TEXT |  | Yes | signature or window |
| `description` | TEXT |  | Yes | What the rule looks for, in plain words |
| `attack_class` | `attack_class` |  | Yes | Type of attack that the rule points to |
| `severity` | `severity` |  | Yes | How serious a match is |
| `default_threshold` | INTEGER |  | No | Normal limit of a window. Empty for a signature rule |

**Rules**

- A window must have a limit. A signature rule must not have one.
- The services cannot delete a rule, because older detections point to it.

### `rule_settings`

Changes that one site makes to one rule. An empty value keeps the default.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `site_id` | UUID | PK, FK → `sites` | Yes | Site that changes the rule |
| `rule_id` | TEXT | PK, FK → `rules` | Yes | Rule or window that is changed |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `enabled` | BOOLEAN |  | No | Turns the rule on or off |
| `mode` | `site_mode` |  | No | Mode for this rule. It can be weaker than the site mode, never stronger |
| `threshold` | INTEGER |  | No | Different limit for a window |
| `updated_at` | TIMESTAMPTZ |  | Yes | Last change |

**Rule**

- One row per site and rule.

## Static analysis

### `repos`

A GitHub repository connected to a site.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that runs this code |
| `installation_id` | BIGINT |  | Yes | Id that GitHub gives to the installed app |
| `full_name` | TEXT |  | Yes | Repository name, written as owner/repo |
| `connected_at` | TIMESTAMPTZ |  | Yes | When the repository was connected |

**Rule**

- A repository is connected once per GitHub installation.

### `scans`

One scan of one commit.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site of the repository |
| `repo_id` | UUID | FK → `repos` | Yes | Repository that is scanned |
| `sha` | TEXT |  | Yes | Commit id: 40 hexadecimal characters |
| `status` | `scan_status` |  | Yes | Progress of the scan |
| `files_scanned` | INTEGER |  | No | Number of files that were read |
| `error` | TEXT |  | No | Why the scan failed or timed out |
| `queued_at` | TIMESTAMPTZ |  | Yes | When the scan was requested |
| `started_at` | TIMESTAMPTZ |  | No | When the scan started |
| `finished_at` | TIMESTAMPTZ |  | No | When the scan ended |

**Rules**

- A commit is scanned once per repository.
- A scan that failed or timed out must say why.

### `code_findings`

A weakness that a scan found in the source code.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that has the weakness |
| `scan_id` | UUID | FK → `scans` | Yes | Scan that found it |
| `check_name` | TEXT |  | Yes | Name of the check, such as sl-js-sql-from-request |
| `file_path` | TEXT |  | Yes | File that contains the weakness |
| `line` | INTEGER |  | Yes | Line number in the file |
| `route` | TEXT |  | No | Route that runs this code, such as /api/orders/:id. Empty if unknown |
| `attack_class` | `attack_class` |  | No | Type of attack that it allows. Empty if unknown |
| `severity` | `severity` |  | Yes | How serious it is |
| `status` | `finding_status` |  | Yes | open, fixed or ignored |
| `snippet_redacted` | TEXT |  | No | Short piece of the code, with secrets removed |
| `created_at` | TIMESTAMPTZ |  | Yes | When it was found |
| `updated_at` | TIMESTAMPTZ |  | Yes | Last change |

**Rule**

- One row per check, file and line in a scan.

### `dep_findings`

A package in the repository that has a published warning.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that uses the package |
| `repo_id` | UUID | FK → `repos` | Yes | Repository that uses the package |
| `advisory_id` | TEXT | FK → `advisories` | Yes | Warning that applies. It also gives the severity and attack class |
| `ecosystem` | TEXT |  | Yes | Package source: npm or PyPI |
| `package` | TEXT |  | Yes | Package name |
| `version` | TEXT |  | Yes | Installed version |
| `status` | `finding_status` |  | Yes | open, fixed or ignored |
| `created_at` | TIMESTAMPTZ |  | Yes | When it was found |
| `updated_at` | TIMESTAMPTZ |  | Yes | Last change, such as a new version |

**Rule**

- One row per repository, package source, package and warning. A new version updates the row.

### `audit_findings`

A weakness seen from outside on a verified domain, such as a missing security header.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that has the weakness |
| `verification_id` | UUID | FK → `domain_verifications` | Yes | Proof of ownership that allowed the check |
| `check_name` | TEXT |  | Yes | Name of the check |
| `detail` | TEXT |  | No | What was seen |
| `attack_class` | `attack_class` |  | No | Type of attack that it allows. Empty if unknown |
| `severity` | `severity` |  | No | How serious it is. Empty if not rated |
| `status` | `finding_status` |  | Yes | open, fixed or ignored |
| `observed_at` | TIMESTAMPTZ |  | Yes | Last time it was seen |

**Rules**

- One row per domain and check.
- The rows are deleted when the proof of ownership is deleted.

### `advisories`

A published warning about a weak package version. Shared by all customers.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | TEXT | PK | Yes | Public id of the warning, such as GHSA-0001 |
| `summary` | TEXT |  | Yes | Short description |
| `severity` | `severity` |  | No | How serious it is. Empty if the source does not say |
| `attack_class` | `attack_class` |  | No | Type of attack, worked out from the CWE numbers. Empty if none fits |
| `cwe_ids` | INTEGER[] |  | Yes | CWE numbers from the source |
| `withdrawn_at` | TIMESTAMPTZ |  | No | When the source took the warning back |
| `fetched_at` | TIMESTAMPTZ |  | Yes | When it was last read from the source |

**Rule**

- The services cannot delete a warning, because findings point to it.

### `domain_verifications`

Proof that the customer owns a domain. Needed before any check of that domain.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that uses the domain |
| `domain` | TEXT |  | Yes | Domain name in small letters |
| `token` | TEXT |  | Yes | Code that the customer publishes in DNS |
| `verified_at` | TIMESTAMPTZ |  | No | When ownership was proved. Empty means not proved |
| `last_checked_at` | TIMESTAMPTZ |  | No | Last DNS check |
| `last_result` | TEXT |  | No | Result of the last check: matched, not_matched or unknown |
| `created_at` | TIMESTAMPTZ |  | Yes | When the customer asked for verification |

**Rule**

- One row per site and domain.

## Correlation

### `findings_index`

One list of all findings, so an incident can be matched to a weakness with one search.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id. It never changes |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that has the weakness |
| `source` | `finding_source` |  | Yes | Where the finding comes from: code, dep or audit |
| `code_finding_id` | UUID | FK → `code_findings` | No | The code finding, if the source is code |
| `dep_finding_id` | UUID | FK → `dep_findings` | No | The dependency finding, if the source is dep |
| `audit_finding_id` | UUID | FK → `audit_findings` | No | The audit finding, if the source is audit |
| `attack_class` | `attack_class` |  | Yes | Type of attack. Used to match incidents |
| `severity` | `severity` |  | Yes | How serious it is. low if nobody rated it |
| `route` | TEXT |  | No | Route with the weakness. Empty means the whole site |
| `package` | TEXT |  | No | Package name, for a dependency finding |
| `status` | `finding_status` |  | Yes | open, fixed or ignored |
| `first_seen_at` | TIMESTAMPTZ |  | Yes | First time it was found |
| `last_seen_at` | TIMESTAMPTZ |  | Yes | Last time it was found |

**Rule**

- Each row comes from exactly one finding, and each finding is listed at most once.

## Enforcement

### `actions`

What the agent proposes for an incident, and what happened to the proposal.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site that the action protects |
| `incident_id` | UUID | FK → `incidents` | Yes | Incident that the action answers |
| `kind` | `action_kind` |  | Yes | alert, temp_block, rate_limit or request_approval |
| `state` | `action_state` |  | Yes | Where the action is in its life. It starts as proposed |
| `source` | `action_source` |  | Yes | Who proposed it: the model, the fallback or a person |
| `target` | TEXT |  | Yes | IP address, or a route if nothing is blocked |
| `reason_code` | `attack_class` |  | Yes | Type of attack, sent to the SDK as the reason |
| `explanation` | TEXT |  | Yes | Reason in plain words, shown to the customer |
| `confidence` | TEXT |  | No | low, medium or high |
| `duration_minutes` | INTEGER |  | No | Length of a block or limit, up to 1,440 minutes (one day) |
| `rate_limit_rpm` | INTEGER |  | No | Allowed requests per minute, for a rate limit |
| `created_at` | TIMESTAMPTZ |  | Yes | When it was proposed |
| `applied_at` | TIMESTAMPTZ |  | No | When it was applied |
| `expires_at` | TIMESTAMPTZ |  | No | When it stops. Empty until it is applied |

**Rules**

- The model or the fallback proposes one action per incident. A person can add more.
- A temporary block or a rate limit must have a duration of at most one day.
- A rate limit must also have a rate.

### `approvals`

A request for a person to decide about an action.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `action_id` | UUID | FK → `actions` | Yes | Action that waits for the decision |
| `requested_at` | TIMESTAMPTZ |  | Yes | When the request was made |
| `expires_at` | TIMESTAMPTZ |  | Yes | Deadline: 24 hours after the request |
| `decision` | `approval_decision` |  | No | approved, rejected or expired. Empty means still waiting |
| `decided_by` | UUID | FK → `users` | No | User who decided. Empty if the request expired |
| `decided_at` | TIMESTAMPTZ |  | No | When it was decided or expired |

**Rules**

- One request per action.
- A request that expired names no user.

### `blocks`

A block or rate limit that the SDK applies.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site where it applies |
| `action_id` | UUID | FK → `actions` | Yes | Action that created it |
| `kind` | `block_kind` |  | Yes | block stops the visitor, limit slows the visitor down |
| `ip_range` | CIDR |  | Yes | Blocked address or range of addresses |
| `rate_limit_rpm` | INTEGER |  | No | Allowed requests per minute, for a limit |
| `state` | TEXT |  | Yes | active, expired or undone |
| `created_at` | TIMESTAMPTZ |  | Yes | When it started |
| `until` | TIMESTAMPTZ |  | Yes | When it ends. Every block must have an end |

**Rules**

- One block per action, and every block must have an end time.
- A mistyped range such as `10.0.0.1/24` is refused.

### `allowlist`

Addresses that must never be blocked. It always wins over a block.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `site_id` | UUID | FK → `sites` | Yes | Site where it applies |
| `ip_range` | CIDR |  | Yes | Allowed address or range of addresses |
| `note` | TEXT |  | No | Why it is allowed, such as office network |
| `created_at` | TIMESTAMPTZ |  | Yes | When it was added |

**Rule**

- One row per site and range.

### `agent_calls`

Record of each time the agent decided about an incident.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `incident_id` | UUID | FK → `incidents` | Yes | Incident that it decided about |
| `provider` | TEXT |  | Yes | Company that runs the model, or none |
| `model` | TEXT |  | Yes | Name of the model, or none |
| `prompt_version` | TEXT |  | Yes | Version of the instructions |
| `used_fallback` | BOOLEAN |  | Yes | True if the fixed rules decided and not the model |
| `validator_result` | `validator_result` |  | Yes | Whether the answer passed the checks |
| `validator_reason` | TEXT |  | No | Why the answer was changed or rejected |
| `severity_agreed` | BOOLEAN |  | No | Whether the model agreed with the severity. Recorded only, never used |
| `latency_ms` | INTEGER |  | No | Time to answer in milliseconds |
| `prompt_tokens` | INTEGER |  | No | Size of the question in tokens |
| `completion_tokens` | INTEGER |  | No | Size of the answer in tokens |
| `cost_usd` | NUMERIC(10,6) |  | No | Cost in US dollars |
| `created_at` | TIMESTAMPTZ |  | Yes | When it happened |

## Delivery and record

### `notifications`

A message to one member about one incident.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `incident_id` | UUID | FK → `incidents` | Yes | Incident that the message is about |
| `user_id` | UUID | FK → `memberships` | Yes | Member who receives it |
| `channel` | `notification_channel` |  | Yes | email or push |
| `severity` | `severity` |  | Yes | Severity that the message announces |
| `status` | TEXT |  | Yes | queued, sending, sent, failed or undeliverable |
| `created_at` | TIMESTAMPTZ |  | Yes | When it was queued |
| `sent_at` | TIMESTAMPTZ |  | No | When it was sent |

**Rule**

- One message per incident, member, channel and severity. A repeat is not sent twice, but a rise in severity is.

### `devices`

A phone or browser that can receive push messages.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK | Yes | Organization that owns the row |
| `user_id` | UUID | FK → `memberships` | Yes | Member who owns the device |
| `endpoint` | TEXT |  | Yes | Address of the push service for this device |
| `created_at` | TIMESTAMPTZ |  | Yes | When the device was added |
| `revoked_at` | TIMESTAMPTZ |  | No | When push was turned off. The row is kept |

**Rule**

- One row per organization and device.

### `audit_log`

Permanent record of every enforcement step. Rows cannot be changed or deleted.

| Column | Type | Key | Required | Description |
|---|---|---|---|---|
| `id` | UUID | PK | Yes | Unique id |
| `org_id` | UUID | FK → `orgs` | Yes | Organization that the record is about |
| `actor_type` | `actor_type` |  | Yes | Who acted: user, agent or system |
| `actor_id` | UUID |  | No | Id of the user, if a user acted. Not a foreign key, so it stays if the user is deleted |
| `event` | TEXT |  | Yes | What happened, such as action.applied |
| `entity_type` | TEXT |  | Yes | Kind of record that changed, such as action |
| `entity_id` | UUID |  | Yes | Id of the record that changed |
| `reason` | TEXT |  | No | Reason in plain words, up to 2,000 characters |
| `before` | JSONB |  | No | Values before the change |
| `after` | JSONB |  | No | Values after the change |
| `created_at` | TIMESTAMPTZ |  | Yes | When it happened |

**Rule**

- Rows can be added, but never changed or deleted.
