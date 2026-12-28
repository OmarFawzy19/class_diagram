# Research: notation, page size and sources to cite

**Question:** which notation should the diagrams use, will they fit the page, and what can the report
cite?

**Short answer:** UML 2.5.1 for the class diagram and crow's foot for the ERD, both drawn with PlantUML.
Each fits on one landscape A4 page. Seven sources are ready to cite.

## Notation

### Class diagram (UML)

| Symbol | Meaning | PlantUML |
|---|---|---|
| Hollow triangle | Generalisation: a kind of | `<\|--` |
| Filled diamond | Composition: the part cannot exist without the whole | `*--` |
| Hollow diamond | Aggregation: a group of parts that can exist alone | `o--` |
| Plain line | Association | `--` |
| Dashed arrow | Dependency: uses | `..>` |
| `1`, `0..1`, `0..*`, `1..*` | How many objects take part | `"1" -- "0..*"` |
| `+` and `-` | Public and private members | `+name`, `-name` |

### ERD (crow's foot)

| Meaning | PlantUML |
|---|---|
| Zero or one | `\|o--` |
| Exactly one | `\|\|--` |
| Zero or many | `}o--` |
| One or many | `}\|--` |
| Required column | `*` before the name |

PlantUML documents these symbols on its [class diagram](https://plantuml.com/class-diagram) and
[Information Engineering](https://plantuml.com/ie-diagram) pages.

## Will it fit on the page?

I drew test diagrams of the planned size and calculated the text size on an A4 page with 20 mm side
margins and room for a caption.

| Test diagram | Page | Text size | Result |
|---|---|---|---|
| ERD, 27 tables, keys only | Landscape | 7.5 pt | Readable. A few crossing lines need tidying |
| Class diagram, 19 classes, main members only | Landscape | 8.3 pt | Readable |
| Class diagram, 19 classes, main members only | Portrait | 6.9 pt | Slightly small |
| Class diagram, 20 classes, many members | Landscape | 6.5 pt | Too small |

**Conclusion:** both diagrams need a landscape page. The class diagram can show the
[19 suggested classes](class-candidates.md#suggested-classes) if each has only its most important
members.

## PostgreSQL rules the design relies on

Each rule was read in the official PostgreSQL manual, version 16.16.

| Rule | Why it matters here | Section |
|---|---|---|
| Foreign key checks "always bypass row security" | A one-column key to `sites` would not protect the tenant boundary, so the key must include `org_id` | 5.8 |
| A table owner is normally exempt from row security, unless it is forced | Every tenant table needs `FORCE ROW LEVEL SECURITY` | 5.8 |
| With row security on and no policy, no rows are visible | A forgotten policy hides data and does not leak it | 5.8 |
| A foreign key can use several columns, and they must match a unique constraint | `sites` needs a unique key on `(org_id, id)` | 5.4.5 |
| `ON DELETE SET NULL` can name the column to empty | A detection can outlive its event and keep its organisation | 5.4.5 |
| A partial unique index checks only the rows that match its condition | One open incident per site, IP and class | 11.8 |
| `cidr` rejects an address with bits set after the mask | Prevents a wrong block, such as `10.0.0.1/24` | 8.9 |
| Enum values are ordered as they were created | `severity` can be compared: `low` is less than `critical` | 8.7 |

## Sources for the report

| # | Source | How it was checked |
|---|---|---|
| 1 | Object Management Group, *OMG Unified Modeling Language (OMG UML), Version 2.5.1*, formal/2017-12-05, December 2017. [omg.org/spec/UML/2.5.1](https://www.omg.org/spec/UML/2.5.1/About-UML) | Search result for the OMG page |
| 2 | P. P.-S. Chen, "The entity-relationship model: toward a unified view of data," *ACM Transactions on Database Systems*, vol. 1, no. 1, pp. 9–36, March 1976. [doi:10.1145/320434.320440](https://doi.org/10.1145/320434.320440) | Search results from several indexes |
| 3 | E. F. Codd, "A relational model of data for large shared data banks," *Communications of the ACM*, vol. 13, no. 6, pp. 377–387, June 1970. [doi:10.1145/362384.362685](https://doi.org/10.1145/362384.362685) | Search results, including the DBLP record |
| 4 | R. Elmasri and S. B. Navathe, *Fundamentals of Database Systems*, 7th ed. Pearson, 2016. ISBN 978-0-13-397077-7 | Search results from Pearson |
| 5 | G. C. Everest, "Basic data structure models explained with a common example," in *Proc. Fifth Texas Conference on Computing Systems*, Austin, 1976, pp. 39–46. This is the origin of crow's foot | Only through [Redgate](https://www.red-gate.com/blog/crow-s-foot-notation/) and [Vertabelo](https://vertabelo.com/blog/crow-s-foot-notation) |
| 6 | The PostgreSQL Global Development Group, *PostgreSQL 16 Documentation*, sections 5.4, 5.8, 8.7, 8.9 and 11.8. [postgresql.org/docs/16](https://www.postgresql.org/docs/16/) | The passages used here were read in the official Ubuntu package of the manual |
| 7 | PlantUML. [plantuml.com](https://plantuml.com/) | Search results. Its [FAQ](https://plantuml.com/faq) says that generated images belong to the author of the diagram text |

**Before submitting:** open each source yourself. This session could not open the OMG, ACM and PlantUML
websites, so sources 1 to 5 and 7 are confirmed only through search results.
