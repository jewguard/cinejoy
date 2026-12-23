together_names=()
together_pids=()
together_logs="$(mktemp -d)"

start() {
  local name="$1"
  shift
  (
    set -euo pipefail
    begun="${SECONDS}"
    trap 'echo "${name} took $((SECONDS - begun)) s"' EXIT
    "$@"
  ) > "${together_logs}/${name}" 2>&1 &
  together_names+=("${name}")
  together_pids+=("$!")
}

finish() {
  local i failed=""
  for i in "${!together_pids[@]}"; do
    if ! wait "${together_pids[$i]}"; then
      failed="${failed} ${together_names[$i]}"
    fi
    echo "== ${together_names[$i]}"
    cat "${together_logs}/${together_names[$i]}"
  done
  together_names=()
  together_pids=()
  if [ -n "${failed}" ]; then
    echo "failed:${failed}" >&2
    return 1
  fi
}
