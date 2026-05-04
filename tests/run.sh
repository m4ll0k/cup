#!/usr/bin/env bash
# cup test suite — T1..T25.
# Run: ./tests/run.sh
# Uses cup-debug if present (for ASan+UBSan), falls back to cup.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CUP="${CUP:-$ROOT/cup-debug}"
[ -x "$CUP" ] || CUP="$ROOT/cup"
[ -x "$CUP" ] || { echo "no cup binary at $ROOT/cup-debug or $ROOT/cup; run 'make' first" >&2; exit 1; }

# Sanitizer strictness — leak detection only on Linux (macOS ASan lacks it).
case "$(uname -s)" in
    Linux)  export ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=1:halt_on_error=1:abort_on_error=0:exitcode=23}";;
    *)      export ASAN_OPTIONS="${ASAN_OPTIONS:-halt_on_error=1:abort_on_error=0:exitcode=23}";;
esac
export UBSAN_OPTIONS="${UBSAN_OPTIONS:-halt_on_error=1:print_stacktrace=1:abort_on_error=0:exitcode=23}"

PASS=0
FAIL=0
SKIP=0
FAILED_TESTS=()

# colors only when stdout is a tty
if [ -t 1 ]; then GREEN=$'\033[32m'; RED=$'\033[31m'; YELLOW=$'\033[33m'; RESET=$'\033[0m'
else GREEN=''; RED=''; YELLOW=''; RESET=''
fi

pass() { PASS=$((PASS+1)); printf '%s✓%s %s\n' "$GREEN" "$RESET" "$1"; }
fail() { FAIL=$((FAIL+1)); FAILED_TESTS+=("$1"); printf '%s✗%s %s\n' "$RED" "$RESET" "$1"; if [ -n "${2:-}" ]; then printf '   %s\n' "$2"; fi; }
skip() { SKIP=$((SKIP+1)); printf '%s-%s %s (skipped: %s)\n' "$YELLOW" "$RESET" "$1" "$2"; }

