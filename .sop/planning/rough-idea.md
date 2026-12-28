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

- The engineering handbook (354-page PDF, commit `8c43cbe`). It is not committed to this repository.
- [PROJECT_CONTEXT.md](../../PROJECT_CONTEXT.md), a summary of the project taken from the handbook.

## Known limits

- The handbook lists classes, methods and types, but not class fields.
- It names all 26 database tables and 14 enum types, but it does not list their columns.
- The product's source code is not in this repository. `infra/prisma/schema.prisma` from that source
  would supply the columns, keys and relationships.
