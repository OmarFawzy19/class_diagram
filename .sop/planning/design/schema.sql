-- Sentry Loop: proposed database schema
--
-- Status:  design proposal, December 2026. No product code exists yet.
-- Tested:  PostgreSQL 16 (see schema-test.sql). It needs version 15 or later.
-- Run as:  a superuser, on an empty database:  psql -v ON_ERROR_STOP=1 -f schema.sql
--
-- Contents: 1 Roles, 2 Types, 3 Tables, 4 Indexes, 5 Tenant isolation,
--           6 Audit log protection, 7 Lookups before sign-in, 8 Permissions

-- ---------------------------------------------------------------------------
-- 1. Roles
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app_owner')   THEN CREATE ROLE app_owner   LOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app_rw')      THEN CREATE ROLE app_rw      LOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app_worker')  THEN CREATE ROLE app_worker  LOGIN BYPASSRLS; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'auth_lookup') THEN CREATE ROLE auth_lookup NOLOGIN BYPASSRLS; END IF;
END $$;

CREATE EXTENSION IF NOT EXISTS citext;
GRANT USAGE, CREATE ON SCHEMA public TO app_owner;
GRANT USAGE ON SCHEMA public TO app_rw, app_worker, auth_lookup;

SET ROLE app_owner;

-- ---------------------------------------------------------------------------
-- 2. Types
-- ---------------------------------------------------------------------------
CREATE TYPE severity             AS ENUM ('low', 'medium', 'high', 'critical');
CREATE TYPE site_mode            AS ENUM ('monitor', 'enforce');
CREATE TYPE action_kind          AS ENUM ('alert', 'temp_block', 'rate_limit', 'request_approval');
CREATE TYPE action_state         AS ENUM ('proposed', 'awaiting_approval', 'applied', 'expired', 'undone', 'rejected', 'failed');
CREATE TYPE action_source        AS ENUM ('agent', 'fallback', 'human');
CREATE TYPE approval_decision    AS ENUM ('approved', 'rejected', 'expired');
CREATE TYPE block_kind           AS ENUM ('block', 'limit');
CREATE TYPE finding_source       AS ENUM ('code', 'dep', 'audit');
CREATE TYPE finding_status       AS ENUM ('open', 'fixed', 'ignored');
CREATE TYPE scan_status          AS ENUM ('queued', 'running', 'done', 'failed', 'timeout');
CREATE TYPE membership_role      AS ENUM ('owner', 'member');
CREATE TYPE notification_channel AS ENUM ('email', 'push');
CREATE TYPE actor_type           AS ENUM ('user', 'agent', 'system');
CREATE TYPE validator_result     AS ENUM ('accepted', 'downgraded', 'rejected_schema', 'rejected_policy');

CREATE DOMAIN attack_class AS text
  CONSTRAINT attack_class_known CHECK (VALUE IN
    ('sqli', 'xss', 'path_traversal', 'cmdi', 'scanner', 'brute_force', 'rate_abuse', 'manual'));

-- ---------------------------------------------------------------------------
-- 3. Tables
-- ---------------------------------------------------------------------------

-- Tenancy -------------------------------------------------------------------

