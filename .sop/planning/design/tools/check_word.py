"""Compare the finished Word file with the tested database, both diagrams and itself.

    python3 tools/check_word.py ../../../report/Sentry-Loop-class-diagram-and-database.docx

It reads only the file, and asks the database in its own way. So it also finds mistakes in make_word.py.
"""
import re
import subprocess
import sys
import zlib
from collections import Counter
from pathlib import Path

from docx import Document
from docx.oxml.ns import qn
from docx.table import Table

from check_class_diagram import SERVICES, TABLE, read, snake
from database import COLUMNS, ENUMS, GROUPS, KEYS, TABLES, TEXTS, query
from make_tables import RULES

DESIGN = Path(__file__).parent.parent
BASIC_TYPES = {'String', 'Integer', 'DateTime', 'Boolean', 'IPAddress', 'IPRange'}  # of the class diagram
NUMBERS = {4: 'four', 5: 'five', 6: 'six', 7: 'seven', 15: 'fifteen'}
ON_DELETE = {'c': 'Deleted too', 'n': 'Kept without link', 'a': 'Refused', 'r': 'Refused'}
UNWANTED = re.compile(r'\b(breach\w*|compromis\w*|hack\w*|successful\w*|guarantee\w*|implemented|todo|tbd|error!'
                      r'|colour\w*|\w*organis\w*|modelling|behaviour\w*|centre\w*|licence\w*)', re.I)

LINKS = """
  SELECT c.relname AS child, p.relname AS parent, k.confdeltype AS on_delete,
         EXISTS (SELECT FROM pg_attribute a
                 WHERE a.attrelid = k.conrelid AND a.attnum = ANY (k.conkey) AND NOT a.attnotnull) AS can_be_empty,
         EXISTS (SELECT FROM pg_index i WHERE i.indrelid = k.conrelid AND i.indisunique AND i.indpred IS NULL
                 AND i.indkey::int2[] <@ k.conkey) AS only_once
  FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid JOIN pg_class p ON p.oid = k.confrelid
  WHERE k.contype = 'f' AND k.connamespace = 'public'::regnamespace"""
NATURAL_KEYS = """
  SELECT c.relname AS name FROM pg_class c JOIN pg_constraint k ON k.conrelid = c.oid AND k.contype = 'p'
  LEFT JOIN pg_attrdef d ON d.adrelid = c.oid AND k.conkey = ARRAY[d.adnum]
  WHERE c.relnamespace = 'public'::regnamespace
    AND pg_get_expr(d.adbin, d.adrelid) IS DISTINCT FROM 'gen_random_uuid()'"""
VALUE_LISTS = """
  SELECT conname AS name, pg_get_constraintdef(oid) AS rule FROM pg_constraint
  WHERE conname IN ('attack_class_known', 'blocks_state_check')"""

problems = []


def compare(what, word, source):
    """Note every item that only one of two lists has. The order does not count."""
    word, source = Counter(word), Counter(source)
    problems.extend(f'{what}: only in the Word file: {item}' for item in (word - source).elements())
    problems.extend(f'{what}: missing in the Word file: {item}' for item in (source - word).elements())


class Word:
    """The contents of the file: captions in order, the rows of each table by its caption, and the text."""

    def __init__(self, path):
        self.doc = Document(path)
        self.captions, self.tables, self.text, self.references = [], {}, '', []
        before = None
        for item in self.doc.iter_inner_content():
            if isinstance(item, Table):
                if not before or before[0] != 'Table':
                    raise SystemExit('a table has no caption above it')
                self.tables[before[2]] = [[self.shown(cell) for cell in row.tc_lst] for row in item._tbl.tr_lst]
                before = None
                continue
            text = self.shown(item._p)
            before = None
            if item.style.name == 'Caption':
                kind, number, title = re.fullmatch(r'(Figure|Table) (\d+): (.+)', text).groups()
                before = kind, int(number), title
                self.captions.append(before)
            elif item.style.name == 'Reference':
                self.references.append(text)
            else:
                self.text += text + '\n'

    @staticmethod
    def shown(element):
        return ''.join(t.text or '' for t in element.iter(qn('w:t')))

    def rows(self, title):
        return [tuple(row) for row in self.tables[title][1:]]


