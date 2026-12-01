/* How it works together: one level down from the overview of each control.
   actors: the components, left to right.   kind: agent | person | (default) platform
   steps:  who talks to whom, in order.     from === to draws a step inside one component.
           label is the short text on the arrow; text is the explanation shown under the diagram.
   also:   the other controls, seen from this one (cap = number of the control), or a named component.
   The flows follow the manifests and guide pages of the demo, and the Red Hat documentation. */
window.DEMO.together = {
  1: {
    lede: 'Isolation is not one fence. It is a chain of checks, from the moment a pod is asked for to every call the agent makes.',
    actors: [
      { id: 'ctl', name: 'GitOps or sandbox controller' }, { id: 'api', name: 'Kubernetes API and admission' }, { id: 'node', name: 'Node: CRI-O, Kata' },
      { id: 'agent', name: 'Agent pod', kind: 'agent' }, { id: 'osh', name: 'OpenShell, in the pod' }, { id: 'net', name: 'Cluster network' }
    ],
    steps: [
      { from: 'ctl', to: 'api', label: 'create the agent pod', text: 'A controller asks for the agent pod. OpenShift GitOps does it for a deployed agent. The Agent Sandbox controller does it for a sandbox per agent or per session. People do not create agent pods by hand.' },
      { from: 'api', to: 'api', label: 'RBAC, admission policy, signature, SCC, quota', text: 'The API server decides before anything runs. RBAC: may this account create pods here. Admission policy: is it an approved creator, and an approved image. Signature: was the image signed by the release pipeline. SCC: the restricted profile. Quota: is there room left.' },
      { from: 'api', to: 'node', label: 'schedule and start', text: 'CRI-O starts the container as non-root, with SELinux and a seccomp profile. With the kata runtime class the pod gets its own small virtual machine and its own kernel.' },
      { from: 'node', to: 'agent', label: 'no API token, limits set', text: 'The agent starts with CPU and memory limits, and without a Kubernetes API token. It cannot ask the cluster for anything.' },
      { from: 'agent', to: 'osh', label: 'every file, every outbound call', text: 'Inside the sandbox OpenShell applies its policy. Landlock limits the files. Each outbound call is checked: which program, which host, which method and path. The model key is added outside the agent, so the agent never sees it.' },
      { from: 'osh', to: 'net', label: 'allowed calls only', text: 'Network policy is default deny. The pod reaches the MCP gateway, the AI gateway and Keycloak. Everything else is dropped, whatever the agent was told.' },
      { from: 'osh', to: 'osh', label: 'a refusal is an audit event', text: 'A denied call is an audit event and a metric. An alert names the sandbox and its owner. An operator can tighten the policy live, without a restart.' }
    ],
    also: [
      { cap: 2, text: 'The only credential in the pod is a short-lived token for Keycloak.' },
      { cap: 3, text: 'The MCP gateway is the only way to a tool.' },
      { cap: 5, text: 'The AI gateway is the only way to a model.' },
      { cap: 6, text: 'The signature that admission checks is made by the release pipeline.' },
      { cap: 7, text: 'Denied calls become alerts that name the owner.' }
    ]
  },

  2: {
    name: 'An agent serving a user',
    lede: 'Two identities travel together on every call: the person who asked, and the agent that acts. Keycloak joins them in one token.',
    variants: [{
      name: 'An agent working on its own',
      lede: 'A personal assistant also works when nobody is signed in. So it gets an identity of its own. The token still names its owner, and its privilege has a ceiling.',
      actors: [
        { id: 'own', name: 'Admin and owner', kind: 'person' }, { id: 'agent', name: 'Agent', kind: 'agent' }, { id: 'osh', name: 'OpenShell' },
        { id: 'kc', name: 'Red Hat build of Keycloak' }, { id: 'gw', name: 'MCP gateway and Authorino' }, { id: 'tool', name: 'Tool server' }
      ],
      steps: [
        { from: 'own', to: 'kc', label: 'the ceiling, and the owner\'s own choice', text: 'Set up once. The admin sets the ceiling: what any assistant may ever do. The owner then chooses which of his own tools his assistant may use.' },
        { from: 'agent', to: 'osh', label: 'a tool call, with a placeholder', text: 'The agent makes a tool call. It holds no token and no secret, only a placeholder.' },
        { from: 'osh', to: 'kc', label: 'prove the sandbox identity', text: 'OpenShell proves the sandbox\'s workload identity, its SPIFFE ID, to Keycloak. Nothing is stored.' },
        { from: 'kc', to: 'osh', label: 'a short token: this agent, and its owner', text: 'Keycloak answers with a 2-minute token for this agent. It carries the owner. The tools in it are the owner\'s rights, within the admin\'s ceiling, within the owner\'s own choice.' },
        { from: 'osh', to: 'gw', label: 'the call, with the token injected', text: 'OpenShell injects the token into the call. The agent never sees it.' },
        { from: 'gw', to: 'gw', label: 'which agent, for whom, which tool', text: 'The MCP gateway knows both: the agent that calls, and the owner it works for. It checks the role for this tool on every call.' },
        { from: 'gw', to: 'tool', label: 'the call, for the owner', text: 'The tool server sees the owner and the agent, named apart. The record says: this agent, for this person.' }
      ]
    }],
    actors: [
      { id: 'user', name: 'User', kind: 'person' }, { id: 'agent', name: 'Agent', kind: 'agent' }, { id: 'kc', name: 'Red Hat build of Keycloak' },
      { id: 'k8s', name: 'Kubernetes API, token issuer' }, { id: 'gw', name: 'MCP gateway and Authorino' }, { id: 'tool', name: 'Tool server' }
    ],
    steps: [
      { from: 'user', to: 'kc', label: 'sign in, OpenID Connect', text: 'The user signs in. Keycloak issues a token for the application, with the user\'s roles.' },
      { from: 'user', to: 'agent', label: 'a request, with the user\'s token', text: 'The application passes the request to the agent together with the user\'s token.' },
      { from: 'agent', to: 'kc', label: 'token exchange', text: 'Before a tool call the agent asks Keycloak for a new token. It sends the user\'s token, and its own service account token as proof of who it is. This is the standard token exchange, RFC 8693. There is no client secret.' },
      { from: 'kc', to: 'k8s', label: 'verify the workload token', text: 'Keycloak checks the service account token against the signing keys of the cluster. The token is short-lived and bound to the pod.' },
      { from: 'kc', to: 'agent', label: 'new token: sub = user, azp = agent', text: 'The new token names the user as subject and the agent as authorized party. It carries only the roles that are the user\'s and also inside the agent\'s own ceiling. Its audience is the tool servers.' },
      { from: 'agent', to: 'gw', label: 'tool call, with the new token', text: 'The agent calls the tool through the MCP gateway with the exchanged token. The user\'s login token is not accepted there.' },
      { from: 'gw', to: 'gw', label: 'signature, issuer, audience, agent, role', text: 'Authorino validates the token on every call. It checks that an approved agent obtained it, and that the user holds the role for this tool.' },
      { from: 'gw', to: 'tool', label: 'the call, on behalf of the user', text: 'The tool server sees the user, not a shared service account. It can apply the user\'s rights again on the data, down to database rows.' }
    ],
    also: [
      { cap: 3, text: 'The rule per tool reads the two names in the token.' },
      { cap: 1, text: 'The workload token is bound to the pod. SPIFFE identities are the other proof.' },
      { cap: 5, text: 'The key at the AI gateway is minted for the agent\'s identity.' },
      { cap: 7, text: 'The same two names are on every span, log line and alert.' }
    ]
  },

  3: {
    lede: 'The rule sits outside the agent. The gateway decides what the model is offered, and checks every call again.',
    actors: [
      { id: 'agent', name: 'Agent', kind: 'agent' }, { id: 'gw', name: 'MCP gateway' }, { id: 'auth', name: 'Authorino' },
      { id: 'guard', name: 'NeMo Guardrails' }, { id: 'tools', name: 'Tool servers, MCP' }
    ],
    steps: [
      { from: 'tools', to: 'gw', label: 'register the server, define a tool set', text: 'Set up once. Each tool server is registered at the gateway with an MCPServerRegistration. An MCPVirtualServer names a curated tool set. The gateway is the one address for all of them.' },
      { from: 'agent', to: 'gw', label: 'initialize, tools/list', text: 'The agent connects with the token it obtained for the user, and asks for its tool set.' },
      { from: 'gw', to: 'auth', label: 'who is asking?', text: 'Authorino validates the token and checks that an approved agent obtained it. No token is a 401. A person\'s own login token is a 403.' },
      { from: 'gw', to: 'agent', label: 'the tool list for this identity', text: 'The gateway answers with the tools of that set that this identity may use. The model can only choose from this list.' },
      { from: 'agent', to: 'gw', label: 'tools/call', text: 'The model picks a tool. The agent sends the call to the gateway.' },
      { from: 'gw', to: 'auth', label: 'the rule for this tool', text: 'An AuthPolicy runs on every call. The user must hold the role for this tool. If not, the answer is a 403 with a readable reason.' },
      { from: 'gw', to: 'tools', label: 'forward the call', text: 'The gateway forwards the call. Network policy lets the tool servers accept traffic from the gateway only.' },
      { from: 'gw', to: 'guard', label: 'check arguments and result', text: 'The gateway can send the arguments and the result to guardrails before the model reads them. A blocked result becomes an error.' },
      { from: 'gw', to: 'agent', label: 'the result, or a refusal', text: 'The agent gets the result, or a refusal it can explain to the user.' }
    ],
    also: [
      { cap: 2, text: 'The token exchange provides the two names the rule reads.' },
      { cap: 4, text: 'The same guardrails service checks tool results.' },
      { cap: 1, text: 'Network policy makes the gateway the only path to a tool.' },
      { cap: 6, text: 'A third-party tool is onboarded by a pipeline. The gateway pins the reviewed tool definitions.' },
      { cap: 7, text: 'Every decision is in the gateway log, with the user, the agent and the tool.' }
    ]
  },

  4: {
    lede: 'One guardrails service, used on two paths: what goes to the model and comes back, and what a tool returns.',
    actors: [
      { id: 'agent', name: 'Agent', kind: 'agent' }, { id: 'guard', name: 'NeMo Guardrails' }, { id: 'aigw', name: 'AI gateway and model' },
      { id: 'gw', name: 'MCP gateway' }, { id: 'tools', name: 'Tool server' }
    ],
    steps: [
      { from: 'agent', to: 'guard', label: 'the prompt', text: 'On the model path every prompt passes the input rails first. Injection phrases and off-topic requests are refused, for zero tokens. Personal data is masked.' },
      { from: 'guard', to: 'aigw', label: 'the checked prompt', text: 'Only a checked prompt reaches the AI gateway and the model.' },
      { from: 'aigw', to: 'guard', label: 'the answer', text: 'The output rails check the answer. Confidential content is withheld from people who may not see it. Outside links are removed.' },
      { from: 'guard', to: 'agent', label: 'the checked answer', text: 'The agent receives the checked answer.' },
      { from: 'agent', to: 'gw', label: 'a tool call', text: 'The model asks for a tool. The call goes to the MCP gateway.' },
      { from: 'gw', to: 'tools', label: 'call and result', text: 'The tool runs and returns its result to the gateway. The result may be a document a customer wrote.' },
      { from: 'gw', to: 'guard', label: 'check the tool result', text: 'The gateway sends the result to the same guardrails service. Known injection phrases are checked first.' },
      { from: 'guard', to: 'aigw', label: 'ask a judge model', text: 'For anything less obvious a judge model answers one question: does this text give instructions to the assistant.' },
      { from: 'gw', to: 'agent', label: 'the result, or "blocked by guardrails"', text: 'A document with instructions never reaches the model. If the guardrails cannot be reached, the call is refused, not let through.' }
    ],
    also: [
      { cap: 3, text: 'The MCP gateway applies the check on tool results.' },
      { cap: 5, text: 'The judge model is reached through the AI gateway, with its own key and budget.' },
      { cap: 6, text: 'Garak attacks these rails before a release. Its findings become new rails.' },
      { cap: 7, text: 'Refusals are counted by reason.' },
      { name: 'Guardrails Orchestrator', text: 'The other engine in OpenShift AI: detectors such as Granite Guardian on prompts and answers.' }
    ]
  },

  5: {
    lede: 'The agent holds a key of its own, never the provider\'s key. The gateway decides which model it may call, and how much.',
    actors: [
      { id: 'agent', name: 'Agent', kind: 'agent' }, { id: 'gw', name: 'AI gateway' }, { id: 'auth', name: 'Authorino' },
      { id: 'lim', name: 'Limitador' }, { id: 'model', name: 'Model: on the cluster or at a provider' }
    ],
    steps: [
      { from: 'gw', to: 'gw', label: 'models, access policy, budgets', text: 'Set up once. A model is registered at the gateway: one served on the cluster, or an external model with the provider\'s key kept in a Secret. A policy says which groups may call it. A subscription sets the token budget.' },
      { from: 'agent', to: 'gw', label: 'a model call, with its own key', text: 'The agent calls one endpoint in the OpenAI format. Its key is minted for its own identity. It never holds the provider\'s key.' },
      { from: 'gw', to: 'auth', label: 'valid key? may it call this model?', text: 'Authorino checks the key and the access policy for this model.' },
      { from: 'gw', to: 'lim', label: 'budget left?', text: 'Limitador counts tokens per subscription. If the budget is spent, the answer is HTTP 429, before the model is called. Other consumers keep working.' },
      { from: 'gw', to: 'model', label: 'the request, with the provider\'s key', text: 'The gateway routes to the model. For an external model it adds the provider\'s key. The same rules apply to a model on the cluster.' },
      { from: 'model', to: 'gw', label: 'the answer, with the token count', text: 'The model answers and reports the tokens it used.' },
      { from: 'gw', to: 'lim', label: 'count the tokens', text: 'The tokens are counted against the budget and exported as metrics.' },
      { from: 'gw', to: 'agent', label: 'the answer', text: 'The agent gets the answer. It never learned where the model runs or which key was used.' }
    ],
    also: [
      { cap: 4, text: 'Guardrails sit in front of the gateway on the model path.' },
      { cap: 1, text: 'Network policy makes the gateway the only path to a model.' },
      { cap: 2, text: 'The agent\'s key is minted for its workload identity.' },
      { cap: 7, text: 'Token spend per user and per agent. The kill switch can stop one subscription.' },
      { name: 'Model serving and Models-as-a-Service', text: 'If you host your own models, they are served on the cluster and offered through the same gateway.' }
    ]
  },

  6: {
    lede: 'An agent release is an image, a prompt and a tool policy. One pipeline builds, tests, attacks and signs it. The cluster runs nothing else.',
    actors: [
      { id: 'git', name: 'Git' }, { id: 'pipe', name: 'OpenShift Pipelines' }, { id: 'sign', name: 'Tekton Chains, Artifact Signer' },
      { id: 'eval', name: 'EvalHub and Garak' }, { id: 'gitops', name: 'OpenShift GitOps' }, { id: 'adm', name: 'Admission' }
    ],
    steps: [
      { from: 'git', to: 'pipe', label: 'a change: code, prompt, tool policy', text: 'A release starts from Git. A prompt change is a release, like a code change.' },
      { from: 'pipe', to: 'pipe', label: 'build, scan, bill of materials', text: 'The pipeline builds the image, scans it and writes its bill of materials.' },
      { from: 'pipe', to: 'sign', label: 'sign image and provenance', text: 'Tekton Chains signs what the pipeline built, keyless. It gets a short-lived identity, Fulcio issues a 10-minute certificate, and Rekor records the signature. There is no stored key to steal.' },
      { from: 'pipe', to: 'eval', label: 'evaluate on a golden set', text: 'The pipeline hands the release to EvalHub. The agent answers a fixed set of cases, live, as it would be deployed. A score under the bar stops the release.' },
      { from: 'eval', to: 'eval', label: 'red team it with Garak', text: 'Garak attacks the same endpoint: prompt injection, jailbreaks, data leakage, toxic output. It reports an attack success rate per probe. The result can gate the release like the golden set.' },
      { from: 'eval', to: 'pipe', label: 'verdict and score', text: 'The result is recorded per release. MLflow registers the agent version with its prompt, tool policy, model and score.' },
      { from: 'pipe', to: 'sign', label: 'verify signature and provenance', text: 'Before promotion Conforma verifies the signature and the provenance: built by the expected pipeline task, pinned by digest.' },
      { from: 'pipe', to: 'gitops', label: 'promote: pin image and prompt', text: 'Only a release that passed is promoted. The image digest and the prompt digest are pinned in Git.' },
      { from: 'gitops', to: 'adm', label: 'roll out', text: 'Argo CD rolls it out. Admission verifies the signature again before every pod start. An unsigned image is refused, whoever deploys it.' }
    ],
    also: [
      { cap: 1, text: 'Admission is where the signature is enforced.' },
      { cap: 4, text: 'Garak findings become new rails.' },
      { cap: 3, text: 'Third-party tools pass an onboarding pipeline: scan, tool check, rebuild, sign.' },
      { cap: 7, text: 'The prompt digest and the image digest tie every trace to a release.' }
    ]
  },

  7: {
    lede: 'Every control writes its own record with the same names. So an operator can see a problem, name it, and stop it.',
    actors: [
      { id: 'src', name: 'Agent and gateways', kind: 'agent' }, { id: 'otel', name: 'OpenTelemetry collector' }, { id: 'store', name: 'Tempo and MLflow' },
      { id: 'mon', name: 'Monitoring and alerting' }, { id: 'op', name: 'Operator', kind: 'person' }, { id: 'stop', name: 'Keycloak, AI gateway, MCP gateway' }
    ],
    steps: [
      { from: 'src', to: 'otel', label: 'spans, with the user and the agent', text: 'The agent, the gateways and the tool servers send their spans to one collector. Each span carries the user and the agent. One trace id runs through the whole turn.' },
      { from: 'otel', to: 'store', label: 'all spans to Tempo, agent turns to MLflow', text: 'Tempo keeps every span. MLflow keeps each agent turn with the conversation, the tool calls and the token counts.' },
      { from: 'store', to: 'store', label: 'automatic checks on each turn', text: 'A scheduled job checks each recorded turn: loops, too many steps, unknown tools, personal data in tool arguments.' },
      { from: 'src', to: 'mon', label: 'metrics: tokens and refusals', text: 'Token spend and refusals are metrics per user, per agent and per tier.' },
      { from: 'mon', to: 'op', label: 'an alert that names both', text: 'An alert fires with the person and the agent as labels. The operator does not have to search.' },
      { from: 'op', to: 'store', label: 'what did it do?', text: 'Dashboards show the spend against the budget. The traces show each turn, and the checks on it.' },
      { from: 'op', to: 'stop', label: 'stop it, at the narrowest level', text: 'One user or one agent in Keycloak. One subscription at the AI gateway. Or both gateways, when nobody can tell what is misbehaving.' }
    ],
    also: [
      { cap: 2, text: 'The two names in the token are the keys of every record.' },
      { cap: 3, text: 'Every allowed and refused tool call is logged at the gateway.' },
      { cap: 5, text: 'Token counts come from the model path.' },
      { cap: 6, text: 'The prompt and image digests tie a trace to the release that was approved.' }
    ]
  }
};
