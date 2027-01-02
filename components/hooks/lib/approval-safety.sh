#!/bin/bash
# Shared PreToolUse Bash safety checks.
# The approval_safety_is_force_* predicates are shared between auto-approve-readonly.sh's
# tool:git_write fast path and approval_safety_destructive_reason below. Because the fast path
# runs before the destructive guard, keeping one source of truth prevents regex drift that
# would let session grants bypass destructive blocking (issue #156).

approval_safety_is_force_push() {
    local command="$1"

    printf '%s' "$command" | grep -qE '\bgit\b[^#]*\bpush\b[^#]*([[:space:]]--force([=-][^[:space:]]*)?([[:space:]]|$)|[[:space:]]-[^-[:space:]]*f[^[:space:]]*([[:space:]]|$)|[[:space:]]\+[^[:space:]]+)'
}

approval_safety_is_force_checkout() {
    local command="$1"

    printf '%s' "$command" | grep -qE '\bgit\b[^#]*\b(checkout|switch)\b[^#]*([[:space:]]--force([=[:space:]]|$)|[[:space:]]-[^-[:space:]]*f[^[:space:]]*([[:space:]]|$))'
}

# Extract per-segment `git branch` substrings rather than scanning the full command so
# unrelated flags in compound read-only commands (e.g. `test -d ... && git branch --show-current`)
# are not misclassified as forced branch deletion (issue #156).
approval_safety_is_force_branch_delete() {
    local command="$1" branch_segment

    while IFS= read -r branch_segment; do
        printf '%s' "$branch_segment" | grep -qE '[[:space:]]-[^-[:space:]]*D[^[:space:]]*([[:space:]]|$)' && return 0
        printf '%s' "$branch_segment" | grep -qE '[[:space:]]-[^-[:space:]]*(d[^[:space:]]*f|f[^[:space:]]*d)[^[:space:]]*([[:space:]]|$)' && return 0

        if printf '%s' "$branch_segment" | grep -qE '([[:space:]]--delete([=[:space:]]|$)|[[:space:]]-d([[:space:]]|$))' \
            && printf '%s' "$branch_segment" | grep -qE '([[:space:]]--force([=[:space:]]|$)|[[:space:]]-f([[:space:]]|$))'; then
            return 0
        fi
    done < <(printf '%s' "$command" | grep -oE '\bgit\b[^;&|#]*\bbranch\b[^;&|#]*' || true)

    return 1
}

