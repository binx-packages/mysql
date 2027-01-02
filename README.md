# mysql

A MySQL and MariaDB client for [BinX](https://github.com/binx-lang/compiler), written in BinX.

```sh
binx add github.com/binx-packages/mysql
```

```
import mysql

type City {
  name: String
  population: Int
}

fn main() -> ! {
  let db = mysql.connect("mysql://binx:secret@localhost:3306/shop")

  let province = "QC"
  let cities: List[City] = db.query("select name, population from cities where province = {province}")
  for c in cities {
    print("{c.name}: {c.population}")
  }

  db.close()
}
```

What it does, in short:

- **Every password login** MySQL and MariaDB use: `caching_sha2_password` (MySQL 8's default, fast login included), `mysql_native_password`, `sha256_password`, and `mysql_clear_password` over TLS only. TLS with certificates always checked.
- **Rows that fill your own types**, and SQL compared with your migrations [when it compiles](https://github.com/binx-lang/compiler/blob/main/docs/databases.md#sql-checked-when-it-compiles).
- **Queries** whose values can't become SQL (no SQL injection), **transactions** that can't be left open, **prepared statements** with binary results.
- **A pool** that many processes share, which replaces broken connections and never loses one.
- **Several servers** in one address (a primary and its replicas), and **shards**: rows spread over databases by a key.
- **Time limits** and **cancelling** (KILL QUERY), **tracing** for OpenTelemetry.
- **Failures with a kind** (`Conflict` for a duplicate or a deadlock, `Unauthorized` for a wrong password...), so a program reacts to the kind, not to the text.
- The same API as the [postgres](https://github.com/binx-packages/postgres) package: code reads the same with either database.
- Tested against **MySQL 8.0, 8.4 and 9** and **MariaDB 10.6, 10.11, 11.4 and 11.8**, with every line of the package run by the tests.

An example that uses most of it: [examples/cities.bx](examples/cities.bx).

## Contents

- [Connecting](#connecting)
- [Queries](#queries)
- [Rows](#rows)
- [Transactions](#transactions)
- [Prepared statements](#prepared-statements)
- [The pool](#the-pool)
- [Several servers: a primary and its replicas](#several-servers-a-primary-and-its-replicas)
- [Shards](#shards)
- [Time limits and cancelling](#time-limits-and-cancelling)
- [Failures](#failures)
- [Tracing](#tracing)
- [SQL injection](#sql-injection)
- [Compared with Go and Rust](#compared-with-go-and-rust)
- [Server versions](#server-versions)
- [Tests](#tests)
- [License](#license)

## Connecting

`mysql.connect(url) -> mysql.Conn!` takes an address (`mariadb://` works too):

```
mysql://user:password@host:port/database?ssl_mode=require&connect_timeout=5
```

| Part | Default | Notes |
|---|---|---|
| `user` | required | |
| `password` | none | Escape special characters: `@` is `%40`, `:` is `%3A`, `/` is `%2F`. |
| `host` | `localhost` | A name, an IPv4 address, or an IPv6 one in brackets: `[::1]`. Several `host:port`, separated by commas, for [a primary and its replicas](#several-servers-a-primary-and-its-replicas). |
| `port` | `3306` | |
| `database` | none | |

Settings after the `?`:

| Setting | Default | What it does |
|---|---|---|
| `ssl_mode` | `prefer` | `prefer`: TLS when the server offers it. `require`: TLS or nothing. `disable`: never. MySQL's `VERIFY_CA` and `VERIFY_IDENTITY` mean `require`. |
| `ssl_ca` | the system's | A PEM file of certificate authorities to trust instead, for a server with its own (most cloud databases give you one). |
| `ssl_cert`, `ssl_key` | none | A client certificate and its key, for a user created with `REQUIRE X509`. |
| `server_public_key` | none | The server's RSA public key (a PEM file), to send the password safely without TLS. |
| `allow_public_key_retrieval` | `no` | `yes`: without TLS or a key file, ask the server for its key. A man in the middle could answer with his own: use only on a network you trust. |
| `connect_timeout` | `30` | Seconds to wait for the connection and the login, as in the `mysql` client. 0: as long as it takes. |
| `timeout` | none | Milliseconds to wait for each answer; past it, the statement is stopped. See [time limits](#time-limits-and-cancelling). |
| `pool_timeout` | `30000` | Milliseconds that a process waits for a connection of [the pool](#the-pool). 0: as long as it takes. |
| `statement_cache` | `100` | How many queries a connection remembers: one that runs again isn't read and planned again by the server. `0` turns it off, for a program between you and the server that shares connections. MySQL keeps at most 16,382 statements for all its connections (`max_prepared_stmt_count`). |
| `application_name` | `binx` | The connection's `program_name`, shown in `performance_schema.session_connect_attrs`. |
| `connection_attributes` | none | Your own attributes for that table, as `name:value` pairs separated by commas: `team:billing,region:qc`. |
| `client_found_rows` | `no` | `yes`: `exec` counts the rows an `UPDATE` matched, even those it left unchanged. |
| `time_zone` | `+00:00` | The connection's time zone. UTC, so a `TIMESTAMP` reads as the moment it holds; a name like `America/Toronto` needs the server's time zone tables. |
| `collation` | the server's | How text compares and sorts, one of `utf8mb4`'s: `utf8mb4_0900_ai_ci`, `utf8mb4_unicode_ci`... |
| `sql_mode` | the server's | The SQL mode, like `STRICT_ALL_TABLES,PIPES_AS_CONCAT`. |
| `target_session_attrs` | `any` | Which of several servers will do: `any`, `read-write`, `read-only`, `primary`, `standby` or `prefer-standby`. |
| `load_balance_hosts` | `disable` | `random`: try the servers in a random order, so connections spread over them. |

A setting the package doesn't know is refused, with the list of the ones it knows, so a typo is never silently ignored.

**Certificates are always checked**, in every mode: name, dates and authority. With `prefer`, a server that offers TLS with a certificate that fails the check is refused, never silently used without encryption.

**The password never travels in clear text** on a connection without TLS. `caching_sha2_password`'s fast login and `mysql_native_password` send a scrambled answer to a challenge. When the server needs the whole password (a first login with `caching_sha2_password`, or `sha256_password`), it goes over TLS, or encrypted with the server's RSA key; without either, the login stops and says which setting to add.

Text is UTF-8 throughout (`utf8mb4`: emoji included), and the connection's time zone is UTC unless `time_zone` says otherwise.

| Function | Gives |
|---|---|
| `db.server_version()` | The server's version, as it says it: `"8.4.3"`, `"11.4.4-MariaDB"`. |
| `db.is_mariadb()` | `true` on MariaDB. |
| `db.status()` | `mysql.Idle` or `mysql.InTransaction`. |
| `db.ping()` | Fails if the server doesn't answer. |
| `db.close()` | Closes the connection. Using it afterwards fails with `Unavailable` ("the connection is closed"). |

## Queries

Say which type you want, and the rows fill it. The values go inside the SQL and are sent apart from it, so they can't become SQL:

```
let users: List[User] = db.query("select id, name, city from users where city = {city}")
let user: User = db.one("select id, name, city from users where id = {id}")
let count: Int = db.one("select count(*) from users")
db.exec("update users set name = {name} where id = {id}")
```

A column that can be NULL goes in a field with a `?`; a NULL anywhere else is a failure that names the column. [Databases](https://github.com/binx-lang/compiler/blob/main/docs/databases.md) has every rule. Below, the same functions with rows and values handled by hand.

| Function | Gives |
|---|---|
| `db.query(sql, values) -> List[mysql.Row]!` | The rows of one statement. |
| `db.one(sql, values) -> mysql.Row!` | Its only row: `NotFound` when there's none, `Conflict` when there's more than one. |
| `db.exec(sql, values) -> Int!` | How many rows one statement inserted, updated or deleted. |
| `db.insert(sql, values) -> Int!` | Runs an `INSERT`, and gives the `AUTO_INCREMENT` id it made. |
| `db.run(sql) -> Int!` | Runs SQL without values: one statement, or several separated by `;` (migrations). How many rows the last one changed. |

**Values** can also go in a list, matched to each `?` in the SQL. They're text, like PHP's PDO: write numbers as `"{n}"`, and `none` for NULL. The server converts them to the column's type.

```
let id = db.insert("insert into users (name, age, city) values (?, ?, ?)", ["Ana", "{age}", none])
```

A `CALL` to a procedure gives the rows of its first result.

## Rows

| Method | Gives | For |
|---|---|---|
| `row.string("name")` | `String?` | any column, as text |
| `row.int("id")` | `Int?` | `TINYINT` to `BIGINT`, `YEAR` |
| `row.float("score")` | `Float?` | `FLOAT`, `DOUBLE` |
| `row.decimal("price")` | `Decimal?` | `DECIMAL` and money: exact |
| `row.bool("active")` | `Bool?` | `BOOLEAN` (a `TINYINT`: 0 or 1) and `BIT(1)` |
| `row.bytes("photo")` | `Bytes?` | `BLOB`, `BINARY`, `VARBINARY`, any column as stored |
| `row.timestamp("at")` | `time.Time?` | `DATETIME`, `TIMESTAMP` and `DATE`, read as UTC |
| `row.columns_of()` | `List[String]` | the column names, in order |

Each gives `none` for NULL. Rows read the same from `query` and from prepared statements. Asking for a column the row doesn't have, or reading `"abc"` as an Int, is a bug in the program, so it stops with what went wrong: `mysql: no column "nmae" in this row (its columns: id, name)`. The same goes for MySQL's zero date (`0000-00-00`), which isn't a date: read it with `row.string`.

## Transactions

`db.transaction` runs a function inside a transaction. It commits if the function succeeds, and rolls back if it fails, passing the failure up unchanged. A transaction written this way can't be left open by mistake.

```
db.transaction(fn(tx) -> ! {
  tx.exec("update accounts set cents = cents - ? where id = ?", ["{amount}", "{from}"])
  tx.exec("update accounts set cents = cents + ? where id = ?", ["{amount}", "{to}"])
})
```

It gives what the function gives, like Laravel's `DB::transaction`:

```
let id = db.transaction(fn(tx) -> Int! {
  tx.exec("insert into orders (city) values (?)", [city])
  tx.one("select last_insert_id() as id", []).int("id") ?? 0
})
```

| Function | Does |
|---|---|
| `db.transaction(work)` | As above. On a pool, the whole transaction runs on one borrowed connection. |
| `db.transaction_with(isolation, work)` | The same at an isolation level: `mysql.ReadUncommitted`, `mysql.ReadCommitted`, `mysql.RepeatableRead` (MySQL's default) or `mysql.Serializable`. A deadlock fails with `Conflict` (error 1213): run it again. |
| `db.begin()`, `db.commit()`, `db.rollback()` | The same by hand. |
| `db.savepoint(name)`, `db.rollback_to(name)`, `db.release_savepoint(name)` | A point inside a transaction to roll back to. |

## Prepared statements

`db.prepare(sql)` prepares a statement once on the server, to run many times with different values. Its results come in MySQL's binary form; rows read the same either way.

```
let find = db.prepare("select name from users where id = ?")

for id in ids {
  print(find.fetch(["{id}"])[0].string("name") ?? "?")
}

find.release()
```

| Method | Gives |
|---|---|
| `statement.fetch(values)` | Its rows. |
| `statement.apply(values)` | How many rows it changed. |
| `statement.release()` | Frees it on the server. |

A statement belongs to the connection that prepared it. On a pool, take one connection with `acquire` first. (`query`, `one`, `exec` and `insert` do this by themselves for a statement that repeats: see `statement_cache`.)

## The pool

`mysql.pool(url, size)` gives up to `size` connections, shared by every process. It's a `Conn` too, so the code is the same with or without one:

```
let db = mysql.pool(url, 10)

for request in requests {
  spawn handle(db, request)        // each process uses db as usual
}
```

- Each call (`query`, `exec`, `run`, `transaction`...) borrows a connection and gives it back when done. While all of them are busy a process waits its turn, 30 seconds at most: then it fails with `Unavailable`, and `e.fields["timeout"]` is `"yes"`. Without that limit, one connection that never comes back would hold everybody for ever. `?pool_timeout=5000` in the address makes it 5 seconds, and 0 waits for as long as it takes; `db.with_timeout(ms)`, when it's shorter, counts for the waiting too.
- A connection that comes back broken is closed and replaced. One left inside a transaction is rolled back. One held by a process that crashes is closed. No connection is ever lost.
- The first connection opens at once, so a wrong address or password fails at `pool(...)`. The others open when they're needed, each in a process of its own: while the database is slow to take one more, whoever waits gets the connections that come back. A pool never opens more than `size`, also when a thousand processes ask at once.
- `db.acquire()` takes one connection for yourself: for a prepared statement, a cancel, or several calls in a row on the same connection. `close()` gives it back.
- A connection that the server closed while it rested (a restart, a limit on idle ones) is replaced before it's lent: the query that comes never knows. Looking costs about a microsecond, and no trip to the server.
- A query on the pool is one trip to the server, as on a connection of its own. Give a connection back inside a transaction, and the pool rolls it back.
- `db.close()` on the pool closes all of its connections. Processes still waiting for one get `Unavailable` ("the pool is closed").

Without a pool, a connection serves one process at a time: give each process its own, or use a pool.

## Several servers: a primary and its replicas

An address may name several servers. The first that answers, and is of the kind asked for, is used:

```
// Writes: whichever server accepts them now (after a failover too).
let db = mysql.pool("mysql://app:secret@db-1:3306,db-2:3306/shop?target_session_attrs=read-write", 10)

// Reads: the replicas, spread over them; the primary if none answers.
let reads = mysql.pool("mysql://app:secret@db-1,db-2,db-3/shop?target_session_attrs=prefer-standby&load_balance_hosts=random", 10)
```

A replica is a server running read-only (`@@global.read_only`, as MySQL and MariaDB replicas are set up). `read-write` and `primary` want a writable server; `read-only` and `standby` a read-only one; `prefer-standby` tries the read-only ones first, then any. A pool checks each connection it opens, so after a failover new connections go to the new primary.

## Shards

For data too large or too busy for one server, rows can be spread over several databases by a key (a customer, a tenant, a city), each database with its own pool:

```
let db = mysql.shards([
  "mysql://app:secret@db-1:3306/shop",
  "mysql://app:secret@db-2:3306/shop",
  "mysql://app:secret@db-3:3306/shop",
], 10)?

db.on(customer_id).exec("insert into orders (customer_id, total) values (?, ?)", [customer_id, "42.50"])?

for shard in db.all() {
  shard.run("create index orders_by_day on orders (day)")?   // migrations: on each
}
```

- `db.on(key)` is the pool of the database holding that key: everything about one key lives there, so transactions and joins on it work as on one server. A report over all of them runs `db.all()` one by one.
- A key's database comes from the key and the databases' names (`host:port/database`), by rendezvous hashing: every program with the same list finds the same database, whatever the list's order. `db.shard_of(key)` says which. The postgres package hashes the same way.
- **A database that is down is never replaced by another**: its keys fail with `Unavailable` until it's back. Writing them elsewhere would split one customer's rows over two databases.
- Adding a database moves about one key in n to it (and only to it): copy those rows over before switching to the new list, using `shard_of` on the new list to find them.

[Vitess](https://vitess.io/) shards inside a proxy instead: to its clients it is one MySQL server.

## Time limits and cancelling

| | Does |
|---|---|
| `?connect_timeout=5` | Gives up connecting and logging in after 5 seconds (30 by itself). |
| `?pool_timeout=ms` | Waits at most `ms` for a connection of [the pool](#the-pool) (30,000 by itself). |
| `db.with_timeout(ms)` or `?timeout=ms` | Waits at most `ms` for the server to take the statement, and at most `ms` for each answer. Past it, the statement is stopped on the server (`KILL QUERY`, from a connection of its own), and the call fails with `Unavailable` and `e.fields["timeout"]` set to `"yes"`. That connection isn't used again: a pool replaces it. |
| `db.cancel()` | From another process, stops the statement this connection is running (`KILL QUERY`): it fails with `Failed` (error 1317, "query execution was interrupted"), and the connection stays usable. |

Unlike PostgreSQL, MySQL's protocol can't tell a late answer from the next one on the same connection, so a connection that timed out is closed instead of reused.

## Failures

Every failure has a **kind** to react to, and a one-line message: the server's text, and its error number in brackets.

```
mysql: Duplicate entry 'ana@example.com' for key 'people.email' [1062]
```

| Kind | When | Errors |
|---|---|---|
| `Conflict` | A duplicate, a missing reference, a deadlock or a lock wait: run it again | 1062, 1451, 1452, 1213, 1205 |
| `Invalid` | A value the column refuses: too long, NULL in a NOT NULL column, out of range | SQLSTATE 22xxx, 23xxx |
| `Unauthorized` | Login refused | 1045, 1698 |
| `Forbidden` | No permission; a password that would travel in clear text | 1044, 1142, 1143, 1227 |
| `NotFound` | No such table, column or database; `one()` found no row | 1146, 1054, 1049 |
| `Unavailable` | Connection lost; server read-only, shutting down or full; too slow | 1290, 1040, 1053 |
| `Failed` | Anything else (a syntax error is 1064) | |

`e.fields` holds `"code"` (the error number), `"sqlstate"` and `"message"` (the server's message):

```
fn sign_up(db: mysql.Conn, email: String, name: String) -> ! {
  db.exec("insert into people (email, name) values (?, ?)", [email, name]) catch e {
    if (e.fields["code"] ?? "") == "1062" {
      return Conflict("this email already has an account")
    }
    return e
  }
}
```

After a failed statement, the connection stays usable.

## Tracing

Every statement can be reported to a tracer: two functions, one called before it and one after. The [observe](https://github.com/binx-packages/observe) package has such a pair, which turns each statement into an OpenTelemetry client span and a value of Prometheus's `db_client_operation_duration_seconds`:

```
import mysql
import observe

let db = mysql.pool(url, 10)?.traced(observe.db_start, observe.db_end)
```

- **What the tracer hears,** named as OpenTelemetry's database conventions name it: `db.system.name` (`mysql` or `mariadb`), `db.namespace` (the database), `db.operation.name` (the SQL's first word), `db.query.text`, `server.address` and `server.port`; then `db.response.returned_rows`, or for a failure `error.type` and `db.response.status_code` (the error number) and the message.
- **Values are never sent:** `db.query.text` is the SQL with its `?`. `run` takes no values, so its SQL is sent as written: keep secrets out of SQL passed to `run`.
- The pool's own checks and rollbacks aren't reported: they aren't yours.

## SQL injection

**Values can't change a query.** Each one travels apart from the SQL, in a prepared statement, so whatever a value contains, it's only ever a value: `x'; drop table users; --` is stored as that text. The package never pastes values into SQL text (Go's `interpolateParams` does, as an option; this package has no such option).

**Never paste a value into the SQL.** That's how SQL injection happens, in any language:

```
db.query("select * from users where name = '{name}'", [])      // don't
db.query("select * from users where name = ?", [name])         // do
```

Names (tables, columns) can't be `?` values. When a name comes from outside, quote it with `mysql.identifier(name)`, which doubles any backquote inside so it can't end the name early:

```
db.run("create table {mysql.identifier(table)} (id int)")
```

**`LOAD DATA LOCAL INFILE` is refused.** With it, a server (or someone pretending to be one) could ask the client for any file it can read. The package never offers it.

**And the compiler checks it.** The SQL of every function here takes only text your program wrote itself, so this doesn't build:

```
db.query("select * from users where email = '{email}'", [])
error: this has text that the program didn't write, and `Conn.query` reads it as SQL
```

A query can still be put together from pieces, as long as each piece is yours: literals, constants, numbers, and `mysql.identifier(name)`, which quotes a name. A function of yours that takes a piece of SQL says so with `@sql(name)` above it. See [Text that is code](https://binx-lang.org/docs/attributes#text-that-is-code).

## Compared with Go and Rust

| | go-sql-driver/mysql | sqlx (Rust) | this package |
|---|---|---|---|
| caching_sha2_password, native, sha256, clear (over TLS) | ✅ | ✅ | ✅ |
| Password over RSA without TLS, key from a file or the server | ✅ | ❌ | ✅ |
| TLS, client certificates | ✅ | ✅ | ✅ |
| Prepared statements, binary rows | ✅ | ✅ | ✅ |
| Repeated queries prepared once, by itself | ❌ | ✅ | ✅ |
| Rows that fill a type | by hand (`Scan`) | ✅ | ✅ |
| SQL checked when it compiles | ❌ | ✅, with a live database or a file saved from one | ✅, from the migrations |
| Several statements in `run`, procedures | ✅ | ✅ | ✅ |
| Last insert id, rows changed | ✅ | ✅ | ✅ |
| Transactions, isolation levels, savepoints | ✅ | ✅ | ✅ |
| Pool that replaces broken connections | ✅ (database/sql) | ✅ | ✅ |
| Time limits that stop the statement on the server | context + KILL | ❌ | ✅ |
| Cancel from another process | ✅ | ❌ | ✅ |
| Several servers, replicas, shards | ❌ | ❌ | ✅ |
| Connection attributes, your own | ✅ | ❌ | ✅ |
| Rows matched instead of changed (`client_found_rows`) | ✅ | ✅ | ✅ |
| OpenTelemetry tracing built in | ❌ | ❌ | ✅ |
| Unknown address settings refused | ❌ | ❌ | ✅ |
| Clear-text password (PAM, LDAP) | opt-in, even without TLS | opt-in, even without TLS | over TLS only |
| `LOAD DATA LOCAL INFILE` | opt-in | ❌ | refused, on purpose |
| Pre-4.1 passwords (`allowOldPasswords`) | opt-in | ❌ | refused, on purpose: broken since 2004 |
| MariaDB's `client_ed25519` login | ✅ | ❌ | not yet |
| Compressed protocol | ✅ | ❌ | not yet |

## Server versions

The package speaks the MySQL client/server protocol (version 10, with 4.1's login), which every MySQL since 4.1 (2004) and every MariaDB speak. To keep working with versions that don't exist yet, it:

- asks only for the capabilities it uses, so a newer server agrees to those;
- answers whatever login method the server switches to, among those it knows, and says clearly when it doesn't know one;
- reads columns of types it has no special reader for as text.

Its tests run against MySQL 8.0, 8.4 and 9 and MariaDB 10.6, 10.11, 11.4 and 11.8 on every change, and once a week even when nothing changed.

## Tests

```sh
./test.sh                              # MySQL 8.4
DB_IMAGE=mariadb:11.4 ./test.sh        # another server
./test.sh --all                        # every supported one, one after the other
```

`test.sh` starts the server in Docker with TLS (the certificates in `tests/data/`) and one user per login method, plus a read-only server for `target_session_attrs`, runs every test with coverage, then runs [examples/cities.bx](examples/cities.bx). Less than 100% of the package's lines run is a failure, on every server: what a server can't do (MariaDB has no `caching_sha2_password`, so no RSA keys) is checked against pretend servers that run everywhere (`tests/wire_test.bx`, `tests/keys_test.bx`).

## License

Apache License, Version 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).
