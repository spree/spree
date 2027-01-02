#!/usr/bin/env bash
# Pre-commit/push gate invoked by Claude Code's PreToolUse hook for every Bash
# tool call. Inspects the command on stdin (Claude hook input JSON) and only
# enforces when an actual `git commit` or `git push` invocation is detected;
# all other commands pass through.
#
# When triggered, runs RuboCop and Biome (formatting + lint) then turbo typecheck on
# changed files vs main. Exits 2 to block the Bash tool call when either
# fails, so the agent gets the diagnostic back and can fix before CI rejects.
#
# Tools are run sequentially with short-circuit: if Biome fails, typecheck is
# skipped (the Biome diagnostic is enough to act on). Each tool's failure is
# reported separately so the agent knows which to fix.

set -u

# Parse the command and its working directory out of the Claude hook input JSON.
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
hook_cwd=$(jq -r '.cwd // empty' <<<"$input")

# Full test suites are queued machine-wide and are otherwise CI's job (see
# AGENTS.md "Testing"). Block the bare forms so a session that has not read the
# rule is redirected to the wrappers; targeted `rspec <paths>` runs pass.
while IFS= read -r segment; do
  seg="${segment#"${segment%%[![:space:]]*}"}"
  case " $seg " in *" pnpm test:rspec "*|*"scripts/test/rspec "*|*" pnpm wt:e2e"*|*"scripts/worktree/e2e.sh"*) continue ;; esac
  prefix='^([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(env[[:space:]]+)?'
  if [[ "$seg" =~ ${prefix}(bundle[[:space:]]+exec[[:space:]]+|bin/)?parallel_rspec([[:space:]]|$) ]] \
     || [[ "$seg" =~ ${prefix}(bundle[[:space:]]+exec[[:space:]]+|bin/)?rspec([[:space:]]+spec/?)?[[:space:]]*$ ]] \
     || [[ "$seg" =~ ${prefix}pnpm[[:space:]]+(-[^[:space:]]+[[:space:]]+)*test:e2e([[:space:]]|$) ]]; then
    {
      echo "Blocked: $seg"
      echo "Full suites run one at a time on this machine and are CI's job. Use instead:"
      echo "  pnpm test:changed                    specs covering this branch's changed files"
      echo "  pnpm test:rspec <engine> [paths]     one engine; a full suite is queued, capped and low priority"
      echo "  pnpm wt:e2e [spec]                   Playwright, queued the same way"
      echo "Run pnpm test:changed before every push; CI then runs the full suite. If these commands are missing, run 'git merge main' first. See AGENTS.md, Testing."
    } >&2
    exit 2
  fi
done < <(echo "$cmd" | tr ';&|' '\n')

# Split on shell separators (; && || | &) and check each segment for a real
# git commit/push invocation. Handles env-var prefixes (FOO=bar, env FOO=bar)
# and git's top-level option flags (-C path, -c k=v, --no-pager, etc.) so
# `git -C path commit` and `GIT_AUTHOR_NAME=foo git commit` are caught, while
# quoted strings (`echo 'git commit later'`) and other git subcommands
# (`git checkout`, `git diff`) are not.
#
# GIT_SUB holds the git subcommand of any git segment, matched or not.
# On match, GIT_C_PATH holds the value passed to `-C` (empty when -C wasn't
# used) so the caller can scope the gate to the repo the command targets.
GIT_C_PATH=""
GIT_SUB=""
GIT_ARGS=()
GIT_ROUTED=0

# Sets LAUNCHED to the segment without what runs in front of the real command:
# variable assignments (quoted values included), `env` with its options and
# assignments, `command` and `builtin`.
LAUNCHED=""
strip_launchers() {
  local s="$1" in_env=0 tok
  local assign="^[A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^[:space:]\"']*)+"
  while :; do
    s="${s#"${s%%[![:space:]]*}"}"
    if [[ "$s" =~ $assign ]]; then s="${s:${#BASH_REMATCH[0]}}"; continue; fi
    tok="${s%%[[:space:]]*}"
    case "$tok" in
      env) in_env=1 ;;
      command|builtin) ;;
      -u|-C|--unset|--chdir)
        [ $in_env -eq 1 ] || break
        s="${s#"$tok"}"; s="${s#"${s%%[![:space:]]*}"}"; tok="${s%%[[:space:]]*}" ;;
      -*) [ $in_env -eq 1 ] || break ;;
      *) break ;;
    esac
    s="${s#"$tok"}"
  done
  LAUNCHED="$s"
}

