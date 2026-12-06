import {
  boolean,
  char,
  date,
  datetime,
  decimal,
  index,
  int,
  mysqlEnum,
  mysqlTable,
  text,
  timestamp,
  tinyint,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/mysql-core';

// All money columns are DECIMAL(15,2); drizzle returns them as strings, never floats.
const money = (name: string) => decimal(name, { precision: 15, scale: 2 });

export const users = mysqlTable('users', {
  id: int('id').autoincrement().primaryKey(),
  name: varchar('name', { length: 100 }).notNull(),
  email: varchar('email', { length: 255 }).notNull().unique(),
  passwordHash: varchar('password_hash', { length: 255 }).notNull(),
  monthlySavingTarget: money('monthly_saving_target'),
  role: mysqlEnum('role', ['user', 'admin']).notNull().default('user'),
  createdAt: timestamp('created_at').notNull().defaultNow(),
});

export const inviteCodes = mysqlTable('invite_codes', {
  id: int('id').autoincrement().primaryKey(),
  code: varchar('code', { length: 32 }).notNull().unique(),
  maxUses: int('max_uses').notNull(),
  usedCount: int('used_count').notNull().default(0),
  expiresAt: datetime('expires_at'),
  createdBy: int('created_by').references(() => users.id),
});

// Undangan lewat email (REVAMP-PLAN §4). Satu baris per email: mengundang ulang memutar token dan
// mereset masa berlaku. Token mentah hanya ada di email; DB menyimpan sha256-nya.
export const invitations = mysqlTable(
  'invitations',
  {
    id: int('id').autoincrement().primaryKey(),
    email: varchar('email', { length: 255 }).notNull(),
    tokenHash: char('token_hash', { length: 64 }).notNull(),
    invitedBy: int('invited_by').references(() => users.id, { onDelete: 'set null' }),
    status: mysqlEnum('status', ['pending', 'accepted', 'revoked']).notNull().default('pending'),
    expiresAt: datetime('expires_at').notNull(),
    acceptedAt: datetime('accepted_at'),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [uniqueIndex('invitations_email_uq').on(t.email), uniqueIndex('invitations_token_hash_uq').on(t.tokenHash)],
);

// Reset kata sandi lewat Magic Link (REVAMP-PLAN §4.3): berlaku 30 menit, sekali pakai.
export const passwordResets = mysqlTable(
  'password_resets',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    tokenHash: char('token_hash', { length: 64 }).notNull(),
    expiresAt: datetime('expires_at').notNull(),
    usedAt: datetime('used_at'),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [uniqueIndex('password_resets_token_hash_uq').on(t.tokenHash), index('password_resets_user_idx').on(t.userId)],
);

export const refreshTokens = mysqlTable(
  'refresh_tokens',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    // sha256 of the opaque token; the raw token only ever lives on the device.
    tokenHash: char('token_hash', { length: 64 }).notNull().unique(),
    expiresAt: datetime('expires_at').notNull(),
    revokedAt: datetime('revoked_at'),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [index('refresh_tokens_user_idx').on(t.userId)],
);

export const accounts = mysqlTable(
  'accounts',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    name: varchar('name', { length: 60 }).notNull(),
    type: mysqlEnum('type', ['bank', 'ewallet', 'cash']).notNull(),
    balance: money('balance').notNull().default('0.00'),
    isArchived: boolean('is_archived').notNull().default(false),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [uniqueIndex('accounts_user_name_uq').on(t.userId, t.name)],
);

export const categories = mysqlTable(
  'categories',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    name: varchar('name', { length: 40 }).notNull(),
    type: mysqlEnum('type', ['income', 'expense']).notNull(),
    icon: varchar('icon', { length: 32 }).notNull().default('lainnya'),
    color: varchar('color', { length: 16 }),
    isDefault: boolean('is_default').notNull().default(false),
    isArchived: boolean('is_archived').notNull().default(false),
  },
  // "Lainnya" exists as both income and expense, so type is part of the key.
  (t) => [uniqueIndex('categories_user_type_name_uq').on(t.userId, t.type, t.name)],
);

// Defined in Slice 1 so FR-002 can block deleting accounts/categories that have history.
// Writes to this table (and balance mutation) arrive in Slice 2.
export const transactions = mysqlTable(
  'transactions',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    accountId: int('account_id').notNull().references(() => accounts.id),
    destinationAccountId: int('destination_account_id').references(() => accounts.id),
    categoryId: int('category_id').references(() => categories.id),
    type: mysqlEnum('type', ['income', 'expense', 'transfer']).notNull(),
    amount: money('amount').notNull(),
    adminFee: money('admin_fee').notNull().default('0.00'),
    note: varchar('note', { length: 255 }),
    merchant: varchar('merchant', { length: 120 }),
    receiptPath: varchar('receipt_path', { length: 255 }),
    source: mysqlEnum('source', ['manual', 'notification', 'ocr', 'recurring']).notNull().default('manual'),
    transactedAt: datetime('transacted_at').notNull(),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [index('transactions_user_date_idx').on(t.userId, t.transactedAt)],
);

// FR-004: virtual allocations on top of real balances. Nothing here ever touches accounts.balance.
export const pockets = mysqlTable(
  'pockets',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    name: varchar('name', { length: 60 }).notNull(),
    kind: mysqlEnum('kind', ['pocket', 'goal']).notNull(),
    allocatedAmount: money('allocated_amount').notNull().default('0.00'),
    targetAmount: money('target_amount'),
    targetDate: date('target_date', { mode: 'string' }),
    isPriority: boolean('is_priority').notNull().default(false),
    status: mysqlEnum('status', ['active', 'completed', 'archived']).notNull().default('active'),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [index('pockets_user_idx').on(t.userId)],
);

// FR-008. `note` is the schedule's name ("Uang Kos") and becomes the transaction note.
export const recurringRules = mysqlTable(
  'recurring_rules',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    accountId: int('account_id').notNull().references(() => accounts.id),
    categoryId: int('category_id').notNull().references(() => categories.id),
    type: mysqlEnum('type', ['income', 'expense']).notNull(),
    amount: money('amount').notNull(),
    note: varchar('note', { length: 120 }).notNull(),
    frequency: mysqlEnum('frequency', ['daily', 'weekly', 'monthly']).notNull(),
    // Day of month the user picked (1-31). Short months fall on their last day, then it returns.
    anchorDay: tinyint('anchor_day').notNull(),
    executionMode: mysqlEnum('execution_mode', ['inbox', 'auto']).notNull(),
    nextRunDate: date('next_run_date', { mode: 'string' }).notNull(),
    isActive: boolean('is_active').notNull().default(true),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [index('recurring_rules_due_idx').on(t.isActive, t.nextRunDate), index('recurring_rules_user_idx').on(t.userId)],
);

// FR-005 candidates from recurring schedules (FR-008), Android notifications (FR-006) and Scan Nota (FR-007).
export const inboxItems = mysqlTable(
  'inbox_items',
  {
    id: int('id').autoincrement().primaryKey(),
    userId: int('user_id').notNull().references(() => users.id),
    source: mysqlEnum('source', ['notification', 'ocr', 'recurring']).notNull(),
    // Parser rule id ("bca", "gopay") for notification candidates.
    sourceApp: varchar('source_app', { length: 32 }),
    status: mysqlEnum('status', ['pending', 'approved', 'rejected']).notNull().default('pending'),
    // Null when the parser could not tell money in from money out; the user picks it in SCR-05.
    suggestedType: mysqlEnum('suggested_type', ['income', 'expense']),
    suggestedAmount: money('suggested_amount'),
    suggestedMerchant: varchar('suggested_merchant', { length: 120 }),
    suggestedNote: varchar('suggested_note', { length: 255 }),
    suggestedAccountId: int('suggested_account_id').references(() => accounts.id, { onDelete: 'set null' }),
    suggestedCategoryId: int('suggested_category_id').references(() => categories.id, { onDelete: 'set null' }),
    rawPayload: text('raw_payload'),
    receiptPath: varchar('receipt_path', { length: 255 }),
    isPossibleDuplicate: boolean('is_possible_duplicate').notNull().default(false),
    recurringRuleId: int('recurring_rule_id').references(() => recurringRules.id, { onDelete: 'set null' }),
    // The cycle this candidate stands for; with the rule id it makes each cycle unique.
    occurrenceDate: date('occurrence_date', { mode: 'string' }),
    transactionId: int('transaction_id').references(() => transactions.id, { onDelete: 'set null' }),
    // When it happened (receipt date, notification time); detected_at is when BMKG saw it.
    suggestedTransactedAt: datetime('suggested_transacted_at'),
    // sha256 of a notification's identity: a resend after a lost response returns the same item.
    dedupeKey: char('dedupe_key', { length: 64 }),
    detectedAt: datetime('detected_at').notNull(),
    // Approve/reject time; rejected receipts are deleted 30 days after this.
    resolvedAt: datetime('resolved_at'),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [
    index('inbox_items_user_status_idx').on(t.userId, t.status),
    uniqueIndex('inbox_items_recurring_cycle_uq').on(t.recurringRuleId, t.occurrenceDate),
    uniqueIndex('inbox_items_user_dedupe_uq').on(t.userId, t.dedupeKey),
    index('inbox_items_cleanup_idx').on(t.status, t.resolvedAt),
  ],
);

export const pocketAllocations = mysqlTable(
  'pocket_allocations',
  {
    id: int('id').autoincrement().primaryKey(),
    pocketId: int('pocket_id').notNull().references(() => pockets.id),
    userId: int('user_id').notNull().references(() => users.id),
    direction: mysqlEnum('direction', ['allocate', 'withdraw']).notNull(),
    amount: money('amount').notNull(),
    note: varchar('note', { length: 255 }),
    createdAt: timestamp('created_at').notNull().defaultNow(),
  },
  (t) => [index('pocket_allocations_pocket_idx').on(t.pocketId, t.createdAt)],
);
