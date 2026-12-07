/**
 * The left-hand menu entries (workflow and transport) of the pages that serve
 * each lungo group, and how each shows its answer: `answer` (one answer after
 * a loading indicator), `stream` (an answer that grows in several updates
 * until a final response) or `feed` (a progress feed of the agents, then the
 * answer as the last paragraph) or `recruiter` (a feed that ends with
 * "Recruiter completed", then the answer as one message) or `verdict` (the
 * supply chain run: the rounds of messages, then the checker verdict).
 */
export type AnswerKind = "answer" | "stream" | "feed" | "recruiter" | "verdict"

export interface WorkflowPage {
  workflow: string
  transport: string
  kind: AnswerKind
}

export const PAGES: Record<string, WorkflowPage[]> = {
  auction: [
    { workflow: "Publish Subscribe", transport: "A2A SLIM", kind: "answer" },
    {
      workflow: "Publish Subscribe Streaming",
      transport: "A2A SLIM",
      kind: "stream",
    },
  ],
  logistics: [
    { workflow: "Group Messaging", transport: "A2A SLIM", kind: "feed" },
  ],
  recruiter: [
    { workflow: "Recruiter", transport: "A2A HTTP", kind: "recruiter" },
  ],
  supply_chain: [
    {
      workflow: "Supply Chain Commitment",
      transport: "A2A SLIM",
      kind: "verdict",
    },
  ],
}

export const group = process.env.UI_SERVE_GROUP ?? "auction"

/** The pages of the served group; the first one is its main page. */
export const pages = PAGES[group]
