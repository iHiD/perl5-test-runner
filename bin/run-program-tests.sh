#!/usr/bin/env bash

# Synopsis:
# Test bin/run-program.sh by running the program in program-tests/maze with a
# stand-in for the caller on the other end of the two named pipes.

# Output:
# One line per test, and the differences for each test that fails.

# Example:
# ./bin/run-program-tests.sh

set -uo pipefail

program_dir="$(realpath program-tests/maze)"
# bin/run-program.sh sends this line before the program starts.
launched=$'@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n'
# The first checks compare only the world's calls, and leave out the lines.
keep_lines=false
exit_code=0

# Runs the program, answers each call with the next argument (or "ok" once
# they run out), and compares the calls, the output and the exit code.
# If main is set, it replaces the program's main.pl.
function check {
  local name="${1}" expected_calls="${2}" expected_output="${3}" expected_exit_code="${4}"
  shift 4
  local work_dir line calls="" output actual_exit_code
  work_dir="$(mktemp -d)"
  mkfifo "${work_dir}/calls" "${work_dir}/replies"
  cp -R "${program_dir}" "${work_dir}/program"
  if [[ -n "${main:-}" ]]; then
    printf '%s' "${main}" > "${work_dir}/program/main.pl"
  fi

  INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
    bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
  local pid=$!

  exec 4<> "${work_dir}/replies" 3< "${work_dir}/calls"
  while IFS= read -r line <&3; do
    if [[ "${keep_lines}" == true || ! "${line}" =~ ^@(line_started|variable_changed|lines_stopped)$'\t' ]]; then
      calls+="${line}"$'\n'
    fi
    [[ "${line}" == @* ]] && continue
    printf '%b\n' "${1:-ok}" >&4
    shift || true
  done
  exec 3<&- 4>&-

  wait "${pid}"
  actual_exit_code=$?
  output="$(sed "s|${work_dir}/program/||g" "${work_dir}/output")"

  if [[ "${calls}" == "${expected_calls}" && "${output}" == "${expected_output}" && "${actual_exit_code}" == "${expected_exit_code}" ]]; then
    echo "${name}: passed"
  else
    echo "${name}: failed"
    echo "calls: expected $(printf '%q' "${expected_calls}"), got $(printf '%q' "${calls}")"
    echo "output: expected $(printf '%q' "${expected_output}"), got $(printf '%q' "${output}")"
    echo "exit code: expected ${expected_exit_code}, got ${actual_exit_code}"
    exit_code=1
  fi
}

check "calls carry their lines and replies reach the program" \
  "${launched}"$'program_started\t4\nmove\t6\ncan_move\t7\nturn_left\t8\n@stdout_written\t14\tfinished\\n\n' "" 3 \
  'ok' 'ok' 'ok\ttrue' 'ok'

check "a false reply takes the other branch" \
  "${launched}"$'program_started\t4\nmove\t6\ncan_move\t7\nturn_right\t11\n@stdout_written\t14\tfinished\\n\n' "" 3 \
  'ok' 'ok' 'ok\tfalse' 'ok'

check "an error reply stops the program with exit code 1" \
  "${launched}"$'program_started\t4\nmove\t6\n' "" 1 \
  'ok' 'error\tYou walked into a wall'

check "a done reply stops the program with exit code 0" \
  "${launched}"$'program_started\t4\nmove\t6\n' "" 0 \
  'ok' 'done'

main=$'use strict;\nuse warnings;\nuse Maze;\n\nmove();\nif ( can_move() {\n    move();\n}\n' check "a syntax error is sent as data" \
  "${launched}"$'program_started\t3\n@error_raised\tsyntax\t6\t\tsyntax error near ") {"\tfile\tmain.pl\traw\tsyntax error at main.pl line 6, near ") {"\\nExecution of main.pl aborted due to compilation errors.\n' \
  $'syntax error at main.pl line 6, near ") {"\nExecution of main.pl aborted due to compilation errors.' 255

