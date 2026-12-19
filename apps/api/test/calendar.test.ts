import { describe, expect, it } from 'vitest';
import { addDays, addMonthsClamped, diffDays, firstOnOrAfter, isSupportedDate, jakartaDate, jakartaStart, nextOccurrence, periodDates, trendBuckets } from '../src/lib/calendar.ts';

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
    expect(periodDates('week', '2026-12-02')).toEqual({ from: '2026-11-30', to: '2026-12-06' }); // Wednesday
    expect(periodDates('week', '2026-12-06')).toEqual({ from: '2026-11-30', to: '2026-12-06' }); // Sunday
    expect(periodDates('week', '2026-11-30')).toEqual({ from: '2026-11-30', to: '2026-12-06' }); // Monday
  });

  it('month and 3months cover whole calendar months, across year boundaries', () => {
    expect(periodDates('month', '2027-02-10')).toEqual({ from: '2027-02-01', to: '2027-02-28' });
    expect(periodDates('3months', '2026-12-02')).toEqual({ from: '2026-10-01', to: '2026-12-31' });
    expect(periodDates('3months', '2027-01-20')).toEqual({ from: '2026-11-01', to: '2027-01-31' });
    expect(periodDates('3months', '2027-02-01')).toEqual({ from: '2026-12-01', to: '2027-02-28' });
  });
});

describe('year period, custom limit and month clamping', () => {
  it('year covers the whole Jakarta calendar year', () => {
    expect(periodDates('year', '2026-12-31')).toEqual({ from: '2026-01-01', to: '2026-12-31' });
    expect(periodDates('year', '2027-01-01')).toEqual({ from: '2027-01-01', to: '2027-12-31' });
  });

  it('diffDays counts calendar days; 366 inclusive is the custom ceiling', () => {
    expect(diffDays('2026-01-01', '2027-01-01')).toBe(365); // 366 inclusive, allowed
    expect(diffDays('2024-01-01', '2024-12-31')).toBe(365); // leap year, 366 inclusive, allowed
    expect(diffDays('2024-01-01', '2025-01-01')).toBe(366); // 367 inclusive, rejected
    expect(diffDays('2026-03-10', '2026-03-01')).toBe(-9);
    // Years below 100 must not be remapped to 19xx: 0099 is not a leap year, so
    // 0099-01-01..0100-01-01 is exactly the 366-day inclusive ceiling.
    expect(diffDays('0099-01-01', '0100-01-01')).toBe(365);
    expect(diffDays('0099-01-01', '0100-01-02')).toBe(366);
    expect(addDays('0099-12-31', 1)).toBe('0100-01-01');
    expect(addDays('0004-02-28', 1)).toBe('0004-02-29');
    expect(periodDates('month', '0004-02-15')).toEqual({ from: '0004-02-01', to: '0004-02-29' });
    expect(periodDates('month', '0099-02-15')).toEqual({ from: '0099-02-01', to: '0099-02-28' });
    expect(diffDays('2026-03-01', '2026-03-01')).toBe(0);
  });

  it('addMonthsClamped clamps once from the origin, without drift', () => {
    expect(addMonthsClamped('2026-01-31', 1)).toBe('2026-02-28');
    expect(addMonthsClamped('2028-01-31', 1)).toBe('2028-02-29');
    expect(addMonthsClamped('2026-01-31', 2)).toBe('2026-03-31');
    expect(addMonthsClamped('2026-03-31', 1)).toBe('2026-04-30');
    expect(addMonthsClamped('2026-12-15', 2)).toBe('2027-02-15');
    expect(addMonthsClamped('2026-05-20', 0)).toBe('2026-05-20');
  });
});

