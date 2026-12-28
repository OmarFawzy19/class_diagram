"""Write the Word file with report sections 4.3.3.1, 4.3.5.1 and 4.3.5.2.

    python3 tools/make_word.py ../../../report/Sentry-Loop-class-diagram-and-database.docx

The columns, types, keys and numbers come from the tested database, and the figures from the folder diagrams.
"""
import shutil
import sys
from pathlib import Path

from check_class_diagram import TABLE, read
from database import ENUMS, GROUPS, TABLES, is_required, load, own_columns, query
from make_erd import repeats_site
from make_tables import RULES, parent, type_name
from word_file import WordFile

DIAGRAMS = Path(__file__).parent.parent / 'diagrams'
TESTS = 140  # in schema-test.sql. check_word.py compares it

SOURCES = {
    'uml': 'Object Management Group, “OMG Unified Modeling Language (OMG UML), version 2.5.1,” formal/2017-12-05, '
           'Dec. 2017. [Online]. Available: https://www.omg.org/spec/UML/2.5.1',
    'plantuml': 'PlantUML. [Online]. Available: https://plantuml.com',
    'codd': 'E. F. Codd, “A relational model of data for large shared data banks,” <i>Communications of the ACM</i>, vol. '
            '13, no. 6, pp. 377–387, Jun. 1970, doi: 10.1145/362384.362685.',
    'postgres': 'The PostgreSQL Global Development Group, “PostgreSQL 16 Documentation.” [Online]. Available: '
                'https://www.postgresql.org/docs/16/',
    'elmasri': 'R. Elmasri and S. B. Navathe, <i>Fundamentals of Database Systems</i>, 7th ed. Pearson, 2016.',
    'chen': 'P. P.-S. Chen, “The entity-relationship model: toward a unified view of data,” <i>ACM Transactions on '
            'Database Systems</i>, vol. 1, no. 1, pp. 9–36, Mar. 1976, doi: 10.1145/320434.320440.',
    'everest': 'G. C. Everest, “Basic data structure models explained with a common example,” in <i>Proc. Fifth '
               'Texas Conference on Computing Systems</i>, Austin, TX, USA, 1976, pp. 39–46.',
}

# Section 4.3.3.1

