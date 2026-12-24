#!/usr/bin/perl

# Regression test for the main loop: with the shipped configuration the daemon has
# to run its modules every two seconds and to sleep in between. It used to poll
# continuously, which kept a CPU core busy.
#
# Run with: prove t/interval.t
#
# The TAP is printed by hand, as minimal Perl installations lack Test::More.

use strict;
use warnings;

use File::Temp qw(tempdir);
use FindBin;

my $root = "$FindBin::RealBin/..";
my ($count, $failed) = (0, 0);

sub ok ($$) {
  my ($ok, $name) = @_;
  $failed++ unless $ok;
  printf "%sok %d - %s\n", $ok ? '' : 'not ', ++$count, $name;
}

chdir tempdir(CLEANUP => 1) or die "Can't chdir to the temporary directory: $!\n";
mkdir $_ or die "Can't create directory $_: $!\n" for qw(run log PerlDaemonModules);

# The run time of a module must not delay its next run. This one ends just before
# a multiple of 0.2s (a tenth of the interval), so a loop which always sleeps that
# long misses the next run by almost 0.2s.
open my $module, '>', 'PerlDaemonModules/Slow.pm' or die "Can't write module: $!\n";
print $module <<'EOF';
package PerlDaemonModules::Slow;
use Time::HiRes qw(sleep time);
sub new { bless {} }
sub do { print 'Slow started at ', time, "\n"; sleep 0.39 }
1;
EOF
close $module;

print "1..2\n";

# Runs in the foreground, so that the output of the module can be read. The
# relative run and log paths resolve inside of the temporary directory.
my $pid = open my $output, '-|', $^X, "-I$root/lib",
  "$root/lib/PerlDaemon/PerlDaemon.pl", "config=$root/conf/perldaemon.conf",
  'daemon.modules.dir=./PerlDaemonModules', 'daemon.daemonize=no'
  or die "Can't start the daemon: $!\n";

alarm 20; # Don't wait forever for a daemon which doesn't run the module

my @runs;
while (@runs < 3 and defined(my $line = <$output>)) {
  push @runs, $1 if $line =~ /^Slow started at (.*)/;
}

kill TERM => $pid;
close $output; # Waits for the daemon, only then times includes its CPU time

my $cpu = (times)[2] + (times)[3];

# The shorter one of both intervals, as a busy machine can delay a single run.
my $interval = (sort { $a <=> $b } map { $runs[$_] - $runs[$_ - 1] } 1 .. $#runs)[0] // 0;
printf "# %.2fs CPU time, module interval %.3fs\n", $cpu, $interval;

# The startup takes less than 0.1s. A polling daemon uses up to 3.2s in the 4s this
# test takes, but gets less than that on a busy machine.
ok $cpu < 0.5, 'daemon sleeps between the module runs';
ok $interval > 1.99 && $interval < 2.1, 'module runs every two seconds';

exit $failed;
