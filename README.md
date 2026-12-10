# Dotnet Repository Login

![Latest Release](https://img.shields.io/github/v/release/p6m-actions/dotnet-repository-login?style=flat-square&label=Latest%20Release&color=blue)

## Description

A GitHub Action that logs in to a .NET repository for NuGet package publishing. This action configures NuGet sources and authentication credentials, making it easy to publish packages to private repositories as part of your CI/CD pipeline.

## Usage

```yaml
- uses: p6m-actions/dotnet-repository-login@v1
  with:
    repository: ${{ github.repository_owner }}-nuget
    repository-url: https://mycompany.jfrog.io/artifactory/api/nuget/${{ github.repository_owner }}-nuget
    username: ${{ secrets.P6M_ARTIFACTORY_USERNAME }}
    password: ${{ secrets.P6M_ARTIFACTORY_IDENTITY_TOKEN }}
```

## Inputs

| Input | Description | Required | Default |
|-------|-------------|----------|---------|
| `repository` | Repository name to configure | Yes | N/A |
| `repository-url` | Full repository URL (e.g., https://api.nuget.org/v3/index.json, https://mycompany.jfrog.io/artifactory/api/nuget/repo-name) | Yes | N/A |
| `username` | Username for repository authentication | Yes | N/A |
| `password` | Password/token for repository authentication | Yes | N/A |

## Outputs

| Output | Description |
|--------|-------------|
| `configured-repository` | Name of successfully configured repository |

## Examples

### Artifactory Repository

```yaml
- uses: p6m-actions/dotnet-repository-login@v1
  with:
    repository: ${{ github.repository_owner }}-nuget
    repository-url: https://mycompany.jfrog.io/artifactory/api/nuget/${{ github.repository_owner }}-nuget
    username: ${{ secrets.P6M_ARTIFACTORY_USERNAME }}
    password: ${{ secrets.P6M_ARTIFACTORY_IDENTITY_TOKEN }}
```

### NuGet.org

```yaml
- uses: p6m-actions/dotnet-repository-login@v1
  with:
    repository: nuget-org
    repository-url: https://api.nuget.org/v3/index.json
    username: apikey
    password: ${{ secrets.NUGET_API_KEY }}
```

### Private NuGet Server

```yaml
- uses: p6m-actions/dotnet-repository-login@v1
  with:
    repository: private-nuget
    repository-url: https://nuget.mycompany.com/v3/index.json
    username: ${{ secrets.PRIVATE_REPO_USERNAME }}
    password: ${{ secrets.PRIVATE_REPO_PASSWORD }}
```

## Security Recommendations

- Always use GitHub Secrets for storing credentials
- Never commit credentials directly in your workflow files
- Use least-privilege principles when creating API keys
- Consider using short-lived tokens when possible

## How the login behaves

- **Clear-text storage.** NuGet can't encrypt a credential on Linux, so the action stores it in clear
  text (`--store-password-in-clear-text`) in the runner user's NuGet configuration. On a
  GitHub-hosted runner, that file is discarded with the job's machine. On a self-hosted runner it
  persists until the next login with the same name replaces it.
- **Logging in again.** When the runner user's configuration already has a source with the same
  name, the action updates it to the new URL and credentials instead of failing. That covers a
  second login in the same job and a self-hosted runner's earlier job.
- **The repository's `nuget.config` is never written.** The action writes only the runner user's
  NuGet configuration. When the repository's `nuget.config` defines a source with the same name,
  NuGet keeps that file's URL and uses the credentials the action stored under the name.
  When the repository's `nuget.config` has `<clear />` under `<packageSources>`, NuGet ignores the
  sources this action adds, unless that file defines a source with the same name.

## Design

The action's behavior is specified in [docs/design/login.md](docs/design/login.md). Each rule there
carries a claim that a proof in [proofs/](proofs/) discharges.

## Development

The action's logic lives in [scripts/login.sh](scripts/login.sh); `action.yml` passes its inputs as
environment variables. Changes follow the chain from the design docs to the proofs:

1. State the behavior in `docs/design/`, with a `<!-- claim: id -->` anchor.
2. Prove it in `proofs/`, naming the claim with `covers`.
3. Change the script.

```shell
prova                  # run the proofs (they use a fake dotnet, so no SDK or feed is needed)
prova attest           # every claim is evidenced by a proof that passed
prova specs backfill   # every proof is backed by a claim
```

CI runs all three on every pull request.