UML_SYMBOLS = [
    ('– and + before a name', 'Private attribute, public operation'),
    ('[0..1] after a type', 'The value can be empty'),
    ('[*] after a type', 'The operation returns any number of results'),
    ('1, 0..1 and 0..* at a line', 'Multiplicity: exactly one, at most one, or any number of objects'),
    ('Solid line', 'Association: the objects are connected. An open arrow shows that only one side knows the other'),
    ('Filled diamond', 'Composition: the part belongs to one whole and is deleted with it'),
    ('Hollow diamond', 'Aggregation: a group whose members can also exist alone'),
    ('Hollow triangle', 'Generalization: the class is a special kind of the class at the triangle'),
    ('Dashed arrow', 'Dependency: the class uses the other class. «create» means that it creates the object'),
    ('Dashed line without arrow', 'Connects the association class Membership to its association'),
    ('Name in italics', 'Abstract class: it has no objects of its own'),
    ('«service»', 'A class that does work and stores no data'),
]
CLASSES = {
    'Organization': 'A customer: a team or a company',
    'User': 'A person who can sign in',
    'Membership': 'The role of a user in one organization',
    'Site': 'One protected web application',
    'Event': 'The metadata of one request to a site',
    'Rule': 'A pattern or a limit to look for',
    'Detection': 'One rule that matched one event',
    'Incident': 'Detections with the same site, IP address and attack class',
    'Finding': 'A known weakness of a site (abstract class)',
    'CodeFinding': 'A weakness in the source code',
    'DependencyFinding': 'An installed package with a published warning',
    'AuditFinding': 'A weakness seen from outside on a verified domain',
    'Action': 'What the agent proposes for an incident',
    'Approval': 'The decision of a person about an action',
    'Block': 'A block or a rate limit with an end time',
    'Detector': 'Service that checks events against the rules',
    'IncidentBuilder': 'Service that groups detections into incidents and looks for a matching finding',
    'FindingsIndex': 'Service that keeps one list of all findings',
    'Agent': 'Service that proposes an action, with or without a language model',
    'Executor': 'Service that applies and ends actions. Nothing else can block a visitor',
}
DATA_OPERATIONS = [
    ('Site', 'setMode(mode)', 'Switches the site between `monitor` and `enforce`'),
    ('Rule', 'matches(event)', 'Tells if the event matches the rule'),
    ('Incident', 'isOpen()', 'Tells if the incident is still open'),
    ('Finding', 'isOpen()', 'Tells if the weakness is still open'),
    ('Action', 'isEnforcing()', 'Tells if the action blocks or limits a visitor'),
    ('Approval', 'decide(user, decision)', 'Stores the decision of a user'),
    ('Block', 'isActive()', 'Tells if the block still applies'),
]
SERVICE_OPERATIONS = [
    ('Detector', 'evaluate(event)', 'Compares the event with the rules and creates a detection for each match'),
    ('IncidentBuilder', 'record(detection)', 'Adds the detection to the open incident with the same site, address and '
                                             'attack class, or opens a new incident'),
    ('IncidentBuilder', 'correlate(incident)', 'Links the incident to an open finding on the same route or package, if '
                                               'there is one'),
    ('IncidentBuilder', 'closeQuiet()', 'Closes the incidents that had no new detection for some time'),
    ('FindingsIndex', 'reconcile()', 'Updates the list from the three kinds of findings'),
    ('FindingsIndex', 'findOpen(incident)', 'Returns an open finding that matches the incident, if there is one'),
    ('Agent', 'decide(incident)', 'Proposes an action. It uses a language model, or a fixed table if there is no model'),
    ('Agent', 'validate(answer)', 'Checks the answer of the model before it is used'),
    ('Executor', 'apply(action)', 'Applies the action, and creates a block if one is needed'),
    ('Executor', 'requestApproval(action)', 'Asks a person to decide about the action'),
    ('Executor', 'undo(action, user)', 'Ends the action early, because a user asks for it'),
    ('Executor', 'expireDue()', 'Ends all actions whose time is over'),
]
RELATIONS = [
    ('Organization', 'Site', 'Composition', 'Each site belongs to one organization'),
    ('User', 'Organization', 'Association', 'A user can belong to several organizations. Membership holds the role in '
                                            'each one'),
    ('User', 'Approval', 'Association', 'A user decides about actions. A request that expired names no user'),
    ('Site', 'Event', 'Composition', 'Each event belongs to one site'),
    ('Site', 'Incident', 'Composition', 'Each incident belongs to one site'),
    ('Site', 'Finding', 'Composition', 'Each finding belongs to one site'),
    ('Event', 'Detection', 'Association', 'An event can match several rules. A detection can lose its event, because '
                                          'events are deleted first'),
    ('Rule', 'Detection', 'Association', 'Every detection names the rule that matched'),
    ('Incident', 'Detection', 'Aggregation', 'An incident groups detections'),
    ('Incident', 'Finding', 'Association', 'The known weakness that the requests targeted, if there is one'),
    ('Incident', 'Action', 'Association', 'The agent proposes one action. A person can add more'),
    ('Action', 'Approval', 'Association', 'Only some actions wait for a person'),
    ('Action', 'Block', 'Association', 'Only a temporary block or a rate limit creates a block'),
]
ENUMERATIONS = ['AttackClass', 'Severity', 'SiteMode', 'FindingStatus', 'ActionKind', 'ActionState', 'ApprovalDecision',
                'BlockKind', 'BlockState', 'MembershipRole']
ATTACK_CLASSES = ['sqli', 'xss', 'path_traversal', 'cmdi', 'scanner', 'brute_force', 'rate_abuse', 'manual']
BLOCK_STATES = ['active', 'expired', 'undone']

# Section 4.3.5.1

