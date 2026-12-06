ALTER TABLE `inbox_items` MODIFY COLUMN `suggested_type` enum('income','expense');--> statement-breakpoint
ALTER TABLE `inbox_items` ADD `source_app` varchar(32);--> statement-breakpoint
ALTER TABLE `inbox_items` ADD `suggested_transacted_at` datetime;--> statement-breakpoint
ALTER TABLE `inbox_items` ADD `dedupe_key` char(64);--> statement-breakpoint
ALTER TABLE `inbox_items` ADD `resolved_at` datetime;--> statement-breakpoint
ALTER TABLE `inbox_items` ADD CONSTRAINT `inbox_items_user_dedupe_uq` UNIQUE(`user_id`,`dedupe_key`);--> statement-breakpoint
CREATE INDEX `inbox_items_cleanup_idx` ON `inbox_items` (`status`,`resolved_at`);