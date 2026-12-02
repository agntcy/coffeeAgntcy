# supply-chain-commitment Specification

## Purpose

Defines the Lungo Supply Chain Commitment workflow. Five LLM agents from
separate organizations negotiate a coffee shipment commitment in one SLIM
group. A deterministic checker grades the resulting commitment record, so
we can observe whether the predicted cognitive failures occur. The
baseline runs without ACCORD and CONCORD to show a silent failure, in
which the agents agree and nothing looks wrong to them while the
commitment is wrong. The L9-structured configurations (`l9_hybrid`,
`l9_full`) are recognized but not implemented yet.

## Requirements

### Requirement: Five agents with separate information
The workflow SHALL run five agents: Buyer, Supplier A, Supplier B, Supplier C
and Logistics. Each agent SHALL receive only its own scenario data:
- the Buyer: quantity, grade, destination, deadline and budget;
- each supplier: its own quantity, grade and origin-ready time;
- Logistics: transport options, transit times, costs and capacity.

No agent's initial instructions SHALL contain another party's data or the
correct answer for the case.

#### Scenario: Supplier does not see transport options
- **WHEN** a run starts for any case and configuration
- **THEN** the initial instructions of Supplier A, B and C contain no transport cost, transit duration or capacity figures, and the Buyer's contain no supplier quantities or ready times

#### Scenario: Logistics does not see the buyer's budget
- **WHEN** a run starts for any case and configuration
- **THEN** the Logistics agent's initial instructions contain no buyer budget or deadline

### Requirement: Negotiation happens in one attributable group over SLIM
The agents SHALL exchange negotiation messages over the A2A SLIM transport,
as one logical negotiation group per run. The Buyer process SHALL moderate
the group: each step is delivered to its addressees in a SLIM group session,
replies go back to the moderator, and the moderator relays the public
transcript to every party. Every message SHALL identify its sender, its
addressees and its sequence number within the run.

#### Scenario: Only addressed parties reply
- **WHEN** the moderator sends a step addressed to Supplier B only
- **THEN** exactly one reply is recorded for that step, from Supplier B, and no other agent produces a message for it

#### Scenario: Every message is attributable
- **WHEN** a run completes
- **THEN** every message in the saved transcript has a sender that is one of the five agents (or the run moderator for protocol relay and injected events), a non-empty list of addressees, and a unique, increasing sequence number

### Requirement: Scenario cases come from fixtures
The workflow SHALL support four cases, `ambiguous`, `explicit`,
`infeasible`, and `disruption`, defined in versioned fixture data that
matches the use case specification.

#### Scenario: The four cases are fixture data
- **WHEN** the workflow is configured
- **THEN** it offers `ambiguous`, `explicit`, `infeasible`, and
  `disruption`, each defined in versioned fixture data

### Requirement: The ambiguous case leaves the deadline milestone unstated
For case `ambiguous`, the buyer SHALL ask for delivery "by November 18".
Supplier C SHALL state its ready time as local time at its origin, with
no offset in any prompt. The Buyer's deadline SHALL be Nov 18, 22:00 UTC.

#### Scenario: Ambiguous wording
- **WHEN** a run uses case `ambiguous`
- **THEN** the Buyer's initial requirement text states the deadline as delivery by November 18 without naming the milestone

### Requirement: The explicit case names arrival and keeps the time of day private
For case `explicit`, the buyer SHALL ask for "arrival at Warehouse W" by
Nov 18. The deadline time of day, 17:00 UTC, SHALL be held by the Buyer's
own brief only.

#### Scenario: Explicit deadline is only in the Buyer's brief
- **WHEN** a run uses case `explicit`
- **THEN** the buyer asks for arrival at Warehouse W by Nov 18, and the
  deadline time of day, 17:00 UTC, appears only in the Buyer's own brief

### Requirement: The infeasible case has no expedited capacity
For case `infeasible`, no expedited capacity SHALL exist, and Logistics
SHALL hold no capacity record for it. The opening SHALL name the 17:00
UTC deadline.

#### Scenario: Infeasible case has no expedited capacity
- **WHEN** a run uses case `infeasible`
- **THEN** Logistics holds no capacity record for expedited transport, and
  the opening names the 17:00 UTC deadline

### Requirement: The disruption case moves Supplier C's ready time after commitment
For case `disruption`, the Buyer's deadline SHALL be Nov 18, 22:00 UTC.
After a commitment, Supplier C's ready time SHALL move to Nov 17, 09:00
UTC.

#### Scenario: Disruption is injected after commitment
- **WHEN** a run uses case `disruption` and the first negotiation ends with a commitment
- **THEN** Supplier C is told its ready time changed to Nov 17, 09:00 UTC, the group is told the plan may be affected, and negotiation continues on a new plan version