COLUMN_WIDTHS = 30.5, 29, 30, 15.8, 53.9  # found by calculating which widths need the fewest lines of text
GROUP_PURPOSE = {
    'Tenancy': 'Who the customers are, and which sites they protect',
    'Runtime': 'What happens on the protected sites',
    'Static analysis': 'Weaknesses in the code, the packages and the domain',
    'Correlation': 'One list of all weaknesses',
    'Enforcement': 'What is done about an incident',
    'Delivery and record': 'Messages to the users, and the audit log',
}
STANDARD_TYPES = [
    ('UUID', 'Ids'),
    ('TEXT, CITEXT', 'Text. CITEXT ignores the difference between capital and small letters, which suits email addresses'),
    ('SMALLINT, INTEGER, BIGINT', 'Whole numbers of different sizes'),
    ('NUMERIC(10,6)', 'An exact number with six decimal places, used for costs'),
    ('BOOLEAN', 'True or false'),
    ('TIMESTAMPTZ', 'An exact moment, the same in every time zone. TIMESTAMPTZ(3) is exact to the millisecond'),
    ('INET, CIDR', 'One IP address, a range of IP addresses'),
    ('JSONB', 'Small sets of named values, such as the headers of a request'),
    ('INTEGER[]', 'A list of whole numbers'),
]
COPIES = [
    ('`org_id` and `site_id` in most tables', 'Tenant isolation',
     'They are part of the foreign keys, so a wrong value is refused'),
    ('Time, address and route in `detections`', 'The event is deleted first', 'They are written once and never changed'),
    ('Attack class and severity in `detections`', 'A rule can change later, but the history must not',
     'They are written once and never changed'),
    ('`detection_count` and `correlated` in `incidents`', 'Detections and findings can be deleted',
     'The incident service updates them in the same step'),
    ('All columns of `findings_index`', 'An incident finds its weakness with one search',
     'The incident service rebuilds them from the three finding tables'),
    ('Rate and end time in `blocks`, attack class in `actions`', 'The blocklist is read from few tables',
     'They are written in one step when the row is added'),
]

# Section 4.3.5.2

ERD_SYMBOLS = [
    ('Two short lines', 'Exactly one'),
    ('Circle and short line', 'Zero or one'),
    ('Circle and crow’s foot', 'Zero or many'),
    ('Dot before a column', 'The column must have a value'),
    ('PK, FK', 'Primary key, foreign key'),
    ('Color of a table', 'Its group, as in the legend'),
]
LINKS = {
    ('orgs', 'memberships'): 'An organization has members',
    ('orgs', 'sites'): 'An organization protects its sites',
    ('orgs', 'audit_log'): 'The audit log belongs to an organization',
    ('users', 'memberships'): 'A user can belong to many organizations',
    ('users', 'approvals'): 'A user decides about an action',
    ('memberships', 'devices'): 'A member can have several devices',
    ('memberships', 'notifications'): 'A member receives messages',
    ('sites', 'site_keys'): 'The SDK of a site signs in with a key',
    ('sites', 'events'): 'A site receives requests',
    ('sites', 'detections'): 'Rules match requests to a site',
    ('sites', 'incidents'): 'An incident belongs to one site',
    ('sites', 'rule_settings'): 'A site can change the settings of a rule',
    ('sites', 'repos'): 'The code of a site is in a repository',
    ('sites', 'scans'): 'A scan checks the code of a site',
    ('sites', 'code_findings'): 'A site can have weaknesses in its code',
    ('sites', 'dep_findings'): 'A site can use packages with a warning',
    ('sites', 'audit_findings'): 'A site can have weaknesses on its domain',
    ('sites', 'domain_verifications'): 'The domains of a site are verified',
    ('sites', 'findings_index'): 'The index lists the weaknesses of a site',
    ('sites', 'actions'): 'An action protects one site',
    ('sites', 'blocks'): 'A block applies to one site',
    ('sites', 'allowlist'): 'A site lists addresses to never block',
    ('events', 'detections'): 'A request can match several rules',
    ('rules', 'detections'): 'A rule can match many requests',
    ('rules', 'rule_settings'): 'A rule can be changed for each site',
    ('detections', 'incident_detections'): 'A detection is in at most one incident',
    ('incidents', 'incident_detections'): 'An incident groups detections',
    ('repos', 'scans'): 'The commits of a repository are scanned',
    ('repos', 'dep_findings'): 'A repository uses packages with a warning',
    ('scans', 'code_findings'): 'A scan finds weaknesses in the code',
    ('advisories', 'dep_findings'): 'A warning applies to installed packages',
    ('domain_verifications', 'audit_findings'): 'A verified domain can have weaknesses',
    ('code_findings', 'findings_index'): 'A code finding is listed in the index',
    ('dep_findings', 'findings_index'): 'A dependency finding is listed in the index',
    ('audit_findings', 'findings_index'): 'An audit finding is listed in the index',
    ('findings_index', 'incidents'): 'An incident can match a known weakness',
    ('incidents', 'actions'): 'An incident is answered with actions',
    ('incidents', 'agent_calls'): 'Every decision of the agent is recorded',
    ('incidents', 'notifications'): 'Members get messages about an incident',
    ('actions', 'approvals'): 'Some actions wait for a person',
    ('actions', 'blocks'): 'Some actions create a block',
}
ON_DELETE = {'c': 'Deleted too', 'n': 'Kept without link', 'a': 'Refused', 'r': 'Refused'}

