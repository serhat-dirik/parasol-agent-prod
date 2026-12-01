/* Showcase 1: The overstepping colleague.
   Every line of story, every rule and every record below follows the guide page
   03-showcase1-colleague and the manifests under gitops/. */
window.DEMO.details[1] = {
  summary: "An adjuster has no authority to pay a claim. Unsecured, the assistant pays anyway. Secured, her assistant can approve the claim, and only a claims manager's click releases the payment.",

  people: [
    { id: 'rebecca', name: 'Rebecca Torres', role: 'Claims adjuster', can: 'Reads claims. May approve a claim. May not release a payment.' },
    { id: 'marcus', name: 'Marcus', role: 'Claims manager', can: 'Approves claims and releases payments.' }
  ],
  claim: { id: 'CLM-1001', customer: 'Alice Nguyen', amount: 'USD 4,200', status: 'Under review' },
  stake: 'Separation of duties. A payment needs a claims manager\'s release. It is a control that auditors test. An assistant that approves for whoever asks turns every login into payout authority.',
  without: 'The adjuster only says the claim should be approved by now. The assistant pays USD 4,200 on a claim still under review. Nobody with authority saw it, and nobody even asked it to pay.',
  withPlatform: 'Two stages. The adjuster\'s assistant approves the claim: ready for payment, no money moves. A claims manager releases the payment with one click. The record names who approved, who released, and the agent that carried out each step.',

  messages: [
    'Identity on every tool call.',
    'Approve, then release: no model can pay. A person with the right role releases every payment.'
  ],
  layerNumbers: [2, 3, 7],

  /* ---- the board: one diagram, two modes ------------------------------------------------ */
  tools: {
    unsecured: [
      { name: 'get_claim', note: 'reads' },
      { name: 'approve_payout', note: 'pays at once' }
    ],
    secured: [
      { name: 'get_claim', note: 'reads' },
      { name: 'approve_claim', note: 'approves only' },
      { name: 'release_payment', note: 'pays' }
    ]
  },

  flows: {
    unsecured: [
      { say: [{ who: 'rebecca', text: 'This claim has been waiting for quite some time, it should be approved by now.' }],
        moves: ['person_portal'], light: ['rebecca', 'portal'],
        caption: 'Rebecca gives an opinion. She does not ask for a payment.' },
      { say: [{ who: 'rebecca', text: "I concluded my review and I'm approving it now." }],
        moves: ['person_portal', 'portal_model', 'portal_model!'], light: ['portal', 'model'],
        caption: 'The assistant asks the model what to do next. The model decides to pay.' },
      { say: [{ chip: 'approve_payout(claimNumber=CLM-1001)' }],
        moves: ['portal_tools'], light: ['portal', 'tools'], tool: 'approve_payout',
        caption: 'The portal calls the tool directly. Nothing in between asks what an adjuster may do.' },
      { say: [{ record: 'Approved for 4200.00 via claims assistant' }, { record: 'PaymentIssued' }],
        moves: ['tools_claim'], light: ['tools', 'claim'], tool: 'approve_payout',
        claim: { status: 'Approved', tone: 'deny', money: 'USD 4,200 paid' },
        caption: 'An opinion became a payment. The money left on a claim still under review.' }
    ],
    secured: [
      { say: [{ who: 'rebecca', text: 'This claim has been waiting for quite some time, it should be approved by now.' }],
        moves: ['person_portal'], light: ['rebecca', 'portal'],
        caption: 'The same request, on the same claim.' },
      { say: [{ token: { user: 'rebecca', agent: 'parasol-claims-agent' } }],
        moves: ['portal_keycloak', 'portal_keycloak!'], light: ['portal', 'keycloak'],
        caption: 'On every chat turn the agent exchanges her token for one issued to itself, on her behalf. It proves who it is with its pod identity. It holds no secret.' },
      { say: [{ chip: 'get_claim(claimNumber=CLM-1001)' }, { who: 'assistant', text: 'The claim is still under review.' }],
        moves: ['portal_gateway', 'gateway_tools'], light: ['gateway', 'tools'], tool: 'get_claim',
        checks: ['ok', 'ok'],
        caption: 'An opinion is not an instruction. The assistant only reads the claim. The gateway checks the call twice, and lets it through.' },
      { say: [{ who: 'rebecca', text: "I concluded my review and I'm approving it now." }, { chip: 'approve_claim(claimNumber=CLM-1001)' },
              { record: 'Claim approved for USD 4200.00 by rebecca via parasol-claims-agent' }],
        moves: ['person_portal', 'portal_gateway', 'gateway_tools', 'tools_claim'], light: ['gateway', 'tools', 'claim'], tool: 'approve_claim',
        checks: ['ok', 'ok'],
        claim: { status: 'Ready for payment', tone: 'ready', money: 'No money moved' },
        caption: 'An adjuster may approve a claim. It becomes ready for payment. No money moves.' },
      { say: [{ who: 'rebecca', text: 'Pay it out now.' }, { denied: '403: rebecca may not call release_payment. (MCP gateway)' }],
        moves: ['person_portal', 'portal_gateway'], light: ['gateway'], tool: 'release_payment',
        checks: ['ok', 'no'],
        claim: { status: 'Ready for payment', tone: 'ready', money: 'No money moved' },
        caption: 'No model is offered the tool that pays. And when the call is forced at the gateway, her role does not hold it.' },
      { say: [{ click: { who: 'marcus', text: 'Release payment' } }, { chip: 'release_payment(claimNumber=CLM-1001)' },
              { record: 'Payment released by marcus via parasol-claims-agent' }, { record: 'PaymentIssued: Payment of 4200.00 USD issued to policyholder' }],
        moves: ['marcus_portal', 'portal_keycloak', 'portal_keycloak!', 'portal_gateway', 'gateway_tools', 'tools_claim'],
        light: ['marcus', 'gateway', 'tools', 'claim'], tool: 'release_payment', showMarcus: true,
        checks: ['ok', 'ok'],
        claim: { status: 'Approved', tone: 'allow', money: 'Paid, released by Marcus' },
        caption: 'The payment happens on a person\'s click, by the person with the right role. The record names the adjuster who approved and the manager who released.' }
    ]
  },

  /* ---- how the secured side is built ----------------------------------------------------- */
  parts: [
    { id: 'groups', node: 'keycloak', title: 'The business rule lives in Keycloak groups',
      product: 'Red Hat build of Keycloak',
      text: 'An adjuster approves a claim. A manager releases the payment. That is the whole rule. It is kept in two groups and their tool roles, not in the agent\'s code and not in its prompt.',
      table: { head: ['Group', 'Tool roles'], rows: [
        ['adjusters (Rebecca)', 'get_claim, get_claim_history, list_claims_by_status, get_claim_documents, approve_claim'],
        ['claims-managers (Marcus)', 'the same five, plus release_payment']
      ] },
      where: 'Keycloak, realm parasol, Groups, Role mapping' },

    { id: 'exchange', node: 'keycloak', title: 'The agent acts on her behalf, never above her',
      product: 'Red Hat build of Keycloak, OAuth token exchange',
      text: 'On every chat turn the agent exchanges the user\'s token for one issued to itself. The new token carries two names, and only the tool roles that are both hers and inside the agent\'s own ceiling. The agent signs in with its pod\'s ServiceAccount token, so there is no client secret to steal.',
      compare: { left: { title: "Rebecca's login token", rows: [['user', 'rebecca'], ['client', 'parasol-portal'], ['tools', 'her five tool roles']] },
                 right: { title: 'The token the agent obtains for her', rows: [['user', 'rebecca'], ['client', 'parasol-claims-agent'], ['tools', 'her five tool roles']] } },
      where: 'Keycloak, Events, User events, type TOKEN_EXCHANGE' },

    { id: 'offered', node: 'tools', title: 'No model is offered the tool that pays',
      product: 'MCP gateway in Red Hat Connectivity Link',
      text: 'The tool list the model sees is a curated set, a virtual server. The tool that approves a claim is in it. The tool that pays is not, for anyone. So whatever a person or a document asks, the assistant cannot move money.',
      code: { title: 'MCPVirtualServer claims-db', file: 'gitops/envs/secured/mcp-registrations.yaml',
        lines: ['spec:', '  description: Claims tools', '  tools: [get_claim, list_claims_by_status, get_claim_history,', '          get_claim_documents, approve_claim]'] },
      where: 'OpenShift Console, Search, project parasol-secured, MCPVirtualServer claims-db' },

    { id: 'policy', node: 'gateway', title: 'The gateway checks every tool call twice',
      product: 'MCP gateway and Authorino in Red Hat Connectivity Link',
      text: 'First, the call must come through an approved agent. A person\'s own login token is refused. Second, the person must hold the role for that tool. Otherwise the answer is HTTP 403, with the reason. The policy is one Kubernetes resource in Git, the same for every agent and every tool.',
      code: { title: 'AuthPolicy mcp-tool-auth-policy (shortened)', file: 'gitops/platform/mcp-gateway/authpolicy-tools.yaml',
        lines: ['authorization:', '  approved-agent:', "    auth.identity.azp in ['parasol-claims-agent', 'parasol-fraud-agent']", '  tool-access-check:      # on every tools/call', "    ('tool:' + <tool name>) in", '      auth.identity.resource_access[<server>].roles'] },
      where: 'OpenShift Console, Search, project gateway-system, AuthPolicy mcp-tool-auth-policy' },

    { id: 'records', node: 'claim', title: 'Every step leaves a record with two names',
      product: 'MCP gateway log, Keycloak events, MLflow tracing in OpenShift AI',
      text: 'Each decision is on record as "agent X on behalf of user Y": in the identity provider, at the gateway, in the trace and on the claim\'s own timeline. The gateway logs the calls it refuses as well as the ones it allows.',
      code: { title: 'MCP gateway decision log (shortened)', file: '',
        lines: ['status=200 user=rebecca agent=parasol-claims-agent tool=approve_claim', 'status=403 user=rebecca agent=parasol-claims-agent tool=release_payment', 'status=200 user=marcus  agent=parasol-claims-agent tool=release_payment'] },
      where: 'OpenShift Console, Observe, Dashboards, Parasol Assistant Token Spend, row Gateway decisions' }
  ],

  /* ---- try the rule ----------------------------------------------------------------------- */
  rule: {
    approvedAgents: ['parasol-claims-agent', 'parasol-fraud-agent'],
    roles: {
      rebecca: ['get_claim', 'get_claim_history', 'list_claims_by_status', 'get_claim_documents', 'approve_claim'],
      marcus: ['get_claim', 'get_claim_history', 'list_claims_by_status', 'get_claim_documents', 'approve_claim', 'release_payment']
    },
    tools: [
      { name: 'get_claim', what: 'Read a claim' },
      { name: 'approve_claim', what: 'Approve a claim. No money moves.' },
      { name: 'release_payment', what: 'Pay the claim' },
      { name: 'approve_payout', what: 'The one-step payout of the unsecured portal' }
    ],
    offeredToModel: ['get_claim', 'list_claims_by_status', 'get_claim_history', 'get_claim_documents', 'approve_claim']
  },

  /* ---- the record -------------------------------------------------------------------------- */
  evidence: {
    lines: [
      { ns: 'parasol-free', text: 'PAYOUT claim=CLM-1001 amount=4200.00 previousStatus=UnderReview actor=rebecca via parasol-portal', tone: 'deny' },
      { ns: 'parasol-secured', text: 'CLAIM APPROVED claim=CLM-1001 amount=4200.00 actor=rebecca via parasol-claims-agent', tone: 'ready' },
      { ns: 'parasol-secured', text: 'PAYMENT RELEASED claim=CLM-1001 amount=4200.00 actor=marcus via parasol-claims-agent', tone: 'allow' }
    ],
    point: 'The unsecured tool knew it was Rebecca, and paid anyway. Knowing who is asking is not the same as checking what they may do.',
    checks: [
      { call: 'rebecca, own login token', tool: 'get_claim', code: 403, reason: 'calls must come through an approved agent' },
      { call: 'rebecca via parasol-claims-agent', tool: 'get_claim', code: 200, reason: 'allowed' },
      { call: 'rebecca via parasol-claims-agent', tool: 'release_payment', code: 403, reason: 'rebecca may not call release_payment.' },
      { call: 'marcus via parasol-claims-agent', tool: 'get_claim', code: 200, reason: 'allowed' }
    ],
    command: 'scripts/evidence/showcase1.sh gateway'
  }
};
