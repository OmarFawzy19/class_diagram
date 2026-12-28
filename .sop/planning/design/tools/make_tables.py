"""Print the column tables of all tables, made from the tested database.

    python3 tools/make_tables.py > tables.md
    python3 tools/make_tables.py --short     the short lists in detailed-design.md
"""
import sys

from database import GROUPS, TABLES, load, own_columns

TYPE = {'timestamp with time zone': 'TIMESTAMPTZ', 'timestamp(3) with time zone': 'TIMESTAMPTZ(3)'}
STANDARD = ('uuid', 'text', 'citext', 'integer', 'bigint', 'smallint', 'boolean', 'inet', 'cidr', 'jsonb', 'integer[]',
            'numeric(10,6)')

# What the keys and checks of each table mean. schema-test.sql tests all of them, except the one that says otherwise.
RULES = {
    'orgs': ['An organization that has audit log rows cannot be deleted.'],
    'users': ['One account per email address.'],
    'memberships': ['One row per organization and user.'],
    'sites': ['A new site only watches for its first 7 days. It cannot be set to `enforce` before `monitor_until`.'],
    'site_keys': ['A prefix is used only once.',
                  'A site can have at most five working keys. The program checks this, not the database.'],
    'events': ['The same event is stored once per site, even if it arrives twice.'],
    'detections': ['The same detection is stored once per site, even if it arrives twice.',
                   'It keeps its own copy of the time, address and route, because the event is deleted first.'],
    'incidents': ['Only one incident can be open for the same site, address and attack class.',
                  'An incident cannot close before it opened.'],
    'incident_detections': ['A detection belongs to at most one incident.'],
    'rules': ['A window must have a limit. A signature rule must not have one.',
              'The services cannot delete a rule, because older detections point to it.'],
    'rule_settings': ['One row per site and rule.'],
    'repos': ['A repository is connected once per GitHub installation.'],
    'scans': ['A commit is scanned once per repository.', 'A scan that failed or timed out must say why.'],
    'code_findings': ['One row per check, file and line in a scan.'],
    'dep_findings': ['One row per repository, package source, package and warning. A new version updates the row.'],
    'audit_findings': ['One row per domain and check.',
                       'The rows are deleted when the proof of ownership is deleted.'],
    'advisories': ['The services cannot delete a warning, because findings point to it.'],
    'domain_verifications': ['One row per site and domain.'],
    'findings_index': ['Each row comes from exactly one finding, and each finding is listed at most once.'],
    'actions': ['The model or the fallback proposes one action per incident. A person can add more.',
                'A temporary block or a rate limit must have a duration of at most one day.',
                'A rate limit must also have a rate.'],
    'approvals': ['One request per action.', 'A request that expired names no user.'],
    'blocks': ['One block per action, and every block must have an end time.',
               'A mistyped range such as `10.0.0.1/24` is refused.'],
    'allowlist': ['One row per site and range.'],
    'agent_calls': [],
    'notifications': ['One message per incident, member, channel and severity. A repeat is not sent twice, but a rise '
                      'in severity is.'],
    'devices': ['One row per organization and device.'],
    'audit_log': ['Rows can be added, but never changed or deleted.'],
}


def type_name(column):
    name = TYPE.get(column['type'], column['type'])
    return name.upper() if name.lower() in STANDARD or name in TYPE.values() else f'`{name}`'


def parent(table, column):
    """The table that a column points to. org_id and site_id only count for links to orgs and sites."""
    for link in table['links']:
        if column in own_columns(link) and column not in ('org_id', 'site_id'):
            return link['parent']
    home = {'org_id': 'orgs', 'site_id': 'sites'}.get(column)
    return home if any(link['parent'] == home and column in link['columns'] for link in table['links']) else None


def full(tables):
    count = sum(len(tables[name]['columns']) for name in TABLES)
    out = [f'# The {len(TABLES)} tables, column by column', '',
           '**Status:** proposed design. The handbook names the tables, but it lists few of their columns.', '',
           'These tables are made from the tested database, so they match [schema.sql](schema.sql). '
           f'They list {count} columns.',
           'Report section 4.3.5.1 will use them.', '',
           '- **PK** is the primary key. **FK** is a foreign key, a link to another table.',
           '- **Required** says whether the column must have a value.',
           '- Types in `small letters` are explained in [the design](detailed-design.md#types).']
    for group, _, names in GROUPS:
        out += ['', f'## {group}']
        for name in names:
            table = tables[name]
            foreign = {c for link in table['links'] for c in link['columns']}
            out += ['', f'### `{name}`', '', table['description'], '',
                    '| Column | Type | Key | Required | Description |', '|---|---|---|---|---|']
            for column in table['columns']:
                key = ', '.join(['PK'] * (column['name'] in table['primary']) + ['FK'] * (column['name'] in foreign))
                to = parent(table, column['name'])
                out.append(f"| `{column['name']}` | {type_name(column)} | {key + (f' → `{to}`' if to else '')} "
                           f"| {'Yes' if column['required'] else 'No'} | {column['description']} |")
            if RULES[name]:
                out += ['', '**Rules**' if len(RULES[name]) > 1 else '**Rule**', ''] + [f'- {rule}' for rule in RULES[name]]
    return out


def short(tables):
    out = []
    for group, _, names in GROUPS:
        out += [f'**{group}**', '', '| Table | Columns |', '|---|---|']
        for name in names:
            cells = []
            for column in tables[name]['columns']:
                text = column['name'].replace('_', '\\_')
                text = f'**{text}**' if column['name'] in tables[name]['primary'] else text
                to = parent(tables[name], column['name'])
                to = f' → {to}'.replace('_', '\\_') if to else ''
                cells.append(text + to + ('' if column['required'] else ' ?'))
            out.append(f"| `{name}` | {', '.join(cells)} |")
        out.append('')
    return out


if __name__ == '__main__':
    print('\n'.join((short if '--short' in sys.argv else full)(load())))