main=$'use strict;\nuse warnings;\nuse Maze;\n\nsub steps_left {\n    my ($walls) = @_;\n    return 10 / $walls;\n}\n\nsub walk {\n    move();\n    return steps_left(0);\n}\n\nwalk();\n' check "a die is sent with the places in main.pl that led to it" \
  "${launched}"$'program_started\t3\nmove\t11\n@error_raised\truntime\t7\t\tIllegal division by zero\tfile\tmain.pl\traw\tIllegal division by zero at main.pl line 7, <$replies> line 2.\n@error_frame_added\t7\tmain.pl\tsteps_left\n@error_frame_added\t12\tmain.pl\twalk\n@error_frame_added\t15\tmain.pl\t\n' \
  'Illegal division by zero at main.pl line 7, <$replies> line 2.' 255

main=$'use Maze;\n\npackage Wall::Error { use overload q("") => sub { "hit a wall" } }\n\neval { die "caught\\n" };\n$count = 2;\ndie bless({}, "Wall::Error");\n' check "a die that is caught is left out, and an object's class is its type" \
  "${launched}"$'program_started\t1\n@error_raised\truntime\t7\tWall::Error\thit a wall\tfile\tmain.pl\traw\thit a wall\n@error_frame_added\t7\tmain.pl\t\n' \
  'hit a wall' 255

main=$'use Maze;\n\ndie "a\\tb\\nc\\\\d\\n";\n' check "a field with a tab or a new line is escaped" \
  "${launched}"$'program_started\t1\n@error_raised\truntime\t3\t\ta\\tb\\nc\\\\d\tfile\tmain.pl\traw\ta\\tb\\nc\\\\d\n@error_frame_added\t3\tmain.pl\t\n' \
  $'a\tb\nc\\d' 255

keep_lines=true
program_dir="$(realpath program-tests/trace)"

check "each line is sent before it runs, with the variables it changed" \
  "${launched}"$'program_started\t3\n@line_started\t18\n@line_started\t14\n@variable_changed\t14\t$n\t2\n@line_started\t15\n@variable_changed\t18\t$total\t3\n@line_started\t19\n@line_started\t6\n@variable_changed\t6\t$steps\t3\n@line_started\t7\n@variable_changed\t7\t$step\t1\n@line_started\t8\nmove\t8\n@variable_changed\t8\t$step\t2\n@line_started\t8\nmove\t8\n@variable_changed\t8\t$step\t3\n@line_started\t8\nmove\t8\n@line_started\t10\n@variable_changed\t10\t$walked\t6\n@line_started\t20\nturn_left\t20\n@line_started\t21\n@variable_changed\t21\t$total\t"a\\tb"\n' "" 0

# A program that runs more than 10,000 lines carries on untraced after them.
work_dir="$(mktemp -d)"
mkfifo "${work_dir}/calls" "${work_dir}/replies"
INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
  bin/run-program.sh "$(realpath program-tests/trace-limit)" > /dev/null 2>&1 &
exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
started=0 last="" before_last=""
while IFS= read -r line <&3; do
  [[ "${line}" == @line_started* ]] && started=$((started + 1))
  before_last="${last}" last="${line}"
  [[ "${line}" == @* ]] || printf 'ok\n' >&4
done
exec 3<&- 4>&-
wait
if [[ "${started}" == 10000 && "${before_last}" == $'@lines_stopped\t7' && "${last}" == $'turn_left\t9' ]]; then
  echo "lines stop being sent after 10,000: passed"
else
  echo "lines stop being sent after 10,000: failed (${started} lines, then $(printf '%q %q' "${before_last}" "${last}"))"
  exit_code=1
fi

keep_lines=false
program_dir="$(realpath program-tests/output)"

check "each print is sent with the line that printed it" \
  "${launched}"$'program_started\t4\n@stdout_written\t11\tstart\\n\n@stdout_written\t7\twalking\\n\nmove\t8\n@stdout_written\t13\ta\\tb\\n\nturn_left\t13\n@stdout_written\t13\tc\\\\1\\n\n' \
  "from a subprocess" 0

exit ${exit_code}
