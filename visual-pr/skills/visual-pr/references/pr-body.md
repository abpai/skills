# PR body format

Everything needed to write the body is in this file. The reader may have never seen this code. They should understand the change from the first section alone, in under a minute.

## Template

Use these headings, in this order, and add no others.

````markdown
[{Ticket, plan or related PR}]({link})

## In short

{One or two sentences: who is affected and why it matters to them.}

```text
{Before/after picture of the system around the change.}
```

> [!WARNING]
> {Only what the reader must know or decide before merging.}

## Change outline

{One short sentence saying what the view shows.}

```diff
{The smallest view that explains the change.}
```

## Goal

{The outcome, in one sentence.}

## Gap

{What was wrong or missing, and its cause.}

## Approach

{How this closes the gap, in one sentence.}

## Proof

{What was run for real, what was done, and what was seen.}

## Impact

{What is better now, what else this touches, and what the warning left unsaid.}
````

Drop the link line when you have no link and no ticket key; a key without a URL can stand alone. Drop the warning when there is nothing to warn about. Keep attribution lines a tool added above the link line.

## In short

Explain it to someone who does not know the system.

- Start with the person affected: a visitor, a customer, an engineer on call. Name what they saw or could not do.
- Draw the surrounding context, not the code: who asks, what they pass through, and where it went wrong. Show the same path before and after, so the difference stands out.
- Use everyday names for the parts. A product's own terms count as jargon here: say what the thing is ("the coding agent"), not what the team calls it. Keep function names, file names and error codes for the outline.
- Give each symptom a person saw its own row or path, even when one fix covers two of them. With more than three, draw the ones people hit most and leave the rest to the outline.
- Leave blank space between the parts of the picture. Keep lines under about 80 characters, so they do not scroll.
- Do not repeat in words what the picture already shows.

## Warning

A warning is for something that could hurt if the reader misses it: a breaking change, a migration, a step to take at deploy time, something still broken, or a decision they must make. Write at most three items of one sentence each. Name a route or setting when the reader needs it to act. Start a decision with **Decide:** and give the question and the answer this PR assumes.

A small known gap that hurts nobody goes in Impact. Design reasons, test results and leftover ideas are not warnings either. Put them in the section they belong to, or leave them out.

## Change outline

Use the fewest views that explain the change, each led by one short sentence. Skip what did not change. Keep it structural: not prose, and not a file-by-file changelog. Pick from the views at the end of this file.

## Goal, Gap, Approach, Proof, Impact

This part is a brief, not a second telling. Goal, Gap and Approach get one sentence each; use two only when the PR fixes separate problems. Impact gets up to three short lines. Proof gets as many as it needs to be honest, and no more.

Say each thing once. Something still broken goes in the warning; Impact then says only what is new about it, or nothing.

- **Gap** gives the root cause, not the symptom.
- **Approach** says what changed and why. Name a rejected alternative only when a reviewer would ask about it.
- **Impact** uses a number when you have a measured one. It also names what is still not solved, unless the warning already did.

### Proof

Proof answers one question: did someone run the real thing and see it work?

- Say where it ran (local app, QA, a browser, a real device), what was done, and what came back. Name the steps a user would recognize.
- Say which parts of the change were not tried this way. When you find no record of a run, yours or anyone else's, write "No real run is recorded for …".
- If nothing was run end to end, write **Not run end to end.** and say in one line what a person should try.
- Leave out unit tests, automated test counts, lint, type checks and whether CI passed. CI already reports them, and they do not show that the thing works. When they are the only evidence, that is **Not run end to end.**
- Report only runs you did or have a record of. An earlier PR body, a comment or a ticket is a record: repeat what it says, no stronger, and keep its conditions, such as a stand-in service or a local setting. If it does not say where or how the run happened, say that too. Never turn a passing test, a mock or a plan into a claim that the app was run.

For a change with no app to start, the real thing is whatever people use: the command being typed, the document being followed, or, when the change is to CI itself, the workflow behaving the new way in a real run. Look in the run history for one.

## Size

Aim for 200 words or fewer, and never go over 250. Code blocks, link lines and attribution do not count. When you are over, cut setup steps, internal addresses and side findings first; they belong in the ticket or a comment. Keep any condition that Proof depends on.

Match the length to the change. For a change of a few lines, give each section one line, and drop the change outline if the picture already shows it; a diff of one or two lines is still worth keeping. For a change with several separate fixes, give each one its own small view in the outline; with more than three, group the related ones.

Write as one person talking to another: plain words, short sentences, no jargon or slang. Read it once as a stranger to the code. Rewrite any line you would have to look something up to follow.

## Example

One invented change, to show the shape. Your picture, views and length come from your own change.

````markdown
## In short

Shoppers who paid with a gift card were sometimes charged twice.

```text
BEFORE

  Shopper ──pays──▶ Checkout ──charge──▶ Gift card service
                       │                       │
                       │◀───── no answer ──────┘   (slow, but it worked)
                       │
                       └──charge again──▶ charged twice


AFTER

  Shopper ──pays──▶ Checkout ──charge #81──▶ Gift card service
                       │                       │
                       │◀───── no answer ──────┘
                       │
                       └──charge #81 again──▶ "already done", charged once
```

> [!WARNING]
> **Still open:** shoppers who were already charged twice are not refunded by this change.

## Change outline

Every try for one order now carries the same key.

```diff
 payWithGiftCard(order)
-  charge(card, amount)
+  charge(card, amount, key = order.id)
   on timeout
-    charge(card, amount)
+    charge(card, amount, key = order.id)
```

## Goal

One order charges a gift card once.

## Gap

The second try looked like a new purchase, because nothing tied it to the first.

## Approach

Send the order number as a key, because the gift card service already ignores a key it has seen.

## Proof

Ran the shop locally against the gift card test server and slowed its answer to 30 seconds. Paid for one order in the browser: the card was charged once and the order page showed "Paid".

Not tried: two browser tabs paying for the same order at once.

## Impact

Covers web and mobile checkout, which share this code. Card payments are unchanged.
````

## Views for the outline

Pick the smallest view that makes the point. Keep only the calls, files, props, states and boundaries a reviewer needs.

Use `diff` when the surrounding shape already exists and the point is what changes. Show the whole shape in a `text` or language block when most of it is new.

Behavior or control flow, as pseudocode:

```diff
 on(save)
+  if content is unchanged
+    return cached result
   write new content
+  invalidate cache
```

Calls between parts, as a call tree:

```diff
 submitForm
   createSession
     persistPrompt
+    expandSkillMention
     launchAgent
```

Screens, as a component tree with the state and boundaries that matter:

```diff
 <SessionPage>
   useSessionEvents()
   <SessionToolbar>
+    <RunSkillButton />     (packages/ui)
```

Files, as a shallow tree with what each one owns:

```diff
 src/
 ├── sessions/              # owns session state
-└── transport.ts
+└── transport/
+    ├── client.ts          # sends requests
+    └── stream.ts          # reads replies
```

Data, as the changed columns, fields or request and response shapes:

```diff
 orders
   id          uuid
+  charge_key  text   unique
```

Results by case, as a table:

| Case | Before | After |
|---|---|---|
| Slow answer | charged twice | charged once |
