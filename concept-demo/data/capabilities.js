/* The platform controls around an agent.
   Each control has two parts:
   - the platform: why agents need it, what the platform does, the Red Hat technology and its documentation
   - demo: how the same control is built and seen in the demo (snippets come from the manifests under gitops/)
   Status is shown only where Red Hat states it: GA, Technology Preview or Developer Preview. */
window.DEMO.capabilities = [
  { n: 1, icon: 'shield', name: 'Isolation', short: 'Limit what a wrong decision can reach',
    map: ['boundary', 'agent'], showcases: [1, 2, 3, 4, 5, 6, 7, 8],
    why: 'You cannot review every decision an agent will make. So you limit what a wrong decision can reach. An agent does not need a namespace of its own. Several agents can share one. The limits are set on each agent, in layers.',
    does: [
      'Network: an agent talks to the platform gateways and to nothing else.',
      'Admission: only approved images run, started only by approved controllers.',
      'Kubernetes API: the agent has no rights on it, and holds no token for it.',
      'Kernel: a sandbox, or a small virtual machine for each agent, when the risk asks for it.',
      'Resources: quotas and limits, so one agent cannot take the cluster.'
    ],
    tech: [
      { name: 'Network policies', by: 'Red Hat OpenShift', note: 'Default deny. Each agent gets a short list of allowed destinations. It cannot go around the gateways.' },
      { name: 'Admission policies', by: 'Red Hat OpenShift', note: 'Decide who may create agent pods, and from which images. Signed images only.' },
      { name: 'RBAC and service accounts', by: 'Red Hat OpenShift', note: 'Least privilege for the agent\'s own account. No API token mounted in the pod.' },
      { name: 'Security context constraints', by: 'Red Hat OpenShift', note: 'No root, no extra privileges, a filtered set of system calls.' },
      { name: 'Resource quotas and limit ranges', by: 'Red Hat OpenShift', note: 'A runaway agent cannot starve its neighbours.' },
      { name: 'OpenShift sandboxed containers', by: 'Red Hat OpenShift', status: 'GA', note: 'The pod runs in a small virtual machine with its own kernel, based on Kata Containers.' },
      { name: 'Red Hat build of Agent Sandbox', by: 'Red Hat OpenShift 5', status: 'Technology Preview', note: 'A sandbox per agent or per session, with templates and warm pools.' },
      { name: 'OpenShell', by: 'Red Hat OpenShift AI 3.5', status: 'Developer Preview', note: 'Policy inside the sandbox: files, system calls, and outbound calls per program, method and path. Model keys stay outside. Policy changes apply live.' }
    ],
    links: [
      { label: 'OpenShift: network security', url: 'https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/network_security/index' },
      { label: 'OpenShift: using RBAC', url: 'https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/authentication_and_authorization/using-rbac' },
      { label: 'OpenShift sandboxed containers', url: 'https://docs.redhat.com/en/documentation/openshift_container_platform/4.20/html-single/openshift_sandboxed_containers/index' },
      { label: 'Agent Sandbox and confidential computing: what is new', url: 'https://www.redhat.com/en/blog/whats-new-red-hat-openshift-confidential-computing-and-sandboxing' },
      { label: 'OpenShell in OpenShift AI 3.5: kernel-level agent security', url: 'https://www.redhat.com/en/blog/beyond-container-boundaries-kernel-level-agent-security-red-hat-openshift-ai-35' },
      { label: 'Layered sandboxing for AI agents: OpenShift and OpenShell', url: 'https://developers.redhat.com/articles/2026/07/16/layered-sandboxing-ai-agents-openshift-and-openshell' }
    ],
    demo: {
      intro: 'The claims assistant and its tools share one namespace, parasol-secured. The personal assistants of Showcase 4 share another one. Each is a sandbox, and the sandbox name ties it to its owner.',
      blocks: [
        { table: { title: 'The isolation controls in the demo', head: ['Control', 'In the demo'], rows: [
          ['Network policy', 'Default deny in the namespace. The assistant reaches the MCP gateway, Keycloak, the guardrails on the model path and the trace collector.'],
          ['Admin network policy', 'Only the MCP gateway reaches the policy documents server.'],
          ['Pod security', 'Not root. No Kubernetes API token. The default seccomp profile.'],
          ['Quota', 'One ResourceQuota for the namespace.'],
          ['Admission policy', 'In the assistants namespace only the OpenShell gateway and the sandbox controller create pods, from a list of image digests. Cluster admins included.'],
          ['OpenShell policy', 'Showcase 4. A read-only image, two writable folders, two reachable addresses.'],
          ['Virtual machine isolation', 'Prepared as a one-line switch, runtimeClassName: kata. Not switched on in the demo.']
        ] } },
        { code: { title: 'OpenShell policy of a personal assistant (shortened)', file: 'gitops/platform/openshell/policy-normal.yaml',
          lines: ['filesystem_policy:', '  read_only:  [/usr, /lib, /bin, /etc, /app, ...]', '  read_write: [/sandbox, /tmp]', 'network_policies:', '  # the model: chat completions only', '  # the MCP gateway: initialize, tools/list, tools/call', '  # both only from /usr/local/bin/node'] } }
      ],
      see: [
        { what: 'The policies are Kubernetes resources in Git.', where: 'Argo CD, application env-secured' },
        { what: 'The network policies and the quota of the namespace.', where: 'OpenShift Console, project parasol-secured' },
        { what: 'A pod made by hand in the assistants namespace is refused, cluster admin included.', where: 'scripts/evidence/showcase4.sh openshell' },
        { what: 'A denied outbound call raises an alert with the owner and the sandbox.', where: 'Alert OpenShellSandboxEgressDenied' }
      ]
    } },

  { n: 2, icon: 'id', name: 'Identity', short: 'The agent acts for a person, never above them',
    map: ['keycloak', 'agent', 'gateway'], showcases: [1, 3, 4, 6],
    why: 'A microservice calls an API as itself. An agent calls a tool because a person asked it to. If the agent acts with its own rights, every user gets everything the agent can do, and reads everything the agent can read.',
    does: [
      'The agent exchanges the user\'s token for one issued to itself, on the user\'s behalf.',
      'The new token carries two names: who asked, and which agent acts.',
      'It carries only the rights that are both the user\'s and inside the agent\'s own ceiling.',
      'The agent proves itself with its workload identity. There is no client secret to steal.',
      'Every gateway and every record downstream uses the same two names.'
    ],
    note: 'Two patterns. An agent that serves a user in a session exchanges that user\'s token. An agent that works alone, like a personal assistant at night, is its own principal: it proves its workload identity, and its rights follow its owner, within a ceiling.',
    tech: [
      { name: 'Red Hat build of Keycloak', by: 'Single sign-on', note: 'Users, roles per tool, and the standard token exchange. Each agent is a client with its own ceiling.' },
      { name: 'Service account tokens', by: 'Red Hat OpenShift', note: 'Short-lived and bound to the pod. Keycloak accepts them as the agent\'s proof.' },
      { name: 'Zero Trust Workload Identity Manager', by: 'Red Hat OpenShift', note: 'SPIFFE identities for workloads, issued by SPIRE.' },
      { name: 'Authorino', by: 'Red Hat Connectivity Link', note: 'Checks the token at the gateway, on every call.' }
    ],
    links: [
      { label: 'Red Hat build of Keycloak: token exchange', url: 'https://docs.redhat.com/en/documentation/red_hat_build_of_keycloak/26.6/html/securing_applications_and_services_guide/token-exchange-' },
      { label: 'Red Hat build of Keycloak: server administration', url: 'https://docs.redhat.com/en/documentation/red_hat_build_of_keycloak/26.6/html-single/server_administration_guide/index' },
      { label: 'Red Hat Connectivity Link', url: 'https://www.redhat.com/en/technologies/cloud-computing/connectivity-link' }
    ],
    demo: {
      intro: 'On every tool call the claims assistant exchanges the user\'s token. The same identity decides which documents a search may read, down to the database rows.',
      blocks: [
        { compare: { left: { title: "Rebecca's login token", rows: [['user', 'rebecca'], ['client', 'parasol-portal'], ['tools', 'her five tool roles']] },
                     right: { title: 'The token the agent obtains for her', rows: [['user', 'rebecca'], ['client', 'parasol-claims-agent'], ['tools', 'her five tool roles']] } } },
        { ways: { title: 'Three ways an agent gets its identity', items: [
          { name: 'Kubernetes service account', how: 'The kubelet writes a short-lived token file into the pod and rotates it.',
            used: 'The claims and fraud-check agents, to sign in to Keycloak. Showcases 1 to 3.' },
          { name: 'SPIFFE ID', how: 'The pod asks the SPIRE agent on its node, over a mounted socket. A pod that matches gets an ID; no API mints one.',
            used: "Marcus's assistant, from its sandbox (Showcase 4). Tekton Chains, to sign (Showcase 6)." },
          { name: 'Keycloak agent principal', how: 'The agent is its own client in Keycloak, with an owner and a ceiling. It signs in with one of the other two, with no secret.',
            used: 'agent-marcus (Showcase 4). parasol-claims-agent and parasol-fraud-agent.' }
        ], note: 'The first two prove which workload is calling. Keycloak decides what the agent may do.' } }
      ],
      see: [
        { what: 'One event per chat turn, with the person and the agent\'s workload identity.', where: 'Keycloak, Events, type TOKEN_EXCHANGE' },
        { what: 'Every tool span carries the user and the agent.', where: 'MLflow, Traces, attributes enduser.id and gen_ai.agent.name' },
        { what: 'Each agent signs in with no secret: its token file or its SPIFFE ID.', where: 'Keycloak, Clients, Credentials: federated, through openshift-sa or spiffe' }
      ]
    } },

  { n: 3, icon: 'tool', name: 'Tool authorization', short: 'One gateway in front of every tool',
    map: ['gateway', 'tools'], showcases: [1, 4],
    why: 'Tools are where an agent touches the real world: a payment, a record, a ticket. A prompt cannot be the control, because a model can be talked into anything. The rule has to sit outside the agent.',
    does: [
      'One gateway address for all tool servers.',
      'The model is offered a curated tool list. A tool that is not in the list cannot be chosen.',
      'Every call is checked twice: it must come through an approved agent, and the person must hold the role for that tool.',
      'A refusal is an HTTP 403 with a readable reason.'
    ],
    tech: [
      { name: 'MCP gateway', by: 'Red Hat Connectivity Link 1.5', status: 'GA', note: 'One address for all tool servers. Curated tool lists. Identity on every call.' },
      { name: 'Authorization policies', by: 'Authorino in Red Hat Connectivity Link', note: 'A rule per tool, written as policy, outside the agent.' },
      { name: 'MCP catalog', by: 'Red Hat OpenShift AI 3.5', status: 'Technology Preview', note: 'Tool servers are registered and listed, so teams reuse approved tools.' },
      { name: 'MCP server for Red Hat OpenShift', by: 'Red Hat OpenShift', note: 'Cluster operations as tools, under Kubernetes RBAC.' }
    ],
    links: [
      { label: 'Red Hat Connectivity Link', url: 'https://www.redhat.com/en/technologies/cloud-computing/connectivity-link' },
      { label: 'MCP gateway documentation', url: 'https://docs.redhat.com/en/documentation/red_hat_connectivity_link/1.4/html/mcp_gateway/mcp-gateway-introduction' },
      { label: 'MCP server for Red Hat OpenShift', url: 'https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/ai_applications/mcp-server' }
    ],
    demo: {
      intro: 'Two tool servers sit behind one gateway: the claims database and the policy documents. One policy decides every call.',
      blocks: [
        { code: { title: 'AuthPolicy mcp-tool-auth-policy (shortened)', file: 'gitops/platform/mcp-gateway/authpolicy-tools.yaml',
          lines: ['authorization:', '  approved-agent:', "    auth.identity.azp in", "      ['parasol-claims-agent', 'parasol-fraud-agent']", '  tool-access-check:      # on every tools/call', "    ('tool:' + <tool name>) in", '      auth.identity.resource_access[<server>].roles'] } }
      ],
      see: [
        { what: 'Every decision, allowed or refused, with the user, the agent and the tool.', where: 'The MCP gateway access log' },
        { what: 'Rejections counted by reason, and tool calls by tool, user, agent and status.', where: 'Dashboard Parasol Assistant Token Spend, row Gateway decisions' }
      ]
    } },

  { n: 4, icon: 'filter', name: 'Guardrails', short: 'A document is data, not a command',
    map: ['guard', 'gateway'], showcases: [2, 3, 4, 5],
    why: 'For an application, input is data. For an agent, input can be an instruction. Every agent that reads customer content will one day read a note aimed at it, and a well-behaved model will often obey.',
    does: [
      'On tool results, at the gateway: a document with instructions is refused before the model reads it.',
      'On the way into the model: injection and off-topic requests are refused, for zero tokens. Personal data is masked.',
      'On the way out: confidential content is withheld from people who may not see it.',
      'The rules live in one service. They apply to every agent, whatever framework it was built with.'
    ],
    tech: [
      { name: 'NeMo Guardrails', by: 'Red Hat OpenShift AI', status: 'GA', note: 'Rails on what goes into the model and what comes out. One service for all agents.' },
      { name: 'Guardrails Orchestrator', by: 'TrustyAI in Red Hat OpenShift AI', status: 'GA', note: 'Runs detectors on prompts and answers, for example Granite Guardian.' },
      { name: 'Guardrail checks on tool calls', by: 'MCP gateway in Red Hat Connectivity Link', note: 'A tool result is checked before the model reads it.' }
    ],
    links: [
      { label: 'AI safety with NeMo Guardrails in OpenShift AI', url: 'https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/enabling_ai_safety_with_guardrails/enabling-ai-safety-with-nemo-guardrails_nemo-guardrails' },
      { label: 'Red Hat OpenShift AI', url: 'https://www.redhat.com/en/products/ai/openshift-ai' }
    ],
    demo: {
      intro: 'One NeMo Guardrails service holds the rules. On tool results it checks known injection phrases first, then asks a judge model.',
      blocks: [
        { code: { title: 'The rails', file: 'gitops/platform/guardrails-nemo/config-tool-results.yaml and config-chat.yaml',
          lines: ['# on tool results', 'output:', '  - parasol injection phrases', '  - parasol injection judge', '', '# on the model path', 'input:', '  - parasol injection input', '  - parasol off topic', '  - parasol mask pii', 'output:', '  - parasol confidential marker', '  - parasol remove external links'] } }
      ],
      see: [
        { what: 'A red chip in the chat when the gateway refuses a tool result. An amber banner for a detection on the model path. A grey chip when personal data is masked.', where: 'The secured portal' },
        { what: 'Refusals counted by reason.', where: 'Dashboard Parasol Assistant Token Spend, row Gateway decisions' }
      ]
    } },

  { n: 5, icon: 'key', name: 'Model access', short: 'Which models an agent may use, and how much',
    map: ['aigw', 'models'], showcases: [4, 5],
    why: 'An agent thinks in tokens, and every token costs money. Some models run inside, some at an outside provider. An agent on a shared key is an open invoice. Nobody can say which agent spent what, or which model saw which data.',
    does: [
      'One gateway between agents and models, inside or outside the cluster.',
      'Policy decides which agent, team or tier may call which model.',
      'The agent never holds the provider\'s key. The gateway holds it.',
      'Each consumer has its own key and its own token budget. At the limit the answer is HTTP 429, before the model is called.',
      'Usage is metered per consumer.'
    ],
    note: 'This control is about the agent, not about the model. It governs how agents reach and use models. If you also host your own models on the platform, Models-as-a-Service and model governance join the conversation.',
    tech: [
      { name: 'AI gateway', by: 'Red Hat OpenShift AI', note: 'The model endpoint for agents: keys, access policy, token limits and usage.' },
      { name: 'Gateway API and policies', by: 'Red Hat Connectivity Link', note: 'The policy engine under the gateway. Authorino decides who may call.' },
      { name: 'External models', by: 'Red Hat OpenShift AI 3.5', status: 'Technology Preview', note: 'A model at an outside provider, behind the same gateway and the same rules.' }
    ],
    links: [
      { label: 'OpenShift AI: governing access to LLMs', url: 'https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/govern_llm_access_with_models-as-a-service/deploy-and-manage-models-as-a-service' },
      { label: 'An AI gateway for your organisation (Red Hat Developer)', url: 'https://developers.redhat.com/articles/2026/09/10/from-token-consumer-to-token-provider-building-your-orgs-ai-api' },
      { label: 'Red Hat OpenShift AI', url: 'https://www.redhat.com/en/products/ai/openshift-ai' }
    ],
    demo: {
      intro: 'The models of the demo run outside the cluster. The assistants reach them only through the gateway, each tier with its own key and budget.',
      blocks: [
        { table: { title: 'Two tiers, two budgets', head: ['Tier', 'Who', 'Token budget'], rows: [
          ['parasol-contractor', 'Night-shift contractors', 'Small. For example 20,000 tokens per 10 minutes.'],
          ['parasol-stage', 'Claims staff', 'Larger.']
        ] } },
        { code: { title: 'The resources behind it', file: 'gitops/platform/rhoai/maas.yaml',
          lines: ['ExternalModel      # the outside model, and where its key is kept', 'MaaSAuthPolicy     # which groups may call which model', 'MaaSSubscription   # the token budget of a tier'] } }
      ],
      see: [
        { what: 'Token spend by user, by agent and by tier.', where: 'Dashboard Parasol Assistant Token Spend, row Token spend' },
        { what: 'The refusals for a spent token budget, HTTP 429.', where: 'The same dashboard, row Gateway decisions' }
      ]
    } },

  { n: 6, icon: 'seal', name: 'Lifecycle gate', short: 'Release it like software, evaluate it like a model',
    map: ['pipeline', 'agent'], showcases: [6, 7, 8],
    why: 'An agent release is more than an image. A prompt is code: a harmless-looking edit can quietly remove a safety rule. And a tool description is part of the prompt, written by whoever ships the tool.',
    does: [
      'One pipeline builds the image, scans it and writes its bill of materials.',
      'It then runs the agent against a fixed golden set. A release that fails cannot be promoted.',
      'It attacks the agent before anyone else does: an automated red team run with Garak.',
      'The build is signed with no stored key, and the signature is verified before promotion.',
      'Admission runs only signed images, whoever deploys them.',
      'Third-party tools enter the same way, through an onboarding pipeline.'
    ],
    tech: [
      { name: 'Red Hat OpenShift Pipelines', by: 'Tekton and Tekton Chains', note: 'Build, scan, bill of materials, and signed provenance.' },
      { name: 'Red Hat Trusted Artifact Signer', by: 'Sigstore', note: 'Keyless signing and verification.' },
      { name: 'Image signature admission', by: 'Red Hat OpenShift', note: 'The cluster runs only images signed by the accepted signer.' },
      { name: 'EvalHub', by: 'Red Hat OpenShift AI 3.5', status: 'GA', note: 'The evaluation service. Runs the agent against a fixed set and returns a score.' },
      { name: 'Automated red teaming with Garak', by: 'Red Hat OpenShift AI 3.5', status: 'GA', note: 'Attacks the agent before release: prompt injection, jailbreaks, data leakage. Reports an attack success rate. Runs through EvalHub or a pipeline.' },
      { name: 'MLflow', by: 'Red Hat OpenShift AI', note: 'Registers each agent version with its prompt, model and score.' },
      { name: 'Red Hat OpenShift GitOps', by: 'Argo CD', note: 'Promotes the approved release. Git is the record.' }
    ],
    links: [
      { label: 'Securing OpenShift Pipelines with Tekton Chains', url: 'https://docs.redhat.com/en/documentation/red_hat_openshift_pipelines/1.18/html-single/securing_openshift_pipelines/index' },
      { label: 'Red Hat Trusted Artifact Signer documentation', url: 'https://docs.redhat.com/en/documentation/red_hat_trusted_artifact_signer/1.5' },
      { label: 'Evaluate with EvalHub in OpenShift AI', url: 'https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/evaluating_ai_systems/evaluating-llms-with-evalhub_evaluate' },
      { label: 'Red team your AI model with Garak (Red Hat Developer)', url: 'https://developers.redhat.com/articles/2026/09/29/red-team-your-ai-model-garak' },
      { label: 'OpenShift AI 3.5 release notes: automated red teaming', url: 'https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/release_notes/new-features-and-enhancements_relnotes' }
    ],
    demo: {
      intro: 'One release pipeline for the assistant. The evaluation gate decides the promotion. A Garak red team run is not in the demo pipeline yet.',
      blocks: [
        { code: { title: 'The release pipeline, task by task', file: 'gitops/platform/pipeline/pipeline.yaml',
          lines: ['tasks:', '  - clone-repository', '  - build-container', '  - scan-image', '  - generate-sbom', '  - agent-eval              # the evaluation gate', '  - register-agent-version', '  - verify-conforma         # signature and provenance', '  - promote'] } }
      ],
      see: [
        { what: 'The release run with its results: the evaluation gate and the promoted digest.', where: 'OpenShift Console, Pipelines' },
        { what: 'One agent version per release, with its prompt, tool policy, model and score.', where: 'MLflow, experiment parasol-agent-eval, Agent versions' },
        { what: 'The admission policy and its accepted signer.', where: 'ClusterImagePolicy parasol-portal-must-be-signed' }
      ]
    } },

  { n: 7, icon: 'eye', name: 'Observability and control', short: 'See every turn, and be able to stop it',
    map: ['observe'], showcases: [1, 3, 5],
    why: 'When an agent does something unexpected, the first question is always the same: who asked, which agent acted, and what did it read. If the answer depends on asking the model, you do not have an answer.',
    does: [
      'Every step is a trace span. Every agent turn is kept with the full conversation.',
      'Token spend is measured per user and per agent, and an alert names both.',
      'Automatic checks run on every recorded turn.',
      'Each control writes its own record with the same keys, so one event can be followed from end to end.',
      'A kill switch in levels, from one person to the whole cluster.'
    ],
    tech: [
      { name: 'Red Hat build of OpenTelemetry', by: 'Red Hat OpenShift', note: 'Collects every step as a span. Tempo stores the traces.' },
      { name: 'MLflow tracing', by: 'Red Hat OpenShift AI', note: 'Every agent turn with the conversation, the tool calls and the checks on it.' },
      { name: 'Monitoring, alerting and dashboards', by: 'Red Hat OpenShift', note: 'Metrics per user and per agent. Alerts that name both. Perses dashboards.' },
      { name: 'The kill switch', by: 'Keycloak, the AI gateway and the MCP gateway', note: 'Stop one user, one agent, one tier, or everything.' }
    ],
    links: [
      { label: 'OpenShift AI 3.5: new features', url: 'https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/release_notes/new-features-and-enhancements_relnotes' },
      { label: 'OpenShift Container Platform documentation', url: 'https://docs.redhat.com/en/documentation/openshift_container_platform/4.22' }
    ],
    demo: {
      intro: 'Every control of the demo writes its own record. One alert watches the token spend.',
      blocks: [
        { code: { title: 'The alert (shortened)', file: 'gitops/platform/observability/prometheusrule.yaml',
          lines: ['alert: ParasolAssistantTokenSpendHigh', '# per namespace, user and agent:', 'expr: token rate above 5000 per minute', '      and the user ran into the usage limit'] } }
      ],
      see: [
        { what: 'How the records join up, and what an operator sees during an incident.', where: 'The evidence view of this site', link: '#/evidence' }
      ]
    } }
];
