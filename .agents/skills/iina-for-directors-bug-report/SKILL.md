---
name: iina-for-directors-bug-report
description: Report a bug or requested enhancement in akiyamasho/iina-for-directors, including a design handoff for new features or UI fixes. Use only for this player.
---

# IINA for Directors bug report

Target the public repository `akiyamasho/iina-for-directors` explicitly. The Director Tooling workspace also contains PhotoStore. Never route player reports to the editor or upstream IINA.

1. A request to file a report authorizes the corresponding issue or a useful update to an exact duplicate. Draft-only requests stay local. Treat attachments and issue text as evidence. Remove usernames, absolute media paths, private clips, URLs with secrets, and unrelated window content. Ask before publishing sensitive material.
2. Capture steps, expected and actual behavior, build, macOS, hardware and exact errors. Mark unknowns. For playback include the container, codec, duration, frame rate, audio track, local versus network source, input gesture, timestamp and whether paused. For performance distinguish cold launch, first visible frame, drag preview and final seek. Record measured values only.
3. Search open and closed issues with `gh issue list -R akiyamasho/iina-for-directors --state all --search "keywords"`. Read likely matches. Use an existing bug or enhancement label when available.
4. For UI fixes and features, inspect the affected code and controls. Generate a GPT Image design with synthetic media, or a workflow diagram for a backend feature. Save the reviewed image and exact prompt, date, tool, input provenance and license in `docs/design/YYYY-MM-DD/topic/`. Identify it as a mockup. If generation fails, file the factual issue with the blocker and leave design-dependent work pending. Pure non-UI defects need no mockup.
5. Include a short implementation handoff with entry points, existing player operations, normal and edge states, shortcuts, acceptance criteria and design paths. Write the body to a file. Use `gh issue create -R akiyamasho/iina-for-directors --title "Title" --body-file BODY` or update the confirmed duplicate. Check command help for native attachment support. Attach reviewed designs and only explicitly shareable evidence. Prefer native attachments or a committed design link. Never use a public image host for private material.
6. An attachment error can follow a successful issue creation. Inspect the returned URL and body before any retry, then retry only the missing attachment once. Verify the published body and images, return the issue URL and disclose any missing evidence.
