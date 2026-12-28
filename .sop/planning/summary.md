# Summary: class diagram, database schema and ERD

**Result:** [one Word file](../../report/Sentry-Loop-class-diagram-and-database.docx) with report sections
4.3.3.1, 4.3.5.1 and 4.3.5.2, ready to paste into the report. It has 20 pages, 2 figures, 39 tables and 7
sources. Finished on 28 December 2026.

The project has no code yet, so the file calls everything the *proposed design*.

## Put it into the report

1. In your report, click where section 4.3.3 starts. Choose **Layout → Breaks → Next Page**. This keeps your
   own margins, headers and page numbers on the pages before it.
2. Copy section 4.3.3 from the Word file, and paste it there. Do the same for section 4.3.5.
3. Press **Ctrl+A** and then **F9**. The numbers of the figures and tables now follow your report.
4. Move the seven sources to your own list of references, and change their numbers in the text.

Some things to know:

- Keep both figures on their landscape pages. On a normal page the text is too small to read.
- If the page numbers disappear on the new pages, double-click the footer and choose **Link to Previous**.
- The section numbers are typed. If Word numbers the headings of your report, delete the typed numbers. The
  text also mentions sections 4.3.5 and 4.3.5.1.

## The design in short

- **Class diagram:** 20 classes. Fifteen hold data, such as `Site`, `Incident` and `Finding`. Five are services
  that do the work, such as `Detector` and `Executor`.
- **Database schema:** 27 tables, 251 columns and 41 links for PostgreSQL. Each table comes with its columns,
  types, keys and rules.
- **ERD:** all 27 tables with their keys on one landscape page.
- **The main idea:** an incident can link to a known weakness in the same route or package. This link is in the
  center of both diagrams.

## What was checked

| Check | Result |
|---|---|
| The schema on a real PostgreSQL 16 | 140 tests passed |
| Do these tests notice a missing rule? | Yes, all 162 rules that I removed, one at a time |
| The class diagram against the database | 0 problems |
| The Word file against the database and both diagrams | 0 problems |
| Do these checks notice a mistake? | Yes, all 40 mistakes that I planted, one at a time |
| Every page of the Word file, looked at as a picture | No table continues on a second page |

These checks are about the design only. The product itself is not built, so nothing here says that it works.

## The plan in short

The [plan](implementation/plan.md) had seven steps, and all of them are done: the file with both figures, the
class diagram section, the column tables, the text of the schema section, the ERD section, the sources, and
the final check.

## Files

| File | Contents |
|---|---|
| [report/](../../report) | The Word file, and both figures as PNG and SVG |
| [rough-idea.md](rough-idea.md), [idea-honing.md](idea-honing.md) | Your request, and your answers to the questions |
| [research/database-facts.md](research/database-facts.md) | What the handbook says about each table |
| [research/class-candidates.md](research/class-candidates.md) | How the 20 classes were chosen |
| [research/notation-and-sources.md](research/notation-and-sources.md) | The notation and the sources |
| [design/detailed-design.md](design/detailed-design.md) | The approved design, with the reasons for each choice |
| [design/schema.sql](design/schema.sql), [design/schema-test.sql](design/schema-test.sql) | The database, and its tests |
| [design/tables.md](design/tables.md) | All columns of all tables |
| [design/diagrams](design/diagrams) | The PlantUML sources and the images |
| [design/tools](design/tools) | The programs that make and check the files |
| [implementation/plan.md](implementation/plan.md) | The plan |

## Please check before you submit

- **The sources.** I could confirm most of them only through search results. Open each one, and add the date of
  your visit to the three websites if your university asks for it.
- **Microsoft Word.** I looked at the pages in LibreOffice. In Word, a page can end at a different place.
- **Three choices** that change the plan the most: numbers 1, 10 and 15 in the
  [design](design/detailed-design.md#decisions-for-you).
- **The open values.** The team still has to choose the severity of each rule, the limits of the sliding
  windows, the sign-in lock, and how long incidents are kept.

## Next steps

1. Paste the sections into the report.
2. Show the class diagram and the ERD to the team, because everyone will build on them.
3. When the team writes the code, start from `schema.sql`. If a table changes, make the report files again with
   the steps in [AGENTS.md](../../AGENTS.md#making-the-report-files-again).