def captions_and_links(word):
    for kind in ('Figure', 'Table'):
        numbers = [number for k, number, _ in word.captions if k == kind]
        if numbers != list(range(1, len(numbers) + 1)):
            problems.append(f'{kind} numbers are not in order: {numbers}')
    mentions = re.findall(r'(Figure|Table) (\d+)(?: to Table (\d+))?', word.text)
    compare('mentioned in the text', {(kind, n) for kind, first, last in mentions
                                      for n in range(int(first), int(last or first) + 1)},
            {(kind, number) for kind, number, _ in word.captions})
    xml = word.doc.element.xml
    targets = {name: ''.join(re.findall(r'<w:t(?: [^>]*)?>([^<]*)</w:t>', part)) for name, part in
               re.findall(r'<w:bookmarkStart [^>]*w:name="(_Ref\d+)"/>(.*?)<w:bookmarkEnd', xml, re.S)}
    for name, shown in re.findall(r'REF (_Ref\d+) \\h </w:instrText>.*?<w:t[^>]*>([^<]*)</w:t>', xml, re.S):
        if targets.get(name) != shown:
            problems.append(f'a link shows {shown}, but its target is {targets.get(name)}')
    cited = list(dict.fromkeys(re.findall(r'\[(\d+)\]', word.text)))
    listed = [re.match(r'\[(\d+)\]', text)[1] for text in word.references]
    if not cited == listed == [str(n) for n in range(1, len(listed) + 1)]:
        problems.append(f'sources: the text uses {cited}, and the list has {listed}')


def column_tables(word):
    abouts = {row['table']: row['description'] for row in query(TEXTS)}
    columns, primary, foreign, arrows = [], [], [], []
    for name in TABLES:
        (about,), header, *rows = word.tables[f'Columns of {name}']
        rules = rows.pop()[0].split(': ', 1)[1] if len(rows[-1]) == 1 else ''
        compare(f'texts of {name}', [about, rules], [abouts[name], ' '.join(RULES[name]).replace('`', '')])
        compare(f'header of {name}', header, ['Column', 'Type', 'Key', 'Required', 'Description'])
        for number, (column, type_, key, required, description) in enumerate(rows):
            columns.append((name, number, column, type_.lower(), required, description))
            primary += [(name, column)] * ('PK' in key)
            foreign += [(name, column)] * ('FK' in key)
            arrows += [(name, column, key.split('→ ')[1])] if '→' in key else []
    source, count = [], Counter()
    for c in query(COLUMNS):
        type_ = re.sub(r'^timestamp(.*) with time zone$', r'timestamptz\1', c['type'])
        source.append((c['table'], count[c['table']], c['name'], type_, 'Yes' if c['required'] else 'No', c['description']))
        count[c['table']] += 1
    compare('columns', columns, source)
    keys = query(KEYS)
    compare('primary keys', primary, [(k['table'], c) for k in keys if k['kind'] == 'p' for c in k['columns']])
    links = [k for k in keys if k['kind'] == 'f']
    compare('foreign keys', foreign, {(k['table'], c) for k in links for c in k['columns']})
    compare('arrows', [(table, parent) for table, _, parent in arrows], [(k['table'], k['parent']) for k in links])
    for table, column, parent in arrows:
        if not any(k['table'] == table and k['parent'] == parent and column in k['columns'] for k in links):
            problems.append(f'arrow of {table}.{column}: this column is not part of the link to {parent}')
    return columns


