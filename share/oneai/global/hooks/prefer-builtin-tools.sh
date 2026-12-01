#!/usr/bin/env bash
# prefer-builtin-tools.sh: Claude Code PreToolUse hook (matcher "Bash"), installed by oneai.
# Denies Bash commands that only duplicate Read, Edit or Write and names the tool to use:
#   cat/head/tail/nl/bat/less/more/sed/awk viewing a file (also via find -exec, xargs) -> Read
#   sed -i, perl -i, awk -i inplace (also via find -exec, xargs)                       -> Edit
#   echo/printf > file, cat > file <<EOF, echo … | tee file                           -> Write
# Left alone: search (grep, rg, find, ls; builds without Grep/Glob tools need it), filters on
# command output (`just verify 2>&1 | tail -20`), `cat f | jq .`, `tail -f`, `cat a b > c`.
# Escape hatch, a trailing `# bash-fallback: <reason>`: ignored for pure viewing (Read covers it),
# lets awk computation through, makes file changes ask you.
# shortcut: a heuristic, not a shell parser (no escaped quotes, only a heredoc's first line); fine for Claude's commands.
command -v jq >/dev/null || exit 0 # fail open
shopt -s extglob

cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[[ -n $cmd ]] || exit 0
fallback=0
[[ $cmd =~ \#[[:space:]]*bash-fallback:[[:space:]]*[^[:space:]]{3,} ]] && fallback=1
hint=" If the tool genuinely can't do it, re-run the command with a trailing '# bash-fallback: <reason>'."
read_tip=" Use the Read tool (offset/limit for a line range; for several files, call Read for each in parallel). To find the lines first, run grep -n on the file."

decide() { # deny|ask REASON
  jq -nc --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}
view() { decide deny "Don't view files with '$name'.$read_tip"; }
compute() { ((fallback)) || decide deny "Don't view files with '$name'.$read_tip For real computation (sums, counts) re-run with a trailing '# bash-fallback: <reason>'."; }
writes() { # TOOL
  ((fallback)) && decide ask "Bash fallback that changes files ('$name'). Please confirm."
  decide deny "Use the $1 tool instead of '$name' to change files.$hint"
}

parse() { # STAGE: sets name and args, without VAR=value, wrappers and shell keywords
  local -a w
  read -ra w <<<"$1"
  while ((${#w[@]})) && [[ ${w[0]} == *=* || ${w[0]} == @(env|command|builtin|exec|sudo|time|nohup|nice|do|then|else|elif|if|while|until|!|\{) ]]; do
    w=("${w[@]:1}")
  done
  name=${w[0]:-} name=${name##*/} args=("${w[@]:1}")
}
operands() { # OPTS_WITH_VALUE: number of args that are neither options nor redirects
  local a skip=0 n=0
  for a in "${args[@]}"; do
    if ((skip)); then skip=0; elif [[ $a == @(>|>>|<) || " $1 " == *" $a "* ]]; then skip=1; elif [[ $a != [-\<\>]* ]]; then n=$((n + 1)); fi
  done
  echo "$n"
}
to_file() { # redirects stdout into a file other than /dev/null
  local a prev=
  for a in "${args[@]}"; do
    [[ $prev == @(>|>>) && $a != /dev/null ]] && return 0
    [[ $a == '>'?* && $a != '>>' && ${a##+(>)} != /dev/null ]] && return 0
    prev=$a
  done
  return 1
}
viewing() { ((i == 0)) && [[ -z $next || $next == @(cat|head|tail|less|more|bat|nl|grep|egrep|rg|sed|awk) ]]; }
inplace() {
  local a
  for a in "${args[@]}"; do [[ $a == --in-place* || $a =~ ^-[a-zA-Z]*i ]] && return 0; done
  return 1
}
delegated() { # find -exec / xargs running a viewer or an in-place edit
  local k
  for k in "${!args[@]}"; do
    case ${args[k]##*/} in
      cat | head | tail | nl | bat) name=${args[k]##*/} && view ;;
      sed | gsed | perl) name=${args[k]##*/} args=("${args[@]:k+1}") && inplace && writes Edit && return ;;
    esac
  done
}

# Normalise: drop heredoc bodies, quoted strings and comments, then split into chains (;) of stages (|).
s=$cmd
[[ $s == *'<<'* ]] && s=${s%%$'\n'*}
s=${s//\'*([^\'])\'/Q} s=${s//\"*([^\"])\"/Q}
flat=
while IFS= read -r line; do flat+="${line%%[[:space:]]#*};"; done <<<"$s"
s=${flat//?([0-9])>&[0-9-]/} s=${s//&>/>} s=${s//|&/|} s=${s//&&/;} s=${s//||/;} s=${s//[&\`()]/;}

IFS=';' read -ra chains <<<"$s"
for chain in "${chains[@]}"; do
  IFS='|' read -ra stages <<<"$chain"
  names=()
  for st in "${stages[@]}"; do parse "$st" && names+=("$name"); done
  for i in "${!stages[@]}"; do
    parse "${stages[$i]}"
    next=${names[i + 1]:-}
    case $name in
      cat | nl | bat)
        if to_file; then
          [[ $(operands) == 0 ]] && writes Write # `cat a b > c` copies files: allowed
        elif viewing && (($(operands) > 0)); then view; fi
        ;;
      head | tail | less | more)
        [[ " ${args[*]} " =~ \ (-[a-zA-Z]*[fF]|--follow)[\ =] ]] && continue
        viewing && (($(operands "-n -c") > 0)) && view
        ;;
      sed | gsed)
        if inplace; then writes Edit; fi
        need=2
        [[ " ${args[*]} " == *" -e "* ]] && need=1
        viewing && (($(operands "-e -f") >= need)) && view
        ;;
      awk | gawk)
        [[ " ${args[*]} " == *" -i inplace "* ]] && writes Edit
        viewing && (($(operands "-F -v -f") >= 2)) && { if [[ -n $next ]]; then view; else compute; fi; }
        ;;
      perl) inplace && writes Edit ;;
      echo | printf) to_file && writes Write ;;
      tee) [[ ${names[0]} == @(echo|printf|cat) ]] && (($(operands) > 0)) && writes Write ;;
      find | fd | xargs) delegated ;;
    esac
  done
done
exit 0 # no opinion: normal permission flow
