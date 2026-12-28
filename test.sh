#!/bin/sh
# Runs the package's tests against a real MySQL or MariaDB in Docker, with
# coverage: ./test.sh [binx test arguments]
#
# MySQL 8.4 by default; another server with DB_IMAGE=mariadb:11.4 ./test.sh,
# and every supported one, one after the other, with ./test.sh --all.
# The server listens on 127.0.0.1:53306 with TLS (tests/data's certificates)
# and one user per login method (tests/data/init.sql); a read-only one, for
# target_session_attrs, on 53307.
set -eu
cd "$(dirname "$0")"

if [ "${1:-}" = "--all" ]; then
  shift
  for image in mysql:8.0 mysql:8.4 mysql:9 mariadb:10.6 mariadb:10.11 mariadb:11.4 mariadb:11.8; do
    echo "== $image"
    DB_IMAGE=$image ./test.sh "$@" || exit 1
  done
  exit 0
fi

image=${DB_IMAGE:-mysql:8.4}
name=binx-mysql-test
readonly_name=binx-mysql-readonly
docker rm -fv "$name" "$readonly_name" >/dev/null 2>&1 || true

# Which lines of init.sql this server runs.
case "$image" in
  mariadb*) keep=MARIADB; drop=MYSQL; extra="" ;;
  mysql:8.0*) keep=MYSQL; drop=MARIADB; extra="--default-authentication-plugin=caching_sha2_password" ;;
  mysql:8*) keep=MYSQL; drop=MARIADB; extra="--mysql-native-password=ON" ;;
  *) keep=MYSQL; drop=MARIADB; extra="" ;;
esac
init=$(mktemp -d)
sed -e "/@$drop@/d" -e "s/^-- @$keep@ //" tests/data/init.sql > "$init/init.sql"
chmod 755 "$init"; chmod 644 "$init/init.sql"

start() {
  cname=$1; cport=$2; shift 2
  docker run -d --name "$cname" -p "127.0.0.1:$cport:3306" \
    -e MYSQL_ROOT_PASSWORD=root -e MARIADB_ROOT_PASSWORD=root \
    -v "$PWD/tests/data:/testdata:ro" -v "$init:/docker-entrypoint-initdb.d:ro" "$image" \
    --ssl-ca=/testdata/trusted.pem --ssl-cert=/testdata/server.pem --ssl-key=/testdata/server.key $extra "$@" >/dev/null
}
start "$name" 53306
start "$readonly_name" 53307 --read-only=ON
trap 'docker rm -fv "$name" "$readonly_name" >/dev/null 2>&1; rm -rf "$init"' EXIT

# Ready when root logs in over TCP and the test database exists.
for n in "$name" "$readonly_name"; do
  i=0
  until docker exec "$n" sh -c 'command -v mysql >/dev/null && c=mysql || c=mariadb; $c -h127.0.0.1 -uroot -proot -e "use shop" 2>/dev/null'; do
    i=$((i + 1)); [ "$i" -gt 240 ] && { docker logs "$n"; exit 1; }
    sleep 0.5
  done
done

# The server's RSA public key (MySQL makes one at its first start), for
# server_public_key.
docker exec "$name" sh -c 'cat /var/lib/mysql/public_key.pem 2>/dev/null' > tests/data/server_public_key.pem || true
export DB_IMAGE=$image

binx test --coverage --min 100 "$@"

# The example program runs too, against the same server.
if [ "$#" -eq 0 ]; then
  echo "examples/cities.bx"
  out=$(cd examples && DATABASE_URL="mysql://caching_user:p%40ss%3Aw%2Frd%20%C3%A9@127.0.0.1:53306/shop?ssl_mode=require&ssl_ca=../tests/data/ca.pem" binx run cities.bx)
  echo "$out" | sed 's/^/  /'
  echo "$out" | tail -1 | grep -qx "done"
fi
