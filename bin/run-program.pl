# Runs a student's main.pl, and sends its error to the caller as data if it fails.
# The caller's calls pipe is in INTEROP_CALLS. Perl still prints the error to the
# error output, and the program exits with code 255.

# The student's code is compiled here, before any pragma or variable of this
# file, so that it starts with none of them, as it does when Perl runs it.
# Success is read from $@, so the eval needs no statement after main.pl's
# last line, which the line trace would report.
sub run_program_eval { eval "package main;\n#line 1 \"main.pl\"\n$_[0]\n"; !( ref $@ || length $@ ) }

package RunProgram;

use strict;
use warnings;

my $MAIN = 'main.pl';

# The phase, the message and the places in main.pl that were running at the
# last die. A die that the student's code catches is replaced by the next one.
my %last_die;

sub escape {
    my ($field) = @_;
    $field = '' unless defined $field;
    $field =~ s/\\/\\\\/g;
    $field =~ s/\t/\\t/g;
    $field =~ s/\n/\\n/g;
    $field =~ s/\r/\\r/g;
    return $field;
}

sub send_event {
    my ( $name, @fields ) = @_;
    return unless $ENV{INTEROP_CALLS};
    open my $calls, '>', $ENV{INTEROP_CALLS} or return;
    print {$calls} join( "\t", "\@$name", map { escape($_) } @fields ), "\n";
    close $calls;
}

# Each place is a line in main.pl and the sub it is in. caller gives the line
# a sub was called from, and the sub that was called, so the sub that holds a
# place comes from the frame above it.
sub stack {
    my @frames;
    for ( my $level = 1 ; my @frame = caller($level) ; $level++ ) {
        push @frames, [ @frame[ 1, 2, 3 ] ];
    }
    my @stack;
    for my $index ( 0 .. $#frames ) {
        next unless $frames[$index][0] eq $MAIN;
        my $sub = $index < $#frames ? $frames[ $index + 1 ][2] : '';
        $sub = '' if $sub eq '(eval)';
        $sub =~ s/^main:://;
        push @stack, { line => $frames[$index][1], sub => $sub };
    }
    return \@stack;
}

sub report {
    my ($error) = @_;
    print STDERR $error;

    my $kind = $last_die{compiling} ? 'syntax' : 'runtime';
    my $type = ref $error && ref $error ne 'SCALAR' ? ref $error : '';
    my ( $message, $line ) = ( "$error", undef );
    if ( $message =~ s/ at \Q$MAIN\E line (\d+)\b(?:, (near "(?:[^"]|\n)*?"(?=\n)))?(?:.|\n)*\z// ) {
        $line = $1;
        $message .= " $2" if defined $2;
    }
    $message =~ s/\n\z//;

    my $stack = $kind eq 'runtime' ? $last_die{stack} : [];
    $line = $stack->[0]{line} if $kind eq 'runtime' && @$stack;
    send_event( 'error_raised', $kind, $line, $type, $message, 'file', $MAIN, 'raw', "$error" =~ s/\n\z//r );
    send_event( 'error_frame_added', $_->{line}, $MAIN, $_->{sub} ) for @$stack;
}

sub run {
    open my $file, '<', $MAIN or die "Can't open $MAIN: $!\n";
    my $source = do { local $/; <$file> };
    close $file;

    $0 = $MAIN;
    local $SIG{__DIE__} = sub {
        %last_die = ( compiling => !defined $^S, stack => stack() );
    };
    return if ::run_program_eval($source);

    my $error = $@;
    local $SIG{__DIE__};
    report($error);
    exit 255;
}

run();