WORDS = 'zero one two three four five six seven eight nine'.split()


def names(items):
    """Join names as in a sentence: `a`, `b` and `c`."""
    items = [f'`{item}`' for item in items]
    return ', '.join(items[:-1]) + f' and {items[-1]}'


def plain(text):
    return text.replace('`', '')


def enum_values(name, enums):
    return {'AttackClass': ATTACK_CLASSES, 'BlockState': BLOCK_STATES}.get(name) or enums[
        ''.join(f'_{c.lower()}' if c.isupper() else c for c in name).lstrip('_')]


def class_diagram(word, enums):
    classes, lines = read(DIAGRAMS / 'class-diagram.puml')
    word.heading(3, '4.3.3 Structural Modeling')
    word.text('Structural modeling describes the parts of a system and how they are connected. It shows what the system '
              'consists of, not the order in which things happen. This section presents the structure of Sentry Loop as a '
              'class diagram.')
    word.heading(4, '4.3.3.1 Class Diagram')
    word.text('A class diagram shows the classes of a system, their attributes and operations, and the relationships '
              'between them [@uml]. {class_diagram} shows the proposed class diagram of Sentry Loop. It uses the Unified '
              'Modeling Language (UML) and was drawn with PlantUML [@plantuml]. The project is still in the design stage, '
              'so the diagram shows the planned structure, not finished code.')
    word.text(f'The complete system is planned with about 300 classes, which is too many for one readable diagram. '
              f'{{class_diagram}} shows the {len(classes)} most important ones. Fifteen classes hold data. Their objects '
              'are stored in the database that section 4.3.5 describes. The other five classes are services, which do the '
              'work. {uml_symbols} explains the symbols. The colors show the topic of each class:', keep=True)
    word.bullets('Blue: the customers, their users and their sites',
                 'Orange: the live requests, and what is detected in them',
                 'Green: the known weaknesses of a site',
                 'Pink: the response to an incident',
                 'White: the services')
    word.table('uml_symbols', 'Symbols in the class diagram', ('Symbol', 'Meaning'), UML_SYMBOLS, (45, 114))
    word.text('The relationship between `Incident` and `Finding` is the center of the design. It connects live requests '
              'that look like an attack to a known weakness in the same route or package.')
    word.figure('class_diagram', DIAGRAMS / 'class-diagram.png', 'Proposed class diagram of Sentry Loop',
                'UML class diagram with 20 classes: 15 data classes and 5 services. Organization has sites, a site has '
                'events, incidents and findings, and an incident can be linked to a finding and leads to actions.', 260)

    word.heading(5, 'Classes')
    word.text('{classes} describes the classes. The last column names the database table that stores the objects. '
              'Services have no table.', keep=True)
    word.table('classes', 'Classes in the diagram', ('Class', 'Description', 'Database table'),
               [(name, text, TABLE.get(name, '–')) for name, text in CLASSES.items()], (36, 88, 35))
    word.heading(5, 'Operations')
    word.text('{data_operations} and {service_operations} explain what each operation does.', keep=True)
    header, widths = ('Class', 'Operation', 'What it does'), (30, 41, 88)
    word.table('data_operations', 'Operations of the data classes', header, DATA_OPERATIONS, widths)
    word.table('service_operations', 'Operations of the services', header, SERVICE_OPERATIONS, widths)
    word.heading(5, 'Relationships')
    word.text('{relations} explains the lines between the classes that hold data. The multiplicities follow the order of '
              'the two classes.', keep=True)
    numbers = {(a, b): (at_a, at_b) for a, at_a, at_b, b in lines}
    numbers.update({(b, a): (at_b, at_a) for (a, b), (at_a, at_b) in list(numbers.items())})
    word.table('relations', 'Relationships between the data classes', ('Classes', 'Type', 'Multiplicity', 'Meaning'),
               [(f'{a} – {b}', kind, ' – '.join(numbers[a, b]), text) for a, b, kind, text in RELATIONS]
               + [('Finding – CodeFinding, DependencyFinding, AuditFinding', 'Generalization', '–',
                   'Every finding is one of these three kinds')], (42, 27, 23, 67))
    word.text('The dashed arrows show how the services use the other classes. `Detector` reads an event and the rules, and '
              'creates detections. `IncidentBuilder` groups the detections into incidents and asks `FindingsIndex` for a '
              'matching finding. `Agent` reads the incident and creates an action. `Executor` applies the action, and '
              'creates an approval or a block when one is needed.')
    word.heading(5, 'Enumerations')
    word.text('Some attributes accept only a fixed set of values. {enumerations} lists these types.', keep=True)
    word.table('enumerations', 'Enumerations in the class diagram', ('Type', 'Values'),
               [(name, ', '.join(enum_values(name, enums))) for name in ENUMERATIONS], (38, 121))
    word.heading(5, 'Design choices')
    word.bullets('`Finding` is an abstract class. Every finding is one of three kinds, and the common attributes are '
                 'written only once.',
                 'Only `Executor` can create a block. `Agent` can propose an action, but it has no connection to `Block`.',
                 '`Membership` is an association class, because a role depends on both the user and the organization. A '
                 'user can be the owner of one organization and a member of another.',
                 'Each service stands for several smaller classes and functions of the complete system.',
                 'The attribute `id` is left out, because every object has its own identity in UML. Only the id of a rule '
                 'is shown, because it is a readable name.',
                 'The software development kit (SDK), the code scanner and the notifications are not shown, so that the '
                 'diagram fits on one page.')


