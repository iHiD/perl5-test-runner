package WorldsStdout;

# bin/run-program.sh loads this with "perl -MWorldsStdout" before main.pl. It
# ties STDOUT, so each print, printf, say and syswrite to STDOUT reaches the
# caller as a stdout_written event with the line of main.pl that printed it,
# in place of the program's output.

use strict;
use warnings;

my $calls;

sub import {
    return unless $ENV{INTEROP_CALLS};
    open $calls, '>', $ENV{INTEROP_CALLS} or die "Can't open the calls pipe: $!";
    $calls->autoflush(1);
    tie *STDOUT, __PACKAGE__;
}

sub line {
    for ( my $level = 0 ; my @frame = caller($level) ; $level++ ) {
        return $frame[2] if $frame[1] =~ m{(?:^|/)main\.pl$};
    }
    return '';
}

sub send_text {
    my ($text) = @_;
    return if $text eq '';
    my $line = line();
    utf8::encode($text) if utf8::is_utf8($text);
    $text =~ s/([\\\t\n\r])/$1 eq "\\" ? "\\\\" : $1 eq "\t" ? "\\t" : $1 eq "\n" ? "\\n" : "\\r"/ge;
    # say sets $\, and the program may have set $, too.
    local ( $,, $\ );
    print {$calls} "\@stdout_written\t$line\t$text\n";
}

sub TIEHANDLE { return bless {}, shift }

sub PRINT {
    shift;
    no warnings 'uninitialized';
    send_text( join( $, // '', @_ ) . ( $\ // '' ) );
    return 1;
}

sub PRINTF {
    shift;
    my $format = shift;
    no warnings 'uninitialized';
    send_text( sprintf( $format, @_ ) );
    return 1;
}

sub WRITE {
    my ( undef, $buffer, $length, $offset ) = @_;
    $offset //= 0;
    my $text = substr( $buffer, $offset, $length // length($buffer) - $offset );
    send_text($text);
    return length $text;
}

sub BINMODE { return 1 }
sub FILENO  { return 1 }
sub CLOSE   { return 1 }
sub EOF     { return 1 }

1;