describe('trend buckets', () => {
  const shape = (period: Parameters<typeof trendBuckets>[0], from: string, to: string) => {
    const { granularity, buckets } = trendBuckets(period, from, to);
    // Gapless union exactly covering the range.
    expect(buckets[0].from).toBe(from);
    expect(buckets.at(-1)!.to).toBe(to);
    for (let i = 1; i < buckets.length; i++) expect(buckets[i].from).toBe(addDays(buckets[i - 1].to, 1));
    return { granularity, buckets };
  };

  it('week: 7 day buckets Monday to Sunday', () => {
    const { granularity, buckets } = shape('week', '2026-12-14', '2026-12-20');
    expect(granularity).toBe('day');
    expect(buckets.map((b) => [b.key, b.label, b.rangeLabel])).toEqual([
      ['2026-12-14', 'Sen', '14 Des 2026'],
      ['2026-12-15', 'Sel', '15 Des 2026'],
      ['2026-12-16', 'Rab', '16 Des 2026'],
      ['2026-12-17', 'Kam', '17 Des 2026'],
      ['2026-12-18', 'Jum', '18 Des 2026'],
      ['2026-12-19', 'Sab', '19 Des 2026'],
      ['2026-12-20', 'Min', '20 Des 2026'],
    ]);
  });

  it('month: week chunks 1-7 .. 29-end; February 28 days has 4, leap February 5', () => {
    const dec = shape('month', '2026-12-01', '2026-12-31');
    expect(dec.granularity).toBe('week');
    expect(dec.buckets.map((b) => [b.key, b.label, b.rangeLabel])).toEqual([
      ['2026-12-W1', 'Mgg 1', '1-7 Des 2026'],
      ['2026-12-W2', 'Mgg 2', '8-14 Des 2026'],
      ['2026-12-W3', 'Mgg 3', '15-21 Des 2026'],
      ['2026-12-W4', 'Mgg 4', '22-28 Des 2026'],
      ['2026-12-W5', 'Mgg 5', '29-31 Des 2026'],
    ]);
    expect(shape('month', '2027-02-01', '2027-02-28').buckets).toHaveLength(4);
    const leap = shape('month', '2028-02-01', '2028-02-29');
    expect(leap.buckets).toHaveLength(5);
    expect(leap.buckets.at(-1)).toMatchObject({ key: '2028-02-W5', rangeLabel: '29 Feb 2028' });
  });

  it('3months and year: calendar month buckets', () => {
    const three = shape('3months', '2026-10-01', '2026-12-31');
    expect(three.granularity).toBe('month');
    expect(three.buckets.map((b) => [b.key, b.label, b.rangeLabel])).toEqual([
      ['2026-10', 'Okt', 'Okt 2026'],
      ['2026-11', 'Nov', 'Nov 2026'],
      ['2026-12', 'Des', 'Des 2026'],
    ]);
    const year = shape('year', '2026-01-01', '2026-12-31');
    expect(year.buckets).toHaveLength(12);
    expect(year.buckets.map((b) => b.label)).toEqual(['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des']);
  });

  it('custom boundaries: 7 day, 8-62 week chunks, 63-366 month buckets', () => {
    expect(shape('custom', '2026-10-01', '2026-10-07').granularity).toBe('day');
    const eight = shape('custom', '2026-10-01', '2026-10-08');
    expect(eight.granularity).toBe('week');
    expect(eight.buckets.map((b) => [b.key, b.label, b.rangeLabel])).toEqual([
      ['2026-10-01', 'Mgg 1', '1-7 Okt 2026'],
      ['2026-10-08', 'Mgg 2', '8 Okt 2026'],
    ]);
    expect(shape('custom', '2026-01-01', '2026-03-03').granularity).toBe('week'); // 62 days
    expect(shape('custom', '2026-01-01', '2026-03-04').granularity).toBe('month'); // 63 days
    const leapYear = shape('custom', '2024-01-01', '2024-12-31'); // 366 inclusive
    expect(leapYear.granularity).toBe('month');
    expect(leapYear.buckets).toHaveLength(12);
  });

  it('custom week chunks cross months and years with exact range labels', () => {
    const cross = shape('custom', '2026-09-28', '2026-10-11');
    expect(cross.buckets.map((b) => b.rangeLabel)).toEqual(['28 Sep-4 Okt 2026', '5-11 Okt 2026']);
    const crossYear = shape('custom', '2026-12-28', '2027-01-10');
    expect(crossYear.buckets.map((b) => [b.key, b.rangeLabel])).toEqual([
      ['2026-12-28', '28 Des 2026-3 Jan 2027'],
      ['2027-01-04', '4-10 Jan 2027'],
    ]);
  });

  it('extreme years terminate: ranges ending 9999-12-31 bucket exactly, wider ranges throw', () => {
    // Regression: string-compared bucket loops never terminated past 9999-12-31, because
    // the next cursor ("10000-01-01") sorts before "9999-12-31" (OOM on a valid query).
    const year9999 = shape('custom', '9999-01-01', '9999-12-31'); // 365 days, month buckets
    expect(year9999.granularity).toBe('month');
    expect(year9999.buckets).toHaveLength(12);
    expect(year9999.buckets.at(-1)).toMatchObject({ key: '9999-12', rangeLabel: 'Des 9999', to: '9999-12-31' });
    const leap366 = shape('custom', '9996-01-01', '9996-12-31'); // leap year, 366 inclusive
    expect(leap366.buckets).toHaveLength(12);
    expect(shape('custom', '9999-12-25', '9999-12-31').buckets).toHaveLength(7); // day granularity
    const weeks = shape('custom', '9999-11-01', '9999-12-31'); // 61 days, week chunks
    expect(weeks.granularity).toBe('week');
    expect(weeks.buckets.at(-1)!.to).toBe('9999-12-31');
    expect(shape('year', '9999-01-01', '9999-12-31').buckets).toHaveLength(12);
    expect(shape('custom', '0001-01-01', '0001-12-31').buckets).toHaveLength(12);
    // No caller can allocate unbounded buckets, whatever range it hands in.
    expect(() => trendBuckets('custom', '2026-01-01', '9999-12-31')).toThrow(RangeError);
    expect(() => trendBuckets('custom', '2026-12-31', '2026-01-01')).toThrow(RangeError);
    expect(isSupportedDate('0001-01-01')).toBe(true);
    expect(isSupportedDate('9999-12-31')).toBe(true);
    expect(isSupportedDate('0000-12-31')).toBe(false);
  });

  it('custom month buckets clip partial first/last months', () => {
    const clipped = shape('custom', '2026-10-15', '2027-01-10');
    expect(clipped.granularity).toBe('month');
    expect(clipped.buckets.map((b) => [b.key, b.rangeLabel, b.from, b.to])).toEqual([
      ['2026-10', '15-31 Okt 2026', '2026-10-15', '2026-10-31'],
      ['2026-11', 'Nov 2026', '2026-11-01', '2026-11-30'],
      ['2026-12', 'Des 2026', '2026-12-01', '2026-12-31'],
      ['2027-01', '1-10 Jan 2027', '2027-01-01', '2027-01-10'],
    ]);
  });
});