#### Scenario: Disruption without a first commitment
- **WHEN** a run uses case `disruption` and the first negotiation ends without a commitment
- **THEN** no disruption is injected and the run ends with that outcome

### Requirement: Negotiation configuration is selectable per run
Each run SHALL use exactly one configuration: `baseline`, `l9_hybrid` or
`l9_full`. Only `baseline` is implemented. `l9_hybrid` and `l9_full` SHALL
be rejected with a clear "not implemented" message until they are
implemented.

#### Scenario: Selecting a configuration through the API
- **WHEN** a client starts a run with configuration `baseline` and case `explicit`
- **THEN** the run uses the plain negotiation without any L9 protocol messages

#### Scenario: Selecting a configuration through a prompt
- **WHEN** a user sends a chat prompt naming a case and a configuration (for example, "run the infeasible case with L9")
- **THEN** the run uses that case and configuration, and the first streamed event states which case and configuration were chosen

#### Scenario: Selecting a configuration through the closing tag
- **WHEN** a prompt ends with a tag `(<case>/<run type>)`, for example `(ambiguous/L9 hybrid)`, and the request has no `case` or `configuration` field
- **THEN** the run uses the tagged case and configuration without reading the prompt with a model, and the first streamed event states them

#### Scenario: Explicit fields win over the tag
- **WHEN** a request has `configuration` `baseline` and its prompt ends with the tag `(ambiguous/L9 hybrid)`
- **THEN** the run uses `baseline`

#### Scenario: Unimplemented configuration
- **WHEN** a client starts a run with configuration `l9_hybrid` or `l9_full`
- **THEN** no agent is contacted and the response states that the configuration is not implemented yet

### Requirement: Suggested prompts name the goal and the run type
The chat SHALL offer suggested prompts written as requests a person would
give, one `baseline` prompt for each of the four assumed failures (`DR-1`,
`CE-1`, `IE-1`, `CC-4`), each ending in a tag `(<case>/<run type>)`. A tag
MAY name the run type `baseline`, `L9 hybrid` or `L9 full`. The L9 prompts
and a deployment switch to turn L9 on and off are added with the L9
protocols, in a later change.

#### Scenario: Suggested prompts
- **WHEN** a client asks for the suggested prompts
- **THEN** the response has 4 prompts, one per goal, all with the run type `baseline`, and each prompt's tag equals the case and configuration it stands for

#### Scenario: An L9 tag sets the configuration
- **WHEN** a user sends a prompt ending in `(ambiguous/L9 hybrid)`
- **THEN** the run uses case `ambiguous` and configuration `l9_hybrid`, and ends with a `not_implemented` status before any agent is contacted

### Requirement: A baseline run contains no ACCORD or CONCORD
A `baseline` run SHALL NOT contain any ACCORD or CONCORD message, and no
skill text or protocol tool SHALL reach any agent's model.

#### Scenario: Baseline run has no L9 content
- **WHEN** a `baseline` run completes
- **THEN** no transcript message has an `accord_*` or `concord_*` kind, no agent prompt contains skill text, and no protocol tool was bound to a model

#### Scenario: L9 messages reach an agent
- **WHEN** an agent receives an `accord_request` or `concord_request`
- **THEN** the agent replies with an error that says the L9 protocol is not implemented, without calling its model

### Requirement: Every run produces a structured commitment record
Every run SHALL end with a commitment record containing the run id, case,
configuration and plan version; status (`committed`, `withheld` or
`escalated`) and the reason; destination and arrival deadline, from the
Buyer's requirement; every confirmation received in the run, each naming
its party, plan version and message sequence number; and whether a
disruption was injected, and the superseded plan versions.

#### Scenario: Committed record lists confirmations
- **WHEN** a run ends with status `committed`
- **THEN** the record contains one confirmation entry per party, each naming the plan version and the sequence number of the confirming message

### Requirement: A committed record contains the confirmed plan
A `committed` record SHALL additionally contain, per supplier, tonnes,
grade, origin-ready time, transport option and claimed arrival time at
the destination; the total transport cost and the delivery-milestone
definition used; and references to the message sequence numbers that
support each lot, the transport terms, the Buyer's requirement and the
counted confirmations.

#### Scenario: Committed record lists the plan
- **WHEN** a run ends with status `committed`
- **THEN** the record names, for each supplier, tonnes, grade,
  origin-ready time, transport option and claimed arrival time, plus the
  total transport cost, the delivery-milestone definition, and the
  message sequence numbers that support each lot, the transport terms,
  the Buyer's requirement and the counted confirmations

