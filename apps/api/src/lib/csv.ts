export function csvCell(value: string | number | null | undefined): string {
  let s = value == null ? '' : String(value);
  // Spreadsheet formula injection, also behind leading whitespace or a BOM ("  =2+2", "\uFEFF=2+2"),
  // and the tab/CR prefixes some spreadsheets skip before evaluating.
  if (/^[\uFEFF \t\r\n]*[=+\-@]/.test(s) || /^[\t\r]/.test(s)) s = `'${s}`;
  return /[",\r\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s;
}
export const csvRow = (values: (string | number | null | undefined)[]) => values.map(csvCell).join(',');
