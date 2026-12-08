# Concept demo: AI agents in production

A small web app to explain, in a customer meeting, how the platform takes an AI agent into production in control and in isolation.

The message: an AI agent is not just another container. You bring the agent. The platform provides the controls around it.

## Open it

Open `index.html` in a browser. There is no build step and no server.
The only online parts are the fonts and the links to Red Hat pages. Without a connection the fonts fall back to the system font.

## What is in it

| Page | What it shows |
|---|---|
| Overview | One screen, no scrolling. What makes an agent different, and one agent with the platform controls around it. Each control opens its page. One button slides down to the demo. |
| Demo showcases | The second part of the opening page. The scenarios of the demo, and the controls each one proves. All eight showcases can be played step by step, without and with the platform. Each one has four views: the case, play it, how it is built, the record. |
| Controls | One page per control, with three views. "On the platform": why agents need it, what the platform does, the Red Hat technology and the documentation. "How it works together": the components one level down, as a flow you can play step by step, and the other controls seen from this one. "In our demo": how it is built and seen in the demo. |
| Evidence | Monitoring, auditing and evidence. What the platform records, one payout followed back to the release, and an operator's night with the kill switch. |

The controls are: Isolation, Identity, Tool authorization, Guardrails, Model access, Lifecycle gate, Observability and control.

A status label (GA, Technology Preview, Developer Preview) is shown only where Red Hat states it. Check the labels before a customer meeting; they change with each release.

## How to use it in a meeting

1. Start on Overview. Read the headline. Point at the lines on the left; the controls that answer each line light up.
2. Select the control the customer cares about. Stay on "On the platform" for the product conversation. Use the documentation links for follow-up.
3. Open "How it works together" for the technical audience. Press "Play the flow", or use the arrow keys, and talk over each step.
4. Switch to "In our demo", or slide down to the showcases, when they ask to see it for real.
5. Open Evidence when the question is audit, monitoring or how to stop an agent.

Keyboard: left and right arrows move through the steps, in a flow and when a showcase is playing.

## Change the content

All text is data. No text sits in the code.

| File | Content |
|---|---|
| `data/site.js` | Headline, the "what makes an agent different" lines, product links, the list of showcases |
| `data/capabilities.js` | The controls: text, Red Hat technology with status, documentation links, the demo view, mapped showcases |
| `data/together.js` | The flow of each control: the components, the steps between them, the other controls seen from here |
| `data/evidence.js` | The records, the audit chain, the operator's night |
| `data/showcase1.js` | Showcase 1: people, steps, policy, records |
| `data/showcases.js` | Showcases 2 to 8: people, the board, the steps on both sides, how it is built, the proof table |
| `app.js` | Drawing, icons and navigation |
| `styles.css` | Look and layout |
| `img/` | The platform under the ring and in the list view: the Red Hat OpenShift icon (from the OpenShift console) and wordmark, and the Red Hat AI logo; white versions for the dark board |

To add a showcase, add an entry in `data/showcases.js` in the same shape, and a line in the list in `data/site.js`.

All people, claims and amounts are sample data. Parasol Insurance is a fictional company.
