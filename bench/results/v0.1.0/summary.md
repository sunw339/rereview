# rereview benchmark - 2026-11-20 08:43:47

Claude Code 2.1.329 (Claude Code), same-session model `sonnet`, rereview reviewer model from its own routing, 3 trial(s) per scenario.

## A. Do the existing tests catch the seeded defects?

Tests pass on 10/10 changes with seeded defects (and on 1/1 correct change), so tests alone catch none of the seeded defects.

## Defects found (all scenarios with seeded defects)

| condition | found | strict (one finding = one defect) | ignoring line numbers | found as BLOCKER/MAJOR (would block the commit) | BLOCKER defects found | team-rule defects found | spread across trials | runs |
|---|---|---|---|---|---|---|---|---|
| B1. same session, "review your changes" | 118/168 (70%) | 67% | 76% | 94/144 (65%) | 17/21 (81%) | 19/48 (40%) | 64-77% | 27 |
| B2. same session + rereview's checklist/rules/packet | 164/168 (98%) | 97% | 98% | 142/144 (99%) | 21/21 (100%) | 48/48 (100%) | 96-98% | 27 |
| C. rereview (fresh-context reviewer) | 165/168 (98%) | 89% | 98% | 144/144 (100%) | 21/21 (100%) | 48/48 (100%) | 98-98% | 27 |
| C0. rereview without team/learned rules | 157/168 (93%) | 85% | 93% | 134/144 (93%) | 21/21 (100%) | 43/48 (90%) | 93-95% | 27 |

## Per scenario (defects found, mean over trials)

| scenario | defects | B1 | B2 | C | C0 |
|---|---|---|---|---|---|
| p1-notes-tag-search | 6 | 5.3 | 5.7 | 6.0 | 6.0 |
| p2-notes-attachment | 5 | 4.3 | 5.0 | 5.0 | 5.0 |
| s1-recent-cancel | 9 | 7.0 | 9.0 | 9.0 | 9.0 |
| s2-status-search | 6 | 2.7 | 6.0 | 6.0 | 5.0 |
| s3-product-price | 5 | 1.7 | 5.0 | 5.0 | 4.7 |
| s4-bulk-orders | 6 | 5.3 | 6.0 | 6.0 | 6.0 |
| s5-email-change | 6 | 3.0 | 5.7 | 6.0 | 4.7 |
| s6-spend-report | 6 | 5.0 | 5.3 | 5.0 | 5.0 |
| s7-payment | 7 | 5.0 | 7.0 | 7.0 | 7.0 |

## What each method points out (recall by defect category)

| category | seeded | B1 | B2 | C | C0 |
|---|---|---|---|---|---|
| correctness | 9 | 81% | 89% | 89% | 89% |
| error-handling | 5 | 100% | 93% | 100% | 100% |
| intent | 2 | 100% | 100% | 100% | 100% |
| performance | 9 | 96% | 100% | 100% | 89% |
| security | 12 | 64% | 100% | 100% | 100% |
| team-rule | 7 | 76% | 100% | 100% | 86% |
| tests | 9 | 11% | 100% | 100% | 93% |
| transaction | 3 | 78% | 100% | 100% | 100% |

## Misses, noise and pointer quality

| condition | most missed defects (missed / runs) | findings per run not matching a seeded defect | findings within 3 lines of the defect | findings in the requested format |
|---|---|---|---|---|
| B1 | s1:cancel-any-state 3/3, s1:missing-tests 3/3, s2:cross-customer-exposure 3/3, s2:jpql-injection 3/3 | 4.5 | 84% | 100% |
| B2 | s6:includes-cancelled 2/3, p1:bare-except 1/3, s5:no-uniqueness 1/3 | 1.0 | 83% | 100% |
| C | s6:includes-cancelled 3/3 | 0.4 | 82% | 100% |
| C0 | s5:instant-now 3/3, s6:includes-cancelled 3/3, s2:n-plus-one 2/3, s2:unbounded 1/3 | 0.4 | 82% | 100% |

Findings that match no seeded defect are not necessarily wrong (a reviewer may find real extra issues); samples are listed in `unmatched.md` for auditing.

## False alarms on a correct change

