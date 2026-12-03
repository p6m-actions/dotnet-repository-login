-- Proofs for scripts/login.sh, the whole of the action's logic.
--
-- Each proof puts a fake `dotnet` first on PATH, runs the script, and reads what happened: the
-- commands the fake recorded, the sources each configuration file holds, the outputs the script
-- wrote, its exit code and its log. The fake models NuGet's two files: the runner user's
-- NuGet.Config under $HOME (one "NAME URL USER PASSWORD" per line), which `list source` creates
-- when it is missing, and the repository's nuget.config in the working directory ("NAME URL").
-- Like NuGet, it refuses to add a name any file already defines, and without --configfile an
-- update edits the file that defines the name, the repository's first.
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
user_config="$HOME/.nuget/NuGet/NuGet.Config"
repo_config="$PWD/nuget.config"
verb="$2 $3"; shift 3
if [ "$verb" = "list source" ]; then
  mkdir -p "$(dirname "$user_config")"; [ -f "$user_config" ] || : > "$user_config"; exit 0
fi
url=""; name=""; user=""; pass=""; clear=no; configfile=""
if [ "$verb" = "update source" ]; then name="$1"; shift; else url="$1"; shift; fi
while [ $# -gt 0 ]; do
  case "$1" in
    --name) name="$2"; shift ;;
    --source) url="$2"; shift ;;
    --username) user="$2"; shift ;;
    --password) pass="$2"; shift ;;
    --configfile) configfile="$2"; shift ;;
    --store-password-in-clear-text) clear=yes ;;
  esac
  shift
done
[ -n "${FAKE_REFUSE:-}" ] && { echo "error: Unable to update NuGet.Config for $name ($pass)"; exit 1; }
[ "$clear" = yes ] || { echo "error: Encryption is not supported on non-Windows platforms."; exit 1; }
if [ -n "$configfile" ]; then
  [ -f "$configfile" ] || { echo "error: File '$configfile' does not exist."; exit 1; }
  files=("$configfile")
else
  files=("$repo_config" "$user_config")
fi
held_in=""
for f in "${files[@]}"; do
  if [ -f "$f" ] && grep -q "^$name " "$f"; then held_in="$f"; break; fi
done
case "$verb" in
  "add source")
    if [ -n "$held_in" ]; then
      echo "error: The name specified has already been added to the list of available package sources. Provide a unique name."
      exit 1
    fi
    target="${configfile:-$user_config}"
    mkdir -p "$(dirname "$target")"
    printf '%s %s %s %s\n' "$name" "$url" "$user" "$pass" >> "$target"
    echo "Package source with Name: $name added successfully." ;;
  "update source")
    [ -n "$held_in" ] || { echo "error: Unable to find any package source(s) matching name: $name."; exit 1; }
    grep -v "^$name " "$held_in" > "$held_in.new"; mv "$held_in.new" "$held_in"
    printf '%s %s %s %s\n' "$name" "$url" "$user" "$pass" >> "$held_in"
    echo "Package source \"$name\" was successfully updated." ;;
  *) exit 2 ;;
esac
]=]

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function home_of(w)
  return (w.sources_file:gsub("/[^/]+$", ""))
end

local function world(t)
  local root = t:tempdir("world")
  local home = root .. "/home"
  local w = { bin = root .. "/bin", calls_file = root .. "/calls", repo_config = root .. "/nuget.config",
    sources_file = home .. "/.nuget/NuGet/NuGet.Config" }
  fs.mkdir(w.bin)
  shell.run({ "mkdir", "-p", home }, { check = true })
  fs.write(w.bin .. "/dotnet", FAKE)
  shell.run({ "chmod", "+x", w.bin .. "/dotnet" }, { check = true })

  function w.login(env)
    local output = root .. "/github_output"
    fs.write(output, "")
    fs.write(w.calls_file, "")
    local e = {
      PATH = w.bin .. ":" .. os.getenv("PATH"),
      HOME = home,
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
      sources = fs.exists(w.sources_file) and lines(fs.read(w.sources_file)) or {} }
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
  t:expect(r.calls[#r.calls]):contains("nuget add source")
  t:expect(r.calls[#r.calls]):contains("--store-password-in-clear-text")
end)

prova.test("a source already configured under the name is updated, not a failure", {
  covers = { D .. "updates-existing-source" },
}, function(t)
  local w = world(t)
  shell.run({ "mkdir", "-p", home_of(w) }, { check = true })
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

prova.test("the repository's nuget.config is never written, even when it defines the name", {
  covers = { D .. "repo-config-untouched" },
}, function(t)
  local w = world(t)
  local repo = "acme-nuget https://repo-defined.example/v3/index.json\n"
  fs.write(w.repo_config, repo)
  local r = w.login()
  t:expect(r.code, r.log):equals(0)
  t:expect(fs.read(w.repo_config), "the tracked nuget.config is byte for byte the same"):equals(repo)
  -- The credentials went to the runner user's configuration, which NuGet created for it.
  t:expect(r.sources):equals({ "acme-nuget https://feed.example/api/nuget/acme-nuget ci-bot " .. PASSWORD })
  for _, call in ipairs(r.calls) do
    if call:match("source") and not call:match("^nuget list") then
      t:expect(call, "every write names the user configuration"):contains("--configfile " .. w.sources_file)
    end
  end

  -- And a second login updates the user configuration, never the repository's.
  local again = w.login()
  t:expect(again.code, again.log):equals(0)
  t:expect(fs.read(w.repo_config)):equals(repo)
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
