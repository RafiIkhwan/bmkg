CREATE TABLE `pocket_accounts` (
	`id` int AUTO_INCREMENT NOT NULL,
	`pocket_id` int NOT NULL,
	`account_id` int NOT NULL,
	`allocated_amount` decimal(15,2) NOT NULL DEFAULT '0.00',
	CONSTRAINT `pocket_accounts_id` PRIMARY KEY(`id`),
	CONSTRAINT `pocket_accounts_uq` UNIQUE(`pocket_id`,`account_id`),
	CONSTRAINT `pocket_accounts_allocated_amount_check` CHECK(`pocket_accounts`.`allocated_amount` >= 0)
);
--> statement-breakpoint
ALTER TABLE `pockets` ADD `monthly_target` decimal(15,2);--> statement-breakpoint
ALTER TABLE `pockets` ADD `locked_at` datetime;--> statement-breakpoint
ALTER TABLE `transactions` ADD `pocket_id` int;--> statement-breakpoint
ALTER TABLE `transactions` ADD `pocket_deduction_amount` decimal(15,2) DEFAULT '0.00' NOT NULL;--> statement-breakpoint
ALTER TABLE `pocket_accounts` ADD CONSTRAINT `pocket_accounts_pocket_id_pockets_id_fk` FOREIGN KEY (`pocket_id`) REFERENCES `pockets`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `pocket_accounts` ADD CONSTRAINT `pocket_accounts_account_id_accounts_id_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `pocket_accounts_account_idx` ON `pocket_accounts` (`account_id`);--> statement-breakpoint
ALTER TABLE `pockets` ADD CONSTRAINT `pockets_monthly_target_check` CHECK (`pockets`.`monthly_target` IS NULL OR `pockets`.`monthly_target` > 0);--> statement-breakpoint
ALTER TABLE `transactions` ADD CONSTRAINT `transactions_pocket_deduction_amount_check` CHECK (`transactions`.`pocket_deduction_amount` >= 0);--> statement-breakpoint
ALTER TABLE `transactions` ADD CONSTRAINT `transactions_pocket_id_pockets_id_fk` FOREIGN KEY (`pocket_id`) REFERENCES `pockets`(`id`) ON DELETE set null ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `transactions_pocket_idx` ON `transactions` (`pocket_id`);