def class_tables(word, values):
    path = DESIGN / 'diagrams' / 'class-diagram.puml'
    source = path.read_text(encoding='utf-8').replace('<U+00A0>', '')
    classes, _ = read(path)
    compare('classes', [(name, table) for name, _, table in word.rows('Classes in the diagram')],
            [(name, TABLE.get(name, '–')) for name in classes])
    operations = [(name, operation) for name, body in re.findall(r'^(?:abstract )?class (\w+)[^{\n]*\{\n(.*?)^\}', source,
                                                                 re.S | re.M)
                  for operation in re.findall(r'^\s*\+(\w+\(.*?\))', body, re.M)]
    for title, services in (('Operations of the data classes', False), ('Operations of the services', True)):
        compare(title, [row[:2] for row in word.rows(title)],
                [(name, operation) for name, operation in operations if (name in SERVICES) == services])
    lines = []
    for a, at_a, arrow, at_b, b in re.findall(r'^(\w+) "([^"]+)" (\S+) "([^"]+)" (\w+)', source, re.M):
        kind = {'*': 'Composition', 'o': 'Aggregation'}.get(arrow[0], 'Association')
        lines.append((kind, a if kind != 'Association' else '', tuple(sorted([(a, at_a), (b, at_b)]))))
    parent, children = zip(*re.findall(r'^(\w+) <\|-- (\w+)', source, re.M))
    lines.append(('Generalization', parent[0], tuple(sorted(children))))
    shown = []
    for names, kind, numbers, _ in word.rows('Relationships between the data classes'):
        first, second = names.split(' – ')
        if kind == 'Generalization':
            shown.append((kind, first, tuple(sorted(second.split(', ')))))
        else:
            ends = tuple(sorted(zip((first, second), numbers.split(' – '))))
            shown.append((kind, first if kind != 'Association' else '', ends))
    compare('relationships of classes', shown, lines)
    used = {type_ for attributes in classes.values() for _, type_, _ in attributes} - BASIC_TYPES
    compare('enumerations', word.rows('Enumerations in the class diagram'),
            [(name, ', '.join(values[snake(name)])) for name in used])
    return len(operations)


def types_and_groups(word, columns, enums, attack_classes):
    compare('enumerated types', word.rows('Enumerated types'), [(name, ', '.join(v)) for name, v in enums.items()])
    used = {type_.upper() for _, _, _, type_, _, _ in columns if type_ not in enums and type_ != 'attack_class'}
    rows = word.rows('Standard data types')
    compare('standard types', {name for first, _ in rows for name in first.split(', ')}
            | {name for name in used for _, text in rows if name in text.split()}, used)
    compare('groups', [row[:2] for row in word.rows('Table groups')], [(name, ', '.join(t)) for name, _, t in GROUPS])
    sentence = re.search(r'The type attack_class is .*', word.text)[0]
    compare('attack classes in the text', [w for w in re.findall(r'\w+', sentence) if w in attack_classes], attack_classes)


def links_of_tables(word):
    links = query(LINKS)
    source = [(link['parent'], link['child'],
               f"{'0..1' if link['can_be_empty'] else '1'} : {'0..1' if link['only_once'] else 'N'}",
               ON_DELETE[link['on_delete']]) for link in links]
    compare('relationships of tables', [row[:3] + row[4:] for row in word.rows('Relationships between the tables')], source)
    erd = (DESIGN / 'diagrams' / 'erd.puml').read_text(encoding='utf-8')
    drawn = {frozenset(line) for line in re.findall(r'^(\w+) [|}]\S+[|{] (\w+)$', erd, re.M)}
    number, names = re.search(r'(\w+) tables are drawn without their line to sites.*?: (.+?)\. ', word.text).groups()
    names = re.split(', | and ', names)
    compare('lines that the ERD leaves out', [frozenset((name, 'sites')) for name in names],
            {frozenset((link['parent'], link['child'])) for link in links} - drawn)
    compare('number of these lines', [number.lower()], [NUMBERS[len(names)]])
    return len(links)


