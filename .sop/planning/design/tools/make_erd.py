"""Print the PlantUML source of the ERD, made from the tested database.

    python3 tools/make_erd.py > diagrams/erd.puml
"""
from database import GROUPS, is_required, load, own_columns

# The layout below keeps the lines from crossing. It was found by trying many orders and checking the drawing.
ORDER = '''
    rules site_keys notifications events incidents sites scans audit_findings incident_detections
    rule_settings orgs code_findings audit_log domain_verifications findings_index detections allowlist
    advisories agent_calls repos users memberships blocks dep_findings devices approvals actions'''.split()
SAME_ROW = {('orgs', 'sites')}
CHILD_FIRST = {('advisories', 'dep_findings'), ('memberships', 'devices'), ('rules', 'detections'),
               ('users', 'memberships')}
SPACING = 14, 38  # between tables, between rows

COLOUR = {table: colour for _, colour, tables in GROUPS for table in tables}
MIRROR = {'||': '||', '|o': 'o|', 'o|': '|o', 'o{': '}o'}


def box(name, table):
    """One table with its keys: primary key first, a dot before every required column."""
    foreign = {c for link in table['links'] for c in link['columns']}
    lines = [f'entity {name} #header:{COLOUR[name]} {{']
    for column in sorted(table['columns'], key=lambda c: c['name'] not in table['primary']):
        marks = ['PK'] * (column['name'] in table['primary']) + ['FK'] * (column['name'] in foreign)
        if marks:
            lines.append(f"  {'* ' if column['required'] else ''}{column['name']} {', '.join(marks)}")
    return lines + ['}']


def repeats_site(name, tables):
    """True if another required parent already leads to the site, so the line to sites can be left out."""
    for link in tables[name]['links']:
        if link['parent'] not in ('orgs', 'users', 'sites') and is_required(tables[name], own_columns(link)) \
                and any(c['name'] == 'site_id' for c in tables[link['parent']]['columns']):
            return True
    return name == 'findings_index'  # one of its three links is always filled


def line(name, table, link):
    """One relationship in crow's foot notation."""
    parent = link['parent']
    one = '||' if is_required(table, own_columns(link)) else '|o'
    many = 'o|' if any(set(key) <= set(link['columns']) for key in [table['primary']] + table['unique']) else 'o{'
    dash = '-' if (parent, name) in SAME_ROW else '--'
    if (parent, name) in CHILD_FIRST:
        return f'{name} {MIRROR[many]}{dash}{MIRROR[one]} {parent}'
    return f'{parent} {one}{dash}{many} {name}'


def main():
    tables = load()
    if sorted(ORDER) != sorted(tables):
        raise SystemExit('ORDER and the database list different tables')
    boxes = [text for name in ORDER for text in box(name, tables[name])]
    lines, left_out = [], []
    for name in COLOUR:
        for link in tables[name]['links']:
            if link['parent'] == 'sites' and repeats_site(name, tables):
                left_out.append(name)
            else:
                lines.append(line(name, tables[name], link))
    colours = ''.join(f'|<#{colour}>  {group}  ' for group, colour, _ in GROUPS)
    print('\n'.join([
        '@startuml',
        "' Sentry Loop: entity-relationship diagram of the proposed database",
        "' Made by tools/make_erd.py from the tested database. Change schema.sql instead of this file.",
        f"' {len(tables)} tables and {len(lines)} of {len(lines) + len(left_out)} links. Lines to sites that are left out:",
        f"' {', '.join(left_out)}",
        'hide circle', 'hide methods',
        'skinparam shadowing false', 'skinparam backgroundColor white',
        "' Liberation Sans is as wide as Arial. Write Arial on a computer that does not have it.",
        'skinparam defaultFontName Liberation Sans', 'skinparam defaultFontSize 12',
        'skinparam ClassBackgroundColor white', 'skinparam ClassBorderColor #404040', 'skinparam ArrowColor #404040',
        'skinparam Padding 0', 'skinparam linetype ortho',
        f'skinparam nodesep {SPACING[0]}', f'skinparam ranksep {SPACING[1]}', 'left to right direction',
        *boxes, *lines,
        'legend bottom center', colours + '|', 'endlegend', '@enduml']))


if __name__ == '__main__':
    main()
