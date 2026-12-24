#!/usr/bin/perl

# Regression test for the heartbeat: the daemon has to create daemon.alivefile,
# to touch it again every interval and to keep running when it can't touch it.
#
# Run with: prove t/alivefile.t
#
# The TAP is printed by hand, as minimal Perl installations lack Test::More.

use strict;
use warnings;

use File::Temp qw(tempdir);
use FindBin;
use Time::HiRes qw(sleep stat time);

my $root = "$FindBin::RealBin/..";
my $alivefile = 'run/perldaemon.alive'; # As set in conf/perldaemon.conf
my $brokenlog = 'log/broken.log';
my ($count, $failed) = (0, 0);
my %daemons;

# Shared by all checks, so that a broken heartbeat fails the test within seconds.
my $deadline = time + 10;

sub ok ($$) {
  my ($ok, $name) = @_;
  $failed++ unless $ok;
  printf "%sok %d - %s\n", $ok ? '' : 'not ', ++$count, $name;
}

# Poll for the condition, because a fixed sleep would be either slow or flaky.
sub waitfor (&) {
  my $condition = shift;

  until ($condition->()) {
    return 0 if time > $deadline;
    sleep 0.05;
  }

  return 1;
}

sub mtime ($) {
  return (stat shift)[9] // 0;
}

sub logged ($) {
  my $regex = shift;
  open my $fh, '<', $brokenlog or return 0;
  local $/;
  return <$fh> =~ $regex;
}

# Run the shipped configuration in the foreground. Its relative run and log paths
# resolve inside of the temporary directory. The pipe keeps the log output out of
# the TAP and stops the daemon (SIGPIPE) should this test get killed.
sub start (@) {
  my $pid = open my $output, '-|', $^X, "-I$root/lib",
    "$root/lib/PerlDaemon/PerlDaemon.pl", "config=$root/conf/perldaemon.conf",
    "daemon.modules.dir=$root/lib/PerlDaemonModules",
    'daemon.daemonize=no', 'daemon.interval=1', @_
    or die "Can't start the daemon: $!\n";
  $daemons{$pid} = $output;
}

sub stopall () {
  kill TERM => keys %daemons;
  close $_ for values %daemons; # Waits for the daemon to exit
}

chdir tempdir(CLEANUP => 1) or die "Can't chdir to the temporary directory: $!\n";
mkdir $_ or die "Can't create directory $_: $!\n" for qw(run log);
print "1..3\n";

# Both daemons run side by side to keep the test short, so the one with the
# broken heartbeat gets a log and a pidfile of its own.
start;
start 'daemon.alivefile=missing/alive', "daemon.logfile=$brokenlog",
  'daemon.pidfile=run/broken.pid';

ok waitfor { -f $alivefile }, 'alive file is created';
my $first = mtime $alivefile;
ok waitfor { mtime($alivefile) >= $first + 1 }, 'alive file is touched again an interval later';
ok waitfor { logged qr{WARNING: .*missing/alive.*ExampleModule Test}s },
  'failing touch is logged and the modules keep running';

stopall;
exit $failed;
