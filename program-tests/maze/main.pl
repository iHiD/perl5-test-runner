use strict;
use warnings;

use Maze;

move();
if ( can_move() ) {
    turn_left();
}
else {
    turn_right();
}

print "finished\n";
exit 3;
