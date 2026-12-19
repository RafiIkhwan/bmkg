// Resets and populates realistic dummy data for an account (defaults to admin@bmkg.local).
// Usage: npm run seed:dummy -- [email]
import { and, eq, inArray } from 'drizzle-orm';
import { createDb } from '../src/db/client.ts';
import {
  accounts,
  categories,
  inboxItems,
  pocketAccounts,
  pocketAllocations,
  pockets,
  recurringRules,
  transactions,
  users,
} from '../src/db/schema.ts';
import { DEFAULT_CATEGORIES } from '../src/defaults.ts';
import { addDays, addMonthsClamped, jakartaDate, jakartaStart } from '../src/lib/calendar.ts';
import { hashPassword } from '../src/lib/password.ts';
import { createUserWithDefaults } from '../src/lib/users.ts';

const url = process.env.DATABASE_URL;
if (!url) throw new Error('DATABASE_URL is not set');
const targetEmail = (process.argv[2] ?? 'admin@bmkg.local').trim().toLowerCase();

/** Returns a UTC Date corresponding to `YYYY-MM-DD HH:mm:00` in Asia/Jakarta (UTC+7). */
function jakartaAt(date: string, hour: number, minute = 0): Date {
  return new Date(jakartaStart(date).getTime() + (hour * 60 + minute) * 60_000);
}

/** Clamps a YYYY-MM-DD date so it never exceeds `maxDate`. */
function clampDate(date: string, maxDate: string): string {
  return date > maxDate ? maxDate : date;
}

