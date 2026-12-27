use strict;
use warnings;

use Maze;

sub walk {
    print "walking\n";
    move();
}

print "start\n";
walk();
print "a\t", "b\n"; turn_left(); printf "%s\\%d\n", 'c', 1;
system 'echo', 'from a subprocess';
