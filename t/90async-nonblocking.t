use strict;
use warnings;

use Test::More;
use DBI;
use Time::HiRes qw(time sleep);

use vars qw($test_dsn $test_user $test_password);
use lib 't', '.';
require 'lib.pl';

# Tests for asynchronous queries. With a MySQL 8.0.16+ client library these
# use the nonblocking C API, see GitHub issue #386.

my $dbh;
eval {$dbh= DBI->connect($test_dsn, $test_user, $test_password,
                      { RaiseError => 0, PrintError => 0, AutoCommit => 1 });};
if (!$dbh) {
    plan skip_all => "no database connection";
}

sub wait_ready {
    my ($h) = @_;
    my $loops = 0;
    until ($h->mysql_async_ready) {
        $loops++;
        sleep 0.01;
    }
    return $loops;
}

# Errors are reported by mysql_async_result, not by do/execute
ok $dbh->do('SELEC 1', { async => 1 }), 'do() with a syntax error starts';
wait_ready($dbh);
ok !defined($dbh->mysql_async_result), 'mysql_async_result returns undef on error';
is $dbh->err, 1064, 'syntax error is reported';
ok $dbh->do('SELECT 1'), 'connection is usable after an async error';

my $sth = $dbh->prepare('SELEC 1', { async => 1 });
ok $sth->execute, 'execute() with a syntax error starts';
ok !defined($sth->mysql_async_result), 'sth mysql_async_result returns undef on error';
is $sth->err, 1064, 'syntax error is reported on the sth';

# execute returns before the query is done
my $start = time;
ok $dbh->do('SELECT SLEEP(1)', { async => 1 });
cmp_ok time - $start, '<', 0.5, 'do() returns right away';
ok !$dbh->mysql_async_ready, 'query is not ready yet';
ok wait_ready($dbh) > 0, 'waited for the query';
is $dbh->mysql_async_result, 1, 'one row';

# A query that is larger than the socket buffers
my $big = 'x' x (4 * 1024 * 1024);
$sth = $dbh->prepare('SELECT LENGTH(?)', { async => 1 });
ok $sth->execute($big), 'execute with a large query';
is $sth->mysql_async_result, 1, 'one row for the large query';
is_deeply $sth->fetchrow_arrayref, [ length $big ], 'large query was sent completely';

# A large result: once mysql_async_ready is true the whole result is read
my $rows = 50000;
$sth = $dbh->prepare(<<SQL, { async => 1 });
WITH RECURSIVE seq (n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < $rows)
SELECT n, REPEAT('y', 100) FROM seq
SQL
SKIP: {
    $dbh->do('SET SESSION cte_max_recursion_depth = 100000')
        or skip 'recursive CTEs not supported', 4;
    ok $sth->execute, 'execute with a large result';
    wait_ready($sth);
    is $sth->mysql_async_result, $rows, 'row count of the large result';
    my $count = 0;
    my $sum = 0;
    while (my $row = $sth->fetchrow_arrayref) {
        $count++;
        $sum += $row->[0];
    }
    is $count, $rows, 'fetched all rows';
    is $sum, $rows * ($rows + 1) / 2, 'rows are correct';
}

# The same statement handle can be executed asynchronously many times
$sth = $dbh->prepare('SELECT ?', { async => 1 });
my $ok = 1;
for my $i (1..100) {
    $sth->execute($i) or $ok = 0;
    $sth->mysql_async_result or $ok = 0;
    my ($v) = $sth->fetchrow_array;
    $ok = 0 unless defined $v && $v == $i;
}
ok $ok, 'many async executions of one statement';
$sth->finish;
undef $sth;

# Disconnect while a query is in flight
ok $dbh->do('SELECT SLEEP(1)', { async => 1 });
ok $dbh->disconnect, 'disconnect with an async query in flight';

done_testing;
