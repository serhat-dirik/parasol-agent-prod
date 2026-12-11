# Concept demo: AI agents in production

A small web app to explain, in a customer meeting, how the platform takes an AI agent into production in control and in isolation.

The message: an AI agent is not just another container. You bring the agent. The platform provides the controls around it.

## Open it

Open `index.html` in a browser. There is no build step and no server.
The only online parts are the fonts and the links to Red Hat pages. Without a connection the fonts fall back to the system font.

It is also published with the guide: on GitHub Pages at `/concept-demo/`, and in a cluster's Showroom at `/antora/concept-demo/` (copied from the repository when the Showroom pod starts; `oc rollout restart deploy/showroom -n parasol-showroom` picks up a new version). Its guide links open the static guide on GitHub Pages and the Showroom itself on a cluster.

## What is in it

Every screen fits the browser window, from a 1280 x 720 projector to a 1920 x 1080 display: screens are laid out on a 1600 x 900 canvas and scaled to the window, like slides. Short content is enlarged to use the screen; long content (many parts, code) keeps its size and scrolls under the screen's head.

| Section | Screens |
|---|---|
| Overview | What makes an agent different, and one agent with the platform controls around it. Each control opens its screens. |
| Controls | Per control: why it matters, Red Hat technology (with the documentation), where it sits, how it works together (a flow played step by step), in our demo. |
| Agent identity | After the Identity control (button "How agent identity works"): why an agent needs its own ID, the Kubernetes service account token and SPIFFE issuance as flows played step by step, where SPIFFE is used, the Keycloak agent principal, and which to use. |
| Demo showcases | The eight scenarios, and the controls each one proves. Each showcase has: the case, play it (without and with the platform, step by step), how it is built, the record; Showcase 1 also has "try the rule". |
| Evidence | What the platform records, one payout followed back to the release, an operator's night, the kill switch. |

The controls are: Isolation, Identity, Tool authorization, Guardrails, Model access, Lifecycle gate, Observability and control.

A status label (GA, Technology Preview, Developer Preview) is shown only where Red Hat states it. Check the labels before a customer meeting; they change with each release.

## How to use it in a meeting

1. Start on Overview. Read the headline. Point at the lines on the left; the controls that answer each line light up. "The full flow" (or the F key) flips the diagram to every component on the path of a request; flip it back with "The controls".
2. Select the control the customer cares about. "Why it matters" and "Red Hat technology" carry the product conversation.
3. Open "How it works together" for the technical audience. Press "Play the flow", or step with the keys, and talk over each step.
4. Open "In our demo", or the showcases, when they ask to see it for real.
5. Open Evidence when the question is audit, monitoring or how to stop an agent.

Keys, and a presenter remote: right arrow or PageDown steps through a flow or a played showcase (unsecured, then secured), then moves to the next screen; left arrow or PageUp goes back. "Next" at the top right of every screen shows where you go next; the order is the menu order.

## Change the content

All text is data. No text sits in the code.

| File | Content |
|---|---|
| `data/site.js` | Headline, the "what makes an agent different" lines, product links, the list of showcases |
| `data/capabilities.js` | The controls: text, Red Hat technology with status, documentation links, the demo view, mapped showcases |
| `data/together.js` | The flow of each control: the components, the steps between them, the other controls seen from here |
| `data/identity.js` | Agent identity: the text, the two flows (same format as `data/together.js`), the use cases and the comparison |
| `data/evidence.js` | The records, the audit chain, the operator's night |
| `data/showcase1.js` | Showcase 1: people, steps, policy, records |
| `data/showcases.js` | Showcases 2 to 8: people, the board, the steps on both sides, how it is built, the proof table |
| `app.js` | Drawing, icons and navigation |
| `styles.css` | Look and layout |
| `img/` | The platform under the ring (the Red Hat OpenShift icon from the OpenShift console, its wordmark, the Red Hat AI logo; white versions for the dark board) and the product marks on the technology cards |

To add a showcase, add an entry in `data/showcases.js` in the same shape, and a line in the list in `data/site.js`.

All people, claims and amounts are sample data. Parasol Insurance is a fictional company.
