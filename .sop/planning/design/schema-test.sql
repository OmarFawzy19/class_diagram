-- Tests for schema.sql
--
-- Run as a superuser, after schema.sql:  psql -q -v ON_ERROR_STOP=1 -f schema-test.sql
-- It stops at the first test that fails. Everything is rolled back at the end.
--
-- "accepts" means that correct data must be stored.
-- "refuses" means that wrong data must be rejected, and by the rule that is named.
-- "ignores" means that the statement must run and change nothing.

\set QUIET on
\pset pager off
BEGIN;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
CREATE SCHEMA test;
CREATE TABLE test.result (n serial, part text, label text);

CREATE FUNCTION test.id(name text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(name)::uuid $$;

CREATE FUNCTION test.pass(label text) RETURNS void LANGUAGE sql SECURITY DEFINER AS $$
  INSERT INTO test.result (part, label) VALUES (current_setting('test.part'), label) $$;

CREATE FUNCTION test.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'TEST FAILED: %', label; END IF;
  PERFORM test.pass(label);
END $$;

CREATE FUNCTION test.accepts(label text, statement text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE changed bigint;
BEGIN
  BEGIN
    EXECUTE statement;
    GET DIAGNOSTICS changed = ROW_COUNT;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'TEST FAILED: %: refused with "%"', label, SQLERRM;
  END;
  IF changed = 0 THEN RAISE EXCEPTION 'TEST FAILED: %: no row changed', label; END IF;
  PERFORM test.pass(label);
END $$;

CREATE FUNCTION test.ignores(label text, statement text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE changed bigint;
BEGIN
  EXECUTE statement;
  GET DIAGNOSTICS changed = ROW_COUNT;
  PERFORM test.ok(label, changed = 0);
END $$;

CREATE FUNCTION test.refuses(label text, rule text, statement text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE broken text; message text;
BEGIN
  BEGIN
    EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS broken = CONSTRAINT_NAME, message = MESSAGE_TEXT;
    IF broken = rule OR message LIKE '%' || rule || '%' THEN
      PERFORM test.pass(label);
      RETURN;
    END IF;
    RAISE EXCEPTION 'TEST FAILED: %: refused by another rule: "%"', label, message;
  END;
  RAISE EXCEPTION 'TEST FAILED: %: the data was accepted', label;
END $$;

-- Stores a copy of an existing row under a new id. "changes" replaces other values.
CREATE FUNCTION test.refuses_copy(label text, rule text, tbl text, row_id uuid, changes jsonb DEFAULT '{}') RETURNS void LANGUAGE sql AS $$
  SELECT test.refuses(label, rule, format(
    'INSERT INTO %1$I SELECT (jsonb_populate_record(t, %2$L::jsonb || jsonb_build_object(''id'', gen_random_uuid()))).* FROM %1$I t WHERE id = %3$L',
    tbl, changes, row_id)) $$;

CREATE FUNCTION test.tenant(name text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('app.org_id', coalesce(test.id(name)::text, ''), true) $$;

GRANT USAGE ON SCHEMA test TO PUBLIC;

-- ---------------------------------------------------------------------------
SET LOCAL test.part = '1 Structure';
-- ---------------------------------------------------------------------------
SELECT test.ok('there are 27 tables',
  (SELECT count(*) = 27 FROM pg_tables WHERE schemaname = 'public'));
SELECT test.ok('there are 14 enum types',
  (SELECT count(*) = 14 FROM pg_type WHERE typtype = 'e' AND typnamespace = 'public'::regnamespace));

CREATE VIEW test.tenant_table AS
  SELECT c.oid, c.relname, c.relrowsecurity, c.relforcerowsecurity,
         EXISTS (SELECT FROM pg_attribute s WHERE s.attrelid = c.oid AND s.attname = 'site_id') AS has_site
  FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'org_id'
  WHERE c.relkind = 'r' AND c.relnamespace = 'public'::regnamespace;

CREATE VIEW test.link AS
  SELECT k.conname, k.conrelid, k.confrelid,
         (SELECT array_agg(a.attname::text ORDER BY u.i) FROM unnest(k.conkey) WITH ORDINALITY u(n, i)
            JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n) AS columns
  FROM pg_constraint k WHERE k.contype = 'f' AND k.connamespace = 'public'::regnamespace;

SELECT test.ok('23 tables belong to a customer', (SELECT count(*) = 23 FROM test.tenant_table));
SELECT test.ok('all 23 have row-level security, forced',
  (SELECT bool_and(relrowsecurity AND relforcerowsecurity) FROM test.tenant_table));
SELECT test.ok('all 23 have a policy for reading and for writing',
  (SELECT count(*) = 23 FROM pg_policies WHERE schemaname = 'public' AND qual IS NOT NULL AND with_check IS NOT NULL));
SELECT test.ok('15 tables have org_id and site_id, and all link both to sites',
  (SELECT count(*) = 15 AND bool_and(EXISTS (SELECT FROM test.link l
     WHERE l.conrelid = t.oid AND l.confrelid = 'sites'::regclass AND l.columns = '{org_id,site_id}'))
   FROM test.tenant_table t WHERE has_site));
SELECT test.ok('every link between two customer tables includes org_id or site_id',
  (SELECT count(*) = 33 AND bool_and(l.columns && '{org_id,site_id}' AND cardinality(l.columns) = 2) FROM test.link l
   WHERE l.conrelid IN (SELECT oid FROM test.tenant_table) AND l.confrelid IN (SELECT oid FROM test.tenant_table)));
SELECT test.ok('every link has an index', NOT EXISTS (
  SELECT FROM test.link l WHERE NOT EXISTS (
    SELECT FROM pg_index i, LATERAL (SELECT array_agg(a.attname::text ORDER BY u.i) AS c
      FROM unnest(i.indkey::int2[]) WITH ORDINALITY u(n, i) JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = u.n) AS x
    WHERE i.indrelid = l.conrelid AND i.indpred IS NULL
      AND (l.columns <@ x.c[1:cardinality(l.columns)]                                          -- the index starts with the whole link
        OR x.c[1] = 'site_id' AND l.columns = '{org_id,site_id}'                               -- or with the site
        OR x.c[1] = ANY (l.columns) AND x.c[1] NOT IN ('org_id', 'site_id')))));               -- or with the linked row
SELECT test.ok('severity can be compared', 'critical'::severity > 'high' AND 'high'::severity > 'medium' AND 'medium'::severity > 'low');

-- ---------------------------------------------------------------------------
-- Example data. Two customers, A and B, each with one row in every table.
-- It is written by app_rw, the role that the services use.
-- ---------------------------------------------------------------------------
SET LOCAL test.part = '2 Correct data';

INSERT INTO rules VALUES
  ('test-sqli',   'signature', 'SQL keywords in a parameter', 'sqli',       'high',   NULL),
  ('test-window', 'window',    'Many requests in one minute', 'rate_abuse', 'medium', 100);
INSERT INTO users (id, email, name) VALUES
  (test.id('user A'), 'a@example.test', 'User A'), (test.id('user B'), 'b@example.test', 'User B'),
  (test.id('invited'), 'invited@example.test', NULL);
INSERT INTO orgs (id, name) VALUES (test.id('org A'), 'Customer A'), (test.id('org B'), 'Customer B');

CREATE FUNCTION test.fill(t text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  org uuid := test.id('org ' || t);  usr uuid := test.id('user ' || t);  site uuid := test.id('site ' || t);
  repo uuid := test.id('repo ' || t);  scan uuid := test.id('scan ' || t);  dv uuid := test.id('domain ' || t);
  ev uuid := test.id('event ' || t);  det uuid := test.id('detection ' || t);  inc uuid := test.id('incident ' || t);
  act uuid := test.id('action ' || t);  fi uuid := test.id('finding ' || t);
  num bigint := ascii(t);
BEGIN
  INSERT INTO memberships (org_id, user_id, role, accepted_at) VALUES (org, usr, 'owner', now());
  INSERT INTO sites (id, org_id, name) VALUES (site, org, 'Shop ' || t);
  INSERT INTO site_keys (id, org_id, site_id, prefix, key_hash) VALUES (test.id('key ' || t), org, site, 'pre0000' || t, 'hash');
  INSERT INTO events (org_id, site_id, event_id, ts, method, path, route, status, duration_ms, ip, sdk)
    VALUES (org, site, ev, now(), 'GET', '/api/orders/7', '/api/orders/:id', 200, 12, '203.0.113.7', '{"name": "node"}');
  INSERT INTO rule_settings (org_id, site_id, rule_id, threshold) VALUES (org, site, 'test-window', 200);
  INSERT INTO detections (id, org_id, site_id, detection_id, event_id, rule_id, attack_class, severity, mode, ts, source_ip, route)
    VALUES (det, org, site, test.id('public ' || det), ev, 'test-sqli', 'sqli', 'high', 'monitor', now(), '203.0.113.7', '/api/orders/:id');
  INSERT INTO repos (id, org_id, site_id, installation_id, full_name) VALUES (repo, org, site, num, 'team/shop');
  INSERT INTO scans (id, org_id, site_id, repo_id, sha) VALUES (scan, org, site, repo, repeat('a', 40));
  INSERT INTO code_findings (id, org_id, site_id, scan_id, check_name, file_path, line, route, attack_class, severity)
    VALUES (test.id('code ' || t), org, site, scan, 'sql-from-request', 'src/orders.js', 12, '/api/orders/:id', 'sqli', 'high');
  INSERT INTO advisories (id, summary, severity) VALUES ('TEST-' || t, 'Example', 'medium');
  INSERT INTO dep_findings (id, org_id, site_id, repo_id, advisory_id, ecosystem, package, version)
    VALUES (test.id('dep ' || t), org, site, repo, 'TEST-' || t, 'npm', 'example', '1.0.0');
  INSERT INTO domain_verifications (id, org_id, site_id, domain, token, verified_at) VALUES (dv, org, site, 'example.test', 'token', now());
  INSERT INTO audit_findings (id, org_id, site_id, verification_id, check_name) VALUES (test.id('audit ' || t), org, site, dv, 'missing-header');
  INSERT INTO findings_index (id, org_id, site_id, source, code_finding_id, dep_finding_id, audit_finding_id, attack_class, severity, route, package, status, first_seen_at, last_seen_at)
    VALUES (fi, org, site, 'code', test.id('code ' || t), NULL, NULL, 'sqli', 'high', '/api/orders/:id', NULL, 'open', now(), now()),
           (test.id('listed dep ' || t),   org, site, 'dep',   NULL, test.id('dep ' || t), NULL, 'xss',     'medium', NULL, 'example', 'open', now(), now()),
           (test.id('listed audit ' || t), org, site, 'audit', NULL, NULL, test.id('audit ' || t), 'scanner', 'low',  NULL, NULL,      'open', now(), now());
  INSERT INTO incidents (id, org_id, site_id, source_ip, attack_class, severity, correlated, correlated_finding_id)
    VALUES (inc, org, site, '203.0.113.7', 'sqli', 'high', true, fi);
  INSERT INTO incident_detections (org_id, incident_id, detection_id) VALUES (org, inc, det);
  INSERT INTO actions (id, org_id, site_id, incident_id, kind, source, target, reason_code, explanation, confidence, duration_minutes)
    VALUES (act, org, site, inc, 'temp_block', 'fallback', '203.0.113.7', 'sqli', 'SQL patterns were observed', 'high', 30);
  INSERT INTO approvals (id, org_id, action_id) VALUES (test.id('approval ' || t), org, act);
  INSERT INTO blocks (id, org_id, site_id, action_id, kind, ip_range, until)
    VALUES (test.id('block ' || t), org, site, act, 'block', '203.0.113.7', now() + interval '30 minutes');
  INSERT INTO allowlist (id, org_id, site_id, ip_range, note) VALUES (test.id('allowed ' || t), org, site, '198.51.100.0/24', 'Office');
  INSERT INTO agent_calls (org_id, incident_id, provider, model, prompt_version, used_fallback, validator_result)
    VALUES (org, inc, 'none', 'none', '1', true, 'accepted');
  INSERT INTO notifications (id, org_id, incident_id, user_id, channel, severity)
    VALUES (test.id('notification ' || t), org, inc, usr, 'email', 'high');
  INSERT INTO devices (id, org_id, user_id, endpoint) VALUES (test.id('device ' || t), org, usr, 'https://push.example.test/' || t);
  INSERT INTO audit_log (id, org_id, actor_type, actor_id, event, entity_type, entity_id)
    VALUES (test.id('audit row ' || t), org, 'user', usr, 'action.applied', 'action', act);
  PERFORM test.pass('customer ' || t || ' can store a correct row in every table');
END $$;

SET LOCAL ROLE app_rw;
SELECT test.tenant('org A');  SELECT test.fill('A');
SELECT test.tenant('org B');  SELECT test.fill('B');

-- ---------------------------------------------------------------------------
SET LOCAL test.part = '3 Tenant isolation';
-- ---------------------------------------------------------------------------
RESET ROLE;
CREATE FUNCTION test.visible(own uuid) RETURNS TABLE (name text, mine bigint, others bigint) LANGUAGE plpgsql AS $$
BEGIN
  FOR name IN SELECT relname FROM test.tenant_table LOOP
    EXECUTE format('SELECT count(*) FILTER (WHERE org_id = $1), count(*) FILTER (WHERE org_id IS DISTINCT FROM $1) FROM %I', name)
      INTO mine, others USING own;
    RETURN NEXT;
  END LOOP;
END $$;
GRANT SELECT ON test.tenant_table TO PUBLIC;
SET LOCAL ROLE app_rw;

SELECT test.tenant(NULL);
SELECT test.ok('with no customer set, all 23 tables look empty',
  (SELECT count(*) = 23 AND sum(mine + others) = 0 FROM test.visible(test.id('org A'))));
SELECT test.tenant('org A');
SELECT test.ok('customer A sees its own row in all 23 tables, and no row of customer B',
  (SELECT count(*) = 23 AND min(mine) >= 1 AND sum(others) = 0 FROM test.visible(test.id('org A'))));
SELECT test.ignores('customer A cannot change a site of customer B',
  $$UPDATE sites SET name = 'x' WHERE id = test.id('site B')$$);
SELECT test.refuses('customer A cannot write a row for customer B', 'row-level security',
  $$INSERT INTO sites (org_id, name) VALUES (test.id('org B'), 'x')$$);
SELECT test.refuses('A cannot use a site of B',  'allowlist_tenant_fkey',
  $$INSERT INTO allowlist (org_id, site_id, ip_range) VALUES (test.id('org A'), test.id('site B'), '192.0.2.1')$$);
SELECT test.refuses('A cannot use an event of B', 'detections_event_fkey',
  $$UPDATE detections SET event_id = test.id('event B') WHERE id = test.id('detection A')$$);
SELECT test.refuses('A cannot use a finding of B', 'incidents_finding_fkey',
  $$UPDATE incidents SET correlated_finding_id = test.id('finding B') WHERE id = test.id('incident A')$$);
SELECT test.refuses('A cannot scan a repository of B', 'scans_repo_fkey',
  $$INSERT INTO scans (org_id, site_id, repo_id, sha) VALUES (test.id('org A'), test.id('site A'), test.id('repo B'), repeat('b', 40))$$);
SELECT test.refuses('A cannot act on an incident of B', 'actions_incident_fkey',
  $$INSERT INTO actions (org_id, site_id, incident_id, kind, source, target, reason_code, explanation)
    VALUES (test.id('org A'), test.id('site A'), test.id('incident B'), 'alert', 'human', '/', 'sqli', 'x')$$);
SELECT test.refuses('A cannot notify a user of B', 'notifications_member_fkey',
  $$INSERT INTO notifications (org_id, incident_id, user_id, channel, severity)
    VALUES (test.id('org A'), test.id('incident A'), test.id('user B'), 'email', 'high')$$);

-- ---------------------------------------------------------------------------
SET LOCAL test.part = '4 Rules for the data';
-- ---------------------------------------------------------------------------
-- Users and sites
RESET ROLE;
SELECT test.refuses('one account per email address, in any letter case', 'users_email_key',
  $$INSERT INTO users (email) VALUES ('A@Example.TEST')$$);
SET LOCAL ROLE app_rw;
SELECT test.refuses('a new site cannot enforce in its first 7 days', 'sites_no_early_enforce',
  $$UPDATE sites SET mode = 'enforce' WHERE id = test.id('site A')$$);
SELECT test.accepts('a site can enforce after that',
  $$UPDATE sites SET mode = 'enforce', monitor_until = now() - interval '1 minute' WHERE id = test.id('site A')$$);
SELECT test.refuses('a site name has at most 80 characters', 'sites_name_check',
  $$INSERT INTO sites (org_id, name) VALUES (test.id('org A'), repeat('x', 81))$$);
SELECT test.accepts('one customer can have two sites',
  $$INSERT INTO sites (id, org_id, name) VALUES (test.id('site A2'), test.id('org A'), 'Second shop')$$);

-- Events and detections
SELECT test.refuses('the same event is stored once', 'events_pkey',
  $$INSERT INTO events SELECT * FROM events WHERE event_id = test.id('event A')$$);
SELECT test.accepts('the same event id on another site is another event',
  $$INSERT INTO events SELECT test.id('site A2'), event_id, org_id, ts, method, path, route, status, duration_ms, content_length, ip, query, headers, sdk
    FROM events WHERE event_id = test.id('event A')$$);
SELECT test.refuses('the same detection is stored once', 'detections_site_id_detection_id_key',
  $$INSERT INTO detections (org_id, site_id, detection_id, rule_id, attack_class, severity, mode, ts, source_ip)
    SELECT org_id, site_id, detection_id, rule_id, attack_class, severity, mode, ts, source_ip FROM detections WHERE id = test.id('detection A')$$);
SELECT test.refuses('an unknown attack class is refused', 'attack_class_known',
  $$UPDATE detections SET attack_class = 'sql injection' WHERE id = test.id('detection A')$$);
RESET ROLE;
SELECT test.refuses('a window needs a limit', 'rules_threshold_for_windows',
  $$INSERT INTO rules VALUES ('x', 'window', 'x', 'scanner', 'low', NULL)$$);
SELECT test.refuses('a signature rule has no limit', 'rules_threshold_for_windows',
  $$INSERT INTO rules VALUES ('x', 'signature', 'x', 'scanner', 'low', 5)$$);
SET LOCAL ROLE app_rw;

SELECT test.accepts('the detector can add a new rule',
  $$INSERT INTO rules VALUES ('test-new', 'signature', 'New rule', 'xss', 'low', NULL)$$);
SELECT test.refuses('the services cannot delete a rule', 'permission denied', $$DELETE FROM rules$$);
SELECT test.refuses('the services cannot delete a warning', 'permission denied', $$DELETE FROM advisories$$);

-- Incidents
SELECT test.refuses('one open incident per site, address and attack class', 'incidents_one_open_per_key',
  $$INSERT INTO incidents (org_id, site_id, source_ip, attack_class, severity) VALUES (test.id('org A'), test.id('site A'), '203.0.113.7', 'sqli', 'high')$$);
SELECT test.accepts('another attack class opens another incident',
  $$INSERT INTO incidents (id, org_id, site_id, source_ip, attack_class, severity) VALUES (test.id('incident A2'), test.id('org A'), test.id('site A'), '203.0.113.7', 'xss', 'low')$$);
SELECT test.refuses('a detection cannot be in two incidents', 'incident_detections_pkey',
  $$INSERT INTO incident_detections (org_id, incident_id, detection_id) VALUES (test.id('org A'), test.id('incident A2'), test.id('detection A'))$$);
SELECT test.refuses('an incident cannot close before it opened', 'incidents_times_ordered',
  $$UPDATE incidents SET closed_at = opened_at - interval '1 second' WHERE id = test.id('incident A2')$$);
SELECT test.refuses('an incident with a finding is marked as correlated', 'incidents_correlated_flag',
  $$UPDATE incidents SET correlated = false WHERE id = test.id('incident A')$$);
SELECT test.accepts('an incident can be closed', $$UPDATE incidents SET closed_at = now() WHERE id = test.id('incident A2')$$);
SELECT test.accepts('after that, a new attack opens a new incident',
  $$INSERT INTO incidents (org_id, site_id, source_ip, attack_class, severity) VALUES (test.id('org A'), test.id('site A'), '203.0.113.7', 'xss', 'low')$$);

-- Scans and findings
SELECT test.refuses('a commit is scanned once', 'scans_repo_id_sha_key',
  $$INSERT INTO scans (org_id, site_id, repo_id, sha) VALUES (test.id('org A'), test.id('site A'), test.id('repo A'), repeat('a', 40))$$);
SELECT test.refuses('a commit id has 40 hexadecimal characters', 'scans_sha_check',
  $$INSERT INTO scans (org_id, site_id, repo_id, sha) VALUES (test.id('org A'), test.id('site A'), test.id('repo A'), 'main')$$);
SELECT test.refuses('a failed scan must say why', 'scans_error_reason',
  $$UPDATE scans SET status = 'failed', finished_at = now() WHERE id = test.id('scan A')$$);
SELECT test.refuses('a finished scan has an end time', 'scans_finish_time',
  $$UPDATE scans SET status = 'done' WHERE id = test.id('scan A')$$);
SELECT test.accepts('a scan can finish', $$UPDATE scans SET status = 'done', started_at = now(), finished_at = now(), files_scanned = 3 WHERE id = test.id('scan A')$$);
SELECT test.refuses('one row per check, file and line in a scan', 'code_findings_scan_id_check_name_file_path_line_key',
  $$INSERT INTO code_findings (org_id, site_id, scan_id, check_name, file_path, line, severity)
    VALUES (test.id('org A'), test.id('site A'), test.id('scan A'), 'sql-from-request', 'src/orders.js', 12, 'low')$$);
SELECT test.refuses('one row per package and warning', 'dep_findings_repo_id_ecosystem_package_advisory_id_key',
  $$INSERT INTO dep_findings (org_id, site_id, repo_id, advisory_id, ecosystem, package, version)
    VALUES (test.id('org A'), test.id('site A'), test.id('repo A'), 'TEST-A', 'npm', 'example', '2.0.0')$$);
SELECT test.accepts('npm and PyPI packages can have the same name',
  $$INSERT INTO dep_findings (org_id, site_id, repo_id, advisory_id, ecosystem, package, version)
    VALUES (test.id('org A'), test.id('site A'), test.id('repo A'), 'TEST-A', 'PyPI', 'example', '1.0.0')$$);
SELECT test.refuses('a domain check needs proof of ownership', 'null value in column "verification_id"',
  $$INSERT INTO audit_findings (org_id, site_id, check_name) VALUES (test.id('org A'), test.id('site A'), 'x')$$);
SELECT test.refuses('a listed finding has the source that it names', 'findings_index_one_source',
  $$UPDATE findings_index SET source = 'dep' WHERE id = test.id('finding A')$$);
SELECT test.refuses('a listed finding has only one source', 'findings_index_one_source',
  $$UPDATE findings_index SET audit_finding_id = test.id('audit A') WHERE id = test.id('finding A')$$);

SELECT test.refuses('a finding is not last seen before it was first seen', 'findings_index_times_ordered',
  $$UPDATE findings_index SET last_seen_at = first_seen_at - interval '1 second' WHERE id = test.id('finding A')$$);

-- Actions, approvals and blocks
SELECT test.refuses('the agent proposes once per incident', 'actions_one_proposal_per_incident',
  $$INSERT INTO actions (org_id, site_id, incident_id, kind, source, target, reason_code, explanation)
    VALUES (test.id('org A'), test.id('site A'), test.id('incident A'), 'alert', 'agent', '/', 'sqli', 'x')$$);
SELECT test.accepts('a person can add another action',
  $$INSERT INTO actions (id, org_id, site_id, incident_id, kind, source, target, reason_code, explanation, duration_minutes, rate_limit_rpm)
    VALUES (test.id('action A2'), test.id('org A'), test.id('site A'), test.id('incident A'), 'rate_limit', 'human', '203.0.113.7', 'manual', 'x', 60, 10)$$);
SELECT test.refuses('a temporary block needs a duration', 'actions_duration_needed',
  $$UPDATE actions SET duration_minutes = NULL WHERE id = test.id('action A')$$);
SELECT test.refuses('a rate limit needs a rate', 'actions_rate_needed',
  $$UPDATE actions SET rate_limit_rpm = NULL WHERE id = test.id('action A2')$$);
SELECT test.refuses('a block lasts at most one day', 'actions_duration_minutes_check',
  $$UPDATE actions SET duration_minutes = 1441 WHERE id = test.id('action A')$$);
SELECT test.refuses('an action that was not applied has no end time', 'actions_expiry_applied',
  $$UPDATE actions SET expires_at = now() WHERE id = test.id('action A')$$);
SELECT test.refuses('a decision has a time', 'approvals_decision_time',
  $$UPDATE approvals SET decision = 'approved' WHERE id = test.id('approval A')$$);
SELECT test.refuses('a request cannot end before it starts', 'approvals_times_ordered',
  $$UPDATE approvals SET expires_at = requested_at WHERE id = test.id('approval A')$$);
SELECT test.refuses('one approval request per action', 'approvals_action_id_key',
  $$INSERT INTO approvals (org_id, action_id) VALUES (test.id('org A'), test.id('action A'))$$);
SELECT test.refuses('an expired request names nobody', 'approvals_decider',
  $$UPDATE approvals SET decision = 'expired', decided_at = now(), decided_by = test.id('user A') WHERE id = test.id('approval A')$$);
SELECT test.refuses('a block needs an end time', 'null value in column "until"',
  $$INSERT INTO blocks (org_id, site_id, action_id, kind, ip_range) VALUES (test.id('org A'), test.id('site A'), test.id('action A2'), 'block', '192.0.2.1')$$);
SELECT test.refuses('a block ends after it starts', 'blocks_times_ordered',
  $$UPDATE blocks SET until = created_at WHERE id = test.id('block A')$$);
SELECT test.refuses('a limit needs a rate', 'blocks_rate_needed',
  $$INSERT INTO blocks (org_id, site_id, action_id, kind, ip_range, until)
    VALUES (test.id('org A'), test.id('site A'), test.id('action A2'), 'limit', '192.0.2.1', now() + interval '1 hour')$$);
SELECT test.refuses('a mistyped address range is refused', 'invalid cidr value',
  $$INSERT INTO allowlist (org_id, site_id, ip_range) VALUES (test.id('org A'), test.id('site A'), '10.0.0.1/24')$$);
SELECT test.refuses('one action creates one block', 'blocks_action_id_key',
  $$INSERT INTO blocks (org_id, site_id, action_id, kind, ip_range, until)
    VALUES (test.id('org A'), test.id('site A'), test.id('action A'), 'block', '192.0.2.1', now() + interval '1 hour')$$);
SELECT test.refuses('an unknown block state is refused', 'blocks_state_check',
  $$UPDATE blocks SET state = 'activ' WHERE id = test.id('block A')$$);
SELECT test.ok('an address inside an allowed range is found',
  (SELECT count(*) = 1 FROM allowlist WHERE inet '198.51.100.20' <<= ip_range));

-- Notifications
SELECT test.refuses('nobody is told twice about the same level', 'notifications_once_per_level',
  $$INSERT INTO notifications (org_id, incident_id, user_id, channel, severity)
    VALUES (test.id('org A'), test.id('incident A'), test.id('user A'), 'email', 'high')$$);
SELECT test.accepts('a higher level is a new message',
  $$INSERT INTO notifications (org_id, incident_id, user_id, channel, severity)
    VALUES (test.id('org A'), test.id('incident A'), test.id('user A'), 'email', 'critical')$$);
SELECT test.refuses('a sent message has a time', 'notifications_sent_time',
  $$UPDATE notifications SET status = 'sent' WHERE id = test.id('notification A')$$);

-- No second copy of the same thing
SELECT test.refuses_copy(label, rule, tbl, test.id(row_name), changes) FROM (VALUES
  ('a key prefix is used once',                  'site_keys',            'key A',          'site_keys_prefix_key', '{}'::jsonb),
  ('a repository is connected once',             'repos',                'repo A',         'repos_installation_id_full_name_key', '{}'),
  ('a domain is listed once per site',           'domain_verifications', 'domain A',       'domain_verifications_site_id_domain_key', '{}'),
  ('one row per domain and check',               'audit_findings',       'audit A',        'audit_findings_verification_id_check_name_key', '{}'),
  ('a code finding is listed once',              'findings_index',       'finding A',      'findings_index_code_finding_id_key', '{}'),
  ('a dependency finding is listed once',        'findings_index',       'listed dep A',   'findings_index_dep_finding_id_key', '{}'),
  ('a domain finding is listed once',            'findings_index',       'listed audit A', 'findings_index_audit_finding_id_key', '{}'),
  ('the public incident id is used once per site', 'incidents',          'incident A',     'incidents_site_id_incident_id_key', '{"attack_class": "cmdi"}'),
  ('a range is allowed once per site',           'allowlist',            'allowed A',      'allowlist_site_id_ip_range_key', '{}'),
  ('a device is added once per customer',        'devices',              'device A',       'devices_org_id_endpoint_key', '{}')
) AS x (label, tbl, row_name, rule, changes);

SELECT test.refuses('one membership per customer and user', 'memberships_pkey',
  $$INSERT INTO memberships (org_id, user_id) SELECT org_id, user_id FROM memberships LIMIT 1$$);
SELECT test.refuses('one setting per site and rule', 'rule_settings_pkey',
  $$INSERT INTO rule_settings (site_id, rule_id, org_id) SELECT site_id, rule_id, org_id FROM rule_settings LIMIT 1$$);

-- One wrong value per column
CREATE FUNCTION pg_temp.wrong_value(tbl text, col text, val text) RETURNS void LANGUAGE sql AS $$
  SELECT test.refuses(format('%s.%s refuses "%s"', tbl, col, left(val, 12)), format('%s_%s_check', tbl, col),
                      format('UPDATE %I SET %I = %L', tbl, col, val)) $$;
SELECT pg_temp.wrong_value(tbl, col, val) FROM (VALUES
  ('events', 'status', '99'),              ('events', 'duration_ms', '-1'),          ('events', 'content_length', '-1'),
  ('detections', 'excerpt', repeat('x', 201)),                                       ('incidents', 'detection_count', '0'),
  ('rule_settings', 'threshold', '0'),     ('site_keys', 'prefix', 'short'),         ('users', 'failed_logins', '-1'),
  ('repos', 'full_name', 'shop'),          ('scans', 'files_scanned', '-1'),         ('code_findings', 'line', '0'),
  ('dep_findings', 'ecosystem', 'pypi'),   ('domain_verifications', 'domain', 'Example.test'),
  ('domain_verifications', 'last_result', 'yes'),
  ('actions', 'confidence', 'sure'),       ('actions', 'rate_limit_rpm', '0'),       ('blocks', 'rate_limit_rpm', '0'),
  ('agent_calls', 'latency_ms', '-1'),     ('agent_calls', 'prompt_tokens', '-1'),   ('agent_calls', 'completion_tokens', '-1'),
  ('agent_calls', 'cost_usd', '-1'),       ('notifications', 'status', 'done')
) AS x (tbl, col, val);
RESET ROLE;
SELECT pg_temp.wrong_value('rules', 'kind', 'other');
SELECT pg_temp.wrong_value('rules', 'default_threshold', '0');

-- No link to something that does not exist
SELECT test.refuses(format('%s.%s must exist', tbl, col), format('%s_%s_fkey', tbl, col), format('UPDATE %I SET %I = %L', tbl, col, val)) FROM (VALUES
  ('detections', 'rule_id', 'unknown'), ('rule_settings', 'rule_id', 'unknown'), ('dep_findings', 'advisory_id', 'unknown')
) AS x (tbl, col, val);
SELECT test.refuses('sites.org_id must exist', 'sites_org_id_fkey',
  $$INSERT INTO sites (org_id, name) VALUES (test.id('nobody'), 'x')$$);
SELECT test.refuses('memberships.org_id must exist', 'memberships_org_id_fkey',
  $$INSERT INTO memberships (org_id, user_id) VALUES (test.id('nobody'), test.id('invited'))$$);
SELECT test.refuses('memberships.user_id must exist', 'memberships_user_id_fkey',
  $$INSERT INTO memberships (org_id, user_id) VALUES (test.id('org A'), test.id('nobody'))$$);
SET LOCAL ROLE app_rw;

-- ---------------------------------------------------------------------------
SET LOCAL test.part = '5 Audit log';
-- ---------------------------------------------------------------------------
SELECT test.refuses('a user entry names the user', 'audit_log_user_named',
  $$INSERT INTO audit_log (org_id, actor_type, event, entity_type, entity_id) VALUES (test.id('org A'), 'user', 'x', 'x', test.id('x'))$$);
SELECT test.refuses('a reason has at most 2,000 characters', 'audit_log_reason_check',
  $$INSERT INTO audit_log (org_id, actor_type, event, entity_type, entity_id, reason)
    VALUES (test.id('org A'), 'system', 'x', 'x', test.id('x'), repeat('x', 2001))$$);
SELECT test.refuses('the services cannot change it',   'permission denied', $$UPDATE audit_log SET event = 'x'$$);
SELECT test.refuses('the services cannot delete it',   'permission denied', $$DELETE FROM audit_log$$);
SELECT test.refuses('the services cannot empty it',    'permission denied', $$TRUNCATE audit_log$$);
RESET ROLE;
SET LOCAL ROLE app_worker;
SELECT test.refuses('the clean-up job cannot delete it', 'permission denied', $$DELETE FROM audit_log$$);
RESET ROLE;
SET LOCAL ROLE app_owner;
SELECT test.refuses('even the owner cannot change it', 'cannot be changed or deleted', $$UPDATE audit_log SET event = 'x'$$);
SELECT test.refuses('even the owner cannot delete it', 'cannot be changed or deleted', $$DELETE FROM audit_log$$);
SELECT test.refuses('even the owner cannot empty it',  'cannot be changed or deleted', $$TRUNCATE audit_log$$);
SELECT test.refuses('a customer with audit rows cannot be deleted', 'audit_log_org_id_fkey',
  $$DELETE FROM orgs WHERE id = test.id('org A')$$);
RESET ROLE;

-- ---------------------------------------------------------------------------
SET LOCAL test.part = '6 Deleting';
-- ---------------------------------------------------------------------------
UPDATE approvals SET decision = 'approved', decided_by = test.id('user A'), decided_at = now() WHERE id = test.id('approval A');
SET LOCAL ROLE app_worker;
SELECT test.accepts('the clean-up job deletes old events', $$DELETE FROM events WHERE event_id = test.id('event A')$$);
RESET ROLE;
SELECT test.ok('a detection outlives its event and keeps its owner',
  (SELECT event_id IS NULL AND org_id = test.id('org A') AND site_id = test.id('site A') FROM detections WHERE id = test.id('detection A')));
SET LOCAL ROLE app_worker;
SELECT test.accepts('the clean-up job deletes old detections', $$DELETE FROM detections WHERE id = test.id('detection A')$$);
RESET ROLE;
SELECT test.ok('an incident outlives its detections and keeps the count',
  (SELECT detection_count = 1 FROM incidents WHERE id = test.id('incident A'))
  AND NOT EXISTS (SELECT FROM incident_detections WHERE incident_id = test.id('incident A')));
DELETE FROM code_findings WHERE id = test.id('code A');
SELECT test.ok('an incident still shows the match after the finding is deleted',
  (SELECT correlated AND correlated_finding_id IS NULL AND site_id = test.id('site A') FROM incidents WHERE id = test.id('incident A')));
DELETE FROM domain_verifications WHERE id = test.id('domain A');
SELECT test.ok('domain findings are deleted with the proof of ownership',
  NOT EXISTS (SELECT FROM audit_findings WHERE id = test.id('audit A')));
DELETE FROM users WHERE id = test.id('user A');
SELECT test.ok('a decision stays after the user is deleted',
  (SELECT decision = 'approved' AND decided_by IS NULL FROM approvals WHERE id = test.id('approval A')));
SELECT test.ok('the audit log still names the deleted user',
  (SELECT actor_id = test.id('user A') FROM audit_log WHERE id = test.id('audit row A')));

-- ---------------------------------------------------------------------------
SET LOCAL test.part = '7 Before the customer is known';
-- ---------------------------------------------------------------------------
INSERT INTO memberships (org_id, user_id) VALUES (test.id('org B'), test.id('invited'));
SET LOCAL ROLE app_rw;
SELECT test.tenant(NULL);
SELECT test.ok('a direct search for a site key finds nothing', (SELECT count(*) = 0 FROM site_keys WHERE prefix = 'pre0000B'));
SELECT test.ok('the lookup finds the site key',   (SELECT site_id = test.id('site B') FROM auth_site_key_by_prefix('pre0000B')));
SELECT test.ok('the lookup finds a membership',   (SELECT org_id = test.id('org B') AND role = 'owner' FROM auth_memberships_by_user(test.id('user B'))));
SELECT test.ok('the lookup ignores an invitation that was not accepted', (SELECT count(*) = 0 FROM auth_memberships_by_user(test.id('invited'))));
SELECT test.ok('the lookup finds a repository',   (SELECT id = test.id('repo B') FROM auth_repo_by_installation(ascii('B'), 'team/shop')));
RESET ROLE;
SET LOCAL ROLE app_worker;
SELECT test.refuses('another role cannot use the lookup', 'permission denied', $$SELECT * FROM auth_site_key_by_prefix('pre0000B')$$);
RESET ROLE;

-- ---------------------------------------------------------------------------
-- Result
-- ---------------------------------------------------------------------------
\echo
SELECT part, count(*) AS passed FROM test.result GROUP BY part ORDER BY part;
SELECT count(*) AS all_tests_passed FROM test.result;
ROLLBACK;