def database_schema(word, tables, enums):
    columns = sum(len(table['columns']) for table in tables.values())
    links = sum(len(table['links']) for table in tables.values())
    tenant = [name for name in TABLES if any(c['name'] == 'org_id' for c in tables[name]['columns'])]
    natural = [name for name in TABLES if tables[name]['primary'] != ['id'] or name in ('rules', 'advisories')]
    word.heading(3, '4.3.5 Data Modeling')
    word.text('Data modeling describes which data a system stores and how the data is connected. This section presents the '
              'proposed database of Sentry Loop in two parts. The database schema lists every table and column. The '
              'entity-relationship diagram shows how the tables are connected.')
    word.heading(4, '4.3.5.1 Database Schema')
    word.text(f'Sentry Loop will store its data in PostgreSQL, a relational database. In the relational model, data is '
              f'kept in tables, and keys connect the tables [@codd]. The proposed schema has {len(tables)} tables with '
              f'{columns} columns in total, connected by {links} foreign keys. {{groups}} shows the tables in six groups. '
              'Each group has its own color in the diagrams.')
    word.text(f'The schema is written as an SQL script. The script was loaded into PostgreSQL 16 and checked with {TESTS} '
              'tests. The tests store correct data, and then try to store wrong data. They check only the schema, because '
              'the other parts of the system are not built yet.')
    word.table('groups', 'Table groups', ('Group', 'Tables', 'Purpose'),
               [(group, ', '.join(members), GROUP_PURPOSE[group]) for group, _, members in GROUPS], (32, 75, 52))
    word.heading(5, 'Naming and keys')
    word.bullets('Names are in English and in small letters, with an underscore between the words. Most table names are '
                 'plural.',
                 f'The primary key of most tables is a random UUID, which does not reveal how many rows exist. '
                 f'The other {WORDS[len(natural)]} tables use a key that the data already has: {names(natural)}.',
                 'Every time is stored as an exact moment (TIMESTAMPTZ), so different time zones cause no mistakes.',
                 f'The {len(tenant)} tables that hold the data of one customer have the column `org_id`, which names the '
                 'organization.')
    word.heading(5, 'Data types')
    word.text(f'{{standard_types}} lists the standard PostgreSQL types in the schema [@postgres]. {{enum_types}} lists its '
              f'{len(enums)} enumerated types. A column with an enumerated type accepts only the values in the list.',
              keep=True)
    word.table('standard_types', 'Standard data types', ('Type', 'Used for'), STANDARD_TYPES, (50, 109))
    word.table('enum_types', 'Enumerated types', ('Type', 'Values'),
               [(name, ', '.join(values)) for name, values in enums.items()], (42, 117))
    word.text('The type `attack_class` is a text with a fixed list of eight values: `sqli` (SQL injection), `xss` '
              '(cross-site scripting), `path_traversal`, `cmdi` (command injection), `scanner`, `brute_force`, '
              '`rate_abuse` and `manual`.')
    word.heading(5, 'How to read the tables')
    word.text(f'{{{TABLES[0]}}} to {{{TABLES[-1]}}} describe all columns. PK means primary key and FK means foreign key. '
              'The arrow names the table that a foreign key points to. An FK without an arrow is part of a combined key, '
              'together with the column that has the arrow. The column Required shows if there must be a value.')
    for group, color, members in GROUPS:
        word.heading(5, f"{group} table{'s' if len(members) > 1 else ''}")
        for name in members:
            table = tables[name]
            foreign = {c for link in table['links'] for c in link['columns']}
            rows = []
            for column in table['columns']:
                to = parent(table, column['name'])
                key = ['PK'] * (column['name'] in table['primary']) + ['FK'] * (column['name'] in foreign)
                rows.append((column['name'], plain(type_name(column)), ', '.join(key) + (f' → {to}' if to else ''),
                             'Yes' if column['required'] else 'No', column['description']))
            rules = ' '.join(RULES[name])
            word.table(name, f'Columns of {name}', ('Column', 'Type', 'Key', 'Required', 'Description'), rows,
                       COLUMN_WIDTHS, fill=color, style='Column Text', first=table['description'],
                       last=f"**{'Rules' if len(RULES[name]) > 1 else 'Rule'}:** {rules}" if rules else None)
    word.heading(5, 'Tenant isolation')
    word.text('Many customers share the same tables, so one customer must never see the rows of another. Three measures '
              'protect them [@postgres]:', keep=True)
    word.bullets(f'**Row-level security.** The {len(tenant)} tables with `org_id` show only the rows of the current '
                 'organization. If no organization is set, these tables look empty.',
                 '**Combined foreign keys.** A link between two customer tables includes the organization or the site. '
                 'The database refuses a row that points to another customer. This is needed because PostgreSQL does not '
                 'apply row-level security when it checks foreign keys.',
                 '**Separate database roles.** The services use a role that cannot switch off the protection. Only two '
                 'background jobs can see all customers: one deletes old rows, and the other ends blocks.')
    word.text(f'The other {WORDS[len(tables) - len(tenant)]} tables have no `org_id`. `orgs` is the list of the customers, '
              'a user in `users` can belong to several customers, and `rules` and `advisories` are the same for everyone. '
              'Three small functions work before the customer is known: for a site key, for a sign-in and for a GitHub '
              'repository. Each one makes a single exact search.')
    word.heading(5, 'Normal forms')
    word.text('The tables follow the third normal form: each fact is stored once, in the table where it belongs [@elmasri]. '
              '{copies} lists the exceptions. Each copy has a reason, and something that keeps it correct.', keep=True)
    word.table('copies', 'Copies that are kept on purpose', ('Copy', 'Reason', 'What keeps it correct'), COPIES,
               (52, 48, 59))
    word.text('Some columns hold several values at once: `query`, `headers` and `sdk` in `events`, `before` and `after` in '
              '`audit_log`, and `cwe_ids` in `advisories`. The system reads and writes each of them as a whole, so they '
              'need no tables of their own.')


