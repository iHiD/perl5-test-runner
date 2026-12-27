package Interop;

use strict;
use warnings;

open my $calls,   '>', $ENV{INTEROP_CALLS}   or die "Can't open the calls pipe: $!";
open my $replies, '<', $ENV{INTEROP_REPLIES} or die "Can't open the replies pipe: $!";
$calls->autoflush(1);

# Perl folds the first statement of a block into the statement that opens the
# block, and then reports a call on line 2 of "if (...) {\n move();\n }" as
# line 1. This switches that off for the code compiled after this file loads.
$^P |= 0x04;

sub caller_line {
    for ( my $level = 1 ; my @frame = caller($level) ; $level++ ) {
        return $frame[2] if $frame[1] =~ m{(?:^|/)main\.pl$};
    }
    return 0;
}

sub text {
    my ($value) = @_;
    no warnings qw<experimental::builtin>;
    return $value ? 'true' : 'false' if builtin::is_bool($value);
    return "$value";
}

sub exec {
    my ( $name, @args ) = @_;
    print {$calls} join( "\t", $name, caller_line(), map { text($_) } @args ), "\n";

    my $reply = <$replies> // '';
    chomp $reply;
    my ( $status, $value ) = split /\t/, $reply, 2;
    $status //= '';
    exit 0 if $status eq 'done';
    exit 1 if $status ne 'ok';
    return $value // '';
}

Interop::exec('program_started');

1;
