# AI usage log

Tool: Claude Code (Claude Opus) in VS Code.

| Step | What AI did | What I checked / decided myself |
|------|-------------|---------------------------------|
| 0 | Summarised the brief, did a first skim of the data (duplicates, mixed timezones, status casing, soft delete, ID collisions across clients), proposed a stack | Chose dbt + Python; switched the warehouse from MySQL to DuckDB to make reviewer setup easier |
| 1 | Created the venv, pinned versions, wrote the dbt project, profile, .gitignore and schema macro; ran `dbt debug` | Chose venv over uv; chose DBeaver for inspecting the data |
| 2 | Wrote and ran the profiling script (22 checks, in-memory DuckDB, everything read as text) and drafted data-findings.md | _To fill: which findings I checked by hand in the raw CSVs, and my decisions on each_ |
| 2 | AI's first rule for attributes ("replace the full set for every order in the batch") was wrong | **I** asked for evidence. AI showed the 8 changed orders in batch 2 had no attributes. **I** then spotted the pattern (attributes only arrive with the `created` event) by comparing history against attributes. AI confirmed it with queries and corrected my "90 + duplicate" count to 30 × 3 + 1 conflict row. Recorded as D13 / A1. |
| 2 | Profiled late arrivals: per-client write-time cut-offs, found that 90070's event_time falls before batch 1's cut-off, wrote late-arriving.md (cases L1–L8). Proposed SCD2 for customers. | **I** asked for the late-arriving review and raised SCD2 / point-in-time joins for customers |
