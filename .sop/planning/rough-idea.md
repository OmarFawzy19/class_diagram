# Rough idea

Produce two parts of the Sentry Loop graduation report, planned with the Prompt-Driven Development
(PDD) skill.

## What the report needs

From the report's table of contents, as supplied by the user:

| Section | Title |
|---|---|
| 4.3.3 | Structural Modeling |
| 4.3.3.1 | Class Diagram |
| 4.3.5 | Data Modeling |
| 4.3.5.1 | Database Schema |
| 4.3.5.1 | Entity-Relationship Diagram |

The contents page gives both data modeling entries the number 4.3.5.1. The second is probably meant to
be 4.3.5.2; the user has not confirmed this.

## Already decided

- Class diagrams are made with PlantUML, not Mermaid.

## Material available

- The engineering handbook (354-page PDF, dated 13 November 2026). It is not committed to this
  repository. It describes the system as if it were already built.
- [PROJECT_CONTEXT.md](../../PROJECT_CONTEXT.md), a summary of the project taken from the handbook.

## Known limits

- No code exists yet. The user confirmed this on 28 December 2026, so the handbook is the plan and the
  diagrams show the proposed design.
- The handbook lists classes, methods and types, but not class fields.
- It names all the database tables and 14 enum types, but it does not list their columns. The columns,
  keys and relationships have to be designed. Its heading says 26 tables, but it lists 27.
