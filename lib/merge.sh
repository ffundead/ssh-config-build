#!/usr/bin/env bash
# merge.sh - manifest parsing and fragment merging for ssh-config-build.
# Sourced by bin/ssh-config-build; ROOT points at the repo root.

SKIPPED=0
declare -A SEEN_HOSTS=()

die() {
  local code="$1"
  shift
  printf 'error: %s\n' "$*" >&2
  exit "$code"
}

note() {
  printf 'note: %s\n' "$*" >&2
}

flatten_json() {
  local file="$1"
  if [[ ! -r $file ]]; then
    die 2 "cannot read manifest: $file"
  fi
  tr -d '\n\r' <"$file"
}

parse_manifest() {
  local file="$1" flat rest obj name path order_raw item
  flat="$(flatten_json "$file")"

  ORDER=()
  if [[ $flat =~ \"order\"[[:space:]]*:[[:space:]]*\[([^]]*)\] ]]; then
    order_raw="${BASH_REMATCH[1]}"
    while [[ $order_raw =~ \"([^\"]+)\" ]]; do
      item="${BASH_REMATCH[1]}"
      ORDER+=("$item")
      order_raw="${order_raw#*\"$item\"}"
    done
  fi

  FRAG_NAMES=()
  FRAG_PATHS=()
  rest="$flat"
  while [[ $rest =~ \{[^{}]*\} ]]; do
    obj="${BASH_REMATCH[0]}"
    rest="${rest#*"$obj"}"
    name=""
    path=""
    if [[ $obj =~ \"name\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
      name="${BASH_REMATCH[1]}"
    fi
    if [[ $obj =~ \"path\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
      path="${BASH_REMATCH[1]}"
    fi
    if [[ -z $name || -z $path ]]; then
      continue
    fi
    FRAG_NAMES+=("$name")
    FRAG_PATHS+=("$path")
  done

  if (( ${#FRAG_NAMES[@]} == 0 )); then
    die 2 "manifest lists no fragments: $file"
  fi
  if (( ${#ORDER[@]} == 0 )); then
    die 2 "manifest has no include order: $file"
  fi
}

resolve_order() {
  local name path candidate i found
  local -a emitted=()
  local -A known=()

  for i in "${!FRAG_NAMES[@]}"; do
    known["${FRAG_NAMES[$i]}"]="${FRAG_PATHS[$i]}"
  done

  for name in "${ORDER[@]}"; do
    path="${known[$name]:-}"
    if [[ -z $path ]]; then
      die 2 "include order names unknown fragment: $name"
    fi
    printf '%s\n' "$path"
    emitted+=("$name")
  done

  for i in "${!FRAG_NAMES[@]}"; do
    name="${FRAG_NAMES[$i]}"
    found=0
    for candidate in "${emitted[@]}"; do
      if [[ $candidate == "$name" ]]; then
        found=1
      fi
    done
    if (( found )); then
      continue
    fi
    note "fragment missing from include order, appending: $name"
    printf '%s\n' "${FRAG_PATHS[$i]}"
  done
}

merge_fragment() {
  local file="$1" line aliases alias skip=0 conflict
  if [[ ! -r $file ]]; then
    die 2 "missing fragment: $file"
  fi

  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^[[:space:]]*[Hh]ost[[:space:]]+(.+)$ ]]; then
      aliases="${BASH_REMATCH[1]}"
      conflict=0
      for alias in $aliases; do
        case "$alias" in
          *'*'*|*'?'*) continue ;;
        esac
        if [[ -n ${SEEN_HOSTS[$alias]:-} ]]; then
          conflict=1
        fi
      done
      if (( conflict )); then
        note "duplicate host block skipped in $file"
        SKIPPED=$((SKIPPED + 1))
        skip=1
        continue
      fi
      skip=0
      for alias in $aliases; do
        case "$alias" in
          *'*'*|*'?'*) continue ;;
        esac
        SEEN_HOSTS[$alias]="$file"
      done
      printf '%s\n' "$line"
      continue
    fi
    if (( skip )); then
      continue
    fi
    printf '%s\n' "$line"
  done <"$file"
}
