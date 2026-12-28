"""Compare the class diagram with the tested database: attributes, types, empty values and multiplicities.

    python3 tools/check_class_diagram.py diagrams/class-diagram.puml
"""
import re
import sys

from database import is_required, load, own_columns

TABLE = {
    'Organization': 'orgs', 'User': 'users', 'Membership': 'memberships', 'Site': 'sites', 'Event': 'events',
    'Rule': 'rules', 'Detection': 'detections', 'Incident': 'incidents', 'Finding': 'findings_index',
    'CodeFinding': 'code_findings', 'DependencyFinding': 'dep_findings', 'AuditFinding': 'audit_findings',
    'Action': 'actions', 'Approval': 'approvals', 'Block': 'blocks',
}
SERVICES = {'Detector', 'IncidentBuilder', 'FindingsIndex', 'Agent', 'Executor'}
TYPE = {
    'String': ('text', 'citext'), 'Integer': ('integer', 'smallint'), 'IPAddress': ('inet',), 'IPRange': ('cidr',),
    'DateTime': ('timestamp with time zone', 'timestamp(3) with time zone'), 'BlockState': ('text',),
}
COLUMN = {'time': 'ts'}  # every other attribute has the name of its column


def snake(name):
    return re.sub(r'(?<!^)(?=[A-Z])', '_', name).lower()


def read(path):
    """Return {class: [(attribute, type, optional)]} and the lines with multiplicities."""
    text = open(path, encoding='utf-8').read().replace('<U+00A0>', '')
    classes = {}
    for name, body in re.findall(r'^(?:abstract )?class (\w+)[^{\n]*\{\n(.*?)^\}', text, re.S | re.M):
        classes[name] = [(a, t, bool(o)) for a, t, o in re.findall(r'^\s*-(\w+): (\w+)( \[0\.\.1\])?$', body, re.M)]
    return classes, re.findall(r'^(\w+) "([^"]+)" \S+ "([^"]+)" (\w+)', text, re.M)


def multiplicity(tables, a, b):
    """The multiplicities that the keys of the database give to the line between tables a and b."""
    def unique(name, link):
        return any(set(key) <= set(link['columns']) for key in [tables[name]['primary']] + tables[name]['unique'])

    def many(name, link):
        return '0..1' if unique(name, link) else '0..*'

    def link_to(name, parent):
        return next((link for link in tables[name]['links'] if link['parent'] == parent), None)

    for child, parent in ((a, b), (b, a)):
        link = link_to(child, parent)
        if link:
            ends = {child: many(child, link), parent: '1' if is_required(tables[child], own_columns(link)) else '0..1'}
            return ends[a], ends[b]
    for name in tables:  # two tables that meet in a third one
        to_a, to_b = link_to(name, a), link_to(name, b)
        if to_a and to_b:
            return many(name, to_b), many(name, to_a)
    return None


def main():
    tables = load()
    classes, lines = read(sys.argv[1])
    problems = []
    if set(classes) != set(TABLE) | SERVICES:
        problems.append(f'different classes: {set(classes) ^ (set(TABLE) | SERVICES)}')
    count = 0
    for name in set(classes) & set(TABLE):
        columns = {c['name']: c for c in tables[TABLE[name]]['columns']}
        for attribute, type_, optional in classes[name]:
            count += 1
            column = columns.get(COLUMN.get(attribute, snake(attribute)))
            if not column:
                problems.append(f'{name}.{attribute}: no such column in {TABLE[name]}')
            elif column['type'] not in TYPE.get(type_, (snake(type_),)):
                problems.append(f"{name}.{attribute}: {type_}, but the column is {column['type']}")
            elif optional == column['required']:
                problems.append(f'{name}.{attribute}: [0..1] does not match the column')
    for a, at_a, at_b, b in lines:
        expected = multiplicity(tables, TABLE[a], TABLE[b])
        if expected != (at_a, at_b):
            problems.append(f'{a} "{at_a}" - "{at_b}" {b}: the database gives {expected}')
    print(f'{len(classes)} classes, {count} attributes and {len(lines)} lines with multiplicities: {len(problems)} problems')
    print('\n'.join(problems), end='')
    return bool(problems)


if __name__ == '__main__':
    sys.exit(main())
