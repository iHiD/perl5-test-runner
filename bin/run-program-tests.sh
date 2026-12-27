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
launched=$'@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.executed_lines\n'
# The first checks compare only the world's calls, and leave out the lines.
keep_lines=false
exit_code=0

# Runs the program, answers each call with the next argument (or "ok" once
# they run out), and compares the calls, the output and the exit code.
function check {
  local name="${1}" expected_calls="${2}" expected_output="${3}" expected_exit_code="${4}"
  shift 4
  local work_dir line calls="" output actual_exit_code
  work_dir="$(mktemp -d)"
  mkfifo "${work_dir}/calls" "${work_dir}/replies"

  INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
    bin/run-program.sh "${program_dir}" > "${work_dir}/output" 2>&1 &
  local pid=$!

  exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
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
  output="$(cat "${work_dir}/output")"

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
  "${launched}"$'program_started\t4\nmove\t6\ncan_move\t7\nturn_left\t8\n' "finished" 3 \
  'ok' 'ok' 'ok\ttrue' 'ok'

check "a false reply takes the other branch" \
  "${launched}"$'program_started\t4\nmove\t6\ncan_move\t7\nturn_right\t11\n' "finished" 3 \
  'ok' 'ok' 'ok\tfalse' 'ok'

check "an error reply stops the program with exit code 1" \
  "${launched}"$'program_started\t4\nmove\t6\n' "" 1 \
  'ok' 'error\tYou walked into a wall'

check "a done reply stops the program with exit code 0" \
  "${launched}"$'program_started\t4\nmove\t6\n' "" 0 \
  'ok' 'done'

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

exit ${exit_code}
