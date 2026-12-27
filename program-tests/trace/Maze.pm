package Maze;

use strict;
use warnings;

use Exporter qw<import>;
use Interop;

our @EXPORT = qw<move turn_left turn_right can_move>;

sub move {
    Interop::exec('move');
    return;
}

sub turn_left {
    Interop::exec('turn_left');
    return;
}

sub turn_right {
    Interop::exec('turn_right');
    return;
}

sub can_move {
    return Interop::exec('can_move') eq 'true';
}

1;
