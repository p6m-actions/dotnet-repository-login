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

out=$(dotnet nuget add source "$url" --name "$name" "${credentials[@]}" 2>&1)
code=$?
if [ "$code" -ne 0 ] && grep -q "already been added" <<< "$out"; then
  # A source by this name is already configured: a second login in the same job, a self-hosted
  # runner's leftover, or the repository's own nuget.config. Point it at this URL with these
  # credentials instead of failing.
  echo "A source named $name is already configured; updating it"
  out=$(dotnet nuget update source "$name" --source "$url" "${credentials[@]}" 2>&1)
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
