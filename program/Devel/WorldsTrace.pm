package Devel::WorldsTrace;

# Sends each line of main.pl that runs, and the variables each line changes,
# to the caller. bin/run-program.sh loads it with perl -d:WorldsTrace.

use strict;
use warnings;
use IO::Handle;
use PadWalker ();
use Scalar::Util qw(looks_like_number reftype);

use constant LINE_LIMIT  => 10_000;
use constant VALUE_LIMIT => 100;
use constant ENTRY_FILE  => 'main.pl';

my %ESCAPES = ( "\\" => "\\\\", "\t" => "\\t", "\n" => "\\n", "\r" => "\\r" );

open my $calls, '>', $ENV{INTEROP_CALLS} or die "Can't open the calls pipe: $!";
$calls->autoflush(1);

sub record {
    my ( $name, @fields ) = @_;
    s/([\\\t\n\r])/$ESCAPES{$1}/g for @fields;
    print {$calls} join( "\t", "\@$name", @fields ), "\n";
}

sub text {
    my ( $value, $depth ) = @_;
    return 'undef' unless defined $value;
    my $type = reftype $value;
    if ( !$type ) {
        return $value if looks_like_number $value;
        return qq{"$value"};
    }
    return "$value" if $depth > 1;
    return '[' . join( ', ', map { text( $_, $depth + 1 ) } @$value ) . ']' if $type eq 'ARRAY';
    return '{' . join( ', ', map { "$_ => " . text( $value->{$_}, $depth + 1 ) } sort keys %$value ) . '}'
      if $type eq 'HASH';
    return text( $$value, $depth ) if $type eq 'SCALAR' || $type eq 'REF';
    return "$value";
}

# PadWalker gives a reference to each variable, so a scalar holds its value
# through a reference, and an array or a hash is the reference itself.
sub shown {
    my ( $name, $ref ) = @_;
    my $value = $name =~ /^\$/ ? text( $$ref, 0 ) : text( $ref, 0 );
    return substr( $value, 0, VALUE_LIMIT );
}

# A scope is one call of a sub in main.pl, or the program itself. It
# remembers the line it is on and its variables as they were when it last
# looked. It also keeps a reference to every variable in the sub, which keeps
# each one's last value after the sub returns.
sub new_scope {
    my ($code) = @_;
    my %own;
    if ($code) {
        my $outer = PadWalker::closed_over($code);
        %own = map { $_ => 1 } grep { !exists $outer->{$_} } keys %{ PadWalker::peek_sub($code) };
    }
    return { line => undef, values => {}, code => $code, own => \%own, pad => {}, in_scope => {} };
}

my @scopes = ( new_scope() );
my $lines  = 0;
my $stopped;

# A sub also sees the variables of the file around it, and shares them with
# the program, so a change to one of them is compared with what the program
# last saw.
sub record_changes {
    my ( $scope, $refs ) = @_;
    for my $name ( sort keys %$refs ) {
        my $values = $scope->{code} && !$scope->{own}{$name} ? $scopes[0]{values} : $scope->{values};
        my $value  = shown( $name, $refs->{$name} );
        next if exists $values->{$name} && $values->{$name} eq $value;
        $values->{$name} = $value;
        record( 'variable_changed', $scope->{line}, $name, $value ) if defined $scope->{line};
    }
}

# A sub's pad holds every variable it declares, including one declared by
# the line it was last on. A variable that had gone out of scope by that
# line, such as a loop's, is left out, and so is one that never held a value.
sub record_returned {
    my ($scope) = @_;
    my %refs;
    for my $name ( keys %{ $scope->{pad} } ) {
        my $ref = $scope->{pad}{$name};
        if ( exists $scope->{values}{$name} || !$scope->{own}{$name} ) {
            $refs{$name} = $ref if exists $scope->{in_scope}{$name};
        }
        elsif ( shown( $name, $ref ) !~ /^(?:undef|\[\]|\{\})$/ ) {
            $refs{$name} = $ref;
        }
    }
    record_changes( $scope, \%refs );
}

sub stop {
    my ($line) = @_;
    $stopped = 1;
    record( 'lines_stopped', $line );
}

package DB;

sub DB {
    return if $stopped;
    # bin/run-program.pl compiles main.pl in a string eval, which runs each
    # "use" while main.pl is still being compiled. Those aren't lines of the run.
    return unless defined $^S;
    my ( undef, $file, $line ) = caller;
    return unless $file eq Devel::WorldsTrace::ENTRY_FILE;

    my $scope    = $scopes[-1];
    my $in_scope = PadWalker::peek_my(1);
    Devel::WorldsTrace::record_changes( $scope, $in_scope );
    $scope->{in_scope} = $in_scope;
    $scope->{pad}      = PadWalker::peek_sub( $scope->{code} ) if $scope->{code};
    return Devel::WorldsTrace::stop($line) if ++$lines > Devel::WorldsTrace::LINE_LIMIT;

    Devel::WorldsTrace::record( 'line_started', $line );
    $scope->{line} = $line;
}

# Every call of a sub passes through here. A sub defined in main.pl gets a
# scope of its own, and the changes its last line made are sent when it returns.
sub sub {
    no strict 'refs';
    my $location = ref $DB::sub ? '' : ( $DB::sub{$DB::sub} // '' );
    return &$DB::sub if $stopped || $location !~ /^\Q@{[Devel::WorldsTrace::ENTRY_FILE]}\E:/;

    push @scopes, Devel::WorldsTrace::new_scope( \&{$DB::sub} );
    my @result;
    if (wantarray) {
        @result = &$DB::sub;
    }
    elsif ( defined wantarray ) {
        $result[0] = &$DB::sub;
    }
    else {
        &$DB::sub;
    }
    my $scope = pop @scopes;
    Devel::WorldsTrace::record_returned($scope) unless $stopped || !defined $scope->{line};
    return wantarray ? @result : $result[0];
}

# The program's last line has no line after it, so its changes are sent
# when the program ends without an error.
END {
    Devel::WorldsTrace::record_changes( $scopes[0], $scopes[0]{in_scope} )
      if !$stopped && $? == 0 && defined $scopes[0]{line};
}

1;
