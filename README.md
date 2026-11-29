English | [日本語](README-ja.md)

# Building Azure Container Apps Sandboxes with Bicep

A sample set for a personal Azure-article verification environment, built on the isolated execution environment for AI agents, `Microsoft.App/sandboxGroups`.

Zenn article (Japanese): [Don't hand your AI agent raw keys — a personal verification harness built on Azure Container Apps Sandboxes (GA)](https://zenn.dev/yotan/articles/aca-sandbox-harness) (planned for publication in December 2026)

## Layout

| File | What it does |
| --- | --- |
| `main.bicep` / `main.bicepparam` | Sandbox group + UAMI (user-assigned managed identity) + a Data Owner role assignment for yourself |
| `playground-rbac.bicep` / `playground-rbac.bicepparam` | Grants the UAMI Contributor on a single "playground" resource group only (never on the subscription) |
| `modules/rg-contributor.bicep` | The RG-scoped role assignment module used above |
| `harness-custom-role.bicep` | A custom role definition (subscription scope) that allows creating/deleting/exec/shell on sandboxes only, explicitly excluding egress-policy and secrets writes |
| `harness-sp-rbac.bicep` / `harness-sp-rbac.bicepparam` | Grants a dedicated AI-harness service principal the custom role above + Reader, scoped to this one sandbox group only |
| `egress-policy.yaml` | Sample egress policy YAML, including a `Transform` rule that injects a managed-identity token |
| `docker/Dockerfile.verify-image` | Custom disk image with az/terraform/helm/python/gh/kubectl preinstalled |
| `scripts/01-deploy-control-plane.sh` through `03-provision-sandbox.sh` | Scripts that reproduce the whole walkthrough |
| `scripts/add-egress-host.sh` / `scripts/reset-egress.sh` | Human-run helpers: temporarily allow one more egress host, then fall back to the `egress-policy.yaml` baseline |
| `CLAUDE.md` | Operating rules for an AI agent (Claude Code, etc.) working in this directory |

## Prerequisites

- Resource type `Microsoft.App/sandboxGroups@2026-02-01-preview`
- Bicep doesn't ship type definitions for it yet, so you'll see a `BCP081` warning — deployment still succeeds
- Check region availability:

```bash
az provider show --namespace Microsoft.App \
  --query "resourceTypes[?resourceType=='sandboxGroups'].locations" -o tsv
```

## 1. Deploy the control plane

```bash
az group create --name rg-blog-sandbox-host --location japaneast
az deployment group create \
  --resource-group rg-blog-sandbox-host \
  --template-file main.bicep \
  --parameters main.bicepparam
```

This creates the sandbox group `sbg-blog-verify` and the UAMI `id-blog-sandbox`. Next, scope it to the playground RG:

```bash
az deployment sub create \
  --location japaneast \
  --template-file playground-rbac.bicep \
  --parameters playground-rbac.bicepparam
```

## 2. Data-plane operations (the `aca` CLI)

Separate from ARM (control plane), you need the dedicated `aca` CLI for data-plane operations.

```bash
curl -fsSL https://aka.ms/aca-cli-install | sh

aca config set -s <subscriptionId> -g rg-blog-sandbox-host --region japaneast
aca config sandbox set --group sbg-blog-verify
aca doctor
```

The public `azure-dev` image (comes with az/gh/python/node/azd/docker) needs no build step and works right away.

```bash
aca sandbox create --disk azure-dev --label name=blog-verify-01
```

If you also need terraform/helm/kubectl, build a custom disk image from `docker/Dockerfile.verify-image` (see `scripts/02-build-and-push-image.sh`).

## 3. Apply the egress policy

```bash
aca sandbox egress apply -l name=blog-verify-01 --file egress-policy.yaml
```

Requests to `management.azure.com` get a managed-identity token injected automatically (`Transform`); GitHub/Terraform Registry/PyPI etc. are allow-listed (`Allow`); everything else is denied by default (`403` + an `x-deny-reason` header).

## 4. Separate the harness's own credentials (dedicated SP)

The identity Claude Code (or any other AI agent) uses to operate this sandbox is a dedicated service principal, not your personal account.

```bash
az ad app create --display-name "sp-aca-sandbox-harness"
az ad sp create --id <appId>

# Keep appId, tenantId, and the secret in one file, using the env var names
# DefaultAzureCredential picks up (AZURE_CLIENT_ID/AZURE_TENANT_ID/AZURE_CLIENT_SECRET)
END_DATE=$(date -d '+180 days' +%Y-%m-%d)
cat > ~/.aca-sandbox.env << EOF
AZURE_CLIENT_ID=<appId>
AZURE_TENANT_ID=<tenantId>
EOF
az ad app credential reset --id <appId> --display-name aca-harness --end-date "$END_DATE" \
  --query password -o tsv | sed 's/^/AZURE_CLIENT_SECRET=/' >> ~/.aca-sandbox.env
chmod 600 ~/.aca-sandbox.env

# Deploy the custom role first (subscription scope)
az deployment sub create \
  --location japaneast \
  --template-file harness-custom-role.bicep

# Then the role assignment (scoped to this one sandbox group)
az deployment group create \
  --resource-group rg-blog-sandbox-host \
  --template-file harness-sp-rbac.bicep \
  --parameters harness-sp-rbac.bicepparam
```

Day-to-day, log in as this SP. Authenticating from the env vars alone doesn't work yet with `aca` (as of 1.0.0-preview.5) — you still need to pass them to `az login`:

```bash
set -a; source ~/.aca-sandbox.env; set +a
az login --service-principal -u "$AZURE_CLIENT_ID" -p "$AZURE_CLIENT_SECRET" --tenant "$AZURE_TENANT_ID"
```

**We don't use the built-in `Container Apps SandboxGroup Data Owner` role.** Its `DataActions` are wildcards (`Microsoft.App/sandboxGroups/*/read`, etc.), and testing confirmed it also permits rewriting the egress policy and secrets (`aca sandbox egress apply` succeeds). That would let the agent itself loosen its own egress allow-list or overwrite injected secrets.

`az provider operation show --namespace Microsoft.App` shows that `sandboxGroups/sandboxes/*` (create/delete/exec/shell/stop/resume) and `sandboxGroups/egressPolicies/*` / `sandboxGroups/secrets/*` are separate dataActions. `harness-custom-role.bicep` defines a custom role, `ACA Sandbox Harness Operator`, that allows only the former, and we assign that instead of the built-in role.

```bash
# Verified on a real sandbox: day-to-day ops work, egress/secrets writes are rejected
aca sandbox exec -l name=blog-verify-01 -c "echo ok"                        # → succeeds
aca sandbox egress apply -l name=blog-verify-01 --file egress-policy.yaml   # → 403 Forbidden
aca sandboxgroup secret set --name test --key TEST --value dummy           # → 403 Forbidden
```

**Gotcha 1**: Neither the built-in `Data Owner` role nor the custom role includes the ARM `Actions` permission that lets you read "does this sandbox group exist?". We solved it by adding the built-in `Reader` role on the same single resource.

**Gotcha 2**: `aca doctor` appears to check the role by its literal name string rather than its actual permissions, so swapping in a custom role produces a false "role missing" failure. The actual operations (`aca sandbox exec`, etc.) still work correctly.

### The running cost of this hard lock

This custom role means a bit of extra work every time you verify a new Azure service. When we actually tried Blob Storage, traffic to the storage account got a 403 from egress, and a human (me) had to add the host to the allow-list and reapply with `aca sandbox egress apply`. Letting the agent manage egress itself would remove that friction, but it would recreate exactly the hole we found dangerous about the built-in `Data Owner` role: the agent could loosen its own egress allow-list and add a Transform rule that redirects its already-injected credentials to a host it controls.

We can still cut the friction without removing the gate: the human-side steps are now [scripts/add-egress-host.sh](https://github.com/katakura/aca-sandbox-harness/blob/main/scripts/add-egress-host.sh) (one command to temporarily allow a host) and [scripts/reset-egress.sh](https://github.com/katakura/aca-sandbox-harness/blob/main/scripts/reset-egress.sh) (reapply the `egress-policy.yaml` baseline). The approval step stays; only the actual effort shrinks.

That said, if you don't need this level of rigor, just using the built-in `Container Apps SandboxGroup Data Owner` role and relying on CLAUDE.md-style instructions for the agent's self-restraint is a perfectly reasonable choice too — that's probably exactly what the built-in role is meant for (get started quickly, nobody else touches it). We built the custom role because this is for writing a blog post, where the point is deliberately hunting for holes for the sake of accuracy.

## What we learned hands-on (including gaps vs. the docs)

- `properties.defaultCpu` etc. from the quickstart docs now deploy cleanly post-GA (the type-mismatch / required-`request` errors are gone)
- Egress policy, secrets, and disk-image management are outside ARM (Bicep)'s reach — they're data-plane work done via the `aca` CLI/SDK/Sandboxes portal
- A plain, unauthenticated `curl` to `management.azure.com` — no `az login` at all — gets a Bearer token injected automatically by the `Transform` rule. Running the identical command outside the sandbox (on a regular Linux box) correctly returns `AuthenticationFailed`
- Egress denials return `403` with an `x-deny-reason` header naming the host/method that was blocked; `Server: Kestrel` reveals the egress proxy is an ASP.NET Core app
- `aca sandboxgroup disk list-public` lists, besides `ubuntu`: `azure-dev` (az/gh/python/node/azd/docker preinstalled), `claude` (Claude Code 2.1.308 preinstalled), `copilot`, and others
- `aca sandboxgroup credential create --type anthropic-claude / github-copilot` already has credential management built in for Claude Code and Copilot CLI

## What we found in the portal (unverified, just a look around)

The sandbox detail page (`sandboxes.azure.com/sandbox-groups/<sub>/<rg>/<group>/sandboxes/<id>`) has a bash tab (an in-browser terminal), a Network Audit panel (a live Allow/Deny log), Log Stream, Processes, Files, and Volumes panels. The Egress Policy editor is tucked away in the "..." menu, top right; Transform rules' raw PAT values are pasted into a `Value` field there.

> [!WARNING]
> Never screenshot or share that screen after pasting a PAT (the `Value` field shows it in plaintext).

The sandbox creation wizard also has a preconfigured "Claude CLI Sandbox" template, where you can paste an Anthropic API key directly into the "Claude Access" field at creation time (4 cores / 8GB memory / 10GB disk).

![The Create Claude Sandbox wizard, showing the experimental evaluation template description, the Claude Access API key field, and MCP connector settings](images/claude-sandbox-wizard.png)

## Unverified / future work

- Actually running Copilot CLI's / Claude Code's "YOLO mode" inside a sandbox
- Actually logging in Claude Code with `aca sandboxgroup credential create --type anthropic-claude`
- Switching the GitHub PAT over to an egress Transform rule (`secretRef`)
- The MCP-server-connection / AOAI-access pattern found via `aca sandboxgroup connector` / `aca sandbox create --connection-id`
- Egress controls, snapshots, VNet integration, BYO storage
- Pricing (the per-second rate for a running sandbox isn't published yet)

## References

- [Azure Container Apps Sandboxes now generally available](https://techcommunity.microsoft.com/blog/appsonazureblog/azure-container-apps-sandboxes-now-generally-available/4559125)
- [What's new in Azure Container Apps at Ignite'26](https://techcommunity.microsoft.com/blog/appsonazureblog/whats-new-in-azure-container-apps-at-ignite26/4573042)
- [Azure Container Apps Sandboxes overview (Learn)](https://learn.microsoft.com/azure/container-apps/sandboxes-overview)
- [Egress policies and network controls for Azure Container Apps Sandboxes](https://learn.microsoft.com/azure/container-apps/sandboxes-egress-policies)
- [Official sample repository](https://github.com/azure-samples/azure-container-apps-sandboxes)