match_segment() {
  local seg="$1"
  GIT_C_PATH=""
  GIT_SUB=""
  GIT_ARGS=()
  GIT_ROUTED=0
  strip_launchers "$seg"
  # shellcheck disable=SC2086
  set -- $LAUNCHED
  # Must now start with literal `git`
  [ "${1:-}" = "git" ] || return 1
  shift
  # Skip git's top-level options between `git` and the subcommand,
  # capturing -C path so the gate can validate the target repo.
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) [ -n "$GIT_C_PATH" ] && GIT_ROUTED=1; GIT_C_PATH="${2:-}"; shift 2 ;;
      --git-dir=*|--work-tree=*) GIT_ROUTED=1; shift ;;
      --git-dir|--work-tree) GIT_ROUTED=1; shift 2 ;;
      -c|--namespace|--exec-path|--super-prefix|--config-env)
        shift 2 ;;
      --namespace=*|--exec-path=*|--super-prefix=*|--config-env=*|--paginate|--no-pager|--no-replace-objects|--bare|--literal-pathspecs|--glob-pathspecs|--noglob-pathspecs|--icase-pathspecs)
        shift ;;
      -*) shift ;;
      *) break ;;
    esac
  done
  GIT_SUB="${1:-}"
  GIT_ARGS=("${@:2}")
  case "$GIT_SUB" in commit|push) return 0 ;; esac
  return 1
}

# Pull requests open through /open-pr, which runs /code-review and
# /security-review and then records the reviewed HEAD in the git dir. Block
# `gh pr create` until that marker matches the HEAD of the branch it opens, and
# that HEAD is the one pushed, so a commit made after the reviews sends the
# branch back through them. The check runs before the command does, so an
# earlier step in the same command that changes directory, moves HEAD or
# pushes is blocked rather than parsed.
pr_dir="${hook_cwd:-${CLAUDE_PROJECT_DIR:-.}}"
gh_pr_create='^gh([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+pr[[:space:]]+create([[:space:]);}]|$)'

# Sets HEAD_FLAG and REPO_FLAG to the last `--head`/`-H` and `--repo`/`-R`
# values in a command line, reading them
# the way gh's option parser does: quoted arguments are one word, a flag's
# value is never read as a flag, and short flags may be clustered (`-fH x`) or
# attached (`-Hx`, `-H=x`). Returns 1 when a quote is left open (the argument
# continues on a later line the gate cannot see) and 2 for a flag it does not
# know, since an unknown flag may take a value that hides a `--head`. Returns 3
# for a `#` comment: the shell drops it, but a `--head` in it would be read.
HEAD_FLAG=""
REPO_FLAG=""
read_head_flag() {
  local s="$1" tok next="" rest char
  local word="^(\"[^\"]*\"|'[^']*'|[^[:space:]\"']+)+"
  local value_longs=" --assignee --base --body --body-file --label --milestone --project --reviewer --repo --title --template --recover "
  local switch_longs=" --draft --fill --fill-first --fill-verbose --web --editor --dry-run --no-maintainer-edit --help "
  HEAD_FLAG=""
  REPO_FLAG=""
  while s="${s#"${s%%[![:space:]]*}"}"; [ -n "$s" ]; do
    [[ "$s" =~ $word ]] || return 1
    tok="${BASH_REMATCH[0]}"
    s="${s:${#tok}}"
    [[ "$tok" == \#* ]] && return 3
    tok="${tok//[\"\']/}"
    case "$next" in
      head) HEAD_FLAG="$tok"; next=""; continue ;;
      repo) REPO_FLAG="$tok"; next=""; continue ;;
      skip) next=""; continue ;;
    esac
    case "$tok" in
      --) return 0 ;;
      --head) next=head ;;
      --head=*) HEAD_FLAG="${tok#--head=}" ;;
      --repo) next=repo ;;
      --repo=*) REPO_FLAG="${tok#--repo=}" ;;
      --*=*) [[ "$value_longs" == *" ${tok%%=*} "* ]] || return 2 ;;
      --*)
        if [[ "$value_longs" == *" $tok "* ]]; then next=skip
        elif [[ "$switch_longs" != *" $tok "* ]]; then return 2
        fi ;;
      -?*)
        rest="${tok#-}"
        while [ -n "$rest" ]; do
          char="${rest:0:1}"; rest="${rest:1}"
          case "$char" in
            [dfweh]) continue ;;
            # Like gh's flag parser (pflag): an attached value loses a leading
            # `=` only when more follows it (`-H=x` is x), so `-H=` is the
            # value `=`, never "the next word".
            H) if [ -n "$rest" ]; then [ ${#rest} -gt 1 ] && rest="${rest#=}"; HEAD_FLAG="$rest"; else next=head; fi; break ;;
            R) if [ -n "$rest" ]; then [ ${#rest} -gt 1 ] && rest="${rest#=}"; REPO_FLAG="$rest"; else next=repo; fi; break ;;
            [aBbFlmprtT]) [ -n "$rest" ] || next=skip; break ;;
            *) return 2 ;;
          esac
        done ;;
    esac
  done
}

