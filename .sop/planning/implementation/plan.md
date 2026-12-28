# Plan: the Word file

**Goal:** one Word file with report sections 4.3.3.1, 4.3.5.1 and 4.3.5.2, ready to paste into the report.

**Status:** finished on 28 December 2026. The result is in [report](../../../report).

The [design](../design/detailed-design.md) was approved on 28 December 2026. It already contains the tested
schema, both diagrams and the column tables. This plan turns them into the Word file.

## Checklist

- [x] Step 1: Make a Word file with the headings and both figures
- [x] Step 2: Write section 4.3.3.1, Class Diagram
- [x] Step 3: Add the 27 column tables to section 4.3.5.1
- [x] Step 4: Finish the text of section 4.3.5.1, Database Schema
- [x] Step 5: Write section 4.3.5.2, Entity-Relationship Diagram
- [x] Step 6: Add the references
- [x] Step 7: Check the whole file and deliver it

After each step there is a Word file that can be opened and used. Three tools do the work:

| Tool | Job |
|---|---|
| `design/tools/make_word.py` | Writes the Word file from the database, the diagrams and the text of the report |
| `design/tools/word_file.py` | Knows how headings, tables, captions and figures look in Word |
| `design/tools/check_word.py` | Compares the finished file with the database and the class diagram |

## Steps

### Step 1: Make a Word file with the headings and both figures

- **Objective:** a file with the section titles of the report and the two figures, each on its own landscape
  page.
- **Guidance:** use Word's own styles for headings and captions, so the text takes the look of the report when
  it is pasted. Use Word's own numbering for the captions. Add no headers or footers, so the report keeps its
  own.
- **Tests:** the file follows the Word format. Each figure and its caption fit on one page. The figures are the
  same as the approved images.
- **Builds on:** the approved diagrams.
- **Demo:** open the file. It shows the headings, and both figures are large and sharp on landscape pages.

### Step 2: Write section 4.3.3.1, Class Diagram

- **Objective:** the full section, with the text and the tables for the notation, classes, operations,
  relationships and enumerations.
- **Guidance:** use short and simple sentences. Call everything the *proposed design*.
- **Tests:** every class, operation and enumeration in the diagram is explained, and nothing else is. The
  numbers in the relationships table are the same as in the diagram.
- **Builds on:** the file from step 1, and the class diagram.
- **Demo:** section 4.3.3.1 is complete and can be pasted into the report.

### Step 3: Add the 27 column tables to section 4.3.5.1

- **Objective:** one compact table for each database table, with its columns, types, keys and rules.
- **Guidance:** take the contents from the database. A table should stay on one page, and its caption should
  stay with it.
- **Tests:** every cell is compared with the database: 27 tables and 251 columns.
- **Builds on:** the file from step 2, and the tool that makes [tables.md](../design/tables.md).
- **Demo:** any table in the file can be looked up in the database, and they agree.

### Step 4: Finish the text of section 4.3.5.1, Database Schema

- **Objective:** the introduction, table groups, naming rules, data types, tenant isolation and normal forms.
- **Tests:** the numbers in the text and the values of the 14 enum types are the same as in the database.
- **Builds on:** the column tables from step 3.
- **Demo:** section 4.3.5.1 is complete and can be pasted into the report.

### Step 5: Write section 4.3.5.2, Entity-Relationship Diagram

- **Objective:** the introduction, the notation and a table that explains all 41 relationships.
- **Tests:** every link in the database is explained exactly once, with the right numbers and the right result
  when a row is deleted.
- **Builds on:** the ERD from step 1.
- **Demo:** section 4.3.5.2 is complete and can be pasted into the report.

### Step 6: Add the references

- **Objective:** a reference list in IEEE style, with numbers in the text.
- **Tests:** every source is used in the text, and every number in the text has a source.
- **Builds on:** the text from steps 2, 4 and 5.
- **Demo:** each number in the text leads to a source.

### Step 7: Check the whole file and deliver it

- **Objective:** a finished file, and project files that match the approved design.
- **Guidance:** turn every page into a picture and look at it. Then put the Word file and the images into the
  folder `report`. Update `AGENTS.md` and `PROJECT_CONTEXT.md`, so that the next task starts from the approved
  design.
- **Tests:** all checks of steps 1 to 6 pass on the finished file. The text has no words that claim too much,
  no names of teammates and no secrets.
- **Builds on:** everything above.
- **Demo:** open the Word file and paste the three sections into the report.

## How the plan covers the design

| Part of the design | Steps |
|---|---|
| Class diagram | 1, 2 |
| Schema, types and column tables | 3, 4 |
| ERD | 1, 5 |
| Tenant isolation and normal forms | 4 |
| What happens when a row is deleted | 5 |
| Sources | 6 |
| Checks of the Word file | 1 to 7 |
| Changes to the plan of the project | 7 |