def numbers_in_text(word, columns, links, enums, tests):
    tenant = {table for table, _, column, *_ in columns if column == 'org_id'}
    natural = {row['name'] for row in query(NATURAL_KEYS)}
    names = ' and '.join(', '.join(name for name in TABLES if name in natural).rsplit(', ', 1))
    for pattern, expected in [
        (r'schema has (\d+) tables with (\d+) columns in total, connected by (\d+) foreign keys',
         (len(TABLES), len(columns), links)),
        (r'checked with (\d+) tests', tests),
        (r'its (\d+) enumerated types', len(enums)),
        (r'The (\d+) tables that hold the data of one customer have the column org_id', len(tenant)),
        (r'The (\d+) tables with org_id show only', len(tenant)),
        (r'The other (\w+) tables have no org_id', NUMBERS[len(TABLES) - len(tenant)]),
        (r'The other (\w+) tables use a key that the data already has: ([^.]+)\.', (NUMBERS[len(natural)], names)),
        (r'shows the (\d+) most important ones', len(TABLE) + len(SERVICES)),
        (r'(\w+) classes hold data', NUMBERS[len(TABLE)].capitalize()),
        (r'The other (\w+) classes are services', NUMBERS[len(SERVICES)]),
    ]:
        expected = tuple(map(str, expected)) if isinstance(expected, tuple) else str(expected)
        compare(f'numbers in the text ({pattern[:40]}…)', re.findall(pattern, word.text), [expected])


def pictures(word, folder):
    """The figures must be the approved images, and these must be made from the current sources."""
    images = {rel.target_part.blob for rel in word.doc.part.rels.values() if rel.reltype.endswith('/image')}
    for name in ('class-diagram', 'erd'):
        image = (DESIGN / 'diagrams' / f'{name}.png').read_bytes()
        source = (DESIGN / 'diagrams' / f'{name}.puml').read_text(encoding='utf-8').strip()
        source = source.removeprefix('@startuml')  # the image has the resolution in the line after this one
        if image not in images:
            problems.append(f'{name}.png is not in the Word file')
        packed = image[image.index(b'plantuml\0') + len(b'plantuml\0') + 4:]  # PlantUML puts its source into the image
        if source not in zlib.decompressobj().decompress(packed).decode():
            problems.append(f'{name}.png was not made from the current {name}.puml')
        for file in (f'{name}.png', f'{name}.svg'):
            if (folder / file).read_bytes() != (DESIGN / 'diagrams' / file).read_bytes():
                problems.append(f'{folder / file} is not the approved image')
    compare('number of pictures', [len(images)], [2])


def wording(word):
    everything = '\n'.join([word.text, *word.references, *(title for _, _, title in word.captions),
                            *(cell for rows in word.tables.values() for row in rows for cell in row)])
    problems.extend(f'unwanted word: {match}' for match in UNWANTED.findall(everything))
    about = word.doc.core_properties
    problems.extend(f'the file names a person or has a comment: {text}' for text in
                    (about.author, about.last_modified_by, about.comments, about.keywords) if text)


def main():
    word = Word(sys.argv[1])
    enums = {row['name']: row['values'] for row in query(ENUMS)}
    lists = {row['name']: re.findall(r"'(\w+)'", row['rule']) for row in query(VALUE_LISTS)}
    values = {**enums, 'attack_class': lists['attack_class_known'], 'block_state': lists['blocks_state_check']}
    output = subprocess.run(['psql', '-qAtX', '-v', 'ON_ERROR_STOP=1', '-f', DESIGN / 'schema-test.sql'],
                            capture_output=True, text=True, check=True).stdout
    tests = output.split()[-1]
    captions_and_links(word)
    columns = column_tables(word)
    operations = class_tables(word, values)
    types_and_groups(word, columns, enums, values['attack_class'])
    links = links_of_tables(word)
    numbers_in_text(word, columns, links, enums, tests)
    pictures(word, Path(sys.argv[1]).parent / 'images')
    wording(word)
    print(f'{len(TABLES)} column tables with {len(columns)} columns, {links} links, {len(TABLE) + len(SERVICES)} classes, '
          f'{operations} operations, {len(word.captions)} captions, {len(word.references)} sources: {len(problems)} problems')
    print('\n'.join(problems), end='')
    return bool(problems)


if __name__ == '__main__':
    sys.exit(main())
