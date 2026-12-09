#!/usr/bin/env bash
# prefer-builtin-tools.sh: Claude Code PreToolUse hook (matcher "Bash"), installed by oneai.
# Denies Bash commands that only do what Read, Edit or Write do, and names the tool to use: those
# need no permission prompt in the project, and Claude tracks and can rewind their changes.
#   view    cat|nl|bat|head|tail|less|more FILE, sed -n … FILE (also via find -exec, xargs)  -> Read
#   change  sed -i, perl -i, awk -i inplace (also via find -exec, xargs)                    -> Edit
#   write   echo|printf … > FILE, cat > FILE <<EOF, echo … | tee FILE                        -> Write
# Allowed: filters on command output (`make 2>&1 | tail -20`), `cat f | jq .`, `tail -f`,
# `cat a b > c`, awk, sed to stdout, and changes marked with a trailing `# bash-fallback: <reason>`.
# shortcut: a heuristic, not a shell parser (escaped quotes confuse it); fine for the commands Claude writes.
command -v jq >/dev/null || exit 0 # fail open
shopt -s extglob

cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
fallback_re='[#][[:space:]]*bash-fallback:[[:space:]]*[^[:space:]]{3,}'
heredoc_re="(^|[^<])[<][<]-?[[:space:]]*[\"']?([A-Za-z_][A-Za-z0-9_]*)"
follow_re=' (-[a-zA-Z]*[fF]|--follow)[ =]'
quiet_re=' (-[a-zA-Z]*n[a-zA-Z]*|--quiet|--silent) '
script_re=' -[a-zA-Z]*e '

deny() { # Read|Edit|Write: deny the command and name the tool
  local why
  if [[ $1 == Read ]]; then
    why="Use the Read tool instead of '$name' to view files: offset/limit for a line range, one Read per file (in parallel) for several. To find the lines first, run grep -n on the file."
  else
    [[ $cmd =~ $fallback_re ]] && exit 0 # a marked fallback: the normal permission flow decides
    why="Use the $1 tool instead of '$name' to change files. If it really can't make this change, re-run the command with a trailing '# bash-fallback: <reason>'."
  fi
  jq -nc --arg r "$why" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
  exit 0
}

parse() { # STAGE: sets name and args, without VAR=value, wrappers and shell keywords
  local -a w
  read -ra w <<<"$1"
  while ((${#w[@]})) && [[ ${w[0]} == *=* || ${w[0]} == @(env|command|builtin|exec|sudo|time|nohup|nice|do|then|else|elif|if|while|until|!|\{) ]]; do
    w=("${w[@]:1}")
  done
  name=${w[0]:-} name=${name##*/} args=("${w[@]:1}")
}
operands() { # OPTS_WITH_VALUE: number of args that are neither options, redirects nor option values
  local a skip=0 n=0
  for a in "${args[@]}"; do
    if ((skip)); then
      skip=0
    elif [[ $a == @(?([0-9])>?(>)|<) || " $1 " == *" $a "* ]]; then
      skip=1
    elif [[ $a != @([-\<\>]*|[0-9][\<\>]*) ]]; then
      n=$((n + 1))
    fi
  done
  echo "$n"
}
to_file() { # stdout goes into a file, not a device such as /dev/null
  local a prev=
  for a in "${args[@]}"; do
    [[ $prev == @(>|>>) && $a != /dev/* ]] && return 0
    [[ $a == '>'?* && $a != '>>' && ${a##+(>)} != /dev/* ]] && return 0
    prev=$a
  done
  return 1
}
inplace() {
  local a
  for a in "${args[@]}"; do [[ $a == --in-place* || $a =~ ^-[a-zA-Z]*i ]] && return 0; done
  return 1
}
delegated() { # find -exec, fd -x, xargs: running a viewer or an in-place edit
  local k
  for k in "${!args[@]}"; do
    case ${args[k]##*/} in
      cat | head | tail | nl | bat) name=${args[k]##*/} && deny Read ;;
      sed | gsed | perl)
        name=${args[k]##*/} args=("${args[@]:k+1}")
        inplace && deny Edit
        return
        ;;
    esac
  done
}

# Normalize: drop heredoc bodies, collapse quoted strings, drop comments, then split into
# chains (;) of stages (|).
body='' eof=''
while IFS= read -r line; do
  if [[ -n $eof ]]; then
    [[ ${line##+([[:space:]])} == "$eof" ]] && eof=
    continue
  fi
  [[ $line =~ $heredoc_re ]] && eof=${BASH_REMATCH[2]}
  body+=$line$'\n'
done <<<"$cmd"
s=${body//\'*([^\'])\'/Q} s=${s//\"*([^\"])\"/Q}
flat=
while IFS= read -r line; do flat+="${line%%[[:space:]]#*};"; done <<<"$s"
s=${flat//?([0-9])>&[0-9-]/} s=${s//&>/>} s=${s//|&/|} s=${s//&&/;} s=${s//||/;} s=${s//[&\`()]/;}

IFS=';' read -ra chains <<<"$s"
for chain in "${chains[@]}"; do
  IFS='|' read -ra stages <<<"$chain"
  names=()
  for st in "${stages[@]}"; do
    parse "$st"
    names+=("$name")
  done
  # The first stage only views a file when its output goes nowhere else or to another viewer.
  solo=0
  [[ -z ${names[1]:-} || ${names[1]} == @(cat|head|tail|less|more|bat|nl|grep|egrep|rg|sed|awk) ]] && solo=1
  for i in "${!stages[@]}"; do
    parse "${stages[i]}"
    view=$((i == 0 && solo))
    case $name in
      cat | nl | bat)
        if to_file; then
          (($(operands) == 0)) && deny Write # `cat a b > c` copies files: allowed
        elif ((view && $(operands) > 0)); then
          deny Read
        fi
        ;;
      head | tail | less | more)
        [[ " ${args[*]} " =~ $follow_re ]] && continue
        ((view && $(operands "-n -c") > 0)) && deny Read
        ;;
      sed | gsed)
        inplace && deny Edit
        if ((view)) && [[ " ${args[*]} " =~ $quiet_re ]]; then
          need=2
          [[ " ${args[*]} " =~ $script_re ]] && need=1
          (($(operands "-e -f") >= need)) && deny Read
        fi
        ;;
      awk | gawk) [[ " ${args[*]} " == *" -i inplace "* ]] && deny Edit ;;
      perl) inplace && deny Edit ;;
      echo | printf) to_file && deny Write ;;
      tee) [[ ${names[0]} == @(echo|printf|cat) ]] && (($(operands) > 0)) && deny Write ;;
      find | fd | xargs) delegated ;;
    esac
  done
done
exit 0 # no opinion: the normal permission flow decides
