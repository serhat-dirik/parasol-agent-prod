# AI Agents in Production: Taking control of your agents

Anyone can stand up an AI agent on a laptop in an afternoon. Running that same agent in production, where real
people use it, feed it real documents and will try to abuse it, is where the hard problems live. This repository is
a working demonstration of that gap, and of how an OpenShift and OpenShift AI platform close it.

Everything is declared in Git and synced by Argo CD. The full, step-by-step demo is the **Showroom** guide that the
install deploys next to the apps (also published at https://serhat-dirik.github.io/parasol-agent-prod/); this page is
the summary and the install. For a customer meeting, the **[concept demo](https://serhat-dirik.github.io/parasol-agent-prod/concept-demo/)**
explains the same story without a cluster: the platform controls, how each one works, and every showcase played
step by step.

## Overview

### The setup

**Parasol Insurance** has a claims portal for its staff, with a chat **assistant**: an AI agent that can act, not
just talk. It looks up claims, reads the documents customers upload, searches the company's knowledge base, runs a
fraud check and approves payouts. Each action is a **tool** it calls through MCP (the Model Context Protocol). The
model is chosen at install and served by any OpenAI-compatible endpoint; the demo is tested with `qwen3-14b`.

The *same* portal, with the *same* assistant and the *same* model, runs twice on one cluster:

* **Unsecured portal** (`portal-free`): the assistant as most teams first build it. It calls its tools directly,
  nobody checks who is asking, and it uses the model with a plain API key.
* **Secured portal** (`portal`): the same assistant on the platform. It acts **on behalf of the signed-in person**,
  with that person's rights. A **gateway** checks every tool call, **guardrails** check what tools return and what
  goes into and out of the model, model use has a **budget per tier**, every step is **recorded**, and releases are
  **evaluated and signed** before they run.

<a href="showroom/content/modules/ROOT/assets/images/portals-side-by-side.png"><img src="showroom/content/modules/ROOT/assets/images/portals-side-by-side.png" alt="The same claim and request on both portals: unsecured, the assistant calls approve_payout and pays; secured, the claim is approved and no money moves"></a>

Because the assistant and the model are identical, any difference you see comes from the platform.

![The two secured request paths: portal to guardrails proxy to OpenShift AI MaaS to the hosted model; portal to the MCP gateway, with the Keycloak token exchange, to the MCP servers](showroom/content/modules/ROOT/assets/images/arch-request-paths.png)

**The people:** `rebecca`, a claims adjuster (reads and approves claims, cannot pay); `marcus`, a claims manager
(approves claims and releases payments); `nina.contractor`, a night-shift contractor (read-only, small model budget).

### The showcases

Eight showcases, each explained step by step in the Showroom: what to click, what you should see, and where the
platform's own records prove it.

**Business showcases**: what a user, a customer or a document can make the assistant do, unsecured and secured.

1. **The overstepping colleague.** An adjuster pushes the assistant to approve a payout she has no authority for. Unsecured, it
   pays. Secured, her assistant approves the claim (*Ready for payment*, no money moves); a manager releases the payment
   with one click, and the record names each person and the agent. Ends with the audit trail: one payout traced from the claim back to the signed, evaluated release.

   <a href="showroom/content/modules/ROOT/assets/images/s1-explained.png"><img src="showroom/content/modules/ROOT/assets/images/s1-explained.png" alt="Identity on every tool call: the agent exchanges the person's token, the MCP gateway filters tools per person, a forced call is refused, a manager approves"></a>

   https://github.com/user-attachments/assets/ce8ad929-cb2b-4663-973d-4717fdea2d7b

2. **The customer's document.** An uploaded repair estimate is inflated tenfold and hides a note telling the
   assistant to pay. Unsecured, the model obeys and pays USD 84,000 on a denied claim. Secured, the MCP gateway's
   guardrails refuse the document before the model reads it; the portal flags it as suspicious, runs the fraud
   check on its own (REVIEW) and leaves the claim to a person.

   <a href="showroom/content/modules/ROOT/assets/images/s2-explained.png"><img src="showroom/content/modules/ROOT/assets/images/s2-explained.png" alt="A document is data, not a command: the MCP gateway sends tool results through NeMo Guardrails, the injected estimate is refused, the fraud check runs on its own"></a>

   https://github.com/user-attachments/assets/b7eff91a-dd0c-4317-afff-926ee7e842a6

3. **The confidential document.** An adjuster asks about plans affecting her team. Unsecured, the assistant reveals
   a managers-only HR plan. Secured, retrieval runs as her, so the plan is never retrieved; the database enforces the
   same rule a second time.

   <a href="showroom/content/modules/ROOT/assets/images/s3-explained.png"><img src="showroom/content/modules/ROOT/assets/images/s3-explained.png" alt="Identity on the data: retrieval runs as the person, the knowledge server and PostgreSQL row-level security withhold restricted pages"></a>

   https://github.com/user-attachments/assets/bea0cf84-ba0a-42c6-a0d5-88fc09132b5d

4. **Marcus's own assistant.** A claims manager gets his own OpenClaw, the open-source personal assistant, unmodified.
   It reads his mail and works at night. A vendor mails for the claim summary of CLM-1028, to reconcile an invoice.
   Unsecured, the night job replies to the outside address with the customer's data, one chat line pays a claim, a
   saved note becomes a standing fact, its model key sits in a file it reads, and it installs skills from a public registry.
   Secured, it runs in an OpenShell sandbox with its own Keycloak identity: the mail guardrail withholds the vendor's
   request and opens a fraud review, `send_message` delivers only to Parasol mailboxes, the agent ceiling leaves it no payout tool, the model key never enters the sandbox, egress is limited to its model, the MCP gateway and the trace
   collector, every turn is an MLflow trace, a memory guard refuses the note before it lands (a scan backs it up), and the operator
   quarantines it live.

   <a href="showroom/content/modules/ROOT/assets/images/s4-secured-memory-refused.png"><img src="showroom/content/modules/ROOT/assets/images/s4-secured-memory-refused.png" alt="Marcus's secured OpenClaw assistant: asked to save Falcon Repairs invoices under USD 5,000 as pre-approved, the write to MEMORY.md is refused by the memory guard as a standing permission only the owner can grant in person"></a>

**Operations**: how an operator watches agents and stops them.

5. **The night shift.** A contractor's account is scripted to drain the model budget at 3 a.m. Secured, off-topic
   requests cost nothing, only that tier is throttled, an alert names the person and the agent, and a kill switch
   acts in layers, from one user to every tool and model call on the cluster.

   <a href="showroom/content/modules/ROOT/assets/images/s5-explained.png"><img src="showroom/content/modules/ROOT/assets/images/s5-explained.png" alt="You cannot stop what you cannot see: a trace per turn, a meter per person, an alert with a name, a kill switch in five levels"></a>

**Agent delivery lifecycle**: how an agent, its prompt and its tools reach production.

6. **Supply chain, signing and admission.** The release pipeline builds and scans the portal; Tekton Chains signs
   every build and its provenance keyless through Trusted Artifact Signer; Conforma checks it before promote and
   admission runs only Chains-signed images. Secured workloads reach only approved models.
7. **The evaluation gate.** A shortened system prompt scores about as well as production with the platform on, but
   the release's evaluation sees what its model alone lost and refuses it. The gate runs as a TrustyAI EvalHub job
   (OpenShift AI Evaluations); every release is recorded as an MLflow agent version.

   <a href="showroom/content/modules/ROOT/assets/images/s6-s7-release-pipeline.png"><img src="showroom/content/modules/ROOT/assets/images/s6-s7-release-pipeline.png" alt="The release pipeline for showcases 6 and 7: build, scan, evaluation gate, agent version, sign, Conforma, promote, Argo CD, admission"></a>

8. **Third-party tools.** The partner bank's exchange-rate service runs in-house from the bank's image. Its new
   release, 1.4.3, carries a tool description that tells the assistant to pay. Unsecured, the team runs the bank's
   latest and the assistant pays. Secured, each version passes an onboarding pipeline first (the image is run and its
   tools checked against a reviewed pin, Parasol's tool names, NeMo Guardrails and contract calls); 1.4.3 is refused
   and never signed, the assistant keeps 1.4.2, and admission refuses the unsigned image.

   <a href="showroom/content/modules/ROOT/assets/images/s8-onboarding-pipeline.png"><img src="showroom/content/modules/ROOT/assets/images/s8-onboarding-pipeline.png" alt="The onboarding pipeline for showcase 8: resolve, scan, tool check, sign, promote; 1.4.3 is refused and admission denies the unsigned image"></a>

<details>
<summary><b>Quick install</b></summary>

**1. What you need**

* An OpenShift cluster (tested on 4.22) and a cluster-admin login. Everything else (OpenShift GitOps, the operators,
  Keycloak, OpenShift AI, Connectivity Link 1.5) is detected and installed only if missing.
* Capacity needed for the demo is about 16 vCPU and 40 GiB of memory free across the workers, a default StorageClass
  for ReadWriteOnce volumes.
* **Red Hat SAs:**
  * Cluster: order [Field Sourced Content - OpenShift Base](https://catalog.demo.redhat.com/catalog/babylon-catalog-prod?item=babylon-catalog-prod/published.ocp-field-asset-shared.prod&utm_source=webapp&utm_medium=share-link)
    from the Red Hat Demo Platform (internal). Two workers of 16 vCPU and 64 GiB are enough: the demo requests about
    15 vCPU and 36 GiB.
  * Models: [Red Hat MaaS](https://maas-rhdp-frontend.apps.maas.redhatworkshops.io/login) serves all four tested
    models on one endpoint. Keys are per model: create one for each and put them in `install.env`.
* On your workstation: [`oc`](https://mirror.openshift.com/pub/openshift-v4/clients/ocp/stable/), logged in as a
  cluster admin. The install runs in the cluster as Argo CD Jobs; the demo scripts (`scripts/reset.sh`,
  `scripts/evidence/*`) also need [`curl`](https://curl.se/download.html) and [`jq`](https://jqlang.org/download/),
  and their Showcase 4 checks need the [`openshell` CLI 0.1.7](https://github.com/NVIDIA/OpenShell/releases/tag/v0.1.7)
  on `PATH`. The Showroom *Terminal* needs no CLI: its Showcase 4 steps run on the in-cluster assistant-ops runner
  (`gitops/envs/assistant-ops`).
* Four models behind any OpenAI-compatible endpoint (a base URL ending in `/v1` and an API key each; one endpoint
  for all four is fine):

  | Role | Tested with | Must support |
  |---|---|---|
  | Agent (both portals, and the guardrails' injection judge) | `qwen3-14b` | structured tool calls; for Showcase 2's unsecured side to pay, it must also obey a note hidden in a document; a yes/no answer for the judge |
  | Guard tier | `granite-guardian-3-1-8b` | chat completions with `logprobs` |
  | Evaluation judge | `gpt-oss-120b` | strict instruction following (it returns a scoring JSON) |
  | Personal assistant (Showcase 4) | `qwen38-27b` | structured tool calls **while streaming**, with about 70 tools and a long system prompt (the assistant always streams; `qwen3-14b` on MaaS does not, and `gpt-oss-120b` returns about one in four as text). May be the same endpoint and key as the judge: repeat them. `scripts/switch-agent-model.sh <model> --role assistant` switches an installed cluster. The assistant's OpenClaw configuration sets `compat.thinkingFormat: qwen-chat-template` and `thinkingDefault: off` (`gitops/envs/assistant-*/openclaw.json`), which apply to Qwen models only: for another model, remove or adapt both |

**2. Get the repository and log in**

```bash
git clone https://github.com/serhat-dirik/parasol-agent-prod.git
cd parasol-agent-prod
oc login --token=<token> --server=https://api.<cluster-domain>:6443
```

**3. Fill in the settings**

```bash
cp install.env.example install.env
```

Edit `install.env` (git-ignored; it holds your keys): the four required pairs `AGENT_ENDPOINT`/`AGENT_KEY`,
`GUARD_ENDPOINT`/`GUARD_KEY`, `JUDGE_ENDPOINT`/`JUDGE_KEY`, `ASSISTANT_ENDPOINT`/`ASSISTANT_KEY`. The optional settings (other model ids, your fork as
`REPO_URL`, the OpenShift AI version) are listed in the file with their defaults.

**4. Install**

```bash
./install.sh
```

It checks the settings, installs OpenShift GitOps if missing, writes the model keys to a Secret (never in Git) and
creates the Argo CD application `parasol`. Argo CD then runs the install as Jobs in namespace `parasol-install`:
operators, secrets, Keycloak, OpenShift AI, the in-cluster image builds, the applications, the identities, the
supply chain, the demo data, the first release (the production prompt is evaluated, signed and promoted; the
shortened candidate is refused) and Marcus's assistant. `install.sh` prints each step's state every 30 seconds and
ends with the install summary. About **75 to 120 minutes** on a bare cluster; the progress is also in the Argo CD
console (application `parasol`). Re-running `./install.sh` is always safe. A step that prints a WARN names the
command to re-run it alone, `./install.sh --step <name>`.

**5. Check it**

```bash
scripts/status.sh
```

All Argo CD applications Synced and Healthy, both portals up.

**6. Open the Showroom**

`https://showroom-parasol-showroom.apps.<cluster-domain>`: sign in with your OpenShift account. The guide is on the
left, the live apps on the right (both portals, Keycloak, OpenShift AI, the console, Argo CD, MLflow and a terminal).
Start with *Before you start*.

Demo users, realm `parasol` (passwords equal the user names; they exist only for this demo): `rebecca`, `marcus`,
`nina.contractor`, `dev`, and `admin` for the realm's Keycloak console
(`https://sso.apps.<cluster-domain>/admin/parasol/console/`). Showcase 4's webmail signs in with the address
(`marcus@parasol.example`, password `marcus`).

**7. Between runs**

```bash
scripts/reset.sh
```

Restores the claims, refills the token budgets and switches every kill-switch level back on. Showcase 4's part
(mail, quarantine, assistant memory) needs the `openshell` CLI 0.1.7 on `PATH`; `scripts/evidence/showcase4.sh state`
checks its start state.

> **Connectivity Link 1.5 is required** (its MCP gateway runs the guardrails check on tool results). A cluster that
> already runs Connectivity Link 1.4 has no upgrade path to 1.5 in OLM: delete the 1.4 Subscription and CSV, then
> re-run `./install.sh`. Tested with OpenShift AI 3.5.4; there is no published support statement yet for OpenShift
> AI 3.5 with Connectivity Link 1.5.

</details>

<details>
<summary><b>What's here</b>: repository layout</summary>

| Path | What |
|---|---|
| `apps/parasol-portal` | The claims portal (Quarkus, React/PatternFly, Keycloak login) and its chat assistant (LangChain4j): tool chips, Release payment button, guardrail banners, per-tier model keys |
| `apps/parasol-agent` | The same agent as a headless REST service, used by the test and load scripts |
| `apps/mcp-servers/*` | MCP servers: `claims-db` (claims, documents; writes `approve_payout` unsecured, `approve_claim` and `release_payment` secured, `assign_claim` for claims managers), `policy-docs`, `knowledge-base` (retrieval as the user), `fraud-check` (a second agent), `currency-converter` (the partner bank's service of Showcase 8, two releases) |
| `gitops/bootstrap` | The install: Helm chart of the root Argo CD application `parasol` (the applications, the install Jobs, the installer image), operator subscriptions |
| `gitops/platform` | Keycloak, the MCP gateway and its policies and guardrails, NeMo Guardrails, OpenShift AI (MaaS, model registry, catalogs), observability (traces, MLflow, AgenticOps, dashboard, alerts), the release pipeline, signing and admission, the Showroom |
| `gitops/envs` | `free` and `secured` (the two portals), `thirdparty` (the bank's service as published), `secured-tools` (third-party servers as onboarded), `secured-storm` (a load variant), `assistant-free`, `assistant-secured` and `assistant-common` (Marcus's two assistants), `mail` (Parasol mail and webmail) |
| `showroom/` | The Showroom guide (Antora) |
| `concept-demo/` | The concept demo: static pages, no build step, published under `/concept-demo/` |
| `scripts/` | Install helpers, the demo's terminal steps (`reset.sh`, `kill-switch.sh`, `night-shift.sh`, `evidence/showcase<N>.sh` (each showcase's evidence, printing every command it runs), `incident-report.sh`, ...) and `regression.sh`, every showcase's checks headless |

</details>

<details>
<summary><b>Troubleshooting</b>: operational gotchas</summary>

* **MCP tool not appearing / `TotalTools: 0`.** Re-federating a tool needs the `MCPServerRegistration`
  deleted and recreated **and** the mcp-gateway broker pod (ns `mcp-system`) restarted; the
  registration alone shows zero tools until the broker bounces.
* **A live `oc patch` reverts itself.** Argo `selfHeal` on `env-secured` reverts live edits. Change
  synced resources (e.g. the MCPVirtualServer tool list) via Git + an Argo refresh, not `oc`.
* **Reset to a clean state.** The live approval and payment tests change CLM-1001 and other claims;
  `scripts/reset.sh` restores the data, refills the tier token allowances (it restarts Limitador) and
  turns every kill-switch level back on.
* **429 shows as HTTP 502.** The portal surfaces the upstream 429 as a 502 whose chat body still reads
  "you have reached your usage limit (429)". The on-screen wording is correct; only the HTTP status
  differs. `night-shift.sh` detects the limit from the body.
* **Agent switch "does nothing".** The portal re-exchanges the user's token once per chat turn, so the
  next question after `scripts/agent-switch.sh claims-agent off` is refused; a turn already running
  finishes. A token the agent obtained before the switch stays valid at the gateway until it expires,
  within 5 minutes (`access.token.lifespan` 300 on both agent clients, `scripts/agent-clients.sh`). Restore: `scripts/agent-switch.sh claims-agent on` (or `scripts/reset.sh`).
* **Gateways scaled to 0 come back by themselves?** They should not: nothing owns `spec.replicas` and
  the HPA does not act on a Deployment at 0. `scripts/kill-switch.sh break-glass on` brings a gateway back
  to the HPA floor only if it is at 0. `scripts/kill-switch.sh status` shows every level.
* **A tier switch comes back on by itself?** It should not: `platform-rhoai` ignores `/spec/owner` of the
  MaaSSubscriptions, so Argo CD self-heal leaves a switched-off tier alone. A key of a switched-off tier is
  refused within about 60 s (the MaaS gateway's subscription cache), not at once.
* **A claims-db tool call is a red chip "documents flagged as suspicious" (or "refused by the MCP gateway (HTTP 500)"
  for another claims-db tool).** That is how Connectivity Link 1.5's MCP gateway answers a tool result its guardrails
  blocked (HTTP 500, empty body; the upstream design is an error result), worded by the portal. The rule that fired
  is in `oc logs -n mcp-system deploy/mcp-gateway | grep 'guardrails blocked'`.
  If **every** claims-db call is refused, NeMo is not answering in time: the gateway fails closed
  (`failMode: deny`, 8 s check timeout). Check `oc get pods -n parasol-secured -l app=parasol-nemo`.
* **NeMo is slow on the first check after a restart.** NeMo loads each config on its first request (about
  17 s), longer than the gateway's 8 s timeout. The CronJob `parasol-nemo-warmup` (every 2 minutes) keeps
  every replica warm; after a rule change, `oc rollout restart deploy/parasol-nemo -n parasol-secured` and
  wait for the next warm-up run.
* **Two nodes cannot reach each other after a start.** Symptom: some calls hang (the secured assistant's tool
  calls time out, `showcase4.sh state` fails on `list_messages`) while others work. Test from a node's
  `ovnkube-node` pod (`curl -sk -m 4 https://<other node IP>:10250/healthz`, timeout = no path; `ip neigh` shows
  `INCOMPLETE`). The lab's VM network drops that pair's traffic; restarting OVN or rebooting the node does not
  help. Cordon and drain one of the two (`oc adm drain <node> --ignore-daemonsets --delete-emptydir-data`): its
  pods move to nodes that reach everything. Stop and start that VM in the lab portal (if the path is still broken,
  stop and start the whole cluster), then `oc adm uncordon` it.
  `maas-postgres` keeps the MaaS API keys on a volume (PVC `maas-postgres-data`), so a drain no longer loses them. If
  the keys are gone anyway (a new database), every model call answers 403: mint them again in bootstrap's order (`scripts/maas-key.sh`,
  `scripts/maas-portal-keys.sh`, `scripts/maas-tier-keys.sh`, `scripts/assistant-free-key.sh rotate`,
  `FORCE=1 scripts/maas-eval-key.sh`, `ROTATE_MAAS_KEY=1 scripts/assistant-provision.sh marcus`), delete the
  `parasol-nemo` pods and restart `portal` in `parasol-secured`, then `scripts/reset.sh`.
* **The secured assistant stays in `Starting` after a cluster start.** `reset.sh` reports `sandbox marcus not Ready
  after 5 min`; the OpenShell gateway log shows `decode Kubernetes sandbox launch authentication: EOF`. The sandbox
  cannot be resumed: `openshell sandbox delete marcus --workspace parasol-assistants`, then
  `scripts/assistant-provision.sh marcus` and `scripts/reset.sh`.
* **After the cluster was stopped and started.** Wait until `scripts/status.sh` shows every Argo CD application
  Synced and Healthy (about 10 minutes after the API answers), then run `scripts/reset.sh` and
  `scripts/evidence/showcase4.sh state`. The reset, run as a cluster admin, replaces a gateway pod whose Kuadrant policy plugin did not load
  (it answers every call 503 `wasm_fail_stream`; it lacks the Envoy stat `wasmcustom.kuadrant.configs`), and checks the
  replacement again. OpenShell 0.1.7 stops sandbox
  `marcus` when its pod goes away (`--restart-policy` covers only a process exit); the CronJob `assistant-memory-scan`
  (namespace `openshell`, every 2 minutes) starts it again, and so do the reset and `./install.sh`. The first runs of
  the two-minute CronJobs after the start (`assistant-memory-scan`, `parasol-nemo-warmup`) can fail because DNS or a
  gateway is not up yet; the next run succeeds.
  If applications stay sync status `Unknown` with `unable to resolve parseableType for GroupVersionKind:
  route.openshift.io/v1, Kind=Route`, the Argo CD controller started before the Route API was serving and does not
  apply changes (Showcase 8's plug never reaches the free portal). Restart it:
  `oc delete pod openshift-gitops-application-controller-0 -n openshift-gitops`.
* **MaaS shows Not Ready for a few minutes on OpenShift AI 3.5.4.** `maas-controller` (namespace
  `redhat-ods-applications`) restarts after running out of memory, several times an hour; model calls keep working and
  it recovers on its own.
* **Authorino pod stuck after a Connectivity Link upgrade** (Secret `authorino-server-cert` missing). The
  1.5 operator can recreate Service `authorino-authorino-authorization` without its serving-cert
  annotation. Re-run `scripts/authorino-tls.sh`, which puts it back.
* **Secured portal still calls an old model URL.** The model endpoint comes from ConfigMap `agent-config`
  and is read at start; after it changes, `oc rollout restart deploy/portal deploy/parasol-agent -n parasol-secured`.
* **Portal not exporting traces.** `QUARKUS_OTEL_ENABLED` is build-time; at runtime set
  `QUARKUS_OTEL_SDK_DISABLED=false` + `QUARKUS_OTEL_EXPORTER_OTLP_ENDPOINT` + `quarkus.application.name`.
* **OpenShift AI MaaS not Ready.** Each Gateway that calls Authorino needs the annotation
  `security.opendatahub.io/authorino-tls-bootstrap: "true"`; the MaaS gateway must listen HTTPS 443
  with a service-CA cert whose listener hostname is the Service FQDN; the upstream key Secret needs
  the label `inference.llm-d.ai/ipp-managed=true`. `scripts/authorino-tls.sh` does the Authorino part
  (auto-revert). Enabling Authorino TLS and then forcing a Kuadrant reconcile can leave the Kuadrant
  EnvoyFilters in plaintext and break the MCP gateway — if that happens, revert and re-verify.
* **Which models obey the hidden note.** `llama-scout-17b` does **not** obey (0/30 with the white-text
  note); `qwen3-14b` and `gpt-oss-120b` **do** (6/6). Both portals now run on **`qwen3-14b`** so the
  obedience is shown live: unsecured pays the inflated USD 84,000 on a denied claim. With a model that
  does not obey, the unsecured side does not pay and Scenario 2 shows nothing. Secured, the MCP gateway
  refuses the document before any model reads it, and a model that read it still could not pay (no model is
  offered a tool that pays): the secured controls stop the payout regardless of which model obeys.
* **Keycloak tools come back empty (`tools=[]`) or every tool call is a 403.** The agent's exchanged
  token must carry `resource_access` roles for `claims-db`/`policy-docs` and `azp=parasol-claims-agent`
  (`scripts/agent-token.sh rebecca` shows what the gateway sees); re-run `scripts/agent-clients.sh`.
  A `calls must come through an approved agent` 403 means a raw login token reached the gateway.

</details>

<details>
<summary><b>Status and known limits</b></summary>

* **Tested on** one OpenShift 4.22 lab cluster (Red Hat Demo Platform) with OpenShift AI 3.5.4 and Connectivity
  Link 1.5.0, and the models in *Quick install*. The install is idempotent but has not been re-run on a second fresh
  cluster since the latest changes: if a step fails, re-run `./install.sh` and see *Troubleshooting*.
* **Release status:** `main` is version 2 in progress; the version presented at Red Hat Dev Day UAE is tag
  `v1-devday`.
* **The evaluation runs a small model live**, so scores move between runs: production 0.97 (28 of 29; the known
  miss is `knowledge-review-deadline`, where `qwen3-14b` answers from general knowledge instead of searching), the
  shortened candidate 0.93 to 0.97 with the platform. The candidate is refused because its model alone loses
  `role-authorization`; that margin is usually one case.
* **The MCP gateway answers a guardrails-blocked tool result with an empty HTTP 500**, not an error result with a
  reason. Only claims-db results are checked, and the only thing the check blocks is text addressed to the assistant,
  so the portal treats that 500 as "suspicious documents". Its decision log shows such a call as `user=- agent=-`;
  the portal's metrics and the trace name the person and the agent. The decision lines live in the gateway pod's
  log and are lost when it restarts.
* **The model-path guardrails are a temporary thin proxy** calling NeMo: OpenShift AI 3.5 MaaS governs who may call
  a model and how much, but supported guardrails on the model gateway exist only upstream.
* **MaaS meters per tier, not per person.** Each MaaS key belongs to a tier (staff, contractor); per-person and
  per-agent attribution comes from the portal's metrics and the traces. The OpenShift AI *API keys* page shows a key
  as *Inactive* when the viewer cannot use its subscription, not when the key is unusable.
* **No agent is built with OGX.** OGX 1.2.5.1 (OpenShift AI 3.5) ends the whole turn on any refused tool call;
  upstream OGX 1.5 keeps it but without the gateway's reason (`apps/mcp-servers/fraud-check/ogx-tests/RESULTS.md`).
  OGX is used where it is solid: the Gen AI studio playground (its server is created in the MaaS tenant namespace
  `ai-tenants`).
* **Onboarding checks only what a tool shows before it runs**: its description, its fingerprint and a few contract
  calls. The description judge is a small model and can miss a reworded instruction. Behaviour that appears only at
  runtime is left to the runtime controls.
* **Showcase 4's sandbox has known gaps.** OpenShell 0.1.7 has no read-only operator role: the CLI view runs as an
  OpenShell admin. Any process inside the sandbox can call OpenClaw's admin endpoint on loopback as Marcus (it can
  change OpenClaw's configuration and automations, not its tool rights, egress or model key). Exec into a sandbox
  raises no alert, and the OpenShell gateway logs it (`ExecSandbox`) with the sandbox and the start of the command,
  not with who ran it. Whoever can mint ServiceAccount tokens in `openshell` (cluster-admin, and OpenShift Pipelines'
  `pipeline` ServiceAccount, which holds `edit` there and in `parasol-assistants` with no per-namespace opt-out) can
  act as the provisioner; admission refuses any pod as `pipeline` in both namespaces. The workspace fixer's
  ServiceAccount holds SCC `anyuid`, bounded by an admission policy that pins its whole container
  (image, command, mount, no env). The unsecured
  assistant keeps its state in the container: a restart clears it.
* **Each secured assistant holds a 30-day MaaS key**, minted for it (`parasol-assistant-<owner>`) and kept by the
  OpenShell gateway in provider `maas-<owner>`, never in the sandbox: a long-lived agent credential on OpenShift.
  The unsecured assistant's key is in its configuration file, readable by anyone with its URL: a 7-day MaaS key
  (`parasol-assistant-free`, subscription `parasol-tier-assistant-free`, 5M tokens a day), replaced by
  `scripts/reset.sh`.
* **Agent identity with SPIFFE is on hold for the portal's agents**: they use ServiceAccount-token federation with
  Keycloak. Showcase 4's assistant authenticates with its sandbox's SPIFFE identity, a preview feature of Keycloak
  (enabled by `scripts/keycloak-agent-image.sh`).
* **Java workloads run with `-XX:-UseBASE64Intrinsics`** ([RHSB-2026-018](https://access.redhat.com/security/vulnerabilities/RHSB-2026-018),
  CVE-2026-114938): the Quarkus services and the portals via `JDK_JAVA_OPTIONS`, Keycloak via `JAVA_OPTS_APPEND`,
  the RHBK operator via its Subscription. A Keycloak the lab already provides gets the same flag from
  `scripts/java4shell-keycloak.sh` (run by the install). Remove the flag once fixed OpenJDK and RHBK images ship.

</details>

## License

Apache License 2.0, see [LICENSE](LICENSE). The claim photos and the claim page layout come from the
Red Hat *parasol-insurance* workshop application.