# A `--head` in any of gh's spellings, for text the gate could not parse.
gh_head_later='(^|[[:space:]])(--head|-[[:alpha:]]*H)'
chained=0
while IFS= read -r segment; do
  seg="${segment#"${segment%%[![:space:]({]*}"}"
  if match_segment "$seg" || [ -n "$GIT_SUB" ]; then
    case "$GIT_SUB" in status|log|diff|show|rev-parse|remote|branch) ;; *) chained=1 ;; esac
    continue
  fi
  if [[ "$LAUNCHED" =~ ^(cd|pushd|popd)([[:space:]]|$) ]]; then chained=1; continue; fi
  [[ "$LAUNCHED" =~ $gh_pr_create ]] || continue
  if [ $chained -eq 1 ]; then
    echo "Blocked: $seg" >&2
    echo "Run gh pr create as its own command: an earlier cd or git step in the same command changes what it would open." >&2
    exit 2
  fi
  # `--head <branch>` names what the pull request opens, so the gate checks the
  # worktree that has that branch checked out — a session started in another
  # checkout can still open it. Without `--head`, gh opens the current branch.
  # A multi-line argument hides whatever follows it, so a `--head` placed after
  # one cannot be read and the gate would check the wrong branch.
  read_head_flag "${LAUNCHED#*create}"
  flags_read=$?
  case $flags_read in
    3)
      echo "Blocked: $seg" >&2
      echo "Remove the # comment from gh pr create: the shell drops it, so a flag inside it would mislead the gate." >&2
      exit 2 ;;
    2)
      echo "Blocked: $seg" >&2
      echo "The gate does not know one of these gh pr create flags, so it cannot tell which branch this opens. Use the long flag names --head, --title, --body-file." >&2
      exit 2 ;;
    1)
      if [[ "${cmd#*"$seg"}" =~ $gh_head_later ]]; then
        echo "Blocked: $seg" >&2
        echo "Put --head before any multi-line argument (or pass the body with --body-file) so the gate can read which branch this opens." >&2
        exit 2
      fi ;;
  esac
  # A backslash escapes a space (`Fix\ --head=x` is one argument) or continues
  # the line, and the gate reads neither the way the shell does.
  if [[ "$LAUNCHED" == *\\* ]]; then
    echo "Blocked: $seg" >&2
    echo "Keep gh pr create on one line without backslashes: quote arguments, or pass the body with --body-file." >&2
    exit 2
  fi
  # The reviews cover this repository's code, so a pull request opened on
  # another repository (the release's spree-starter, storefront and
  # agent-skills bumps) is not gated. gh reads `--repo` as `[HOST/]OWNER/REPO`
  # or a URL, so every spelling of this repository is gated. Expansions,
  # comments and redirections change which arguments gh gets without the gate
  # seeing it, so only a command made of plain words and quotes, read to its
  # end, can skip the gate. The shell expands nothing in single quotes, nor in
  # double quotes without `$` or a backtick (a backslash is refused above), so
  # those are dropped before the check and may hold any text, such as a title
  # with `^6.0.6` or `(#123)`.
  repo_name=$(tr '[:upper:]' '[:lower:]' <<<"$REPO_FLAG")
  repo_name="${repo_name#*://}"
  repo_name="${repo_name#git@}"
  repo_name="${repo_name#www.}"
  repo_name="${repo_name#github.com[:/]}"
  repo_name="${repo_name%/}"
  repo_name="${repo_name%.git}"
  unquoted=""
  rest="$LAUNCHED"
  inert_quote="^('[^']*'|\"[^\"\$\`]*\")"
  while [ -n "$rest" ]; do
    if [[ "$rest" =~ $inert_quote ]]; then
      rest="${rest:${#BASH_REMATCH[0]}}"
    else
      unquoted+="${rest:0:1}"
      rest="${rest:1}"
    fi
  done
  # The flags are read from the first `create` in the line, which a quoted
  # value given to a flag before `pr` can hold, so a skip needs `pr create`
  # right after `gh`. A `--` ends the flags the gate reads but not the ones gh
  # does, so a command with one is never skipped either. And so that no other
  # difference between the gate's reading and gh's can change the repository,
  # a skip needs exactly one `--repo` and no `-R`.
  repo_flags=$(grep -oE '(^|[[:space:]])--repo([=[:space:]]|$)' <<<"$unquoted" | wc -l | tr -d ' ')
  if [[ "$repo_name" =~ ^[a-z0-9_.-]+/[a-z0-9_.-]+$ ]] && [ "$repo_name" != "spree/spree" ]; then
    if [ $flags_read -eq 0 ] && [[ "$unquoted" =~ ^[[:alnum:]\ $'\t'_./:=@,+%-]*$ ]] \
      && [[ "$LAUNCHED" =~ ^gh[[:space:]]+pr[[:space:]]+create[[:space:]] ]] \
      && ! [[ " $unquoted " =~ [[:space:]]--[[:space:]] ]] \
      && [ "$repo_flags" = 1 ] && ! [[ " $unquoted" =~ [[:space:]]-[[:alnum:]]*R ]]; then
      continue
    fi
    echo "Blocked: $seg" >&2
    echo "A pull request on $REPO_FLAG is not gated, but the gate must read the whole command to know that: write it as 'gh pr create --repo OWNER/NAME ...' on one line, with no flags before pr, one --repo, no -R and no standalone --, pass the body with --body-file, and quote any text with \$ or a backtick in single quotes." >&2
    exit 2
  fi
  review_dir="$pr_dir"
  head_owner=""
  if [ -n "$HEAD_FLAG" ]; then
    [[ "$HEAD_FLAG" == *:* ]] && head_owner="${HEAD_FLAG%%:*}"
    head_branch="${HEAD_FLAG##*:}"
    review_dir=$(git -C "$pr_dir" worktree list --porcelain 2>/dev/null | awk -v ref="refs/heads/$head_branch" '
      /^worktree / { path = substr($0, 10) }
      $0 == "branch " ref { print path; exit }')
    if [ -z "$review_dir" ]; then
      echo "Blocked: $seg" >&2
      echo "No worktree has $head_branch checked out, so the gate cannot tell whether it was reviewed. Run /open-pr from that branch." >&2
      exit 2
    fi
  else
    head_branch=$(git -C "$pr_dir" symbolic-ref --quiet --short HEAD 2>/dev/null)
  fi

  head=$(git -C "$review_dir" rev-parse HEAD 2>/dev/null)
  marker="$(git -C "$review_dir" rev-parse --absolute-git-dir 2>/dev/null)/claude-reviewed"
  if [ -z "$head" ] || [ "$(cat "$marker" 2>/dev/null)" != "$head" ]; then
    echo "Blocked: $seg" >&2
    echo "Open pull requests with /open-pr: /code-review and /security-review have not run on this HEAD. See AGENTS.md, Git." >&2
    exit 2
  fi

  # The pull request opens the remote branch of the same name, not the local
  # HEAD, so that must be the reviewed commit too. Read the remote-tracking ref
  # rather than `@{push}`: worktrees track origin/main, which `@{push}` either
  # cannot resolve or resolves to main.
  # Git's own order for where a branch pushes.
  push_remote=$(git -C "$review_dir" config "branch.$head_branch.pushRemote" \
    || git -C "$review_dir" config remote.pushDefault \
    || git -C "$review_dir" config "branch.$head_branch.remote" || echo origin)
  # `--head owner:branch` opens that owner's branch, so the push remote must be
  # the owner's repository, or the review checked someone else's branch.
  if [ -n "$head_owner" ]; then
    remote_url=$(git -C "$review_dir" remote get-url "$push_remote" 2>/dev/null)
    remote_owner=""
    # https://github.com/OWNER/…, git@github.com:OWNER/… or, over the HTTPS
    # port, ssh://git@ssh.github.com:443/OWNER/…
    github_owner='github\.com(:[0-9]+)?[:/]+([^/]+)/'
    [[ "$remote_url" =~ $github_owner ]] && remote_owner="${BASH_REMATCH[2]}"
    if [ -z "$remote_owner" ] || [ "$(tr '[:upper:]' '[:lower:]' <<<"$remote_owner")" != "$(tr '[:upper:]' '[:lower:]' <<<"$head_owner")" ]; then
      echo "Blocked: $seg" >&2
      echo "--head $HEAD_FLAG opens $head_owner's branch, but $head_branch pushes to ${remote_owner:-an unknown owner}. Drop the owner or push to that repository." >&2
      exit 2
    fi
  fi
  pushed=$(git -C "$review_dir" rev-parse --verify --quiet "refs/remotes/$push_remote/$head_branch" 2>/dev/null)
  if [ "$pushed" != "$head" ]; then
    echo "Blocked: $seg" >&2
    echo "Push the reviewed commit ($head) to $head_branch before opening the pull request." >&2
    exit 2
  fi
done < <(echo "$cmd" | tr ';&|' '\n')

# A git command with a `push` word that match_segment cannot read as one, such
# as `git -C "/a path" push`, where the split path hides the subcommand.
# True when a path word holds a quote that does not wrap the whole word, such
# as /tmp/"a b": the shell's word then differs from the gate's split.
quote_unreadable() {
  local w="$1" inner
  [[ "$w" == *[\"\']* ]] || return 1
  [ ${#w} -ge 2 ] || return 0
  inner="${w:1:${#w}-2}"
  [[ "${w:0:1}" =~ [\"\'] && "${w: -1}" == "${w:0:1}" && "$inner" != *[\"\']* ]] && return 1
  return 0
}

looks_like_push() {
  strip_launchers "$1"
  [[ "$LAUNCHED " =~ ^git[[:space:]][^\"\']*[\"\'][^[:space:]]*[[:space:]][^[:space:]]*[\"\'][[:space:]]+push[[:space:]] ]]
}

trigger=0
while IFS= read -r segment; do
  segment="${segment#"${segment%%[![:space:]({]*}"}"
  if match_segment "$segment" || looks_like_push "$segment"; then trigger=1; break; fi
done < <(echo "$cmd" | tr ';&|' '\n')

[ $trigger -eq 1 ] || exit 0

# A push sends a commit only after `pnpm test:changed` passed on the files it
# holds. A green run records the tree it tested in the git dir. The push runs
# in the `-C` path, or else the last `cd` before it in the same command, or
# else the session's directory; it sends the source of each refspec, or HEAD
# without one. A directory the gate cannot read (`cd "$VAR"`, `cd -`) blocks
# the push. A push from another repository (storefront/, a starter clone), a
# deletion and a tag push are not gated. A commit that changes only Markdown
# since the tested tree passes, since test:changed skips Markdown too, and so
# do untracked files the tested tree held but the commit leaves out.
# Whatever the gate cannot read for sure is refused with a way to write it:
# a subshell or directory stack around the push, a git step earlier in the
# same command that can move what it sends, `--all`, `--mirror`, a wildcard
# refspec, and a source that does not resolve.
own_common=$(git -C "${CLAUDE_PROJECT_DIR:-$hook_cwd}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
push_dir="${hook_cwd:-${CLAUDE_PROJECT_DIR:-.}}"
scoped=0
[[ "$cmd" =~ [\(\)] || "$cmd" =~ (^|[[:space:];&|])(pushd|popd)([[:space:]]|$) ]] && scoped=1
moved=0
# The lint and typecheck steps at the end check the worktree of the first
# commit or push in this repository. Empty when the gate cannot read it.
# lint_skip: every commit or push so far runs in another repository.
lint_dir=""
lint_dir_set=0
lint_skip=0
# Directories to go back to when a subshell ends or on `popd`.
subshells=()
depth=0
closing=0
dir_stack=()
stacked=0
refuse_push() {
  { echo "Blocked: $1"; echo "$2"; } >&2
  exit 2
}
while IFS= read -r segment; do
  while [ $closing -gt 0 ] && [ $depth -gt 0 ]; do
    closing=$((closing - 1)) depth=$((depth - 1))
    push_dir="${subshells[$depth]}"
  done
  closing=0
  lead="${segment%%[![:space:]({]*}"
  segment="${segment#"$lead"}"
  lead="${lead//[!(]/}"
  for ((i = 0; i < ${#lead}; i++)); do
    subshells[$depth]="$push_dir" depth=$((depth + 1))
  done
  tail="${segment##*[!)[:space:]]}"
  tail="${tail//[!)]/}"
  closing=${#tail}
  strip_launchers "$segment"
  if [[ "$LAUNCHED" =~ ^popd([[:space:]]|\)|$) ]]; then
    if [ $stacked -gt 0 ]; then
      stacked=$((stacked - 1))
      push_dir="${dir_stack[$stacked]}"
    fi
    continue
  fi
  if [[ "$LAUNCHED" =~ ^(cd|pushd)([[:space:]]|$) ]]; then
    if [ "${BASH_REMATCH[1]}" = pushd ]; then
      dir_stack[$stacked]="$push_dir" stacked=$((stacked + 1))
    fi
    read -r _ next_dir _ <<<"$LAUNCHED"
    if quote_unreadable "$next_dir"; then
      next_dir='$unreadable'
    fi
    next_dir="${next_dir//[\"\']/}"
    next_dir="${next_dir%%[\)\}]*}"
    [ -n "$next_dir" ] || next_dir="$HOME"
    next_dir="${next_dir/#\~/$HOME}"
    next_dir="${next_dir/#\$\{HOME\}/$HOME}"
    next_dir="${next_dir/#\$HOME/$HOME}"
    if [[ "$next_dir" == *[\$\`]* || "$next_dir" == - ]]; then
      push_dir=""
    elif [[ "$next_dir" == /* ]]; then
      push_dir="$next_dir"
    elif [ -n "$push_dir" ]; then
      push_dir="$push_dir/$next_dir"
    fi
    continue
  fi
  if ! match_segment "$segment"; then
    if looks_like_push "$segment"; then
      refuse_push "$segment" "The gate cannot read this push (a quoted path with spaces?). Run it as git -C <absolute path without spaces> push."
    fi
    case "$GIT_SUB" in
      commit|merge|rebase|reset|pull|fetch|cherry-pick|revert|am|checkout|switch|stash|tag|update-ref|branch) moved=1 ;;
    esac
    continue
  fi
  c_path="$GIT_C_PATH"
  launcher="${segment%%git[[:space:]]*}"
  if [[ "$launcher" =~ (^|[[:space:]])(GIT_DIR|GIT_WORK_TREE|GIT_COMMON_DIR)= || "$launcher" =~ (^|[[:space:]])env[[:space:]].*(-C|--chdir) ]]; then
    GIT_ROUTED=1
  fi
  if [ $lint_dir_set -eq 0 ]; then
    lint_dir_set=1
    if [ $GIT_ROUTED -eq 0 ] && ! quote_unreadable "$c_path"; then
      lint_c_path="${c_path//[\"\']/}"
      lint_c_path="${lint_c_path/#\~/$HOME}"
      case "$lint_c_path" in
        *[\$\`]*) ;;
        /*) lint_dir="$lint_c_path" ;;
        "") lint_dir="$push_dir" ;;
        *) lint_dir="${push_dir:+$push_dir/$lint_c_path}" ;;
      esac
    fi
    # Another repository: skip it, but keep looking for a commit in this one.
    lint_skip=0
    if [ -n "$lint_dir" ]; then
      target_common=$(git -C "$lint_dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
      if [ -n "$target_common" ] && [ "$target_common" != "$own_common" ]; then
        lint_dir="" lint_dir_set=0 lint_skip=1
      fi
    fi
  fi
  if [ "$GIT_SUB" = commit ]; then moved=1; continue; fi
  if [ $GIT_ROUTED -eq 1 ] || quote_unreadable "$c_path"; then
    refuse_push "$segment" "The gate cannot read where this push runs (a path with spaces, a second -C, --git-dir, --work-tree, GIT_DIR or env -C). Run it as git -C <absolute path without spaces> push."
  fi
  c_path="${c_path//[\"\']/}"
  c_path="${c_path/#\~/$HOME}"
  case "$c_path" in
    *[\$\`]*) dir="" ;;
    /*) dir="$c_path" ;;
    "") dir="$push_dir" ;;
    *) dir="${push_dir:+$push_dir/$c_path}" ;;
  esac
  if [ -z "$dir" ]; then
    echo "Blocked: $segment" >&2
    echo "The gate cannot tell which directory this push runs in. Run it as git -C <absolute path> push." >&2
    exit 2
  fi
  if [ $scoped -eq 1 ] && [[ "${GIT_C_PATH//[\"\']/}" != /* ]]; then
    refuse_push "$segment" "A subshell, pushd or popd in this command hides which directory the push runs in. Run it as git -C <absolute path> push, on its own."
  fi
  target_common=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    || refuse_push "$segment" "The gate cannot read the repository in $dir, so it cannot tell what this push sends. Run it as git -C <absolute path> push."
  [ "$target_common" = "$own_common" ] || continue
  if [ $moved -eq 1 ]; then
    refuse_push "$segment" "Run git push as its own command: an earlier git step in this command can change what it sends, and the gate checks before anything runs."
  fi
  refs=()
  tags=0
  tag_next=0
  remote_seen=0
  value_next=0
  skip=0
  for arg in ${GIT_ARGS[@]+"${GIT_ARGS[@]}"}; do
    while [[ "$arg" == *[\)\}] ]]; do arg="${arg%?}"; done
    arg="${arg//[\"\']/}"
    if [ $value_next -eq 1 ]; then value_next=0; continue; fi
    if [ $tag_next -eq 1 ]; then tag_next=0; continue; fi
    if [ "$arg" = tag ] && [ $remote_seen -eq 1 ]; then tag_next=1; tags=1; continue; fi
    case "$arg" in
      --delete|-d) skip=1 ;;
      --tags) tags=1 ;;
      --all|--mirror|--branches|*\**|:|+:)
        refuse_push "$segment" "The gate cannot check every branch $arg sends. Push one branch at a time, such as git push origin HEAD." ;;
      --repo) value_next=1; remote_seen=1 ;;
      --repo=*) remote_seen=1 ;;
      -o|--push-option|--receive-pack|--exec) value_next=1 ;;
      -*) ;;
      *) if [ $remote_seen -eq 0 ]; then remote_seen=1; else refs+=("$arg"); fi ;;
    esac
  done
  [ $skip -eq 1 ] && continue
  if [ ${#refs[@]} -eq 0 ]; then
    [ $tags -eq 1 ] && continue
    refs=(HEAD)
  fi
  tested=$(cat "$(git -C "$dir" rev-parse --absolute-git-dir)/spree-tested" 2>/dev/null)
  untracked_now=$(git -C "$dir" ls-files --others --exclude-standard --full-name :/ 2>/dev/null)
  for ref in "${refs[@]}"; do
    src="${ref#+}"
    src="${src%%:*}"
    dst="${ref##*:}"
    [ -n "$src" ] || continue
    # Only a push that lands on a tag is exempt: a tag source with a branch
    # destination (v1:refs/heads/feature) still updates a branch.
    [[ "$dst" == refs/tags/* ]] && continue
    if [[ "$ref" != *:* ]] && { [[ "$src" == refs/tags/* ]] \
      || { git -C "$dir" show-ref --verify --quiet "refs/tags/$src" \
        && ! git -C "$dir" show-ref --verify --quiet "refs/heads/$src"; }; }; then
      continue
    fi
    pushed_tree=$(git -C "$dir" rev-parse --verify --quiet "$src^{tree}" 2>/dev/null) \
      || refuse_push "$segment" "The gate cannot resolve $src in $dir, so it cannot tell whether it was tested." 
    [ "$tested" = "$pushed_tree" ] && continue
    since="$tested"
    if [ -z "$since" ] || ! git -C "$dir" cat-file -e "$since" 2>/dev/null; then
      since=$(git -C "$dir" merge-base origin/main "$src" 2>/dev/null) || since=""
    fi
    if [ -n "$since" ]; then
      changed=$(git -C "$dir" diff --no-renames --name-only "$since" "$src" -- 2>/dev/null) \
        || refuse_push "$segment" "The gate could not compare $src with the tested files in $dir."
      dropped=$(git -C "$dir" diff --no-renames --name-only --diff-filter=D "$since" "$src" -- 2>/dev/null)
      exempt=$(grep -xF -f <(printf '%s\n' "$untracked_now") <<<"$dropped")
      untested=$(grep -vE '\.mdx?$' <<<"$changed" | grep -vxF -f <(printf '%s\n' "$exempt"))
      [ -z "$untested" ] && continue
    fi
    {
      echo "Blocked: $segment"
      echo "pnpm test:changed has not passed on the files in $src."
      echo "Run it in $dir with SPREE_TEST_BASE=origin/main, fix what fails, and push again."
      echo "For changes under packages/, also run what it prints (pnpm turbo lint typecheck test build). See AGENTS.md, Testing."
    } >&2
    exit 2
  done
done < <(echo "$cmd" | tr ';&|' '\n')

# Resolve the project root from CLAUDE_PROJECT_DIR (the env var Claude Code
# sets to the session's project directory). Falling back to `git rev-parse`
# from the hook's cwd is unreliable: if the agent's working directory is
# outside the repo (e.g. /tmp), rev-parse fails and own_root ends up empty,
# which both bypasses the `git -C` same-repo check and silently lets the
# commit proceed with the gate running from the wrong directory.
own_root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null)}"
if [ -z "$own_root" ] || [ ! -d "$own_root" ]; then
  # No way to locate the project — fail closed by blocking the commit. exit 2
  # is what Claude Code's PreToolUse contract uses to signal "block this tool
  # call"; exit 1 would silently allow it through.
  echo "Pre-commit gate could not resolve the project root (\$CLAUDE_PROJECT_DIR unset and not in a git repo)." >&2
  exit 2
fi
own_root=$(cd "$own_root" && git rev-parse --show-toplevel 2>/dev/null)

# A session can start in the main checkout and commit in a worktree, so check
# the worktree the command runs in. Skip another repository (storefront/, a
# starter clone): Spree's lint and typecheck don't apply there. If the gate
# cannot read the directory, it checks the session's project.
[ $lint_skip -eq 0 ] || exit 0
if [ -n "$lint_dir" ]; then
  target_root=$(git -C "$lint_dir" rev-parse --show-toplevel 2>/dev/null)
  [ -n "$target_root" ] && own_root="$target_root"
fi

cd "$own_root" || { echo "Pre-commit gate could not cd to $own_root" >&2; exit 2; }

# 1. RuboCop on the Ruby files this branch changed (exits 0 when there are none).
rubocop_out=$(scripts/lint/rubocop 2>&1)
rubocop_exit=$?

if [ $rubocop_exit -eq 3 ]; then
  echo "$rubocop_out" >&2
  echo "Install it, then retry: changed Ruby files must pass RuboCop before a commit or push." >&2
  exit 2
elif [ $rubocop_exit -ne 0 ]; then
  echo "RuboCop failed on changed Ruby files." >&2
  echo "" >&2
  echo "$rubocop_out" >&2
  echo "" >&2
  echo "Fix the lines listed above and leave the rest of each file alone. 'scripts/lint/rubocop --fix' autocorrects files that are new on this branch. Never add rubocop:disable comments." >&2
  exit 2
fi

# 2. Biome — fast (~1s), covers formatting + lint on changed files only.
biome_out=$(pnpm exec biome check --changed --since=main \
  --no-errors-on-unmatched --files-ignore-unknown=true \
  --reporter=summary 2>&1)
biome_exit=$?

if [ $biome_exit -ne 0 ]; then
  echo "Biome check failed on changed files. CI will reject this commit." >&2
  echo "" >&2
  echo "$biome_out" >&2
  echo "" >&2
  echo "Fix: run 'pnpm exec biome check --changed --since=main --write' to apply safe fixes, then resolve any remaining lint errors before committing." >&2
  exit 2
fi

# 3. Turbo typecheck — slower (1-9s depending on cache), runs tsc --noEmit
# across the affected package graph. No --changed flag: turbo invalidates cache
# based on file-content hashes, so untouched packages are instant.
tsc_out=$(pnpm turbo typecheck 2>&1)
tsc_exit=$?

if [ $tsc_exit -ne 0 ]; then
  echo "TypeScript check failed. CI will reject this commit." >&2
  echo "" >&2
  echo "$tsc_out" >&2
  echo "" >&2
  echo "Fix: resolve type errors above, or run 'pnpm turbo typecheck' to see them in context." >&2
  exit 2
fi

exit 0