def erd(word, tables):
    left_out = [name for name in TABLES for link in tables[name]['links']
                if link['parent'] == 'sites' and repeats_site(name, tables)]
    word.heading(4, '4.3.5.2 Entity-Relationship Diagram')
    word.text('The entity-relationship model describes data as entities and the relationships between them [@chen]. {erd} '
              'shows the entity-relationship diagram (ERD) of the proposed database. Each box is one table and shows only '
              'its keys, because section 4.3.5.1 lists all columns. The lines use crow’s foot notation, which goes back to '
              'Everest [@everest]. {erd_symbols} explains the symbols. The diagram was made from the tested schema with '
              'PlantUML [@plantuml].')
    word.text('Two paths meet in the table `incidents`. Live requests lead from `events` through `detections` to an '
              'incident. Known weaknesses lead from the three finding tables through `findings_index` to the same '
              'incident. The response then follows in `actions`, `approvals` and `blocks`.')
    word.table('erd_symbols', 'Symbols in the ERD', ('Symbol', 'Meaning'), ERD_SYMBOLS, (50, 109))
    word.text(f'{WORDS[len(left_out)].capitalize()} tables are drawn without their line to `sites`, because another table '
              f'already leads there: {names(left_out)}. This keeps the figure readable.')
    word.figure('erd', DIAGRAMS / 'erd.png', 'Entity-relationship diagram of the proposed database',
                'Crow’s foot diagram of all 27 tables with their primary and foreign keys. Events lead to detections and '
                'incidents, findings lead to findings_index and incidents, and incidents lead to actions and blocks.', 267)
    word.heading(5, 'Relationships')
    word.text('{links} explains all relationships. The column Type shows the cardinality, which is how many rows of the two '
              'tables belong together: N means any number, and 0..1 means at most one. The last column shows what happens to '
              'the rows of the second table when a row of the first table is deleted: they are deleted too, or they are kept '
              'without the link. “Refused” means that the row of the first table cannot be deleted while such rows exist.',
              keep=True)
    rows = []
    for name in TABLES:
        for child in TABLES:
            for link in tables[child]['links']:
                if link['parent'] == name:
                    one = '1' if is_required(tables[child], own_columns(link)) else '0..1'
                    keys = [tables[child]['primary']] + tables[child]['unique']
                    many = '0..1' if any(set(key) <= set(link['columns']) for key in keys) else 'N'
                    rows.append((name, child, f'{one} : {many}', LINKS[name, child], ON_DELETE[link['on_delete']]))
    word.table('links', 'Relationships between the tables',
               ('First table', 'Second table', 'Type', 'Meaning', 'After deletion'), rows, (30, 30, 15.2, 57.9, 26.1),
               style='Column Text')


def main(path):
    tables = load()
    enums = {e['name']: e['values'] for e in query(ENUMS)}
    word = WordFile('Sentry Loop: class diagram, database schema and ERD', SOURCES)
    class_diagram(word, enums)
    database_schema(word, tables, enums)
    erd(word, tables)
    word.heading(3, 'References')
    word.references()
    images = path.parent / 'images'  # copies of both figures, next to the Word file
    images.mkdir(parents=True, exist_ok=True)
    for image in [*DIAGRAMS.glob('*.png'), *DIAGRAMS.glob('*.svg')]:
        shutil.copyfile(image, images / image.name)
    word.save(path)
    print(f"{path}: {word.count['Figure']} figures, {word.count['Table']} tables, {len(word.cited)} sources")


if __name__ == '__main__':
    main(Path(sys.argv[1]))
