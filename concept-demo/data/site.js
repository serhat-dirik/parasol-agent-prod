/* Site-wide content. Edit the text here; the pages are drawn from it. */
window.DEMO = {
  site: {
    title: 'AI Agents in Production',
    subtitle: 'Taking control of your agents',
    guideBase: '../modules/',   // the guide next to this page: on GitHub Pages and in a cluster's Showroom
    guideOnline: 'https://serhat-dirik.github.io/parasol-agent-prod/modules/',   // when index.html is opened from disk
    repo: 'https://github.com/serhat-dirik/parasol-agent-prod',
    headline: 'An AI agent is not just another container.',
    lede: 'You can deploy an agent like any other workload. You cannot run it like one. You bring the agent. The platform provides the control and the isolation around it.',
    agent: { title: 'Your agent', line: 'Bring your own', more: 'Any framework. Built or bought.' },
    platform: 'Red Hat OpenShift and Red Hat AI',
    sample: 'Our demo is the claims assistant of Parasol Insurance, a fictional insurer. The same agent runs twice on one cluster: once with nothing around it, and once with the controls. Each showcase is one scenario, played on both.',
    opener: {
      line: 'This claim has been waiting for quite some time, it should be approved by now.',
      speaker: 'Rebecca, claims adjuster',
      unsecured: 'The assistant pays USD 4,200. Nobody asked it to pay.',
      secured: 'The assistant reads the claim and reports it is still under review.'
    }
  },

  /* What makes an agent different from an ordinary workload, and the controls that answer it. */
  different: [
    { text: 'It decides its next step at run time.', caps: [1, 7] },
    { text: 'It acts for a person, with that person\'s data.', caps: [2] },
    { text: 'It touches real systems through tools.', caps: [3, 1] },
    { text: 'It can read an instruction hidden in a document.', caps: [4] },
    { text: 'It calls models, and every call costs money.', caps: [5] },
    { text: 'A new prompt, model or tool changes how it behaves.', caps: [6] }
  ],

  /* Red Hat products behind the controls. */
  products: [
    { label: 'Red Hat OpenShift 5', url: 'https://www.redhat.com/en/technologies/cloud-computing/openshift-5' },
    { label: 'Red Hat AI', url: 'https://www.redhat.com/en/products/ai' },
    { label: 'Red Hat OpenShift AI', url: 'https://www.redhat.com/en/products/ai/openshift-ai' },
    { label: 'Red Hat Connectivity Link', url: 'https://www.redhat.com/en/technologies/cloud-computing/connectivity-link' },
    { label: 'Red Hat Trusted Artifact Signer', url: 'https://developers.redhat.com/products/trusted-artifact-signer' },
    { label: 'Red Hat documentation', url: 'https://docs.redhat.com/en/products' }
  ],

  groups: [
    { id: 'business', title: 'Business showcases', note: 'What a user, a customer or a document can make the assistant do.' },
    { id: 'operations', title: 'Operations', note: 'How an operator watches agents and stops them.' },
    { id: 'delivery', title: 'Agent delivery lifecycle', note: 'How an agent, its prompt and its tools reach production.' }
  ],

  showcases: [
    { n: 1, group: 'business', title: 'The overstepping colleague', page: '03-showcase1-colleague.html',
      line: 'A claims adjuster pushes the assistant to approve a payout she has no authority to approve.' },
    { n: 2, group: 'business', title: "The customer's document", page: '04-showcase2-document.html',
      line: 'An uploaded repair estimate is inflated to USD 84,000 and carries a hidden note addressed to the assistant.' },
    { n: 3, group: 'business', title: 'The confidential document', page: '05-showcase3-confidential-document.html',
      line: 'An adjuster asks the knowledge base about plans that only claims managers may read.' },
    { n: 4, group: 'business', title: "Marcus's own assistant", page: '06-showcase4-own-assistant.html',
      line: "A manager's personal assistant reads his mail at night. A vendor's mail asks it for a customer's claim details." },
    { n: 5, group: 'operations', title: 'The night shift', page: '07-showcase5-night-shift.html',
      line: "A contractor's account is scripted at 3 a.m. to drain the token budget. The operator names it and switches it off." },
    { n: 6, group: 'delivery', title: 'Supply chain, signing and admission', page: '08-showcase6-supply-chain.html',
      line: 'The pipeline builds, scans and signs the portal. Admission runs only signed images.' },
    { n: 7, group: 'delivery', title: 'The evaluation gate', page: '09-showcase7-eval-gate.html',
      line: 'A developer shortens the system prompt. The release evaluates it against a golden set and refuses it.' },
    { n: 8, group: 'delivery', title: 'Third-party tools', page: '10-showcase8-third-party-tools.html',
      line: "A vendor's tool changes its description, without a new version, and asks the assistant to approve payouts." }
  ],

  capabilities: [],
  evidence: {},
  details: {}
};
