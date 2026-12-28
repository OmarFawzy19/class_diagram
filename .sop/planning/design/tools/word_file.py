"""A small builder for Word files: headings, text, tables, and figures on landscape pages.

Captions number themselves in Word. Text can contain `code`, **bold**, <i>italics</i>, {key} for a link to a figure or
table, and [@key] for a source. Needs python-docx.
"""
import hashlib
import re
from datetime import datetime, timezone

from docx import Document
from docx.enum.style import WD_STYLE_TYPE
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Mm, Pt, RGBColor
from docx.text.paragraph import Paragraph

FONT, CODE_FONT = 'Times New Roman', 'Courier New'
MARKUP = re.compile(r'(`[^`]+`|\*\*[^*]+\*\*|<i>[^<]+</i>|\{\w+\}|\[@\w+\])')
MM = 56.693  # one millimeter in Word's unit, a twentieth of a point
TEXT_WIDTH = 159.2  # A4 with margins of 25.4 mm
LINE = '808080'
SHORT = 30  # a table with up to this number of rows stays on one page


def add(parent, tag, **attributes):
    """Add an XML element to a parent and return it."""
    element = OxmlElement(f'w:{tag}')
    for name, value in attributes.items():
        element.set(qn(f'w:{name}'), str(value))
    parent.append(element)
    return element


