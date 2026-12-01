/* Monitoring, auditing and evidence.
   The chain follows "The audit trail: one payout, end to end" in the Showcase 1 guide page.
   The operator loop and the kill switch follow the Showcase 5 guide page (the night shift). */
window.DEMO.evidence = {
  lede: 'Controls that leave no record cannot be audited. On the platform each control writes its own record while it works. The records share the same keys, so one event can be followed from end to end. None of it depends on the model telling the truth.',

  /* ---- what the platform records --------------------------------------------------------- */
  sources: [
    { icon: 'tool', name: 'Tool records', what: 'Every write a tool makes, with the person and the agent.', by: 'The tool servers' },
    { icon: 'shield', name: 'Gateway decisions', what: 'Every tool call, allowed or refused, with the user, the agent, the tool and the reason.', by: 'MCP gateway' },
    { icon: 'id', name: 'Identity events', what: 'Every token exchange: which agent acted for which person.', by: 'Keycloak' },
    { icon: 'trace', name: 'Traces', what: 'Every step as a span. Every agent turn with the full conversation, the tool calls and their results.', by: 'OpenTelemetry, Tempo and MLflow' },
    { icon: 'seal', name: 'Automatic checks', what: 'Each recorded turn is checked for loops, excess steps, unknown tools and personal data in tool arguments.', by: 'A scheduled job, every 10 minutes' },
    { icon: 'chart', name: 'Metrics and alerts', what: 'Token spend and refusals, per user, per agent and per tier. An alert that names the person and the agent.', by: 'OpenShift monitoring, Perses dashboards' },
    { icon: 'box', name: 'Release records', what: 'What was built, how it scored, who signed it, and what is live.', by: 'Pipelines, MLflow, Argo CD' }
  ],

  /* ---- the audit chain -------------------------------------------------------------------- */
  chain: {
    title: 'One payout, followed back to the release',
    story: 'Monday morning, finance sees the payout on claim CLM-1001 and asks four questions. Who paid it? Through what? Under which rules? And was the software that did it the software that was approved?',
    keys: [
      { id: 'user', label: 'the user' }, { id: 'agent', label: 'the agent' }, { id: 'trace', label: 'the trace id' },
      { id: 'prompt', label: 'the prompt digest' }, { id: 'image', label: 'the image digest' }
    ],
    links: [
      { id: 'payment', title: 'The payment', asks: 'Who paid it?',
        text: 'The claim\'s own timeline and the tool\'s record name the manager who released the payment, and the adjuster who approved the claim before him.',
        record: ['CLAIM APPROVED   claim=CLM-1001 amount=4200.00 actor=rebecca via parasol-claims-agent', 'PAYMENT RELEASED claim=CLM-1001 amount=4200.00 actor=marcus  via parasol-claims-agent'],
        keys: ['user', 'agent'], where: 'The claim page, History. The claims tool log.' },
      { id: 'gateway', title: 'The gateway decision', asks: 'Under which rules?',
        text: 'The gateway logged the call and its own decision. The log also holds the calls it refused in the minutes before.',
        record: ['status=200 user=marcus  agent=parasol-claims-agent tool=release_payment', 'status=403 user=rebecca agent=parasol-claims-agent tool=release_payment'],
        keys: ['user', 'agent'], where: 'MCP gateway access log. Dashboard row Gateway decisions.' },
      { id: 'identity', title: 'The identity', asks: 'Through what?',
        text: 'Keycloak recorded each token exchange: the person, the agent, and the workload identity the agent proved itself with.',
        record: ['type                 TOKEN_EXCHANGE', 'client               parasol-claims-agent', 'username             marcus', 'client_assertion_sub system:serviceaccount:parasol-secured:claims-agent'],
        keys: ['user', 'agent'], where: 'Keycloak, Events, User events.' },
      { id: 'conversation', title: 'The conversation', asks: 'What was said, and what did the agent do?',
        text: 'The trace keeps the question and the answer, each model call, and each tool call with its arguments and result. It carries the digest of the prompt it ran with. The automatic checks are attached to it.',
        record: ['user            rebecca', 'agent           parasol-claims-agent', 'tool call       approve_claim (Ready for payment, USD 4200.00)', 'prompt_sha256   the digest of the system prompt', 'assessments     loop, excess_steps, unknown_tool, pii_in_tool_args'],
        keys: ['user', 'agent', 'trace', 'prompt'], where: 'MLflow, experiment parasol-portal-chat, Traces.' },
      { id: 'live', title: 'What was live', asks: 'Which version was running at that time?',
        text: 'The GitOps application carries the release as annotations: the image digest, the prompt digest and the agent version. Its history shows when that release was rolled out.',
        record: ['promoted-digest   sha256 of the portal image', 'prompt-sha256     the same digest as on the trace', 'agent-version     the version the release evaluated'],
        keys: ['prompt', 'image'], where: 'Argo CD, application env-secured, Summary and History.' },
      { id: 'evaluated', title: 'The evaluated version', asks: 'Was that version tested?',
        text: 'The agent version is registered with its evaluation: the gate result, the score, and the exact prompt, tool policy, model and image it measured.',
        record: ['eval_gate       passed', 'eval_score      at or above 0.95', 'prompt_sha256   the same digest again', 'image digest    the same digest again'],
        keys: ['prompt', 'image'], where: 'MLflow, experiment parasol-agent-eval, Agent versions.' },
      { id: 'software', title: 'The approved software', asks: 'Was it the software that was approved?',
        text: 'The same image digest appears three times: in the release run, in the GitOps pin and on the running pod. Admission accepts only images signed by the pipeline\'s own signer.',
        record: ['release run      EVAL_GATE passed, PROMOTED_DIGEST sha256:...', 'env-secured      promoted-digest sha256:...', 'running pod      image sha256:...', 'admission        ClusterImagePolicy parasol-portal-must-be-signed'],
        keys: ['image'], where: 'OpenShift Console, Pipelines. The admission policy.' }
    ],
    close: 'One payment, independent records, joined by the same names.',
    command: 'scripts/incident-report.sh CLM-1001'
  },

  /* ---- watching live ---------------------------------------------------------------------- */
  watch: {
    title: 'An operator\'s night',
    story: 'At 3 a.m. a contractor\'s account is scripted to loop long requests and drain the model budget. This is what the operator gets from the platform.',
    steps: [
      { title: 'The junk is refused for free', text: 'Off-topic requests are stopped by the guardrails before the model. They cost zero tokens.' },
      { title: 'Only that account is throttled', text: 'The contractor tier reaches its token budget. The answer is HTTP 429. Staff keep working.' },
      { title: 'The alert names the person', text: 'ParasolAssistantTokenSpendHigh fires with the user, the agent and the namespace as labels.' },
      { title: 'The dashboard shows the spend', text: 'Tokens by user, by agent and by tier, against the budget line. Refusals by reason.' },
      { title: 'The traces show what it did', text: 'Each turn with its question and answer, and the automatic checks on it.' },
      { title: 'The operator switches it off', text: 'At the narrowest level that stops the problem.' }
    ],
    alert: ['alert      ParasolAssistantTokenSpendHigh', 'user       nina.contractor', 'agent      parasol-claims-agent', 'namespace  parasol-secured'],
    killTitle: 'The kill switch, narrowest first',
    killNote: 'Each level is one command, and each is undone the same way. Nothing in Git changes.',
    kill: [
      { level: 'One user', stops: 'The user is disabled in Keycloak and signed out. No login, no token exchange, no tool call on their behalf.', keeps: 'Everyone else keeps working.' },
      { level: 'One agent', stops: 'The agent\'s Keycloak client is disabled. It can no longer act for anyone.', keeps: 'Other agents and every user keep working.' },
      { level: 'One tier', stops: 'One subscription at the AI gateway. Every key minted for it is refused within about a minute.', keeps: 'No other tier changes.' },
      { level: 'All of Parasol', stops: 'Every Parasol subscription. No model call from any portal or agent.', keeps: 'Other consumers on the cluster.' },
      { level: 'Break glass', stops: 'The MCP gateway and the model gateway are scaled to zero. No tool call and no model call on the cluster.', keeps: 'Nothing. For when you cannot tell what is misbehaving.' }
    ]
  }
};
