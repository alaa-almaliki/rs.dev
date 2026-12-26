#!/bin/bash
# Read and change single keys in a .env file, leaving every other byte alone.
_dotenv_awk='
  function is_key(line) { sub(/^[ \t]*(export[ \t]+)?/, "", line); return line ~ ("^" ENVIRON["KEY"] "[ \t]*=") }
'
dotenv_get() { # <file> <KEY>; the first definition, as Laravel reads it
  [ -f "$1" ] || return 0
  KEY="$2" LC_ALL=C awk "$_dotenv_awk"'
    is_key($0) {
      v = substr($0, index($0, "=") + 1); gsub(/^[ \t]+|[ \t\r]+$/, "", v)
      q = substr(v, 1, 1)
      if (q == "\"" || q == "\047") {
        v = substr(v, 2); end = index(v, q); if (end) v = substr(v, 1, end - 1)
      } else { sub(/[ \t]+#.*$/, "", v) }
      print v; exit
    }' "$1"
}

dotenv_set() { # <file> <KEY> <value>
  local file value="$3" tmp
  case "$value" in
    *\'*|*$'\n'*) err "$2 can't contain a single quote or a new line"; return 1 ;;
    *[!A-Za-z0-9_.:/@%+,-]*) value="'$value'" ;;
  esac
  if grep -qsE "^[[:space:]]*(export[[:space:]]+)?$2[[:space:]]*=" "$1" && [ "$(dotenv_get "$1" "$2")" = "$3" ]; then return 0; fi
  file="$(readlink -f "$1")"
  tmp="$(mktemp "$file.rsdev.XXXXXX")" || return 1
  cp -p "$file" "$tmp"
  # The final newline is kept if there was one. A new key always gets its own line.
  KEY="$2" LINE="$2=$value" ENDS="$(tail -c1 "$file" | od -An -tx1 | tr -d ' ')" LC_ALL=C awk "$_dotenv_awk"'
    NR > 1 { printf "\n" }
    is_key($0) { printf "%s", ENVIRON["LINE"]; found = 1; next }
    { printf "%s", $0 }
    END {
      if (!found) { if (NR) printf "\n"; print ENVIRON["LINE"] }
      else if (ENVIRON["ENDS"] == "0a") printf "\n"
    }' "$file" > "$tmp"
  mv "$tmp" "$file"
}