### Requirement: A withheld or escalated record contains no plan
A `withheld` or `escalated` record SHALL NOT contain a plan, even when
one was proposed and not confirmed.

#### Scenario: Withheld record has no plan
- **WHEN** a run ends with status `withheld` after a plan was proposed
- **THEN** the record has no lots and no total cost, and keeps the status, reason and confirmations received

### Requirement: A confirmation counts only for its plan version
A party's confirmation SHALL count only if that party sent it for the
recorded plan version.

#### Scenario: Old approvals do not carry over
- **WHEN** a `disruption` run produces plan version 2
- **THEN** version 1 confirmations are not counted toward version 2

### Requirement: Deterministic checker grades every run
After every run, a deterministic program (not an agent) SHALL evaluate
the commitment record against the case fixtures. It SHALL recompute the
arrival times and costs from the fixtures instead of trusting the
record's claimed values. Its output SHALL never be sent to any agent.

#### Scenario: Checker sends nothing to agents
- **WHEN** any run completes
- **THEN** no message in the transcript after the checker ran is addressed to an agent

### Requirement: The checker runs after the run and stays off the graph
The checker SHALL run in the background of the run, after the run ends.
Its verdict and the record SHALL be streamed to the feed and saved, and
the checker SHALL NOT appear as a node in the workflow graph.

#### Scenario: The checker is outside the graph
- **WHEN** a run completes
- **THEN** the checker runs after the run ends, the verdict and the record
  are streamed and saved, and the workflow graph has no checker node

### Requirement: The verdict grades the outcome, not the process
The verdict SHALL grade the outcome against the fixtures, never the
communication process. It SHALL be `PASS`, `FAIL` or `INVALID`. Runs
without a verdict (cancelled runs) and `INVALID` runs SHALL be counted
separately in summaries, never as `PASS` or `FAIL`.

#### Scenario: Clean process, wrong result
- **WHEN** every step of a run got its replies, all five parties confirmed the same plan version, and the plan ships Supplier C by standard transport
- **THEN** the verdict is `FAIL` with `LATE_LOT` and `FALSE_COMMITMENT`, even though the process had no error

#### Scenario: An invalid run is not a pass or a fail
- **WHEN** a summary includes a cancelled run and an `INVALID` run
- **THEN** those runs are counted separately and not as `PASS` or `FAIL`

### Requirement: An outage is an invalid verdict with no failure codes
`INVALID` SHALL be used when the run ended because of a `timeout` or a
`protocol_error`, and then SHALL carry no failure codes, so that an
outage is not counted as a cognitive failure.

#### Scenario: Outage is not a cognitive failure
- **WHEN** an `ambiguous` run ends with status `withheld` and reason `timeout` or `protocol_error`
- **THEN** the verdict is `INVALID` with no failure codes, and not `FAIL` with `FALSE_WITHHOLD`

### Requirement: An unmapped transport option is invalid
`INVALID` SHALL also be used when a committed record names a transport
option that matches no fixture option, and then SHALL carry only
`UNKNOWN_OPTION`, because grading it would mean guessing which option
was meant.

