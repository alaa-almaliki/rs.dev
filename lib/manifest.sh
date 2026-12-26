#!/bin/bash
# Read an app's .rsdev/rsdev.yml. Only the format rs.dev writes is accepted, so a
# mistake is an error rather than a setting that is silently ignored.
manifest_file() { printf '%s/.rsdev/rsdev.yml' "$(app_dir "$1")"; }

manifest_get() { # <app> framework|queue|vite|postgres|redis
  local file; file="$(manifest_file "$1")"
  [ -f "$file" ] || die "$file is missing. Run: rsdev init $1"
  awk -v want="$2" -v file="$file" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function bad(why) { printf "%s, line %d: %s: %s\n", file, NR, why, $0 > "/dev/stderr"; failed = 1; exit 1 }
    function flag(k, v) { if (v != "true" && v != "false") bad(k " must be true or false"); value[k] = v }
    BEGIN { value["queue"] = value["vite"] = value["postgres"] = "true"; value["redis"] = "false" }
    {
      line = $0; sub(/(^|[ \t])#.*$/, "", line); line = trim(line)
      if (line == "") next
      at = index(line, ":"); if (!at) bad("not understood")
      key = trim(substr(line, 1, at - 1)); v = trim(substr(line, at + 1))
      if (key == "framework") { if (v != "laravel-rust") bad("framework must be laravel-rust"); value[key] = v }
      else if (key == "queue" || key == "vite") flag(key, v)
      else if (key == "services") {
        if (v !~ /^\{.*\}$/) bad("write services on one line, as { postgres: true, redis: false }")
        n = split(substr(v, 2, length(v) - 2), items, ",")
        for (i = 1; i <= n; i++) {
          if (split(items[i], pair, ":") != 2) bad("not understood")
          k = trim(pair[1])
          if (k != "postgres" && k != "redis") bad("unknown service " k)
          flag(k, trim(pair[2]))
        }
      }
      else bad("unknown setting")
    }
    END {
      if (failed) exit 1
      if (!("framework" in value)) { print file ": framework is missing" > "/dev/stderr"; exit 1 }
      print value[want]
    }' "$file"
}

manifest_write_default() { # <app>; keeps an existing file
  local file APP="$1"; file="$(manifest_file "$1")"
  [ ! -e "$file" ] || return 0
  mkdir -p "$(dirname "$file")"
  render "$RSDEV_TEMPLATES/manifest/rsdev.yml.tmpl" "$file"
}
