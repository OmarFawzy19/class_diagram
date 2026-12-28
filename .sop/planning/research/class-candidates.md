# Research: which classes belong in the main class diagram

**Question:** which 15 to 20 classes explain Sentry Loop best on one page?

**Short answer:** combine the main data classes, such as `Site` and `Incident`, with the service classes
that work on them, such as `Detector` and `Executor`. The handbook's own class list cannot be used as it
is, because it is too long and leaves out the data classes.

Page numbers are PDF pages of the handbook.

## What the handbook lists

Classes in production code, counted from the reference section:

| Area | Classes | Area | Classes |
|---|---|---|---|
| Detector | 51 | API | 14 |
| Scanner | 48 | Executor | 13 |
| Agent | 40 | Contracts | 11 |
| Incident | 33 | Attack tooling | 7 |
| Watch | 27 | SDK | 6 |
| Machine learning | 26 | **Total** | **294** |
| Web | 18 | | |

Three facts limit how this list can be used:

- **No fields are printed.** Attributes in the diagram are design decisions.
- **The API and the executor are mostly functions.** Most of their classes are error types. The
  executor's main work is done by functions such as `applyTransition`, `decide` and `undo`
  (p. 224, 226, 234).
- **Data classes are scattered.** `Incident`, `Severity` and `Finding` are defined separately in several
  services.

## Three ways to choose the classes

| Option | For | Against |
|---|---|---|
| A. Data classes only | Easy to explain | Nearly repeats the ERD, and shows no behaviour |
| B. Service classes only | Shows the software design | Hides what the system stores, and much of it is functions |
| **C. Both combined (suggested)** | Shows structure and behaviour, and uses the same names as the database | Needs careful selection to fit one page |

## Suggested classes

Nineteen classes: fourteen that hold data and five that do the work.

| Class | Based on | What it represents | Page |
|---|---|---|---|
| `Organization` | `orgs` table | The customer | 9 |
| `User` | `users` table | A person who signs in | 47 |
| `Site` | `sites` table | One protected application | 60 |
| `Event` | Contract CON-01 | One request reported by the SDK | 12, 34 |
| `Rule` | Detector `Rule` | A pattern to look for | 72 |
| `Detection` | Detector `Detection` | One rule matching one event | 72 |
| `Incident` | `incidents` table, `IncidentKey` | Detections grouped by site, IP and attack class | 15, 111 |
| `Finding` | Finding types shared by three tables | A known weakness (abstract class) | 110, 158 |
| `CodeFinding`, `DependencyFinding`, `AuditFinding` | `code_findings`, `dep_findings`, `audit_findings` | The three kinds of finding | 158, 217, 328 |
| `Action` | `actions` table, contract CON-04 | What the agent proposes | 12, 233 |
| `Approval` | `approvals` table | A person's decision about an action | 224 |
| `Block` | `blocks` table | An enforced action with an end time | 226 |
| `Detector` | `Consumer`, `evaluate` | Checks events against the rules | 65, 71 |
| `IncidentBuilder` | `Builder`, `IncidentStore` | Groups detections and links findings | 111, 112 |
| `FindingsIndex` | `FindingsIndex` | Brings all findings into one place | 110 |
| `Agent` | `validate`, `decide` | Chooses an action, with or without a model | 131, 135 |
| `Executor` | `applyTransition`, `insertBlock`, `undo` | The only part that enforces | 226, 234 |

`Membership` and `Notifier` (p. 115) are the first to add if the page has room. Memberships and
notifications appear in the ERD in any case.

## How they work together

```mermaid
flowchart TB
    Event -->|checked by| Detector
    Rule -->|used by| Detector
    Detector -->|creates| Detection
    Detection -->|grouped by| IncidentBuilder
    Finding -->|collected by| FindingsIndex
    FindingsIndex -->|open findings| IncidentBuilder
    IncidentBuilder -->|opens or extends| Incident
    Incident -->|read by| Agent
    Agent -->|proposes| Action
    Action -->|applied by| Executor
    User -->|decides| Approval
    Approval -->|allows| Executor
    Executor -->|creates| Block
```

## Evidence for the relationships

| Relationship | Evidence | Page |
|---|---|---|
| A detection is one rule matching one event | Description of `Detection` | 72 |
| The detector uses rules and returns detections | `evaluate(event, rules)` returns a list of `Detection` | 71 |
| Detections form an incident | Description of `IncidentKey` | 111 |
| The incident builder looks for an open finding | `IncidentStore._correlate` | 112 |
| Three kinds of finding feed one index | `FindingsIndex.reconcile` covers all three source tables | 110 |
| An action belongs to an incident | `actions.incident_id` | 137 |
| The agent only proposes | Every action starts as `proposed` | 16 |
| A person decides about an action | `decide` applies one human decision to one stored request | 224 |
| Only `temp_block` and `rate_limit` create a block | `ENFORCING_KINDS` | 233 |

## Notes for the design

- Every class needs a short label that says what it is based on, so an examiner can see which parts are
  planned names and which are new.
- `Severity`, `SiteMode`, `ActionKind` and `ActionState` are enumerations. Drawing them takes space, so
  they can be listed in a table beside the diagram.
