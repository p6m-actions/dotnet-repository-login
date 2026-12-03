# Login

This document describes how `dotnet-repository-login` configures a NuGet source with credentials,
so that a later step (`dotnet-repository-publish`, or a restore) can authenticate to it.

Each normative statement carries a `<!-- claim: id -->` anchor, discharged by the proofs in
`proofs/login.prova.lua`. The proofs run `scripts/login.sh` against a fake `dotnet` that records
every command and keeps the configured sources the way NuGet does.

## Configuring the source

<!-- claim: adds-source -->
The action adds a NuGet source named `repository` at `repository-url`, with `username` and
`password` as its credentials, and sets the output `configured-repository` to the source's name.

<!-- claim: clear-text-storage -->
The credentials are stored in clear text (`--store-password-in-clear-text`) in the runner user's
NuGet configuration. NuGet can't encrypt a credential on Linux, so on a Linux runner this is the only
way to store one. The file lives only as long as the job's machine. On a self-hosted runner it
persists, and the next login with the same name replaces it.

<!-- claim: updates-existing-source -->
When a source with that name is already configured (a second login in the same job, a self-hosted
runner's earlier job, or the repository's own `nuget.config`), the action updates it to this URL and
these credentials instead of failing.

## Inputs and failures

<!-- claim: required-inputs -->
Every input is required. When any is empty, the action fails before it changes any configuration,
and names each missing input.

<!-- claim: failure-fails -->
When NuGet refuses the source for any other reason, the run fails, and `configured-repository` is not
set.

## The password

<!-- claim: password-never-logged -->
The password never appears in the action's log, including in NuGet's own output. The action
registers it as a mask, because it may arrive as a plain input rather than a secret, and it reaches
the script as an environment variable, never as part of the script's text. A quote or `$` in it is
just part of the password.
