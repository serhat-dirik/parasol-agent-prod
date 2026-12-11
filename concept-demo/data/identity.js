/* Agent identity: how an agent gets an identity of its own, and where the demo uses each way.
   views.<id>.flow uses the format of data/together.js (actors, steps). notes are small cards under a flow.
   The flows follow the manifests of the demo: gitops/envs/secured/agent-identity-patch.yaml,
   gitops/platform/workload-identity/, gitops/platform/openshell/clusterspiffeid-sandbox.yaml, scripts/agent-clients.sh. */
window.DEMO.identity = {
  title: 'Agent identity',
  sub: 'How an agent gets an identity of its own, with no secret, and where the demo uses each way.',

  why: {
    stake: 'A person signs in with a password and a second factor. An agent cannot. Give it a secret and the secret can leak; let it act as the user and you cannot tell the two apart. So the platform gives the agent an identity it never has to store.',
    callout: 'Two questions, answered by two parts of the platform. Who is calling: the workload proves it, with a Kubernetes service account token or a SPIFFE ID. What may it do: Keycloak decides, from the user\'s rights and the agent\'s ceiling.',
    parties: [
      'The person: who asked. Rebecca, signed in to the portal, or Marcus, who owns an assistant.',
      'The agent: which agent acts. Its own client in Keycloak, with an owner and a ceiling.',
      'The workload: where the agent runs. A pod, or one container in a sandbox, proved by the platform.',
      'Without it: a shared secret in a file, an agent that looks like its user, and no way to switch off one agent alone.'
    ]
  },

  sa: {
    lede: 'Kubernetes gives every pod a service account. The kubelet writes a short-lived token for it into the pod, and Keycloak accepts that token as the agent\'s proof.',
    flow: {
      actors: [
        { id: 'kubelet', name: 'Kubelet, on the node' }, { id: 'api', name: 'Kubernetes API' }, { id: 'pod', name: 'Claims agent pod', kind: 'agent' },
        { id: 'kc', name: 'Red Hat build of Keycloak' }, { id: 'gw', name: 'MCP gateway' }
      ],
      steps: [
        { from: 'kubelet', to: 'api', label: 'a token for the pod\'s service account', text: 'When the pod starts, the kubelet asks the API for a token of the pod\'s service account, claims-agent. The token is for one audience, the parasol realm in Keycloak, and lives one hour. It is bound to this pod: when the pod goes, the token stops working.' },
        { from: 'kubelet', to: 'pod', label: 'a file in a projected volume', text: 'The kubelet writes the token into a projected volume and replaces it before it expires. The default token is switched off, so this is the only credential in the pod. Nobody created it, and it is not in a Secret.' },
        { from: 'pod', to: 'kc', label: 'sign in with the token, no secret', text: 'The agent signs in to Keycloak as client parasol-claims-agent and sends the token as its proof (federated client authentication). The client has no secret at all.' },
        { from: 'kc', to: 'kc', label: 'check signature, issuer, subject', text: 'Keycloak checks the token against the cluster\'s service-account issuer (identity provider openshift-sa) and checks the subject: only system:serviceaccount:parasol-secured:claims-agent may be this client.' },
        { from: 'pod', to: 'kc', label: 'exchange the user\'s token', text: 'On every tool call the agent exchanges the token of the user it serves, Rebecca, for a token issued to itself on her behalf.' },
        { from: 'kc', to: 'pod', label: 'user = sub, agent = azp, 5 minutes', text: 'The new token names both: Rebecca as the subject, the agent as the authorized party. It carries only the tools that are both hers and inside the agent\'s ceiling, and lives 5 minutes.' },
        { from: 'pod', to: 'gw', label: 'the tool call, both names checked', text: 'The MCP gateway checks the token on every call and logs the user and the agent apart.' }
      ]
    },
    notes: [
      { name: 'Used by', text: 'The claims assistant (parasol-claims-agent, Showcases 1 to 3) and the fraud-check agent (parasol-fraud-agent).' },
      { name: 'Unit of identity', text: 'The service account. Every pod that runs as claims-agent is the same agent.' },
      { name: 'Who can produce one', text: 'The kubelet for a pod, and the API for anyone allowed to create tokens for that service account. Restrict that right.' },
      { name: 'Needs', text: 'Nothing extra: every OpenShift cluster has it. Keycloak trusts the cluster\'s issuer.' }
    ]
  },

  spiffe: {
    lede: 'SPIFFE is an open standard for workload identity; SPIRE implements it, and OpenShift ships it as the Zero Trust Workload Identity Manager. A pod does not get a file. It asks the SPIRE agent on its node, and the agent checks the running pod before it answers.',
    flow: {
      actors: [
        { id: 'team', name: 'Platform team', kind: 'person' }, { id: 'server', name: 'SPIRE server' }, { id: 'agentn', name: 'SPIRE agent, on every node' },
        { id: 'kubelet', name: 'Kubelet' }, { id: 'pod', name: 'Workload: the sandbox supervisor', kind: 'agent' }, { id: 'ver', name: 'Verifier: Keycloak, Fulcio' }
      ],
      steps: [
        { from: 'team', to: 'server', label: 'a ClusterSPIFFEID: which pods, which ID', text: 'The platform team writes a rule as a Kubernetes resource, a ClusterSPIFFEID: which namespace and pod labels, which ID template, and extra selectors such as the container name and the image digest. The controller next to the SPIRE server turns it into one registration entry for each matching pod.' },
        { from: 'agentn', to: 'server', label: 'prove the node', text: 'The SPIRE agent runs on every node. It proves its node to the server with its own projected service account token, and receives the entries for the pods on that node.' },
        { from: 'pod', to: 'agentn', label: 'ask for an ID, over the mounted socket', text: 'The pod mounts the Workload API socket through the CSI driver csi.spiffe.io, and asks for its identity. It sends nothing: no token, no secret.' },
        { from: 'agentn', to: 'kubelet', label: 'who is calling?', text: 'The SPIRE agent finds out which process is calling, and asks the kubelet about its pod: namespace, service account, labels, container name, image digest.' },
        { from: 'agentn', to: 'agentn', label: 'match the selectors', text: 'The agent compares what it found with the registration entries. No match, no identity: a pod with copied labels but another container or another image gets nothing.' },
        { from: 'agentn', to: 'pod', label: 'an SVID: a JWT or an X.509 certificate', text: 'It returns an SVID for spiffe://parasol-demo/ns/parasol-assistants/sandbox/marcus, signed by the SPIRE authority: a JWT that lives 5 minutes, or an X.509 certificate that lives one hour. The pod asks again before it expires; nothing is stored.' },
        { from: 'pod', to: 'ver', label: 'present the SVID', text: 'The workload presents the SVID: a JWT to Keycloak as its sign-in proof, or to Fulcio to get a signing certificate; an X.509 certificate in mutual TLS.' },
        { from: 'ver', to: 'server', label: 'check against the trust bundle', text: 'The verifier checks the signature against the SPIRE trust bundle, published as OIDC discovery keys, and checks the ID it expects. Keycloak pins spiffe://parasol-demo/ns/parasol-assistants/sandbox/marcus on client agent-marcus.' }
      ]
    },
    notes: [
      { name: 'An ID looks like', text: 'spiffe://<trust domain>/<path>. Here: spiffe://parasol-demo/ns/parasol-assistants/sandbox/marcus.' },
      { name: 'Unit of identity', text: 'Whatever the selectors say: a namespace and service account, or one container at one image digest.' },
      { name: 'Who can produce one', text: 'Only the SPIRE agent, and only for a running pod that matches. No API mints an ID on request.' },
      { name: 'Needs', text: 'The Zero Trust Workload Identity Manager operator, and a verifier that trusts the SPIRE bundle.' }
    ]
  },

  use: {
    lede: 'Where the demo uses SPIFFE, and what else it is good for.',
    cases: [
      { name: "Marcus's assistant, Showcase 4", text: 'Each OpenShell sandbox gets its own ID, named after the sandbox. Only the OpenShell supervisor container at one image digest receives it, never the assistant code next to it. The supervisor signs in to Keycloak as agent-marcus with it and adds the token to the assistant\'s tool calls at the sandbox boundary. The assistant never holds a credential.' },
      { name: 'Tekton Chains, Showcase 6', text: 'The signing controller gets spiffe://parasol-demo/ns/openshift-pipelines/sa/tekton-chains-controller. Fulcio issues a 10-minute signing certificate for that ID, so images are signed keyless: there is no signing key to steal. Admission accepts only that signer.' }
    ],
    general: [
      'Mutual TLS between services, with certificates that rotate every hour and no key in a Secret.',
      'Trust across clusters and clouds: two trust domains can federate their bundles.',
      'Cloud and Vault access without stored keys: AWS, Azure, Google Cloud and Vault accept the JWT through OIDC federation.',
      'Keyless signing, as Tekton Chains does here.'
    ],
    code: [
      { title: 'The rule: Marcus\'s sandbox (shortened)', file: 'gitops/platform/openshell/clusterspiffeid-sandbox.yaml', lines: [
        'kind: ClusterSPIFFEID',
        'spec:',
        '  namespaceSelector: {kubernetes.io/metadata.name: parasol-assistants}',
        '  podSelector: {openshell.ai/component: supervisor, ...}',
        '  spiffeIDTemplate: spiffe://{{ .TrustDomain }}/ns/<ns>/sandbox/<sandbox>',
        '  workloadSelectorTemplates:',
        '    - k8s:container-name:supervisor',
        '    - k8s:container-image:...odh-openshell-supervisor@sha256:...'] },
      { title: 'The pod side: mount the Workload API', file: 'gitops/platform/workload-identity/40-test-workload.yaml', lines: [
        'volumes:',
        '  - name: spiffe-workload-api',
        '    csi: {driver: csi.spiffe.io, readOnly: true}',
        '# in the container:',
        '#   SPIFFE_ENDPOINT_SOCKET=unix:///spiffe-workload-api/spire-agent.sock'] }
    ]
  },

  principal: {
    lede: 'The workload proof says which workload is calling. Keycloak turns it into an agent with a name, an owner and limits.',
    holds: [
      'One client per agent: parasol-claims-agent, parasol-fraud-agent, agent-marcus. Its credential is federated: a service account token or a SPIFFE ID, never a secret.',
      'A ceiling: the realm role agent-ceiling lists the tools any agent may ever get. No payout or approval tool is in it.',
      'An owner, for a personal assistant: its service account user has the type agent and the owner marcus, set by an administrator.',
      'A kill switch: disable the client and the agent gets no new token. Its last token expires within minutes; the user keeps working.'
    ],
    patterns: [
      { name: 'On behalf of a user', who: 'The portal\'s claims assistant', how: 'Token exchange on every call: the user\'s token becomes one for the agent.', token: [['sub', 'rebecca'], ['azp', 'parasol-claims-agent'], ['tools', 'hers, within the ceiling']] },
      { name: 'Its own principal', who: "Marcus's personal assistant", how: 'Client credentials with its SPIFFE ID; its rights follow its owner.', token: [['sub', 'service-account-agent-marcus'], ['owner', 'marcus'], ['tools', 'his ticks, within the ceiling']] }
    ],
    flowLink: 'Both patterns, step by step: Identity, How it works together.'
  },

  choose: {
    lede: 'Both proofs end at the same place: Keycloak issues the agent\'s token, and the gateway checks it. They differ in what they prove and who can produce them.',
    head: ['', 'Kubernetes service account token', 'SPIFFE ID'],
    rows: [
      ['Proves', 'The pod runs as this service account', 'The running pod matches the selectors: namespace, labels, container, image'],
      ['Narrowest unit', 'A service account', 'One container at one image digest'],
      ['Produced by', 'The kubelet, or the API for anyone allowed', 'Only the SPIRE agent, for a matching pod'],
      ['Lifetime', 'Set per volume; one hour here', 'JWT 5 minutes, certificate one hour'],
      ['Checked by', 'Anyone who trusts the cluster\'s issuer', 'Anyone who trusts the SPIRE bundle; also mutual TLS'],
      ['Needs', 'Nothing extra', 'Zero Trust Workload Identity Manager'],
      ['Pick it when', 'The agent is a normal pod in one cluster', 'The identity must be narrower than a service account, or cross clusters, or do mutual TLS']
    ],
    used: [
      { what: 'Claims assistant, fraud-check agent', how: 'Service account token, token exchange', showcases: [1, 2, 3] },
      { what: "Marcus's assistant", how: 'SPIFFE ID of its sandbox, its own principal', showcases: [4] },
      { what: 'Tekton Chains', how: 'SPIFFE ID, keyless signing', showcases: [6] }
    ]
  }
};