approval_safety_destructive_reason() {
    local command="$1"

    if printf '%s' "$command" | grep -qE 'rm\s[^#]*((-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r)\s+/+($|\s)|(-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r)\s+~/?(\s|$)|(-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r)\s+/(etc|usr|var|bin|sbin|lib|lib64|boot|home|root|dev|proc|sys)(/|\s|$))'; then
        printf '%s\n' "rm -rf targeting system directory detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bdd\b[^#]*\bof=/dev/'; then
        printf '%s\n' "dd writing to block device detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bshred\b[^#]*/dev/'; then
        printf '%s\n' "shred targeting block device detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '(^|\s)wipefs(\s|$)'; then
        printf '%s\n' "wipefs (filesystem signature wipe) detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\btruncate\b[^#]*-s\s*0[^#]*/dev/'; then
        printf '%s\n' "truncate -s 0 targeting block device detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '(^|\s)mkfs(\.|(\s))'; then
        printf '%s\n' "mkfs (filesystem creation/overwrite) detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qF ':(){ :|:& };:'; then
        printf '%s\n' "fork bomb detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\b(chmod|chown)\b[^#]*-[a-zA-Z]*R[a-zA-Z]*\s+/+($|\s)'; then
        printf '%s\n' "chmod/chown -R on filesystem root detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\b(chmod|chown)\b[^#]*-[a-zA-Z]*R[a-zA-Z]*\s+/(etc|usr|var|bin|sbin|lib|lib64|boot|home|root|dev|proc|sys)(/|\s|$)'; then
        printf '%s\n' "chmod/chown -R on system directory detected"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*(filter-branch|filter-repo)\b'; then
        printf '%s\n' "git history rewrite (filter-branch/filter-repo) detected"
        return 0
    fi
    if approval_safety_is_force_push "$command"; then
        printf '%s\n' "git force push may overwrite remote history"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*\breset\b[^#]*--hard\b'; then
        printf '%s\n' "git reset --hard discards all uncommitted changes"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*\bcheckout\b[^#]*(^|\s)\.((\s)|$)'; then
        printf '%s\n' "git checkout . discards uncommitted changes"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*\bcheckout\b[^#]*--\s+\.'; then
        printf '%s\n' "git checkout -- . discards uncommitted changes"
        return 0
    fi
    if approval_safety_is_force_checkout "$command"; then
        printf '%s\n' "git checkout/switch --force may discard uncommitted changes"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*\brestore\b[^#]*(^|\s)\.((\s)|$)'; then
        printf '%s\n' "git restore . discards uncommitted changes"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*\bclean\b[^#]*-[a-zA-Z]*f[a-zA-Z]*d[a-zA-Z]*\b'; then
        printf '%s\n' "git clean -fd permanently removes untracked files"
        return 0
    fi
    if approval_safety_is_force_branch_delete "$command"; then
        printf '%s\n' "git branch force delete permanently deletes a branch"
        return 0
    fi
    if printf '%s' "$command" | grep -qE '\bgit\b[^#]*\bstash\b[^#]*\b(drop|clear)\b'; then
        printf '%s\n' "git stash drop/clear permanently destroys stashed changes"
        return 0
    fi

    return 1
}

approval_safety_emit_block() {
    local reason="$1"
    printf 'Blocked potentially destructive Bash command before auto-approval: %s' "$reason" \
        | jq -Rs '{"decision": "block", "reason": .}'
}

# --- Temporary files of container workers (issue #675) ---
# container-worker.sh sets the marker. Host sessions are not checked: their harness has temp
# directories of its own below /tmp.
approval_safety_workflow() {
    local mode=host
    if approval_safety_is_container_worker; then mode=worker; fi
    _approval_safety_scan "$mode" <<< "$1" || printf 'Cannot classify command. Run a single literal command.'
}

approval_safety_is_container_worker() {
    [ "${CLAUDE_CODE_KIT_CONTAINER_WORKER:-}" = "1" ]
}

approval_safety_is_forbidden_tmp_path() {
    local path="$1"
    case "$path" in /*) ;; *) return 1 ;; esac
    path=$(realpath -ms -- "$path") || return 1
    case "$path/" in
        "${CLAUDE_CODE_KIT_TMP_ROOT:-/tmp/claude-code-kit}"/*) return 1 ;;
        /tmp/*) return 0 ;;
    esac
    return 1
}

# Print the first forbidden path that $1 writes to; return 1 if there is none.
approval_safety_forbidden_tmp_target() {
    local command="$1" target
    case "$command" in */tmp*) ;; *) return 1 ;; esac
    while IFS= read -r target; do
        if approval_safety_is_forbidden_tmp_path "$target"; then
            printf '%s\n' "$target"
            return 0
        fi
    done < <(printf '%s\n' "$command" | _approval_safety_scan write)
    return 1
}

# --- Environment dumps (issue #692) ---
# Succeed if $1 prints every environment variable: the values, secrets included, would stay in the
# conversation log. A filter behind the dump does not make it safe (`env | grep -i claude` still shows
# a webhook URL), so what follows the dump is not considered.
approval_safety_dumps_environment() {
    local command="$1"
    case "$command" in *env*|*export*|*declare*|*typeset*|*set*) ;; *) return 1 ;; esac
    [ -n "$(printf '%s\n' "$command" | _approval_safety_scan env)" ]
}

# --- Commits on main (issue #727) ---
# Print where the git commits of command $1 go when it starts in directory $2: none (no commit),
# main (at least one goes to main), named (all go to other named branches) or unknown (detached HEAD,
# or the directory or branch cannot be determined).
#
# The hook runs before the command, so cd, git -C and switch/checkout inside the command are followed
# in order. What only exists at run time (variables, aliases, scripts) is not followed: such a commit
# is `unknown`, which callers must neither block nor approve on their own.
#
# A subshell restores only the directory. A switch changes the worktree on disk, so it stays in effect
# for every later command in that worktree, from any directory. worktrees[i] is on branches[i]; the
# last entry of a worktree counts.
approval_safety_commit_target() {
    local command="$1" dir="$2" result=none depth=0
    local event target name kind commit_branch
    local -a saved_dir worktrees=() branches=() # read by _approval_safety_branch_at
    case "$command" in *git*commit*) ;; *) printf 'none\n'; return 0 ;; esac
    while IFS=$'\037' read -r event target name kind; do
        case "$event" in
            enter) depth=$((depth + 1)); saved_dir[depth]=$dir ;;
            leave) dir=${saved_dir[depth]}; depth=$((depth - 1)) ;;
            cd) dir=$(_approval_safety_join_dir "$dir" "$target") ;;
            switch)
                target=$(_approval_safety_join_dir "$dir" "$target")
                name=$(_approval_safety_switched_branch "$target" "$name" "$kind") || continue
                worktrees+=("$(_approval_safety_worktree_id "$target")"); branches+=("$name")
                ;;
            commit)
                target=$(_approval_safety_join_dir "$dir" "$target")
                commit_branch=$(_approval_safety_branch_at "$target" 0) || commit_branch="-"
                case "$commit_branch" in
                    main) printf 'main\n'; return 0 ;;
                    -|*[\$\`]*) result=unknown ;;
                    *) [ "$result" != none ] || result=named ;;
                esac
                ;;
        esac
    done < <(printf '%s\n' "$command" | _approval_safety_scan git)
    printf '%s\n' "$result"
}

# An unresolvable path keeps its literal $ or backquote, which _approval_safety_branch_at rejects.
_approval_safety_join_dir() {
    local dir="$1" target="$2"
    # shellcheck disable=SC2088 # ~ is the literal text of the command and is expanded here by hand
    case "$target" in
        '') printf '%s' "$dir" ;;
        '~'|'~/'*) printf '%s' "${HOME}${target#\~}" ;;
        /*|\$*) printf '%s' "$target" ;;
        *) printf '%s' "${dir:-\$PWD}/${target}" ;;
    esac
}

# Print the same identifier for every directory of a worktree: its own git directory. A path that git
# cannot resolve stands for itself.
_approval_safety_worktree_id() {
    case "$1" in ''|*[\$\`]*) printf '%s' "$1"; return 0 ;; esac
    git -C "$1" rev-parse --absolute-git-dir 2>/dev/null || printf '%s' "$1"
}

# Print the branch (`-` = detached) that the worktree of directory $1 was on $2 switches ago: first the
# switches of the command itself, then those that git remembers. Fail if it is not known.
_approval_safety_branch_at() {
    local dir="$1" back="$2" worktree i ref
    worktree=$(_approval_safety_worktree_id "$dir")
    for ((i = ${#worktrees[@]} - 1; i >= 0; i--)); do
        [ "${worktrees[i]}" = "$worktree" ] || continue
        if [ "$back" -eq 0 ]; then printf '%s' "${branches[i]}"; return 0; fi
        back=$((back - 1))
    done
    # `git -C ""` would silently use the directory of the hook process.
    case "$dir" in ''|*[\$\`]*) return 1 ;; esac
    # The full ref: a short name becomes heads/main when a tag named main exists.
    if [ "$back" -eq 0 ]; then
        ref=$(git -C "$dir" symbolic-ref --quiet HEAD 2>/dev/null) || return 1
    else
        ref=$(git -C "$dir" rev-parse --symbolic-full-name "@{-$back}" 2>/dev/null) || return 1
    fi
    case "$ref" in refs/heads/?*) printf '%s' "${ref#refs/heads/}" ;; *) printf '%s' '-' ;; esac
}

# Print the branch (`-` = detached or unknown) that `git switch` or `git checkout` with the operand $2
# leads to in directory $1; fail if the worktree stays on its branch. $3 is the kind of operand: switch,
# checkout, create (the name of a new branch), track (a remote branch to create a local one from) or
# empty (the result itself).
#
# Only what git would certainly switch to counts. For everything else (HEAD, a path, a name that does
# not exist or is already taken) git keeps the branch, so guessing a new branch would hide a commit on
# main. A branch that an earlier part of the command creates with `git branch` or `git fetch` is not
# seen either; that errs towards blocking, and `git switch -c` is the way around it.
_approval_safety_switched_branch() {
    local dir="$1" word="$2" kind="$3" remote oid found=0
    case "$word" in
        ''|HEAD|@) return 1 ;;
        *[\$\`]*) printf '%s' '-'; return 0 ;;
    esac
    [ -n "$kind" ] || { printf '%s' "$word"; return 0; }
    [ "$word" != - ] || word='@{-1}'
    if [[ $word =~ ^@\{-([0-9]+)\}$ ]]; then
        word=$(_approval_safety_branch_at "$dir" "${BASH_REMATCH[1]}") || return 1
        [ "$kind:$word" != switch:- ] || return 1 # only checkout returns to a detached HEAD
        printf '%s' "$word"
        return 0
    fi
    if [ "$kind" = track ]; then
        word=${word#refs/}; word=${word#remotes/}
        case "$word" in */?*) word=${word#*/} ;; *) return 1 ;; esac
    fi
    case "$dir" in
        ''|*[\$\`]*) # nothing can be looked up
            case "$kind:$word" in create:*|track:*|*:main) printf '%s' "$word" ;; *) printf '%s' '-' ;; esac
            return 0
            ;;
    esac
    if git -C "$dir" show-ref --verify --quiet "refs/heads/$word" 2>/dev/null; then
        case "$kind" in create|track) return 1 ;; esac
        printf '%s' "$word"
        return 0
    fi
    case "$kind:$word" in create:*|track:*|*:main) printf '%s' "$word"; return 0 ;; esac
    if [ "$kind" = checkout ]; then
        case "$word" in *...*) printf '%s' '-'; return 0 ;; esac # the merge base
        if oid=$(git -C "$dir" rev-parse --verify --quiet "$word" 2>/dev/null) \
            && git -C "$dir" rev-parse --verify --quiet "${oid}^{commit}" >/dev/null 2>&1; then
            printf '%s' '-'
            return 0
        fi
        [ ! -e "$dir/$word" ] || return 1
    fi
    # A name that exactly one remote has becomes a local branch.
    while IFS= read -r remote; do
        git -C "$dir" show-ref --verify --quiet "refs/remotes/$remote/$word" 2>/dev/null && found=$((found + 1))
    done < <(git -C "$dir" remote 2>/dev/null)
    [ "$found" -eq 1 ] && printf '%s' "$word"
}

approval_safety_emit_main_commit_block() {
    printf '%s' 'Blocked git commit on main: changes reach main only through a pull request. Switch to a work branch first (git switch -c <branch>), then commit.' \
        | jq -Rs '{"decision": "block", "reason": .}'
}

# Scan the shell command on stdin. With $1 = write, print its write targets (redirections and operands
# of common file-creating commands), one per line; with $1 = env, print the name of each command that
# dumps the environment; with $1 = git, print the events that approval_safety_commit_target follows
# (fields separated by \037). Quoted text, comments and heredoc bodies are data, so a command that
# merely mentions a path is not reported. This catches ordinary mistakes and is not a sandbox: paths
# built at run time, `bash -c` strings and writes inside other programs are not seen.
#
# Each $(...), (...) and `...` is a frame of its own (index sp): argv, the current word, the pending
# redirection and whether the frame is inside "...".
_approval_safety_scan() {
    awk -v mode="$1" '
    function report(path) { gsub(/\n/, " ", path); print path }
    function push(close_char) {
        sp++; closer[sp] = close_char
        argc[sp] = 0; word[sp] = ""; in_word[sp] = 0; pending[sp] = ""; dquote[sp] = 0
        if (mode == "git" && sp > 1) print "enter"
    }
    function add(text) { word[sp] = word[sp] text; in_word[sp] = 1 }
    function end_word() {
        if (!in_word[sp]) return
        if (pending[sp] == "write") { if (mode == "write") report(word[sp]) }
        else if (pending[sp] == "read") { if (mode == "env" && is_environ_file(word[sp])) report(word[sp]) }
        else if (pending[sp] == "heredoc") { delimiter[++heredocs] = word[sp]; strip_tabs[heredocs] = dash }
        else if (pending[sp] == "") argv[sp, argc[sp]++] = word[sp]
        pending[sp] = ""; word[sp] = ""; in_word[sp] = 0
    }
    function end_command() {
        end_word(); pending[sp] = ""
        if (mode == "env") check_env_dump()
        else if (mode == "git") check_git()
        else if (mode == "host" || mode == "worker") check_git()
        else check_write()
        argc[sp] = 0
    }
    function pop() {
        end_command()
        if (mode == "git" && sp > 1) print "leave"
        sp--
    }

    function is_environ_file(path) { return path ~ /^\/proc\/[^\/]+\/environ$/ }
    function is_prefix(arg) {
        return arg ~ /^([A-Za-z_][A-Za-z0-9_]*=.*|sudo|env|command|exec|nohup|time|if|then|elif|else|do|while|until|!|\{)$/
    }

    function check_env_dump(    i, j, n, name, arg) {
        n = argc[sp]
        for (i = 0; i < n; i++) {
            name = argv[sp, i]; sub(/^.*\//, "", name)
            if (name != "env") {
                if (is_prefix(argv[sp, i])) continue
                break
            }
            # Without a command to run, env prints the environment.
            for (i++; i < n; i++) {
                arg = argv[sp, i]
                if (arg ~ /^(-|-[a-z0]*i[a-z0]*|--ignore-environment|--help|--version)$/) return # nothing inherited
                if (arg ~ /^(-[a-z0]*S|--split-string)/) return # the command is inside the string
                if (arg ~ /^(-[a-z0]*[uC]|--unset|--chdir)$/) i++
                else if (arg !~ /^(-|[A-Za-z_][A-Za-z0-9_]*=)/) break
            }
            if (i >= n) { report("env"); return }
            i-- # look at the wrapped command
        }
        if (i >= n) return
        if (name == "set") { if (i == n - 1) report(name); return }
        if (name == "printenv") {
            for (j = i + 1; j < n; j++) if (argv[sp, j] !~ /^(-0|--null)$/) return
            report(name); return
        }
        if (name ~ /^(export|declare|typeset)$/) {
            for (j = i + 1; j < n; j++) if (argv[sp, j] !~ /^-[pxgr]+$/) return
            report(name); return
        }
        if (name ~ /^(echo|printf|ls|stat|test|\[|\[\[)$/) return # do not read the file
        for (j = i + 1; j < n; j++) if (is_environ_file(argv[sp, j])) { report(name); return }
    }

    function event(name, dir, branch, kind,    line) {
        line = name "\037" dir "\037" branch "\037" kind
        gsub(/\n/, " ", line); print line
    }
    # Fields imply POST unless GET was explicit. GraphQL reads normally use POST.
    function read_api(i,n,    a,value,path,method,fields,q) {
        for (; i<n; i++) {
            a = argv[sp,i]
            if (a ~ /^(-X|--method)(=|$)/ || a ~ /^-X./) {
                if (method != "") return 0
                method = a
                sub(/^(-X|--method)=?/, "", method)
                if (!length(method)) method = argv[sp,++i]
                if (method !~ /^(GET|POST)$/) return 0
            } else if (a ~ /^-[fF]/ || a ~ /^--(raw-)?field(=|$)/) {
                fields++
                value = a
                sub(/^(-[fF]|--(raw-)?field)=?/, "", value)
                if (!length(value)) value = argv[sp,++i]
                if (value !~ /^[a-zA-Z_][a-zA-Z_0-9]*=/) return 0
                if (value ~ /^query=/) {
                    if (q != "") return 0
                    q = substr(value,7)
                }
            } else if (a ~ /^(-q|--jq|-t|--template|-H|--header|--hostname|--cache)$/) i++
            else if (a ~ /^--(jq|template|header|hostname|cache)=/ || a ~ /^(--paginate|--slurp|--silent|--include|-i)$/) continue
            else if (a ~ /^-/ || path != "") return 0
            else path = a
        }
        if (path ~ /^\/?graphql\/?$/)
            return q ~ /^[[:space:]]*(query([[:space:]({]|$)|[{])/ && q !~ /(^|[^[:alnum:]_])(mutation|subscription)([^[:alnum:]_]|$)/
        return path != "" && (method == "GET" || (method == "" && !fields))
    }
    function read_gh(i,n,    cmd,action) {
        while (i<n && argv[sp,i] ~ /^(-R|--repo|--hostname)$/) i+=2
        if (i>=n) return 0
        cmd = argv[sp,i++]
        if (cmd == "api") return read_api(i,n)
        if (i>=n) return 0
        action = argv[sp,i]
        return (cmd ~ /^(issue|pr|repo|run|release|label|workflow)$/ && action ~ /^(view|list)$/) ||
               (cmd == "pr" && action ~ /^(diff|checks|status)$/) ||
               (cmd == "search" && action ~ /^(issues|prs|commits|repos|code)$/)
    }
    function workflow_git(cmd,i,n,    a,paths) {
        if (cmd == "push" && mode == "worker") {
            deny = "Workers cannot push. Return commits to the parent."
            return
        }
        for (; i<n; i++) {
            a = argv[sp,i]
            if (a == "--" && !paths) { paths=1; continue }
            if (cmd == "add" && (a ~ /^\.\/?$/ || (!paths && a ~ /^(--all|-[a-zA-Z]*A[a-zA-Z]*)$/)))
                deny = "Bulk staging is forbidden. Use git add -- <file>."
            if (paths || cmd !~ /^(commit|push)$/) continue
            if (cmd == "commit" && a ~ /^(-m|--message|-F|--file)$/) { i++; continue }
            if (a == "--no-verify" || (cmd == "commit" && a == "-n")) {
                if (mode == "worker") deny = "Run git commit with verification and fix hook failures."
                else ask = 1
            }
        }
    }
    function check_git(    i, n, name, arg, dir, sub_name, operands, first, kind) {
        n = argc[sp]
        for (i = 0; i < n; i++) if (!is_prefix(argv[sp, i])) break
        if (i >= n) return
        name = argv[sp, i]; sub(/^.*\//, "", name)
        if (mode == "worker" && name == "gh" && !read_gh(i+1,n))
            deny = "Cannot confirm a GitHub read. Use gh issue view, GET or a GraphQL query. Leave writes to the parent."
        if (name == "cd") {
            if (mode != "git") return
            arg = i < n - 1 ? argv[sp, n - 1] : "~"
            event("cd", arg == "-" ? "$OLDPWD" : arg)
            return
        }
        if (name != "git") return
        for (i++; i < n; i++) {
            arg = argv[sp, i]
            if (arg == "-C") { arg = argv[sp, ++i]; dir = (dir == "" || arg ~ /^\//) ? arg : dir "/" arg }
            else if (arg ~ /^--(git-dir|work-tree)/) { dir = "$GIT_DIR"; if (arg !~ /=/) i++ }
            else if (arg ~ /^(-c|--namespace|--config-env)$/) i++
            else if (arg !~ /^-/) break
        }
        if (i >= n) return
        sub_name = argv[sp, i]
        if (mode != "git") { workflow_git(sub_name,i+1,n); return }
        if (sub_name == "commit") { event("commit", dir); return }
        if (sub_name !~ /^(switch|checkout)$/) return
        kind = sub_name
        for (i++; i < n; i++) {
            arg = argv[sp, i]
            if (arg == "--") {
                if (sub_name == "switch") continue
                if (!operands || i < n - 1) return # paths follow
                break
            }
            if (arg ~ /^(-p|--patch|--pathspec-from-file(=.*)?)$/) return # only changes files
            if (arg == "--conflict") { i++; continue }
            if (arg ~ /^--(create|force-create|orphan)(=|$)/) {
                kind = arg ~ /^--force/ ? "" : "create"
                if (!sub(/^[^=]*=/, "", arg)) arg = argv[sp, i + 1]
                event("switch", dir, arg, kind); return
            }
            if (match(arg, /^-[ad-z0-9]*[bBcC]/)) { # the name may be attached: -bname
                kind = substr(arg, RLENGTH, 1) ~ /[BC]/ ? "" : "create"
                arg = length(arg) > RLENGTH ? substr(arg, RLENGTH + 1) : argv[sp, i + 1]
                event("switch", dir, arg, kind); return
            }
            if (arg ~ /^(--detach|-[a-z]*d[a-z]*)$/) { event("switch", dir, "-", ""); return }
            if (arg ~ /^(--track(=.*)?|-[a-z]*t[a-z]*)$/) kind = "track"
            else if (arg == "-" || arg !~ /^-/) { if (!operands++) first = arg }
        }
        # With more operands, checkout restores paths and stays on the branch.
        if (operands == 1) event("switch", dir, first, kind)
    }

    function check_write(    i, n, name, arg, operands, last, all, has_target, options_end) {
        n = argc[sp]
        for (i = 0; i < n; i++) if (!is_prefix(argv[sp, i])) break
        if (i >= n) return
        name = argv[sp, i]; sub(/^.*\//, "", name)
        if (name !~ /^(tee|touch|mkdir|mktemp|cp|mv|ln|install)$/) return
        all = name ~ /^(tee|touch|mkdir|mktemp)$/
        for (i++; i < n; i++) {
            arg = argv[sp, i]
            if (options_end || arg !~ /^-./) {
                operands++; last = arg; operand[operands] = arg
            } else if (arg == "--") options_end = 1
            else if (name == "mktemp") {
                if (arg ~ /^-[a-z]*p$/) report(argv[sp, ++i])
                else if (arg ~ /^(-[a-z]*p|--tmpdir=)\//) { sub(/^[^\/]*/, "", arg); report(arg) }
            } else if (name == "touch") {
                if (arg ~ /^-[a-z]*r$/ || arg == "--reference") i++ # only read
            } else if (!all) {
                if (arg ~ /^-[A-Za-z]*t$/ || arg == "--target-directory") { report(argv[sp, ++i]); has_target = 1 }
                else if (arg ~ /^(-[A-Za-z]*t|--target-directory=)\//) { sub(/^[^\/]*/, "", arg); report(arg); has_target = 1 }
                else if (name == "install" && (arg ~ /^-[A-Za-z]*d/ || arg == "--directory")) all = 1
            }
        }
        if (all) for (i = 1; i <= operands; i++) report(operand[i])
        else if (!has_target && operands > 1) report(last)
    }

    # Return the index of the newline that ends the last pending heredoc.
    function skip_heredocs(i,    h, line, len) {
        for (h = 1; h <= heredocs; h++) {
            while (i < n_chars) {
                len = index(substr(text, i + 1), "\n")
                if (!len) { i = n_chars; break }
                line = substr(text, i + 1, len - 1); i += len
                if (strip_tabs[h]) sub(/^\t+/, "", line)
                if (line == delimiter[h]) break
            }
        }
        heredocs = 0
        return i
    }
    # $1 is the index of the first of two opening parentheses; return that of the last closing one.
    function skip_arithmetic(i,    depth, ch) {
        for (; i <= n_chars; i++) {
            ch = substr(text, i, 1)
            if (ch == "(") depth++
            else if (ch == ")" && --depth == 0) break
        }
        return i
    }

    { text = text $0 "\n" }
    END {
        SQ = "\047"
        n_chars = length(text); push("")
        for (i = 1; i <= n_chars; i++) {
            c = substr(text, i, 1); two = substr(text, i, 2)
            if (c == "\\") {
                i++
                if (substr(text, i, 1) != "\n") add((dquote[sp] ? "\\" : "") substr(text, i, 1))
                continue
            }
            if (two == "$(") {
                in_word[sp] = 1
                if (substr(text, i, 3) == "$((") i = skip_arithmetic(i + 1)
                else { add("$()"); push(")"); i++ }
                continue
            }
            if (c == "`") {
                if (closer[sp] == "`" && !dquote[sp]) pop()
                else { add("``"); push("`") }
                continue
            }
            if (dquote[sp]) {
                if (c == "\"") dquote[sp] = 0
                else add(c)
                continue
            }
            if (c == "\"") { dquote[sp] = 1; in_word[sp] = 1; continue }
            if (c == SQ) {
                len = index(substr(text, i + 1), SQ)
                if (!len) break
                add(substr(text, i + 1, len - 1)); i += len
                continue
            }
            if (c == "#" && !in_word[sp]) {
                i += index(substr(text, i), "\n") - 2
                continue
            }
            if (c == "\n") {
                end_command()
                if (heredocs) i = skip_heredocs(i)
                continue
            }
            if (c == " " || c == "\t") { end_word(); continue }
            if (c == ">" || two == "&>" || two == "<>") {
                # A number directly before the operator is a file descriptor, not an argument.
                if (word[sp] ~ /^[0-9]+$/) { word[sp] = ""; in_word[sp] = 0 }
                end_word(); pending[sp] = "write"
                if (c != ">") i++
                if (substr(text, i + 1, 1) ~ /[>|&]/) i++
                continue
            }
            if (c == "<") {
                end_word()
                if (substr(text, i, 3) == "<<<") { pending[sp] = "string"; i += 2 }
                else if (two == "<<") {
                    pending[sp] = "heredoc"; i++
                    dash = substr(text, i + 1, 1) == "-"
                    if (dash) i++
                } else pending[sp] = "read"
                continue
            }
            if (c == ";" || c == "|" || c == "&") { end_command(); continue }
            if (two == "((" && !in_word[sp]) { i = skip_arithmetic(i); continue }
            if (c == "(") { end_command(); push(")"); continue }
            if (c == ")") {
                if (closer[sp] == ")") pop()
                else { end_word(); argc[sp] = 0 } # a case pattern, not a command
                continue
            }
            add(c)
        }
        while (sp > 0) pop()
        if (deny != "") print deny
        else if (ask) print "ask"
    }'
}

approval_safety_emit_tmp_block() {
    # shellcheck disable=SC2016 # $TMPDIR is shown to the agent literally
    printf 'Blocked a write outside the session temp directory: %s. Put temporary files under $TMPDIR (the output of session-paths.sh session-tmp-dir); mktemp without a directory already does.' "$1" \
        | jq -Rs '{"decision": "block", "reason": .}'
}

# The reason must never contain a value: it is recorded in the same conversation log.
approval_safety_emit_env_block() {
    printf '%s' 'Blocked a command that prints all environment variables: secret values would stay in the conversation log, even behind a filter. Name the variables you need (printenv <NAME>...). To see only the names: awk '"'BEGIN { for (name in ENVIRON) print name }'"'. For session paths use session-paths.sh.' \
        | jq -Rs '{"decision": "block", "reason": .}'
}
