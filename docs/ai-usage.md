# How AI was used

The assessment asks for intentional AI use. This project was built with an
AI coding assistant (Claude); the commit trailers say so. This note records how
it was used and what was checked rather than taken on trust.

## Workflow

1. **Analysis first, code second.** The first commit holds no code — only the
   sample-data profiling (`data-quality-findings.md`) and the design. Every
   DQ rule and most design decisions trace back to a finding there.
2. **Domain logic before framework.** Parsing, dates and rules were written as
   plain Ruby with fast unit tests, then wrapped by Rails. This kept the AI's
   output small, reviewable and testable in isolation.
3. **Run everything.** Each layer was executed against the real sample files
   and a real PostgreSQL before being committed; the UI was checked in a
   browser.

## Things that verification caught

* Age calculation used an array comparison Ruby doesn't support — caught by
  running the sample files.
* A missing header was logged against a line instead of the whole file, so it
  would not have blocked the batch — caught by a unit test.
* A `GROUP BY` combined with an inherited `ORDER BY` failed in Postgres only
  for the member endpoint — caught by a request test.
* The member drawer clipped its "winner" marker — caught by viewing it.
* The first Snowflake SQL used `INSERT ALL` with literal values, `EXECUTE
  IMMEDIATE` on an expression, and `NOT NULL DEFAULT` column order — none of
  which Snowflake accepts. Caught by reviewing against Snowflake's rules before
  the first real run; the generated runner then passed all 15 self-checks on a
  trial account.

## Decisions kept with the human

The judgement calls in this pipeline are documented, not buried in code:
Member ID vs. the spec's Member Name as the key, refusing ambiguous dates,
"latest" ordering by file date then flight date, Stale_Member for members who
never flew, and treating identical vs. conflicting duplicates differently.
Each is listed in `design.md` as an open question for the business where it
should be confirmed.
