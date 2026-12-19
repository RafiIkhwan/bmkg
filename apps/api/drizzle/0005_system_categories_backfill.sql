-- System categories for BMKG v2. Non-destructive and idempotent: no DROP/DELETE,
-- existing custom categories and full transaction history stay intact (linked by id, not name).
-- 1) Align legacy default category names with the new names. Only is_default rows, and only when
--    the user does not already have a category with that name (preserves unique index user_id + type + name).
UPDATE `categories` c SET c.`name` = 'Kos & Tagihan'
WHERE c.`is_default` = 1 AND c.`type` = 'expense' AND c.`name` = 'Kos/Tagihan'
  AND NOT EXISTS (SELECT 1 FROM (SELECT `user_id` FROM `categories` WHERE `type` = 'expense' AND `name` = 'Kos & Tagihan') x WHERE x.`user_id` = c.`user_id`);
--> statement-breakpoint
UPDATE `categories` c SET c.`name` = 'Gaji & Freelance'
WHERE c.`is_default` = 1 AND c.`type` = 'income' AND c.`name` = 'Gaji/Freelance'
  AND NOT EXISTS (SELECT 1 FROM (SELECT `user_id` FROM `categories` WHERE `type` = 'income' AND `name` = 'Gaji & Freelance') x WHERE x.`user_id` = c.`user_id`);
--> statement-breakpoint
UPDATE `categories` c SET c.`name` = 'Hadiah & Bonus'
WHERE c.`is_default` = 1 AND c.`type` = 'income' AND c.`name` = 'Hadiah/Bonus'
  AND NOT EXISTS (SELECT 1 FROM (SELECT `user_id` FROM `categories` WHERE `type` = 'income' AND `name` = 'Hadiah & Bonus') x WHERE x.`user_id` = c.`user_id`);
--> statement-breakpoint
-- 2) Existing users receive the new "Cashback & Refund" income category.
INSERT INTO `categories` (`user_id`, `name`, `type`, `icon`, `is_default`, `is_archived`)
SELECT u.`id`, 'Cashback & Refund', 'income', 'cashback', 1, 0 FROM `users` u
WHERE NOT EXISTS (SELECT 1 FROM `categories` c WHERE c.`user_id` = u.`id` AND c.`type` = 'income' AND c.`name` = 'Cashback & Refund');
