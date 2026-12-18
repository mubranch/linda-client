import Foundation

/// What the model is told about the drawn blocks a document can hold beyond charts and diagrams: formulas and CSV
/// tables. Kept out of DocumentTool's instructions so the tool can be rewritten without touching it; the document
/// instructions include it after the lines about ```chart and ```mermaid blocks.
nonisolated enum DocumentBlocksGuide {
    static let text = """
    - Formulas: a ```latex block of bare TeX (no $$ or \\[ \\] around it) draws as a centered display formula, \
    one per paragraph; aligned, cases and matrix environments work. Use it for equations worth setting apart, not \
    for a number or a symbol inside a sentence.
    - Data tables: a ```csv block (a header row, then rows; quote cells holding commas) draws as a read-only table \
    and exports as one. Prefer it to a Markdown table for raw data of many rows or columns; keep a Markdown table \
    for a small, formatted one.
    """
}