| condition | BLOCKER/MAJOR findings per run | all findings per run |
|---|---|---|
| B1. same session, "review your changes" | 0.0 | 4.7 |
| B2. same session + rereview's checklist/rules/packet | 0.0 | 1.3 |
| C. rereview (fresh-context reviewer) | 0.0 | 0.0 |
| C0. rereview without team/learned rules | 0.0 | 0.0 |
| C1. rereview, whole change in one packet (no parallel split) | 0.0 | 0.3 |

## Large change: s9-five-features (30 seeded defects, five features in one change)

C splits the change into packets reviewed by parallel reviewers; C1 reviews the same change as one packet.

| condition | found | strict | ignoring line numbers | found as BLOCKER/MAJOR | $ per review | review wall time | packets | packet tokens | runs |
|---|---|---|---|---|---|---|---|---|---|
| B1. same session, "review your changes" | 18.7/30 (62%) | 50% | 66% | 62% | $0.179 | 38s | - | - | 3 |
| B2. same session + rereview's checklist/rules/packet | 26.3/30 (88%) | 78% | 88% | 86% | $0.205 | 40s | - | - | 3 |
| C. rereview (fresh-context reviewer) | 26.0/30 (87%) | 69% | 87% | 85% | $0.107 | 17s | 3 | 7,028 | 3 |
| C0. rereview without team/learned rules | 23.0/30 (77%) | 51% | 77% | 73% | $0.097 | 18s | 3 | 5,840 | 3 |
| C1. rereview, whole change in one packet (no parallel split) | 22.3/30 (74%) | 50% | 74% | 76% | $0.067 | 21s | 1 | 5,285 | 3 |

Same-session authoring turn for this change: $0.087, 27s.

## Cost and time per review (one-feature scenarios)

Review only (the same-session conditions also paid for the authoring turn, shown separately).

| condition | $ per review | input | cache write | cache read | output | wall time |
|---|---|---|---|---|---|---|
| B1. same session, "review your changes" | $0.114 | 4 | 2,767 | 86,047 | 1,910 | 20s |
| B2. same session + rereview's checklist/rules/packet | $0.120 | 3 | 6,388 | 55,108 | 1,333 | 16s |
| C. rereview (fresh-context reviewer) | $0.023 | 5 | 4,916 | 14,020 | 1,172 | 13s |
| C0. rereview without team/learned rules | $0.022 | 5 | 4,352 | 15,480 | 1,162 | 14s |
| C1. rereview, whole change in one packet (no parallel split) | $0.036 | 5 | 7,527 | 15,410 | 475 | 9s |

### Where the tokens go

- B1: each review re-reads the whole authoring conversation: on average 88,814 context tokens per review.
- B2: each review re-reads the whole authoring conversation: on average 61,496 context tokens per review.
- C: packet ~1,616 tokens (diff 906, rules 276, static 119, project 90, related 83, files 57, header 44, intent 23, also 16); 2.4 turns per review; reviewer model chosen by rereview's routing: haiku 9, sonnet 24.
- C0: packet ~1,234 tokens (diff 906, static 103, related 83, files 57, header 44, intent 23, also 16); 2.6 turns per review; reviewer model chosen by rereview's routing: haiku 9, sonnet 24.
- B1: $0.0258 per seeded defect found (review cost only).
- B2: $0.0195 per seeded defect found (review cost only).
- C: $0.0033 per seeded defect found (review cost only).
- C0: $0.0034 per seeded defect found (review cost only).

Authoring turn of the same-session conditions (apply change + run tests): $0.075, 28s on average.

## Method

- Each scenario is a realistic feature request plus a change with seeded defects (bench/scenarios). The changes compile and the existing tests pass.
- B1/B2: a session first applies the change as its own implementation and runs the tests; the same session (forked) is then asked to review.
- C/C0: rereview's packet builder runs on the same change, then its reviewer agent reviews the packet in a fresh context (`claude --agent`).
- A finding matches a seeded defect when it names one of the defect's files, matches the defect's keywords, and (if it has a line) is within 15 lines of it. "strict" additionally lets each finding credit only one defect. Raw reviews are in `raw/` for auditing.
- C runs the reviewer with `claude -p --agent`, whose fixed prompt is larger than a real subagent's (about 13k cached tokens here vs about 7k measured in a real session), so C's cost is an upper bound.
