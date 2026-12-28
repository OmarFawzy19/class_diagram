# Design: class diagram, database schema and ERD

**Status:** approved on 28 December 2026. The finished [Word file](../../../report/Sentry-Loop-class-diagram-and-database.docx) is based on it.

This design covers three sections of the Sentry Loop graduation report:

| Section | Title |
|---|---|
| 4.3.3.1 | Class Diagram |
| 4.3.5.1 | Database Schema |
| 4.3.5.2 | Entity-Relationship Diagram |

**Short on time?** Look at the [class diagram](#class-diagram) and the [ERD](#entity-relationship-diagram),
then read [Decisions for you](#decisions-for-you).

**Contents:** [Overview](#overview) · [Decisions for you](#decisions-for-you) ·
[Detailed requirements](#detailed-requirements) · [Architecture overview](#architecture-overview) ·
[Components and interfaces](#components-and-interfaces) · [Data models](#data-models) ·
[Error handling](#error-handling) · [Testing strategy](#testing-strategy) · [Appendices](#appendices)

## Overview

**The product.** Sentry Loop is a planned security product for small web teams. It watches the requests
that reach a web application, and it scans the code of that application. When requests that look like an
attack target a route with a known weakness, it tells the team and proposes an action.

**The problem.** The project has no code yet. The engineering handbook is the plan. It names all the
database tables, but it does not list their columns. It names many classes, but not their attributes.
This design fills in the missing parts, so the report calls the result the *proposed design*.

**The main idea.** One SQL file describes the whole database, and it runs on a real PostgreSQL server.
The ERD and the column tables are made from that database. The class diagram is compared with it. This
way the three sections of the report cannot disagree.

**The result:**

| Part | Result |
|---|---|
| Class diagram | 20 classes on one landscape page |
| Database schema | 27 tables, 251 columns, 14 enum types, 41 links between tables |
| ERD | All 27 tables on one landscape page, with no crossing lines |
| Tests of the schema | 140 passed on PostgreSQL 16 |
| Word file | 20 pages, with 2 figures and 39 tables |

These tests check the proposed schema only. They say nothing about the product, which is not built.

**Words used in this document:**

| Word | Meaning |
|---|---|
| SDK | The small package that a customer installs in the web application. It sends metadata about requests and applies the blocklist |
| Event | The metadata of one request, such as method, path and address. Never the body |
| Attack class | The kind of attack that a request looks like, such as `sqli` for SQL injection |
| Rule | Says what to look for. A *signature rule* is a text pattern, and a *sliding window* is a limit for a period of time |
| Detection | One rule matched one event |
| Incident | Detections with the same site, address and attack class |
| Finding | A known weakness in the code, in a package or on the domain |
| Correlated | The incident matches a finding with the same route or package |
| Action | The answer to an incident that the agent proposes |
| Fallback | The fixed table that the agent uses to choose an action without a model |

## Decisions for you

I made 16 choices that change the plan or that the plan leaves open. You can accept them all, or name the
number of one that you want to change. If you only check three, check **1**, **10** and **15**.

### Changes to the plan

| # | Choice | Reason |
|---|---|---|
| 1 | A code finding has a `route` | Without it, a weakness in one route would match attacks on the whole site. The handbook lists this gap too (p. 352) |
| 2 | npm and PyPI packages are kept apart | Two packages with the same name would be mixed up. The handbook lists this gap too (p. 352) |
| 3 | `attack_class` accepts only the eight known values | A misspelled value would never match anything, and nobody would notice |
| 4 | The sliding windows are rows in `rules`, next to the signature rules | Settings and detections can then link to a real row |
| 5 | `findings_index` has three links, one for each kind of finding, and exactly one is filled | The database cannot check one link that points to three tables |
| 6 | A notification links to its incident, and stores its status and severity | No message gets lost, and nobody gets the same message twice |
| 7 | The state of a block can only be `active`, `expired` or `undone` | A typing mistake would hide a block |
| 8 | A third lookup works before the customer is known: it finds the repository of a pull request | GitHub does not name our customer. The handbook has this kind of lookup only for site keys and sign-in (p. 10), but the webhook needs one too (p. 56) |
| 9 | Every link between two customer tables also includes the customer or the site | A row can then never point to a row of another customer. The handbook does this only for links to `sites` (p. 11) |
| 10 | The severity and attack class of a dependency finding are stored once, in `advisories` | The same warning always has the same severity. The handbook also copies them into each finding (p. 222), and copies can become different |

### Choices where the handbook says nothing

| # | Choice | Reason |
|---|---|---|
| 11 | Three enum types get the values marked with † under [Types](#types) | The handbook names these types, but not all their values |
| 12 | An event has no extra id. Its key is the site and the event id | This pair is already unique, and it stops the same event from being stored twice |
| 13 | A detection belongs to at most one incident | The plan counts each detection once (p. 331) |
| 14 | A detection stores at most 200 characters of the text that matched | The handbook wants a short piece, but gives no number |
| 15 | The class diagram has 20 classes. I added `Membership` to the 19 in the research | A user can have a different role in each organization, so the role belongs to neither `User` nor `Organization` |
| 16 | The class diagram leaves out the `id` attributes, except in `Rule` | In UML every object has its own identity, and the ERD shows the ids. The id of a rule is a readable name |

### Values that the team can still change

The handbook leaves these to the team. I used its numbers where it gives one.

| Value | Used here | Source |
|---|---|---|
| How long events and detections are kept | 30 and 90 days | Handbook, p. 336 |
| Time to answer an approval request | 24 hours | Handbook, p. 224 |
| First period, when a site only watches | 7 days | Handbook, p. 224 |
| Longest block or rate limit | 1,440 minutes (one day) | Handbook, p. 226 |
| How long incidents are kept | Not chosen | – |
| Severity of each rule, limits of the windows, sign-in lock | Not chosen. The columns exist, but the values are open | – |

## Detailed requirements

You confirmed requirements 1 to 7 before the research. Requirements 8 to 11 are the rules of the project,
and 12 fixes a mistake in the numbering.

| # | Requirement |
|---|---|
| 1 | One class diagram with the 15 to 20 most important classes, on one page |
| 2 | A Database Schema section with all tables: columns, types and keys |
| 3 | One ERD on a landscape page with all tables, showing only keys and relationships |
| 4 | Standard notation: UML for the class diagram, crow's foot for the ERD. There is no template to match |
| 5 | A Word file in English with text, figures, captions and tables, ready to paste into the report |
| 6 | The images are also delivered as separate files |
| 7 | The diagrams are made with PlantUML |
| 8 | The report calls everything the *proposed design*. It never says that the product is built or tested |
| 9 | Names follow the handbook. A name that is not in the handbook is marked as proposed |
| 10 | The text never claims that an attack worked. It uses words such as *attempted*, *targeted* and *observed* |
| 11 | This repository is public, so it holds no copy of the handbook, no names of teammates and no secrets |
| 12 | The ERD gets the number 4.3.5.2, because the contents page uses 4.3.5.1 twice |

The questions spoke of 26 tables, as the heading in the handbook does. Its list has 27 names, so this
design has 27.

## Architecture overview

This chart shows how the report sections are made. When something changes, the steps can be repeated.

```mermaid
flowchart LR
    plan["Handbook and<br/>requirements"] --> sql["schema.sql"]
    plan --> cls["Class diagram"]
    sql --> db[("PostgreSQL 16")]
    tests["schema-test.sql"] -->|test| db
    db -->|tables and keys| erd["ERD"]
    db -->|columns and types| tables["Column tables"]
    db <-->|compared| cls
    erd --> word["Word file"]
    tables --> word
    cls --> word
```

### How data moves through the tables

There are two paths: live requests, and weaknesses found by scans. They meet in `incidents`.

```mermaid
flowchart TB
    sdk(["SDK in the customer's app"]) -->|request metadata| events
    events --> detections
    rules -->|what to look for| detections
    detections -->|same site, address and class| incidents
    pr(["Pull request"]) --> scans
    scans --> code_findings
    lock(["Lockfile"]) --> dep_findings
    domain(["Verified domain"]) --> audit_findings
    code_findings --> findings_index
    dep_findings --> findings_index
    audit_findings --> findings_index
    findings_index -->|same route or package| incidents
    incidents -->|answered by| actions
    actions -->|some wait for a person| approvals
    actions -->|when applied| blocks
    blocks -->|blocklist| again(["SDK blocks or limits the visitor"])
```

### How the services work together

The services do not use each other's code. One service writes a table, and the next one works with it. Some
of them also send a short message through Redis, which is not shown here.

```mermaid
flowchart TB
    api -->|events| detector
    api -->|scans| scanner
    detector -->|detections| incident
    scanner -->|code_findings, audit_findings| incident
    watch -->|dep_findings| incident
    incident -->|incidents| agent
    agent -->|actions| executor
    executor -->|blocks| sdk(["api sends the blocklist to the SDK"])
```

| Service | Tables that it writes |
|---|---|
| `api` | `orgs`, `users`, `memberships`, `sites`, `site_keys`, `events`, `repos`, `allowlist`, `rule_settings`, `devices`. It also adds rows to `scans` |
| `detector` | `rules`, `detections` |
| `incident` | `incidents`, `incident_detections`, `findings_index`. It also adds rows to `notifications` |
| `scanner` | `code_findings`, `audit_findings`, `domain_verifications`. It also updates `scans` |
| `watch` | `advisories`, `dep_findings` |
| `agent` | `agent_calls`. It also adds rows to `actions`, always as `proposed` |
| `executor` | `approvals`, `blocks`, `audit_log`. Only the executor changes the state of an action. It also updates `notifications` |

- The handbook does not name a writer for every table. The writers of `orgs`, `users`, `memberships`,
  `repos`, `allowlist`, `rule_settings`, `devices`, `rules` and `advisories` are my proposal.
- The plan has two open points here (p. 353): nothing writes `audit_findings` yet, and nothing starts the
  work of `watch`. The table shows where they belong.

## Components and interfaces

| # | Component | File | Used for |
|---|---|---|---|
| 1 | Schema | [schema.sql](schema.sql) | Everything below |
| 2 | Tests of the schema | [schema-test.sql](schema-test.sql) | Finding mistakes in the schema |
| 3 | Class diagram | [diagrams/class-diagram.puml](diagrams/class-diagram.puml), with [PNG](diagrams/class-diagram.png) and [SVG](diagrams/class-diagram.svg) | Section 4.3.3.1 |
| 4 | Column tables | [tables.md](tables.md) | Section 4.3.5.1 |
| 5 | ERD | [diagrams/erd.puml](diagrams/erd.puml), with [PNG](diagrams/erd.png) and [SVG](diagrams/erd.svg) | Section 4.3.5.2 |
| 6 | Tools for the design | [make_tables.py](tools/make_tables.py), [make_erd.py](tools/make_erd.py), [check_class_diagram.py](tools/check_class_diagram.py) | Making 4 and 5 from the database, and comparing 3 with it |
| 7 | Word file, with copies of the images | [report](../../../report) | Your report |
| 8 | Tools for the Word file | [make_word.py](tools/make_word.py), which contains the text of the report, [word_file.py](tools/word_file.py) and [check_word.py](tools/check_word.py) | Making 7, and comparing it with 1, 3 and 5 |

After a change in `schema.sql`, load it into an empty database and set `PGDATABASE` to the name of that
database. Then run these commands in this folder. They need Python 3 with `python-docx`, and PlantUML with
Graphviz:

```bash
python3 tools/make_tables.py > tables.md
```

```bash
python3 tools/make_erd.py > diagrams/erd.puml
```

```bash
python3 tools/check_class_diagram.py diagrams/class-diagram.puml
```

```bash
java -jar plantuml.jar -tsvg diagrams/*.puml
```

```bash
java -jar plantuml.jar -Sdpi=250 -tpng diagrams/*.puml
```

```bash
python3 tools/make_word.py ../../../report/Sentry-Loop-class-diagram-and-database.docx
```

```bash
python3 tools/check_word.py ../../../report/Sentry-Loop-class-diagram-and-database.docx
```

### Class diagram

![Class diagram](diagrams/class-diagram.png)

The coloured classes hold data. Their colours are the same as in the ERD. The white classes are services:
they do the work.

**How to read it**

| Symbol | Meaning |
|---|---|
| `-` and `+` | Private attribute, public operation |
| `[0..1]` | The value can be empty |
| `[*]` | Any number of results |
| `1`, `0..1`, `0..*` | How many objects take part: exactly one, at most one, any number |
| Filled diamond | Composition: the part belongs to one whole and is deleted with it |
| Hollow diamond | Aggregation: a group whose members can also exist alone |
| Hollow triangle | Generalization: the lower class is a kind of the upper class |
| Dashed arrow | Dependency: the service uses the class. `«create»` means that it creates the object |
| Dashed line to `Membership` | Association class: it belongs to the line between `User` and `Organization` |

**The classes**

| Class | What it is | Based on |
|---|---|---|
| `Organization` | A customer: a team or company | Table `orgs` (p. 9) |
| `User` | A person who can sign in | Table `users` (p. 47) |
| `Membership` | The role of a user in one organization | Table `memberships` (p. 59) |
| `Site` | One protected web application | Table `sites` (p. 60) |
| `Event` | Metadata of one request | Contract CON-01 (p. 12, 34) |
| `Rule` | A pattern or a limit to look for | Detector class `Rule` (p. 72) |
| `Detection` | One rule that matched one event | Detector class `Detection` (p. 72) |
| `Incident` | Detections with the same site, address and attack class | Table `incidents`, class `IncidentKey` (p. 111) |
| `Finding` | A known weakness. It is abstract | Table `findings_index` (p. 110) |
| `CodeFinding` | A weakness in the source code | Table `code_findings` (p. 158) |
| `DependencyFinding` | A package with a published warning | Table `dep_findings` (p. 217) |
| `AuditFinding` | A weakness seen from outside on a verified domain | Table `audit_findings` (p. 328) |
| `Action` | What the agent proposes for an incident | Table `actions`, contract CON-04 (p. 12, 233) |
| `Approval` | The decision of a person about an action | Table `approvals` (p. 224) |
| `Block` | A block or a rate limit with an end time | Table `blocks` (p. 226) |
| `Detector` | Checks events against the rules | Function `evaluate` (p. 71) |
| `IncidentBuilder` | Groups detections and looks for a matching weakness | Classes `Builder` and `IncidentStore` (p. 111, 112) |
| `FindingsIndex` | Keeps one list of all findings | Class `FindingsIndex` (p. 110) |
| `Agent` | Proposes an action, with or without a model | Functions `decide` and `validate` (p. 131, 135) |
| `Executor` | Applies and ends actions. Nothing else can block a visitor | Functions `applyTransition`, `insertBlock` and `undo` (p. 226, 234) |

**The operations**

| Operations | Source |
|---|---|
| `evaluate`, `record`, `correlate`, `closeQuiet`, `reconcile`, `decide`, `validate`, `undo`, `isEnforcing`, `setMode` | Names from the handbook (p. 60, 71, 109, 110, 112, 131, 135, 224, 233, 234). Python names are written in UML style, such as `closeQuiet` for `close_quiet` |
| `apply`, `requestApproval`, `expireDue` | Short names for `applyTransition`, `request` and the expiry loop (p. 224, 226, 227) |
| `matches`, `isOpen`, `isActive`, `findOpen` | Proposed |

**The most important relationships**

| Relationship | Meaning |
|---|---|
| `Organization` – `Site` | A site belongs to one organization |
| `Organization` – `User` | A user can belong to several organizations. `Membership` holds the role in each one |
| `Site` – `Event`, `Incident`, `Finding` | All three belong to one site and are deleted with it |
| `Event` – `Detection` | One event can match several rules. A detection can lose its event, because events are deleted first |
| `Rule` – `Detection` | Every detection names the rule that matched |
| `Incident` – `Detection` | Detections with the same site, address and attack class form one incident. The number can become zero, because old detections are deleted |
| `Incident` – `Finding` | The known weakness that the requests targeted, if there is one |
| `Incident` – `Action` | The agent proposes one action. A person can add more |
| `Action` – `Approval` | Only some actions wait for a person |
| `Action` – `Block` | Only a temporary block or a rate limit creates a block |

**Design choices**

- `Finding` is abstract, because every finding is one of three kinds. The common attributes are written
  only once.
- `Agent` can create an action, but it has no link to `Block`. Only `Executor` can block a visitor.
- `Detector`, `IncidentBuilder`, `Agent` and `Executor` each stand for a service that the handbook splits
  into several classes and functions.
- The SDK, the scanner and the notifications are left out, so that the diagram fits on one page.
- Parameters have no types, because each one is named after its class.

**Enumerations used by the classes**

| Type | Values |
|---|---|
| `AttackClass` | `sqli`, `xss`, `path_traversal`, `cmdi`, `scanner`, `brute_force`, `rate_abuse`, `manual` |
| `Severity` | `low`, `medium`, `high`, `critical` |
| `SiteMode` | `monitor`, `enforce` |
| `FindingStatus` | `open`, `fixed`, `ignored` |
| `ActionKind` | `alert`, `temp_block`, `rate_limit`, `request_approval` |
| `ActionState` | `proposed`, `awaiting_approval`, `applied`, `expired`, `undone`, `rejected`, `failed` |
| `ApprovalDecision` | `approved`, `rejected`, `expired` |
| `BlockKind` | `block`, `limit` |
| `BlockState` | `active`, `expired`, `undone` |
| `MembershipRole` | `owner`, `member` |

### Word file

| Section | Contents | Pages |
|---|---|---|
| 4.3.3.1 Class Diagram | Introduction, symbols, the figure on a landscape page, classes, operations, relationships, enumerations, design choices | 1 to 5 |
| 4.3.5.1 Database Schema | Introduction, table groups, keys, types, all 27 column tables with their rules, tenant isolation, normal forms | 5 to 17 |
| 4.3.5.2 ERD | Introduction, symbols, the figure on a landscape page, the relationships | 17 to 19 |
| References | The sources in [Appendix B](#b-research-findings), in IEEE style | 20 |

- The file is longer than the 17 pages that this design expected. Every table stays on one page, so some
  pages have free space at the end.
- Captions use Word's own numbering. After pasting, select everything and press F9 to update the numbers.
- The section numbers are normal text. The text also mentions sections 4.3.5 and 4.3.5.1.

## Data models

### Conventions

| Convention | Reason |
|---|---|
| Table and column names are in English, in `snake_case`, and tables are plural | The handbook writes them this way |
| The primary key is a random UUID, unless a natural key exists | A UUID does not reveal how many rows exist |
| Times are stored as exact moments (`TIMESTAMPTZ`) | Customers and servers can be in different time zones |
| Every customer table has `org_id`. Tables about one site usually have `site_id` too | Needed for [tenant isolation](#tenant-isolation) |

### Tables

This is the short form of all 27 tables. **Bold** is the primary key, an arrow is a link to another table,
and `?` means that the value can be empty. [tables.md](tables.md) has the types and explains every column.

**Tenancy: who the customers are**

| Table | Columns |
|---|---|
| `orgs` | **id**, name, created\_at |
| `users` | **id**, email, name ?, password\_hash ?, failed\_logins, locked\_until ?, created\_at |
| `memberships` | **org\_id** → orgs, **user\_id** → users, role, invited\_at, accepted\_at ? |
| `sites` | **id**, org\_id → orgs, name, mode, monitor\_until, last\_seen\_at ?, created\_at |
| `site_keys` | **id**, org\_id, site\_id → sites, prefix, key\_hash, created\_at, last\_used\_at ?, revoked\_at ? |

**Runtime: what happens on the protected sites**

| Table | Columns |
|---|---|
| `events` | **site\_id** → sites, **event\_id**, org\_id, ts, method, path, route, status, duration\_ms, content\_length ?, ip, query, headers, sdk |
| `detections` | **id**, org\_id, site\_id → sites, detection\_id, event\_id → events ?, rule\_id → rules, attack\_class, severity, mode, matched\_field ?, excerpt ?, ts, source\_ip, route ? |
| `incidents` | **id**, org\_id, site\_id → sites, incident\_id, source\_ip, attack\_class, severity, detection\_count, correlated, correlated\_finding\_id → findings\_index ?, opened\_at, last\_seen\_at, closed\_at ? |
| `incident_detections` | **detection\_id** → detections, incident\_id → incidents, org\_id, added\_at |
| `rules` | **id**, kind, description, attack\_class, severity, default\_threshold ? |
| `rule_settings` | **site\_id** → sites, **rule\_id** → rules, org\_id, enabled ?, mode ?, threshold ?, updated\_at |

**Static analysis: weaknesses in the code, the packages and the domain**

| Table | Columns |
|---|---|
| `repos` | **id**, org\_id, site\_id → sites, installation\_id, full\_name, connected\_at |
| `scans` | **id**, org\_id, site\_id → sites, repo\_id → repos, sha, status, files\_scanned ?, error ?, queued\_at, started\_at ?, finished\_at ? |
| `code_findings` | **id**, org\_id, site\_id → sites, scan\_id → scans, check\_name, file\_path, line, route ?, attack\_class ?, severity, status, snippet\_redacted ?, created\_at, updated\_at |
| `dep_findings` | **id**, org\_id, site\_id → sites, repo\_id → repos, advisory\_id → advisories, ecosystem, package, version, status, created\_at, updated\_at |
| `audit_findings` | **id**, org\_id, site\_id → sites, verification\_id → domain\_verifications, check\_name, detail ?, attack\_class ?, severity ?, status, observed\_at |
| `advisories` | **id**, summary, severity ?, attack\_class ?, cwe\_ids, withdrawn\_at ?, fetched\_at |
| `domain_verifications` | **id**, org\_id, site\_id → sites, domain, token, verified\_at ?, last\_checked\_at ?, last\_result ?, created\_at |

**Correlation: one list of all weaknesses**

| Table | Columns |
|---|---|
| `findings_index` | **id**, org\_id, site\_id → sites, source, code\_finding\_id → code\_findings ?, dep\_finding\_id → dep\_findings ?, audit\_finding\_id → audit\_findings ?, attack\_class, severity, route ?, package ?, status, first\_seen\_at, last\_seen\_at |

**Enforcement: what is done about an incident**

| Table | Columns |
|---|---|
| `actions` | **id**, org\_id, site\_id → sites, incident\_id → incidents, kind, state, source, target, reason\_code, explanation, confidence ?, duration\_minutes ?, rate\_limit\_rpm ?, created\_at, applied\_at ?, expires\_at ? |
| `approvals` | **id**, org\_id, action\_id → actions, requested\_at, expires\_at, decision ?, decided\_by → users ?, decided\_at ? |
| `blocks` | **id**, org\_id, site\_id → sites, action\_id → actions, kind, ip\_range, rate\_limit\_rpm ?, state, created\_at, until |
| `allowlist` | **id**, org\_id, site\_id → sites, ip\_range, note ?, created\_at |
| `agent_calls` | **id**, org\_id, incident\_id → incidents, provider, model, prompt\_version, used\_fallback, validator\_result, validator\_reason ?, severity\_agreed ?, latency\_ms ?, prompt\_tokens ?, completion\_tokens ?, cost\_usd ?, created\_at |

**Delivery and record: messages and the audit log**

| Table | Columns |
|---|---|
| `notifications` | **id**, org\_id, incident\_id → incidents, user\_id → memberships, channel, severity, status, created\_at, sent\_at ? |
| `devices` | **id**, org\_id, user\_id → memberships, endpoint, created\_at, revoked\_at ? |
| `audit_log` | **id**, org\_id → orgs, actor\_type, actor\_id ?, event, entity\_type, entity\_id, reason ?, before ?, after ?, created\_at |

### Types

Standard PostgreSQL types:

| Type | Used for |
|---|---|
| `UUID` | Ids |
| `TEXT`, `CITEXT` | Text. `CITEXT` ignores capital letters, which suits email addresses |
| `INTEGER`, `SMALLINT`, `BIGINT`, `NUMERIC` | Numbers. `NUMERIC` keeps the cost exact |
| `BOOLEAN` | Yes or no |
| `TIMESTAMPTZ` | An exact moment, the same in every time zone |
| `INET`, `CIDR` | One IP address, a range of addresses |
| `JSONB` | Small sets of named values, such as the request headers |
| `INTEGER[]` | A list of numbers |

The 14 enum types. A column with an enum type accepts only the values in its list:

| Type | Values |
|---|---|
| `severity` | `low`, `medium`, `high`, `critical` |
| `site_mode` | `monitor`, `enforce` |
| `action_kind` | `alert`, `temp_block`, `rate_limit`, `request_approval` |
| `action_state` | `proposed`, `awaiting_approval`, `applied`, `expired`, `undone`, `rejected`, `failed` |
| `action_source` | `agent`, `fallback`, `human` |
| `approval_decision` † | `approved`, `rejected`, `expired` |
| `block_kind` † | `block`, `limit` |
| `finding_source` | `code`, `dep`, `audit` |
| `finding_status` | `open`, `fixed`, `ignored` |
| `scan_status` | `queued`, `running`, `done`, `failed`, `timeout` |
| `membership_role` | `owner`, `member` |
| `notification_channel` | `email`, `push` |
| `actor_type` | `user`, `agent`, `system` |
| `validator_result` † | `accepted`, `downgraded`, `rejected_schema`, `rejected_policy` |

† The handbook does not print all the values of this type, so some or all of them are my proposal.

`attack_class` is a text type with a fixed list of eight values, the same list as in the handbook's
contract CON-03 (p. 34): `sqli`, `xss`, `path_traversal`, `cmdi`, `scanner`, `brute_force`, `rate_abuse`
and `manual`.

### Entity-relationship diagram

![Entity-relationship diagram](diagrams/erd.png)

**How to read it**

| Symbol | Meaning |
|---|---|
| Two short lines | Exactly one |
| Circle and short line | Zero or one |
| Circle and crow's foot | Zero or many |
| Dot before a name | The value is required |
| PK, FK | Primary key, foreign key |

- Seven tables are drawn without their line to `sites`, because another table already leads there:
  `scans`, `code_findings`, `dep_findings`, `audit_findings`, `findings_index`, `actions` and `blocks`.
  This keeps the figure readable.
- An incident points to a finding, but not the other way round, because most findings are never targeted.

### Rules that the database enforces

| Rule | How |
|---|---|
| The same event, detection or scan is never stored twice | Unique keys |
| Only one incident is open for the same site, address and attack class | A unique index over open incidents only |
| The model or the fallback proposes one action per incident | A unique index that leaves out the actions of a person |
| A site cannot switch to `enforce` before the end of its first 7 days | A check on `sites` |
| Every block has an end time | A required column |
| A listed finding comes from exactly one source | A check on `findings_index` |
| An audit log row is never changed or deleted | Permissions and a trigger |

[tables.md](tables.md) lists the rules of every table.

### What happens when a row is deleted

| Deleted | Result |
|---|---|
| Site | Everything that belongs to it is deleted too |
| Organization | Everything that belongs to it is deleted. This is refused if it has audit log rows |
| Event, after 30 days | Its detections stay. They keep their own copy of the time, address and route |
| Detection, after 90 days | Its incident stays and keeps the number of detections |
| Finding | Its row in `findings_index` is deleted. The incident stays marked as correlated |
| User | The memberships, devices and notifications are deleted. Decisions stay without the name, and the audit log keeps the id |

### Tenant isolation

Many customers share the same tables, so one customer must never see the rows of another. Three measures
protect them:

1. **Row-level security.** The 23 tables with `org_id` show only the rows of the current organization. If no
   organization is set, they look empty.
2. **Links that include the customer.** A link from one customer table to another includes `org_id` or
   `site_id`. The database refuses a row that points to another customer. This is needed because PostgreSQL
   does not apply row-level security when it checks links.
3. **Separate database roles.** The services use a role that cannot switch the protection off. Only two jobs
   see all customers: deleting old rows, and ending blocks.

The other four tables have no `org_id`. `orgs` and `users` stand above the customers, and `rules` and
`advisories` are the same for everyone.

Three small functions run before the customer is known: for a site key, for a sign-in and for a GitHub
repository. Each one makes a single exact search.

### Normal forms

The tables follow the third normal form: each fact is stored once, in the table where it belongs. These
copies are the exceptions, and each has a reason:

| Copy | Reason | What keeps it correct |
|---|---|---|
| `org_id` and `site_id` in child tables | Tenant isolation | The links include them, so a wrong value is refused |
| Time, address and route in `detections` | The event is deleted first | Written once, never changed |
| Attack class and severity in `detections` | A rule can change later, but history must not | Written once, never changed |
| `detection_count` and `correlated` in `incidents` | Detections and findings can be deleted | The incident service updates them in the same step |
| All of `findings_index` | An incident finds its weakness with one search | The incident service rebuilds it from the three finding tables |
| Rate and end time in `blocks`, attack class in `actions` | The blocklist for the SDK is read from few tables | Written in one step when the row is added |

Some columns hold several values at once: `query`, `headers` and `sdk` in `events`, `before` and `after` in
`audit_log`, and `cwe_ids` in `advisories`. The system reads and writes each of them as a whole, so they
need no tables of their own.

## Error handling

### Wrong data

The database refuses wrong data, even if a program has a mistake:

| Situation | What happens |
|---|---|
| A message arrives twice | The unique key refuses the second row, so nothing is counted twice |
| A program forgets to set the customer | All customer tables look empty. No data of other customers is shown |
| A program uses the id of another customer | The link is refused |
| A value is misspelled, such as an unknown attack class | The value is refused |
| An address range is not valid, such as `10.0.0.1/24` instead of `10.0.0.0/24` | The value is refused, so the wrong visitors are not blocked |
| Two services open the same incident at the same moment | The unique index lets only one of them succeed |
| Someone tries to change the audit log | The change is refused, even for the owner of the tables |

### Problems while making the report

| Problem | How it is noticed |
|---|---|
| The SQL has an error | PostgreSQL stops at the first error |
| A diagram has an error or lost a table | The drawn boxes and lines are counted: 27 and 34 in the ERD, 20 and 29 in the class diagram |
| Lines or labels overlap | A script measures the drawing, and then I look at the picture |
| The class diagram does not match the database | A script compares every attribute and multiplicity |
| The schema changes later | The ERD and the column tables are made again from the database |

## Testing strategy

### Tests of the schema

[schema-test.sql](schema-test.sql) stores correct data and then tries wrong data. It undoes everything at the
end. All 140 tests passed on 28 December 2026.

| Part | Tests |
|---|---|
| Structure | 9 |
| Correct data | 2 |
| Tenant isolation | 10 |
| Rules for the data | 95 |
| Audit log | 10 |
| Deleting | 8 |
| Before the customer is known | 6 |

**Do the tests notice a mistake?** I removed one rule at a time from a copy of the database and ran the tests
again. They noticed all 162 removals.

To run the tests yourself, you need PostgreSQL 15 or later and an empty database:

```bash
psql -v ON_ERROR_STOP=1 -f schema.sql
```

```bash
psql -q -v ON_ERROR_STOP=1 -f schema-test.sql
```

### Checks of the diagrams

| Check | Result |
|---|---|
| The ERD shows all 27 tables, and 34 of the 41 links. The other 7 are named under the figure | Passed |
| All 48 attributes in the class diagram exist in the database with the same type | Passed |
| All 13 lines with multiplicities agree with the keys in the database | Passed |
| No line crosses another | Passed in the ERD. Two lines cross in the class diagram |
| Text size on a landscape A4 page with 15 mm margins | 8.5 pt in the class diagram, 7.4 pt in the ERD |

### Checks of the Word file

| Check | Result |
|---|---|
| All 27 column tables and all 41 relationships agree with the database | Passed |
| All 20 classes, 19 operations, 14 relationships and 10 enumerations agree with the class diagram | Passed |
| The numbers in the text are right, such as 251 columns and 140 tests | Passed |
| Captions are numbered in order, and the text mentions every figure and table | Passed |
| Every source is used, and every number in the text has a source | Passed |
| Both figures are the approved images | Passed |
| No word claims too much, such as *implemented* or *compromised* | Passed |
| The file follows the Word format | Passed |
| Every page turned into a picture and looked at | 20 pages. No table continues on a second page |

`check_word.py` does the first seven checks. **Does it notice a mistake?** I put 40 different mistakes into
copies of the file, one at a time. It noticed all 40.

## Appendices

### A. Technology choices

| Choice | For | Against | Decision |
|---|---|---|---|
| **PlantUML** for both diagrams | Free. Follows UML. Diagrams are text files, so a program can create and check them | Little control over the layout | Chosen by you |
| Mermaid | Shown directly on GitHub | Weaker UML support and layout | Used only for the small charts in the planning files |
| Drawing by hand, such as draw.io | Full control over the layout | Mistakes are easy to miss, and every change is manual work | Not used |
| **A real PostgreSQL 16** to test the schema | Finds mistakes that reading does not find | Needs a server | Used |
| Writing the tables only in Word | Fast | Nothing checks them, and they can disagree with the ERD | Not used |
| **Word file made by a script** | Tables come directly from the database | The layout needs checking by eye | Used |

### B. Research findings

- **27 tables.** The heading in the handbook says 26, but its list has 27 names (p. 9).
- **What is missing.** The handbook gives no list of columns, no attributes of classes, and only some of the
  enum values.
- **Page size.** Both diagrams need a landscape page. In portrait the text is too small.
- **PostgreSQL.** The checks of links ignore row-level security. This is the reason for decision 9.
- **Sources.** Seven sources are ready for the report: the UML 2.5.1 standard, the papers by Chen, Codd and
  Everest, the book by Elmasri and Navathe, the PostgreSQL manual and the PlantUML site. I could confirm most
  of them only through search results, so please open each one before you submit the report.

The details are in the research files:
[database facts](../research/database-facts.md), [class candidates](../research/class-candidates.md) and
[notation and sources](../research/notation-and-sources.md).

### C. Existing solutions

| What exists | What I used | Why it is not enough |
|---|---|---|
| The handbook's class list, with 294 classes | Names of classes and operations | Too long for one page, and it has no attributes |
| The handbook's table list | All table names, and every column and rule that the text mentions | Few columns, and some gaps |
| The handbook's database rules | Row-level security, one open incident, a protected audit log | Links between customer tables are only partly protected |
| Known ways to separate customers | Shared tables with row-level security, as the handbook plans | A separate database for each customer would be safer, but it is harder to run for a small team |

### D. Alternatives

| Alternative | Why not |
|---|---|
| A class diagram with only data classes | It would repeat the ERD and show no behaviour |
| A class diagram with only services | It would hide what the system stores |
| One table for all findings | The handbook plans three tables, and each kind has different columns |
| No `findings_index`, only the three finding tables | Every incident would need three searches |
| A number that counts up as the id | It reveals how many customers and incidents exist |
| Several smaller ERDs | You asked for one |

### E. Limits

- **The columns are a proposal.** When the team writes the code, some columns will change. The report should
  then be updated.
- **A service must name the right customer.** The database shows the rows of the organization that the
  service sets. If a service sets the wrong one, the database cannot notice.
- **Some rules are left to the program.** The database does not check that a site has at most five working
  keys, that an action moves only between allowed states, or that a rule setting is not stronger than the
  mode of the site.
- **The audit log is protected from the services, not from an administrator.** A person who controls the
  database server could remove the protection.
- **The text in the ERD is small.** It is readable on a landscape A4 page with 15 mm margins. With wider
  margins it gets smaller.
- **PostgreSQL 15 or later is needed.** I tested only version 16. The handbook does not name a version.
- **I looked at the pages in LibreOffice, not in Microsoft Word.** The page breaks can be a little different
  there.