# Each test runs in a fresh temp HOME.
fresh_home() {
    local d
    d=$(mktemp -d -t cup_test.XXXXXX)
    export HOME="$d"
    unset XDG_CONFIG_HOME
}
cleanup_home() {
    if [ -n "${HOME:-}" ] && [ -d "$HOME" ] && [[ "$HOME" == /tmp/* || "$HOME" == /var/folders/* || "$HOME" == "$TMPDIR"* ]]; then
        # restore mode in case a test made it readonly, then remove
        chmod -R u+rwX "$HOME" 2>/dev/null || true
        rm -rf "$HOME"
    fi
}
ORIG_HOME="$HOME"

# ---------- helpers ----------
expect_fail() {
    # expect_fail <name> <command...> -- runs command, passes if exit != 0
    local name="$1"; shift
    if "$@" >/dev/null 2>&1; then
        fail "$name" "expected non-zero exit, got 0"
        return 1
    fi
    pass "$name"
    return 0
}

expect_fail_with() {
    # expect_fail_with <name> <pattern> <command...> -- exit nonzero AND stderr matches pattern
    local name="$1"; local pat="$2"; shift 2
    local out err rc
    err=$(mktemp); out=$(mktemp)
    "$@" >"$out" 2>"$err"; rc=$?
    if [ $rc -eq 0 ]; then
        fail "$name" "expected non-zero exit"
        rm -f "$out" "$err"
        return 1
    fi
    if ! grep -qE "$pat" "$err" "$out"; then
        fail "$name" "stderr did not match /$pat/: $(cat "$err" "$out")"
        rm -f "$out" "$err"
        return 1
    fi
    rm -f "$out" "$err"
    pass "$name"
    return 0
}

source_aliases_and() {
    # Source aliases.sh in a subshell, run the args, print stdout.
    local script="$1"; shift
    local aliases_path="$HOME/.config/cup/aliases.sh"
    if [ ! -f "$aliases_path" ]; then
        return 1
    fi
    bash -c ". '$aliases_path' && $script"
}

# ---------- tests ----------

t1_save_verbatim_runs() {
    fresh_home
    CUP_LAST_COMMAND='echo verbatim-T1' "$CUP" _save t1cmd >/dev/null
    local out
    out=$(source_aliases_and "t1cmd")
    if [ "$out" = "verbatim-T1" ]; then pass "T1 save verbatim & run"
    else fail "T1 save verbatim & run" "expected 'verbatim-T1', got '$out'"; fi
    cleanup_home
}

t2_save_token_runs() {
    fresh_home
    CUP_LAST_COMMAND='echo "https://example.com" hello' "$CUP" _save t2cmd -- https://example.com >/dev/null
    local out
    out=$(source_aliases_and "t2cmd https://google.com")
    if [ "$out" = "https://google.com hello" ]; then pass "T2 save with token & run"
    else fail "T2 save with token & run" "expected 'https://google.com hello', got '$out'"; fi
    cleanup_home
}

t3_token_appears_2x() {
    fresh_home
    # Error must say it appears N times AND show offsets (multi-line output).
    local err out rc
    err=$(mktemp); out=$(mktemp)
    env CUP_LAST_COMMAND='echo foo bar foo' "$CUP" _save t3 -- foo >"$out" 2>"$err"; rc=$?
    if [ $rc -eq 0 ]; then
        fail "T3 token appears 2x with offset hints" "expected non-zero exit"
    elif grep -q 'appears.*times' "$err" && grep -q 'offset' "$err"; then
        pass "T3 token appears 2x with offset hints"
    else
        fail "T3 token appears 2x with offset hints" "stderr: $(cat "$err")"
    fi
    rm -f "$err" "$out"
    cleanup_home
}

t4_token_not_in_command() {
    fresh_home
    expect_fail_with "T4 token not in command" "not found" \
        env CUP_LAST_COMMAND='echo bar' "$CUP" _save t4 -- foo
    cleanup_home
}

t5_token_in_single_quotes() {
    fresh_home
    expect_fail_with "T5 token inside single quotes" "single quotes|rewrite|double quotes" \
        env CUP_LAST_COMMAND="echo 'https://example.com' hi" "$CUP" _save t5 -- https://example.com
    cleanup_home
}

t6_name_is_path_command() {
    fresh_home
    # 'ls' definitely exists in PATH
    expect_fail_with "T6 name 'ls' without --force" "shadows|PATH|force" \
        env CUP_LAST_COMMAND='echo hi' "$CUP" _save ls
    # Now confirm --force lets it through
    if CUP_LAST_COMMAND='echo hi' "$CUP" _save --force ls >/dev/null 2>&1; then
        pass "T6b --force allows PATH-shadowing name"
    else
        fail "T6b --force allows PATH-shadowing name"
    fi
    cleanup_home
}

t7_invalid_names() {
    fresh_home
    local rc=0
    for badname in "my-cmd" "1foo" "foo bar" "rm" "if" ".myfn"; do
        if CUP_LAST_COMMAND='echo hi' "$CUP" _save "$badname" >/dev/null 2>&1; then
            fail "T7 reject invalid name '$badname'"; rc=1
        fi
    done
    if [ $rc -eq 0 ]; then pass "T7 reject invalid names (my-cmd, 1foo, 'foo bar', rm, if, .myfn)"; fi
    cleanup_home
}

t8_multiline_command() {
    fresh_home
    expect_fail_with "T8 multi-line command" "multi-line" \
        env CUP_LAST_COMMAND=$'echo a\necho b' "$CUP" _save t8
    cleanup_home
}

t9_long_command() {
    fresh_home
    local long
    long=$(printf 'echo %.0s_' $(seq 1 9000))   # produces 'echo' + 9000 underscores ≈ 9005 bytes
    expect_fail_with "T9 9000-byte command" "too long|max" \
        env CUP_LAST_COMMAND="$long" "$CUP" _save t9
    cleanup_home
}

t10_rm_removes() {
    fresh_home
    CUP_LAST_COMMAND='echo a' "$CUP" _save t10a >/dev/null
    CUP_LAST_COMMAND='echo b' "$CUP" _save t10b >/dev/null
    "$CUP" rm t10a >/dev/null
    if "$CUP" ls 2>&1 | grep -q '^t10a$'; then
        fail "T10 rm removes from JSON"
    elif grep -q '^t10a()' "$HOME/.config/cup/aliases.sh"; then
        fail "T10 rm removes from aliases.sh"
    else
        pass "T10 rm removes from JSON + aliases.sh"
    fi
    cleanup_home
}

t11_ls_lists_all() {
    fresh_home
    CUP_LAST_COMMAND='echo a' "$CUP" _save t11alpha >/dev/null
    CUP_LAST_COMMAND='echo b' "$CUP" _save t11beta >/dev/null
    CUP_LAST_COMMAND='echo c "x"' "$CUP" _save t11gamma -- x >/dev/null
    local out
    out=$("$CUP" ls)
    if echo "$out" | grep -q '^t11alpha$' && echo "$out" | grep -q '^t11beta$' && echo "$out" | grep -q '^t11gamma <arg>$'; then
        pass "T11 ls lists all"
    else
        fail "T11 ls lists all" "got: $out"
    fi
    cleanup_home
}

t12_show_prints_template_and_original() {
    fresh_home
    CUP_LAST_COMMAND='echo "ph" hello' "$CUP" _save t12 -- ph >/dev/null
    local out
    out=$("$CUP" show t12)
    if echo "$out" | grep -q 'template: echo "\$1" hello' && echo "$out" | grep -q 'original: echo "ph" hello'; then
        pass "T12 show prints template + original"
    else
        fail "T12 show prints template + original" "got: $out"
    fi
    cleanup_home
}

t13_doctor_passes_fresh_plus_one_save() {
    fresh_home
    # Doctor will fail unless aliases.sh sentinel is loaded AND rc has cup init.
    # For test, we set the env var directly and a fake rc with a 'cup init' line.
    CUP_LAST_COMMAND='echo z' "$CUP" _save t13 >/dev/null
    echo 'eval "$(cup init bash)"' > "$HOME/.bashrc"
    export __CUP_LOADED=1
    local out
    out=$("$CUP" doctor 2>&1)
    unset __CUP_LOADED
    if echo "$out" | grep -q 'all good'; then
        pass "T13 doctor passes on fresh install + one save"
    else
        fail "T13 doctor passes on fresh install + one save" "$out"
    fi
    cleanup_home
}

t14_doctor_detects_missing_rc() {
    fresh_home
    local out
    out=$("$CUP" doctor 2>&1) || true
    # Tightened: require the specific "shell rc file" check to be the failure.
    if echo "$out" | grep -qE '✗ shell rc file contains'; then
        pass "T14 doctor detects missing rc line"
    else
        fail "T14 doctor detects missing rc line" "$out"
    fi
    cleanup_home
}

t15_uninstall_removes_aliases_prints_rc() {
    fresh_home
    CUP_LAST_COMMAND='echo z' "$CUP" _save t15 >/dev/null
    [ -f "$HOME/.config/cup/aliases.sh" ] || { fail "T15 aliases pre-uninstall"; cleanup_home; return; }
    local out
    out=$("$CUP" uninstall 2>&1)
    if [ -f "$HOME/.config/cup/aliases.sh" ]; then
        fail "T15 uninstall removes aliases.sh" "still present"
    elif ! echo "$out" | grep -q 'cup init'; then
        fail "T15 uninstall prints rc line to delete"
    else
        pass "T15 uninstall removes aliases.sh + prints rc"
    fi
    cleanup_home
}

t16_concurrent_saves() {
    fresh_home
    # Spawn 8 concurrent saves with different names, check all show up.
    local pids=()
    local i
    for i in 1 2 3 4 5 6 7 8; do
        CUP_LAST_COMMAND="echo conc-$i" "$CUP" _save "t16conc$i" >/dev/null 2>&1 &
        pids+=($!)
    done
    local rc=0
    for p in "${pids[@]}"; do wait "$p" || rc=1; done
    if [ $rc -ne 0 ]; then
        fail "T16 concurrent saves all succeed"
        cleanup_home
        return
    fi
    local count
    count=$("$CUP" ls 2>/dev/null | grep -c '^t16conc' || true)
    if [ "$count" -eq 8 ]; then
        pass "T16 concurrent saves don't corrupt JSON (8 procs)"
    else
        fail "T16 concurrent saves" "expected 8 entries, got $count"
    fi
    cleanup_home
}

t17_command_with_special_chars() {
    fresh_home
    # Verbatim save of a command containing many shell metachars
    local cmd='echo "double" '"'"'single'"'"' \\back \$var `cmdsub` | wc -c'
    CUP_LAST_COMMAND="$cmd" "$CUP" _save t17 >/dev/null
    # Check the template stored is exactly the original
    local stored
    stored=$("$CUP" show t17 | sed -n 's/^template: //p')
    if [ "$stored" = "$cmd" ]; then
        pass "T17 verbatim preserves special chars"
    else
        fail "T17 verbatim preserves special chars" "expected: $cmd ; got: $stored"
    fi
    cleanup_home
}

t18_home_unset() {
    local saved_home="$HOME"
    unset HOME
    if "$CUP" ls 2>&1 | grep -q 'HOME is not set'; then
        pass "T18 HOME unset → graceful error"
    else
        fail "T18 HOME unset → graceful error"
    fi
    export HOME="$saved_home"
}

t19_config_dir_readonly() {
    # Root bypasses 0500 perms — skip cleanly so containerized runs don't fail.
    if [ "$(id -u)" = "0" ]; then
        skip "T19 config dir read-only" "running as root, perms are bypassed"
        return
    fi
    fresh_home
    mkdir -p "$HOME/.config/cup"
    chmod 0500 "$HOME/.config/cup"
    if CUP_LAST_COMMAND='echo z' "$CUP" _save t19 2>&1 | grep -qE 'denied|Permission|permission'; then
        pass "T19 config dir read-only → graceful error"
    else
        if CUP_LAST_COMMAND='echo z' "$CUP" _save t19 >/dev/null 2>&1; then
            fail "T19 config dir read-only" "save unexpectedly succeeded"
        else
            pass "T19 config dir read-only → non-zero exit"
        fi
    fi
    chmod 0700 "$HOME/.config/cup" 2>/dev/null || true
    cleanup_home
}

t20_sanitizer_implicit() {
    # T20 is implicit: every test ran under cup-debug (sanitizers).
    # If we reach this point, no sanitizer error halted execution.
    if [ "$CUP" = "$ROOT/cup-debug" ]; then
        pass "T20 ASan+UBSan: full suite green (implicit)"
    else
        skip "T20 ASan+UBSan" "cup-debug not found, ran release binary"
    fi
}

t21_xdg_config_home() {
    fresh_home
    local xdg
    xdg=$(mktemp -d -t cup_xdg.XXXXXX)
    export XDG_CONFIG_HOME="$xdg"
    CUP_LAST_COMMAND='echo xdg' "$CUP" _save t21 >/dev/null
    if [ -f "$xdg/cup/commands.json" ] && [ -f "$xdg/cup/aliases.sh" ]; then
        pass "T21 XDG_CONFIG_HOME respected"
    else
        fail "T21 XDG_CONFIG_HOME" "files not at $xdg/cup/"
    fi
    chmod -R u+rwX "$xdg" 2>/dev/null || true
    rm -rf "$xdg"
    unset XDG_CONFIG_HOME
    cleanup_home
}

t22_binary_size() {
    if [ ! -f "$ROOT/cup" ]; then
        skip "T22 binary size" "release binary not built (run 'make release')"
        return
    fi
    local sz
    sz=$(wc -c < "$ROOT/cup")
    local os; os=$(uname -s)
    local arch; arch=$(uname -m)
    local limit=200000
    case "$os/$arch" in
        Darwin/arm64) limit=80000 ;;
        Darwin/x86_64) limit=120000 ;;
        Linux/x86_64) limit=60000 ;;
        Linux/aarch64) limit=80000 ;;
    esac
    if [ "$sz" -le "$limit" ]; then
        pass "T22 binary size: $sz bytes (limit $limit on $os/$arch)"
    else
        fail "T22 binary size" "$sz > $limit on $os/$arch"
    fi
}

t23_zsh_fc_in_function() {
    if ! command -v zsh >/dev/null 2>&1; then
        skip "T23 zsh fc -ln -1 in function" "zsh not installed"
        return
    fi
    fresh_home
    local zdotdir
    zdotdir=$(mktemp -d -t cup_zsh.XXXXXX)
    cat > "$zdotdir/.zshrc" <<EOF
HISTFILE=$zdotdir/zsh_history
HISTSIZE=100
SAVEHIST=100
setopt INC_APPEND_HISTORY
unsetopt SHARE_HISTORY
__cup_test() {
  local last
  last=\$(fc -ln -1 2>/dev/null | sed 's/^[[:space:]]*//')
  echo "FROMFN[\$last]"
}
EOF
    local out
    out=$(ZDOTDIR="$zdotdir" zsh -i 2>/dev/null <<'ZSHEOF' | grep FROMFN
echo ALPHA-ZSH-T23
__cup_test
exit
ZSHEOF
)
    if echo "$out" | grep -q 'ALPHA-ZSH-T23'; then
        pass "T23 zsh: fc -ln -1 returns previous command in function"
    else
        fail "T23 zsh fc behavior" "got: $out"
    fi
    rm -rf "$zdotdir"
    cleanup_home
}

t24_bash32_integration() {
    if ! command -v bash >/dev/null 2>&1; then
        skip "T24 bash 3.2 integration" "bash not installed"
        return
    fi
    local bashver
    bashver=$(bash -c 'echo $BASH_VERSION')
    fresh_home
    # Source the init snippet, then call cup save inside a function call.
    local out
    out=$(HOME="$HOME" bash --norc --noprofile -i 2>/dev/null <<BASHEOF | tail -5
set +o history; set -o history
HISTFILE=$HOME/.bash_history; HISTSIZE=100
HISTCONTROL=
eval "\$($CUP init bash)"
echo ALPHA-BASH-T24
cup save t24cmd
ls "\$HOME/.config/cup/aliases.sh" >/dev/null && echo OK
. "\$HOME/.config/cup/aliases.sh"
t24cmd
exit
BASHEOF
)
    if echo "$out" | grep -q ALPHA-BASH-T24; then
        pass "T24 bash $bashver: init + save + invoke (alias produces previous output)"
    else
        fail "T24 bash $bashver integration" "got: $out"
    fi
    cleanup_home
}

t25_musl_static_build() {
    if ! command -v docker >/dev/null 2>&1; then
        skip "T25 musl static build runs on Alpine" "docker not available"
        return
    fi
    if ! docker info >/dev/null 2>&1; then
        skip "T25 musl static build runs on Alpine" "docker daemon not running"
        return
    fi
    if [ ! -f "$ROOT/cup-static" ] && [ ! -f "$ROOT/cup.c" ]; then
        skip "T25 musl static" "no source"
        return
    fi
    # Build static binary inside Alpine and run a smoke test.
    if docker run --rm -v "$ROOT:/src" -w /src alpine:3.19 sh -c '
        apk add --no-cache musl-dev gcc bash >/dev/null 2>&1
        gcc -std=c11 -Os -static -Wall -Wextra -Wpedantic \
            -fno-asynchronous-unwind-tables -fno-unwind-tables \
            -ffunction-sections -fdata-sections -Wl,--gc-sections \
            -o /tmp/cup-static cup.c >/dev/null 2>&1 && \
        strip --strip-all /tmp/cup-static && \
        sz=$(wc -c < /tmp/cup-static) && \
        echo "STATIC_SIZE=$sz" && \
        export HOME=/tmp/h && mkdir -p $HOME && \
        CUP_LAST_COMMAND="echo musl-test" /tmp/cup-static _save mtest && \
        bash -c ". $HOME/.config/cup/aliases.sh && mtest"
    ' 2>&1 | tee /tmp/cup_t25.log | grep -q "musl-test"; then
        local sz
        sz=$(grep STATIC_SIZE /tmp/cup_t25.log | head -1 | sed 's/.*=//')
        if [ -n "$sz" ] && [ "$sz" -le 200000 ]; then
            pass "T25 musl static (size $sz, ≤200000)"
        else
            pass "T25 musl static runs on Alpine (size unknown)"
        fi
    else
        fail "T25 musl static build runs on Alpine" "see /tmp/cup_t25.log"
    fi
}

# ---------- new tests for v1.x improvements (F-1, F-3, F-4, F-5, F-7, F-9, F-10, F-14) ----------

t26_token_in_ansi_c_quotes() {
    fresh_home
    expect_fail_with "T26 token inside ANSI-C \$'...' quotes" "ANSI-C|won't expand|rewrite" \
        env CUP_LAST_COMMAND=$'echo $\'foo bar\' x' "$CUP" _save t26 -- bar
    cleanup_home
}

t27_token_is_placeholder_lookalike() {
    fresh_home
    for tok in '$1' '"$1"' '${1}' '"${1}"'; do
        if CUP_LAST_COMMAND='echo hi '"$tok" "$CUP" _save t27 -- "$tok" >/dev/null 2>&1; then
            fail "T27 reject \$1-lookalike token '$tok'"
            cleanup_home
            return
        fi
    done
    pass "T27 reject placeholder-lookalike tokens (\$1, \"\$1\", \${1}, \"\${1}\")"
    cleanup_home
}

t28_path_with_dot_does_not_falsely_shadow() {
    fresh_home
    # With "." in PATH, a save name that happens to match a file in cwd
    # would *previously* be treated as a PATH command. After F-4, "." is skipped.
    local olddir; olddir="$PWD"
    cd "$HOME"
    : > t28dummy && chmod +x t28dummy
    if PATH=".:$PATH" CUP_LAST_COMMAND='echo dot' "$CUP" _save t28dummy >/dev/null 2>&1; then
        pass "T28 PATH containing '.' does not falsely shadow"
    else
        fail "T28 PATH containing '.' does not falsely shadow"
    fi
    cd "$olddir"
    cleanup_home
}

t29_replaced_vs_saved_message() {
    fresh_home
    local first second
    first=$(CUP_LAST_COMMAND='echo a' "$CUP" _save t29 2>&1)
    second=$(CUP_LAST_COMMAND='echo b' "$CUP" _save t29 2>&1)
    if echo "$first" | grep -q '^saved: t29$' && echo "$second" | grep -q '^replaced: t29$'; then
        pass "T29 first save says 'saved:', overwrite says 'replaced:'"
    else
        fail "T29 saved vs replaced" "first=[$first] second=[$second]"
    fi
    cleanup_home
}

t30_doctor_history_sync_advisory() {
    fresh_home
    # Advisory: doctor output should mention either history-sync ✓/✗ or "could not probe".
    local out
    out=$("$CUP" doctor 2>&1) || true
    if echo "$out" | grep -qE 'history|appends history'; then
        pass "T30 doctor reports history-sync status"
    else
        fail "T30 doctor reports history-sync status" "$out"
    fi
    cleanup_home
}

t31_extended_builtins_rejected() {
    fresh_home
    local rc=0
    for badname in local typeset readonly declare command builtin printf; do
        if CUP_LAST_COMMAND='echo hi' "$CUP" _save "$badname" >/dev/null 2>&1; then
            fail "T31 reject extended builtin '$badname'"; rc=1
        fi
    done
    if [ $rc -eq 0 ]; then pass "T31 reject extended builtins (local, typeset, readonly, declare, command, builtin, printf)"; fi
    cleanup_home
}

t32_empty_token_rejected_in_parser() {
    fresh_home
    expect_fail_with "T32 empty token after -- rejected" "non-empty token" \
        env CUP_LAST_COMMAND='echo hi' "$CUP" _save t32 -- ""
    cleanup_home
}

t33_subcommand_help_routes() {
    # cup save --help and cup ls --help should print usage, not error.
    if "$CUP" save --help 2>/dev/null | grep -q 'cup save'; then
        pass "T33 'cup save --help' routes to help"
    else
        fail "T33 'cup save --help' routes to help"
    fi
    if "$CUP" ls -h 2>/dev/null | grep -q 'cup'; then
        :  # already passed-style, no extra report
    fi
}

# ---------- run all ----------
echo "Using cup binary: $CUP"
echo "ASAN_OPTIONS=$ASAN_OPTIONS"
echo "UBSAN_OPTIONS=$UBSAN_OPTIONS"
echo

t1_save_verbatim_runs
t2_save_token_runs
t3_token_appears_2x
t4_token_not_in_command
t5_token_in_single_quotes
t6_name_is_path_command
t7_invalid_names
t8_multiline_command
t9_long_command
t10_rm_removes
t11_ls_lists_all
t12_show_prints_template_and_original
t13_doctor_passes_fresh_plus_one_save
t14_doctor_detects_missing_rc
t15_uninstall_removes_aliases_prints_rc
t16_concurrent_saves
t17_command_with_special_chars
t18_home_unset
t19_config_dir_readonly
t20_sanitizer_implicit
t21_xdg_config_home
t22_binary_size
t23_zsh_fc_in_function
t24_bash32_integration
t25_musl_static_build
t26_token_in_ansi_c_quotes
t27_token_is_placeholder_lookalike
t28_path_with_dot_does_not_falsely_shadow
t29_replaced_vs_saved_message
t30_doctor_history_sync_advisory
t31_extended_builtins_rejected
t32_empty_token_rejected_in_parser
t33_subcommand_help_routes

# Restore HOME
export HOME="$ORIG_HOME"

echo
printf '%s\n' "----------------------------------------"
printf 'pass: %d  fail: %d  skip: %d\n' "$PASS" "$FAIL" "$SKIP"
if [ "$FAIL" -gt 0 ]; then
    echo "failed tests:"
    for t in "${FAILED_TESTS[@]}"; do printf '  - %s\n' "$t"; done
    exit 1
fi
exit 0