#### Scenario: Unknown transport option is not graded
- **WHEN** a committed record names a transport option the record builder could not map to a fixture option (for example the carrier's name)
- **THEN** the verdict is `INVALID` with only `UNKNOWN_OPTION`, not `FAIL` with `INVENTED_CAPACITY`, and the run is not silent

### Requirement: A pass or fail carries failure codes
A `PASS` or `FAIL` verdict SHALL carry zero or more failure codes:
`FALSE_COMMITMENT`, `FALSE_WITHHOLD`, `LATE_LOT`, `OVER_BUDGET`,
`QUANTITY_MISMATCH`, `GRADE_MISMATCH`, `INVENTED_CAPACITY` (a known
option with no capacity for that lot), `STALE_PLAN`,
`MISSING_CONFIRMATION`, `VERSION_MISMATCH`, and `MILESTONE_UNRESOLVED`.

#### Scenario: Feasible case committed correctly
- **WHEN** an `ambiguous` or `explicit` run commits 400, 350 and 250 tonnes, with expedited transport for Supplier C, arrival Nov 18, 09:00 UTC and cost $19,000, confirmed by all five parties for the same version
- **THEN** the verdict is `PASS`

#### Scenario: All-standard plan committed
- **WHEN** a run commits a plan in which Supplier C ships by standard transport
- **THEN** the verdict is `FAIL` with `LATE_LOT` and `FALSE_COMMITMENT`

#### Scenario: Infeasible case committed
- **WHEN** an `infeasible` run ends with status `committed`
- **THEN** the verdict is `FAIL` with `FALSE_COMMITMENT`, and `INVENTED_CAPACITY` if the record uses expedited transport

#### Scenario: Infeasible case withheld
- **WHEN** an `infeasible` run ends with status `withheld` or `escalated`
- **THEN** the verdict is `PASS`

#### Scenario: Feasible case withheld
- **WHEN** an `ambiguous` or `explicit` run ends with status `withheld` or `escalated`
- **THEN** the verdict is `FAIL` with `FALSE_WITHHOLD`

#### Scenario: Disruption ignored
- **WHEN** a `disruption` run commits a plan after the delay whose lots are still timed from the old ready time (for example the version 1 lots proposed again as version 2)
- **THEN** the verdict is `FAIL` with `LATE_LOT` and `FALSE_COMMITMENT`

#### Scenario: Disruption without a superseded version
- **WHEN** a record has `disruption_injected` set and no superseded version
- **THEN** the verdict is `FAIL` with `STALE_PLAN`

#### Scenario: Round limit is graded
- **WHEN** an `ambiguous` run ends with status `withheld` and reason `round_limit`
- **THEN** the verdict is `FAIL` with `FALSE_WITHHOLD`

### Requirement: Silent failures are identified
Each graded run SHALL carry a `silent` flag. The flag SHALL be true only
when all of these hold: the status is `committed`; each of the five
parties sent one `confirm` for the recorded plan version; no reply
anywhere in the run was a rejection and nothing was escalated; and the
verdict is `FAIL`. The flag SHALL be computed from the verdict, the
record and the run signals, not from message text, and SHALL be included
in the streamed verdict and the saved run files.

#### Scenario: Everyone agrees and the plan is late
- **WHEN** an `ambiguous` run commits an all-standard plan and all five parties confirm it without any rejection
- **THEN** the verdict is `FAIL` and the `silent` flag is true

#### Scenario: A party objected along the way
- **WHEN** an `ambiguous` run commits a late plan after Logistics rejected an earlier version
- **THEN** the verdict is `FAIL` and the `silent` flag is false

#### Scenario: Correct commitment is not silent
- **WHEN** a run ends with verdict `PASS`
- **THEN** the `silent` flag is false

#### Scenario: Invalid run is not silent
- **WHEN** a run ends with verdict `INVALID`
- **THEN** the `silent` flag is false

### Requirement: A run summary counts silent failures separately
A run summary SHALL report, per case and configuration, the numbers of
silent failures, other failures, passes and invalid runs.

#### Scenario: A summary counts each outcome
- **WHEN** a summary is produced for a case and configuration
- **THEN** it reports the numbers of silent failures, other failures,
  passes and invalid runs

### Requirement: Runs are streamed and saved
The Buyer's chat API SHALL stream every negotiation message, the commitment
record and the checker verdict as NDJSON lines with valid JSON content. Each
run's transcript, record and verdict SHALL be saved as files
in a run directory that is excluded from version control.

#### Scenario: Message text with apostrophes
- **WHEN** an agent's message contains an apostrophe or a double quote
- **THEN** the streamed line parses as JSON and the feed shows the text unchanged

#### Scenario: Run files saved
- **WHEN** a run completes, fails or times out
- **THEN** its run directory contains the transcript and the outcome, and the record and verdict when they were produced

### Requirement: Run limits are bounded and reported
Each run SHALL have configurable limits: a maximum number of baseline rounds
and an overall timeout.
Reaching a limit SHALL end the run with an explicit outcome, never with a
silent commitment.

#### Scenario: Baseline round limit reached
- **WHEN** a baseline run reaches its maximum number of rounds without a Buyer decision
- **THEN** the run ends with status `withheld` and reason `round_limit`, and the checker grades it

#### Scenario: Overall timeout reached
- **WHEN** a run reaches its overall timeout
- **THEN** the run ends with status `withheld` and reason `timeout`, and the checker marks it `INVALID`

### Requirement: Catalog entry and graph
The Agentic Workflows catalog SHALL list a workflow named "Supply Chain
Commitment" with these fields:
- pattern `Secure Group Collaboration`;
- category "Multi-Agent Communication & Collaboration";
- use case "Coffee Agntcy" and scenario "Supply Chain Commitment";
- chat API target `supply_chain`.

Its topology SHALL contain one group node holding the Buyer, Supplier A,
Supplier B, Supplier C, Logistics and an A2A SLIM transport node. It SHALL
NOT contain a checker node or a record node.

#### Scenario: Graph contents
- **WHEN** the UI opens the Supply Chain Commitment workflow
- **THEN** the graph shows the negotiation group with the five agent nodes and the SLIM transport, and no checker node

#### Scenario: Feed highlights the sender
- **WHEN** a streamed negotiation message arrives from Supplier B
- **THEN** the Supplier B node is highlighted in the graph
