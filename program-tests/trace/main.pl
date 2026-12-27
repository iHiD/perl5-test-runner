use strict;
use warnings;
use Maze;

sub walk {
    my ($steps) = @_;
    for my $step ( 1 .. $steps ) {
        move();
    }
    my $walked = $steps * 2;
}

sub next_count {
    my ($n) = @_;
    return $n + 1;
}

my $total = next_count(2);
walk($total);
turn_left();
$total = "a\tb";
