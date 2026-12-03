#!/usr/bin/env bash
# Configures a NuGet source with credentials, for dotnet-repository-publish (or a restore) to use.
# The whole of the action's logic; action.yml only maps its inputs onto these variables.
# docs/design/login.md is the spec.
#
# Inputs (environment):
#   INPUT_REPOSITORY      the source's name
#   INPUT_REPOSITORY_URL  the source's URL (a NuGet v3 index)
#   INPUT_USERNAME        the user to authenticate as
#   INPUT_PASSWORD        the password or token
#   GITHUB_OUTPUT         where outputs are written
set -uo pipefail

name="${INPUT_REPOSITORY:-}"
url="${INPUT_REPOSITORY_URL:-}"
username="${INPUT_USERNAME:-}"
password="${INPUT_PASSWORD:-}"
output="${GITHUB_OUTPUT:-/dev/null}"

missing=()
[ -n "$name" ] || missing+=(repository)
[ -n "$url" ] || missing+=(repository-url)
[ -n "$username" ] || missing+=(username)
[ -n "$password" ] || missing+=(password)
if [ ${#missing[@]} -gt 0 ]; then
  echo "Error: missing input: ${missing[*]}"
  exit 1
fi

# The password may arrive as a plain input rather than a secret, so GitHub would not mask it.
echo "::add-mask::$password"

redact() { printf '%s' "${1//"$password"/***}"; }

echo "Configuring repository: $name"

# Linux runners can't encrypt a NuGet credential, so the password is stored in clear text in the
# runner user's NuGet.Config, which lives only as long as the job's machine does.
credentials=(--username "$username" --password "$password" --store-password-in-clear-text)

# Every write goes to the runner user's own NuGet.Config, named with --configfile. Left to choose,
# `dotnet nuget update source` edits whichever file defines the name, which for a source the
# repository's nuget.config defines is that tracked file in the workspace.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) user_config="${APPDATA:-}/NuGet/NuGet.Config" ;;
  *) user_config="$HOME/.nuget/NuGet/NuGet.Config" ;;
esac
if [ ! -f "$user_config" ]; then
  # NuGet creates the file (with nuget.org in it) the first time it reads its settings.
  dotnet nuget list source > /dev/null 2>&1
fi
if [ ! -f "$user_config" ]; then
  echo "✗ Failed to configure repository: $name (no NuGet user configuration at $user_config)"
  exit 1
fi

out=$(dotnet nuget add source "$url" --name "$name" "${credentials[@]}" --configfile "$user_config" 2>&1)
code=$?
if [ "$code" -ne 0 ] && grep -q "already been added" <<< "$out"; then
  # The runner user's configuration already has a source by this name: a second login in the same
  # job, or a self-hosted runner's earlier job. Point it at this URL with these credentials.
  echo "A source named $name is already configured; updating it"
  out=$(dotnet nuget update source "$name" --source "$url" "${credentials[@]}" \
    --configfile "$user_config" 2>&1)
  code=$?
fi
redact "$out"
echo

if [ "$code" -ne 0 ]; then
  echo "✗ Failed to configure repository: $name (exit $code)"
  exit 1
fi

echo "configured-repository=$name" >> "$output"
echo "✓ Configured repository: $name at $url"
