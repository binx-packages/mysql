-- The test server: one user per login method, with throwaway passwords,
-- and databases for the tests (see test.sh). Run as root at the first
-- start; @MARIADB@ lines only on MariaDB, @MYSQL@ lines only on MySQL.
create database shop;
create database shard_1;
create database shard_2;
create database shard_3;

-- @MYSQL@ create user caching_user identified with caching_sha2_password by 'p@ss:w/rd é';
-- @MYSQL@ create user key_user identified with caching_sha2_password by 'key secret';
-- @MYSQL@ create user fetch_user identified with caching_sha2_password by 'fetch secret';
-- @MYSQL@ create user sha256_user identified with sha256_password by 'sha256 secret';
-- @MARIADB@ create user caching_user identified by 'p@ss:w/rd é';
create user tls_only identified by 'tls secret' require ssl;
create user cert_user identified by 'cert secret' require x509;
create user reader identified by 'reader secret';
create user empty_user;

grant all on shop.* to caching_user, tls_only;
grant all on shard_1.* to caching_user;
grant all on shard_2.* to caching_user;
grant all on shard_3.* to caching_user;
grant select on shop.* to reader;
grant all on shop.* to cert_user;
-- @MYSQL@ grant all on shop.* to key_user, fetch_user;
-- @MYSQL@ grant all on shop.* to sha256_user;
grant all on shop.* to empty_user;
-- To read information_schema.innodb_trx (a transaction's isolation level).
grant process on *.* to caching_user;
-- KILL QUERY on its own connections needs nothing; on others', this.
-- @MYSQL@ grant connection_admin on *.* to caching_user;