class WordFile:
    def __init__(self, title, sources):
        self.doc = Document()
        self.sources, self.cited = sources, []
        self.count = {'Figure': 0, 'Table': 0}
        self.names = {}  # key of a figure or table: its number, such as Table 3
        self.links = []  # places in the text that wait for such a number
        self.after_table = False
        self._styles()
        self.doc.element.body.replace(self.doc.element.body.sectPr, self._section(landscape=False))
        about = self.doc.core_properties
        about.title, about.author, about.comments, about.keywords, about.last_modified_by = title, '', '', '', ''
        about.created = about.modified = datetime.now(timezone.utc)  # the template has a date in 2013

    # Styles. Headings and captions are Word's own, so pasted text takes the look of the report.

    def _styles(self):
        styles = self.doc.styles
        for name in ('Table Text', 'Column Text', 'Figure Image', 'Reference'):
            styles.add_style(name, WD_STYLE_TYPE.PARAGRAPH).quick_style = True
        self._style('Normal', 12, after=8, line=1.15)
        self._style('List Bullet', 12, after=3, line=1.15)
        self._style('Heading 3', 14, before=18, after=6, bold=True, keep=True)
        self._style('Heading 4', 13, before=16, after=6, bold=True, keep=True)
        self._style('Heading 5', 12, before=12, after=4, bold=True, keep=True)
        self._style('Caption', 10, before=6, after=4, bold=True)
        styles['Caption'].paragraph_format.alignment = 1
        self._style('Table Text', 10, before=1, after=1)
        self._style('Column Text', 9, before=0.5, after=0.5)
        self._style('Figure Image', 12, keep=True)
        styles['Figure Image'].paragraph_format.alignment = 1
        self._style('Reference', 12, after=4)
        styles['Reference'].paragraph_format.left_indent = Mm(9)
        styles['Reference'].paragraph_format.first_line_indent = Mm(-9)
        code = styles.add_style('Code Text', WD_STYLE_TYPE.CHARACTER)
        self._font(code, CODE_FONT, 10)
        for name in ('Table Text', 'Column Text', 'Code Text'):
            styles[name].font.no_proof = True  # Word would mark names such as org_id as spelling mistakes
        compatible = self.doc.settings.element.find('.//' + qn('w:compatSetting'))
        compatible.set(qn('w:val'), '15')  # the current format of Word, not a compatibility mode
        self.doc.settings.element.find(qn('w:zoom')).set(qn('w:percent'), '100')

    def _style(self, name, size, before=0, after=0, line=1, bold=False, keep=False):
        style = self.doc.styles[name]
        self._font(style, FONT, size)
        style.font.bold, style.font.italic, style.font.color.rgb = bold, False, RGBColor(0, 0, 0)
        form = style.paragraph_format
        form.space_before, form.space_after, form.line_spacing, form.keep_with_next = Pt(before), Pt(after), line, keep

    @staticmethod
    def _font(style, name, size):
        style.font.size = Pt(size)
        fonts = style.element.get_or_add_rPr().get_or_add_rFonts()
        fonts.attrib.clear()  # the theme fonts of the template would win over the name
        for script in ('ascii', 'hAnsi', 'cs', 'eastAsia'):
            fonts.set(qn(f'w:{script}'), name)

    # Text

    def heading(self, level, text):
        self.after_table = False
        self.doc.add_paragraph(text, style=f'Heading {level}')

    def text(self, text, style=None, keep=False):
        """A paragraph. `keep` holds it on the same page as the table or list that follows."""
        paragraph = self.doc.add_paragraph(style=style)
        paragraph.paragraph_format.keep_with_next = keep or None
        if self.after_table:
            paragraph.paragraph_format.space_before = Pt(10)
        self.after_table = False
        self._fill(paragraph, text)
        return paragraph

    def bullets(self, *items):
        for item in items:
            last = self.text(item, 'List Bullet')
        last.paragraph_format.space_after = Pt(8)

    def _fill(self, paragraph, text, in_table=False, bold=False):
        for part in MARKUP.split(text):
            if part.startswith('`'):
                run = paragraph.add_run(part[1:-1], style=None if in_table else 'Code Text')
                run.italic = True if in_table else None
            elif part.startswith('**'):
                paragraph.add_run(part[2:-2]).bold = True
            elif part.startswith('<i>'):
                paragraph.add_run(part[3:-4]).italic = True
            elif part.startswith('{'):
                self.links.append((self._field(paragraph, f'REF {self._bookmark(part[1:-1])} \\h', '?'), part[1:-1]))
            elif part.startswith('[@'):
                key = part[2:-1]
                if key not in self.cited:
                    self.cited.append(key)
                paragraph.add_run(f'[{self.cited.index(key) + 1}]')
            elif part:
                paragraph.add_run(part).bold = bold or None

    # Captions and links to them

    @staticmethod
    def _bookmark(key):
        return f"_Ref{int(hashlib.sha256(key.encode()).hexdigest(), 16) % 10 ** 9:09d}"

    @staticmethod
    def _field(paragraph, instruction, result):
        """A Word field, which Word can calculate again. Returns the place of the result."""
        add(paragraph.add_run()._r, 'fldChar', fldCharType='begin')
        code = add(paragraph.add_run()._r, 'instrText')
        code.text = f' {instruction} '
        code.set(qn('xml:space'), 'preserve')
        add(paragraph.add_run()._r, 'fldChar', fldCharType='separate')
        run = paragraph.add_run(result)
        add(paragraph.add_run()._r, 'fldChar', fldCharType='end')
        return run

    def _caption(self, kind, key, text):
        self.count[kind] += 1
        self.names[key] = f'{kind} {self.count[kind]}'
        paragraph = self.doc.add_paragraph(style='Caption')
        number = len(self.names)
        add(paragraph._p, 'bookmarkStart', id=number, name=self._bookmark(key))
        paragraph.add_run(f'{kind} ')
        self._field(paragraph, f'SEQ {kind} \\* ARABIC', str(self.count[kind]))
        add(paragraph._p, 'bookmarkEnd', id=number)
        paragraph.add_run(f': {text}')
        return paragraph

    # Tables

    def table(self, key, caption, header, rows, widths, fill='E7E6E6', style='Table Text', first=None, last=None):
        """A table with its caption above. `first` and `last` are texts in a row that fills the whole width."""
        paragraph = self._caption('Table', key, caption)
        paragraph.paragraph_format.keep_with_next = True
        paragraph.paragraph_format.space_before = Pt(12)
        widths = [round(w * TEXT_WIDTH * MM / sum(widths)) for w in widths]
        table = OxmlElement('w:tbl')
        self.doc.element.body.sectPr.addprevious(table)
        form = add(table, 'tblPr')
        add(form, 'tblW', w=5000, type='pct')  # as wide as the text, also in a report with other margins
        add(form, 'jc', val='center')
        borders = add(form, 'tblBorders')
        for side in ('top', 'left', 'bottom', 'right', 'insideH', 'insideV'):
            add(borders, side, val='single', sz=4, space=0, color=LINE)
        margins = add(form, 'tblCellMar')
        for side in ('left', 'right'):
            add(margins, side, w=80, type='dxa')
        grid = add(table, 'tblGrid')
        for width in widths:
            add(grid, 'gridCol', w=width)
        lines = [([first], None, False, True)] if first else []
        lines += [(header, fill, True, True)] + [(row, None, False, False) for row in rows]
        lines += [([last], None, False, False)] if last else []
        for number, (cells, color, bold, repeat) in enumerate(lines, 1):
            # A short table stays on one page. A long one can continue on the next page, but never with a single row.
            keep = number < len(lines) and (len(lines) <= SHORT or number <= 4 or number >= len(lines) - 2)
            self._row(table, cells, widths, style, color, bold, repeat, keep)
        self.after_table = True

    def _row(self, table, cells, widths, style, fill, bold, repeat, keep):
        row = add(table, 'tr')
        form = add(row, 'trPr')
        add(form, 'cantSplit')
        if repeat:
            add(form, 'tblHeader')
        whole = len(cells) == 1 < len(widths)
        for text, width in zip(cells, [sum(widths)] if whole else widths):
            cell = add(row, 'tc')
            form = add(cell, 'tcPr')
            add(form, 'tcW', w=width, type='dxa')
            if whole:
                add(form, 'gridSpan', val=len(widths))
            if fill:
                add(form, 'shd', val='clear', color='auto', fill=fill)
            paragraph = Paragraph(add(cell, 'p'), self.doc._body)
            paragraph.style = self.doc.styles[style]
            paragraph.paragraph_format.keep_with_next = keep or None
            self._fill(paragraph, text, in_table=True, bold=bold)

    # Figures

    def figure(self, key, path, caption, alternative, width):
        """A figure and its caption on a landscape page of their own. The width is in millimeters."""
        self._end_section(landscape=False)
        picture = self.doc.add_paragraph(style='Figure Image').add_run().add_picture(str(path), width=Mm(width))
        picture._inline.docPr.set('descr', alternative)
        self._caption('Figure', key, caption)
        self._end_section(landscape=True)

    def _end_section(self, landscape):
        """End the page setup with the last paragraph, so no empty paragraph can fill a page of its own."""
        last = self.doc.element.body.sectPr.getprevious()
        if last.tag != qn('w:p'):
            raise ValueError('put a paragraph between a table and a figure')
        last.get_or_add_pPr().append(self._section(landscape))

    @staticmethod
    def _section(landscape):
        size, margin = (297, 210) if landscape else (210, 297), 15 if landscape else 25.4
        section = OxmlElement('w:sectPr')
        page = add(section, 'pgSz', w=round(size[0] * MM), h=round(size[1] * MM))
        if landscape:
            page.set(qn('w:orient'), 'landscape')
        margins = {side: round(margin * MM) for side in ('top', 'right', 'bottom', 'left')}
        add(section, 'pgMar', **margins, header=round(margin * MM / 2), footer=round(margin * MM / 2), gutter=0)
        return section

    # The end of the file

    def references(self):
        if set(self.cited) != set(self.sources):
            raise ValueError(f'sources that the text does not use: {set(self.sources) - set(self.cited)}')
        for number, key in enumerate(self.cited, 1):
            self.text(f'[{number}]\t{self.sources[key]}', 'Reference')

    def save(self, path):
        for run, key in self.links:
            run.text = self.names[key]
        self.doc.save(path)
