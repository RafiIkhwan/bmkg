import { describe, expect, it } from 'vitest';
import { addDays, firstOnOrAfter, jakartaDate, jakartaStart, nextOccurrence, periodDates } from '../src/lib/calendar.ts';

describe('Asia/Jakarta calendar', () => {
  it('maps instants to Jakarta dates and back', () => {
    // 17:00Z is midnight in Jakarta (UTC+7).
    expect(jakartaDate(new Date('2026-11-30T16:59:59Z'))).toBe('2026-11-30');
    expect(jakartaDate(new Date('2026-11-30T17:00:00Z'))).toBe('2026-12-01');
    expect(jakartaStart('2026-12-01')).toEqual(new Date('2026-11-30T17:00:00Z'));
    expect(addDays('2028-02-28', 1)).toBe('2028-02-29');
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
  });
});

describe('recurring cycles (FR-008)', () => {
  it('daily and weekly add 1 and 7 days', () => {
    expect(nextOccurrence('2026-12-31', 'daily', 31)).toBe('2027-01-01');
    expect(nextOccurrence('2026-12-28', 'weekly', 28)).toBe('2027-01-04');
  });

  it('monthly on the 31st falls on the last day of short months, then returns to the 31st', () => {
    const run = (start: string, n: number) => {
      const out = [start];
      for (let i = 1; i < n; i++) out.push(nextOccurrence(out[i - 1], 'monthly', 31));
      return out;
    };
    expect(run('2027-01-31', 6)).toEqual(['2027-01-31', '2027-02-28', '2027-03-31', '2027-04-30', '2027-05-31', '2027-06-30']);
    expect(nextOccurrence('2028-01-31', 'monthly', 31)).toBe('2028-02-29'); // leap year
    expect(nextOccurrence('2026-12-31', 'monthly', 31)).toBe('2027-01-31'); // year rollover
    expect(nextOccurrence('2027-02-28', 'monthly', 30)).toBe('2027-03-30');
    expect(nextOccurrence('2027-01-15', 'monthly', 15)).toBe('2027-02-15');
  });

  it('resume finds the first cycle on or after today without stepping back', () => {
    expect(firstOnOrAfter('2027-01-31', 'monthly', 31, '2027-03-05')).toBe('2027-03-31');
    expect(firstOnOrAfter('2027-01-01', 'daily', 1, '2027-01-10')).toBe('2027-01-10');
    expect(firstOnOrAfter('2027-01-01', 'weekly', 1, '2027-01-10')).toBe('2027-01-15');
    expect(firstOnOrAfter('2027-06-01', 'monthly', 1, '2027-01-10')).toBe('2027-06-01'); // already in the future
  });
});

describe('report periods (FR-009)', () => {
  it('week runs Monday to Sunday', () => {
    expect(periodDates('week', '2026-12-02')).toEqual({ from: '2026-11-30', to: '2026-12-06' }); // Rabu
    expect(periodDates('week', '2026-12-06')).toEqual({ from: '2026-11-30', to: '2026-12-06' }); // Minggu
    expect(periodDates('week', '2026-11-30')).toEqual({ from: '2026-11-30', to: '2026-12-06' }); // Senin
  });

  it('month and 3months cover whole calendar months, across year boundaries', () => {
    expect(periodDates('month', '2027-02-10')).toEqual({ from: '2027-02-01', to: '2027-02-28' });
    expect(periodDates('3months', '2026-12-02')).toEqual({ from: '2026-10-01', to: '2026-12-31' });
    expect(periodDates('3months', '2027-01-20')).toEqual({ from: '2026-11-01', to: '2027-01-31' });
    expect(periodDates('3months', '2027-02-01')).toEqual({ from: '2026-12-01', to: '2027-02-28' });
  });
});