CREATE TABLE orgs (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  name        text        NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE  orgs            IS 'A customer: the team or company that uses Sentry Loop.';
COMMENT ON COLUMN orgs.id         IS 'Unique id';
COMMENT ON COLUMN orgs.name       IS 'Name of the organization';
COMMENT ON COLUMN orgs.created_at IS 'When the organization was created';

CREATE TABLE users (
  id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  email          citext      NOT NULL UNIQUE,
  name           text,
  password_hash  text,
  failed_logins  integer     NOT NULL DEFAULT 0 CHECK (failed_logins >= 0),
  locked_until   timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE  users               IS 'A person who can sign in. One person can belong to several organizations.';
COMMENT ON COLUMN users.id            IS 'Unique id';
COMMENT ON COLUMN users.email         IS 'Sign-in address. Capital and small letters count as the same';
COMMENT ON COLUMN users.name          IS 'Name shown to the team';
COMMENT ON COLUMN users.password_hash IS 'Password hash (argon2id). Empty until an invited person sets a password';
COMMENT ON COLUMN users.failed_logins IS 'Failed sign-ins in a row';
COMMENT ON COLUMN users.locked_until  IS 'End of the temporary lock after too many failed sign-ins';
COMMENT ON COLUMN users.created_at    IS 'When the user was added';

CREATE TABLE memberships (
  org_id       uuid            NOT NULL REFERENCES orgs (id)  ON DELETE CASCADE,
  user_id      uuid            NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  role         membership_role NOT NULL DEFAULT 'member',
  invited_at   timestamptz     NOT NULL DEFAULT now(),
  accepted_at  timestamptz,
  PRIMARY KEY (org_id, user_id)
);
COMMENT ON TABLE  memberships             IS 'Connects a user to an organization and gives the user a role.';
COMMENT ON COLUMN memberships.org_id      IS 'The organization';
COMMENT ON COLUMN memberships.user_id     IS 'The user';
COMMENT ON COLUMN memberships.role        IS 'owner or member';
COMMENT ON COLUMN memberships.invited_at  IS 'When the invitation was sent';
COMMENT ON COLUMN memberships.accepted_at IS 'When the user accepted. Empty means invited only';

CREATE TABLE sites (
  id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id         uuid        NOT NULL REFERENCES orgs (id) ON DELETE CASCADE,
  name           text        NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
  mode           site_mode   NOT NULL DEFAULT 'monitor',
  monitor_until  timestamptz NOT NULL DEFAULT now() + interval '7 days',
  last_seen_at   timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sites_org_id_id_key    UNIQUE (org_id, id),
  CONSTRAINT sites_no_early_enforce CHECK (mode = 'monitor' OR monitor_until <= now())
);
COMMENT ON TABLE  sites               IS 'One protected web application.';
COMMENT ON COLUMN sites.id            IS 'Unique id';
COMMENT ON COLUMN sites.org_id        IS 'Organization that owns the site';
COMMENT ON COLUMN sites.name          IS 'Name shown in the dashboard, up to 80 characters';
COMMENT ON COLUMN sites.mode          IS 'monitor only watches, enforce can also block';
COMMENT ON COLUMN sites.monitor_until IS 'End of the first 7 days, when a new site can only watch';
COMMENT ON COLUMN sites.last_seen_at  IS 'Last time the SDK sent data';
COMMENT ON COLUMN sites.created_at    IS 'When the site was added';

CREATE TABLE site_keys (
  id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id        uuid        NOT NULL,
  site_id       uuid        NOT NULL,
  prefix        text        NOT NULL UNIQUE CHECK (length(prefix) = 8),
  key_hash      text        NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  last_used_at  timestamptz,
  revoked_at    timestamptz,
  CONSTRAINT site_keys_tenant_fkey FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  site_keys              IS 'Secret keys that the SDK uses to send data for a site.';
COMMENT ON COLUMN site_keys.id           IS 'Unique id';
COMMENT ON COLUMN site_keys.org_id       IS 'Organization that owns the row';
COMMENT ON COLUMN site_keys.site_id      IS 'Site that the key belongs to';
COMMENT ON COLUMN site_keys.prefix       IS 'Public first part of the key, used to find it';
COMMENT ON COLUMN site_keys.key_hash     IS 'Hash of the key. The key itself is never stored';
COMMENT ON COLUMN site_keys.created_at   IS 'When the key was created';
COMMENT ON COLUMN site_keys.last_used_at IS 'Last time the key was used';
COMMENT ON COLUMN site_keys.revoked_at   IS 'When the key was turned off. Empty means it still works';

-- Runtime -------------------------------------------------------------------

CREATE TABLE events (
  site_id         uuid           NOT NULL,
  event_id        uuid           NOT NULL,
  org_id          uuid           NOT NULL,
  ts              timestamptz(3) NOT NULL,
  method          text           NOT NULL,
  path            text           NOT NULL,
  route           text           NOT NULL,
  status          smallint       NOT NULL CHECK (status BETWEEN 100 AND 599),
  duration_ms     integer        NOT NULL CHECK (duration_ms >= 0),
  content_length  bigint         CHECK (content_length >= 0),
  ip              inet           NOT NULL,
  query           jsonb          NOT NULL DEFAULT '{}',
  headers         jsonb          NOT NULL DEFAULT '{}',
  sdk             jsonb          NOT NULL,
  PRIMARY KEY (site_id, event_id),
  CONSTRAINT events_tenant_fkey FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  events                IS 'Metadata of one request to a protected site. Kept for 30 days.';
COMMENT ON COLUMN events.site_id        IS 'Site that received the request';
COMMENT ON COLUMN events.event_id       IS 'Id created by the SDK';
COMMENT ON COLUMN events.org_id         IS 'Organization that owns the row';
COMMENT ON COLUMN events.ts             IS 'Time of the request, to the millisecond';
COMMENT ON COLUMN events.method         IS 'HTTP method, such as GET';
COMMENT ON COLUMN events.path           IS 'Requested path, such as /api/users/42';
COMMENT ON COLUMN events.route          IS 'Route pattern, such as /api/users/:id';
COMMENT ON COLUMN events.status         IS 'HTTP status code of the response';
COMMENT ON COLUMN events.duration_ms    IS 'Response time in milliseconds';
COMMENT ON COLUMN events.content_length IS 'Content length in bytes, if known';
COMMENT ON COLUMN events.ip             IS 'IP address of the visitor';
COMMENT ON COLUMN events.query          IS 'Query parameters, with secret values removed';
COMMENT ON COLUMN events.headers        IS 'The seven allowed headers only';
COMMENT ON COLUMN events.sdk            IS 'Name and version of the SDK';

CREATE TABLE rules (
  id                 text         PRIMARY KEY,
  kind               text         NOT NULL CHECK (kind IN ('signature', 'window')),
  description        text         NOT NULL,
  attack_class       attack_class NOT NULL,
  severity           severity     NOT NULL,
  default_threshold  integer      CHECK (default_threshold > 0),
  CONSTRAINT rules_threshold_for_windows CHECK ((kind = 'window') = (default_threshold IS NOT NULL))
);
COMMENT ON TABLE  rules                   IS 'The signature rules and sliding windows of the detector. Shared by all customers.';
COMMENT ON COLUMN rules.id                IS 'Short unique name, such as nullbyte-in-path';
COMMENT ON COLUMN rules.kind              IS 'signature or window';
COMMENT ON COLUMN rules.description       IS 'What the rule looks for, in plain words';
COMMENT ON COLUMN rules.attack_class      IS 'Type of attack that the rule points to';
COMMENT ON COLUMN rules.severity          IS 'How serious a match is';
COMMENT ON COLUMN rules.default_threshold IS 'Normal limit of a window. Empty for a signature rule';

CREATE TABLE detections (
  id             uuid           PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id         uuid           NOT NULL,
  site_id        uuid           NOT NULL,
  detection_id   uuid           NOT NULL,
  event_id       uuid,
  rule_id        text           NOT NULL REFERENCES rules (id),
  attack_class   attack_class   NOT NULL,
  severity       severity       NOT NULL,
  mode           site_mode      NOT NULL,
  matched_field  text,
  excerpt        text           CHECK (length(excerpt) <= 200),
  ts             timestamptz(3) NOT NULL,
  source_ip      inet           NOT NULL,
  route          text,
  UNIQUE (site_id, detection_id),
  UNIQUE (org_id, id),
  CONSTRAINT detections_tenant_fkey FOREIGN KEY (org_id, site_id)   REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT detections_event_fkey  FOREIGN KEY (site_id, event_id) REFERENCES events (site_id, event_id) ON DELETE SET NULL (event_id)
);
COMMENT ON TABLE  detections               IS 'One rule that matched one event. An observation, not proof of an attack. Kept for 90 days.';
COMMENT ON COLUMN detections.id            IS 'Unique id';
COMMENT ON COLUMN detections.org_id        IS 'Organization that owns the row';
COMMENT ON COLUMN detections.site_id       IS 'Site where the rule matched';
COMMENT ON COLUMN detections.detection_id  IS 'Id made from the event, rule and field, so a repeated message gives the same id';
COMMENT ON COLUMN detections.event_id      IS 'Event that matched. Emptied when the event is deleted';
COMMENT ON COLUMN detections.rule_id       IS 'Rule or window that matched';
COMMENT ON COLUMN detections.attack_class  IS 'Type of attack, copied from the rule';
COMMENT ON COLUMN detections.severity      IS 'How serious the match is, copied from the rule';
COMMENT ON COLUMN detections.mode          IS 'Mode of the rule for this site at that time';
COMMENT ON COLUMN detections.matched_field IS 'Where it matched, such as query_value:id';
COMMENT ON COLUMN detections.excerpt       IS 'Short part of the text that matched, up to 200 characters';
COMMENT ON COLUMN detections.ts            IS 'Time of the request, copied from the event';
COMMENT ON COLUMN detections.source_ip     IS 'IP address, copied from the event';
COMMENT ON COLUMN detections.route         IS 'Route pattern, copied from the event. Empty for a window';

CREATE TABLE rule_settings (
  site_id     uuid        NOT NULL,
  rule_id     text        NOT NULL REFERENCES rules (id) ON DELETE CASCADE,
  org_id      uuid        NOT NULL,
  enabled     boolean,
  mode        site_mode,
  threshold   integer     CHECK (threshold > 0),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (site_id, rule_id),
  CONSTRAINT rule_settings_tenant_fkey FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  rule_settings            IS 'Changes that one site makes to one rule. An empty value keeps the default.';
COMMENT ON COLUMN rule_settings.site_id    IS 'Site that changes the rule';
COMMENT ON COLUMN rule_settings.rule_id    IS 'Rule or window that is changed';
COMMENT ON COLUMN rule_settings.org_id     IS 'Organization that owns the row';
COMMENT ON COLUMN rule_settings.enabled    IS 'Turns the rule on or off';
COMMENT ON COLUMN rule_settings.mode       IS 'Mode for this rule. It can be weaker than the site mode, never stronger';
COMMENT ON COLUMN rule_settings.threshold  IS 'Different limit for a window';
COMMENT ON COLUMN rule_settings.updated_at IS 'Last change';

-- Static analysis -----------------------------------------------------------

CREATE TABLE repos (
  id               uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id           uuid        NOT NULL,
  site_id          uuid        NOT NULL,
  installation_id  bigint      NOT NULL,
  full_name        text        NOT NULL CHECK (full_name ~ '^[^/\s]+/[^/\s]+$'),
  connected_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (installation_id, full_name),
  UNIQUE (site_id, id),
  CONSTRAINT repos_tenant_fkey FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  repos                 IS 'A GitHub repository connected to a site.';
COMMENT ON COLUMN repos.id              IS 'Unique id';
COMMENT ON COLUMN repos.org_id          IS 'Organization that owns the row';
COMMENT ON COLUMN repos.site_id         IS 'Site that runs this code';
COMMENT ON COLUMN repos.installation_id IS 'Id that GitHub gives to the installed app';
COMMENT ON COLUMN repos.full_name       IS 'Repository name, written as owner/repo';
COMMENT ON COLUMN repos.connected_at    IS 'When the repository was connected';

CREATE TABLE scans (
  id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id         uuid        NOT NULL,
  site_id        uuid        NOT NULL,
  repo_id        uuid        NOT NULL,
  sha            text        NOT NULL CHECK (sha ~ '^[0-9a-f]{40}$'),
  status         scan_status NOT NULL DEFAULT 'queued',
  files_scanned  integer     CHECK (files_scanned >= 0),
  error          text,
  queued_at      timestamptz NOT NULL DEFAULT now(),
  started_at     timestamptz,
  finished_at    timestamptz,
  UNIQUE (repo_id, sha),
  UNIQUE (site_id, id),
  CONSTRAINT scans_finish_time  CHECK ((status IN ('done', 'failed', 'timeout')) = (finished_at IS NOT NULL)),
  CONSTRAINT scans_error_reason CHECK (status NOT IN ('failed', 'timeout') OR error IS NOT NULL),
  CONSTRAINT scans_tenant_fkey  FOREIGN KEY (org_id, site_id)  REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT scans_repo_fkey    FOREIGN KEY (site_id, repo_id) REFERENCES repos (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  scans               IS 'One scan of one commit.';
COMMENT ON COLUMN scans.id            IS 'Unique id';
COMMENT ON COLUMN scans.org_id        IS 'Organization that owns the row';
COMMENT ON COLUMN scans.site_id       IS 'Site of the repository';
COMMENT ON COLUMN scans.repo_id       IS 'Repository that is scanned';
COMMENT ON COLUMN scans.sha           IS 'Commit id: 40 hexadecimal characters';
COMMENT ON COLUMN scans.status        IS 'Progress of the scan';
COMMENT ON COLUMN scans.files_scanned IS 'Number of files that were read';
COMMENT ON COLUMN scans.error         IS 'Why the scan failed or timed out';
COMMENT ON COLUMN scans.queued_at     IS 'When the scan was requested';
COMMENT ON COLUMN scans.started_at    IS 'When the scan started';
COMMENT ON COLUMN scans.finished_at   IS 'When the scan ended';

CREATE TABLE code_findings (
  id                uuid           PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id            uuid           NOT NULL,
  site_id           uuid           NOT NULL,
  scan_id           uuid           NOT NULL,
  check_name        text           NOT NULL,
  file_path         text           NOT NULL,
  line              integer        NOT NULL CHECK (line > 0),
  route             text,
  attack_class      attack_class,
  severity          severity       NOT NULL,
  status            finding_status NOT NULL DEFAULT 'open',
  snippet_redacted  text,
  created_at        timestamptz    NOT NULL DEFAULT now(),
  updated_at        timestamptz    NOT NULL DEFAULT now(),
  UNIQUE (scan_id, check_name, file_path, line),
  UNIQUE (site_id, id),
  CONSTRAINT code_findings_tenant_fkey FOREIGN KEY (org_id, site_id)  REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT code_findings_scan_fkey   FOREIGN KEY (site_id, scan_id) REFERENCES scans (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  code_findings                  IS 'A weakness that a scan found in the source code.';
COMMENT ON COLUMN code_findings.id               IS 'Unique id';
COMMENT ON COLUMN code_findings.org_id           IS 'Organization that owns the row';
COMMENT ON COLUMN code_findings.site_id          IS 'Site that has the weakness';
COMMENT ON COLUMN code_findings.scan_id          IS 'Scan that found it';
COMMENT ON COLUMN code_findings.check_name       IS 'Name of the check, such as sl-js-sql-from-request';
COMMENT ON COLUMN code_findings.file_path        IS 'File that contains the weakness';
COMMENT ON COLUMN code_findings.line             IS 'Line number in the file';
COMMENT ON COLUMN code_findings.route            IS 'Route that runs this code, such as /api/orders/:id. Empty if unknown';
COMMENT ON COLUMN code_findings.attack_class     IS 'Type of attack that it allows. Empty if unknown';
COMMENT ON COLUMN code_findings.severity         IS 'How serious it is';
COMMENT ON COLUMN code_findings.status           IS 'open, fixed or ignored';
COMMENT ON COLUMN code_findings.snippet_redacted IS 'Short piece of the code, with secrets removed';
COMMENT ON COLUMN code_findings.created_at       IS 'When it was found';
COMMENT ON COLUMN code_findings.updated_at       IS 'Last change';

CREATE TABLE advisories (
  id            text         PRIMARY KEY,
  summary       text         NOT NULL,
  severity      severity,
  attack_class  attack_class,
  cwe_ids       integer[]    NOT NULL DEFAULT '{}',
  withdrawn_at  timestamptz,
  fetched_at    timestamptz  NOT NULL DEFAULT now()
);
COMMENT ON TABLE  advisories              IS 'A published warning about a weak package version. Shared by all customers.';
COMMENT ON COLUMN advisories.id           IS 'Public id of the warning, such as GHSA-0001';
COMMENT ON COLUMN advisories.summary      IS 'Short description';
COMMENT ON COLUMN advisories.severity     IS 'How serious it is. Empty if the source does not say';
COMMENT ON COLUMN advisories.attack_class IS 'Type of attack, worked out from the CWE numbers. Empty if none fits';
COMMENT ON COLUMN advisories.cwe_ids      IS 'CWE numbers from the source';
COMMENT ON COLUMN advisories.withdrawn_at IS 'When the source took the warning back';
COMMENT ON COLUMN advisories.fetched_at   IS 'When it was last read from the source';

CREATE TABLE dep_findings (
  id           uuid           PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id       uuid           NOT NULL,
  site_id      uuid           NOT NULL,
  repo_id      uuid           NOT NULL,
  advisory_id  text           NOT NULL REFERENCES advisories (id),
  ecosystem    text           NOT NULL CHECK (ecosystem IN ('npm', 'PyPI')),
  package      text           NOT NULL,
  version      text           NOT NULL,
  status       finding_status NOT NULL DEFAULT 'open',
  created_at   timestamptz    NOT NULL DEFAULT now(),
  updated_at   timestamptz    NOT NULL DEFAULT now(),
  UNIQUE (repo_id, ecosystem, package, advisory_id),
  UNIQUE (site_id, id),
  CONSTRAINT dep_findings_tenant_fkey FOREIGN KEY (org_id, site_id)  REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT dep_findings_repo_fkey   FOREIGN KEY (site_id, repo_id) REFERENCES repos (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  dep_findings             IS 'A package in the repository that has a published warning.';
COMMENT ON COLUMN dep_findings.id          IS 'Unique id';
COMMENT ON COLUMN dep_findings.org_id      IS 'Organization that owns the row';
COMMENT ON COLUMN dep_findings.site_id     IS 'Site that uses the package';
COMMENT ON COLUMN dep_findings.repo_id     IS 'Repository that uses the package';
COMMENT ON COLUMN dep_findings.advisory_id IS 'Warning that applies. It also gives the severity and attack class';
COMMENT ON COLUMN dep_findings.ecosystem   IS 'Package source: npm or PyPI';
COMMENT ON COLUMN dep_findings.package     IS 'Package name';
COMMENT ON COLUMN dep_findings.version     IS 'Installed version';
COMMENT ON COLUMN dep_findings.status      IS 'open, fixed or ignored';
COMMENT ON COLUMN dep_findings.created_at  IS 'When it was found';
COMMENT ON COLUMN dep_findings.updated_at  IS 'Last change, such as a new version';

CREATE TABLE domain_verifications (
  id               uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id           uuid        NOT NULL,
  site_id          uuid        NOT NULL,
  domain           text        NOT NULL CHECK (domain = lower(domain)),
  token            text        NOT NULL,
  verified_at      timestamptz,
  last_checked_at  timestamptz,
  last_result      text        CHECK (last_result IN ('matched', 'not_matched', 'unknown')),
  created_at       timestamptz NOT NULL DEFAULT now(),
  UNIQUE (site_id, domain),
  UNIQUE (site_id, id),
  CONSTRAINT domain_verifications_tenant_fkey FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  domain_verifications                 IS 'Proof that the customer owns a domain. Needed before any check of that domain.';
COMMENT ON COLUMN domain_verifications.id              IS 'Unique id';
COMMENT ON COLUMN domain_verifications.org_id          IS 'Organization that owns the row';
COMMENT ON COLUMN domain_verifications.site_id         IS 'Site that uses the domain';
COMMENT ON COLUMN domain_verifications.domain          IS 'Domain name in small letters';
COMMENT ON COLUMN domain_verifications.token           IS 'Code that the customer publishes in DNS';
COMMENT ON COLUMN domain_verifications.verified_at     IS 'When ownership was proved. Empty means not proved';
COMMENT ON COLUMN domain_verifications.last_checked_at IS 'Last DNS check';
COMMENT ON COLUMN domain_verifications.last_result     IS 'Result of the last check: matched, not_matched or unknown';
COMMENT ON COLUMN domain_verifications.created_at      IS 'When the customer asked for verification';

CREATE TABLE audit_findings (
  id               uuid           PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id           uuid           NOT NULL,
  site_id          uuid           NOT NULL,
  verification_id  uuid           NOT NULL,
  check_name       text           NOT NULL,
  detail           text,
  attack_class     attack_class,
  severity         severity,
  status           finding_status NOT NULL DEFAULT 'open',
  observed_at      timestamptz    NOT NULL DEFAULT now(),
  UNIQUE (verification_id, check_name),
  UNIQUE (site_id, id),
  CONSTRAINT audit_findings_tenant_fkey       FOREIGN KEY (org_id, site_id)          REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT audit_findings_verification_fkey FOREIGN KEY (site_id, verification_id) REFERENCES domain_verifications (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  audit_findings                 IS 'A weakness seen from outside on a verified domain, such as a missing security header.';
COMMENT ON COLUMN audit_findings.id              IS 'Unique id';
COMMENT ON COLUMN audit_findings.org_id          IS 'Organization that owns the row';
COMMENT ON COLUMN audit_findings.site_id         IS 'Site that has the weakness';
COMMENT ON COLUMN audit_findings.verification_id IS 'Proof of ownership that allowed the check';
COMMENT ON COLUMN audit_findings.check_name      IS 'Name of the check';
COMMENT ON COLUMN audit_findings.detail          IS 'What was seen';
COMMENT ON COLUMN audit_findings.attack_class    IS 'Type of attack that it allows. Empty if unknown';
COMMENT ON COLUMN audit_findings.severity        IS 'How serious it is. Empty if not rated';
COMMENT ON COLUMN audit_findings.status          IS 'open, fixed or ignored';
COMMENT ON COLUMN audit_findings.observed_at     IS 'Last time it was seen';

-- Correlation ---------------------------------------------------------------

CREATE TABLE findings_index (
  id                uuid           PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id            uuid           NOT NULL,
  site_id           uuid           NOT NULL,
  source            finding_source NOT NULL,
  code_finding_id   uuid           UNIQUE,
  dep_finding_id    uuid           UNIQUE,
  audit_finding_id  uuid           UNIQUE,
  attack_class      attack_class   NOT NULL,
  severity          severity       NOT NULL,
  route             text,
  package           text,
  status            finding_status NOT NULL,
  first_seen_at     timestamptz    NOT NULL,
  last_seen_at      timestamptz    NOT NULL,
  UNIQUE (site_id, id),
  CONSTRAINT findings_index_one_source CHECK (
        (source = 'code')  = (code_finding_id  IS NOT NULL)
    AND (source = 'dep')   = (dep_finding_id   IS NOT NULL)
    AND (source = 'audit') = (audit_finding_id IS NOT NULL)),
  CONSTRAINT findings_index_times_ordered CHECK (last_seen_at >= first_seen_at),
  CONSTRAINT findings_index_tenant_fkey FOREIGN KEY (org_id, site_id)           REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT findings_index_code_fkey   FOREIGN KEY (site_id, code_finding_id)  REFERENCES code_findings (site_id, id)  ON DELETE CASCADE,
  CONSTRAINT findings_index_dep_fkey    FOREIGN KEY (site_id, dep_finding_id)   REFERENCES dep_findings (site_id, id)   ON DELETE CASCADE,
  CONSTRAINT findings_index_audit_fkey  FOREIGN KEY (site_id, audit_finding_id) REFERENCES audit_findings (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  findings_index                  IS 'One list of all findings, so an incident can be matched to a weakness with one search.';
COMMENT ON COLUMN findings_index.id               IS 'Unique id. It never changes';
COMMENT ON COLUMN findings_index.org_id           IS 'Organization that owns the row';
COMMENT ON COLUMN findings_index.site_id          IS 'Site that has the weakness';
COMMENT ON COLUMN findings_index.source           IS 'Where the finding comes from: code, dep or audit';
COMMENT ON COLUMN findings_index.code_finding_id  IS 'The code finding, if the source is code';
COMMENT ON COLUMN findings_index.dep_finding_id   IS 'The dependency finding, if the source is dep';
COMMENT ON COLUMN findings_index.audit_finding_id IS 'The audit finding, if the source is audit';
COMMENT ON COLUMN findings_index.attack_class     IS 'Type of attack. Used to match incidents';
COMMENT ON COLUMN findings_index.severity         IS 'How serious it is. low if nobody rated it';
COMMENT ON COLUMN findings_index.route            IS 'Route with the weakness. Empty means the whole site';
COMMENT ON COLUMN findings_index.package          IS 'Package name, for a dependency finding';
COMMENT ON COLUMN findings_index.status           IS 'open, fixed or ignored';
COMMENT ON COLUMN findings_index.first_seen_at    IS 'First time it was found';
COMMENT ON COLUMN findings_index.last_seen_at     IS 'Last time it was found';

-- Runtime, continued: incidents point to findings_index -----------------------

CREATE TABLE incidents (
  id                     uuid         PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id                 uuid         NOT NULL,
  site_id                uuid         NOT NULL,
  incident_id            uuid         NOT NULL DEFAULT gen_random_uuid(),
  source_ip              inet         NOT NULL,
  attack_class           attack_class NOT NULL,
  severity               severity     NOT NULL,
  detection_count        integer      NOT NULL DEFAULT 1 CHECK (detection_count > 0),
  correlated             boolean      NOT NULL DEFAULT false,
  correlated_finding_id  uuid,
  opened_at              timestamptz  NOT NULL DEFAULT now(),
  last_seen_at           timestamptz  NOT NULL DEFAULT now(),
  closed_at              timestamptz,
  UNIQUE (site_id, incident_id),
  UNIQUE (site_id, id),
  UNIQUE (org_id, id),
  CONSTRAINT incidents_times_ordered   CHECK (last_seen_at >= opened_at AND closed_at >= opened_at),
  CONSTRAINT incidents_correlated_flag CHECK (correlated OR correlated_finding_id IS NULL),
  CONSTRAINT incidents_tenant_fkey  FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT incidents_finding_fkey FOREIGN KEY (site_id, correlated_finding_id) REFERENCES findings_index (site_id, id) ON DELETE SET NULL (correlated_finding_id)
);
COMMENT ON TABLE  incidents                       IS 'Detections grouped by site, IP address and attack class. Not proof that an attack worked.';
COMMENT ON COLUMN incidents.id                    IS 'Unique id, used inside the database';
COMMENT ON COLUMN incidents.org_id                IS 'Organization that owns the row';
COMMENT ON COLUMN incidents.site_id               IS 'Site that was targeted';
COMMENT ON COLUMN incidents.incident_id           IS 'Id used in links and messages';
COMMENT ON COLUMN incidents.source_ip             IS 'IP address that sent the requests';
COMMENT ON COLUMN incidents.attack_class          IS 'Type of attack';
COMMENT ON COLUMN incidents.severity              IS 'Highest severity so far. It never goes down';
COMMENT ON COLUMN incidents.detection_count       IS 'Number of detections. It stays correct after old detections are deleted';
COMMENT ON COLUMN incidents.correlated            IS 'True if it matched a known weakness. It stays true';
COMMENT ON COLUMN incidents.correlated_finding_id IS 'The matching weakness. Emptied if the finding is deleted';
COMMENT ON COLUMN incidents.opened_at             IS 'First detection';
COMMENT ON COLUMN incidents.last_seen_at          IS 'Latest detection';
COMMENT ON COLUMN incidents.closed_at             IS 'When it was closed. Empty means open';

CREATE TABLE incident_detections (
  detection_id  uuid        PRIMARY KEY,
  incident_id   uuid        NOT NULL,
  org_id        uuid        NOT NULL,
  added_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT incident_detections_detection_fkey FOREIGN KEY (org_id, detection_id) REFERENCES detections (org_id, id) ON DELETE CASCADE,
  CONSTRAINT incident_detections_incident_fkey  FOREIGN KEY (org_id, incident_id)  REFERENCES incidents (org_id, id)  ON DELETE CASCADE
);
COMMENT ON TABLE  incident_detections              IS 'Puts each detection in one incident, and never counts it twice.';
COMMENT ON COLUMN incident_detections.detection_id IS 'The detection';
COMMENT ON COLUMN incident_detections.incident_id  IS 'The incident that it belongs to';
COMMENT ON COLUMN incident_detections.org_id       IS 'Organization that owns the row';
COMMENT ON COLUMN incident_detections.added_at     IS 'When it was added';

-- Enforcement ---------------------------------------------------------------

CREATE TABLE actions (
  id                uuid          PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id            uuid          NOT NULL,
  site_id           uuid          NOT NULL,
  incident_id       uuid          NOT NULL,
  kind              action_kind   NOT NULL,
  state             action_state  NOT NULL DEFAULT 'proposed',
  source            action_source NOT NULL,
  target            text          NOT NULL,
  reason_code       attack_class  NOT NULL,
  explanation       text          NOT NULL,
  confidence        text          CHECK (confidence IN ('low', 'medium', 'high')),
  duration_minutes  integer       CHECK (duration_minutes BETWEEN 1 AND 1440),
  rate_limit_rpm    integer       CHECK (rate_limit_rpm > 0),
  created_at        timestamptz   NOT NULL DEFAULT now(),
  applied_at        timestamptz,
  expires_at        timestamptz,
  UNIQUE (site_id, id),
  UNIQUE (org_id, id),
  CONSTRAINT actions_duration_needed CHECK ((kind IN ('temp_block', 'rate_limit')) = (duration_minutes IS NOT NULL)),
  CONSTRAINT actions_rate_needed     CHECK ((kind = 'rate_limit') = (rate_limit_rpm IS NOT NULL)),
  CONSTRAINT actions_expiry_applied  CHECK (expires_at IS NULL OR applied_at IS NOT NULL),
  CONSTRAINT actions_tenant_fkey   FOREIGN KEY (org_id, site_id)      REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT actions_incident_fkey FOREIGN KEY (site_id, incident_id) REFERENCES incidents (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  actions                  IS 'What the agent proposes for an incident, and what happened to the proposal.';
COMMENT ON COLUMN actions.id               IS 'Unique id';
COMMENT ON COLUMN actions.org_id           IS 'Organization that owns the row';
COMMENT ON COLUMN actions.site_id          IS 'Site that the action protects';
COMMENT ON COLUMN actions.incident_id      IS 'Incident that the action answers';
COMMENT ON COLUMN actions.kind             IS 'alert, temp_block, rate_limit or request_approval';
COMMENT ON COLUMN actions.state            IS 'Where the action is in its life. It starts as proposed';
COMMENT ON COLUMN actions.source           IS 'Who proposed it: the model, the fallback or a person';
COMMENT ON COLUMN actions.target           IS 'IP address, or a route if nothing is blocked';
COMMENT ON COLUMN actions.reason_code      IS 'Type of attack, sent to the SDK as the reason';
COMMENT ON COLUMN actions.explanation      IS 'Reason in plain words, shown to the customer';
COMMENT ON COLUMN actions.confidence       IS 'low, medium or high';
COMMENT ON COLUMN actions.duration_minutes IS 'Length of a block or limit, up to 1,440 minutes (one day)';
COMMENT ON COLUMN actions.rate_limit_rpm   IS 'Allowed requests per minute, for a rate limit';
COMMENT ON COLUMN actions.created_at       IS 'When it was proposed';
COMMENT ON COLUMN actions.applied_at       IS 'When it was applied';
COMMENT ON COLUMN actions.expires_at       IS 'When it stops. Empty until it is applied';

CREATE TABLE approvals (
  id            uuid              PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id        uuid              NOT NULL,
  action_id     uuid              NOT NULL UNIQUE,
  requested_at  timestamptz       NOT NULL DEFAULT now(),
  expires_at    timestamptz       NOT NULL DEFAULT now() + interval '24 hours',
  decision      approval_decision,
  decided_by    uuid              REFERENCES users (id) ON DELETE SET NULL,
  decided_at    timestamptz,
  CONSTRAINT approvals_times_ordered CHECK (expires_at > requested_at),
  CONSTRAINT approvals_decision_time CHECK ((decision IS NULL) = (decided_at IS NULL)),
  CONSTRAINT approvals_decider       CHECK (decided_by IS NULL OR decision IN ('approved', 'rejected')),
  CONSTRAINT approvals_action_fkey FOREIGN KEY (org_id, action_id) REFERENCES actions (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  approvals              IS 'A request for a person to decide about an action.';
COMMENT ON COLUMN approvals.id           IS 'Unique id';
COMMENT ON COLUMN approvals.org_id       IS 'Organization that owns the row';
COMMENT ON COLUMN approvals.action_id    IS 'Action that waits for the decision';
COMMENT ON COLUMN approvals.requested_at IS 'When the request was made';
COMMENT ON COLUMN approvals.expires_at   IS 'Deadline: 24 hours after the request';
COMMENT ON COLUMN approvals.decision     IS 'approved, rejected or expired. Empty means still waiting';
COMMENT ON COLUMN approvals.decided_by   IS 'User who decided. Empty if the request expired';
COMMENT ON COLUMN approvals.decided_at   IS 'When it was decided or expired';

CREATE TABLE blocks (
  id              uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id          uuid        NOT NULL,
  site_id         uuid        NOT NULL,
  action_id       uuid        NOT NULL UNIQUE,
  kind            block_kind  NOT NULL,
  ip_range        cidr        NOT NULL,
  rate_limit_rpm  integer     CHECK (rate_limit_rpm > 0),
  state           text        NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'expired', 'undone')),
  created_at      timestamptz NOT NULL DEFAULT now(),
  until           timestamptz NOT NULL,
  CONSTRAINT blocks_rate_needed   CHECK ((kind = 'limit') = (rate_limit_rpm IS NOT NULL)),
  CONSTRAINT blocks_times_ordered CHECK (until > created_at),
  CONSTRAINT blocks_tenant_fkey FOREIGN KEY (org_id, site_id)    REFERENCES sites (org_id, id) ON DELETE CASCADE,
  CONSTRAINT blocks_action_fkey FOREIGN KEY (site_id, action_id) REFERENCES actions (site_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  blocks                IS 'A block or rate limit that the SDK applies.';
COMMENT ON COLUMN blocks.id             IS 'Unique id';
COMMENT ON COLUMN blocks.org_id         IS 'Organization that owns the row';
COMMENT ON COLUMN blocks.site_id        IS 'Site where it applies';
COMMENT ON COLUMN blocks.action_id      IS 'Action that created it';
COMMENT ON COLUMN blocks.kind           IS 'block stops the visitor, limit slows the visitor down';
COMMENT ON COLUMN blocks.ip_range       IS 'Blocked address or range of addresses';
COMMENT ON COLUMN blocks.rate_limit_rpm IS 'Allowed requests per minute, for a limit';
COMMENT ON COLUMN blocks.state          IS 'active, expired or undone';
COMMENT ON COLUMN blocks.created_at     IS 'When it started';
COMMENT ON COLUMN blocks.until          IS 'When it ends. Every block must have an end';

CREATE TABLE allowlist (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id      uuid        NOT NULL,
  site_id     uuid        NOT NULL,
  ip_range    cidr        NOT NULL,
  note        text,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (site_id, ip_range),
  CONSTRAINT allowlist_tenant_fkey FOREIGN KEY (org_id, site_id) REFERENCES sites (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  allowlist            IS 'Addresses that must never be blocked. It always wins over a block.';
COMMENT ON COLUMN allowlist.id         IS 'Unique id';
COMMENT ON COLUMN allowlist.org_id     IS 'Organization that owns the row';
COMMENT ON COLUMN allowlist.site_id    IS 'Site where it applies';
COMMENT ON COLUMN allowlist.ip_range   IS 'Allowed address or range of addresses';
COMMENT ON COLUMN allowlist.note       IS 'Why it is allowed, such as office network';
COMMENT ON COLUMN allowlist.created_at IS 'When it was added';

CREATE TABLE agent_calls (
  id                 uuid             PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id             uuid             NOT NULL,
  incident_id        uuid             NOT NULL,
  provider           text             NOT NULL,
  model              text             NOT NULL,
  prompt_version     text             NOT NULL,
  used_fallback      boolean          NOT NULL,
  validator_result   validator_result NOT NULL,
  validator_reason   text,
  severity_agreed    boolean,
  latency_ms         integer          CHECK (latency_ms >= 0),
  prompt_tokens      integer          CHECK (prompt_tokens >= 0),
  completion_tokens  integer          CHECK (completion_tokens >= 0),
  cost_usd           numeric(10,6)    CHECK (cost_usd >= 0),
  created_at         timestamptz      NOT NULL DEFAULT now(),
  CONSTRAINT agent_calls_incident_fkey FOREIGN KEY (org_id, incident_id) REFERENCES incidents (org_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE  agent_calls                   IS 'Record of each time the agent decided about an incident.';
COMMENT ON COLUMN agent_calls.id                IS 'Unique id';
COMMENT ON COLUMN agent_calls.org_id            IS 'Organization that owns the row';
COMMENT ON COLUMN agent_calls.incident_id       IS 'Incident that it decided about';
COMMENT ON COLUMN agent_calls.provider          IS 'Company that runs the model, or none';
COMMENT ON COLUMN agent_calls.model             IS 'Name of the model, or none';
COMMENT ON COLUMN agent_calls.prompt_version    IS 'Version of the instructions';
COMMENT ON COLUMN agent_calls.used_fallback     IS 'True if the fixed rules decided and not the model';
COMMENT ON COLUMN agent_calls.validator_result  IS 'Whether the answer passed the checks';
COMMENT ON COLUMN agent_calls.validator_reason  IS 'Why the answer was changed or rejected';
COMMENT ON COLUMN agent_calls.severity_agreed   IS 'Whether the model agreed with the severity. Recorded only, never used';
COMMENT ON COLUMN agent_calls.latency_ms        IS 'Time to answer in milliseconds';
COMMENT ON COLUMN agent_calls.prompt_tokens     IS 'Size of the question in tokens';
COMMENT ON COLUMN agent_calls.completion_tokens IS 'Size of the answer in tokens';
COMMENT ON COLUMN agent_calls.cost_usd          IS 'Cost in US dollars';
COMMENT ON COLUMN agent_calls.created_at        IS 'When it happened';

-- Delivery and record -------------------------------------------------------

CREATE TABLE notifications (
  id           uuid                 PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id       uuid                 NOT NULL,
  incident_id  uuid                 NOT NULL,
  user_id      uuid                 NOT NULL,
  channel      notification_channel NOT NULL,
  severity     severity             NOT NULL,
  status       text                 NOT NULL DEFAULT 'queued'
                 CHECK (status IN ('queued', 'sending', 'sent', 'failed', 'undeliverable')),
  created_at   timestamptz          NOT NULL DEFAULT now(),
  sent_at      timestamptz,
  CONSTRAINT notifications_once_per_level UNIQUE (incident_id, user_id, channel, severity),
  CONSTRAINT notifications_sent_time      CHECK ((status = 'sent') = (sent_at IS NOT NULL)),
  CONSTRAINT notifications_incident_fkey FOREIGN KEY (org_id, incident_id) REFERENCES incidents (org_id, id) ON DELETE CASCADE,
  CONSTRAINT notifications_member_fkey   FOREIGN KEY (org_id, user_id)     REFERENCES memberships (org_id, user_id) ON DELETE CASCADE
);
COMMENT ON TABLE  notifications             IS 'A message to one member about one incident.';
COMMENT ON COLUMN notifications.id          IS 'Unique id';
COMMENT ON COLUMN notifications.org_id      IS 'Organization that owns the row';
COMMENT ON COLUMN notifications.incident_id IS 'Incident that the message is about';
COMMENT ON COLUMN notifications.user_id     IS 'Member who receives it';
COMMENT ON COLUMN notifications.channel     IS 'email or push';
COMMENT ON COLUMN notifications.severity    IS 'Severity that the message announces';
COMMENT ON COLUMN notifications.status      IS 'queued, sending, sent, failed or undeliverable';
COMMENT ON COLUMN notifications.created_at  IS 'When it was queued';
COMMENT ON COLUMN notifications.sent_at     IS 'When it was sent';

CREATE TABLE devices (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id      uuid        NOT NULL,
  user_id     uuid        NOT NULL,
  endpoint    text        NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  revoked_at  timestamptz,
  UNIQUE (org_id, endpoint),
  CONSTRAINT devices_member_fkey FOREIGN KEY (org_id, user_id) REFERENCES memberships (org_id, user_id) ON DELETE CASCADE
);
COMMENT ON TABLE  devices            IS 'A phone or browser that can receive push messages.';
COMMENT ON COLUMN devices.id         IS 'Unique id';
COMMENT ON COLUMN devices.org_id     IS 'Organization that owns the row';
COMMENT ON COLUMN devices.user_id    IS 'Member who owns the device';
COMMENT ON COLUMN devices.endpoint   IS 'Address of the push service for this device';
COMMENT ON COLUMN devices.created_at IS 'When the device was added';
COMMENT ON COLUMN devices.revoked_at IS 'When push was turned off. The row is kept';

CREATE TABLE audit_log (
  id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id       uuid        NOT NULL REFERENCES orgs (id) ON DELETE RESTRICT,
  actor_type   actor_type  NOT NULL,
  actor_id     uuid,
  event        text        NOT NULL,
  entity_type  text        NOT NULL,
  entity_id    uuid        NOT NULL,
  reason       text        CHECK (length(reason) <= 2000),
  before       jsonb,
  after        jsonb,
  created_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT audit_log_user_named CHECK (actor_type <> 'user' OR actor_id IS NOT NULL)
);
COMMENT ON TABLE  audit_log             IS 'Permanent record of every enforcement step. Rows cannot be changed or deleted.';
COMMENT ON COLUMN audit_log.id          IS 'Unique id';
COMMENT ON COLUMN audit_log.org_id      IS 'Organization that the record is about';
COMMENT ON COLUMN audit_log.actor_type  IS 'Who acted: user, agent or system';
COMMENT ON COLUMN audit_log.actor_id    IS 'Id of the user, if a user acted. Not a foreign key, so it stays if the user is deleted';
COMMENT ON COLUMN audit_log.event       IS 'What happened, such as action.applied';
COMMENT ON COLUMN audit_log.entity_type IS 'Kind of record that changed, such as action';
COMMENT ON COLUMN audit_log.entity_id   IS 'Id of the record that changed';
COMMENT ON COLUMN audit_log.reason      IS 'Reason in plain words, up to 2,000 characters';
COMMENT ON COLUMN audit_log.before      IS 'Values before the change';
COMMENT ON COLUMN audit_log.after       IS 'Values after the change';
COMMENT ON COLUMN audit_log.created_at  IS 'When it happened';

-- ---------------------------------------------------------------------------
-- 4. Indexes
-- ---------------------------------------------------------------------------

-- Rules that need an index
CREATE UNIQUE INDEX incidents_one_open_per_key       ON incidents (site_id, source_ip, attack_class) WHERE closed_at IS NULL;
CREATE UNIQUE INDEX actions_one_proposal_per_incident ON actions (incident_id) WHERE source <> 'human';

-- Lists in the dashboard, newest first
CREATE INDEX events_by_time     ON events     (site_id, ts DESC);
CREATE INDEX detections_by_time ON detections (site_id, ts DESC);
CREATE INDEX incidents_by_time  ON incidents  (site_id, last_seen_at DESC);
CREATE INDEX audit_log_by_time  ON audit_log  (org_id, created_at DESC);

-- Search for an open finding on a route
CREATE INDEX findings_index_open ON findings_index (site_id, attack_class, route) WHERE status = 'open';

-- Work that is waiting
CREATE INDEX scans_queued         ON scans         (queued_at)      WHERE status = 'queued';
CREATE INDEX approvals_undecided  ON approvals     (expires_at)     WHERE decision IS NULL;
CREATE INDEX actions_to_expire    ON actions       (expires_at)     WHERE state = 'applied';
CREATE INDEX notifications_queued ON notifications (created_at)     WHERE status = 'queued';

-- Foreign keys that no key above covers
CREATE INDEX memberships_user             ON memberships         (user_id);
CREATE INDEX site_keys_site               ON site_keys           (site_id);
CREATE INDEX blocks_site                  ON blocks              (site_id, until);
CREATE INDEX rule_settings_rule           ON rule_settings       (rule_id);
CREATE INDEX detections_event             ON detections          (site_id, event_id);
CREATE INDEX detections_rule              ON detections          (rule_id);
CREATE INDEX dep_findings_advisory        ON dep_findings        (advisory_id);
CREATE INDEX incidents_finding            ON incidents           (site_id, correlated_finding_id);
CREATE INDEX incident_detections_incident ON incident_detections (incident_id);
CREATE INDEX actions_incident             ON actions             (incident_id);
CREATE INDEX approvals_decided_by         ON approvals           (decided_by);
CREATE INDEX agent_calls_incident         ON agent_calls         (incident_id);
CREATE INDEX notifications_member         ON notifications       (org_id, user_id);
CREATE INDEX devices_member               ON devices             (org_id, user_id);

-- ---------------------------------------------------------------------------
-- 5. Tenant isolation: every table with org_id shows only the rows of the
--    organization named in app.org_id. With no organization set, it shows none.
-- ---------------------------------------------------------------------------
DO $$
DECLARE t text;
BEGIN
  FOR t IN
    SELECT c.table_name FROM information_schema.columns c
    WHERE c.table_schema = 'public' AND c.column_name = 'org_id' ORDER BY 1
  LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format($p$CREATE POLICY tenant_isolation ON %I
      USING      (org_id = nullif(current_setting('app.org_id', true), '')::uuid)
      WITH CHECK (org_id = nullif(current_setting('app.org_id', true), '')::uuid)$p$, t);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 6. Audit log protection: rows can be added, never changed or removed
-- ---------------------------------------------------------------------------
CREATE FUNCTION audit_log_refuse_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'audit_log rows cannot be changed or deleted';
END $$;

CREATE TRIGGER audit_log_no_change   BEFORE UPDATE OR DELETE ON audit_log
  FOR EACH ROW       EXECUTE FUNCTION audit_log_refuse_change();
CREATE TRIGGER audit_log_no_truncate BEFORE TRUNCATE ON audit_log
  FOR EACH STATEMENT EXECUTE FUNCTION audit_log_refuse_change();

-- ---------------------------------------------------------------------------
-- 7. Lookups before the organization is known
-- ---------------------------------------------------------------------------
RESET ROLE;

-- The SDK sends a site key
CREATE FUNCTION auth_site_key_by_prefix(p_prefix text)
RETURNS TABLE (id uuid, org_id uuid, site_id uuid, key_hash text, revoked_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT k.id, k.org_id, k.site_id, k.key_hash, k.revoked_at
  FROM public.site_keys k WHERE k.prefix = p_prefix LIMIT 1
$$;

-- A user signs in
CREATE FUNCTION auth_memberships_by_user(p_user_id uuid)
RETURNS TABLE (org_id uuid, role membership_role)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT m.org_id, m.role
  FROM public.memberships m WHERE m.user_id = p_user_id AND m.accepted_at IS NOT NULL
$$;

-- GitHub reports a pull request
CREATE FUNCTION auth_repo_by_installation(p_installation_id bigint, p_full_name text)
RETURNS TABLE (id uuid, org_id uuid, site_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT r.id, r.org_id, r.site_id
  FROM public.repos r WHERE r.installation_id = p_installation_id AND r.full_name = p_full_name
$$;

ALTER FUNCTION auth_site_key_by_prefix(text)           OWNER TO auth_lookup;
ALTER FUNCTION auth_memberships_by_user(uuid)          OWNER TO auth_lookup;
ALTER FUNCTION auth_repo_by_installation(bigint, text) OWNER TO auth_lookup;

-- ---------------------------------------------------------------------------
-- 8. Permissions
-- ---------------------------------------------------------------------------
GRANT SELECT ON site_keys, memberships, repos TO auth_lookup;
REVOKE ALL ON FUNCTION auth_site_key_by_prefix(text), auth_memberships_by_user(uuid),
                       auth_repo_by_installation(bigint, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth_site_key_by_prefix(text), auth_memberships_by_user(uuid),
                          auth_repo_by_installation(bigint, text) TO app_rw;

-- All services
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_rw;
REVOKE DELETE         ON rules, advisories FROM app_rw;  -- older rows still point to them
REVOKE UPDATE, DELETE ON audit_log         FROM app_rw;

-- The clean-up job and the loop that ends blocks
GRANT SELECT, DELETE ON events, detections, incidents TO app_worker;
GRANT SELECT, UPDATE ON actions, blocks               TO app_worker;
GRANT INSERT         ON audit_log                     TO app_worker;
