CREATE TABLE `inbox_items` (
	`id` int AUTO_INCREMENT NOT NULL,
	`user_id` int NOT NULL,
	`source` enum('notification','ocr','recurring') NOT NULL,
	`status` enum('pending','approved','rejected') NOT NULL DEFAULT 'pending',
	`suggested_type` enum('income','expense') NOT NULL,
	`suggested_amount` decimal(15,2),
	`suggested_merchant` varchar(120),
	`suggested_note` varchar(255),
	`suggested_account_id` int,
	`suggested_category_id` int,
	`raw_payload` text,
	`receipt_path` varchar(255),
	`is_possible_duplicate` boolean NOT NULL DEFAULT false,
	`recurring_rule_id` int,
	`occurrence_date` date,
	`transaction_id` int,
	`detected_at` datetime NOT NULL,
	`created_at` timestamp NOT NULL DEFAULT (now()),
	CONSTRAINT `inbox_items_id` PRIMARY KEY(`id`),
	CONSTRAINT `inbox_items_recurring_cycle_uq` UNIQUE(`recurring_rule_id`,`occurrence_date`)
);
--> statement-breakpoint
CREATE TABLE `recurring_rules` (
	`id` int AUTO_INCREMENT NOT NULL,
	`user_id` int NOT NULL,
	`account_id` int NOT NULL,
	`category_id` int NOT NULL,
	`type` enum('income','expense') NOT NULL,
	`amount` decimal(15,2) NOT NULL,
	`note` varchar(120) NOT NULL,
	`frequency` enum('daily','weekly','monthly') NOT NULL,
	`anchor_day` tinyint NOT NULL,
	`execution_mode` enum('inbox','auto') NOT NULL,
	`next_run_date` date NOT NULL,
	`is_active` boolean NOT NULL DEFAULT true,
	`created_at` timestamp NOT NULL DEFAULT (now()),
	CONSTRAINT `recurring_rules_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
ALTER TABLE `inbox_items` ADD CONSTRAINT `inbox_items_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `inbox_items` ADD CONSTRAINT `inbox_items_suggested_account_id_accounts_id_fk` FOREIGN KEY (`suggested_account_id`) REFERENCES `accounts`(`id`) ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `inbox_items` ADD CONSTRAINT `inbox_items_suggested_category_id_categories_id_fk` FOREIGN KEY (`suggested_category_id`) REFERENCES `categories`(`id`) ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `inbox_items` ADD CONSTRAINT `inbox_items_recurring_rule_id_recurring_rules_id_fk` FOREIGN KEY (`recurring_rule_id`) REFERENCES `recurring_rules`(`id`) ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `inbox_items` ADD CONSTRAINT `inbox_items_transaction_id_transactions_id_fk` FOREIGN KEY (`transaction_id`) REFERENCES `transactions`(`id`) ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `recurring_rules` ADD CONSTRAINT `recurring_rules_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `recurring_rules` ADD CONSTRAINT `recurring_rules_account_id_accounts_id_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `recurring_rules` ADD CONSTRAINT `recurring_rules_category_id_categories_id_fk` FOREIGN KEY (`category_id`) REFERENCES `categories`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `inbox_items_user_status_idx` ON `inbox_items` (`user_id`,`status`);--> statement-breakpoint
CREATE INDEX `recurring_rules_due_idx` ON `recurring_rules` (`is_active`,`next_run_date`);--> statement-breakpoint
CREATE INDEX `recurring_rules_user_idx` ON `recurring_rules` (`user_id`);