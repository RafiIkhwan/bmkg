CREATE TABLE `pocket_allocations` (
	`id` int AUTO_INCREMENT NOT NULL,
	`pocket_id` int NOT NULL,
	`user_id` int NOT NULL,
	`direction` enum('allocate','withdraw') NOT NULL,
	`amount` decimal(15,2) NOT NULL,
	`note` varchar(255),
	`created_at` timestamp NOT NULL DEFAULT (now()),
	CONSTRAINT `pocket_allocations_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
CREATE TABLE `pockets` (
	`id` int AUTO_INCREMENT NOT NULL,
	`user_id` int NOT NULL,
	`name` varchar(60) NOT NULL,
	`kind` enum('pocket','goal') NOT NULL,
	`allocated_amount` decimal(15,2) NOT NULL DEFAULT '0.00',
	`target_amount` decimal(15,2),
	`target_date` date,
	`is_priority` boolean NOT NULL DEFAULT false,
	`status` enum('active','completed','archived') NOT NULL DEFAULT 'active',
	`created_at` timestamp NOT NULL DEFAULT (now()),
	CONSTRAINT `pockets_id` PRIMARY KEY(`id`)
);
--> statement-breakpoint
ALTER TABLE `pocket_allocations` ADD CONSTRAINT `pocket_allocations_pocket_id_pockets_id_fk` FOREIGN KEY (`pocket_id`) REFERENCES `pockets`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `pocket_allocations` ADD CONSTRAINT `pocket_allocations_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE `pockets` ADD CONSTRAINT `pockets_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE no action ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `pocket_allocations_pocket_idx` ON `pocket_allocations` (`pocket_id`,`created_at`);--> statement-breakpoint
CREATE INDEX `pockets_user_idx` ON `pockets` (`user_id`);