const { db, pool } = createDb(url);
try {
  const now = new Date();
  const today = jakartaDate(now);
  const year = today.slice(0, 4);
  const prevMonth1 = addMonthsClamped(`${today.slice(0, 8)}01`, -1).slice(0, 7);
  const prevMonth2 = addMonthsClamped(`${today.slice(0, 8)}01`, -2).slice(0, 7);
  const curMonth = today.slice(0, 7);
  const goalTargetDate = addMonthsClamped(today, 9);
  const nextMonthFirst = addMonthsClamped(`${today.slice(0, 8)}01`, 1);

  await db.transaction(async (tx) => {
    const [user] = await tx.select().from(users).where(eq(users.email, targetEmail));
    let userId: number;
    if (!user) {
      const passwordHash = await hashPassword(process.env.ADMIN_PASSWORD?.trim() || 'AdminBmkg123!');
      userId = await createUserWithDefaults(tx, {
        name: 'Admin BMKG',
        email: targetEmail,
        passwordHash,
        role: 'admin',
      });
    } else {
      userId = user.id;
    }

    // 1. Wipe existing financial data in strict foreign-key order while keeping user & credentials intact.
    const existingPockets = await tx.select({ id: pockets.id }).from(pockets).where(eq(pockets.userId, userId));
    const existingPocketIds = existingPockets.map((p) => p.id);
    await tx.delete(inboxItems).where(eq(inboxItems.userId, userId));
    await tx.delete(pocketAllocations).where(eq(pocketAllocations.userId, userId));
    if (existingPocketIds.length > 0) {
      await tx.delete(pocketAccounts).where(inArray(pocketAccounts.pocketId, existingPocketIds));
    }
    await tx.delete(transactions).where(eq(transactions.userId, userId));
    await tx.delete(recurringRules).where(eq(recurringRules.userId, userId));
    await tx.delete(pockets).where(eq(pockets.userId, userId));
    await tx.delete(accounts).where(eq(accounts.userId, userId));

    // Ensure all 14 system categories exist and are active.
    const existingCats = await tx.select().from(categories).where(eq(categories.userId, userId));
    for (const def of DEFAULT_CATEGORIES) {
      const found = existingCats.find((c) => c.name === def.name && c.type === def.type);
      if (!found) {
        await tx.insert(categories).values({ ...def, userId, isDefault: true, isArchived: false });
      } else if (found.isArchived || !found.isDefault || found.icon !== def.icon) {
        await tx
          .update(categories)
          .set({ isArchived: false, isDefault: true, icon: def.icon })
          .where(and(eq(categories.id, found.id), eq(categories.userId, userId)));
      }
    }
    await tx.update(users).set({ monthlySavingTarget: '1800000.00' }).where(eq(users.id, userId));

    const catRows = await tx.select().from(categories).where(eq(categories.userId, userId));
    const catId = (type: 'income' | 'expense', icon: string): number => {
      const match = catRows.find((c) => c.type === type && c.icon === icon);
      if (!match) throw new Error(`Missing system category ${type}:${icon}`);
      return match.id;
    };

    // 2. Seed wallets (Total active = Rp 8.250.000; Allocated = Rp 4.250.000; Free = Rp 4.000.000).
    const [{ id: bcaId }] = await tx
      .insert(accounts)
      .values({ userId, name: 'BCA', type: 'bank', balance: '6850000.00', isArchived: false })
      .$returningId();
    const [{ id: gopayId }] = await tx
      .insert(accounts)
      .values({ userId, name: 'GoPay', type: 'ewallet', balance: '950000.00', isArchived: false })
      .$returningId();
    const [{ id: tunaiId }] = await tx
      .insert(accounts)
      .values({ userId, name: 'Tunai', type: 'cash', balance: '450000.00', isArchived: false })
      .$returningId();
    await tx.insert(accounts).values({ userId, name: 'OVO Lama', type: 'ewallet', balance: '0.00', isArchived: true });

    // 3. Seed Kantong (budget envelopes) & Goals (target savings) + per-wallet allocations.
    const [{ id: makanPocketId }] = await tx
      .insert(pockets)
      .values({
        userId,
        name: 'Makan & Ngopi',
        kind: 'pocket',
        allocatedAmount: '650000.00',
        status: 'active',
      })
      .$returningId();
    const [{ id: kosPocketId }] = await tx
      .insert(pockets)
      .values({
        userId,
        name: 'Kos & Listrik',
        kind: 'pocket',
        allocatedAmount: '1200000.00',
        status: 'active',
      })
      .$returningId();
    const [{ id: transportPocketId }] = await tx
      .insert(pockets)
      .values({
        userId,
        name: 'Bensin & Transport',
        kind: 'pocket',
        allocatedAmount: '300000.00',
        status: 'active',
      })
      .$returningId();
    await tx.insert(pockets).values({
      userId,
      name: 'Kepanitiaan Kampus',
      kind: 'pocket',
      allocatedAmount: '0.00',
      status: 'archived',
    });

    const [{ id: macbookGoalId }] = await tx
      .insert(pockets)
      .values({
        userId,
        name: 'MacBook Air M3',
        kind: 'goal',
        allocatedAmount: '1500000.00',
        targetAmount: '15000000.00',
        monthlyTarget: '1500000.00',
        targetDate: goalTargetDate,
        isPriority: true,
        status: 'active',
      })
      .$returningId();
    const [{ id: daruratGoalId }] = await tx
      .insert(pockets)
      .values({
        userId,
        name: 'Dana Darurat',
        kind: 'goal',
        allocatedAmount: '600000.00',
        targetAmount: '6000000.00',
        monthlyTarget: '600000.00',
        targetDate: goalTargetDate,
        isPriority: false,
        status: 'active',
      })
      .$returningId();
    await tx.insert(pockets).values({
      userId,
      name: 'Monitor Kerja 27"',
      kind: 'goal',
      allocatedAmount: '0.00',
      targetAmount: '2400000.00',
      monthlyTarget: '800000.00',
      lockedAt: jakartaAt(addDays(today, -18), 16, 0),
      isPriority: false,
      status: 'completed',
    });

    // BCA: 400k + 1.2M + 1.5M + 600k = 3.7M; GoPay: 250k + 150k = 400k; Tunai: 150k.
    await tx.insert(pocketAccounts).values([
      { pocketId: makanPocketId, accountId: bcaId, allocatedAmount: '400000.00' },
      { pocketId: makanPocketId, accountId: gopayId, allocatedAmount: '250000.00' },
      { pocketId: kosPocketId, accountId: bcaId, allocatedAmount: '1200000.00' },
      { pocketId: transportPocketId, accountId: gopayId, allocatedAmount: '150000.00' },
      { pocketId: transportPocketId, accountId: tunaiId, allocatedAmount: '150000.00' },
      { pocketId: macbookGoalId, accountId: bcaId, allocatedAmount: '1500000.00' },
      { pocketId: daruratGoalId, accountId: bcaId, allocatedAmount: '600000.00' },
    ]);

    await tx.insert(pocketAllocations).values([
      {
        pocketId: makanPocketId,
        userId,
        direction: 'allocate',
        amount: '800000.00',
        note: 'Alokasi awal bulan',
        createdAt: jakartaAt(`${curMonth}-01`, 9, 15),
      },
      {
        pocketId: makanPocketId,
        userId,
        direction: 'withdraw',
        amount: '150000.00',
        note: 'Dipakai belanja makan minggu lalu',
        createdAt: jakartaAt(addDays(today, -4), 13, 10),
      },
      {
        pocketId: kosPocketId,
        userId,
        direction: 'allocate',
        amount: '1200000.00',
        note: 'Sisihkan uang kos & listrik',
        createdAt: jakartaAt(`${curMonth}-01`, 9, 20),
      },
      {
        pocketId: transportPocketId,
        userId,
        direction: 'allocate',
        amount: '300000.00',
        note: 'Pos bensin & ojol',
        createdAt: jakartaAt(`${curMonth}-02`, 8, 30),
      },
      {
        pocketId: macbookGoalId,
        userId,
        direction: 'allocate',
        amount: '1500000.00',
        note: 'Tabungan gajian bulan ini',
        createdAt: jakartaAt(`${curMonth}-02`, 10, 0),
      },
      {
        pocketId: daruratGoalId,
        userId,
        direction: 'allocate',
        amount: '600000.00',
        note: 'Setoran rutin dana darurat',
        createdAt: jakartaAt(`${curMonth}-03`, 10, 15),
      },
    ]);

    // 4. Seed multi-month transactions across current year, past 2 months, current month, and this week.
    const earlierMonths = ['02', '04', '06', '08', '09']
      .map((m) => `${year}-${m}-15`)
      .filter((d) => d < `${prevMonth2}-01`);

    const txRows: (typeof transactions.$inferInsert)[] = [
      // Earlier months of current year (for `Tahun ini` 12-bar stacked chart)
      ...earlierMonths.flatMap((d, idx) => [
        {
          userId,
          accountId: bcaId,
          categoryId: catId('income', 'gaji'),
          type: 'income' as const,
          amount: '5200000.00',
          note: 'Gaji & project bulanan',
          source: 'manual' as const,
          transactedAt: jakartaAt(`${d.slice(0, 8)}01`, 9, 0),
        },
        {
          userId,
          accountId: bcaId,
          categoryId: catId('expense', 'kos'),
          type: 'expense' as const,
          amount: '1250000.00',
          note: 'Sewa kos & token listrik',
          source: 'manual' as const,
          transactedAt: jakartaAt(`${d.slice(0, 8)}03`, 10, 30),
        },
        {
          userId,
          accountId: gopayId,
          categoryId: catId('expense', 'makan'),
          type: 'expense' as const,
          amount: `${780000 + idx * 45000}.00`,
          note: 'Makan harian & kopi',
          source: 'manual' as const,
          transactedAt: jakartaAt(d, 12, 45),
        },
        {
          userId,
          accountId: gopayId,
          categoryId: catId('expense', 'transportasi'),
          type: 'expense' as const,
          amount: '310000.00',
          note: 'KRL, GoRide & bensin',
          source: 'manual' as const,
          transactedAt: jakartaAt(`${d.slice(0, 8)}20`, 18, 15),
        },
      ]),

      // 2 months ago (prevMonth2)
      {
        userId,
        accountId: bcaId,
        categoryId: catId('income', 'gaji'),
        type: 'income',
        amount: '5500000.00',
        note: 'Gaji & freelance UI/UX',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth2}-01`, 9, 0),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'kos'),
        type: 'expense',
        amount: '1300000.00',
        note: 'Kos & Wi-Fi bulanan',
        source: 'recurring',
        transactedAt: jakartaAt(`${prevMonth2}-03`, 8, 0),
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'makan'),
        type: 'expense',
        amount: '920000.00',
        note: 'Makan siang & belanja dapur',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth2}-12`, 13, 0),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'pendidikan'),
        type: 'expense',
        amount: '450000.00',
        note: 'Buku referensi & kursus online',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth2}-19`, 19, 30),
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'transportasi'),
        type: 'expense',
        amount: '340000.00',
        note: 'Transport kampus & kantor',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth2}-24`, 17, 45),
      },

      // Last month (prevMonth1)
      {
        userId,
        accountId: bcaId,
        categoryId: catId('income', 'gaji'),
        type: 'income',
        amount: '5800000.00',
        note: 'Gaji bulanan',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth1}-01`, 9, 10),
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('income', 'cashback'),
        type: 'income',
        amount: '85000.00',
        note: 'Cashback promo transaksi',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth1}-10`, 11, 20),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'kos'),
        type: 'expense',
        amount: '1300000.00',
        note: 'Kos & listrik bulanan',
        source: 'recurring',
        transactedAt: jakartaAt(`${prevMonth1}-03`, 8, 0),
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'makan'),
        type: 'expense',
        amount: '980000.00',
        note: 'Konsumsi harian & kopi',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth1}-14`, 12, 30),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'belanja'),
        type: 'expense',
        amount: '620000.00',
        note: 'Perlengkapan kerja & rumah',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth1}-18`, 20, 10),
      },
      {
        userId,
        accountId: tunaiId,
        categoryId: catId('expense', 'hiburan'),
        type: 'expense',
        amount: '240000.00',
        note: 'Nonton bioskop & futsal',
        source: 'manual',
        transactedAt: jakartaAt(`${prevMonth1}-25`, 21, 0),
      },

      // Current month (curMonth, clamped <= today)
      {
        userId,
        accountId: bcaId,
        categoryId: catId('income', 'gaji'),
        type: 'income',
        amount: '6000000.00',
        note: 'Gaji Desember',
        source: 'manual',
        transactedAt: jakartaAt(clampDate(`${curMonth}-01`, today), 9, 0),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('income', 'hadiah'),
        type: 'income',
        amount: '750000.00',
        note: 'Bonus freelance sprint akhir tahun',
        source: 'manual',
        transactedAt: jakartaAt(clampDate(`${curMonth}-08`, today), 15, 20),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'kos'),
        type: 'expense',
        amount: '1300000.00',
        note: 'Bayar kos & internet Desember',
        source: 'recurring',
        transactedAt: jakartaAt(clampDate(`${curMonth}-02`, today), 8, 30),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'belanja'),
        type: 'expense',
        amount: '485000.00',
        merchant: 'Tokopedia',
        note: 'Mouse wireless & kabel USB-C',
        source: 'manual',
        transactedAt: jakartaAt(clampDate(`${curMonth}-06`, today), 19, 45),
      },
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'kesehatan'),
        type: 'expense',
        amount: '185000.00',
        merchant: 'Apotek K-24',
        note: 'Vitamin harian & obat flu',
        source: 'manual',
        transactedAt: jakartaAt(clampDate(`${curMonth}-11`, today), 16, 15),
      },
      // Recent this-week transactions (visible on Dashboard `Transaksi Terakhir` & `Minggu ini`)
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'hiburan'),
        type: 'expense',
        amount: '79000.00',
        merchant: 'Spotify & iCloud',
        note: 'Langganan musik & cloud bulanan',
        source: 'recurring',
        transactedAt: jakartaAt(addDays(today, -3), 10, 0),
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'makan'),
        type: 'expense',
        amount: '150000.00',
        merchant: 'Sate Khas Senayan',
        note: 'Makan malam bareng tim',
        pocketId: makanPocketId,
        pocketDeductionAmount: '150000.00',
        source: 'manual',
        transactedAt: jakartaAt(addDays(today, -2), 19, 30),
      },
      {
        userId,
        accountId: tunaiId,
        categoryId: catId('expense', 'transportasi'),
        type: 'expense',
        amount: '45000.00',
        merchant: 'Pertamina',
        note: 'Isi Pertamax motor',
        source: 'manual',
        transactedAt: jakartaAt(addDays(today, -1), 8, 15),
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'makan'),
        type: 'expense',
        amount: '34000.00',
        merchant: 'Kopi Kenangan',
        note: 'Es Kopi Kenangan Mantan & roti',
        source: 'manual',
        transactedAt: jakartaAt(today, 9, 40),
      },
    ];
    await tx.insert(transactions).values(txRows);

    // 5. Seed recurring schedules & pending Inbox Review items.
    await tx.insert(recurringRules).values([
      {
        userId,
        accountId: bcaId,
        categoryId: catId('expense', 'kos'),
        type: 'expense',
        amount: '1300000.00',
        note: 'Bayar Kos & Internet',
        frequency: 'monthly',
        anchorDay: 2,
        executionMode: 'inbox',
        nextRunDate: `${nextMonthFirst.slice(0, 8)}02`,
        isActive: true,
      },
      {
        userId,
        accountId: gopayId,
        categoryId: catId('expense', 'hiburan'),
        type: 'expense',
        amount: '79000.00',
        note: 'Langganan Spotify & iCloud',
        frequency: 'monthly',
        anchorDay: 16,
        executionMode: 'auto',
        nextRunDate: `${nextMonthFirst.slice(0, 8)}16`,
        isActive: true,
      },
    ]);

    await tx.insert(inboxItems).values([
      {
        userId,
        source: 'notification',
        sourceApp: 'gopay',
        status: 'pending',
        suggestedType: 'expense',
        suggestedAmount: '29000.00',
        suggestedMerchant: 'Fore Coffee',
        suggestedNote: 'Pembayaran QRIS Fore Coffee',
        suggestedAccountId: gopayId,
        suggestedCategoryId: catId('expense', 'makan'),
        rawPayload: 'Pembayaran Rp29.000 di Fore Coffee berhasil via GoPay.',
        suggestedTransactedAt: jakartaAt(today, 11, 15),
        detectedAt: jakartaAt(today, 11, 15),
      },
      {
        userId,
        source: 'ocr',
        status: 'pending',
        suggestedType: 'expense',
        suggestedAmount: '64500.00',
        suggestedMerchant: 'Indomaret Fresh',
        suggestedNote: 'Belanja kebutuhan harian',
        suggestedAccountId: tunaiId,
        suggestedCategoryId: catId('expense', 'belanja'),
        suggestedTransactedAt: jakartaAt(addDays(today, -1), 17, 20),
        detectedAt: jakartaAt(addDays(today, -1), 17, 22),
      },
    ]);

    console.log(
      `Reset & seed dummy selesai untuk ${targetEmail} (userId=${userId}): 3 dompet aktif + 1 arsip, 3 kantong + 1 arsip, 2 goal aktif + 1 selesai, ${txRows.length} transaksi, 2 jadwal rutin, 2 inbox pending.`,
    );
  });
} finally {
  await pool.end();
}
