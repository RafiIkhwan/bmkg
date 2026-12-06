-- Runs once on first start of an empty volume. The API applies its own migrations.
CREATE DATABASE IF NOT EXISTS bmkg_test;
GRANT ALL PRIVILEGES ON bmkg_test.* TO 'bmkg'@'%';
