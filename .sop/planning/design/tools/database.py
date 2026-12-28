"""Read the tables, columns, keys and links from a PostgreSQL database that holds schema.sql.

The connection comes from the usual settings: PGHOST, PGUSER, PGDATABASE.
"""
import json
import subprocess

# Table groups, in the order of the report, each with its colour in the diagrams
GROUPS = [
    ('Tenancy', 'DCE8F7', ['orgs', 'users', 'memberships', 'sites', 'site_keys']),
    ('Runtime', 'FBE3D6', ['events', 'detections', 'incidents', 'incident_detections', 'rules', 'rule_settings']),
    ('Static analysis', 'E2EFDA', ['repos', 'scans', 'code_findings', 'dep_findings', 'audit_findings', 'advisories',
                                   'domain_verifications']),
    ('Correlation', 'FFF2CC', ['findings_index']),
    ('Enforcement', 'F4D9E3', ['actions', 'approvals', 'blocks', 'allowlist', 'agent_calls']),
    ('Delivery and record', 'E7E6E6', ['notifications', 'devices', 'audit_log']),
]
TABLES = [table for _, _, tables in GROUPS for table in tables]
TENANT = ('org_id', 'site_id')

COLUMNS = """
  SELECT c.relname AS "table", a.attname AS name, format_type(a.atttypid, a.atttypmod) AS type,
         a.attnotnull AS required, col_description(c.oid, a.attnum) AS description
  FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
  WHERE c.relkind = 'r' AND c.relnamespace = 'public'::regnamespace AND a.attnum > 0 AND NOT a.attisdropped
  ORDER BY c.relname, a.attnum"""
KEYS = """
  SELECT c.relname AS "table", k.contype AS kind, p.relname AS parent, k.confdeltype AS on_delete,
         (SELECT json_agg(a.attname ORDER BY u.i) FROM unnest(k.conkey) WITH ORDINALITY u(n, i)
          JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n) AS columns
  FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid LEFT JOIN pg_class p ON p.oid = k.confrelid
  WHERE k.connamespace = 'public'::regnamespace AND k.contype IN ('p', 'u', 'f') ORDER BY c.relname, k.contype, k.conname"""
TEXTS = """
  SELECT c.relname AS "table", obj_description(c.oid) AS description
  FROM pg_class c WHERE c.relkind = 'r' AND c.relnamespace = 'public'::regnamespace"""
ENUMS = """
  SELECT t.typname AS name, json_agg(e.enumlabel ORDER BY e.enumsortorder) AS values
  FROM pg_type t JOIN pg_enum e ON e.enumtypid = t.oid GROUP BY t.typname"""


def query(sql):
    sql = f"SELECT coalesce(json_agg(result), '[]') FROM ({sql}) AS result"
    return json.loads(subprocess.run(['psql', '-qAtX', '-c', sql], capture_output=True, text=True, check=True).stdout)


def load():
    """Return {table: {description, columns, primary, unique, links}}."""
    tables = {row['table']: dict(description=row['description'], columns=[], primary=[], unique=[], links=[])
              for row in query(TEXTS)}
    if set(tables) != set(TABLES):
        raise SystemExit(f'GROUPS and the database list different tables: {set(tables) ^ set(TABLES)}')
    for column in query(COLUMNS):
        tables[column['table']]['columns'].append(column)
    for key in query(KEYS):
        table = tables[key['table']]
        if key['kind'] == 'p':
            table['primary'] = key['columns']
        elif key['kind'] == 'u':
            table['unique'].append(key['columns'])
        else:
            table['links'].append(key)
    return tables


def own_columns(link):
    """The columns of a link without org_id and site_id, which most links repeat to keep customers apart."""
    return [c for c in link['columns'] if c not in TENANT] or link['columns']


def is_required(table, columns):
    required = {c['name'] for c in table['columns'] if c['required']}
    return set(columns) <= required
