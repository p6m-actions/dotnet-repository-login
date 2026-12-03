-- Proofs for scripts/login.sh, the whole of the action's logic.
--
-- Each proof puts a fake `dotnet` first on PATH, runs the script, and reads what happened: the
-- commands the fake recorded, the sources it now holds, the outputs the script wrote, its exit
-- code and its log. The fake keeps sources in a file, one "NAME URL USER PASSWORD" per line, and
-- refuses to add a name it already holds with NuGet's own message.
--
-- LOGIN_SCRIPT points the suite at another copy of the script (to see a proof go red against
-- the version before a fix).

local SCRIPT = os.getenv("LOGIN_SCRIPT") or (prova.root .. "/scripts/login.sh")
local D = "docs/design/login.md#"
-- A password with the characters that broke the old script when pasted into it.
local PASSWORD = [[t0k"en$HOME'x`id`]]

local FAKE = [=[#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
[ "$1" = nuget ] || exit 2
verb="$2 $3"; shift 3
url=""; name=""; user=""; pass=""; clear=no
if [ "$verb" = "update source" ]; then name="$1"; shift; else url="$1"; shift; fi
while [ $# -gt 0 ]; do
  case "$1" in
    --name) name="$2"; shift ;;
    --source) url="$2"; shift ;;
    --username) user="$2"; shift ;;
    --password) pass="$2"; shift ;;
    --store-password-in-clear-text) clear=yes ;;
  esac
  shift
done
[ -n "${FAKE_REFUSE:-}" ] && { echo "error: Unable to update NuGet.Config for $name ($pass)"; exit 1; }
[ "$clear" = yes ] || { echo "error: Encryption is not supported on non-Windows platforms."; exit 1; }
held=$(grep -c "^$name " "$FAKE_SOURCES" 2>/dev/null)
case "$verb" in
  "add source")
    if [ "${held:-0}" -gt 0 ]; then
      echo "error: The name specified has already been added to the list of available package sources. Provide a unique name."
      exit 1
    fi
    printf '%s %s %s %s\n' "$name" "$url" "$user" "$pass" >> "$FAKE_SOURCES"
    echo "Package source with Name: $name added successfully." ;;
  "update source")
    [ "${held:-0}" -gt 0 ] || { echo "error: Unable to find any package source(s) matching name: $name."; exit 1; }
    grep -v "^$name " "$FAKE_SOURCES" > "$FAKE_SOURCES.new"; mv "$FAKE_SOURCES.new" "$FAKE_SOURCES"
    printf '%s %s %s %s\n' "$name" "$url" "$user" "$pass" >> "$FAKE_SOURCES"
    echo "Package source \"$name\" was successfully updated." ;;
  *) exit 2 ;;
esac
]=]

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function world(t)
  local root = t:tempdir("world")
  local w = { bin = root .. "/bin", calls_file = root .. "/calls", sources_file = root .. "/sources" }
  fs.mkdir(w.bin)
  fs.write(w.bin .. "/dotnet", FAKE)
  shell.run({ "chmod", "+x", w.bin .. "/dotnet" }, { check = true })
  fs.write(w.sources_file, "")

  function w.login(env)
    local output = root .. "/github_output"
    fs.write(output, "")
    fs.write(w.calls_file, "")
    local e = {
      PATH = w.bin .. ":" .. os.getenv("PATH"),
      FAKE_LOG = w.calls_file,
      FAKE_SOURCES = w.sources_file,
      GITHUB_OUTPUT = output,
      INPUT_REPOSITORY = "acme-nuget",
      INPUT_REPOSITORY_URL = "https://feed.example/api/nuget/acme-nuget",
      INPUT_USERNAME = "ci-bot",
      INPUT_PASSWORD = PASSWORD,
    }
    for k, v in pairs(env or {}) do e[k] = v end
    local r = shell.run({ "bash", SCRIPT }, { cwd = root, env = e, merge_stderr = true, timeout = "30s" })
    local out = {}
    for _, l in ipairs(lines(fs.read(output))) do
      local k, v = l:match("^([%w%-_]+)=(.*)$")
      if k then out[k] = v end
    end
    return { code = r.code, log = r.stdout, out = out, calls = lines(fs.read(w.calls_file)),
      sources = lines(fs.read(w.sources_file)) }
  end

  return w
end

prova.test("the source is added with its name, url and credentials", {
  covers = { D .. "adds-source" },
}, function(t)
  local r = world(t).login()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.sources):equals({ "acme-nuget https://feed.example/api/nuget/acme-nuget ci-bot " .. PASSWORD })
  t:expect(r.out["configured-repository"]):equals("acme-nuget")
end)

prova.test("credentials are stored in clear text, the only way NuGet stores one on Linux", {
  covers = { D .. "clear-text-storage" },
}, function(t)
  local r = world(t).login()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.calls[1]):contains("--store-password-in-clear-text")
end)

prova.test("a source already configured under the name is updated, not a failure", {
  covers = { D .. "updates-existing-source" },
}, function(t)
  local w = world(t)
  fs.write(w.sources_file, "acme-nuget https://old.example/v3 old-user old-pass\n")
  local r = w.login()
  t:expect(r.code, r.log):equals(0)
  t:expect(r.sources):equals({ "acme-nuget https://feed.example/api/nuget/acme-nuget ci-bot " .. PASSWORD })
  t:expect(r.out["configured-repository"]):equals("acme-nuget")

  -- And logging in twice in one job is the same.
  local again = w.login()
  t:expect(again.code, again.log):equals(0)
  t:expect(#again.sources):equals(1)
end)

prova.test("an empty input fails before anything is configured, naming each one", {
  covers = { D .. "required-inputs" },
}, function(t)
  local w = world(t)
  local r = w.login({ INPUT_REPOSITORY_URL = "", INPUT_PASSWORD = "" })
  t:expect(r.code):equals(1)
  t:expect(r.log):contains("missing input: repository-url password")
  t:expect(#r.calls, "dotnet was never called"):equals(0)
  t:expect(r.out["configured-repository"]):is_nil()
end)

prova.test("NuGet refusing the source fails the run with no output", {
  covers = { D .. "failure-fails" },
}, function(t)
  local r = world(t).login({ FAKE_REFUSE = "1" })
  t:expect(r.code):equals(1)
  t:expect(r.log):contains("Failed to configure repository: acme-nuget")
  t:expect(r.out["configured-repository"]):is_nil()
end)

prova.test("the password never reaches the log, and is registered as a mask", {
  covers = { D .. "password-never-logged" },
}, function(t)
  local w = world(t)
  for _, env in ipairs({ {}, { FAKE_REFUSE = "1" } }) do
    local r = w.login(env)
    local unmasked = r.log:gsub("::add%-mask::[^\n]*", "")
    t:expect(unmasked):never():contains(PASSWORD)
    t:expect(r.log):contains("::add-mask::" .. PASSWORD)
  end
  -- The script's text never holds it: action.yml hands it over as an environment variable.
  local action = fs.read(prova.root .. "/action.yml")
  t:expect(action):contains("INPUT_PASSWORD: ${{ inputs.password }}")
  t:expect(action):contains('run: bash "${GITHUB_ACTION_PATH}/scripts/login.sh"')
  t:expect(fs.read(SCRIPT)):never():contains("${{")
end)
